import 'package:drift/drift.dart' show Value;
import 'package:friendsheet/data/database.dart';

// ISSUE-016: a made-up journal for the statistics, with every sum worked out by hand below. The cases: a person at two
// meetings of one year (the GROUP BY that once summed by meeting), a meeting on 1 January and on 31 December, a planned
// meeting in a later year, a meeting without people, a child activity stored with its parent and one stored alone, a
// person seen only the year before, twins by name (one with a nickname), a tie of two people and of two activities.
// Only made-up people.

/// "Now" of these tests: 2026-12-16.
final DateTime statsNow = DateTime(2026, 12, 16, 20);

/// Person ids of [statsJournal].
abstract final class SP {
  static const int testyna = 1; // 2026: 11 (8 + 3) · 2025: 8 · up to 2026: 19
  static const int przykladek = 2; // 2026: 10 · 2025: 3 · up to 2026: 13
  static const int lzyna = 3; // 2026: 8 · 2025: 2 · 2024: 5 · up to 2026: 15
  static const int zmyslak = 4; // 2026: 2 — the twin without a nickname
  static const int zmyslakTestek =
      5; // 2026: 2 — the twin with the nickname "Testek"
  static const int zartomir = 6; // 2025: 1, 2026: 0
  static const int ada = 7; // 2027: 1 (planned)
  static const int bezSpotkan = 8; // never at a meeting
}

/// Activity ids of [statsJournal].
abstract final class SA {
  static const int gry = 1; // family · 2026: 13 · 2025: 3
  static const int planszowki = 2; // child of 1 · 2026: 11 · 2025: 3
  static const int karcianki = 3; // child of 1 · 2026: 2
  static const int spacer =
      4; // alone · 2026: 13 (a meeting without people) · 2025: 6 · 2024: 5 · 2027: 1
  static const int jedzenie = 5; // family, never stored itself
  static const int kawa = 6; // child of 5, stored alone · 2025: 2
}

/// The group of the twins (4, 5).
const int statsGroupTwins = 1;

/// A group of nobody at a meeting in 2026 (6 only).
const int statsGroupQuiet = 2;

Future<void> statsJournal(FriendsheetDatabase db) async {
  final DateTime t = DateTime.utc(2024, 1, 1);
  Future<void> person(
    int id,
    String first,
    String? last, {
    String? nick,
  }) async {
    await db
        .into(db.persons)
        .insert(
          PersonsCompanion.insert(
            id: Value(id),
            legacyId: Value('WymyslonaOsoba$id'),
            firstName: first,
            lastName: Value(last),
            createdAt: t,
          ),
        );
    if (nick != null) {
      await db
          .into(db.nicknames)
          .insert(
            NicknamesCompanion.insert(personId: id, position: 0, content: nick),
          );
    }
  }

  Future<void> activity(int id, String name, {int? parent}) => db
      .into(db.activities)
      .insert(
        ActivitiesCompanion.insert(
          id: Value(id),
          legacyId: Value('TestowaAktywnosc$id'),
          name: name,
          icon: 'game',
          parentId: Value(parent),
          isSelectable: true,
          createdAt: t,
        ),
      );

  int next = 1;
  Future<void> meeting(
    String day,
    int weight,
    List<int> people,
    List<int> activities,
  ) async {
    final int id = next++;
    await db
        .into(db.meetings)
        .insert(
          MeetingsCompanion.insert(
            id: Value(id),
            legacyId: Value('TestoweSpotkanie$id'),
            name: 'Wymyślone spotkanie $id',
            day: day,
            weight: weight,
            createdAt: t,
            updatedAt: t,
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
    for (int i = 0; i < activities.length; i++) {
      await db
          .into(db.meetingActivities)
          .insert(
            MeetingActivitiesCompanion.insert(
              meetingId: id,
              activityId: activities[i],
              position: i,
            ),
          );
    }
  }

  await person(SP.testyna, 'Testyna', 'Wymyślińska');
  await person(SP.przykladek, 'Przykładek', 'Zmyślony');
  await person(SP.lzyna, 'Łżyna', 'Zmyślona');
  await person(SP.zmyslak, 'Zmyślak', 'Testowy');
  await person(SP.zmyslakTestek, 'Zmyślak', 'Testowy', nick: 'Testek');
  await person(SP.zartomir, 'Żartomir', 'Testowy');
  await person(SP.ada, 'Ąda', 'Przykładowa');
  await person(SP.bezSpotkan, 'Testowit', null);

  await activity(SA.gry, 'Gry');
  await activity(SA.planszowki, 'Planszówki', parent: SA.gry);
  await activity(SA.karcianki, 'Karcianki', parent: SA.gry);
  await activity(SA.spacer, 'Spacer');
  await activity(SA.jedzenie, 'Jedzenie');
  await activity(SA.kawa, 'Kawa', parent: SA.jedzenie);

  await meeting('2024-08-08', 5, [SP.lzyna], [SA.spacer]);
  await meeting(
    '2025-03-01',
    3,
    [SP.testyna, SP.przykladek],
    [SA.planszowki, SA.gry],
  );
  await meeting('2025-07-01', 5, [SP.testyna], [SA.spacer]);
  await meeting('2025-09-09', 1, [SP.zartomir], [SA.spacer]);
  await meeting('2025-12-31', 2, [SP.lzyna], [SA.kawa]);
  await meeting(
    '2026-01-01',
    8,
    [SP.testyna, SP.przykladek, SP.lzyna],
    [SA.planszowki, SA.gry],
  );
  await meeting('2026-02-01', 3, [SP.testyna], [SA.planszowki, SA.gry]);
  await meeting('2026-05-05', 13, [], [SA.spacer]);
  await meeting(
    '2026-06-06',
    2,
    [SP.przykladek, SP.zmyslak, SP.zmyslakTestek],
    [SA.karcianki, SA.gry],
  );
  await meeting('2027-04-17', 1, [SP.ada], [SA.spacer]);

  await db
      .into(db.friendGroups)
      .insert(
        FriendGroupsCompanion.insert(
          id: const Value(statsGroupTwins),
          name: 'Wymyślone bliźnięta',
          createdAt: Value(t),
        ),
      );
  await db
      .into(db.friendGroups)
      .insert(
        FriendGroupsCompanion.insert(
          id: const Value(statsGroupQuiet),
          name: 'Zmyślona cisza',
          createdAt: Value(t),
        ),
      );
  for (final (int g, int p, int pos) in [
    (statsGroupTwins, SP.zmyslak, 0),
    (statsGroupTwins, SP.zmyslakTestek, 1),
    (statsGroupQuiet, SP.zartomir, 0),
  ]) {
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(groupId: g, personId: p, position: pos),
        );
  }
}
