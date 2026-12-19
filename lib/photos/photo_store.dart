import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart';

import '../data/data_location.dart';
import '../data/data_state.dart';
import '../data/database.dart';
import 'photo_preparer.dart';

// Photos at a meeting and at a person (ISSUE-017, vault ADR-005 — Grobing's ADR-008 point 3 and ADR-009 points 4–5).
// Pure Dart with drift, so the real-copy gate (tool/photo_check.dart) runs it on a PC.
//
// How a photo file stays consistent with every backup:
// - the kept photo is made outside `media/` (the staging directory), then moved into `media/zdjecia/` with the time
//   "now" **before** the transaction that writes its row — a row never names a missing file;
// - deleting removes rows only; a file without a row goes with [sweepOrphanMedia], under the data lock, before every
//   backup and at the start, and only when it is older than an hour — a photo being added right now is spared;
// - a `media` row left without any link goes in the same transaction that left it so (ADR-009 point 4).
// After "Cofnij" the data fingerprint is the one from before the deletion: the same rows with the same ids and places,
// and the file is still there (the undo refuses when it is not).

/// The folder of kept photos inside the media directory; the names carry nothing about a meeting or a person (ADR-005).
const String photoFolder = 'zdjecia';

/// Where prepared photos wait before they move into `media/`: next to it in the data directory — one partition, so the
/// move is a rename — but outside it, so no backup, fingerprint or restore ever sees them (`restore_swap.dart` moves
/// named items only).
Directory photoStagingDir(DataLocation location) =>
    Directory('${location.databaseFile.parent.path}/photos-incoming');

/// Empties [photoStagingDir] — at the app's start, when nothing is being added.
Future<void> clearPhotoStaging(DataLocation location) async {
  final Directory dir = photoStagingDir(location);
  if (!await dir.exists()) return;
  try {
    await dir.delete(recursive: true);
  } on FileSystemException {
    // Whatever stays goes at the next start.
  }
}

/// A file without a row younger than this survives [sweepOrphanMedia] (a photo being added right now).
const Duration orphanPhotoAge = Duration(hours: 1);

/// Whose photos — a meeting's or a person's (a photo has one owner in this task: 05_DESIGN/zdjecia.md F-i).
sealed class PhotoOwner {
  const PhotoOwner();
}

class MeetingPhotos extends PhotoOwner {
  const MeetingPhotos(this.meetingId);

  final int meetingId;

  @override
  bool operator ==(Object other) =>
      other is MeetingPhotos && other.meetingId == meetingId;

  @override
  int get hashCode => Object.hash('meeting', meetingId);
}

class PersonPhotos extends PhotoOwner {
  const PersonPhotos(this.personId);

  final int personId;

  @override
  bool operator ==(Object other) =>
      other is PersonPhotos && other.personId == personId;

  @override
  int get hashCode => Object.hash('person', personId);
}

/// The meeting or person is gone (deleted meanwhile); nothing was written.
class PhotoOwnerNotFound implements Exception {
  const PhotoOwnerNotFound();
}

/// The photo is not at that meeting or person any more; nothing was written.
class PhotoNotFound implements Exception {
  const PhotoNotFound();
}

/// "Cofnij" cannot put a photo back: its file is gone (taken by a sweep meanwhile). Nothing was written.
class PhotoFileMissing implements Exception {
  const PhotoFileMissing();
}

/// Adding photos: preparing the kept copy outside `media/` and moving it in.
class PhotoStore {
  PhotoStore({
    required this.database,
    required this.mediaDir,
    required this.stagingDir,
    required this.preparer,
    DateTime Function()? clock,
    Random? random,
  }) : _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  final FriendsheetDatabase database;
  final Directory mediaDir;

  /// Where prepared photos wait before they move into [mediaDir] — outside it, so a backup never sees a half-made file.
  final Directory stagingDir;
  final PhotoPreparer preparer;
  final DateTime Function() _clock;
  final Random _random;

  /// The kept copy of [picked], in [stagingDir]. Throws [PhotoPreparationFailed]; nothing is left behind then.
  Future<File> prepare(File picked) async {
    await stagingDir.create(recursive: true);
    final File target = File('${stagingDir.path}/${_newName()}');
    try {
      await preparer.prepare(picked, target);
    } on PhotoPreparationFailed {
      await _deleteQuietly(target);
      rethrow;
    } on Object {
      await _deleteQuietly(target);
      throw const PhotoPreparationFailed(PhotoFailure.failed);
    }
    return target;
  }

  /// Moves [staged] into `media/zdjecia/` and returns its path relative to [mediaDir]. The file's time becomes "now":
  /// a photo that waited long in an open form must not look old to the sweep before its row exists.
  Future<String> place(File staged) async {
    final String name = staged.uri.pathSegments.last;
    final Directory folder = Directory('${mediaDir.path}/$photoFolder');
    await folder.create(recursive: true);
    final File target = File('${folder.path}/$name');
    try {
      await staged.rename(target.path);
    } on FileSystemException {
      // Another file system (never on the phone: cache and data are on one partition) — copy, then drop the staged one.
      await staged.copy(target.path);
      await _deleteQuietly(staged);
    }
    await target.setLastModified(_clock());
    return '$photoFolder/$name';
  }

  /// [picked] prepared, placed and added at the end of [owner]'s photos; returns the new `media` id. Throws
  /// [PhotoPreparationFailed] (nothing added) or [PhotoOwnerNotFound] (the file stays for the sweep).
  Future<int> add(PhotoOwner owner, File picked) async {
    final File staged = await prepare(picked);
    final String path = await place(staged);
    return addPlaced(database, owner, path);
  }

  String _newName() {
    final StringBuffer hex = StringBuffer();
    for (int i = 0; i < 16; i++) {
      hex.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return '$hex.jpg';
  }
}

Future<void> _deleteQuietly(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // Gone already, or the sweep takes it.
  }
}

/// Writes a `media` row for the placed file [relativePath] and links it at the end of [owner]'s photos, in one
/// transaction; returns the `media` id. Throws [PhotoOwnerNotFound] — having written nothing — when the owner is gone.
Future<int> addPlaced(
  FriendsheetDatabase db,
  PhotoOwner owner,
  String relativePath,
) => db.transaction(() async {
  await _requireOwner(db, owner);
  final int mediaId = await db
      .into(db.media)
      .insert(MediaCompanion.insert(relativePath: relativePath));
  await _link(db, owner, mediaId, await _nextPosition(db, owner));
  return mediaId;
});

/// Inside a running transaction: a `media` row for each placed file and its link to meeting [meetingId], in order
/// from [firstPosition] — the photos picked on "Nowe spotkanie" go in with the meeting's own transaction.
Future<void> insertMeetingPhotos(
  FriendsheetDatabase db,
  int meetingId,
  List<String> relativePaths, {
  int firstPosition = 0,
}) async {
  for (int i = 0; i < relativePaths.length; i++) {
    final int mediaId = await db
        .into(db.media)
        .insert(MediaCompanion.insert(relativePath: relativePaths[i]));
    await _link(db, MeetingPhotos(meetingId), mediaId, firstPosition + i);
  }
}

Future<void> _requireOwner(FriendsheetDatabase db, PhotoOwner owner) async {
  final bool exists = switch (owner) {
    MeetingPhotos(:final int meetingId) =>
      await (db.select(
            db.meetings,
          )..where((m) => m.id.equals(meetingId))).getSingleOrNull() !=
          null,
    PersonPhotos(:final int personId) =>
      await (db.select(
            db.persons,
          )..where((p) => p.id.equals(personId))).getSingleOrNull() !=
          null,
  };
  if (!exists) throw const PhotoOwnerNotFound();
}

Future<int> _nextPosition(FriendsheetDatabase db, PhotoOwner owner) async {
  final QueryRow row = switch (owner) {
    MeetingPhotos(:final int meetingId) =>
      await db
          .customSelect(
            'SELECT COALESCE(MAX(position), -1) + 1 AS next FROM meeting_media WHERE meeting_id = ?',
            variables: [Variable.withInt(meetingId)],
          )
          .getSingle(),
    PersonPhotos(:final int personId) =>
      await db
          .customSelect(
            'SELECT COALESCE(MAX(position), -1) + 1 AS next FROM person_media WHERE person_id = ?',
            variables: [Variable.withInt(personId)],
          )
          .getSingle(),
  };
  return row.read<int>('next');
}

Future<void> _link(
  FriendsheetDatabase db,
  PhotoOwner owner,
  int mediaId,
  int position,
) async {
  switch (owner) {
    case MeetingPhotos(:final int meetingId):
      await db
          .into(db.meetingMedia)
          .insert(
            MeetingMediaCompanion.insert(
              meetingId: meetingId,
              mediaId: mediaId,
              position: position,
            ),
            mode: InsertMode.insertOrAbort,
          );
    case PersonPhotos(:final int personId):
      await db
          .into(db.personMedia)
          .insert(
            PersonMediaCompanion.insert(
              personId: personId,
              mediaId: mediaId,
              position: position,
            ),
            mode: InsertMode.insertOrAbort,
          );
  }
}

/// What [deletePhoto] took, to put back with "Cofnij".
class PhotoDeletion {
  const PhotoDeletion._({
    required this.owner,
    required this.mediaId,
    required this.position,
    required this.media,
  });

  final PhotoOwner owner;
  final int mediaId;

  /// Where the photo stood in its owner's list.
  final int position;

  /// The `media` row, when the deletion took it (no other link pointed at it); null when it stayed.
  final MediaFile? media;
}

/// Takes photo [mediaId] from [owner] in one transaction: its link, the later photos one place up (`position` stays
/// 0, 1, 2… without gaps), and the `media` row when no other link points at it. The file stays for the sweep. Throws
/// [PhotoNotFound] — having written nothing — when the photo is not there. [afterStep] lets a test fail half-way.
Future<PhotoDeletion> deletePhoto(
  FriendsheetDatabase db,
  PhotoOwner owner,
  int mediaId, {
  Future<void> Function(String step)? afterStep,
}) => db.transaction(() async {
  final int? position = await _positionOf(db, owner, mediaId);
  if (position == null) throw const PhotoNotFound();
  switch (owner) {
    case MeetingPhotos(:final int meetingId):
      await (db.delete(db.meetingMedia)..where(
            (l) => l.meetingId.equals(meetingId) & l.mediaId.equals(mediaId),
          ))
          .go();
      // No UNIQUE on the place, so one statement cannot collide half-way.
      await db.customUpdate(
        'UPDATE meeting_media SET position = position - 1 WHERE meeting_id = ? AND position > ?',
        variables: [Variable.withInt(meetingId), Variable.withInt(position)],
        updates: {db.meetingMedia},
      );
    case PersonPhotos(:final int personId):
      await (db.delete(db.personMedia)..where(
            (l) => l.personId.equals(personId) & l.mediaId.equals(mediaId),
          ))
          .go();
      await db.customUpdate(
        'UPDATE person_media SET position = position - 1 WHERE person_id = ? AND position > ?',
        variables: [Variable.withInt(personId), Variable.withInt(position)],
        updates: {db.personMedia},
      );
  }
  await afterStep?.call('link');
  final MediaFile? taken = await _takeIfUnlinked(db, mediaId);
  await afterStep?.call('media');
  return PhotoDeletion._(
    owner: owner,
    mediaId: mediaId,
    position: position,
    media: taken,
  );
});

Future<int?> _positionOf(
  FriendsheetDatabase db,
  PhotoOwner owner,
  int mediaId,
) async => switch (owner) {
  MeetingPhotos(:final int meetingId) =>
    (await (db.select(db.meetingMedia)..where(
              (l) => l.meetingId.equals(meetingId) & l.mediaId.equals(mediaId),
            ))
            .getSingleOrNull())
        ?.position,
  PersonPhotos(:final int personId) =>
    (await (db.select(db.personMedia)..where(
              (l) => l.personId.equals(personId) & l.mediaId.equals(mediaId),
            ))
            .getSingleOrNull())
        ?.position,
};

/// The `media` row [mediaId], deleted when no link points at it any more; null when it stays (or is gone).
Future<MediaFile?> _takeIfUnlinked(FriendsheetDatabase db, int mediaId) async {
  final int links = await db
      .customSelect(
        'SELECT (SELECT COUNT(*) FROM meeting_media WHERE media_id = ?1) + '
        '(SELECT COUNT(*) FROM person_media WHERE media_id = ?1) AS n',
        variables: [Variable.withInt(mediaId)],
      )
      .getSingle()
      .then((r) => r.read<int>('n'));
  if (links > 0) return null;
  final MediaFile? row = await (db.select(
    db.media,
  )..where((m) => m.id.equals(mediaId))).getSingleOrNull();
  if (row != null) {
    await (db.delete(db.media)..where((m) => m.id.equals(mediaId))).go();
  }
  return row;
}

/// The `media` rows among [mediaIds] that no link points at any more, deleted — inside the caller's transaction
/// (deleting a meeting takes its photos this way).
Future<List<MediaFile>> takeUnlinkedMedia(
  FriendsheetDatabase db,
  Iterable<int> mediaIds,
) async {
  final List<MediaFile> taken = [];
  for (final int id in mediaIds) {
    final MediaFile? row = await _takeIfUnlinked(db, id);
    if (row != null) taken.add(row);
  }
  return taken;
}

/// "Cofnij": the photo comes back to its place with the same `media` row and id. Throws [PhotoFileMissing] when its file
/// is gone, [PhotoOwnerNotFound] when the meeting or person is gone — having written nothing.
Future<void> restorePhoto(
  FriendsheetDatabase db,
  Directory mediaDir,
  PhotoDeletion deletion,
) async {
  final MediaFile? media = deletion.media;
  if (media != null) requireMediaFiles(mediaDir, [media]);
  await db.transaction(() async {
    await _requireOwner(db, deletion.owner);
    if (media != null) {
      await db.into(db.media).insert(media, mode: InsertMode.insertOrAbort);
    }
    switch (deletion.owner) {
      case MeetingPhotos(:final int meetingId):
        await db.customUpdate(
          'UPDATE meeting_media SET position = position + 1 WHERE meeting_id = ? AND position >= ?',
          variables: [
            Variable.withInt(meetingId),
            Variable.withInt(deletion.position),
          ],
          updates: {db.meetingMedia},
        );
      case PersonPhotos(:final int personId):
        await db.customUpdate(
          'UPDATE person_media SET position = position + 1 WHERE person_id = ? AND position >= ?',
          variables: [
            Variable.withInt(personId),
            Variable.withInt(deletion.position),
          ],
          updates: {db.personMedia},
        );
    }
    await _link(db, deletion.owner, deletion.mediaId, deletion.position);
  });
}

/// Throws [PhotoFileMissing] when the file of any of [rows] is not in [mediaDir] — before "Cofnij" writes a row that
/// would name a missing file.
void requireMediaFiles(Directory mediaDir, Iterable<MediaFile> rows) {
  for (final MediaFile row in rows) {
    if (!File('${mediaDir.path}/${row.relativePath}').existsSync()) {
      throw const PhotoFileMissing();
    }
  }
}

/// Deletes the files under [mediaDir] that no `media` row names and that are older than [olderThan], then the folders
/// left empty; returns how many files went. Call it **under the data lock** (a backup lists the files it archives). A
/// file it cannot delete stays for the next sweep.
Future<int> sweepOrphanMedia(
  FriendsheetDatabase db,
  Directory mediaDir, {
  Duration olderThan = orphanPhotoAge,
  DateTime? now,
}) async {
  if (!await mediaDir.exists()) return 0;
  final Set<String> named = {
    for (final MediaFile m in await db.select(db.media).get()) m.relativePath,
  };
  final DateTime limit = (now ?? DateTime.now()).subtract(olderThan);
  int swept = 0;
  for (final File file in listMediaFiles(mediaDir)) {
    if (named.contains(mediaRelativePath(mediaDir, file))) continue;
    try {
      if ((await file.lastModified()).isAfter(limit)) continue;
      await file.delete();
      swept++;
    } on FileSystemException {
      // Gone already, or not deletable now: the next sweep tries again.
    }
  }
  final List<Directory> folders =
      mediaDir
          .listSync(recursive: true, followLinks: false)
          .whereType<Directory>()
          .toList()
        // Deepest first, so a parent is empty by the time it is checked.
        ..sort((a, b) => b.path.length.compareTo(a.path.length));
  for (final Directory folder in folders) {
    try {
      if (folder.listSync().isEmpty) await folder.delete();
    } on FileSystemException {
      // Not empty after all, or gone: the next sweep tries again.
    }
  }
  return swept;
}
