import 'package:drift/drift.dart' show Value;
import 'package:friendsheet/data/database.dart';

// ISSUE-010: a small journal of made-up meetings, shaped like an import (every record has a `legacy_id`), with the
// cases the list, the meeting's screen, the correction and the deletion must keep: a child activity stored with its
// parent (child, parent, child 2, parent — the first version's order), an activity that cannot be chosen stored
// alone, a meeting without people, a planned one, a name with a space at its start (the first version did not trim),
// two meetings on one day, notes. Only made-up people.

/// "Today" of these tests.
const String fixtureToday = '2026-12-16';
final DateTime fixtureNow = DateTime.utc(2026, 12, 16, 20);

/// Meeting ids of [smallJournal].
abstract final class M {
  static const int planszowki =
      1; // 2009-06-12, 3 people, 2 notes, child+parent activities
  static const int spacer = 2; // 2026-12-14, name with a space at its start
  static const int bezOsob =
      3; // 2011-02-03, no people, an activity that cannot be chosen, alone
  static const int wyjazd = 4; // 2027-04-17, planned
  static const int kawa = 5; // 2026-12-14, entered after "spacer"
  static const int obiad = 6; // 2026-11-03, 1 note
}

/// Person ids of [smallJournal].
abstract final class P {
  static const int testyna = 1; // nickname "Zmyślka"
  static const int przykladek = 2;
  static const int lzyna = 3;
  static const int testynaZ = 4; // the same first name as 1
  static const int zartomir = 5; // no meetings
}

/// Activity ids of [smallJournal].
abstract final class A {
  static const int jedzenie = 1; // parent, cannot be chosen
  static const int kawa = 2; // child of 1
  static const int obiad = 3; // child of 1
  static const int gry = 4; // parent, can be chosen
  static const int planszowki = 5; // child of 4
  static const int spacer = 6; // first level, can be chosen
  static const int stare =
      7; // first level, cannot be chosen (a template of the first version)
}

Future<void> smallJournal(FriendsheetDatabase db) async {
  DateTime day(int y, int m, int d, [int h = 20]) => DateTime.utc(y, m, d, h);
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
            createdAt: day(2006, 1, id),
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

  Future<void> activity(
    int id,
    String name, {
    int? parent,
    bool selectable = true,
  }) => db
      .into(db.activities)
      .insert(
        ActivitiesCompanion.insert(
          id: Value(id),
          legacyId: Value('TestowaAktywnosc$id'),
          name: name,
          icon: 'star',
          parentId: Value(parent),
          isSelectable: selectable,
          createdAt: day(2006, 1, id),
        ),
      );

  Future<void> meeting(
    int id,
    String name,
    String dayText,
    DateTime created, {
    int weight = 3,
    List<int> people = const [],
    List<int> activities = const [],
    List<String> notes = const [],
  }) async {
    await db
        .into(db.meetings)
        .insert(
          MeetingsCompanion.insert(
            id: Value(id),
            legacyId: Value('TestoweSpotkanie$id'),
            name: name,
            day: dayText,
            weight: weight,
            createdAt: created,
            updatedAt: created,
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
    for (int i = 0; i < notes.length; i++) {
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              meetingId: id,
              position: i,
              content: notes[i],
            ),
          );
    }
  }

  await person(P.testyna, 'Testyna', 'Wymyślińska', nick: 'Zmyślka');
  await person(P.przykladek, 'Przykładek', 'Zmyślony');
  await person(P.lzyna, 'Łżyna', 'Zmyślona');
  await person(P.testynaZ, 'Testyna', 'Zmyślska');
  await person(P.zartomir, 'Żartomir', 'Testowy');

  await activity(A.jedzenie, 'Jedzenie', selectable: false);
  await activity(A.kawa, 'Kawa', parent: A.jedzenie);
  await activity(A.obiad, 'Obiad', parent: A.jedzenie);
  await activity(A.gry, 'Gry');
  await activity(A.planszowki, 'Planszówki', parent: A.gry);
  await activity(A.spacer, 'Spacer');
  await activity(A.stare, 'Stare', selectable: false);

  await meeting(
    M.planszowki,
    'Planszówki u Testyny',
    '2009-06-12',
    day(2009, 6, 12),
    weight: 5,
    people: [P.testyna, P.przykladek, P.lzyna],
    activities: [A.planszowki, A.gry, A.kawa, A.jedzenie],
    notes: ['Wymyślona notatka: wygrała trzy razy.', 'Druga notatka 🎲 ż'],
  );
  await meeting(
    M.spacer,
    ' Spacer z Łżyną',
    '2026-12-14',
    day(2026, 12, 14, 10),
    people: [P.lzyna],
    activities: [A.spacer],
  );
  await meeting(
    M.bezOsob,
    'Bez osób, tak z importu',
    '2011-02-03',
    day(2011, 2, 3),
    activities: [A.stare],
  );
  await meeting(
    M.wyjazd,
    'Wyjazd na Zmyślony Szczyt',
    '2027-04-17',
    day(2026, 12, 1),
    weight: 8,
    people: [P.testynaZ, P.testyna],
    activities: [A.spacer],
  );
  await meeting(
    M.kawa,
    'Kawa z Testyną',
    '2026-12-14',
    day(2026, 12, 14, 18),
    people: [P.testyna],
    activities: [A.kawa, A.jedzenie],
  );
  await meeting(
    M.obiad,
    'Obiad u Przykładka',
    '2026-11-03',
    day(2026, 11, 3),
    people: [P.przykladek],
    activities: [A.obiad, A.jedzenie],
    notes: ['Kilka słów.'],
  );
}
