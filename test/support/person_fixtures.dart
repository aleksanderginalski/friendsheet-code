import 'package:drift/drift.dart' show Value;
import 'package:friendsheet/data/database.dart';

import 'meeting_fixtures.dart';

// ISSUE-012: the small journal of meeting_fixtures.dart with what the people's screens must show — twins of first and
// last name (two without a nickname, one with), birthdays (29 February too), a pair, a group, a second nickname. Shaped
// like an import (every person has a `legacy_id`). Only made-up people.

/// Person ids added by [personsJournal] (1–5 are [P]).
abstract final class Q {
  /// "Testowina Wymyślińska", no nickname, at one meeting.
  static const int twinA = 6;

  /// "testowina Wymyslinska" — the same name case and Polish letters aside, no nickname, at no meeting.
  static const int twinB = 7;

  /// "Testowina Wymyślińska" with the nickname "Zmyślinka" — not a twin without a nickname.
  static const int twinNick = 8;
}

/// The group id of [personsJournal].
const int paczkaId = 1;

Future<void> personsJournal(FriendsheetDatabase db) async {
  await smallJournal(db);
  Future<void> person(int id, String first, String? last) => db
      .into(db.persons)
      .insert(
        PersonsCompanion.insert(
          id: Value(id),
          legacyId: Value('WymyslonaOsoba$id'),
          firstName: first,
          lastName: Value(last),
          createdAt: DateTime.utc(2010, 1, id),
        ),
      );
  await person(Q.twinA, 'Testowina', 'Wymyślińska');
  await person(Q.twinB, 'testowina', 'Wymyslinska');
  await person(Q.twinNick, 'Testowina', 'Wymyślińska');
  await db
      .into(db.nicknames)
      .insert(
        NicknamesCompanion.insert(
          personId: Q.twinNick,
          position: 0,
          content: 'Zmyślinka',
        ),
      );
  // Testyna has a second nickname: "Zmyślka", "Testowa".
  await db
      .into(db.nicknames)
      .insert(
        NicknamesCompanion.insert(
          personId: P.testyna,
          position: 1,
          content: 'Testowa',
        ),
      );
  await (db.update(db.persons)..where((p) => p.id.equals(P.testyna))).write(
    const PersonsCompanion(birthMonth: Value(3), birthDay: Value(14)),
  );
  await (db.update(db.persons)..where((p) => p.id.equals(P.lzyna))).write(
    const PersonsCompanion(birthMonth: Value(2), birthDay: Value(29)),
  );
  await db
      .into(db.pairs)
      .insert(
        PairsCompanion.insert(
          personAId: P.testyna,
          personBId: P.przykladek,
          linkedAt: DateTime.utc(2015, 5, 5),
        ),
      );
  await db
      .into(db.friendGroups)
      .insert(
        FriendGroupsCompanion.insert(
          id: const Value(paczkaId),
          legacyId: const Value('ZmyslonaGrupa1'),
          name: 'Zmyślona paczka',
        ),
      );
  for (final (int i, int person) in [(0, P.testyna), (1, P.lzyna)]) {
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(
            groupId: paczkaId,
            personId: person,
            position: i,
          ),
        );
  }
  // twinA at one meeting (the planned one is not "seen").
  await db
      .into(db.meetingPersons)
      .insert(
        MeetingPersonsCompanion.insert(
          meetingId: M.obiad,
          personId: Q.twinA,
          position: 1,
        ),
      );
}
