import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/backup/age/age.dart';
import 'package:friendsheet/backup/background.dart';
import 'package:friendsheet/backup/backup_archive.dart';
import 'package:friendsheet/backup/backup_service.dart';
import 'package:friendsheet/backup/backup_settings.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/backup_fakes.dart';
import '../support/database_helpers.dart';
import '../support/fake_copy.dart';

// ISSUE-006: the backup service — setup, "Zrób kopię teraz", the day states (AC-2, AC-3), a failure shown, not lost
// (AC-5), the data lock, and what an interruption leaves. Taken in part from Grobing's backup_service_test.dart.
// Made-up data and a made-up passphrase only.
const String _passphrase = 'testowe hasło z kilku słów';

void main() {
  late Directory tmp;
  late FriendsheetDatabase db;
  late FakeBackupDocuments drive;
  late DateTime now;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('friendsheet_backup_');
    db = memoryDatabase();
    drive = FakeBackupDocuments(Directory('${tmp.path}/drive'));
    now = DateTime(2026, 12, 14, 12); // the phone's local time
  });
  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  BackupService service({DataLock? lock, BackgroundBackups? background}) =>
      backupServiceIn(
        tmp,
        db,
        drive,
        clock: () => now,
        lock: lock,
        background: background,
      );

  File keyFile() => drive.fileFor(FakeBackupDocuments.uriOf(backupKeyFileName));
  File backupFile() => drive.fileFor(FakeBackupDocuments.uriOf(backupFileName));
  File settingsFile() => File('${tmp.path}/data/backup.json');
  Directory workDir() => Directory('${tmp.path}/cache/backup');

  Future<int> meetingsNamed(File database, String name) async {
    final Database raw = sqlite3.open(database.path, mode: OpenMode.readOnly);
    try {
      return raw.select('SELECT COUNT(*) AS n FROM meetings WHERE name = ?', [
            name,
          ]).single['n']
          as int;
    } finally {
      raw.close();
    }
  }

  group('setup', () {
    test(
      'the steps in order, two "save as" windows, then the first backup; the key file opens with the passphrase',
      () async {
        final List<BackupSetupStep> steps = [];
        final BackupSettings? configured = await service().setUp(
          _passphrase,
          onStep: steps.add,
        );
        expect(steps, [
          BackupSetupStep.protectingKey,
          BackupSetupStep.savingKey,
          BackupSetupStep.savingBackup,
          BackupSetupStep.firstBackup,
        ]);
        expect(drive.suggestedNames, [backupKeyFileName, backupFileName]);
        expect(backupKeyFileName, 'friendsheet-klucz.age');
        expect(backupFileName, 'friendsheet-kopia.age');
        expect(configured!.lastSuccessAt!.isAtSameMomentAs(now), isTrue);
        expect(configured.lastAttemptFailed, isFalse);
        expect(drive.kept, {FakeBackupDocuments.uriOf(backupFileName)});

        final X25519Identity identity = await identityFromKeyFile(
          keyFile(),
          _passphrase,
        );
        expect(identity.recipient.encode(), configured.recipient);
        await openBackupFile(
          backupFile(),
          identity,
          Directory('${tmp.path}/o'),
        );
        expect(
          manifestIn(Directory('${tmp.path}/o')).dataFingerprint,
          await fingerprintOf(db),
        );
      },
    );

    test(
      'the settings hold no secret: a public key, never the passphrase',
      () async {
        await service().setUp(_passphrase);
        final String json = settingsFile().readAsStringSync();
        expect(json, contains('"recipient":"age1'));
        expect(json, isNot(contains('AGE-SECRET-KEY')));
        expect(json, isNot(contains(_passphrase)));
      },
    );

    for (final (String window, List<String?> answers) in [
      ('key file', [null]),
      ('backup file', [backupKeyFileName, null]),
    ]) {
      test('closing the $window window configures nothing', () async {
        drive = FakeBackupDocuments(
          Directory('${tmp.path}/drive'),
          answers: answers,
        );
        expect(await service().setUp(_passphrase), isNull);
        expect(settingsFile().existsSync(), isFalse);
        expect(
          workDir().existsSync(),
          isFalse,
          reason: 'the key in the clear never stays',
        );
      });
    }

    test('an empty passphrase is refused before anything happens', () async {
      await expectLater(
        service().setUp(''),
        throwsA(
          isA<BackupException>().having((e) => e.message, 'm', 'Wpisz hasło.'),
        ),
      );
      expect(drive.suggestedNames, isEmpty);
    });

    test(
      'set up again (K4): a new key and file, the old permission released, the day states go into the new backup',
      () async {
        final BackupService backup = service();
        final BackupSettings first = (await backup.setUp(_passphrase))!;
        now = DateTime(2026, 12, 15, 12);
        drive.answer(['klucz-drugi.age', 'kopia-druga.age']);
        final BackupSettings second = (await backup.setUp(_passphrase))!;
        expect(second.recipient, isNot(first.recipient));
        expect(drive.kept, {FakeBackupDocuments.uriOf('kopia-druga.age')});
        expect(second.lastSuccessDays, 2);
        expect(second.lastSuccessOldestDay, '2026-12-14');

        final X25519Identity newKey = await identityFromKeyFile(
          drive.fileFor(FakeBackupDocuments.uriOf('klucz-drugi.age')),
          _passphrase,
        );
        final Directory opened = Directory('${tmp.path}/o');
        await openBackupFile(
          drive.fileFor(FakeBackupDocuments.uriOf('kopia-druga.age')),
          newKey,
          opened,
        );
        expect(manifestIn(opened).history.map((d) => d.day), [
          '2026-12-14',
          '2026-12-15',
        ]);
        // The old key does not open the new backup.
        final X25519Identity oldKey = await identityFromKeyFile(
          keyFile(),
          _passphrase,
        );
        await expectLater(
          openBackupFile(
            drive.fileFor(FakeBackupDocuments.uriOf('kopia-druga.age')),
            oldKey,
            Directory('${tmp.path}/o2'),
          ),
          throwsA(isA<AgeException>()),
        );
        // The old backup stays, and the old key opens it.
        await openBackupFile(backupFile(), oldKey, Directory('${tmp.path}/o3'));
      },
    );
  });

  group('AC-2, AC-3: the day states', () {
    test(
      'a meeting deleted on day 2 is back in the state of day 1; the current database lacks it',
      () async {
        expect((await importCopy(db, fakeCopy())).imported, isTrue);
        const String name = 'Wymyślone spotkanie do skasowania';
        await db.customStatement(
          'INSERT INTO meetings (name, day, weight, created_at, updated_at) VALUES '
          "('$name', '2026-12-14', 3, '2026-12-14T12:00:00.000000Z', '2026-12-14T12:00:00.000000Z')",
        );
        final BackupService backup = service();
        await backup.setUp(_passphrase); // day 1
        final String day1Fingerprint = await fingerprintOf(db);

        now = DateTime(
          2026,
          12,
          15,
          12,
        ); // day 2: the meeting is deleted, by mistake
        await db.customStatement('DELETE FROM meetings WHERE name = ?', [name]);
        final BackupSettings day2 = await backup.backUpNow();
        expect(day2.lastAttemptFailed, isFalse);
        expect(day2.lastSuccessDays, 2);
        expect(day2.lastSuccessOldestDay, '2026-12-14');

        final X25519Identity identity = await identityFromKeyFile(
          keyFile(),
          _passphrase,
        );
        final Directory opened = Directory('${tmp.path}/o');
        await openBackupFile(backupFile(), identity, opened);
        expect(
          await meetingsNamed(
            File('${opened.path}/history/2026-12-14.db'),
            name,
          ),
          1,
        );
        expect(
          await meetingsNamed(
            File('${opened.path}/history/2026-12-15.db'),
            name,
          ),
          0,
        );
        expect(
          await meetingsNamed(File('${opened.path}/friendsheet.db'), name),
          0,
        );
        final BackupManifest manifest = manifestIn(opened);
        expect(manifest.history.first.dataFingerprint, day1Fingerprint);
        expect(manifest.dataFingerprint, await fingerprintOf(db));
      },
    );

    test('two backups on one day: one state, the later data', () async {
      final BackupService backup = service();
      await backup.setUp(_passphrase);
      await db.customStatement(
        "INSERT INTO persons (first_name, created_at) VALUES ('Testowa', '2026-12-14T13:00:00.000000Z')",
      );
      final BackupSettings again = await backup.backUpNow();
      expect(again.lastSuccessDays, 1);
      final X25519Identity identity = await identityFromKeyFile(
        keyFile(),
        _passphrase,
      );
      final Directory opened = Directory('${tmp.path}/o');
      await openBackupFile(backupFile(), identity, opened);
      expect(
        manifestIn(opened).history.single.dataFingerprint,
        await fingerprintOf(db),
      );
    });
  });

  group('"Zrób kopię teraz"', () {
    test('before setup: refused', () async {
      await expectLater(
        service().backUpNow(),
        throwsA(
          isA<BackupException>().having(
            (e) => e.message,
            'm',
            'Kopia nie jest skonfigurowana.',
          ),
        ),
      );
    });

    test(
      'the data lock held elsewhere: the busy message, nothing written',
      () async {
        final FakeDataLock lock = FakeDataLock();
        await service(lock: lock).setUp(_passphrase);
        final DateTime firstSuccess = now;
        await lock.tryAcquire(); // the background backup, or the import
        now = DateTime(2026, 12, 14, 13);
        await expectLater(
          service(lock: lock).backUpNow(),
          throwsA(
            isA<BackupException>().having(
              (e) => e.message,
              'm',
              dataBusyMessage,
            ),
          ),
        );
        expect(
          (await service(
            lock: lock,
          ).readSettings())!.lastSuccessAt!.isAtSameMomentAs(firstSuccess),
          isTrue,
        );
      },
    );

    final Map<String, String> reasons = {
      'not_found': 'Pliku kopii nie ma już w Dysku. Skonfiguruj kopię od nowa.',
      'no_access':
          'Aplikacja nie ma już dostępu do pliku kopii. Skonfiguruj kopię od nowa.',
      'write_failed': 'Nie udało się zapisać pliku w Dysku (write_failed).',
    };
    for (final MapEntry<String, String> r in reasons.entries) {
      test(
        'AC-5: a failed write (${r.key}) is a result to show — its Polish reason, the last success kept, the data untouched',
        () async {
          final BackupService backup = service();
          await backup.setUp(_passphrase);
          final DateTime firstSuccess = now;
          final String before = await fingerprintOf(db);
          now = DateTime(2026, 12, 14, 15);
          drive.writeError = PlatformException(code: r.key);
          final BackupSettings result = await backup.backUpNow();
          expect(result.lastAttemptFailed, isTrue);
          expect(result.lastFailure, r.value);
          expect(result.lastFailureAt!.isAtSameMomentAs(now), isTrue);
          expect(result.lastSuccessAt!.isAtSameMomentAs(firstSuccess), isTrue);
          expect((await backup.readSettings())!.lastFailure, r.value);
          expect(await fingerprintOf(db), before);
          expect(
            workDir().existsSync(),
            isFalse,
            reason: 'the snapshot in the clear is gone',
          );
          expect(result.lastFailure, isNot(contains('content://')));
        },
      );
    }

    test(
      'access to the file lost: the reason, and the next success clears the warning',
      () async {
        final BackupService backup = service();
        await backup.setUp(_passphrase);
        drive.kept.clear();
        now = DateTime(2026, 12, 14, 15);
        final BackupSettings failed = await backup.backUpNow();
        expect(failed.lastFailure, reasons['no_access']);
        drive.kept.add(FakeBackupDocuments.uriOf(backupFileName));
        now = DateTime(2026, 12, 14, 16);
        final BackupSettings ok = await backup.backUpNow();
        expect(ok.lastAttemptFailed, isFalse);
      },
    );

    test(
      'interrupted in the middle (an error after the snapshot): the data, the old backup file and the day states untouched',
      () async {
        final BackupService backup = service();
        await backup.setUp(_passphrase);
        final List<int> fileBefore = backupFile().readAsBytesSync();
        final String before = await fingerprintOf(db);
        drive.writeError = PlatformException(code: 'write_failed');
        now = DateTime(2026, 12, 15, 12);
        await backup.backUpNow();
        expect(await fingerprintOf(db), before);
        expect(backupFile().readAsBytesSync(), fileBefore);
        expect(
          backup.history.states().map((s) => s.day),
          ['2026-12-14', '2026-12-15'],
          reason:
              'the day state is a fact about the data, recorded before Drive',
        );
        expect(workDir().existsSync(), isFalse);
      },
    );
  });

  group('the background request', () {
    test('a change since the last success asks; no change asks nothing', () async {
      final FakeBackgroundBackups background = FakeBackgroundBackups();
      final File dbFile = File('${tmp.path}/data/friendsheet.db');
      // The stamp reads the database file, so here the data is a file, as on the phone.
      await db.close();
      db = FriendsheetDatabase(
        NativeDatabase(dbFile..parent.createSync(recursive: true)),
      );
      // Open before the first stamp, as main.dart does: drift creates the file lazily, at the first query.
      await db.customSelect('SELECT 1').get();
      final BackupService backup = service(background: background);
      await backup.setUp(_passphrase);
      await backup.requestBackgroundIfChanged();
      expect(
        background.requests,
        0,
        reason: 'opening, reading and VACUUM INTO change nothing',
      );
      await db.customStatement(
        "INSERT INTO persons (first_name, created_at) VALUES ('Testowa', '2026-12-14T13:00:00.000000Z')",
      );
      await backup.requestBackgroundIfChanged();
      expect(background.requests, 1);
    });

    test(
      'not configured: no request; a failing channel never reaches the app',
      () async {
        final FakeBackgroundBackups background = FakeBackgroundBackups();
        await service(background: background).requestBackgroundIfChanged();
        expect(background.requests, 0);
        await service().setUp(_passphrase);
        background.error = PlatformException(code: 'request_failed');
        await service(background: background).requestBackgroundIfChanged();
      },
    );

    test(
      'the start deletes a killed backup\'s scratch folder — the data in the clear — when no backup holds the lock',
      () async {
        workDir().createSync(recursive: true);
        File(
          '${workDir().path}/friendsheet.db',
        ).writeAsStringSync('migawka po zabitej kopii');
        final FakeDataLock lock = FakeDataLock();
        await lock.tryAcquire();
        await service(lock: lock).requestBackgroundOnStart();
        expect(
          workDir().existsSync(),
          isTrue,
          reason: 'a backup holds the lock: its folder stays',
        );
        await lock.release();
        await service(lock: lock).requestBackgroundOnStart();
        expect(workDir().existsSync(), isFalse);
        expect(lock.held, isFalse);
      },
    );
  });

  test(
    'the fingerprint of the backup equals the data\'s, read the same way',
    () async {
      expect((await importCopy(db, fakeCopy())).imported, isTrue);
      await service().setUp(_passphrase);
      final X25519Identity identity = await identityFromKeyFile(
        keyFile(),
        _passphrase,
      );
      final Directory opened = Directory('${tmp.path}/o');
      await openBackupFile(backupFile(), identity, opened);
      final FriendsheetDatabase restored = FriendsheetDatabase(
        NativeDatabase(File('${opened.path}/friendsheet.db')),
      );
      final DataState state = await readDataState(
        restored,
        mediaDir: Directory('${tmp.path}/brak'),
      );
      await restored.close();
      expect(state.fingerprint, await fingerprintOf(db));
      expect(
        jsonDecode(settingsFile().readAsStringSync())['last_success_days'],
        1,
      );
    },
  );
}
