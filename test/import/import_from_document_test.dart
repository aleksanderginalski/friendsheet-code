import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_from_document.dart';
import 'package:friendsheet/import/importer.dart';

import '../support/backup_fakes.dart';
import '../support/database_helpers.dart';
import '../support/fake_copy.dart';
import '../support/fake_documents.dart';

// ISSUE-005: the import from the "Stan danych" screen — the picked file copied to the cache, imported, the copy
// deleted; every way out leaves the data as it was unless the import committed. On made-up copies only.
// ISSUE-006: the import holds the data lock the backup holds, and a committed import asks for a backup.
void main() {
  late FriendsheetDatabase db;
  late Directory cache;
  late FakeDataLock lock;
  setUp(() async {
    db = memoryDatabase();
    cache = await Directory.systemTemp.createTemp('friendsheet_cache_');
    lock = FakeDataLock();
  });
  tearDown(() async {
    await db.close();
    await cache.delete(recursive: true);
  });

  File cacheCopy() => File('${cache.path}/$importCacheFileName');

  /// The data from before: the fake copy with one meeting renamed.
  Future<String> importEarlierData() async {
    final Map<String, Object?> copy = fakeCopy();
    data(copy, 'meetings', meetingId(4))['name'] =
        'Testowe spotkanie sprzed zmiany';
    expect((await importCopy(db, copy)).imported, isTrue);
    return fingerprintOf(db);
  }

  test(
    'a picked copy is imported, with the file\'s name, size and time; the cache copy is gone',
    () async {
      final FakeCopyDocuments documents = FakeCopyDocuments(
        content: jsonEncode(fakeCopy()),
      );
      int picked = 0;
      final DocumentImport result = await importFromDocument(
        db,
        documents,
        cache,
        lock: lock,
        onPicked: () => picked++,
      );

      expect(result, isA<ImportDone>());
      final ImportDone done = result as ImportDone;
      expect(done.report.imported, isTrue);
      expect(done.report.inFile, fakeCopyCounts);
      expect(done.report.inDatabase, fakeCopyCounts);
      expect(done.name, 'kopia-wymyslona.json');
      expect(done.size, utf8.encode(documents.content!).length);
      expect(done.elapsed, greaterThanOrEqualTo(Duration.zero));
      expect(picked, 1);
      expect(documents.lastMaxBytes, copyMaxBytes);
      expect(copyMaxBytes, 50 * 1024 * 1024);
      expect(documents.lastTarget!.path, cacheCopy().path);
      expect(cacheCopy().existsSync(), isFalse);
    },
  );

  test('the window closed: nothing happens, and nothing is read', () async {
    final String before = await importEarlierData();
    int picked = 0;
    final DocumentImport result = await importFromDocument(
      db,
      FakeCopyDocuments(),
      cache,
      lock: lock,
      onPicked: () => picked++,
    );
    expect(result, isA<ImportCancelled>());
    expect(picked, 0);
    expect(await fingerprintOf(db), before);
  });

  test(
    'a cache copy left by a killed import is deleted at the start of the next one',
    () async {
      cacheCopy().writeAsStringSync('{"testowy": "pozostałość"}');
      await importFromDocument(db, FakeCopyDocuments(), cache, lock: lock);
      expect(cacheCopy().existsSync(), isFalse);
    },
  );

  group(
    'the file cannot be read: a Polish message without a path, the data as it was',
    () {
      const Map<String, String> messages = {
        'too_large':
            'plik jest większy niż 50 MB — to nie jest kopia pierwszej wersji',
        'not_found': 'pliku nie ma już w tym miejscu',
        'no_access': 'system nie dał dostępu do pliku',
        'read_failed': 'nie da się odczytać pliku',
        'testowy_nieznany_kod': 'nie da się odczytać pliku',
      };
      for (final MapEntry<String, String> e in messages.entries) {
        test(e.key, () async {
          final String before = await importEarlierData();
          final DocumentImport result = await importFromDocument(
            db,
            FakeCopyDocuments(
              content: jsonEncode(fakeCopy()),
              readError: e.key,
            ),
            cache,

            lock: lock,
          );
          expect(result, isA<ImportReadFailed>());
          final ImportReadFailed failed = result as ImportReadFailed;
          expect(failed.message, e.value);
          expect(failed.message, isNot(contains(cache.path)));
          expect(failed.message, isNot(contains('content://')));
          expect(failed.name, 'kopia-wymyslona.json');
          expect(await fingerprintOf(db), before);
          expect(cacheCopy().existsSync(), isFalse);
        });
      }

      test('a window already open', () async {
        int picked = 0;
        final DocumentImport result = await importFromDocument(
          db,
          FakeCopyDocuments(openError: 'busy'),
          cache,
          lock: lock,
          onPicked: () => picked++,
        );
        expect(
          (result as ImportReadFailed).message,
          'okno wyboru pliku jest już otwarte',
        );
        expect(picked, 0);
      });
    },
  );

  test('no name or size from the provider: the import still runs', () async {
    final DocumentImport result = await importFromDocument(
      db,
      FakeCopyDocuments(content: jsonEncode(fakeCopy()), infoError: true),
      cache,

      lock: lock,
    );
    final ImportDone done = result as ImportDone;
    expect(done.report.imported, isTrue);
    expect(done.name, isNull);
    expect(done.size, isNull);
  });

  test(
    'a copy the import refuses: its problems, the data as it was, no cache copy',
    () async {
      final String before = await importEarlierData();
      final Map<String, Object?> broken = fakeCopy();
      data(broken, 'meetings', meetingId(1))['testowePole'] =
          'Wymyślona wartość';
      final DocumentImport result = await importFromDocument(
        db,
        FakeCopyDocuments(content: jsonEncode(broken)),
        cache,

        lock: lock,
      );
      final ImportDone done = result as ImportDone;
      expect(done.report.imported, isFalse);
      expect(
        done.report.problems.map((p) => p.message),
        contains('spotkanie: nieznane pole data.testowePole'),
      );
      expect(done.report.problems.join(), isNot(contains('Wymyślona wartość')));
      expect(await fingerprintOf(db), before);
      expect(cacheCopy().existsSync(), isFalse);
    },
  );

  test(
    'interrupted in the middle of writing: ImportFailed with the error\'s type only, the data as it was',
    () async {
      final String before = await importEarlierData();
      // A failure inside the transaction, after the old rows are deleted and while the new ones are written.
      await db.customStatement(
        'CREATE TRIGGER testowy_blad BEFORE INSERT ON notes '
        "BEGIN SELECT RAISE(ABORT, 'Testowy błąd zapisu'); END",
      );
      final DocumentImport result = await importFromDocument(
        db,
        FakeCopyDocuments(content: jsonEncode(fakeCopy())),
        cache,

        lock: lock,
      );
      expect(result, isA<ImportFailed>());
      final ImportFailed failed = result as ImportFailed;
      expect(failed.errorType, 'SqliteException');
      expect(failed.name, 'kopia-wymyslona.json');
      expect(await fingerprintOf(db), before);
      expect(cacheCopy().existsSync(), isFalse);
    },
  );

  group('ISSUE-006: the data lock and the backup', () {
    test(
      'a backup holds the lock: a refusal with the busy message, no window opens, the data as it was',
      () async {
        final String before = await importEarlierData();
        await lock.tryAcquire(); // the background backup
        final FakeCopyDocuments documents = FakeCopyDocuments(
          content: jsonEncode(fakeCopy()),
        );
        int picked = 0;
        int asked = 0;
        final DocumentImport result = await importFromDocument(
          db,
          documents,
          cache,
          lock: lock,
          onPicked: () => picked++,
          onImported: () async => asked++,
        );
        expect(result, isA<ImportReadFailed>());
        expect(
          (result as ImportReadFailed).message,
          'Trwa kopia w tle — spróbuj za chwilę.',
        );
        expect(result.name, isNull, reason: 'no file was picked');
        expect(documents.opened, 0);
        expect(picked, 0);
        expect(asked, 0);
        expect(lock.held, isTrue, reason: 'the backup still holds it');
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'the lock is held from before the window to the end, then released',
      () async {
        final FakeCopyDocuments documents = FakeCopyDocuments(
          content: jsonEncode(fakeCopy()),
        );
        bool heldInWindow = false;
        documents.openGate = Completer<void>();
        final Future<DocumentImport> running = importFromDocument(
          db,
          documents,
          cache,
          lock: lock,
        );
        await Future<void>.delayed(Duration.zero);
        heldInWindow = lock.held;
        documents.openGate!.complete();
        await running;
        expect(heldInWindow, isTrue);
        expect(lock.held, isFalse);
        expect(lock.acquired, 1);
      },
    );

    test(
      'released after every outcome: closed window, refusal, failure',
      () async {
        await importFromDocument(db, FakeCopyDocuments(), cache, lock: lock);
        expect(lock.held, isFalse, reason: 'window closed');
        final Map<String, Object?> broken = fakeCopy();
        data(broken, 'meetings', meetingId(1))['testowePole'] = 'Wymyślona';
        await importFromDocument(
          db,
          FakeCopyDocuments(content: jsonEncode(broken)),
          cache,
          lock: lock,
        );
        expect(lock.held, isFalse, reason: 'refusal');
        await db.customStatement(
          'CREATE TRIGGER testowy_blad BEFORE INSERT ON notes '
          "BEGIN SELECT RAISE(ABORT, 'Testowy błąd zapisu'); END",
        );
        await importFromDocument(
          db,
          FakeCopyDocuments(content: jsonEncode(fakeCopy())),
          cache,
          lock: lock,
        );
        expect(lock.held, isFalse, reason: 'failure');
      },
    );

    test(
      'only a committed import asks for a backup — its writes notify no drift stream',
      () async {
        int asked = 0;
        Future<void> ask() async => asked++;
        await importFromDocument(
          db,
          FakeCopyDocuments(content: jsonEncode(fakeCopy())),
          cache,
          lock: lock,
          onImported: ask,
        );
        expect(asked, 1);
        await importFromDocument(
          db,
          FakeCopyDocuments(),
          cache,
          lock: lock,
          onImported: ask,
        );
        final Map<String, Object?> broken = fakeCopy();
        data(broken, 'meetings', meetingId(1))['testowePole'] = 'Wymyślona';
        await importFromDocument(
          db,
          FakeCopyDocuments(content: jsonEncode(broken)),
          cache,
          lock: lock,
          onImported: ask,
        );
        expect(asked, 1, reason: 'closed window and refusal ask nothing');
      },
    );
  });
}
