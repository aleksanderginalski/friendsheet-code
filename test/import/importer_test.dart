import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/compare.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/importer.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';

// ISSUE-004 acceptance criteria on the made-up copy (test/support/fake_copy.dart). The same checks ran on the real copy
// through tool/import_check.dart; its result is in the task's Verification, without a single name.

/// The fake copy with one meeting renamed — "the data from before" for tests that need a database that is not empty.
Map<String, Object?> _earlierCopy() {
  final Map<String, Object?> copy = fakeCopy();
  data(copy, 'meetings', meetingId(4))['name'] =
      'Testowe spotkanie sprzed zmiany';
  return copy;
}

void main() {
  late FriendsheetDatabase db;
  setUp(() => db = memoryDatabase());
  tearDown(() => db.close());

  group('AC-1: the numbers in the database equal the numbers in the file', () {
    test(
      'every control number, counted in the file and with SQL in the database',
      () async {
        final ImportReport report = await importCopy(db, fakeCopy());
        expect(report.problems, isEmpty);
        expect(report.imported, isTrue);
        expect(report.inFile, fakeCopyCounts);
        expect(report.inDatabase, fakeCopyCounts);
        expect(report.inFile!.keys, controlCountLabels);
      },
    );

    test('the rows of every table', () async {
      await importCopy(db, fakeCopy());
      Future<int> count(String table) async =>
          (await rows(db, 'SELECT COUNT(*) AS n FROM $table')).single['n']!
              as int;
      expect(await count('meetings'), 6);
      expect(await count('notes'), 4);
      expect(await count('persons'), 5);
      expect(await count('nicknames'), 2);
      expect(await count('pairs'), 1);
      expect(await count('meeting_persons'), 6);
      expect(await count('activities'), 4);
      expect(await count('meeting_activities'), 7);
      expect(await count('friend_groups'), 2);
      expect(await count('group_members'), 4);
      expect(await count('topics'), 3);
      expect(await count('topic_persons'), 3);
      for (final String table in ['media', 'meeting_media', 'person_media']) {
        expect(await count(table), 0, reason: table);
      }
    });
  });

  group('AC-2: field by field, no difference', () {
    test('the comparison finds nothing after the import', () async {
      await importCopy(db, fakeCopy());
      expect(
        await compareWithCopy(db, readFirebaseCopy(fakeCopy()).copy!),
        isEmpty,
      );
    });

    test(
      'a write that differs from the file is rolled back, with what differs named',
      () async {
        // A trigger stands for a mistake in the write: it changes a note right after it is written.
        await importCopy(db, _earlierCopy());
        final String before = await fingerprintOf(db);
        await db.customStatement(
          'CREATE TRIGGER testowa_zmiana AFTER INSERT ON notes WHEN NEW.position = 2 '
          "BEGIN UPDATE notes SET content = 'Zmyślona zmiana' WHERE id = NEW.id; END",
        );
        final ImportReport report = await importCopy(db, fakeCopy());
        expect(report.imported, isFalse);
        expect(report.problems.map((p) => p.message), [
          'po zapisie, import cofnięty — spotkanie: w bazie inne notatki',
        ]);
        expect(await fingerprintOf(db), before);
        expect(report.inDatabase['notatki'], 4);
      },
    );

    test(
      'the days are the Polish calendar\'s (ADR-002), whatever the device',
      () async {
        await importCopy(db, fakeCopy());
        for (final MapEntry<int, String> e in fakeMeetingDays.entries) {
          final List<Map<String, Object?>> found = await rows(
            db,
            'SELECT day FROM meetings WHERE legacy_id = ?',
            [meetingId(e.key)],
          );
          expect(found.single['day'], e.value, reason: 'meeting ${e.key}');
        }
      },
    );

    test('instants keep their microseconds, in UTC (ADR-002)', () async {
      await importCopy(db, fakeCopy());
      final Map<String, Object?> row = (await rows(
        db,
        'SELECT created_at FROM meetings WHERE legacy_id = ?',
        [meetingId(1)],
      )).single;
      expect(row['created_at'], '2026-01-15T20:01:02.003004Z');
    });

    test(
      'a pair is one row, and each topic is for its one person (ADR-003, no merging)',
      () async {
        await importCopy(db, fakeCopy());
        expect(
          await rows(
            db,
            'SELECT a.legacy_id AS a, b.legacy_id AS b FROM pairs '
            'JOIN persons a ON a.id = person_a_id JOIN persons b ON b.id = person_b_id',
          ),
          [
            {'a': personId(1), 'b': personId(2)},
          ],
        );
        expect(
          await rows(
            db,
            'SELECT t.legacy_id AS t, p.legacy_id AS p FROM topic_persons '
            'JOIN topics t ON t.id = topic_id JOIN persons p ON p.id = person_id ORDER BY t.id',
          ),
          [
            {'t': topicId(1), 'p': personId(1)},
            {'t': topicId(2), 'p': personId(3)},
            {'t': topicId(3), 'p': personId(4)},
          ],
        );
      },
    );
  });

  test(
    'AC-3: meetings without participants come in and are found by their day',
    () async {
      await importCopy(db, fakeCopy());
      final List<Map<String, Object?>> without = await rows(
        db,
        'SELECT legacy_id, day FROM meetings m WHERE NOT EXISTS '
        '(SELECT 1 FROM meeting_persons mp WHERE mp.meeting_id = m.id) ORDER BY legacy_id',
      );
      expect(without.map((r) => r['legacy_id']), [meetingId(2), meetingId(5)]);
      // The query the meeting list will make, through the index on the day.
      final List<Map<String, Object?>> onTheDay = await rows(
        db,
        'SELECT legacy_id FROM meetings WHERE day = ?',
        ['2026-07-02'],
      );
      expect(onTheDay.single['legacy_id'], meetingId(2));
      final List<Map<String, Object?>> plan = await rows(
        db,
        "EXPLAIN QUERY PLAN SELECT legacy_id FROM meetings WHERE day = '2026-07-02'",
      );
      expect(plan.map((r) => r['detail']).join(' '), contains('meetings_day'));
    },
  );

  group('AC-4: a mismatch stops the import and leaves the earlier data untouched', () {
    Future<void> refusedAndUntouched(
      Map<String, Object?> copy,
      String problem,
    ) async {
      await importCopy(db, _earlierCopy());
      final String before = await fingerprintOf(db);
      final Map<String, int> countsBefore = await countsInDatabase(db);
      final ImportReport report = await importCopy(db, copy);
      expect(report.imported, isFalse);
      expect(report.problems.map((p) => p.message), contains(problem));
      expect(report.inDatabase, countsBefore);
      expect(await fingerprintOf(db), before);
    }

    test('an incomplete file', () async {
      final Map<String, Object?> copy = fakeCopy();
      documents(copy, 'persons').removeLast();
      await refusedAndUntouched(
        copy,
        'plik niepełny: osoby — według nagłówka 5, w pliku 4',
      );
    });

    test('a broken rule', () async {
      final Map<String, Object?> copy = fakeCopy();
      data(copy, 'meetings', meetingId(1))['weight'] = 4;
      await refusedAndUntouched(
        copy,
        'spotkanie: waga spoza 1, 2, 3, 5, 8, 13, 21',
      );
    });

    for (final String step in ['deleted', 'written', 'compared']) {
      test('an interruption after "$step" (as a crash there would)', () async {
        await importCopy(db, _earlierCopy());
        final String before = await fingerprintOf(db);
        await expectLater(
          importCopy(
            db,
            fakeCopy(),
            onStep: (s) {
              if (s == step) throw StateError('testowe przerwanie');
            },
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
        // And the database still takes the next import.
        expect((await importCopy(db, fakeCopy())).imported, isTrue);
      });
    }

    test(
      'the process killed in the middle: the files on disk at that moment open as the earlier data',
      () async {
        // At "written" every row of the new data has gone through SQLite; the database file and its rollback journal are
        // copied as they are, as if the process died there. A tiny page cache makes SQLite spill the change into the
        // database file before the commit, so the copy really needs the journal to come back.
        final Directory dir = await Directory.systemTemp.createTemp(
          'friendsheet_import_',
        );
        addTearDown(() => dir.delete(recursive: true));
        final File file = File('${dir.path}/friendsheet.db');
        FriendsheetDatabase open(File f) => FriendsheetDatabase(
          NativeDatabase(
            f,
            setup: (raw) => raw.execute('PRAGMA cache_size = 1'),
          ),
        );

        final FriendsheetDatabase live = open(file);
        expect((await importCopy(live, _earlierCopy())).imported, isTrue);
        final String before = await fingerprintOf(live);
        final List<int> fileBefore = await file.readAsBytes();

        final Directory crashed = Directory('${dir.path}/crashed')
          ..createSync();
        bool fileChanged = false;
        await expectLater(
          importCopy(
            live,
            fakeCopy(),
            onStep: (s) {
              if (s != 'written') return;
              fileChanged = !_sameBytes(file.readAsBytesSync(), fileBefore);
              for (final String suffix in ['', '-journal', '-wal']) {
                final File f = File('${file.path}$suffix');
                if (f.existsSync()) {
                  f.copySync('${crashed.path}/friendsheet.db$suffix');
                }
              }
              throw StateError('testowe przerwanie');
            },
          ),
          throwsStateError,
        );
        await live.close();
        expect(
          fileChanged,
          isTrue,
          reason: 'the change reached the file before the commit',
        );
        expect(
          File('${crashed.path}/friendsheet.db-journal').existsSync(),
          isTrue,
        );

        final FriendsheetDatabase reopened = open(
          File('${crashed.path}/friendsheet.db'),
        );
        expect(await fingerprintOf(reopened), before);
        await reopened.close();
      },
    );

    test(
      'the message names the kind, the field and how many — never a value',
      () async {
        final Map<String, Object?> copy = fakeCopy();
        data(copy, 'meetings', meetingId(1))['name'] = 'Wymyślone ${'y' * 60}';
        final ImportReport report = await importCopy(db, copy);
        expect(
          report.problems.single.toString(),
          'spotkanie: nazwa dłuższa niż 50 znaków',
        );
      },
    );
  });

  test('AC-5: an unknown field stops the import before any write', () async {
    await importCopy(db, _earlierCopy());
    final String before = await fingerprintOf(db);
    final Map<String, Object?> copy = fakeCopy();
    topicData(copy, 1, 1)['priority'] = 1;
    final ImportReport report = await importCopy(db, copy);
    expect(report.problems.map((p) => p.message), [
      'temat: nieznane pole data.priority',
    ]);
    expect(report.inFile, isNull);
    expect(await fingerprintOf(db), before);
  });

  group('AC-6: the same file gives the same fingerprint', () {
    test(
      'a second import into the same database, an import over other data, and into a fresh one',
      () async {
        expect((await importCopy(db, fakeCopy())).imported, isTrue);
        final String first = await fingerprintOf(db);
        expect((await importCopy(db, fakeCopy())).imported, isTrue);
        final String second = await fingerprintOf(db);

        final FriendsheetDatabase other = memoryDatabase();
        addTearDown(other.close);
        await importCopy(other, _earlierCopy());
        expect(await fingerprintOf(other), isNot(first));
        expect((await importCopy(other, fakeCopy())).imported, isTrue);
        final String overOther = await fingerprintOf(other);

        final FriendsheetDatabase fresh = memoryDatabase();
        addTearDown(fresh.close);
        await importCopy(fresh, fakeCopy());

        expect(second, first);
        expect(overOther, first);
        expect(await fingerprintOf(fresh), first);
      },
    );

    test(
      'ids follow createdAt, then legacy_id (ADR-001) — not the order in the file',
      () async {
        await importCopy(db, fakeCopy());
        Future<List<Object?>> order(String table) async => [
          for (final Map<String, Object?> r in await rows(
            db,
            'SELECT id, legacy_id FROM $table ORDER BY id',
          ))
            r['legacy_id'],
        ];
        // Meetings 3, 5 and 6 share createdAt; persons 4 and 5 too (person 5 comes first in the file).
        expect(await order('meetings'), [
          meetingId(4),
          meetingId(1),
          meetingId(3),
          meetingId(5),
          meetingId(6),
          meetingId(2),
        ]);
        expect(await order('persons'), [
          for (final int n in [1, 2, 3, 4, 5]) personId(n),
        ]);
        expect(await order('activities'), [
          for (final int n in [3, 1, 2, 4]) activityId(n),
        ]);
        expect(await order('topics'), [
          for (final int n in [1, 2, 3]) topicId(n),
        ]);
        final List<Map<String, Object?>> ids = await rows(
          db,
          'SELECT MIN(id) AS lo, MAX(id) AS hi, COUNT(*) AS n FROM notes',
        );
        expect(ids.single, {'lo': 1, 'hi': 4, 'n': 4});
      },
    );

    test('a child activity older than its parent still points at it', () async {
      await importCopy(db, fakeCopy());
      final List<Map<String, Object?>> child = await rows(
        db,
        'SELECT a.id AS id, p.legacy_id AS parent FROM activities a '
        'JOIN activities p ON p.id = a.parent_id WHERE a.legacy_id = ?',
        [activityId(3)],
      );
      expect(child.single, {'id': 1, 'parent': activityId(1)});
    });
  });

  test(
    'AC-7: Polish letters, emoji, spaces and empty surnames stay byte for byte',
    () async {
      await importCopy(db, fakeCopy());
      Future<Object?> value(String sql, String id) async =>
          (await rows(db, sql, [id])).single.values.single;
      expect(
        await value(
          'SELECT name FROM meetings WHERE legacy_id = ?',
          meetingId(1),
        ),
        emojiName,
      );
      expect(emojiName, endsWith(' '));
      expect(
        await value(
          'SELECT name FROM meetings WHERE legacy_id = ?',
          meetingId(5),
        ),
        fiftyCharacterName,
      );
      expect(
        [
          for (final Map<String, Object?> r in await rows(
            db,
            'SELECT n.content AS c FROM notes n JOIN meetings m ON m.id = n.meeting_id '
            'WHERE m.legacy_id = ? ORDER BY n.position',
            [meetingId(1)],
          ))
            r['c'],
        ],
        [
          'Zmyślona notatka pierwsza 🙂',
          'Zmyślona notatka: Zażółć gęślą jaźń',
          'Zmyślona notatka trzecia',
        ],
      );
      expect(
        await value(
          'SELECT n.content FROM nicknames n JOIN persons p ON p.id = n.person_id '
          'WHERE p.legacy_id = ? AND n.position = 0',
          personId(1),
        ),
        'Zmyślka 🙂',
      );
      expect(
        await value(
          'SELECT content FROM topics WHERE legacy_id = ?',
          topicId(1),
        ),
        'Przykładowy temat: Zażółć gęślą jaźń 🙂',
      );
      final List<Map<String, Object?>> lastNames = await rows(
        db,
        'SELECT legacy_id, last_name, quote(last_name) AS q FROM persons WHERE legacy_id IN (?, ?) ORDER BY legacy_id',
        [personId(3), personId(5)],
      );
      expect(lastNames[0], {
        'legacy_id': personId(3),
        'last_name': null,
        'q': 'NULL',
      });
      expect(lastNames[1], {
        'legacy_id': personId(5),
        'last_name': '',
        'q': "''",
      });
      // The bytes themselves, not only Dart's view of them.
      final List<Map<String, Object?>> hex = await rows(
        db,
        'SELECT hex(name) AS h FROM meetings WHERE legacy_id = ?',
        [meetingId(1)],
      );
      expect(
        hex.single['h'],
        utf8
            .encode(emojiName)
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join()
            .toUpperCase(),
      );
    },
  );

  group('nothing that no copy holds is ever deleted', () {
    test('a record made in this app: refused, untouched', () async {
      await importCopy(db, _earlierCopy());
      await db.customStatement(
        "INSERT INTO persons (first_name, created_at) VALUES ('Wymyślona Nowa', '2026-12-15T10:00:00.000000Z')",
      );
      final String before = await fingerprintOf(db);
      final ImportReport report = await importCopy(db, fakeCopy());
      expect(report.imported, isFalse);
      // D5 = a (ISSUE-010): the number in the sentence, not "— N razy".
      expect(report.problems.single.message, madeHereMessage(1));
      expect(report.problems.single.message, contains('import by go skasował'));
      expect(report.problems.single.count, 1);
      expect(await fingerprintOf(db), before);
    });

    test('a photo: refused, untouched', () async {
      await importCopy(db, _earlierCopy());
      await db.customStatement(
        "INSERT INTO media (relative_path) VALUES ('testowe/zdjecie.jpg')",
      );
      final String before = await fingerprintOf(db);
      expect((await importCopy(db, fakeCopy())).imported, isFalse);
      expect(await fingerprintOf(db), before);
    });

    test('an import leaves nothing that looks made here', () async {
      await importCopy(db, fakeCopy());
      expect(await recordsMadeInThisApp(db), 0);
    });
  });

  group('the file', () {
    late Directory dir;
    setUp(
      () async =>
          dir = await Directory.systemTemp.createTemp('friendsheet_copy_'),
    );
    tearDown(() => dir.delete(recursive: true));

    test('is only read: the same SHA-256 before and after', () async {
      final File file = File('${dir.path}/kopia.json')
        ..writeAsStringSync(jsonEncode(fakeCopy()));
      final Digest before = sha256.convert(file.readAsBytesSync());
      final DateTime modified = file.lastModifiedSync();
      expect((await importCopyFile(db, file)).imported, isTrue);
      expect(sha256.convert(file.readAsBytesSync()), before);
      expect(file.lastModifiedSync(), modified);
    });

    test('not JSON, not UTF-8 or missing: refused with the reason', () async {
      final File notJson = File('${dir.path}/a.json')
        ..writeAsStringSync('{"user": ');
      final File notUtf8 = File('${dir.path}/b.json')
        ..writeAsBytesSync([0x7B, 0xFF, 0xFE, 0x7D]);
      final File missing = File('${dir.path}/brak.json');
      expect(
        (await importCopyFile(db, notJson)).problems.single.message,
        'plik: to nie jest JSON',
      );
      for (final File f in [notUtf8, missing]) {
        expect(
          (await importCopyFile(db, f)).problems.single.message,
          'plik: nie da się go odczytać jako tekstu UTF-8',
        );
      }
    });
  });
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
