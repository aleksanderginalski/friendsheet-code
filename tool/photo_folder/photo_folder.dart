import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';

import 'photo_list.dart';

// The folder, the list, the journal and what the author decided, together (ISSUE-018): which photo goes to which
// meeting. Decisions are kept in `decyzje-zdjec.json` in the output folder, written after every one of them.

/// A meeting as the approval page shows it.
class FolderMeeting {
  const FolderMeeting({
    required this.legacyId,
    required this.day,
    required this.name,
    required this.people,
  });

  final String legacyId;
  final String day;
  final String name;
  final List<String> people;
}

/// What the author said about one photo.
sealed class Decision {
  const Decision();
}

class GoesTo extends Decision {
  const GoesTo(this.meetingId);

  final String meetingId;
}

class Skipped extends Decision {
  const Skipped();
}

class PhotoFolder {
  PhotoFolder._({
    required this.directory,
    required this.photos,
    required this.meetings,
    required this.decisionsFile,
    required this.missingFiles,
    required this.unlistedFiles,
  });

  final Directory directory;
  final List<ListedPhoto> photos;

  /// By the id from the first version.
  final Map<String, FolderMeeting> meetings;
  final File decisionsFile;

  /// Rows of the list without a file, and pictures in the folder the list does not know.
  final int missingFiles;
  final int unlistedFiles;
  final Map<String, Decision> _decisions = {};

  static const String decisionsName = 'decyzje-zdjec.json';

  static Future<PhotoFolder> open({
    required File copy,
    required File list,
    required Directory photos,
    required Directory output,
  }) async {
    final List<ListedPhoto> listed = readPhotoList(await list.readAsBytes());
    final Set<String> names = {
      for (final FileSystemEntity e in photos.listSync())
        if (e is File) e.uri.pathSegments.last,
    };
    final List<ListedPhoto> present = [
      for (final ListedPhoto p in listed)
        // A name with a folder in it would lead outside the folder.
        if (names.contains(p.file)) p,
    ];
    final Set<String> inList = {for (final ListedPhoto p in listed) p.file};
    final RegExp picture = RegExp(
      r'\.(jpe?g|png|heic|webp)$',
      caseSensitive: false,
    );
    final PhotoFolder folder = PhotoFolder._(
      directory: photos,
      photos: present,
      meetings: await _readMeetings(copy),
      decisionsFile: File('${output.path}/$decisionsName'),
      missingFiles: listed.length - present.length,
      unlistedFiles: names
          .where((n) => picture.hasMatch(n) && !inList.contains(n))
          .length,
    );
    await folder._loadDecisions();
    return folder;
  }

  /// A sure photo is sure only while its meeting is where the list saw it.
  Certainty certaintyOf(ListedPhoto photo) {
    final FolderMeeting? meeting = meetings[photo.meetingId];
    if (meeting == null) return Certainty.unknown;
    return photo.certainty == Certainty.sure && meeting.day != photo.meetingDay
        ? Certainty.proposed
        : photo.certainty;
  }

  Decision? decisionOf(ListedPhoto photo) => _decisions[photo.file];

  /// The meeting [photo] goes to: the author's word first, then the list — only when it is sure.
  String? targetOf(ListedPhoto photo) => switch (decisionOf(photo)) {
    GoesTo(:final String meetingId) => meetingId,
    Skipped() => null,
    null => certaintyOf(photo) == Certainty.sure ? photo.meetingId : null,
  };

  /// The photos of the package, each with its meeting, in the order they will stand there: by day, then by name.
  List<({File file, String meetingLegacyId})> chosen({
    bool proposedToo = false,
  }) {
    final List<ListedPhoto> ordered = [...photos]
      ..sort((a, b) {
        final int byDay = (a.day ?? '').compareTo(b.day ?? '');
        return byDay != 0 ? byDay : a.file.compareTo(b.file);
      });
    return [
      for (final ListedPhoto p in ordered)
        if (targetOf(p) ??
                (proposedToo && decisionOf(p) == null
                    ? (meetings.containsKey(p.meetingId) ? p.meetingId : null)
                    : null)
            case final String meeting)
          (file: fileOf(p), meetingLegacyId: meeting),
    ];
  }

  File fileOf(ListedPhoto photo) => File('${directory.path}/${photo.file}');

  Future<void> decide(ListedPhoto photo, Decision? decision) async {
    if (decision case GoesTo(
      :final String meetingId,
    ) when !meetings.containsKey(meetingId)) {
      throw ArgumentError('unknown meeting');
    }
    if (decision == null) {
      _decisions.remove(photo.file);
    } else {
      _decisions[photo.file] = decision;
    }
    await decisionsFile.parent.create(recursive: true);
    final File temporary = File('${decisionsFile.path}.czesc');
    await temporary.writeAsString(
      const JsonEncoder.withIndent(' ').convert({
        for (final MapEntry<String, Decision> e in _decisions.entries)
          e.key: switch (e.value) {
            GoesTo(:final String meetingId) => meetingId,
            Skipped() => null,
          },
      }),
      flush: true,
    );
    if (await decisionsFile.exists()) await decisionsFile.delete();
    await temporary.rename(decisionsFile.path);
  }

  Future<void> _loadDecisions() async {
    if (!await decisionsFile.exists()) return;
    final Object? json = jsonDecode(await decisionsFile.readAsString());
    if (json is! Map<String, Object?>) return;
    for (final MapEntry<String, Object?> e in json.entries) {
      switch (e.value) {
        case null:
          _decisions[e.key] = const Skipped();
        // A meeting deleted since: the photo waits for a decision again.
        case final String id when meetings.containsKey(id):
          _decisions[e.key] = GoesTo(id);
      }
    }
  }
}

/// The meetings of the first version's copy, read with the app's own import into a database in memory.
Future<Map<String, FolderMeeting>> _readMeetings(File copy) async {
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  try {
    final ImportReport report = await importCopyFile(
      db,
      copy,
      memory: InMemoryImportMemory(),
    );
    if (!report.imported) {
      throw const PhotoListException('kopia dziennika się nie wczytała');
    }
    final Map<int, List<String>> people = {};
    for (final row
        in await db
            .customSelect(
              'SELECT mp.meeting_id AS m, p.first_name AS f, p.last_name AS l FROM meeting_persons mp '
              'JOIN persons p ON p.id = mp.person_id ORDER BY mp.meeting_id, mp.position',
            )
            .get()) {
      (people[row.read<int>('m')] ??= []).add(
        '${row.read<String>('f')} ${row.readNullable<String>('l') ?? ''}'
            .trim(),
      );
    }
    return {
      for (final Meeting m in await db.select(db.meetings).get())
        if (m.legacyId != null)
          m.legacyId!: FolderMeeting(
            legacyId: m.legacyId!,
            day: m.day,
            name: m.name.trim(),
            people: people[m.id] ?? const [],
          ),
    };
  } finally {
    await db.close();
  }
}
