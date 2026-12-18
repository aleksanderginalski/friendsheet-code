import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/persons/pair_writer.dart';
import 'package:friendsheet/topics/topic_writer.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';
import '../support/topic_fixtures.dart';

// ISSUE-015 (vault backlog/issues/ISSUE-015-topics.md → AC → evidence): the write path of topics — conditions 2 (added
// and corrected), 3 (discussed, "Cofnij", opened again), 4 (deleted, "Cofnij"), 6 (a pair's topic: each change to its
// copy too, in the same transaction — ADR-004) and 9 (the next import refuses after each change, goes on after "Cofnij").
// In personsJournal Testyna (1) and Przykładek (2) are a pair since 2015; Łżyna (3) has none. Only made-up texts.

void main() {
  late FriendsheetDatabase db;
  final DateTime now = DateTime.utc(2026, 12, 18, 20, 0, 0, 0, 7);
  final DateTime era = DateTime.utc(2020, 3, 1);

  /// The topics: a pair's topic (two copies), Testyna's own, Łżyna's, and a pair's discussed one.
  late int shared, sharedCopy, own, single, discussed, discussedCopy;
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
    shared = await addTestTopic(
      db,
      P.testyna,
      'Wymyślony wspólny temat',
      created: era,
      label: 'July 2027',
    );
    sharedCopy = await addTestTopic(
      db,
      P.przykladek,
      'wymyślony wspólny temat ',
      created: era,
      label: 'July 2027',
    );
    own = await addTestTopic(
      db,
      P.testyna,
      '  Testowy temat własny ',
      created: era.add(const Duration(days: 1)),
    );
    single = await addTestTopic(db, P.lzyna, 'Zmyślony temat', created: era);
    discussed = await addTestTopic(
      db,
      P.testyna,
      'Przykładowy omówiony',
      created: era,
      archived: DateTime.utc(2021),
    );
    discussedCopy = await addTestTopic(
      db,
      P.przykladek,
      'Przykładowy omówiony',
      created: era,
      archived: DateTime.utc(2021),
    );
  });
  tearDown(() => db.close());

  Future<Map<String, Object?>> topic(int id) async =>
      (await rows(db, 'SELECT * FROM topics WHERE id = ?', [id])).single;
  Future<List<int>> whose(int id) async => [
    for (final r in await rows(
      db,
      'SELECT person_id FROM topic_persons WHERE topic_id = ? ORDER BY person_id',
      [id],
    ))
      r['person_id']! as int,
  ];
  Future<int> count(String sql) async =>
      (await rows(db, sql)).single.values.single! as int;
  Never fail(String step) => throw StateError('przerwane po $step');

  group('condition 2: a topic added', () {
    test(
      'trimmed, created now, no legacy_id, one person — nothing else changes',
      () async {
        final int before = await count('SELECT COUNT(*) FROM topics');
        final int id = await addTopic(
          db,
          P.lzyna,
          '  Wymyślony nowy temat  ',
          label: 'March 2027',
          now: now,
        );
        final Map<String, Object?> t = await topic(id);
        expect(t['content'], 'Wymyślony nowy temat');
        expect(t['context_label'], 'March 2027');
        expect(t['legacy_id'], isNull);
        expect(t['archived_at'], isNull);
        expect(DateTime.parse(t['created_at']! as String), now);
        expect(await whose(id), [P.lzyna]);
        expect(await count('SELECT COUNT(*) FROM topics'), before + 1);
      },
    );

    test(
      'a person in a pair: the partner gets a copy with the same moment (the first version)',
      () async {
        final int id = await addTopic(
          db,
          P.przykladek,
          'Wymyślony temat pary',
          now: now,
        );
        final List<Map<String, Object?>> both = await rows(
          db,
          'SELECT t.created_at, tp.person_id FROM topics t JOIN topic_persons tp ON tp.topic_id = t.id '
          "WHERE t.content = 'Wymyślony temat pary' ORDER BY tp.person_id",
        );
        expect(
          [for (final r in both) r['person_id']],
          [P.testyna, P.przykladek],
        );
        expect(both.first['created_at'], both.last['created_at']);
        expect(await whose(id), [P.przykladek]);
      },
    );

    test(
      'empty, a person gone, interrupted after the first copy: refused, nothing written',
      () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          addTopic(db, P.lzyna, '   ', now: now),
          throwsA(isA<TopicRejected>()),
        );
        await expectLater(
          addTopic(db, 999, 'Wymyślony', now: now),
          throwsA(isA<TopicRejected>()),
        );
        await expectLater(
          addTopic(
            db,
            P.testyna,
            'Wymyślony',
            now: now,
            afterStep: (s) async => s == 'topic' ? fail(s) : null,
          ),
          throwsStateError,
        );
        await expectLater(
          addTopic(
            db,
            P.testyna,
            'Wymyślony',
            now: now,
            afterStep: (s) async => s == 'copy' ? fail(s) : null,
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
      },
    );
  });

  group('condition 2: a topic corrected', () {
    test(
      'the text as stored — to the letter, its spaces too — writes nothing',
      () async {
        final String before = await fingerprintOf(db);
        expect(
          await updateTopic(db, own, '  Testowy temat własny ', label: null),
          isFalse,
        );
        expect(await fingerprintOf(db), before);
        // The field touched — its spaces taken off — is a change: the trimmed text is written (as osoba.md #R12).
        expect(
          await updateTopic(db, own, 'Testowy temat własny', label: null),
          isTrue,
        );
        expect((await topic(own))['content'], 'Testowy temat własny');
      },
    );

    test(
      'a new text is trimmed; created_at, legacy_id, people and discussing stay',
      () async {
        final Map<String, Object?> before = await topic(single);
        expect(
          await updateTopic(
            db,
            single,
            '  Zmyślony temat po poprawce ',
            label: 'May 2027',
          ),
          isTrue,
        );
        final Map<String, Object?> after = await topic(single);
        expect(after['content'], 'Zmyślony temat po poprawce');
        expect(after['context_label'], 'May 2027');
        for (final String k in [
          'id',
          'legacy_id',
          'created_at',
          'archived_at',
        ]) {
          expect(after[k], before[k], reason: k);
        }
        expect(await whose(single), [P.lzyna]);
      },
    );

    test(
      'only "kiedy": the text stays as stored; "Bez daty" writes none',
      () async {
        expect(
          await updateTopic(
            db,
            own,
            '  Testowy temat własny ',
            label: 'June 2027',
          ),
          isTrue,
        );
        expect((await topic(own))['content'], '  Testowy temat własny ');
        expect((await topic(own))['context_label'], 'June 2027');
        expect(
          await updateTopic(db, own, '  Testowy temat własny ', label: null),
          isTrue,
        );
        expect((await topic(own))['context_label'], isNull);
      },
    );

    test(
      'a pair\'s topic: the copy — found by the old text — gets the same; nothing else changes',
      () async {
        final String others = await _othersBut(db, [shared, sharedCopy]);
        expect(
          await updateTopic(
            db,
            shared,
            'Wymyślony temat po poprawce',
            label: 'August 2027',
          ),
          isTrue,
        );
        for (final int id in [shared, sharedCopy]) {
          expect((await topic(id))['content'], 'Wymyślony temat po poprawce');
          expect((await topic(id))['context_label'], 'August 2027');
        }
        expect(await _othersBut(db, [shared, sharedCopy]), others);
      },
    );

    test(
      'empty refused; interrupted after the topic: nothing written',
      () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          updateTopic(db, own, '  ', label: null),
          throwsA(isA<TopicRejected>()),
        );
        await expectLater(
          updateTopic(
            db,
            shared,
            'Wymyślony',
            label: null,
            afterStep: (s) async => fail(s),
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
      },
    );
  });

  group('condition 3: discussed, "Cofnij", opened again', () {
    test(
      'discussed: archived_at now on the topic and its copy; "Cofnij" → the same fingerprint',
      () async {
        final String before = await fingerprintOf(db);
        final ArchivedTopics a = await archiveTopics(db, [shared], now: now);
        expect(a.ids, [shared, sharedCopy]);
        expect(a.count, 2);
        for (final int id in a.ids) {
          expect(
            DateTime.parse((await topic(id))['archived_at']! as String),
            now,
          );
        }
        expect((await topic(own))['archived_at'], isNull);
        await undoArchive(db, a);
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'both copies of a tile at once, one discussed already, one gone: each once, the rest passed over',
      () async {
        final ArchivedTopics a = await archiveTopics(db, [
          shared,
          sharedCopy,
          discussed,
          99999,
          single,
        ], now: now);
        expect(a.ids, [shared, sharedCopy, single]..sort());
        expect(
          (await topic(discussed))['archived_at'],
          isNot(now.toIso8601String()),
        );
      },
    );

    test(
      '"Cofnij" leaves a topic discussed again meanwhile with its later moment',
      () async {
        final ArchivedTopics a = await archiveTopics(db, [single], now: now);
        await undoArchive(db, a);
        final ArchivedTopics later = await archiveTopics(db, [
          single,
        ], now: now.add(const Duration(hours: 1)));
        await undoArchive(db, a);
        expect((await topic(single))['archived_at'], isNotNull);
        await undoArchive(db, later);
        expect((await topic(single))['archived_at'], isNull);
      },
    );

    test('interrupted: nothing written', () async {
      final String before = await fingerprintOf(db);
      await expectLater(
        archiveTopics(db, [shared], now: now, afterStep: (s) async => fail(s)),
        throwsStateError,
      );
      expect(await fingerprintOf(db), before);
    });

    test(
      'opened again (#R19a): with its discussed copy; "Cofnij" → the same fingerprint; an open one refused',
      () async {
        final String before = await fingerprintOf(db);
        final ReopenedTopics r = await reopenTopic(db, discussed);
        expect([for (final t in r.rows) t.id]..sort(), [
          discussed,
          discussedCopy,
        ]);
        expect((await topic(discussed))['archived_at'], isNull);
        expect((await topic(discussedCopy))['archived_at'], isNull);
        await undoReopen(db, r);
        expect(await fingerprintOf(db), before);
        await expectLater(reopenTopic(db, own), throwsA(isA<TopicRejected>()));
        expect(await fingerprintOf(db), before);
      },
    );
  });

  group('condition 4: deleted, "Cofnij"', () {
    test(
      'open, discussed, own, the pair\'s: their links first, then them — with the copy; "Cofnij" → the same fingerprint',
      () async {
        final String start = await fingerprintOf(db);
        for (final (int id, int gone) in [
          (shared, 2),
          (own, 1),
          (single, 1),
          (discussed, 2),
        ]) {
          final String others = await _othersBut(db, const []);
          final DeletedTopics d = await deleteTopic(db, id);
          expect(d.topics, hasLength(gone), reason: '$id');
          expect(d.links, hasLength(gone), reason: '$id');
          expect(await count('SELECT COUNT(*) FROM topics WHERE id = $id'), 0);
          expect(await _othersBut(db, const []), isNot(others));
          await restoreTopics(db, d);
          expect(await fingerprintOf(db), start, reason: '$id');
        }
        // The imported legacy_id comes back with the topic.
        final DeletedTopics d = await deleteTopic(db, single);
        await restoreTopics(db, d);
        expect((await topic(single))['legacy_id'], isNotNull);
      },
    );

    test(
      'interrupted after the links: everything stays; gone: refused; "Cofnij" on a taken id: refused, nothing written',
      () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          deleteTopic(
            db,
            shared,
            afterStep: (s) async => s == 'links' ? fail(s) : null,
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
        await expectLater(
          deleteTopic(db, 99999),
          throwsA(isA<TopicRejected>()),
        );
        final DeletedTopics d = await deleteTopic(db, single);
        await db
            .into(db.topics)
            .insert(
              TopicsCompanion.insert(
                id: Value(single),
                content: 'Wymyślony',
                createdAt: era,
              ),
            );
        final String taken = await fingerprintOf(db);
        await expectLater(restoreTopics(db, d), throwsA(anything));
        expect(await fingerprintOf(db), taken);
      },
    );
  });

  test(
    'condition 6: after unlinking nothing goes to the former partner any more',
    () async {
      final int pair =
          (await rows(db, 'SELECT id FROM pairs')).single['id']! as int;
      await unlinkPair(db, pair, personId: P.testyna);
      final ArchivedTopics a = await archiveTopics(db, [shared], now: now);
      expect(a.ids, [shared]);
      final int id = await addTopic(
        db,
        P.testyna,
        'Wymyślony po rozstaniu',
        now: now,
      );
      expect(
        await count(
          "SELECT COUNT(*) FROM topics WHERE content = 'Wymyślony po rozstaniu'",
        ),
        1,
      );
      expect(await whose(id), [P.testyna]);
    },
  );

  group(
    'condition 9: the next import refuses after a topic changed (D4 = a)',
    () {
      late Directory dir;
      late FileImportMemory memory;
      late FriendsheetDatabase imported;
      setUp(() async {
        dir = await Directory.systemTemp.createTemp('friendsheet_import015_');
        memory = FileImportMemory(DataLocation.inDirectory(dir));
        imported = memoryDatabase();
        expect(
          (await importCopy(imported, fakeCopy(), memory: memory)).imported,
          isTrue,
        );
      });
      tearDown(() async {
        await imported.close();
        await dir.delete(recursive: true);
      });

      Future<void> refuses({int? madeHere}) async {
        final String before = await fingerprintOf(imported);
        final ImportReport report = await importCopy(
          imported,
          fakeCopy(),
          memory: memory,
        );
        expect(report.imported, isFalse);
        expect(
          report.problems.map((p) => p.message),
          contains(
            madeHere == null ? changedHereMessage : madeHereMessage(madeHere),
          ),
        );
        expect(await fingerprintOf(imported), before);
      }

      Future<void> goesOn() async => expect(
        (await importCopy(imported, fakeCopy(), memory: memory)).imported,
        isTrue,
      );

      Future<int> anyTopic(String where) async =>
          (await rows(
                imported,
                'SELECT id FROM topics WHERE $where ORDER BY id LIMIT 1',
              )).single['id']!
              as int;

      test('deleted; after "Cofnij" it goes on', () async {
        final DeletedTopics d = await deleteTopic(
          imported,
          await anyTopic('1'),
        );
        await refuses();
        await restoreTopics(imported, d);
        await goesOn();
      });

      test('discussed; after "Cofnij" it goes on', () async {
        final ArchivedTopics a = await archiveTopics(imported, [
          await anyTopic('archived_at IS NULL'),
        ], now: now);
        await refuses();
        await undoArchive(imported, a);
        await goesOn();
      });

      test('opened again; after "Cofnij" it goes on', () async {
        final ReopenedTopics r = await reopenTopic(
          imported,
          await anyTopic('archived_at IS NOT NULL'),
        );
        await refuses();
        await undoReopen(imported, r);
        await goesOn();
      });

      test('corrected: refused', () async {
        await updateTopic(
          imported,
          await anyTopic('1'),
          'Wymyślony temat po poprawce',
          label: null,
        );
        await refuses();
      });

      test('added: refused as a record no copy holds', () async {
        final int person =
            (await rows(
                  imported,
                  'SELECT id FROM persons p WHERE NOT EXISTS (SELECT 1 FROM pairs x WHERE x.person_a_id = p.id OR '
                  'x.person_b_id = p.id) ORDER BY id LIMIT 1',
                )).single['id']!
                as int;
        await addTopic(imported, person, 'Wymyślony nowy temat', now: now);
        await refuses(madeHere: 1);
      });
    },
  );
}

/// A digest of `topics` and `topic_persons` except the topics [ids] and their links — rows as text, compared only.
Future<String> _othersBut(FriendsheetDatabase db, List<int> ids) async {
  final String not = ids.isEmpty ? '' : 'WHERE id NOT IN (${ids.join(',')})';
  final String notLinks = ids.isEmpty
      ? ''
      : 'WHERE topic_id NOT IN (${ids.join(',')})';
  return '${await rows(db, 'SELECT * FROM topics $not ORDER BY id')}'
      '${await rows(db, 'SELECT * FROM topic_persons $notLinks ORDER BY topic_id')}';
}
