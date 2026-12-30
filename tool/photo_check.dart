// The "Dotyka danych" gate of ISSUE-017 on a PC, with the app's own code:
//
//   dart run tool/photo_check.dart <path to firebase-konto.json> <folder>
//
// <folder> must be outside every repo (friendsheet-agents/.claude/rules/personal-data.md): the tool writes there the
// made-up photo files, `import.json` (a fingerprint), the snapshot of the database and the encrypted test backup with
// its opened copy — the last two hold the author's data — and deletes all of it at the end. The database itself lives
// in memory. The photos are made up: a few bytes each, never a picture of anyone (the data path does not decode them).
//
// The gate (vault ISSUE-017 → When the task touches data): every meeting and every person gets a photo; the import
// refuses, counting each photo once; every photo deleted and put back, every meeting with its photo deleted and put
// back — each time the fingerprint of before; a person with a photo is not deleted; the sweep takes exactly the old
// files without a row; a backup written and opened again gives the same fingerprint and the same files; with every
// photo deleted and swept the fingerprint is the import's again and the import goes on. It prints numbers and short
// fingerprints — never a name — because its output may enter a Claude session and goes into the task's Verification.
// Exit code 0 only when all agrees.
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:friendsheet/backup/age/age.dart';
import 'package:friendsheet/backup/backup_archive.dart';
import 'package:friendsheet/backup/tar_reader.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/firebase_copy.dart' show ImportProblem;
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/meetings/deletion.dart';
import 'package:friendsheet/persons/person_writer.dart';
import 'package:friendsheet/photos/photo_preparer.dart';
import 'package:friendsheet/photos/photo_store.dart';
import 'package:sqlite3/sqlite3.dart';

Future<void> main(List<String> args) async {
  if (args.length != 2) {
    stderr.writeln(
      'usage: dart run tool/photo_check.dart <copy.json> <folder>',
    );
    exitCode = 64;
    return;
  }
  final Directory folder = Directory(args[1]);
  final String here = Directory.current.absolute.path.toLowerCase();
  if (folder.absolute.path.toLowerCase().startsWith(here)) {
    stderr.writeln('<folder> must be outside the repo (personal-data.md)');
    exitCode = 64;
    return;
  }
  exitCode = await runPhotoCheck(File(args[0]), folder, stdout) ? 0 : 1;
}

/// A [PhotoPreparer] that writes a few made-up bytes — different for every photo — instead of a picture.
class MadeUpPreparer implements PhotoPreparer {
  int _n = 0;

  @override
  Future<void> prepare(File source, File target) async {
    final int n = _n++;
    await target.writeAsBytes(
      Uint8List.fromList([
        0xFF, 0xD8, // looks like the start of a JPEG; nothing reads it
        ...List<int>.generate(2048, (i) => (n * 31 + i * 7) & 0xFF),
      ]),
    );
  }
}

/// Runs the whole gate on [copy] in [folder], writing the report to [out]; whether everything agrees.
Future<bool> runPhotoCheck(File copy, Directory folder, StringSink out) async {
  bool ok = true;
  bool check(String what, bool passed) {
    out.writeln('${passed ? 'OK      ' : 'NIEZGODNE'} $what');
    ok &= passed;
    return passed;
  }

  final Directory work = Directory('${folder.path}/photo-check');
  if (work.existsSync()) work.deleteSync(recursive: true);
  work.createSync(recursive: true);
  final DataLocation location = DataLocation.inDirectory(
    Directory('${work.path}/dane')..createSync(),
  );
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  final FileImportMemory memory = FileImportMemory(location);
  final Directory mediaDir = location.mediaDir;
  DateTime now = DateTime.now();
  final PhotoStore store = PhotoStore(
    database: db,
    mediaDir: mediaDir,
    stagingDir: Directory('${work.path}/staging'),
    preparer: MadeUpPreparer(),
    clock: () => now,
  );
  final File picked = File('${work.path}/wybrane.jpg')
    ..writeAsBytesSync(const [0]);

  // The fingerprint with the photos as they are, every file read once (the files do not change between deletions).
  Map<String, List<int>> digests = const {};
  Future<void> rehash() async =>
      digests = await digestMediaFiles(mediaDir, listMediaFiles(mediaDir));
  Future<String> fingerprint() async => (await readDataState(
    db,
    mediaDir: mediaDir,
    mediaDigests: digests,
  )).fingerprint;

  try {
    final ImportReport report = await importCopyFile(db, copy, memory: memory);
    if (!check('import do bazy w pamięci', report.imported)) {
      for (final ImportProblem p in report.problems) {
        out.writeln('  $p');
      }
      return false;
    }
    final String start = await memory.fingerprintOf(db);
    out.writeln('Odcisk po imporcie: ${start.substring(0, 16)}');
    final List<int> meetings = [
      for (final Meeting m in await db.select(db.meetings).get()) m.id,
    ];
    final List<int> persons = [
      for (final Person p in await db.select(db.persons).get()) p.id,
    ];
    out.writeln('Spotkania: ${meetings.length}, osoby: ${persons.length}');

    // 1. Every meeting and every person gets a photo.
    final Map<int, int> meetingPhoto = {}, personPhoto = {};
    for (final int id in meetings) {
      meetingPhoto[id] = await store.add(MeetingPhotos(id), picked);
    }
    for (final int id in persons) {
      personPhoto[id] = await store.add(PersonPhotos(id), picked);
    }
    final int photos = meetings.length + persons.length;
    final List<MediaFile> rows = await db.select(db.media).get();
    check(
      'zdjęcia: wiersze ${rows.length}, pliki ${listMediaFiles(mediaDir).length}, oczekiwane $photos',
      rows.length == photos && listMediaFiles(mediaDir).length == photos,
    );
    check(
      'każdy wiersz ma swój plik',
      rows.every(
        (m) => File('${mediaDir.path}/${m.relativePath}').existsSync(),
      ),
    );
    check('pozycje 0, 1, 2… bez dziur', await gaplessPositions(db));
    await rehash();
    final String withPhotos = await fingerprint();
    check('odcisk po dodaniu inny', withPhotos != start);

    // 2. The import refuses and changes nothing; a photo counts once.
    final ImportReport refused = await importCopyFile(db, copy, memory: memory);
    check(
      'import odmawia ($photos wpisów — każde zdjęcie raz)',
      !refused.imported &&
          refused.problems.any((p) => p.message == madeHereMessage(photos)) &&
          await fingerprint() == withPhotos,
    );

    // 3. Every photo deleted and put back.
    int same = 0;
    for (final MapEntry<int, int> e in meetingPhoto.entries) {
      final PhotoDeletion d = await deletePhoto(
        db,
        MeetingPhotos(e.key),
        e.value,
      );
      await restorePhoto(db, mediaDir, d);
      if (await fingerprint() == withPhotos) same++;
    }
    for (final MapEntry<int, int> e in personPhoto.entries) {
      final PhotoDeletion d = await deletePhoto(
        db,
        PersonPhotos(e.key),
        e.value,
      );
      await restorePhoto(db, mediaDir, d);
      if (await fingerprint() == withPhotos) same++;
    }
    check(
      'zdjęcie usunięte i przywrócone: ten sam odcisk $same z $photos',
      same == photos,
    );

    // 4. Every meeting with its photo deleted and put back.
    same = 0;
    for (final int id in meetings) {
      final MeetingSnapshot taken = await deleteMeeting(db, id);
      if (taken.photos.length != 1) continue;
      await restoreMeeting(db, taken, mediaDir: mediaDir);
      if (await fingerprint() == withPhotos) same++;
    }
    check(
      'spotkanie ze zdjęciem usunięte i przywrócone: ten sam odcisk $same z ${meetings.length}',
      same == meetings.length,
    );

    // 5. A person with a photo is not deleted.
    int refusedPersons = 0;
    for (final int id in persons) {
      try {
        await deletePerson(db, id);
      } on PersonHasLinks {
        refusedPersons++;
      }
    }
    check(
      'osoba ze zdjęciem — odmowa usunięcia $refusedPersons z ${persons.length}',
      refusedPersons == persons.length && await fingerprint() == withPhotos,
    );

    // 6. The sweep: an old file without a row goes, a young one stays, a file with a row never.
    final File oldOrphan = File(
      '${mediaDir.path}/$photoFolder/sierota-stara.jpg',
    )..writeAsBytesSync(const [1, 2, 3]);
    await oldOrphan.setLastModified(now.subtract(const Duration(hours: 2)));
    final File youngOrphan = File(
      '${mediaDir.path}/$photoFolder/sierota-mloda.jpg',
    )..writeAsBytesSync(const [4, 5, 6]);
    await youngOrphan.setLastModified(now);
    final int swept = await sweepOrphanMedia(db, mediaDir, now: now);
    check(
      'sprzątanie: zabrane $swept (oczekiwane 1), młody plik został, pliki z wierszem: ${listMediaFiles(mediaDir).length - 1} z $photos',
      swept == 1 &&
          !oldOrphan.existsSync() &&
          youngOrphan.existsSync() &&
          listMediaFiles(mediaDir).length == photos + 1,
    );
    youngOrphan.deleteSync();
    await rehash();
    check('odcisk po sprzątaniu = przed', await fingerprint() == withPhotos);

    // 7. A backup written and opened again.
    final OpenedBackup backup = await backupAndOpen(
      db,
      mediaDir,
      work,
      now: now,
    );
    check(
      'kopia: odcisk w manifeście = odcisk danych',
      backup.manifestFingerprint == withPhotos,
    );
    check(
      'kopia otwarta: zdjęć ${backup.photos} z $photos, odcisk ${backup.fingerprint.substring(0, 16)} = ${withPhotos.substring(0, 16)}',
      backup.photos == photos && backup.fingerprint == withPhotos,
    );
    check(
      'kopia otwarta: te same SHA-256 plików',
      sameDigests(backup.digests, digests),
    );

    // 8. Every photo deleted and swept: the import's fingerprint again, and the import goes on.
    for (final MapEntry<int, int> e in meetingPhoto.entries) {
      await deletePhoto(db, MeetingPhotos(e.key), e.value);
    }
    for (final MapEntry<int, int> e in personPhoto.entries) {
      await deletePhoto(db, PersonPhotos(e.key), e.value);
    }
    now = now.add(const Duration(hours: 2));
    await sweepOrphanMedia(db, mediaDir, now: now);
    digests = const {};
    check(
      'wszystkie zdjęcia usunięte i posprzątane: odcisk = po imporcie',
      await memory.fingerprintOf(db) == start,
    );
    final ImportReport again = await importCopyFile(db, copy, memory: memory);
    check(
      'import znów przechodzi',
      again.imported && await memory.fingerprintOf(db) == start,
    );
  } finally {
    await db.close();
    if (work.existsSync()) work.deleteSync(recursive: true);
  }
  out.writeln(ok ? 'WYNIK: OK' : 'WYNIK: NIEZGODNE');
  return ok;
}

/// What came out of a backup of [db] written and opened again.
class OpenedBackup {
  const OpenedBackup({
    required this.bytes,
    required this.manifestFingerprint,
    required this.fingerprint,
    required this.photos,
    required this.digests,
  });

  /// The size of the encrypted file.
  final int bytes;
  final String manifestFingerprint;

  /// Of the opened data.
  final String fingerprint;
  final int photos;
  final Map<String, List<int>> digests;
}

/// Writes an encrypted backup of [db] with [mediaDir] into [work] with the app's own code and opens it again with a
/// throw-away key (also tool/photo_package_check.dart).
Future<OpenedBackup> backupAndOpen(
  FriendsheetDatabase db,
  Directory mediaDir,
  Directory work, {
  required DateTime now,
}) async {
  final File snapshot = File('${work.path}/migawka.db');
  await db.customStatement('VACUUM INTO ?', [snapshot.path]);
  final X25519Identity identity = X25519Identity.generate();
  final File backup = File('${work.path}/kopia.age');
  final BackupManifest manifest = await writeEncryptedBackup(
    snapshot: snapshot,
    days: const [],
    mediaDir: mediaDir,
    recipient: identity.recipient,
    output: backup,
    createdAt: now.toUtc(),
  );
  final Directory opened = Directory('${work.path}/otwarta')..createSync();
  final List<TarEntry> entries = await extractTar(
    ageDecrypt(backup.openRead(), [identity]).transform(gzip.decoder),
    opened,
    maxBytes: 1 << 34,
  );
  final Database raw = sqlite3.open(
    '${opened.path}/$backupDatabaseName',
    mode: OpenMode.readOnly,
  );
  final ReadOnlyDatabase restored = ReadOnlyDatabase(
    NativeDatabase.opened(raw),
    raw.userVersion,
  );
  final Directory openedMedia = Directory('${opened.path}/media');
  final Map<String, List<int>> digests = await digestMediaFiles(
    openedMedia,
    listMediaFiles(openedMedia),
  );
  final String fingerprint = (await readDataState(
    restored,
    mediaDir: openedMedia,
    mediaDigests: digests,
  )).fingerprint;
  await restored.close();
  return OpenedBackup(
    bytes: await backup.length(),
    manifestFingerprint: manifest.dataFingerprint,
    fingerprint: fingerprint,
    photos: entries.where((e) => e.path.startsWith(backupMediaPrefix)).length,
    digests: digests,
  );
}

/// Whether every meeting's and person's photos stand at 0, 1, 2… without gaps.
Future<bool> gaplessPositions(FriendsheetDatabase db) async {
  for (final String sql in const [
    'SELECT meeting_id AS o, COUNT(*) AS n, MIN(position) AS lo, MAX(position) AS hi FROM meeting_media GROUP BY meeting_id',
    'SELECT person_id AS o, COUNT(*) AS n, MIN(position) AS lo, MAX(position) AS hi FROM person_media GROUP BY person_id',
  ]) {
    for (final r in await db.customSelect(sql).get()) {
      if (r.read<int>('lo') != 0 || r.read<int>('hi') != r.read<int>('n') - 1) {
        return false;
      }
    }
  }
  return true;
}

/// The same files with the same content.
bool sameDigests(Map<String, List<int>> a, Map<String, List<int>> b) {
  if (a.length != b.length) return false;
  for (final MapEntry<String, List<int>> e in a.entries) {
    final List<int>? other = b[e.key];
    if (other == null || other.length != e.value.length) return false;
    for (int i = 0; i < other.length; i++) {
      if (other[i] != e.value[i]) return false;
    }
  }
  return true;
}
