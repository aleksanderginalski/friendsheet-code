import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show MigrationStrategy, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/avatar/avatar_look.dart';
import 'package:friendsheet/avatar/avatar_store.dart';
import 'package:friendsheet/backup/backup_archive.dart';
import 'package:friendsheet/backup/backup_settings.dart';
import 'package:friendsheet/backup/restore_service.dart';
import 'package:friendsheet/backup/restore_swap.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:sqlite3/sqlite3.dart' hide Row;

import '../support/backup_fakes.dart';
import '../support/restore_fakes.dart';

// ISSUE-007: the restore service — condition 1 (the same fingerprint and numbers on another device), 2 (no refusal and
// no interruption touches the phone's data), 3 (an older backup through the app's migrations, a newer one refused),
// 5 (a day state of the backup restored), and decision D3 of Grobing (the backup after a restore). Made-up data and
// made-up passphrases only; key files at a low work factor, except the one written by the app's own setup.

const int _now = FriendsheetDatabase.currentSchemaVersion;
const int _next = _now + 1;

/// A later version of the app: the next schema adds a column — the synthetic step of condition 3.
class _Next extends FriendsheetDatabase {
  _Next(super.executor, {this.failing = false});

  final bool failing;

  @override
  int get schemaVersion => _next;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (failing) throw StateError('migracja testowa nie dochodzi do końca');
      await customStatement(
        'ALTER TABLE persons ADD COLUMN testowa_ksywka TEXT',
      );
    },
  );
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory tmp;
  late Directory data;
  late FriendsheetDatabase live;
  late FakeRestoreDocuments docs;
  late FakeBackupDocuments drive;
  late FakeDataLock lock;
  late String phoneFingerprint;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('friendsheet_restore_');
    data = Directory('${tmp.path}/data')..createSync();
    // The phone has data of its own: the made-up copy less 7 meetings.
    await madeUpDatabase(
      File('${data.path}/friendsheet.db'),
      withoutMeetings: 7,
    );
    live = FriendsheetDatabase(
      NativeDatabase(File('${data.path}/friendsheet.db')),
    );
    phoneFingerprint = (await readDataState(
      live,
      mediaDir: Directory('${data.path}/media'),
    )).fingerprint;
    docs = FakeRestoreDocuments();
    drive = FakeBackupDocuments(Directory('${tmp.path}/drive'));
    lock = FakeDataLock();
  });

  tearDown(() async {
    try {
      await live.close();
    } on Object {
      // Closed by the restore already.
    }
    await tmp.delete(recursive: true);
  });

  RestoreService service({
    int schemaVersion = FriendsheetDatabase.currentSchemaVersion,
    RestoreDatabaseOpener? openDatabase,
  }) => RestoreService(
    dataDir: data,
    database: live,
    settings: BackupSettingsStore(File('${data.path}/backup.json')),
    documents: docs,
    backupDocuments: drive,
    lock: lock,
    schemaVersion: schemaVersion,
    openDatabase: openDatabase,
  );

  /// A backup of the whole made-up copy, one day.
  Future<TestBackup> fullBackup({String folder = 'kopia'}) async =>
      writeTestBackup(
        Directory('${tmp.path}/$folder'),
        days: {
          '2026-12-15': await madeUpDatabase(
            File('${tmp.path}/$folder-src/pelna.db'),
          ),
        },
      );

  Future<OpenedBackup> open(
    RestoreService s,
    File backup,
    File key, {
    String passphrase = restorePassphrase,
    List<RestoreOpenStep>? steps,
  }) => s.open(
    backupUri: docs.add(backup),
    keyUri: docs.add(key, name: 'klucz-${key.uri.pathSegments.last}'),
    passphrase: passphrase,
    onStep: steps?.add,
  );

  Future<DataState> liveAfterRestore() =>
      stateOfFile(File('${data.path}/friendsheet.db'));

  /// Nothing the phone holds changed, and nothing of the refused restore is left.
  Future<void> expectUntouched() async {
    expect(
      (await readDataState(
        live,
        mediaDir: Directory('${data.path}/media'),
      )).fingerprint,
      phoneFingerprint,
      reason: 'the phone\'s data changed',
    );
    expect(restoreStagingDir(data).existsSync(), isFalse);
    expect(File('${data.path}/$restoreMarkerName').existsSync(), isFalse);
    expect(lock.held, isFalse);
  }

  group('condition 1: the same fingerprint and numbers', () {
    test(
      'the whole way with the app\'s own setup (scrypt 18): a fresh phone gets the source\'s fingerprint and numbers',
      () async {
        // The source phone: its own setup writes the key file and the backup.
        final FriendsheetDatabase source = FriendsheetDatabase(
          NativeDatabase(
            await madeUpDatabase(
              File('${tmp.path}/zrodlo/data/friendsheet.db'),
            ),
          ),
        );
        final DataState sourceState = await readDataState(
          source,
          mediaDir: Directory('${tmp.path}/zrodlo/data/media'),
        );
        final FakeBackupDocuments sourceDrive = FakeBackupDocuments(
          Directory('${tmp.path}/zrodlo-drive'),
        );
        await backupServiceIn(
          Directory('${tmp.path}/zrodlo'),
          source,
          sourceDrive,
        ).setUp(restorePassphrase);
        await source.close();

        // A fresh phone.
        await live.close();
        File('${data.path}/friendsheet.db').deleteSync();
        live = FriendsheetDatabase(
          NativeDatabase(
            await madeUpDatabase(
              File('${data.path}/friendsheet.db'),
              empty: true,
            ),
          ),
        );
        final List<RestoreOpenStep> steps = [];
        final RestoreService s = service();
        final OpenedBackup opened = await open(
          s,
          sourceDrive.fileFor(FakeBackupDocuments.uriOf(backupFileName)),
          sourceDrive.fileFor(FakeBackupDocuments.uriOf(backupKeyFileName)),
          steps: steps,
        );
        expect(steps, [
          RestoreOpenStep.checkingSpace,
          RestoreOpenStep.unlockingKey,
          RestoreOpenStep.copying,
          RestoreOpenStep.decrypting,
          RestoreOpenStep.verifying,
        ]);
        expect(lock.held, isFalse, reason: 'free between the two steps');
        expect(opened.days, hasLength(1));
        expect(opened.newest.fingerprint, sourceState.fingerprint);

        final List<RestoreStep> replacing = [];
        final RestoreResult result = await s.restore(
          opened,
          opened.newest,
          onStep: replacing.add,
        );
        expect(replacing, [RestoreStep.replacing]);
        expect(s.databaseClosed, isTrue);
        expect(result.day, isNull);
        expect(result.dataFingerprint, sourceState.fingerprint);

        final DataState restored = await liveAfterRestore();
        expect(restored.fingerprint, sourceState.fingerprint);
        expect(restored.rowCounts, sourceState.rowCounts);
        expect(
          data
              .listSync()
              .map((e) => e.uri.pathSegments.lastWhere((s) => s.isNotEmpty))
              .toSet(),
          {'friendsheet.db', 'media', 'history', 'backup.json'},
        );
        expect(lock.held, isFalse);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('a phone with other data gets the backup\'s data, whole', () async {
      final TestBackup b = await fullBackup();
      final RestoreService s = service();
      final OpenedBackup opened = await open(s, b.backup, b.key);
      await s.restore(opened, opened.newest);
      final DataState restored = await liveAfterRestore();
      expect(restored.fingerprint, b.manifest.dataFingerprint);
      expect(restored.rowCounts, b.manifest.recordCounts);
      expect(restored.fingerprint, isNot(phoneFingerprint));
    });

    test(
      'a provider reporting a stale size (ISSUE-007, step 0) does not stop the restore',
      () async {
        final TestBackup b = await fullBackup();
        final String uri = docs.add(b.backup);
        docs.reportedSize[uri] = 9858;
        final RestoreService s = service();
        final OpenedBackup opened = await s.open(
          backupUri: uri,
          keyUri: docs.add(b.key, name: 'klucz.age'),
          passphrase: restorePassphrase,
        );
        expect(opened.backupSize, b.backup.lengthSync());
      },
    );
  });

  group('condition 2: a refusal changes nothing on the phone', () {
    late TestBackup b;
    setUp(() async => b = await fullBackup());

    Future<void> expectRefused(
      Future<File> Function() backupFile, {
      Future<File> Function()? keyFile,
      String passphrase = restorePassphrase,
      required Matcher message,
    }) async {
      await expectLater(
        open(
          service(),
          await backupFile(),
          keyFile == null ? b.key : await keyFile(),
          passphrase: passphrase,
        ),
        throwsA(
          isA<BackupException>().having((e) => e.message, 'message', message),
        ),
      );
      await expectUntouched();
    }

    File write(String name, List<int> bytes) => File('${tmp.path}/pliki/$name')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);

    test('a wrong passphrase', () async {
      await expectRefused(
        () async => b.backup,
        passphrase: 'złe hasło',
        message: equals('Złe hasło albo to nie jest plik klucza.'),
      );
    });

    test('the key file of another backup', () async {
      final TestBackup other = await fullBackup(folder: 'inna');
      await expectRefused(
        () async => b.backup,
        keyFile: () async => other.key,
        message: startsWith('Ten plik klucza nie otwiera tej kopii.'),
      );
    });

    test('the backup file picked as the key file', () async {
      await expectRefused(
        () async => b.backup,
        keyFile: () async => b.backup,
        message: anyOf(
          startsWith('To nie jest plik klucza Friendsheet.'),
          equals('Złe hasło albo to nie jest plik klucza.'),
        ),
      );
    });

    test('a text file as the key file', () async {
      await expectRefused(
        () async => b.backup,
        keyFile: () async => write('klucz.txt', 'to nie jest klucz'.codeUnits),
        message: startsWith('Nie da się otworzyć pliku klucza'),
      );
    });

    test('a key file at a work factor the phone refuses (21)', () async {
      await expectRefused(
        () async => b.backup,
        // pointycastle cannot even write 2^21, so the header of a 2^10 file is edited: the phone must refuse on the
        // number alone, before computing anything.
        keyFile: () async {
          final File k = await writeKeyFile(
            File('${tmp.path}/pliki/klucz-10.age'),
            b.identity,
          );
          final String header = latin1.decode(k.readAsBytesSync());
          final String edited = header.replaceFirstMapped(
            RegExp(r'(-> scrypt \S+) 10\n'),
            (m) => '${m[1]} 21\n',
          );
          expect(edited, isNot(header));
          return write('klucz-21.age', latin1.encode(edited));
        },
        message: startsWith('Nie da się otworzyć pliku klucza'),
      );
    });

    test(
      'the first version\'s JSON as the backup file: "Wczytaj kopię" (O8)',
      () async {
        await expectRefused(
          () async =>
              write('kopia-wymyslona.json', '  {"collections": {}}'.codeUnits),
          message: equals(
            'To wygląda na kopię pierwszej wersji. Wczytuje się ją na ekranie „Stan danych” przyciskiem „Wczytaj kopię”.',
          ),
        );
      },
    );

    test('a text file as the backup file', () async {
      await expectRefused(
        () async => write('kopia.age', 'zwykły tekst, nie kopia'.codeUnits),
        message: equals(
          'To nie jest plik kopii Friendsheet albo jest uszkodzony.',
        ),
      );
    });

    test('a bit flipped in the middle of the backup', () async {
      await expectRefused(
        () async {
          final Uint8List bytes = b.backup.readAsBytesSync();
          bytes[bytes.length ~/ 2] ^= 0x01;
          return write('zmieniony.age', bytes);
        },
        message: anyOf(
          equals('Plik kopii jest uszkodzony albo niepełny.'),
          equals('To nie jest plik kopii Friendsheet albo jest uszkodzony.'),
        ),
      );
    });

    test('a truncated backup', () async {
      await expectRefused(() async {
        final Uint8List bytes = b.backup.readAsBytesSync();
        return write('uciety.age', bytes.sublist(0, bytes.length - 100));
      }, message: equals('Plik kopii jest uszkodzony albo niepełny.'));
    });

    test('an archive without gzip inside', () async {
      await expectRefused(
        () => repack(b, Directory('${tmp.path}/w'), gzipped: false),
        message: equals(
          'To nie jest plik kopii Friendsheet albo jest uszkodzony.',
        ),
      );
    });

    test('a file the app never writes inside the archive', () async {
      await expectRefused(
        () => repack(
          b,
          Directory('${tmp.path}/w'),
          change: (o) => File('${o.path}/zlosliwy.txt').writeAsStringSync('x'),
          resum: true,
        ),
        message: startsWith(
          'Plik kopii ma zawartość, której Friendsheet nie zapisuje',
        ),
      );
    });

    test('a file changed after its checksum', () async {
      await expectRefused(
        () => repack(
          b,
          Directory('${tmp.path}/w'),
          change: (o) {
            final File day = File('${o.path}/history/2026-12-15.db');
            final Uint8List bytes = day.readAsBytesSync();
            bytes[bytes.length - 1] ^= 0x01;
            day.writeAsBytesSync(bytes);
          },
        ),
        message: equals(
          'Zawartość kopii nie zgadza się z jej opisem — plik jest uszkodzony.',
        ),
      );
    });

    test('a fingerprint in the manifest that the data does not give', () async {
      await expectRefused(
        () => repack(
          b,
          Directory('${tmp.path}/w'),
          editManifest: (m) => m['data_fingerprint'] = '0' * 64,
        ),
        message: equals(
          'Zawartość kopii nie zgadza się z jej opisem — plik jest uszkodzony.',
        ),
      );
    });

    test('a day state the manifest names but the archive lacks', () async {
      await expectRefused(
        () => repack(
          b,
          Directory('${tmp.path}/w'),
          editManifest: (m) => (m['history']! as List<Object?>).add({
            'day': '2026-12-01',
            'path': 'history/2026-12-01.db',
            'schema_version': 1,
            'data_fingerprint': '0' * 64,
          }),
        ),
        message: equals(
          'Zawartość kopii nie zgadza się z jej opisem — plik jest uszkodzony.',
        ),
      );
    });

    test('a damaged database whose checksums agree', () async {
      await expectRefused(
        () => repack(
          b,
          Directory('${tmp.path}/w'),
          change: (o) {
            final File db = File('${o.path}/$backupDatabaseName');
            final Uint8List bytes = db.readAsBytesSync();
            // Page 2 onwards garbled, the header kept: the file opens, its pages do not hold.
            for (int i = 4096; i < bytes.length; i += 7) {
              bytes[i] = 0xA5;
            }
            db.writeAsBytesSync(bytes);
          },
          resum: true,
        ),
        message: anyOf(
          equals(
            'Baza danych w kopii jest uszkodzona — odtworzenie odrzucone.',
          ),
          equals(
            'Zawartość kopii nie zgadza się z jej opisem — plik jest uszkodzony.',
          ),
        ),
      );
    });

    test(
      'condition 3: a backup of a newer schema is refused with a request to update',
      () async {
        final File newer = await madeUpDatabase(
          File('${tmp.path}/v2/nowsza.db'),
        );
        final Database raw = sqlite3.open(newer.path);
        raw.userVersion = _next;
        raw.close();
        final TestBackup b2 = await writeTestBackup(
          Directory('${tmp.path}/kopia-v2'),
          days: {'2026-12-15': newer},
        );
        expect(b2.manifest.schemaVersion, _next);
        await expectRefused(
          () async => b2.backup,
          keyFile: () async => b2.key,
          message: equals(
            'Kopia pochodzi z nowszej wersji Friendsheet. Zaktualizuj aplikację ze sklepu i spróbuj jeszcze raz.',
          ),
        );
      },
    );

    test('a backup of a newer format is refused the same way', () async {
      await expectRefused(
        () => repack(
          b,
          Directory('${tmp.path}/w'),
          editManifest: (m) => m['format_version'] = 2,
        ),
        message: startsWith('Kopia pochodzi z nowszej wersji Friendsheet.'),
      );
    });

    test(
      'too little space for a backup of known size: refused before reading anything',
      () async {
        docs.free = b.backup.lengthSync() + RestoreService.spaceMargin - 1;
        await expectRefused(
          () async => b.backup,
          message: startsWith('Za mało miejsca w telefonie: kopia ma'),
        );
        expect(docs.read, isEmpty);
      },
    );

    test(
      'a backup of unknown size larger than what fits: refused, nothing left',
      () async {
        docs.free = RestoreService.spaceMargin + 100;
        final String uri = docs.add(b.backup);
        docs.reportedSize[uri] = null;
        await expectLater(
          service().open(
            backupUri: uri,
            keyUri: docs.add(b.key, name: 'klucz.age'),
            passphrase: restorePassphrase,
          ),
          throwsA(
            isA<BackupException>().having(
              (e) => e.message,
              'message',
              'Za mało miejsca w telefonie na odtworzenie tej kopii. Zwolnij miejsce i spróbuj jeszcze raz.',
            ),
          ),
        );
        await expectUntouched();
      },
    );

    test('the provider took the access away', () async {
      final String uri = docs.add(b.backup);
      docs.readErrors[uri] = 'no_access';
      await expectLater(
        service().open(
          backupUri: uri,
          keyUri: docs.add(b.key, name: 'klucz.age'),
          passphrase: restorePassphrase,
        ),
        throwsA(
          isA<BackupException>().having(
            (e) => e.message,
            'message',
            'Aplikacja nie ma dostępu do tego pliku. Wybierz go jeszcze raz.',
          ),
        ),
      );
      await expectUntouched();
    });

    test(
      'the data lock held by a background backup: the busy message, nothing read',
      () async {
        await lock.tryAcquire();
        await expectLater(
          open(service(), b.backup, b.key),
          throwsA(
            isA<BackupException>().having(
              (e) => e.message,
              'message',
              'Trwa kopia w tle — spróbuj za chwilę.',
            ),
          ),
        );
        expect(docs.read, isEmpty);
        await lock.release();
        await expectUntouched();
      },
    );

    test('no message names a path or the passphrase', () async {
      for (final String passphrase in ['złe hasło', restorePassphrase]) {
        try {
          await open(
            service(),
            write('kopia.age', 'zwykły tekst'.codeUnits),
            b.key,
            passphrase: passphrase,
          );
        } on BackupException catch (e) {
          expect(e.message, isNot(contains(tmp.path)));
          expect(e.message, isNot(contains('content://')));
          expect(e.message, isNot(contains(passphrase)));
        }
      }
    });
  });

  group('step 2', () {
    test(
      'refused there, the phone and the opened backup stay; another try works',
      () async {
        final TestBackup b = await fullBackup();
        final RestoreService s = service();
        final OpenedBackup opened = await open(s, b.backup, b.key);
        await lock.tryAcquire();
        await expectLater(
          s.restore(opened, opened.newest),
          throwsA(
            isA<BackupException>().having(
              (e) => e.message,
              'message',
              'Trwa kopia w tle — spróbuj za chwilę.',
            ),
          ),
        );
        await lock.release();
        expect(s.databaseClosed, isFalse);
        expect(restoreIncomingDir(data).existsSync(), isFalse);
        expect(
          Directory('${restoreStagingDir(data).path}/opened').existsSync(),
          isTrue,
        );

        await s.restore(opened, opened.newest);
        expect(
          (await liveAfterRestore()).fingerprint,
          b.manifest.dataFingerprint,
        );
      },
    );

    test(
      'the opened backup gone before step 2 (the app was killed between the steps)',
      () async {
        final TestBackup b = await fullBackup();
        final RestoreService s = service();
        final OpenedBackup opened = await open(s, b.backup, b.key);
        // The next start: no marker, so the staging goes.
        expect(await completePendingRestore(data), isFalse);
        expect(restoreStagingDir(data).existsSync(), isFalse);
        await expectLater(
          s.restore(opened, opened.newest),
          throwsA(
            isA<RestoreOpenedGone>().having(
              (e) => e.message,
              'message',
              'Otwarta kopia zniknęła z telefonu. Otwórz kopię jeszcze raz.',
            ),
          ),
        );
        await expectUntouched();
      },
    );

    test('discard deletes the opened backup — the data in the clear', () async {
      final TestBackup b = await fullBackup();
      final RestoreService s = service();
      await open(s, b.backup, b.key);
      expect(restoreStagingDir(data).existsSync(), isTrue);
      await s.discard();
      await expectUntouched();
    });
  });

  group('condition 3: an older backup through the app\'s migrations', () {
    // ISSUE-033: the first real step, with the app's own database class.
    test('a backup from before the avatars (schema v1): the data as it was, '
        'version $_now', () async {
      final TestBackup b = await writeTestBackup(
        Directory('${tmp.path}/v1'),
        days: {
          '2026-12-14': await asV1(
            await madeUpDatabase(
              File('${tmp.path}/s/1.db'),
              withoutMeetings: 2,
            ),
          ),
          '2026-12-15': await asV1(
            await madeUpDatabase(File('${tmp.path}/s/2.db')),
          ),
        },
      );
      expect(b.manifest.schemaVersion, 1);
      final RestoreService s = service();
      final OpenedBackup opened = await open(s, b.backup, b.key);
      for (final RestoreDay day in opened.days) {
        expect(day.schemaVersion, 1);
      }
      final RestoreResult result = await s.restore(opened, opened.newest);
      expect((result.schemaFrom, result.schemaTo), (1, _now));
      final DataState now = await stateOfFile(
        File('${data.path}/friendsheet.db'),
        without: tablesAddedIn.keys.toSet(),
      );
      expect(now.schemaVersion, _now);
      expect(now.fingerprint, b.manifest.dataFingerprint);
    });

    test('an avatar comes back with the backup', () async {
      final File source = await madeUpDatabase(File('${tmp.path}/s/a.db'));
      final AvatarLook look = AvatarLook.startFor(1);
      final FriendsheetDatabase made = FriendsheetDatabase(
        NativeDatabase(source),
      );
      await saveAvatar(made, 1, look);
      await made.close();
      final TestBackup b = await writeTestBackup(
        Directory('${tmp.path}/awatar'),
        days: {'2026-12-15': source},
      );
      final RestoreService s = service();
      final OpenedBackup opened = await open(s, b.backup, b.key);
      await s.restore(opened, opened.newest);
      final FriendsheetDatabase now = FriendsheetDatabase(
        NativeDatabase(File('${data.path}/friendsheet.db')),
      );
      expect(await readAvatars(now), {1: look});
      await now.close();
    });

    test(
      'a backup restored by the next version of the app: its user_version, the numbers unchanged',
      () async {
        final TestBackup b = await fullBackup();
        final RestoreService s = service(
          schemaVersion: _next,
          openDatabase: (f) => _Next(NativeDatabase(f)),
        );
        final OpenedBackup opened = await open(s, b.backup, b.key);
        final List<RestoreStep> steps = [];
        final RestoreResult result = await s.restore(
          opened,
          opened.newest,
          onStep: steps.add,
        );
        expect(steps, [RestoreStep.migrating, RestoreStep.replacing]);
        expect((result.schemaFrom, result.schemaTo), (_now, _next));
        final Database raw = sqlite3.open('${data.path}/friendsheet.db');
        try {
          expect(raw.userVersion, _next);
          expect(
            raw.select('PRAGMA integrity_check').single.values.single,
            'ok',
          );
          expect(
            raw.select('PRAGMA table_info(persons)').map((r) => r['name']),
            contains('testowa_ksywka'),
          );
          for (final MapEntry<String, int> t
              in b.manifest.recordCounts.entries) {
            expect(
              raw.select('SELECT count(*) AS c FROM "${t.key}"').single['c'],
              t.value,
              reason: t.key,
            );
          }
        } finally {
          raw.close();
        }
      },
    );

    test('an older day state too', () async {
      final TestBackup b = await writeTestBackup(
        Directory('${tmp.path}/dni'),
        days: {
          '2026-12-14': await madeUpDatabase(File('${tmp.path}/s/1.db')),
          '2026-12-15': await madeUpDatabase(
            File('${tmp.path}/s/2.db'),
            withoutMeetings: 4,
          ),
        },
      );
      final RestoreService s = service(
        schemaVersion: _next,
        openDatabase: (f) => _Next(NativeDatabase(f)),
      );
      final OpenedBackup opened = await open(s, b.backup, b.key);
      final RestoreDay day = opened.days.singleWhere(
        (d) => d.day == '2026-12-14',
      );
      await s.restore(opened, day);
      final Database raw = sqlite3.open('${data.path}/friendsheet.db');
      try {
        expect(raw.userVersion, _next);
        expect(
          raw.select('SELECT count(*) AS c FROM meetings').single['c'],
          day.rowCounts!['meetings'],
        );
      } finally {
        raw.close();
      }
    });

    test(
      'a migration that does not reach the next version: refused, the phone untouched, the opened backup kept',
      () async {
        final TestBackup b = await fullBackup();
        final RestoreService s = service(
          schemaVersion: _next,
          openDatabase: (f) => _Next(NativeDatabase(f), failing: true),
        );
        final OpenedBackup opened = await open(s, b.backup, b.key);
        await expectLater(
          s.restore(opened, opened.newest),
          throwsA(
            isA<BackupException>().having(
              (e) => e.message,
              'message',
              'Nie udało się przenieść danych z kopii do tej wersji aplikacji.',
            ),
          ),
        );
        expect(s.databaseClosed, isFalse);
        expect(
          Directory('${restoreStagingDir(data).path}/opened').existsSync(),
          isTrue,
        );
        await s.discard();
        await expectUntouched();
      },
    );
  });

  group('condition 5: a day state of the backup', () {
    test(
      'a meeting deleted on day 2 is back after restoring day 1; the fingerprint is day 1\'s',
      () async {
        final TestBackup b = await writeTestBackup(
          Directory('${tmp.path}/dni'),
          days: {
            '2026-12-14': await madeUpDatabase(File('${tmp.path}/s/1.db')),
            '2026-12-15': await madeUpDatabase(
              File('${tmp.path}/s/2.db'),
              withoutMeetings: 5,
            ),
          },
        );
        final List<RestoreOpenStep> steps = [];
        final RestoreService s = service();
        final OpenedBackup opened = await open(
          s,
          b.backup,
          b.key,
          steps: steps,
        );
        expect(steps.last, RestoreOpenStep.readingDays);
        expect(opened.days.map((d) => (d.day, d.newest)), [
          ('2026-12-15', true),
          ('2026-12-14', false),
        ]);
        final RestoreDay newest = opened.days.first;
        final RestoreDay day1 = opened.days.last;
        expect(day1.rowCounts!['meetings'], newest.rowCounts!['meetings']! + 5);
        expect(
          day1.fingerprint,
          b.manifest.history
              .singleWhere((d) => d.day == '2026-12-14')
              .dataFingerprint,
        );

        final RestoreResult result = await s.restore(opened, day1);
        expect(result.day, '2026-12-14');
        final DataState restored = await liveAfterRestore();
        expect(restored.fingerprint, day1.fingerprint);
        expect(restored.rowCounts['meetings'], day1.rowCounts!['meetings']);
      },
    );

    test(
      'a damaged day state is listed as damaged, cannot be restored, and the others can',
      () async {
        final TestBackup b = await writeTestBackup(
          Directory('${tmp.path}/dni'),
          days: {
            '2026-12-13': await madeUpDatabase(
              File('${tmp.path}/s/0.db'),
              withoutMeetings: 2,
            ),
            '2026-12-14': await madeUpDatabase(File('${tmp.path}/s/1.db')),
            '2026-12-15': await madeUpDatabase(
              File('${tmp.path}/s/2.db'),
              withoutMeetings: 5,
            ),
          },
        );
        final File damaged = await repack(
          b,
          Directory('${tmp.path}/w'),
          change: (o) => File(
            '${o.path}/history/2026-12-13.db',
          ).writeAsStringSync('to nie jest baza SQLite'),
          resum: true,
        );
        final RestoreService s = service();
        final OpenedBackup opened = await open(s, damaged, b.key);
        final RestoreDay bad = opened.days.singleWhere(
          (d) => d.day == '2026-12-13',
        );
        expect(bad.damaged, isTrue);
        await expectLater(
          s.restore(opened, bad),
          throwsA(
            isA<RestoreDayDamaged>().having(
              (e) => e.message,
              'message',
              'Stan z tego dnia jest uszkodzony — wybierz inny dzień.',
            ),
          ),
        );
        final RestoreDay good = opened.days.singleWhere(
          (d) => d.day == '2026-12-14',
        );
        await s.restore(opened, good);
        expect((await liveAfterRestore()).fingerprint, good.fingerprint);
      },
    );

    test(
      'the day states after a restore: the phone\'s and the backup\'s together, the backup\'s winning on a day both have, '
      'the 30 newest kept',
      () async {
        // The phone: its own states for 2026-11-01 … 2026-11-30 and 2026-12-14.
        final Directory history = Directory('${data.path}/history')
          ..createSync();
        for (int d = 1; d <= 30; d++) {
          File(
            '${history.path}/2026-11-${d.toString().padLeft(2, '0')}.db',
          ).writeAsStringSync('telefon $d');
        }
        File(
          '${history.path}/2026-12-14.db',
        ).writeAsStringSync('telefon 14 grudnia');
        // The backup: 2026-12-14 and 2026-12-15.
        final TestBackup b = await writeTestBackup(
          Directory('${tmp.path}/dni'),
          days: {
            '2026-12-14': await madeUpDatabase(File('${tmp.path}/s/1.db')),
            '2026-12-15': await madeUpDatabase(
              File('${tmp.path}/s/2.db'),
              withoutMeetings: 5,
            ),
          },
        );
        final RestoreService s = service();
        final OpenedBackup opened = await open(s, b.backup, b.key);
        await s.restore(opened, opened.newest);

        final List<String> days = [
          for (final File f in history.listSync().whereType<File>())
            f.uri.pathSegments.last,
        ]..sort();
        expect(days, hasLength(30));
        expect(days.first, '2026-11-03.db');
        expect(days.last, '2026-12-15.db');
        // The day both had: the backup's state, a real database.
        final Database raw = sqlite3.open(
          '${history.path}/2026-12-14.db',
          mode: OpenMode.readOnly,
        );
        try {
          expect(raw.userVersion, _now);
        } finally {
          raw.close();
        }
        expect(
          File('${history.path}/2026-11-03.db').readAsStringSync(),
          'telefon 3',
        );
      },
    );
  });

  group('decision D3 (Grobing): the backup after a restore', () {
    Future<void> freshPhone() async {
      await live.close();
      File('${data.path}/friendsheet.db').deleteSync();
      live = FriendsheetDatabase(
        NativeDatabase(
          await madeUpDatabase(
            File('${data.path}/friendsheet.db'),
            empty: true,
          ),
        ),
      );
    }

    test(
      'a fresh phone goes on with the restored key, to the file it was restored from',
      () async {
        await freshPhone();
        final TestBackup b = await fullBackup();
        final RestoreService s = service();
        final String backupUri = docs.add(b.backup);
        final OpenedBackup opened = await s.open(
          backupUri: backupUri,
          keyUri: docs.add(b.key, name: 'klucz.age'),
          passphrase: restorePassphrase,
        );
        expect(
          (await s.restore(opened, opened.newest)).backup,
          RestoredBackup.continued,
        );
        // ui review U1: the last successful backup is the one restored from — not "kopii jeszcze nie było" — and no
        // data stamp, so the background backup still comes after its quiet.
        final BackupSettings continued = (await BackupSettingsStore(
          File('${data.path}/backup.json'),
        ).read())!;
        expect(
          continued.lastSuccessAt!.isAtSameMomentAs(b.manifest.createdAt),
          isTrue,
        );
        expect(continued.lastSuccessDays, 1);
        expect(continued.lastSuccessOldestDay, '2026-12-15');
        expect(continued.lastSuccessStamp, isNull);
        expect(continued.lastSuccessInBackground, isFalse);
        expect(continued.lastAttemptFailed, isFalse);
        final BackupSettings settings = (await BackupSettingsStore(
          File('${data.path}/backup.json'),
        ).read())!;
        expect(settings.recipient, b.identity.recipient.encode());
        expect(settings.documentUri, backupUri);
        expect(drive.kept, {backupUri});
        final String json = File('${data.path}/backup.json').readAsStringSync();
        expect(json, isNot(contains('AGE-SECRET-KEY')));
        expect(json, isNot(contains(restorePassphrase)));
      },
    );

    test(
      'a fresh phone whose provider does not let the app write: not configured',
      () async {
        await freshPhone();
        docs.writable = false;
        final TestBackup b = await fullBackup();
        final RestoreService s = service();
        final OpenedBackup opened = await open(s, b.backup, b.key);
        expect(
          (await s.restore(opened, opened.newest)).backup,
          RestoredBackup.notConfigured,
        );
        expect(File('${data.path}/backup.json').existsSync(), isFalse);
        expect(drive.kept, isEmpty);
      },
    );

    test('a phone with a backup keeps it: same key, same file', () async {
      const BackupSettings mine = BackupSettings(
        recipient: 'age1telefonowy',
        documentUri: 'content://fake/moja-kopia',
      );
      await BackupSettingsStore(File('${data.path}/backup.json')).write(mine);
      final TestBackup b = await fullBackup();
      final RestoreService s = service();
      final OpenedBackup opened = await open(s, b.backup, b.key);
      expect(
        (await s.restore(opened, opened.newest)).backup,
        RestoredBackup.kept,
      );
      final BackupSettings after = (await BackupSettingsStore(
        File('${data.path}/backup.json'),
      ).read())!;
      expect(after.recipient, mine.recipient);
      expect(after.documentUri, mine.documentUri);
      expect(drive.kept, isEmpty);
    });
  });

  test('the key\'s secret never reaches a file of the phone', () async {
    final TestBackup b = await fullBackup();
    final RestoreService s = service();
    final OpenedBackup opened = await open(s, b.backup, b.key);
    for (final File f in data.listSync(recursive: true).whereType<File>()) {
      if (f.path.endsWith('.db')) continue;
      expect(
        f.readAsStringSync(encoding: const Utf8Codec(allowMalformed: true)),
        isNot(contains(b.identity.encode())),
        reason: f.path,
      );
    }
    await s.restore(opened, opened.newest);
    for (final File f in data.listSync(recursive: true).whereType<File>()) {
      if (f.path.endsWith('.db')) continue;
      expect(
        f.readAsStringSync(encoding: const Utf8Codec(allowMalformed: true)),
        isNot(contains(b.identity.encode())),
        reason: f.path,
      );
    }
  });
}
