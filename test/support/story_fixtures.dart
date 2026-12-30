import 'package:drift/drift.dart' show Value;
import 'package:friendsheet/data/database.dart';

import 'topic_fixtures.dart';

// ISSUE-019: a made-up journal for the shared story, with every number worked out by hand below. The cases: a pair, a
// group never complete, evenings with a number at the end of the name (one written without Polish letters), two
// meetings on one day, a meeting with more notes than stand at once and more photos than fit, a planned one, one
// without people and one without an activity, somebody at no meeting, a pair's topic in two copies. Only made-up people.

/// "Now" of these tests: 2026-12-16.
final DateTime storyNow = DateTime(2026, 12, 16, 20);

/// Person ids of [storyJournal].
abstract final class S {
  static const int testyna = 1; // a pair with 2; nickname "Tyśka"
  static const int zmyslimir = 2;
  static const int figlina = 3;
  static const int zartomir = 4;
  static const int bajdusz = 5; // never at a meeting
}

/// Meeting ids of [storyJournal], and who was there.
abstract final class SM {
  static const int gry1 = 1; // 2024-05-10 · 1, 2
  static const int spacer = 2; // 2025-03-01 · 1, 3
  static const int gry2 = 3; // 2026-01-10 · 1, 2, 3 · 2 notes, 1 photo
  static const int gry3 = 4; // 2026-03-05 · 1, 2, 4 · 1 note
  static const int wyjazd = 5; // 2026-06-20 · 1, 2, 3 · 7 notes, 6 photos
  static const int kawa = 6; // 2026-09-09 · 1
  static const int gry4 = 7; // 2026-11-07 · 1, 2
  static const int kulig = 8; // 2027-01-20 · 1, 2, 3 · planned, no activity
  static const int nikt = 9; // 2023-02-02 · nobody
  static const int kawaDawno = 10; // 2022-04-04 · 4
  static const int wieczor = 11; // 2026-06-20 · 2, 3 · entered after "wyjazd"
}

/// "Zmyślona paczka": 1, 2, 3. In 2026 all three twice, at least two five times, at least one six times.
const int storyGroup = 1;

/// "Testowa drużyna": 3, 4, 5 — never complete, never two of them.
const int storyGroupNever = 2;

Future<void> storyJournal(FriendsheetDatabase db) async {
  final DateTime t = DateTime.utc(2022, 1, 1);
  for (final (int id, String first, String last) in const [
    (S.testyna, 'Testyna', 'Wymyślińska'),
    (S.zmyslimir, 'Zmyślimir', 'Przykładowski'),
    (S.figlina, 'Figlina', 'Testowska'),
    (S.zartomir, 'Żartomir', 'Zmyślak'),
    (S.bajdusz, 'Bajdusz', 'Wymyślny'),
  ]) {
    await db
        .into(db.persons)
        .insert(
          PersonsCompanion.insert(
            id: Value(id),
            legacyId: Value('WymyslonaOsoba$id'),
            firstName: first,
            lastName: Value(last),
            createdAt: t.add(Duration(minutes: id)),
          ),
        );
  }
  await db
      .into(db.nicknames)
      .insert(
        NicknamesCompanion.insert(
          personId: S.testyna,
          position: 0,
          content: 'Tyśka',
        ),
      );
  await db
      .into(db.pairs)
      .insert(
        PairsCompanion.insert(
          personAId: S.testyna,
          personBId: S.zmyslimir,
          linkedAt: t,
        ),
      );
  for (final (int id, String name, int? parent) in const [
    (1, 'Gry', null),
    (2, 'Planszówki', 1),
    (3, 'Spacer', null),
    (4, 'Kawa', null),
  ]) {
    await db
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
  }
  for (final (int id, String name, List<int> people) in const [
    (storyGroup, 'Zmyślona paczka', [S.testyna, S.zmyslimir, S.figlina]),
    (storyGroupNever, 'Testowa drużyna', [S.figlina, S.zartomir, S.bajdusz]),
  ]) {
    await db
        .into(db.friendGroups)
        .insert(
          FriendGroupsCompanion.insert(
            id: Value(id),
            legacyId: Value('ZmyslonaGrupa$id'),
            name: name,
          ),
        );
    for (final (int i, int person) in people.indexed) {
      await db
          .into(db.groupMembers)
          .insert(
            GroupMembersCompanion.insert(
              groupId: id,
              personId: person,
              position: i,
            ),
          );
    }
  }
  for (final (
        int id,
        String day,
        String name,
        List<int> people,
        List<int> activities,
        List<String> notes,
      )
      in const [
        (SM.gry1, '2024-05-10', 'Planszówki u Testyny 1', [1, 2], [2, 1], []),
        (SM.spacer, '2025-03-01', 'Spacer', [1, 3], [3], []),
        (
          SM.gry2,
          '2026-01-10',
          'planszowki  u testyny 2',
          [1, 2, 3],
          [2, 1],
          ['Zmyślona notatka a', 'Zmyślona notatka b'],
        ),
        (
          SM.gry3,
          '2026-03-05',
          'Planszówki u Testyny 3',
          [1, 2, 4],
          [2, 1],
          ['Zmyślona notatka c'],
        ),
        (
          SM.wyjazd,
          '2026-06-20',
          'Wyjazd',
          [1, 2, 3],
          [3],
          [
            'Notatka 1',
            'Notatka 2',
            'Notatka 3',
            'Notatka 4',
            'Notatka 5',
            'Notatka 6',
            'Notatka 7',
          ],
        ),
        (SM.kawa, '2026-09-09', 'Kawa', [1], [4], []),
        (SM.gry4, '2026-11-07', 'Planszówki u Testyny 4', [1, 2], [2, 1], []),
        (SM.kulig, '2027-01-20', 'Kulig', [1, 2, 3], [], []),
        (SM.nikt, '2023-02-02', 'Samotny spacer', [], [3], []),
        (SM.kawaDawno, '2022-04-04', 'Kawa', [4], [4], []),
        (SM.wieczor, '2026-06-20', 'Wieczorem', [2, 3], [], []),
      ]) {
    final DateTime entered = t.add(Duration(days: id));
    await db
        .into(db.meetings)
        .insert(
          MeetingsCompanion.insert(
            id: Value(id),
            legacyId: Value('TestoweSpotkanie$id'),
            name: name,
            day: day,
            weight: 3,
            createdAt: entered,
            updatedAt: entered,
          ),
        );
    for (final (int i, int person) in people.indexed) {
      await db
          .into(db.meetingPersons)
          .insert(
            MeetingPersonsCompanion.insert(
              meetingId: id,
              personId: person,
              position: i,
            ),
          );
    }
    for (final (int i, int activity) in activities.indexed) {
      await db
          .into(db.meetingActivities)
          .insert(
            MeetingActivitiesCompanion.insert(
              meetingId: id,
              activityId: activity,
              position: i,
            ),
          );
    }
    for (final (int i, String note) in notes.indexed) {
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(meetingId: id, position: i, content: note),
          );
    }
  }
  for (int i = 1; i <= 7; i++) {
    await db
        .into(db.media)
        .insert(
          MediaCompanion.insert(
            id: Value(i),
            relativePath: 'zdjecia/wymyslone-$i.jpg',
          ),
        );
    await db
        .into(db.meetingMedia)
        .insert(
          MeetingMediaCompanion.insert(
            meetingId: i == 7 ? SM.gry2 : SM.wyjazd,
            mediaId: i,
            position: i == 7 ? 0 : i - 1,
          ),
        );
  }
  // The pair's topic in two copies (ADR-004), one of 3, and two discussed — this year and the year before.
  final DateTime written = DateTime.utc(2026, 10, 1, 12);
  await addTestTopic(
    db,
    S.testyna,
    'Zmyślony wspólny temat',
    created: written,
    label: 'July 2027',
  );
  await addTestTopic(
    db,
    S.zmyslimir,
    ' zmyślony wspólny temat',
    created: written,
    label: 'July 2027',
  );
  await addTestTopic(
    db,
    S.figlina,
    'Przykładowy temat Figliny',
    created: written.add(const Duration(days: 1)),
  );
  await addTestTopic(
    db,
    S.testyna,
    'Omówiony w tym roku',
    created: DateTime.utc(2025, 2, 2),
    archived: DateTime.utc(2026, 8, 8, 12),
  );
  await addTestTopic(
    db,
    S.zmyslimir,
    'Omówiony rok temu',
    created: DateTime.utc(2025, 2, 2),
    archived: DateTime.utc(2025, 8, 8, 12),
  );
}
