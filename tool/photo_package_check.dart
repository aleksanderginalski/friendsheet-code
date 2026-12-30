// The "Dotyka danych" gate of ISSUE-018 on a PC, with the app's own code, and the measurement of H3 — how large one
// backup gets with the author's real photos:
//
//   dart run tool/photo_package_check.dart <copy.json> <list.csv> <folder with photos> <work folder>
//
// The work folder must be outside every repo (friendsheet-agents personal-data.md): the prepared photos, a database, a
// backup with a throw-away key and its opened copy stand there for the time of the check and are deleted at the end.
// The photos and the list are only read; no decision of the author is made or changed.
//
// The gate (vault ISSUE-018 → When the task touches data): a package of every photo the list ties to a meeting is
// built and loaded; the plan's numbers agree with the package's; a loading broken in the middle leaves the data as it
// was; loaded, every photo stands at its meeting and in its file; the same package again adds nothing; the import then
// refuses; a backup opened again has the same fingerprint; "Cofnij" and the sweep bring back the fingerprint of the
// import, and the import goes on. It prints numbers and short fingerprints only. Exit code 0 only when all agrees.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/packages/photo_package.dart';
import 'package:friendsheet/packages/photo_package_loader.dart';
import 'package:friendsheet/photos/photo_store.dart';

import 'photo_check.dart' show OpenedBackup, backupAndOpen, gaplessPositions;
import 'photo_folder.dart' show isInsideRepo;
import 'photo_folder/package_builder.dart';
import 'photo_folder/photo_folder.dart';

Future<void> main(List<String> args) async {
  if (args.length != 4) {
    stderr.writeln(
      'usage: dart run tool/photo_package_check.dart <copy.json> <list.csv> <folder with photos> <work folder>',
    );
    exitCode = 64;
    return;
  }
  if (isInsideRepo(Directory(args[3]))) {
    stderr.writeln('<work folder> must be outside the repo (personal-data.md)');
    exitCode = 64;
    return;
  }
  exitCode =
      await runPhotoPackageCheck(
        copy: File(args[0]),
        list: File(args[1]),
        photos: Directory(args[2]),
        folder: Directory(args[3]),
        out: stdout,
      )
      ? 0
      : 1;
}

Future<bool> runPhotoPackageCheck({
  required File copy,
  required File list,
  required Directory photos,
  required Directory folder,
  required StringSink out,
}) async {
  bool ok = true;
  bool check(String what, bool passed) {
    out.writeln('${passed ? 'OK      ' : 'NIEZGODNE'} $what');
    ok &= passed;
    return passed;
  }

  final Directory work = Directory('${folder.path}/paczka-check');
  if (work.existsSync()) work.deleteSync(recursive: true);
  work.createSync(recursive: true);
  final DataLocation location = DataLocation.inDirectory(
    Directory('${work.path}/dane')..createSync(),
  );
  final Directory mediaDir = location.mediaDir;
  final Directory staging = Directory('${work.path}/rozpakowana');
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  final FileImportMemory memory = FileImportMemory(location);
  String mb(int bytes) => (bytes / 1e6).toStringAsFixed(1);
  String seconds(Stopwatch w) =>
      (w.elapsedMilliseconds / 1000).toStringAsFixed(1);
  Future<String> fingerprint() async =>
      (await readDataState(db, mediaDir: mediaDir)).fingerprint;

  try {
    // The decisions file stays out of it: the work folder has none, so nothing the author decided is read or written.
    final PhotoFolder source = await PhotoFolder.open(
      copy: copy,
      list: list,
      photos: photos,
      output: work,
    );
    final List<({File file, String meetingLegacyId})> sure = source.chosen();
    final List<({File file, String meetingLegacyId})> all = source.chosen(
      proposedToo: true,
    );
    int original = 0;
    for (final (:File file, meetingLegacyId: _) in all) {
      original += file.lengthSync();
    }
    out.writeln(
      'Zdjęcia w spisie i w folderze: ${source.photos.length}, bez pliku ${source.missingFiles}, poza spisem '
      '${source.unlistedFiles}; pewne ${sure.length}, z proponowanym spotkaniem ${all.length}.',
    );
    final Stopwatch building = Stopwatch()..start();
    final BuiltPackage built = await buildPhotoPackage(
      all,
      work,
      now: DateTime.now(),
      workers: 6,
    );
    out.writeln(
      'Paczka: ${built.photos} zdjęć, ${mb(built.file.lengthSync())} MB (oryginały ${mb(original)} MB), '
      '${seconds(building)} s; nieczytelne ${built.unreadable}, powtórzone przy tym samym spotkaniu '
      '${all.length - built.photos - built.unreadable}.',
    );

    if (!check(
      'import do bazy w pamięci',
      (await importCopyFile(db, copy, memory: memory)).imported,
    )) {
      return false;
    }
    final String start = await fingerprint();
    out.writeln('Odcisk po imporcie: ${start.substring(0, 16)}');

    Future<OpenedPhotoPackage> open() => openPhotoPackage(built.file, staging);
    OpenedPhotoPackage opened = await open();
    final PhotoPackagePlan plan = await planPhotoPackage(db, opened.photos);
    check(
      'podsumowanie: ${plan.photoCount} zdjęć do ${plan.meetings.length} spotkań, już ${plan.already}, bez spotkania ${plan.withoutMeeting}',
      plan.photoCount == built.photos &&
          plan.already == 0 &&
          plan.withoutMeeting == 0,
    );

    // Broken off after half of the meetings: no row, and the files wait for the sweep.
    int done = 0;
    bool broken = false;
    try {
      await addPhotoPackage(
        db,
        mediaDir,
        opened,
        afterStep: (step) async {
          if (step == 'meeting' && ++done > plan.meetings.length ~/ 2) {
            throw StateError('przerwane');
          }
        },
      );
    } on StateError {
      broken = true;
    }
    final int left = (await db.select(db.media).get()).length;
    await sweepOrphanMedia(
      db,
      mediaDir,
      now: DateTime.now().add(const Duration(hours: 2)),
    );
    check(
      'przerwane w połowie: wierszy $left, po sprzątaniu odcisk jak po imporcie',
      broken && left == 0 && await fingerprint() == start,
    );

    opened = await open();
    final Stopwatch adding = Stopwatch()..start();
    final PackageAddition added = await addPhotoPackage(db, mediaDir, opened);
    out.writeln('Dodanie do dziennika: ${seconds(adding)} s');
    final List<MediaFile> rows = await db.select(db.media).get();
    check(
      'dodane ${added.photoCount} z ${built.photos}, wierszy ${rows.length}, plików ${listMediaFiles(mediaDir).length}, pozycje bez dziur',
      added.photoCount == built.photos &&
          rows.length == listMediaFiles(mediaDir).length &&
          rows.every(
            (m) => File('${mediaDir.path}/${m.relativePath}').existsSync(),
          ) &&
          await gaplessPositions(db),
    );
    final String withPhotos = await fingerprint();
    check('odcisk ze zdjęciami inny', withPhotos != start);

    final PackageAddition again = await addPhotoPackage(
      db,
      mediaDir,
      await open(),
    );
    check(
      'ta sama paczka drugi raz: dodane ${again.photoCount}, ten sam odcisk',
      again.photoCount == 0 && await fingerprint() == withPhotos,
    );
    check(
      'import ze starej aplikacji odmawia',
      !(await importCopyFile(db, copy, memory: memory)).imported &&
          await fingerprint() == withPhotos,
    );

    final Stopwatch backing = Stopwatch()..start();
    final OpenedBackup backup = await backupAndOpen(
      db,
      mediaDir,
      work,
      now: DateTime.now(),
    );
    out.writeln(
      'H3 — jedna kopia ze zdjęciami: ${mb(backup.bytes)} MB; zapis i otwarcie na komputerze ${seconds(backing)} s',
    );
    check(
      'kopia otwarta: zdjęć ${backup.photos}, odcisk ${backup.fingerprint.substring(0, 16)} = ${withPhotos.substring(0, 16)}',
      backup.photos == rows.length &&
          backup.fingerprint == withPhotos &&
          backup.manifestFingerprint == withPhotos,
    );

    await undoPhotoPackage(db, added);
    await sweepOrphanMedia(
      db,
      mediaDir,
      now: DateTime.now().add(const Duration(hours: 2)),
    );
    check(
      '„Cofnij” i sprzątanie: odcisk jak po imporcie, import znów przechodzi',
      await fingerprint() == start &&
          (await importCopyFile(db, copy, memory: memory)).imported,
    );
  } finally {
    await db.close();
    if (work.existsSync()) work.deleteSync(recursive: true);
  }
  out.writeln(ok ? 'WYNIK: OK' : 'WYNIK: NIEZGODNE');
  return ok;
}
