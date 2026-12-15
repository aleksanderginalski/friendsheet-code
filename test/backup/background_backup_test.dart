import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/backup/age/age.dart';
import 'package:friendsheet/backup/background.dart';
import 'package:friendsheet/backup/background_backup.dart';
import 'package:friendsheet/backup/backup_archive.dart';
import 'package:friendsheet/backup/backup_settings.dart';
import 'package:friendsheet/backup/data_stamp.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/backup_fakes.dart';

// ISSUE-006 AC-1: the background run (as Grobing's ISSUE-010) — what ends it before the database opens, one backup per
// session of work, a failure retried, and the data stamp it decides with. The data is a database file, as on the
// phone; made-up rows only.
void main() {
  late Directory tmp;
  late Directory dataDir;
  late DataLocation location;
  late FakeBackupDocuments drive;
  late FakeDataLock lock;
  late X25519Identity identity;
  late DateTime now;

  final String uri = FakeBackupDocuments.uriOf(backupFileName);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('friendsheet_background_');
    dataDir = Directory('${tmp.path}/data')..createSync();
    location = DataLocation.inDirectory(dataDir);
    drive = FakeBackupDocuments(Directory('${tmp.path}/drive'));
    lock = FakeDataLock();
    identity = X25519Identity.generate();
    now = DateTime(2026, 12, 15, 12);
    // A database file at the app's schema version, with one made-up row.
    final FriendsheetDatabase db = FriendsheetDatabase.atFile(
      location.databaseFile,
    );
    await db.customStatement(
      "INSERT INTO persons (first_name, created_at) VALUES ('Testowa', '2026-12-15T10:00:00.000000Z')",
    );
    await db.close();
  });
  tearDown(() => tmp.delete(recursive: true));

  BackupSettingsStore settings() =>
      BackupSettingsStore(File('${dataDir.path}/backup.json'));

  Future<void> configure({String? stamp}) async {
    drive.fileFor(uri).createSync(recursive: true);
    drive.kept.add(uri);
    await settings().write(
      BackupSettings(
        recipient: identity.recipient.encode(),
        documentUri: uri,
        lastSuccessStamp: stamp,
      ),
    );
  }

  /// The data last changed [ago] before [now].
  void changedAgo(Duration ago) =>
      location.databaseFile.setLastModifiedSync(now.subtract(ago));

  Future<BackgroundRun> run({
    DateTime? firstChangeAt,
    int schemaVersion = FriendsheetDatabase.currentSchemaVersion,
  }) => runBackgroundBackup(
    dataDir: dataDir,
    workDir: Directory('${tmp.path}/cache/backup'),
    lock: lock,
    documents: drive,
    firstChangeAt: firstChangeAt ?? now.subtract(const Duration(minutes: 15)),
    schemaVersion: schemaVersion,
    clock: () => now,
  );

  void writeRow(String name) {
    final Database raw = sqlite3.open(location.databaseFile.path);
    raw.execute(
      "INSERT INTO persons (first_name, created_at) VALUES (?, '2026-12-15T11:00:00.000000Z')",
      [name],
    );
    raw.close();
  }

  group('the data stamp', () {
    test('opening, reading, VACUUM INTO and closing leave it alone', () async {
      final String before = await dataStamp(location);
      final FriendsheetDatabase db = FriendsheetDatabase.atFile(
        location.databaseFile,
      );
      await db.customSelect('SELECT COUNT(*) FROM persons').get();
      await db.customStatement('VACUUM INTO ?', ['${tmp.path}/migawka.db']);
      await db.close();
      expect(await dataStamp(location), before);
    });

    test('a committed write changes it', () async {
      final String before = await dataStamp(location);
      writeRow('Przykładek');
      expect(await dataStamp(location), isNot(before));
    });

    test('the day states and backup.json are not data', () async {
      final String before = await dataStamp(location);
      Directory('${dataDir.path}/history').createSync();
      File('${dataDir.path}/history/2026-12-15.db').writeAsStringSync('stan');
      await configure();
      expect(await dataStamp(location), before);
    });

    test('a photo added changes it', () async {
      final String before = await dataStamp(location);
      location.mediaDir.createSync();
      File('${location.mediaDir.path}/a.jpg').writeAsBytesSync([1]);
      expect(await dataStamp(location), isNot(before));
    });
  });

  group('AC-1: the run', () {
    test('no backup configured → done, the lock never taken', () async {
      expect((await run()).outcome, BackgroundOutcome.done);
      expect(lock.acquired, 0);
    });

    test(
      'the lock held (setup, import, "Zrób kopię teraz") → retry, nothing written',
      () async {
        await configure();
        await lock.tryAcquire();
        expect((await run()).outcome, BackgroundOutcome.retry);
        expect(drive.fileFor(uri).lengthSync(), 0);
      },
    );

    test(
      'a database at another schema version → done without a backup (the start migrates)',
      () async {
        await configure();
        changedAgo(const Duration(minutes: 20));
        final BackgroundRun r = await run(
          schemaVersion: FriendsheetDatabase.currentSchemaVersion + 1,
        );
        expect(r.outcome, BackgroundOutcome.done);
        expect(drive.fileFor(uri).lengthSync(), 0);
        expect(lock.held, isFalse);
      },
    );

    test('no change since the last backup → done, nothing written', () async {
      await configure(stamp: await dataStamp(location));
      expect((await run()).outcome, BackgroundOutcome.done);
      expect(drive.fileFor(uri).lengthSync(), 0);
    });

    test(
      'quiet for 10 minutes → the backup, marked "in the background", with its day state',
      () async {
        await configure();
        changedAgo(const Duration(minutes: 10));
        final BackgroundRun r = await run();
        expect(r.outcome, BackgroundOutcome.done);
        final BackupSettings s = (await settings().read())!;
        expect(s.lastSuccessInBackground, isTrue);
        expect(s.lastSuccessAt!.isAtSameMomentAs(now), isTrue);
        expect(s.lastSuccessDays, 1);
        expect(s.lastSuccessStamp, await dataStamp(location));
        final Directory opened = Directory('${tmp.path}/o');
        await openBackupFile(drive.fileFor(uri), identity, opened);
        expect(manifestIn(opened).history.single.day, '2026-12-15');
        expect(lock.held, isFalse);
      },
    );

    test(
      'changed 3 minutes ago → later, after 7 more minutes of quiet',
      () async {
        await configure();
        changedAgo(const Duration(minutes: 3));
        final BackgroundRun r = await run(
          firstChangeAt: now.subtract(const Duration(minutes: 3)),
        );
        expect(r.outcome, BackgroundOutcome.later);
        expect(r.wait, const Duration(minutes: 7));
        expect(drive.fileFor(uri).lengthSync(), 0);
      },
    );

    test(
      'the wait never runs past the cap: a long session gets its backup after 60 minutes',
      () async {
        await configure();
        changedAgo(const Duration(minutes: 1));
        final BackgroundRun waiting = await run(
          firstChangeAt: now.subtract(const Duration(minutes: 55)),
        );
        expect(waiting.outcome, BackgroundOutcome.later);
        expect(waiting.wait, const Duration(minutes: 5));
        final BackgroundRun capped = await run(
          firstChangeAt: now.subtract(const Duration(minutes: 61)),
        );
        expect(capped.outcome, BackgroundOutcome.done);
        expect(drive.fileFor(uri).lengthSync(), greaterThan(0));
      },
    );

    test(
      'a clock moved back (a change "in the future") never makes it wait',
      () async {
        await configure();
        changedAgo(const Duration(minutes: -30));
        expect((await run()).outcome, BackgroundOutcome.done);
        expect(drive.fileFor(uri).lengthSync(), greaterThan(0));
      },
    );

    test(
      'AC-5: a failure → retry, and the failure is recorded for the screen',
      () async {
        await configure();
        changedAgo(const Duration(minutes: 20));
        drive.writeError = PlatformException(code: 'not_found');
        expect((await run()).outcome, BackgroundOutcome.retry);
        final BackupSettings s = (await settings().read())!;
        expect(s.lastAttemptFailed, isTrue);
        expect(
          s.lastFailure,
          'Pliku kopii nie ma już w Dysku. Skonfiguruj kopię od nowa.',
        );
        expect(lock.held, isFalse);
      },
    );

    test('data changed while the backup ran → again', () async {
      await configure();
      changedAgo(const Duration(minutes: 20));
      drive.writeGate = Completer<void>();
      final Future<BackgroundRun> running = run();
      await drive.writeStarted.future;
      writeRow('Zmyślona');
      drive.writeGate!.complete();
      final BackgroundRun r = await running;
      expect(r.outcome, BackgroundOutcome.again);
      expect(r.wait, backupQuiet);
    });

    test(
      'quiet is 10 minutes and the cap 60 (the screen\'s sentence #7b says so)',
      () {
        expect(backupQuiet, const Duration(minutes: 10));
        expect(backupCap, const Duration(minutes: 60));
      },
    );
  });

  // ISSUE-007: a committed restore waits for the app's start; the background run neither backs up the data in the
  // middle of the swap nor deletes what the app staged between the restore's two steps.
  test(
    'a committed restore waiting (marker): done, no backup, the staging untouched',
    () async {
      await configure();
      changedAgo(const Duration(minutes: 20));
      File('${dataDir.path}/restore.json').writeAsStringSync('{"items":[]}');
      final Directory opened = Directory(
        '${dataDir.path}/restore-staging/opened',
      )..createSync(recursive: true);
      final int before = drive.fileFor(uri).lengthSync();
      final BackgroundRun r = await run();
      expect(r.outcome, BackgroundOutcome.done);
      expect(drive.fileFor(uri).lengthSync(), before);
      expect(opened.existsSync(), isTrue);
      expect(lock.held, isFalse);
    },
  );

  test(
    'between the restore\'s two steps (staging, no marker): the backup runs and leaves the staging alone',
    () async {
      await configure();
      changedAgo(const Duration(minutes: 20));
      final Directory opened = Directory(
        '${dataDir.path}/restore-staging/opened',
      )..createSync(recursive: true);
      final BackgroundRun r = await run();
      expect(r.outcome, BackgroundOutcome.done);
      expect(drive.fileFor(uri).lengthSync(), greaterThan(0));
      expect(opened.existsSync(), isTrue);
    },
  );
}
