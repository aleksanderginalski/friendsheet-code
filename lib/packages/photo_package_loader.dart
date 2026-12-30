import 'dart:io';

import 'package:drift/drift.dart';

import '../data/database.dart';
import '../photos/photo_store.dart';
import 'photo_package.dart';

// Adding a photo package to the journal (ISSUE-018, vault ADR-006). The order that keeps every backup whole is the one
// of ADR-005: the files go into `media/` first, then one transaction writes all the rows. Interrupted anywhere, the data
// is as it was, and the same package can be loaded again: a photo's name comes from its content, so what is already
// there is recognised.

/// A meeting of the journal that gets photos from the package.
class PackageMeeting {
  const PackageMeeting({
    required this.id,
    required this.name,
    required this.day,
    required this.photos,
  });

  final int id;
  final String name;

  /// `YYYY-MM-DD`.
  final String day;

  /// Only those it does not have yet.
  final List<PackagePhoto> photos;
}

/// What loading a package would do — the summary the author agrees to (05_DESIGN/paczka-z-komputera.md #K3–#K5).
class PhotoPackagePlan {
  const PhotoPackagePlan({
    required this.meetings,
    required this.already,
    required this.withoutMeeting,
  });

  /// Newest first, as the list of meetings.
  final List<PackageMeeting> meetings;

  /// Photos that already are at their meetings.
  final int already;

  /// Photos whose meeting is not in the journal.
  final int withoutMeeting;

  int get photoCount => meetings.fold(0, (sum, m) => sum + m.photos.length);
}

/// What [addPhotoPackage] added, for "Cofnij".
class PackageAddition {
  const PackageAddition(this.links);

  final List<({int meetingId, int mediaId})> links;

  int get photoCount => links.length;
}

String _keptPath(PackagePhoto photo) => '$photoFolder/${photo.file}';

/// Compares [photos] with the journal; writes nothing.
Future<PhotoPackagePlan> planPhotoPackage(
  FriendsheetDatabase db,
  List<PackagePhoto> photos,
) async {
  final Map<String, Meeting> byLegacyId = {
    for (final Meeting m in await db.select(db.meetings).get())
      if (m.legacyId != null) m.legacyId!: m,
  };
  final Set<(int, String)> present = {
    for (final QueryRow r
        in await db
            .customSelect(
              'SELECT l.meeting_id, m.relative_path FROM meeting_media l JOIN media m ON m.id = l.media_id',
              readsFrom: {db.meetingMedia, db.media},
            )
            .get())
      (r.read<int>('meeting_id'), r.read<String>('relative_path')),
  };
  final Map<int, List<PackagePhoto>> toAdd = {};
  int already = 0;
  int withoutMeeting = 0;
  for (final PackagePhoto photo in photos) {
    final Meeting? meeting = byLegacyId[photo.meetingLegacyId];
    if (meeting == null) {
      withoutMeeting++;
    } else if (!present.add((meeting.id, _keptPath(photo)))) {
      already++;
    } else {
      (toAdd[meeting.id] ??= []).add(photo);
    }
  }
  final List<PackageMeeting> meetings =
      [
        for (final Meeting m in byLegacyId.values)
          if (toAdd[m.id] case final List<PackagePhoto> list)
            PackageMeeting(id: m.id, name: m.name, day: m.day, photos: list),
      ]..sort((a, b) {
        final int byDay = b.day.compareTo(a.day);
        return byDay != 0 ? byDay : b.id.compareTo(a.id);
      });
  return PhotoPackagePlan(
    meetings: meetings,
    already: already,
    withoutMeeting: withoutMeeting,
  );
}

/// Adds the photos of [opened] the journal does not have yet: files first, then every row in one transaction. Call it
/// under the data lock. The unpacked photos move away from [opened]. [afterStep] lets a test fail half-way.
Future<PackageAddition> addPhotoPackage(
  FriendsheetDatabase db,
  Directory mediaDir,
  OpenedPhotoPackage opened, {
  DateTime Function() clock = DateTime.now,
  Future<void> Function(String step)? afterStep,
}) async {
  final PhotoPackagePlan plan = await planPhotoPackage(db, opened.photos);
  final Directory folder = Directory('${mediaDir.path}/$photoFolder');
  await folder.create(recursive: true);
  for (final PackageMeeting meeting in plan.meetings) {
    for (final PackagePhoto photo in meeting.photos) {
      final File target = File('${mediaDir.path}/${_keptPath(photo)}');
      final File source = opened.fileOf(photo);
      // The same photo at two meetings moves once; a file left by an interrupted loading has the same bytes.
      if (await source.exists()) await source.rename(target.path);
      // "Now", so the sweep of files without a row spares it until its row exists (ADR-005 point 4).
      await target.setLastModified(clock());
    }
  }
  await afterStep?.call('files');
  return db.transaction(() async {
    final List<({int meetingId, int mediaId})> links = [];
    for (final PackageMeeting meeting in plan.meetings) {
      int position =
          (await db
                  .customSelect(
                    'SELECT COALESCE(MAX(position), -1) + 1 AS next FROM meeting_media WHERE meeting_id = ?',
                    variables: [Variable.withInt(meeting.id)],
                  )
                  .getSingle())
              .read<int>('next');
      for (final PackagePhoto photo in meeting.photos) {
        final String path = _keptPath(photo);
        final MediaFile? existing = await (db.select(
          db.media,
        )..where((m) => m.relativePath.equals(path))).getSingleOrNull();
        final int mediaId =
            existing?.id ??
            await db
                .into(db.media)
                .insert(MediaCompanion.insert(relativePath: path));
        // The foreign key refuses a meeting deleted meanwhile, and the whole package with it.
        await db
            .into(db.meetingMedia)
            .insert(
              MeetingMediaCompanion.insert(
                meetingId: meeting.id,
                mediaId: mediaId,
                position: position++,
              ),
              mode: InsertMode.insertOrAbort,
            );
        links.add((meetingId: meeting.id, mediaId: mediaId));
      }
      await afterStep?.call('meeting');
    }
    return PackageAddition(links);
  });
}

/// "Cofnij": takes everything [addition] put in, in one transaction. A photo deleted by hand meanwhile is skipped. The
/// files go with the sweep, like after deleting one photo.
Future<void> undoPhotoPackage(
  FriendsheetDatabase db,
  PackageAddition addition,
) => db.transaction(() async {
  for (final (:int meetingId, :int mediaId) in addition.links.reversed) {
    try {
      await deletePhoto(db, MeetingPhotos(meetingId), mediaId);
    } on PhotoNotFound {
      // Gone already.
    }
  }
});
