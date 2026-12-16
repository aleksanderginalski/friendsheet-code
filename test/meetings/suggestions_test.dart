import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/meetings/search.dart';
import 'package:friendsheet/meetings/suggestions.dart';

import '../support/database_helpers.dart';

// ISSUE-009 condition 2 and 3: what "Nowe spotkanie" suggests from, read from the journal (vault
// 05_DESIGN/nowe-spotkanie.md → #6a, #9, Search rules). "Seen" only up to today — a planned meeting does not make anyone
// recently seen; a pair is "together" only at one meeting with both; a group needs two of its people at one meeting;
// "frequent" counts the last 365 days. Only made-up people.

final DateTime at = DateTime.utc(2026, 1, 1);

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    for (final (String first, String? last) in [
      ('Testyna', 'Wymyślińska'), // 1
      ('Przykładek', 'Zmyślony'), // 2
      ('Łżyna', null), // 3
      ('Zmyślek', 'Testowski'), // 4
    ]) {
      await db
          .into(db.persons)
          .insert(
            PersonsCompanion.insert(
              firstName: first,
              lastName: Value(last),
              createdAt: at,
            ),
          );
    }
    await db
        .into(db.nicknames)
        .insert(
          NicknamesCompanion.insert(
            personId: 1,
            position: 1,
            content: 'Testa druga',
          ),
        );
    await db
        .into(db.nicknames)
        .insert(
          NicknamesCompanion.insert(personId: 1, position: 0, content: 'Testa'),
        );
    await db
        .into(db.pairs)
        .insert(
          PairsCompanion.insert(personAId: 1, personBId: 2, linkedAt: at),
        );
    await db
        .into(db.pairs)
        .insert(
          PairsCompanion.insert(personAId: 3, personBId: 4, linkedAt: at),
        );
    await db
        .into(db.friendGroups)
        .insert(FriendGroupsCompanion.insert(name: 'Planszówkowicze'));
    for (final (int person, int position) in [(4, 0), (1, 1), (3, 2)]) {
      await db
          .into(db.groupMembers)
          .insert(
            GroupMembersCompanion.insert(
              groupId: 1,
              personId: person,
              position: position,
            ),
          );
    }
    final int food = await db
        .into(db.activities)
        .insert(
          ActivitiesCompanion.insert(
            name: 'Jedzenie',
            icon: 'restaurant',
            isSelectable: false,
            createdAt: at,
          ),
        );
    await db
        .into(db.activities)
        .insert(
          ActivitiesCompanion.insert(
            name: 'Kawa',
            icon: 'local_cafe',
            parentId: Value(food),
            isSelectable: true,
            createdAt: at,
          ),
        ); // 2
    await db
        .into(db.activities)
        .insert(
          ActivitiesCompanion.insert(
            name: 'Kino',
            icon: 'movie',
            isSelectable: true,
            createdAt: at,
          ),
        ); // 3

    Future<void> meeting(
      String day,
      List<int> people,
      List<int> activities,
    ) async {
      final int id = await db
          .into(db.meetings)
          .insert(
            MeetingsCompanion.insert(
              name: 'Wymyślone spotkanie',
              day: day,
              weight: 3,
              createdAt: at,
              updatedAt: at,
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

    await meeting(
      '2026-12-10',
      [1, 2],
      [2, 1],
    ); // the pair together; Kawa with its parent
    await meeting('2026-12-14', [2, 3], [3]); // two of the group? 3 only — no
    await meeting(
      '2026-12-12',
      [3, 4],
      [2, 1],
    ); // two of the group (3, 4) and the other pair
    await meeting('2027-04-17', [1, 4], [3]); // planned: does not count as seen
    await meeting(
      '2025-12-01',
      [4],
      [3],
    ); // older than 365 days before today: not frequent
  });
  tearDown(() => db.close());

  test(
    'people: the last day seen up to today, the nicknames in their order',
    () async {
      final SuggestionData data = await readSuggestions(
        db,
        today: '2026-12-16',
      );
      expect(
        [for (final p in data.people) (p.id, p.lastSeenDay)],
        [
          (1, '2026-12-10'),
          (2, '2026-12-14'),
          (3, '2026-12-14'),
          (4, '2026-12-12'),
        ],
      );
      expect(data.people.first.nicknames, ['Testa', 'Testa druga']);
      expect(data.people[2].lastName, isNull);
    },
  );

  test(
    'pairs: the last day both were at one meeting; never together = none',
    () async {
      final SuggestionData data = await readSuggestions(
        db,
        today: '2026-12-16',
      );
      expect(
        [
          for (final p in data.pairs)
            (p.personAId, p.personBId, p.lastTogetherDay),
        ],
        [(1, 2, '2026-12-10'), (3, 4, '2026-12-12')],
      );
      // Before 12-12 the second pair has never been together.
      final SuggestionData earlier = await readSuggestions(
        db,
        today: '2026-12-11',
      );
      expect(earlier.pairs.last.lastTogetherDay, isNull);
    },
  );

  test(
    'groups: their people in order, the last day at least two of them met',
    () async {
      final GroupOption group = (await readSuggestions(
        db,
        today: '2026-12-16',
      )).groups.single;
      expect(group.name, 'Planszówkowicze');
      expect(group.memberIds, [4, 1, 3]);
      expect(group.lastSeenDay, '2026-12-12');
    },
  );

  test(
    'activities: only those to choose, with the parent name and the meetings of the last 365 days',
    () async {
      final SuggestionData data = await readSuggestions(
        db,
        today: '2026-12-16',
      );
      expect(
        [
          for (final a in data.activities)
            (a.name, a.parentName, a.recentCount),
        ],
        [('Kawa', 'Jedzenie', 2), ('Kino', null, 1)],
      );
    },
  );

  test(
    'recently seen in order of the last day (a tie: alphabetically, Polish letters folded), from the journal',
    () async {
      final SuggestionData data = await readSuggestions(
        db,
        today: '2026-12-16',
      );
      expect(
        [for (final p in recentPersons(data.people, {})) p.id],
        [3, 2, 4, 1],
      );
    },
  );
}
