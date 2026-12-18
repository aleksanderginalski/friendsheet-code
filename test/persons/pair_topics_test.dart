import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/persons/pair_writer.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';

// ISSUE-015 (vault backlog/issues/ISSUE-015-topics.md → AC → evidence, conditions 7, 8, 9; ADR-004, D5 = P-a + U-a): a
// pair's topics at linking and unlinking. Step 0 (2) of the plan, kept: unlinking a made-up pair with topics as the first
// version left them gives, for every decision and from either side, the same split as the first version's algorithm
// written out step by step (person_detail_screen.dart `_showSeparationFlow`, catch_up_topic_repository.dart
// `applyRedistribution`), and "Cofnij" gives back the same fingerprint. Then linking with "Połącz tematy", interruptions
// and the next import. Only made-up people and topics.

void main() {
  final DateTime linked = DateTime.utc(2026, 6, 1, 12);
  DateTime before(int days) => linked.subtract(Duration(days: days));
  DateTime after(int days) => linked.add(Duration(days: days));

  // A (1) and B (2) — a pair linked on 2026-06-01. Topics as the first version left them.
  // (text, person, created, archived)
  final List<(String, int, DateTime, DateTime?)> seed = [
    (
      'Testowy temat A sprzed',
      1,
      before(30),
      null,
    ), // A's own, before; copied to B at linking
    (
      'testowy temat a sprzed ',
      2,
      linked.add(const Duration(seconds: 2)),
      null,
    ), // its copy at B (case, space)
    (
      'Zmyślony temat B sprzed',
      2,
      before(10),
      null,
    ), // B's own, before; copied to A
    (
      'Zmyślony temat B sprzed',
      1,
      linked.add(const Duration(seconds: 3)),
      null,
    ), // its copy at A
    (
      'Przykładowy temat tylko A',
      1,
      before(5),
      null,
    ), // A's own, not merged (no copy)
    ('Wspólny z czasu pary 1', 1, after(10), null), // couple era, mirrored
    ('Wspólny z czasu pary 1', 2, after(10), null),
    ('Wspólny z czasu pary 2', 1, after(20), null),
    ('Wspólny z czasu pary 2', 2, after(20), null),
    (
      'Rozjechany po poprawce',
      1,
      after(30),
      null,
    ), // couple era, the copy at B was corrected in the old app
    ('Rozjechany po poprawce!', 2, after(30), null),
    ('Tylko B z czasu pary', 2, after(40), null), // couple era at B only
    ('Omówiony wspólny', 1, after(5), after(6)), // discussed — stays
    ('Omówiony wspólny', 2, after(5), after(6)),
  ];

  Future<FriendsheetDatabase> journal() async {
    final FriendsheetDatabase db = memoryDatabase();
    for (final String name in ['Testyna', 'Przykładek', 'Zmyślan']) {
      await db
          .into(db.persons)
          .insert(PersonsCompanion.insert(firstName: name, createdAt: linked));
    }
    await db
        .into(db.pairs)
        .insert(
          PairsCompanion.insert(personAId: 1, personBId: 2, linkedAt: linked),
        );
    for (final (text, person, created, archived) in seed) {
      final int id = await db
          .into(db.topics)
          .insert(
            TopicsCompanion.insert(
              content: text,
              createdAt: created,
              archivedAt: Value(archived),
            ),
          );
      await db
          .into(db.topicPersons)
          .insert(TopicPersonsCompanion.insert(topicId: id, personId: person));
    }
    return db;
  }

  /// The ids of the open topics left with [person].
  Future<Set<int>> openOf(FriendsheetDatabase db, int person) async => {
    for (final r in await rows(
      db,
      'SELECT t.id FROM topics t JOIN topic_persons p ON p.topic_id = t.id '
      'WHERE p.person_id = ? AND t.archived_at IS NULL',
      [person],
    ))
      r['id']! as int,
  };

  /// The first version's separation, step by step, on plain rows: which topic ids it deletes when the screen is [me]'s.
  Set<int> oldSplit(int me, Map<String, String> decisionByText) {
    String k(String s) => s.trim().toLowerCase();
    final List<(int, String, int, DateTime)> open = [
      for (int i = 0; i < seed.length; i++)
        if (seed[i].$4 == null) (i + 1, seed[i].$1, seed[i].$2, seed[i].$3),
    ];
    final int other = me == 1 ? 2 : 1;
    final mine = open.where((t) => t.$3 == me).toList();
    final theirs = open.where((t) => t.$3 == other).toList();
    final Set<String> minePre = {
      for (final t in mine)
        if (t.$4.isBefore(linked)) k(t.$2),
    };
    final Set<String> theirPre = {
      for (final t in theirs)
        if (t.$4.isBefore(linked)) k(t.$2),
    };
    final post = mine.where(
      (t) => !t.$4.isBefore(linked) && !theirPre.contains(k(t.$2)),
    );
    final Set<int> gone = {};
    for (final t in post) {
      final String d = decisionByText[t.$2] ?? 'shared';
      final match = theirs.where((o) => k(o.$2) == k(t.$2)).firstOrNull;
      switch (d) {
        case 'personA':
          if (match != null) gone.add(match.$1);
        case 'shared':
          break;
        case 'personB':
          gone.add(t.$1);
        case 'delete':
          gone.add(t.$1);
          if (match != null) gone.add(match.$1);
      }
    }
    for (final t in mine) {
      if (theirPre.contains(k(t.$2)) && !minePre.contains(k(t.$2))) {
        gone.add(t.$1);
      }
    }
    for (final t in theirs) {
      if (minePre.contains(k(t.$2)) && !theirPre.contains(k(t.$2))) {
        gone.add(t.$1);
      }
    }
    return gone;
  }

  const Map<String, TopicShare> share = {
    'personA': TopicShare.mine,
    'shared': TopicShare.both,
    'personB': TopicShare.theirs,
    'delete': TopicShare.delete,
  };

  for (final int me in [1, 2]) {
    for (final String d in share.keys) {
      test(
        'screen of person $me, every couple-era topic "$d": the old split, then "Cofnij" — the same fingerprint',
        () async {
          final FriendsheetDatabase db = await journal();
          addTearDown(db.close);
          final String start = await fingerprintOf(db);
          final Set<int> allOpen = {
            ...await openOf(db, 1),
            ...await openOf(db, 2),
          };
          final List<Topic> era = await coupleEraTopics(db, 1, me);
          final Map<String, String> byText = {
            for (final t in era) t.content: d,
          };
          final PairSnapshot taken = await unlinkPair(
            db,
            1,
            personId: me,
            shares: {for (final t in era) t.id: share[d]!},
          );
          final Set<int> left = {
            ...await openOf(db, 1),
            ...await openOf(db, 2),
          };
          expect(allOpen.difference(left), oldSplit(me, byText));
          expect(
            (await rows(
              db,
              'SELECT COUNT(*) AS n FROM topics WHERE archived_at IS NOT NULL',
            )).single['n'],
            2,
          );
          expect(await rows(db, 'SELECT * FROM pairs'), isEmpty);
          await restorePair(db, taken);
          expect(await fingerprintOf(db), start);
        },
      );
    }
  }

  test('a mixed decision per topic — the old split, then "Cofnij"', () async {
    final FriendsheetDatabase db = await journal();
    addTearDown(db.close);
    final String start = await fingerprintOf(db);
    final Set<int> allOpen = {...await openOf(db, 1), ...await openOf(db, 2)};
    final List<Topic> era = await coupleEraTopics(db, 1, 1);
    expect(era.length, 3); // two mirrored, one drifted apart
    final List<String> order = ['personA', 'personB', 'delete'];
    final Map<String, String> byText = {
      for (int i = 0; i < era.length; i++) era[i].content: order[i],
    };
    final PairSnapshot taken = await unlinkPair(
      db,
      1,
      personId: 1,
      shares: {
        for (int i = 0; i < era.length; i++) era[i].id: share[order[i]]!,
      },
    );
    final Set<int> left = {...await openOf(db, 1), ...await openOf(db, 2)};
    expect(allOpen.difference(left), oldSplit(1, byText));
    await restorePair(db, taken);
    expect(await fingerprintOf(db), start);
  });

  test('linking with copies and "Cofnij" — the same fingerprint', () async {
    final FriendsheetDatabase db = await journal();
    addTearDown(db.close);
    final PairSnapshot taken = await unlinkPair(db, 1, personId: 1);
    final String unlinked = await fingerprintOf(db);
    final ({int mine, int theirs}) n = await topicsToCopy(db, 1, 2);
    final LinkedPair l = await linkPairWithTopics(
      db,
      1,
      2,
      copyTopics: true,
      now: DateTime.utc(2026, 12, 18),
    );
    expect(l.copies.length, n.mine + n.theirs);
    await undoLinkPair(db, l.pair, copies: l.copies);
    expect(await fingerprintOf(db), unlinked);
    await restorePair(db, taken);
  });

  test(
    '#R21: what linking would copy; "Osobno" — only the pair\'s row',
    () async {
      final FriendsheetDatabase db = await journal();
      addTearDown(db.close);
      await unlinkPair(db, 1, personId: 1);
      // After unlinking with "Oboje": A keeps its own from before, the couple era ones and the drifted one; B its own.
      final ({int mine, int theirs}) n = await topicsToCopy(db, 1, 2);
      expect(n.mine, greaterThan(0));
      expect(n.theirs, greaterThan(0));
      final String before = await fingerprintOf(db);
      final LinkedPair l = await linkPairWithTopics(
        db,
        1,
        2,
        copyTopics: false,
        now: DateTime.utc(2026, 12, 18),
      );
      expect(l.copies, isEmpty);
      await undoLinkPair(db, l.pair, copies: l.copies);
      expect(await fingerprintOf(db), before);
    },
  );

  test(
    '"Połącz tematy": the missing open topics both ways, made at linking, with their "kiedy", each text once; '
    'discussed ones not copied',
    () async {
      final FriendsheetDatabase db = await journal();
      addTearDown(db.close);
      await unlinkPair(db, 1, personId: 1);
      await (db.update(db.topics)..where((t) => t.id.equals(5))).write(
        const TopicsCompanion(contextLabel: Value('July 2027')),
      );
      final DateTime at = DateTime.utc(2026, 12, 18, 12);
      final ({int mine, int theirs}) n = await topicsToCopy(db, 1, 2);
      final LinkedPair l = await linkPairWithTopics(
        db,
        1,
        2,
        copyTopics: true,
        now: at,
      );
      expect(l.copies, hasLength(n.mine + n.theirs));
      expect(
        l.copies.every(
          (c) =>
              c.createdAt == at && c.legacyId == null && c.archivedAt == null,
        ),
        isTrue,
      );
      expect(
        l.copies
            .where((c) => c.content == 'Przykładowy temat tylko A')
            .single
            .contextLabel,
        'July 2027',
      );
      expect(await topicsToCopy(db, 1, 2), (mine: 0, theirs: 0));
      expect(l.copies.any((c) => c.content == 'Omówiony wspólny'), isFalse);
    },
  );

  test(
    '"Cofnij" of linking takes the copies — only while they are untouched',
    () async {
      final FriendsheetDatabase db = await journal();
      addTearDown(db.close);
      await unlinkPair(db, 1, personId: 1);
      final String before = await fingerprintOf(db);
      final LinkedPair l = await linkPairWithTopics(
        db,
        1,
        2,
        copyTopics: true,
        now: DateTime.utc(2026, 12, 18),
      );
      await (db.update(db.topics)..where((t) => t.id.equals(l.copies.first.id)))
          .write(const TopicsCompanion(contextLabel: Value('May 2027')));
      final String changed = await fingerprintOf(db);
      await expectLater(
        undoLinkPair(db, l.pair, copies: l.copies),
        throwsA(isA<PairRejected>()),
      );
      expect(await fingerprintOf(db), changed);
      await (db.update(
        db.topics,
      )..where((t) => t.id.equals(l.copies.first.id))).write(
        TopicsCompanion(contextLabel: Value(l.copies.first.contextLabel)),
      );
      await undoLinkPair(db, l.pair, copies: l.copies);
      expect(await fingerprintOf(db), before);
    },
  );

  test(
    'interrupted — linking with copies, unlinking with a split: everything stays',
    () async {
      final FriendsheetDatabase db = await journal();
      addTearDown(db.close);
      final String linkedState = await fingerprintOf(db);
      for (final String step in ['topics', 'links', 'pair']) {
        await expectLater(
          unlinkPair(
            db,
            1,
            personId: 1,
            shares: {
              for (final t in await coupleEraTopics(db, 1, 1))
                t.id: TopicShare.delete,
            },
            afterStep: (s) async =>
                s == step ? throw StateError('przerwane po $s') : null,
          ),
          throwsStateError,
          reason: step,
        );
        expect(await fingerprintOf(db), linkedState, reason: step);
      }
      final PairSnapshot taken = await unlinkPair(db, 1, personId: 1);
      final String unlinked = await fingerprintOf(db);
      for (final String step in ['pair', 'copies']) {
        await expectLater(
          linkPairWithTopics(
            db,
            1,
            2,
            copyTopics: true,
            afterStep: (s) async =>
                s == step ? throw StateError('przerwane po $s') : null,
          ),
          throwsStateError,
          reason: step,
        );
        expect(await fingerprintOf(db), unlinked, reason: step);
      }
      await restorePair(db, taken);
      expect(await fingerprintOf(db), linkedState);
    },
  );

  test(
    'the copies at linking and the second sentence of #R13: counted on both sides',
    () async {
      final FriendsheetDatabase db = await journal();
      addTearDown(db.close);
      expect(await linkCopiesOf(db, 1), 2);
      expect(
        [for (final t in await coupleEraTopics(db, 1, 1)) t.content],
        [
          'Rozjechany po poprawce',
          'Wspólny z czasu pary 2',
          'Wspólny z czasu pary 1',
        ],
      );
      expect(
        [for (final t in await coupleEraTopics(db, 1, 2)) t.content],
        [
          'Tylko B z czasu pary',
          'Rozjechany po poprawce!',
          'Wspólny z czasu pary 2',
          'Wspólny z czasu pary 1',
        ],
      );
      await expectLater(
        coupleEraTopics(db, 1, 3),
        throwsA(isA<PairRejected>()),
      );
      await expectLater(
        coupleEraTopics(db, 9, 1),
        throwsA(isA<PairRejected>()),
      );
    },
  );

  group(
    'condition 9: the next import refuses after linking with copies and unlinking with a split',
    () {
      late Directory dir;
      late FileImportMemory memory;
      late FriendsheetDatabase imported;
      setUp(() async {
        dir = await Directory.systemTemp.createTemp('friendsheet_import015p_');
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

      Future<void> refuses(String message) async {
        final String before = await fingerprintOf(imported);
        final ImportReport report = await importCopy(
          imported,
          fakeCopy(),
          memory: memory,
        );
        expect(report.imported, isFalse);
        expect(report.problems.map((p) => p.message), contains(message));
        expect(await fingerprintOf(imported), before);
      }

      Future<void> goesOn() async => expect(
        (await importCopy(imported, fakeCopy(), memory: memory)).imported,
        isTrue,
      );

      test(
        'unlinked with every couple-era topic deleted; after "Cofnij" it goes on',
        () async {
          final Pair pair = (await imported.select(imported.pairs).get()).first;
          final PairSnapshot taken = await unlinkPair(
            imported,
            pair.id,
            personId: pair.personAId,
            shares: {
              for (final t in await coupleEraTopics(
                imported,
                pair.id,
                pair.personAId,
              ))
                t.id: TopicShare.delete,
            },
          );
          await refuses(changedHereMessage);
          await restorePair(imported, taken);
          await goesOn();
        },
      );

      test(
        'linked again with "Połącz tematy": records no copy holds; after "Cofnij" it goes on',
        () async {
          final Pair pair = (await imported.select(imported.pairs).get()).first;
          final PairSnapshot taken = await unlinkPair(
            imported,
            pair.id,
            personId: pair.personAId,
          );
          final ({int mine, int theirs}) n = await topicsToCopy(
            imported,
            pair.personAId,
            pair.personBId,
          );
          final LinkedPair l = await linkPairWithTopics(
            imported,
            pair.personAId,
            pair.personBId,
            copyTopics: true,
            now: DateTime.utc(2026, 12, 18),
          );
          if (n.mine + n.theirs > 0) {
            await refuses(madeHereMessage(n.mine + n.theirs));
          } else {
            await refuses(changedHereMessage);
          }
          await undoLinkPair(imported, l.pair, copies: l.copies);
          await restorePair(imported, taken);
          await goesOn();
        },
      );
    },
  );
}
