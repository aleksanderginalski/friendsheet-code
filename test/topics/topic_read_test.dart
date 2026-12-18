import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/topics/topic_list.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';
import '../support/topic_fixtures.dart';

// ISSUE-015 (vault backlog/issues/ISSUE-015-topics.md → AC → evidence): reading topics — condition 1 (a person's open
// topics newest first, discussed ones by the moment of discussing, "wspólny z parą" only with a copy in the same state)
// and condition 5 (the question after a meeting: nothing without open topics or for a meeting not held yet; a pair
// present whole — its copies once, before each person's own). Testyna (1) and Przykładek (2) are a pair. Made-up texts.

void main() {
  late FriendsheetDatabase db;
  final DateTime era = DateTime.utc(2020, 3, 1);
  final DateTime today = DateTime(2026, 12, 18, 21);
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  group('condition 1: a person\'s topics', () {
    test(
      'open newest first (a tie by the higher id), discussed by the latest discussing; the copy marks "shared"',
      () async {
        final int old = await addTestTopic(
          db,
          P.testyna,
          'Wymyślony stary',
          created: era,
        );
        final int tieA = await addTestTopic(
          db,
          P.testyna,
          'Wymyślony remis A',
          created: era.add(const Duration(days: 5)),
        );
        final int tieB = await addTestTopic(
          db,
          P.testyna,
          'Wymyślony remis B',
          created: era.add(const Duration(days: 5)),
        );
        final int shared = await addTestTopic(
          db,
          P.testyna,
          'Wymyślony wspólny',
          created: era.add(const Duration(days: 1)),
        );
        await addTestTopic(
          db,
          P.przykladek,
          ' WYMYŚLONY WSPÓLNY',
          created: era.add(const Duration(days: 1)),
        );
        // The partner holds the same text only discussed: not a copy of an open one.
        final int halfCopy = await addTestTopic(
          db,
          P.testyna,
          'Wymyślony pół',
          created: era.add(const Duration(days: 2)),
        );
        await addTestTopic(
          db,
          P.przykladek,
          'Wymyślony pół',
          created: era,
          archived: DateTime.utc(2021),
        );
        final int d1 = await addTestTopic(
          db,
          P.testyna,
          'Zmyślony omówiony wcześniej',
          created: era,
          archived: DateTime.utc(2021, 1),
        );
        final int d2 = await addTestTopic(
          db,
          P.testyna,
          'Zmyślony omówiony później',
          created: era,
          archived: DateTime.utc(2022, 1),
        );
        // Someone else's topic is not hers.
        await addTestTopic(db, P.lzyna, 'Testowy cudzy', created: era);

        final PersonTopics t = await readPersonTopics(db, P.testyna);
        expect(
          [for (final i in t.open) i.id],
          [tieB, tieA, halfCopy, shared, old],
        );
        expect([for (final i in t.discussed) i.id], [d2, d1]);
        expect(
          {for (final i in t.open) i.id: i.shared},
          {tieB: false, tieA: false, halfCopy: false, shared: true, old: false},
        );
        expect(t.partnerId, P.przykladek);
        expect((await readPersonTopics(db, P.lzyna)).partnerId, isNull);
      },
    );

    test('a person without topics: both lists empty', () async {
      final PersonTopics t = await readPersonTopics(db, P.zartomir);
      expect(t.open, isEmpty);
      expect(t.discussed, isEmpty);
    });
  });

  group('condition 5: the question after a meeting', () {
    late int sharedT, sharedP, ownT, ownP, lzyna;
    setUp(() async {
      sharedT = await addTestTopic(
        db,
        P.testyna,
        'Wymyślony wspólny',
        created: era,
        label: 'July 2027',
      );
      sharedP = await addTestTopic(
        db,
        P.przykladek,
        'Wymyślony wspólny',
        created: era,
        label: 'July 2027',
      );
      ownT = await addTestTopic(
        db,
        P.testyna,
        'Testowy jej',
        created: era.add(const Duration(days: 1)),
      );
      ownP = await addTestTopic(
        db,
        P.przykladek,
        'Testowy jego',
        created: era.add(const Duration(days: 2)),
      );
      lzyna = await addTestTopic(db, P.lzyna, 'Zmyślony Łżyny', created: era);
      await addTestTopic(
        db,
        P.lzyna,
        'Zmyślony omówiony',
        created: era,
        archived: DateTime.utc(2021),
      );
    });

    test(
      'the pair present whole: its copies once, at the place of its first, before each one\'s own; in the meeting\'s order',
      () async {
        final List<QuestionGroup> q = await readTopicQuestion(
          db,
          [P.lzyna, P.przykladek, P.zartomir, P.testyna],
          '2026-12-18',
          today,
        );
        expect(
          [for (final g in q) g.personIds],
          [
            [P.lzyna],
            [P.przykladek, P.testyna],
            [P.przykladek],
            [P.testyna],
          ],
        );
        expect(q[0].topics.single.ids, [lzyna]);
        expect(q[1].topics.single.ids, [sharedP, sharedT]);
        expect(q[1].topics.single.label, 'July 2027');
        expect(q[2].topics.single.ids, [ownP]);
        expect(q[3].topics.single.ids, [ownT]);
      },
    );

    test(
      'one of the pair alone: their topics — the shared one too, as one id',
      () async {
        final List<QuestionGroup> q = await readTopicQuestion(
          db,
          [P.testyna],
          '2026-12-18',
          today,
        );
        expect(q.single.personIds, [P.testyna]);
        expect(
          [for (final t in q.single.topics) t.ids],
          [
            [ownT],
            [sharedT],
          ],
        );
      },
    );

    test(
      'nobody with open topics, nobody at all, a meeting after today: no question; today and yesterday: asked',
      () async {
        expect(
          await readTopicQuestion(db, [P.zartomir], '2026-12-18', today),
          isEmpty,
        );
        expect(
          await readTopicQuestion(db, const [], '2026-12-18', today),
          isEmpty,
        );
        expect(
          await readTopicQuestion(db, [P.lzyna], '2026-12-19', today),
          isEmpty,
        );
        expect(
          await readTopicQuestion(db, [P.lzyna], '2026-12-18', today),
          hasLength(1),
        );
        expect(
          await readTopicQuestion(db, [P.lzyna], '2026-12-17', today),
          hasLength(1),
        );
      },
    );
  });
}
