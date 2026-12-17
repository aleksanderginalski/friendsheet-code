import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/persons/person_details.dart';
import 'package:friendsheet/persons/person_list.dart';
import 'package:friendsheet/persons/person_writer.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';

// ISSUE-012: what the list of people and a person's screen read — conditions 1 (everyone, alphabetical, the meetings
// each was at), 2 (a person in full: nicknames in order, birthday, first year, "ostatnio" without a planned meeting,
// pair, groups) and 7 (twins without a nickname). Made-up people only.

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  group('condition 1: the list', () {
    test(
      'everyone in the Polish order with their meetings and "ostatnio" up to today',
      () async {
        final PersonListData data = await readPersonList(
          db,
          today: fixtureToday,
        );
        expect(
          [for (final p in data.people) p.fullName],
          [
            'Łżyna Zmyślona',
            'Przykładek Zmyślony',
            'testowina Wymyslinska',
            'Testowina Wymyślińska',
            'Testowina Wymyślińska',
            'Testyna Wymyślińska',
            'Testyna Zmyślska',
            'Żartomir Testowy',
          ],
        );
        expect(data.meetingsOf[P.testyna], 3); // the planned one counts
        expect(data.meetingsOf[P.zartomir], isNull);
        expect(data.meetingsOf[Q.twinA], 1);
        final testyna = data.people.firstWhere((p) => p.id == P.testyna);
        expect(testyna.nicknames, ['Zmyślka', 'Testowa']);
        expect(testyna.lastSeenDay, '2026-12-14');
        expect(
          data.people.firstWhere((p) => p.id == P.testynaZ).lastSeenDay,
          isNull,
          reason: 'only a planned meeting',
        );
      },
    );

    test(
      'condition 7: the twins without a nickname — one name, two people; the one with a nickname is not one',
      () async {
        final PersonListData data = await readPersonList(
          db,
          today: fixtureToday,
        );
        expect(
          [
            for (final g in data.twins) [for (final p in g) p.id],
          ],
          [
            [Q.twinB, Q.twinA],
          ],
        );
        expect(data.twinIds, {Q.twinA, Q.twinB});
        await addNickname(db, Q.twinB, 'Zmyślinka druga');
        final PersonListData after = await readPersonList(
          db,
          today: fixtureToday,
        );
        expect(after.twins, isEmpty);
        expect(after.twinIds, isEmpty);
      },
    );

    test('an empty journal: nobody, no twins', () async {
      final FriendsheetDatabase empty = memoryDatabase();
      addTearDown(empty.close);
      final PersonListData data = await readPersonList(
        empty,
        today: fixtureToday,
      );
      expect(data.people, isEmpty);
      expect(data.twins, isEmpty);
    });
  });

  group('condition 2: a person', () {
    test(
      'Testyna W.: nicknames in order, birthday, first year, "ostatnio" without the planned, pair, group',
      () async {
        final PersonDetails d = (await readPerson(
          db,
          P.testyna,
          today: fixtureToday,
        ))!;
        expect(d.fullName, 'Testyna Wymyślińska');
        expect(d.nicknames, ['Zmyślka', 'Testowa']);
        expect((d.birthMonth, d.birthDay), (3, 14));
        expect(d.hasBirthday, isTrue);
        expect(d.meetingCount, 3);
        expect(d.firstDay, '2009-06-12');
        expect(d.lastSeenDay, '2026-12-14');
        expect(d.partner?.id, P.przykladek);
        expect(d.partner?.fullName, 'Przykładek Zmyślony');
        expect(
          [for (final g in d.groups) (g.name, g.members)],
          [('Zmyślona paczka', 2)],
        );
        expect(d.twins, isEmpty);
        expect(d.links.meetings, 3);
        expect(d.links.pair, isTrue);
        expect(d.links.groups, 1);
        expect(d.links.none, isFalse);
      },
    );

    test(
      'the other side of the pair sees it too; a planned-only person has a first year and no "ostatnio"',
      () async {
        expect(
          (await readPerson(
            db,
            P.przykladek,
            today: fixtureToday,
          ))!.partner?.id,
          P.testyna,
        );
        final PersonDetails z = (await readPerson(
          db,
          P.testynaZ,
          today: fixtureToday,
        ))!;
        expect(z.meetingCount, 1);
        expect(z.firstDay, '2027-04-17');
        expect(z.lastSeenDay, isNull);
      },
    );

    test(
      'a person written down nowhere: no meetings, birthday, nicknames, pair, groups; links none',
      () async {
        final PersonDetails d = (await readPerson(
          db,
          P.zartomir,
          today: fixtureToday,
        ))!;
        expect(d.meetingCount, 0);
        expect(d.firstDay, isNull);
        expect(d.lastSeenDay, isNull);
        expect(d.hasBirthday, isFalse);
        expect(d.nicknames, isEmpty);
        expect(d.partner, isNull);
        expect(d.groups, isEmpty);
        expect(d.links.none, isTrue);
        expect(d.sameNameCount, 0);
      },
    );

    test(
      'a twin without a nickname: the others without one; the one with a nickname counts only by name',
      () async {
        final PersonDetails a = (await readPerson(
          db,
          Q.twinA,
          today: fixtureToday,
        ))!;
        expect([for (final t in a.twins) t.id], [Q.twinB]);
        expect(a.sameNameCount, 2);
        final PersonDetails n = (await readPerson(
          db,
          Q.twinNick,
          today: fixtureToday,
        ))!;
        expect(n.twins, isEmpty, reason: 'has a nickname');
        expect(n.sameNameCount, 2);
      },
    );

    test('gone: null', () async {
      expect(await readPerson(db, 99, today: fixtureToday), isNull);
    });
  });
}
