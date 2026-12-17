import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/groups/group_details.dart';
import 'package:friendsheet/groups/group_list.dart';
import 'package:friendsheet/groups/group_writer.dart';
import 'package:friendsheet/meetings/search.dart';
import 'package:friendsheet/meetings/suggestions.dart';
import 'package:friendsheet/persons/pair_writer.dart';
import 'package:friendsheet/persons/person_details.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';

// ISSUE-013, reading groups and condition 6 (where it shows): the list of groups in the Polish alphabet with the number
// of people (lista-grup.md GL-a), a group's people in the group's order (grupa.md G-a), a person's groups alphabetical
// (osoba.md #R8), and "Nowe spotkanie" — read on each opening (suggestions.dart) — has a new pair and group as a
// shortcut, and no longer an unlinked pair or a deleted group. Only made-up people.

void main() {
  late FriendsheetDatabase db;
  final DateTime now = DateTime.utc(2026, 12, 17, 12);
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  test(
    'the list of groups: Polish alphabet (ł after l, ś after s), equal names by id, the number of people',
    () async {
      final int l = await createGroup(db, 'Łąkowi', now: now);
      final int m = await createGroup(db, 'Lunatycy', now: now);
      final int s = await createGroup(db, 'Śpiochy', now: now);
      final int s2 = await createGroup(db, 'Spacerowicze', now: now);
      // Two of the same name, as an import may hold them (D5 only stops new ones).
      await db
          .into(db.friendGroups)
          .insert(
            FriendGroupsCompanion.insert(
              id: const Value(50),
              legacyId: const Value('ZmyslonaGrupa50'),
              name: 'Spacerowicze',
            ),
          );
      await setMembers(db, {
        s: [P.testyna, P.lzyna, P.zartomir],
      });
      final List<GroupRow> groups = await readGroupList(db);
      expect(
        [for (final GroupRow g in groups) g.id],
        [m, l, s2, 50, s, paczkaId],
      );
      expect(
        {for (final GroupRow g in groups) g.id: g.members},
        {m: 0, l: 0, s2: 0, 50: 0, s: 3, paczkaId: 2},
      );
    },
  );

  test(
    'a group: its people in the group\'s order with their rows of the list; a gone group → null',
    () async {
      final int g = await createGroup(db, 'Wymyślona drużyna', now: now);
      await setMembers(db, {
        g: [Q.twinA, P.zartomir, P.testyna],
      });
      final GroupDetails? d = await readGroup(db, g, today: fixtureToday);
      expect(d!.name, 'Wymyślona drużyna');
      expect(d.memberIds, [Q.twinA, P.zartomir, P.testyna]);
      expect(d.list.meetingsOf[P.testyna], greaterThan(0));
      expect(d.list.twinIds, contains(Q.twinA), reason: 'the twin line');
      expect(d.list.groupCount, 2);
      expect(await readGroup(db, 999, today: fixtureToday), isNull);
      final GroupDetails? empty = await readGroup(
        db,
        await createGroup(db, 'Pusta zmyślona', now: now),
        today: fixtureToday,
      );
      expect(empty!.members, isEmpty);
    },
  );

  test(
    'a person\'s groups alphabetically, with the number of people',
    () async {
      final int g = await createGroup(db, 'Ąbel zmyślony', now: now);
      await setMembers(db, {
        g: [P.testyna],
      });
      final PersonDetails? p = await readPerson(
        db,
        P.testyna,
        today: fixtureToday,
      );
      expect(
        [for (final PersonGroup x in p!.groups) (x.name, x.members)],
        [('Ąbel zmyślony', 1), ('Zmyślona paczka', 2)],
      );
      expect(p.pairId, isNotNull);
      expect(
        (await readPerson(db, P.lzyna, today: fixtureToday))!.pairId,
        isNull,
      );
    },
  );

  test(
    'condition 6: "Nowe spotkanie" shows a new pair and a new group, and no longer an unlinked pair or a deleted group',
    () async {
      Future<List<String>> shortcuts() async {
        final SuggestionData s = await readSuggestions(db, today: fixtureToday);
        return [
          for (final PeopleShortcut x in pairsAndGroups(
            s.pairs,
            s.groups,
            const {},
            limit: 20,
          ))
            switch (x) {
              PairShortcut(:final PairOption pair) =>
                'para ${pair.personAId}-${pair.personBId}',
              GroupShortcut(:final GroupOption group) =>
                'grupa ${group.name} ${group.memberIds}',
            },
        ];
      }

      expect(await shortcuts(), [
        'para ${P.testyna}-${P.przykladek}',
        'grupa Zmyślona paczka [${P.testyna}, ${P.lzyna}]',
      ]);
      final Pair linked = await linkPair(db, P.zartomir, P.lzyna, now: now);
      final int g = await createGroup(db, 'Wymyślona drużyna', now: now);
      await setMembers(db, {
        g: [P.testynaZ, P.zartomir],
      });
      final List<String> after = await shortcuts();
      expect(after, contains('para ${P.lzyna}-${P.zartomir}'));
      expect(
        after,
        contains('grupa Wymyślona drużyna [${P.testynaZ}, ${P.zartomir}]'),
      );
      // An empty group never stands there ("all chosen" — nobody to add).
      await createGroup(db, 'Pusta zmyślona', now: now);
      expect((await shortcuts()).where((s) => s.contains('Pusta')), isEmpty);
      final int first =
          (await rows(db, 'SELECT id FROM pairs WHERE person_a_id = ?', [
                P.testyna,
              ])).single['id']!
              as int;
      await unlinkPair(db, first);
      await deleteGroup(db, paczkaId);
      await undoLinkPair(db, linked);
      expect(await shortcuts(), [
        'grupa Wymyślona drużyna [${P.testynaZ}, ${P.zartomir}]',
      ]);
    },
  );
}
