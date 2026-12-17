import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/persons/pair_writer.dart';
import 'package:friendsheet/persons/person_details.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';

// ISSUE-013 (vault backlog/issues/ISSUE-013-pairs-groups.md, *Implementation plan* → AC → evidence): the write path of a
// pair — conditions 1 (linked: one row, the smaller id first, now; a person in a pair refused in either column), 2
// (unlinked: only the pair's row, D1 = a — the topics stay; "Cofnij" → the same id, linked_at and fingerprint) and 7
// (the import refuses after linking and unlinking, goes on after "Cofnij"); "Najczęściej razem" (osoba.md #R15, R-i).
// In personsJournal Testyna (1) and Przykładek (2) are a pair. Only made-up people.

/// Every table whole, but `pairs` without the rows matching [where].
Future<String> othersOf(FriendsheetDatabase db, String where) async {
  final List<String> parts = [];
  for (final r in await rows(
    db,
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
  )) {
    final String t = r['name']! as String;
    parts.add(
      '$t: ${await rows(db, t == 'pairs' ? 'SELECT * FROM pairs WHERE NOT ($where) ORDER BY id' : 'SELECT * FROM $t')}',
    );
  }
  return parts.join('\n');
}

void main() {
  late FriendsheetDatabase db;
  final DateTime now = DateTime.utc(2026, 12, 17, 12, 0, 0, 0, 7);
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  Future<int> pairId() async =>
      (await rows(db, 'SELECT id FROM pairs')).single['id']! as int;

  group('condition 1: two people linked', () {
    test(
      'one row, the smaller id as person_a_id, linked_at now; nothing else changes',
      () async {
        final String before = await othersOf(db, '0');
        final Pair pair = await linkPair(db, P.zartomir, P.lzyna, now: now);
        expect((pair.personAId, pair.personBId), (P.lzyna, P.zartomir));
        expect(pair.linkedAt, now);
        expect(await othersOf(db, 'id = ${pair.id}'), before);
      },
    );

    test(
      'a person in a pair — as person_a_id or person_b_id, on either side of the call — the same person twice, a person gone: '
      'refused, nothing written',
      () async {
        final String before = await fingerprintOf(db);
        for (final (int a, int b) in [
          (P.testyna, P.lzyna), // testyna is person_a_id
          (P.lzyna, P.testyna),
          (
            P.przykladek,
            P.lzyna,
          ), // przykladek is person_b_id; with lzyna (3) they would be person_a_id
          (P.zartomir, P.przykladek),
          (P.lzyna, P.lzyna),
          (P.lzyna, 999),
        ]) {
          await expectLater(
            linkPair(db, a, b, now: now),
            throwsA(isA<PairRejected>()),
            reason: '($a, $b)',
          );
        }
        expect(await fingerprintOf(db), before);
      },
    );

    test('interrupted after the row: nothing stays', () async {
      final String before = await fingerprintOf(db);
      await expectLater(
        linkPair(
          db,
          P.lzyna,
          P.zartomir,
          now: now,
          afterStep: (s) async => throw StateError('przerwane po $s'),
        ),
        throwsStateError,
      );
      expect(await fingerprintOf(db), before);
    });

    test(
      '"Cofnij" of a link: the fingerprint of before; only while the row is the same',
      () async {
        final String before = await fingerprintOf(db);
        final Pair pair = await linkPair(db, P.lzyna, P.zartomir, now: now);
        await undoLinkPair(db, pair);
        expect(await fingerprintOf(db), before);
        // Unlinked meanwhile and linked again: another row — "Cofnij" of the first refuses, nothing goes.
        final Pair first = await linkPair(db, P.lzyna, P.zartomir, now: now);
        await unlinkPair(db, first.id);
        final Pair second = await linkPair(
          db,
          P.lzyna,
          P.zartomir,
          now: now.add(const Duration(minutes: 1)),
        );
        final String linked = await fingerprintOf(db);
        await expectLater(
          undoLinkPair(db, first),
          throwsA(isA<PairRejected>()),
        );
        expect(await fingerprintOf(db), linked);
        await undoLinkPair(db, second);
      },
    );
  });

  group('condition 2: a pair unlinked (D1 = a)', () {
    setUp(() async {
      // A topic of the pair, as the import writes it: one copy for each of the two.
      for (final (int id, int person) in [(1, P.testyna), (2, P.przykladek)]) {
        await db
            .into(db.topics)
            .insert(
              TopicsCompanion.insert(
                id: Value(id),
                content: 'Wymyślony temat',
                createdAt: DateTime.utc(2020),
              ),
            );
        await db
            .into(db.topicPersons)
            .insert(
              TopicPersonsCompanion.insert(topicId: id, personId: person),
            );
      }
    });

    test(
      'only the pair\'s row goes — people, meetings, topics stay; "Cofnij" → the same id, linked_at and fingerprint',
      () async {
        final int id = await pairId();
        final String before = await fingerprintOf(db);
        final String others = await othersOf(db, 'id = $id');
        final PairSnapshot taken = await unlinkPair(db, id);
        expect(await rows(db, 'SELECT * FROM pairs'), isEmpty);
        expect(await othersOf(db, 'id = $id'), others);
        await restorePair(db, taken);
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'interrupted: everything stays; a pair gone: refused; "Cofnij" after one of the two went into another pair: refused',
      () async {
        final int id = await pairId();
        final String before = await fingerprintOf(db);
        await expectLater(
          unlinkPair(
            db,
            id,
            afterStep: (s) async => throw StateError('przerwane po $s'),
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
        await expectLater(unlinkPair(db, 999), throwsA(isA<PairRejected>()));
        final PairSnapshot taken = await unlinkPair(db, id);
        await linkPair(db, P.przykladek, P.lzyna, now: now);
        final String meanwhile = await fingerprintOf(db);
        await expectLater(restorePair(db, taken), throwsA(isA<PairRejected>()));
        expect(await fingerprintOf(db), meanwhile);
      },
    );
  });

  group('"Najczęściej razem" (osoba.md #R15, R-i) and the partners', () {
    /// A made-up meeting on [day] with [people].
    Future<void> together(int id, String day, List<int> people) async {
      await db
          .into(db.meetings)
          .insert(
            MeetingsCompanion.insert(
              id: Value(id),
              name: 'Wymyślone $id',
              day: day,
              weight: 3,
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
            ),
          );
      for (int i = 0; i < people.length; i++) {
        await db
            .into(db.meetingPersons)
            .insert(
              MeetingPersonsCompanion.insert(
                meetingId: id,
                personId: people[i],
                position: i,
              ),
            );
      }
    }

    test('people without a pair, not the person, with a meeting together up to today — most first, on a tie the fresher; '
        'a planned meeting does not count; at most [limit]', () async {
      // Żartomir (5, no meetings yet) with: Łżyna 3 times, Testyna Z. twice (one fresher than the twin's two),
      // the twin twice, Testyna (in a pair) 4 times, Przykładek (in a pair) once; Q.twinNick only at a planned one.
      await together(101, '2020-01-01', [
        P.zartomir,
        P.lzyna,
        P.testyna,
        Q.twinA,
      ]);
      await together(102, '2021-01-01', [
        P.zartomir,
        P.lzyna,
        P.testyna,
        P.testynaZ,
      ]);
      await together(103, '2022-01-01', [P.zartomir, P.lzyna, P.testyna]);
      await together(104, '2025-06-01', [
        P.zartomir,
        P.testynaZ,
        P.testyna,
        P.przykladek,
      ]);
      await together(105, '2024-01-01', [P.zartomir, Q.twinA]);
      await together(106, '2027-05-01', [P.zartomir, Q.twinNick, Q.twinB]);
      final List<PairCandidate> c = await pairCandidates(
        db,
        P.zartomir,
        today: fixtureToday,
      );
      expect(
        [for (final PairCandidate x in c) (x.personId, x.together)],
        [(P.lzyna, 3), (P.testynaZ, 2), (Q.twinA, 2)],
        reason:
            'Testyna and Przykładek are in a pair; the planned 2027 meeting does not count; '
            'Testyna Z. (2025) before the twin (2024) on a tie',
      );
      expect(c.first.lastTogetherDay, '2022-01-01');
      expect(
        [
          for (final PairCandidate x in await pairCandidates(
            db,
            P.zartomir,
            today: fixtureToday,
            limit: 2,
          ))
            x.personId,
        ],
        [P.lzyna, P.testynaZ],
      );
      expect(
        await pairCandidates(db, Q.twinB, today: fixtureToday),
        isEmpty,
        reason: 'only a planned meeting',
      );
    });

    test('readPartners: both people of each pair, each way', () async {
      expect(await readPartners(db), {
        P.testyna: P.przykladek,
        P.przykladek: P.testyna,
      });
    });
  });

  group('condition 7: the next import refuses after a pair changed (D4 = a)', () {
    late Directory dir;
    late FileImportMemory memory;
    late FriendsheetDatabase imported;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('friendsheet_import013p_');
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

    Future<void> refuses() async {
      final String before = await fingerprintOf(imported);
      final ImportReport report = await importCopy(
        imported,
        fakeCopy(),
        memory: memory,
      );
      expect(report.imported, isFalse);
      expect(
        report.problems.map((p) => p.message),
        contains(changedHereMessage),
      );
      expect(await fingerprintOf(imported), before);
    }

    Future<void> goesOn() async => expect(
      (await importCopy(imported, fakeCopy(), memory: memory)).imported,
      isTrue,
    );

    test('after a pair unlinked; after "Cofnij" it goes on', () async {
      final int id =
          (await rows(
                imported,
                'SELECT id FROM pairs ORDER BY id LIMIT 1',
              )).single['id']!
              as int;
      final PairSnapshot taken = await unlinkPair(imported, id);
      await refuses();
      await restorePair(imported, taken);
      await goesOn();
    });

    test('after two people linked; after "Cofnij" it goes on', () async {
      final List<int> single = [
        for (final r in await rows(
          imported,
          'SELECT id FROM persons p WHERE NOT EXISTS (SELECT 1 FROM pairs x WHERE x.person_a_id = p.id OR '
          'x.person_b_id = p.id) ORDER BY id LIMIT 2',
        ))
          r['id']! as int,
      ];
      expect(single, hasLength(2));
      final Pair pair = await linkPair(
        imported,
        single[0],
        single[1],
        now: now,
      );
      await refuses();
      await undoLinkPair(imported, pair);
      await goesOn();
    });
  });
}
