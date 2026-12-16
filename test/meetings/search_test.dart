import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/meetings/search.dart';

// ISSUE-009 condition 2 (typing with a finger) and 3 (shortcuts): the search rules of vault 05_DESIGN/nowe-spotkanie.md
// → Search rules — the first version's (a fragment anywhere, case aside, nicknames, the chosen left out) plus decision
// N3 (Polish letters fold, several words, "starts a word" before "inside", the most recently seen first). Only made-up
// people.

const PersonOption testyna = PersonOption(
  id: 1,
  firstName: 'Testyna',
  lastName: 'Wymyślińska',
  nicknames: ['Testa'],
  lastSeenDay: '2026-12-10',
);
const PersonOption przykladek = PersonOption(
  id: 2,
  firstName: 'Przykładek',
  lastName: 'Zmyślony',
  lastSeenDay: '2026-12-15',
);
const PersonOption lzyna = PersonOption(
  id: 3,
  firstName: 'Łżyna',
  lastName: 'Zmyślona',
  lastSeenDay: '2026-11-01',
);
const PersonOption zmyslek = PersonOption(
  id: 4,
  firstName: 'Zmyślek',
  lastName: 'Testowski',
  lastSeenDay: '2026-12-14',
);
const PersonOption przykladomir = PersonOption(
  id: 5,
  firstName: 'Przykładomir',
  nicknames: ['Żarcik'],
);
const PersonOption testynaTwin = PersonOption(
  id: 6,
  firstName: 'Testyna',
  lastName: 'Wymyślińska',
  nicknames: ['Pyna'],
  lastSeenDay: '2025-01-01',
);
const List<PersonOption> people = [
  testyna,
  przykladek,
  lzyna,
  zmyslek,
  przykladomir,
];

List<int> ids(List<PersonMatch> found) => [for (final m in found) m.person.id];

void main() {
  group('foldPolish', () {
    test('lower case, every Polish letter folded, other letters kept', () {
      expect(foldPolish('ĄĆĘŁŃÓŚŹŻ ąćęłńóśźż'), 'acelnoszz acelnoszz');
      expect(foldPolish('Zażółć Gęślą Jaźń'), 'zazolc gesla jazn');
    });
  });

  group('searchPersons', () {
    test('an empty or blank query suggests nothing', () {
      expect(searchPersons(people, '', {}), isEmpty);
      expect(searchPersons(people, '   ', {}), isEmpty);
    });

    test(
      '"l" finds "Ł", "z" finds "ż" — and the letter with a tail still works',
      () {
        expect(ids(searchPersons(people, 'lzy', {})), [3]);
        expect(ids(searchPersons(people, 'łży', {})), [3]);
        expect(ids(searchPersons(people, 'ZARC', {})), [5]);
      },
    );

    test(
      'a fragment inside a word matches, after those where it starts a word',
      () {
        // "my" is inside "Zmyślony", "Zmyślona", "Zmyślek", "Wymyślińska"; nothing starts with it.
        final List<int> inside = ids(searchPersons(people, 'my', {}));
        expect(inside.toSet(), {1, 2, 3, 4});
        // "zm" starts "Zmyślony", "Zmyślona", "Zmyślek": the most recently seen first.
        expect(ids(searchPersons(people, 'zm', {})), [2, 4, 3]);
      },
    );

    test('starting a word beats standing inside one, whoever was seen later', () {
      // "test" starts Testyna (seen 12-10) and Testowski (Zmyślek, 12-14); Przykładek (12-15) has none.
      expect(ids(searchPersons(people, 'test', {})), [4, 1]);
    });

    test('several words: each must start a word — also "last first"', () {
      expect(ids(searchPersons(people, 'tes wym', {})), [1]);
      expect(ids(searchPersons(people, 'wym tes', {})), [1]);
      expect(ids(searchPersons(people, 'tes zm', {})), [4]);
      expect(searchPersons(people, 'tes prz', {}), isEmpty);
    });

    test('a match by nickname only says which nickname', () {
      final List<PersonMatch> found = searchPersons(people, 'zarc', {});
      expect(found.single.viaNickname, 'Żarcik');
      expect(searchPersons(people, 'testy', {}).single.viaNickname, isNull);
    });

    test(
      'the chosen are left out; never seen come last; at most the limit',
      () {
        expect(ids(searchPersons(people, 'zm', {2})), [4, 3]);
        expect(ids(searchPersons(people, 'przyk', {})), [2, 5]);
        expect(searchPersons(people, 'y', {}, limit: 2), hasLength(2));
      },
    );
  });

  group('names on tiles', () {
    test(
      'the first name alone, a letter of the last name for a twin first name, the nickname without a last name',
      () {
        const PersonOption otherTestyna = PersonOption(
          id: 7,
          firstName: 'Testyna',
          lastName: 'Przykładowa',
        );
        const PersonOption otherPrzykladomir = PersonOption(
          id: 8,
          firstName: 'Przykładomir',
          lastName: 'Testowy',
        );
        final List<PersonOption> all = [
          ...people,
          otherTestyna,
          otherPrzykladomir,
        ];
        expect(shortName(przykladek, all), 'Przykładek');
        expect(shortName(testyna, all), 'Testyna W.');
        expect(shortName(otherTestyna, all), 'Testyna P.');
        expect(shortName(przykladomir, all), 'Przykładomir · Żarcik');
        expect(shortName(otherPrzykladomir, all), 'Przykładomir T.');
      },
    );

    test(
      'a twin of first and last name is told by the screen, case and tails aside',
      () {
        expect(hasNameTwin(testyna, [...people, testynaTwin]), isTrue);
        expect(hasNameTwin(testyna, people), isFalse);
        expect(
          personNamed(people, ' łżyna ', 'ZMYSLONA')?.id,
          3,
          reason: 'a new "Lzyna Zmyslona" is the same person',
        );
        expect(personNamed(people, 'Przykładomir', null)?.id, 5);
        expect(personNamed(people, 'Przykładomir', 'Testowy'), isNull);
      },
    );
  });

  test(
    'ui review: two tiles never read the same — the label grows until no one else has it',
    () {
      // Made-up twins of the kind the fake copy has: the same first name and the same initial, or the whole name.
      const List<PersonOption> twins = [
        PersonOption(
          id: 1,
          firstName: 'Przykładowa',
          lastName: 'Przykładowski',
        ),
        PersonOption(
          id: 2,
          firstName: 'Przykładowa',
          lastName: 'Przykładowska',
          nicknames: ['Testowiec 2'],
        ),
        PersonOption(
          id: 3,
          firstName: 'Przykładowa',
          lastName: 'Przykładowska',
          nicknames: ['Testowiec 3'],
        ),
        PersonOption(id: 4, firstName: 'Przykładowa', lastName: 'Zmyślak'),
        PersonOption(id: 5, firstName: 'Wymyślony'),
        PersonOption(id: 6, firstName: 'Wymyślony', nicknames: ['Zmyślka 60']),
        PersonOption(id: 7, firstName: 'Testowy', lastName: 'Testowiak'),
        PersonOption(id: 8, firstName: 'Testowy', lastName: 'Testowiak'),
      ];
      final List<String> labels = [for (final p in twins) shortName(p, twins)];
      expect(labels, [
        'Przykładowa Przykładowski',
        'Przykładowa · Testowiec 2',
        'Przykładowa · Testowiec 3',
        'Przykładowa Z.',
        'Wymyślony',
        'Wymyślony · Zmyślka 60',
        'Testowy Testowiak',
        'Testowy Testowiak',
      ]);
      // Every label starts with the first name (the initial on the disc fits); only twins without a nickname repeat.
      for (int i = 0; i < twins.length; i++) {
        expect(labels[i].startsWith(twins[i].firstName), isTrue);
      }
      expect(labels.take(6).toSet(), hasLength(6));
    },
  );

  test(
    'ui review: what tells a person apart — the nickname, the latest meeting, or none yet',
    () {
      expect(personHint(testyna), 'ksywka: Testa');
      expect(personHint(lzyna), 'ostatnio 2026-11-01');
      expect(
        personHint(const PersonOption(id: 9, firstName: 'Zmyślek')),
        'jeszcze bez spotkań',
      );
    },
  );

  group('shortcuts', () {
    test(
      '"Ostatnio widziani": latest first, never seen and chosen left out, at most 8',
      () {
        expect([for (final p in recentPersons(people, {})) p.id], [2, 4, 1, 3]);
        expect(
          [
            for (final p in recentPersons(people, {4})) p.id,
          ],
          [2, 1, 3],
        );
        final List<PersonOption> many = [
          for (int i = 0; i < 12; i++)
            PersonOption(
              id: 100 + i,
              firstName: 'Wymyślon $i',
              lastSeenDay: '2026-12-${(i + 1).toString().padLeft(2, '0')}',
            ),
        ];
        expect(recentPersons(many, {}), hasLength(8));
        expect(recentPersons(many, {}).first.id, 111);
      },
    );

    test(
      '"Pary i grupy": by the latest day together, a fully chosen one left out, pairs before groups on a tie',
      () {
        const PairOption pair = PairOption(
          id: 1,
          personAId: 1,
          personBId: 2,
          lastTogetherDay: '2026-12-10',
        );
        const PairOption lonely = PairOption(id: 2, personAId: 3, personBId: 4);
        const GroupOption group = GroupOption(
          id: 1,
          name: 'Planszówkowicze',
          memberIds: [1, 2, 3],
          lastSeenDay: '2026-12-10',
        );
        const GroupOption older = GroupOption(
          id: 2,
          name: 'Wymyślona drużyna',
          memberIds: [4, 5],
          lastSeenDay: '2026-01-01',
        );
        List<Object> order(Set<int> chosen) => [
          for (final s in pairsAndGroups(
            [pair, lonely],
            [group, older],
            chosen,
          ))
            switch (s) {
              PairShortcut(:final pair) => 'para ${pair.id}',
              GroupShortcut(:final group) => 'grupa ${group.id}',
            },
        ];
        expect(order({}), ['para 1', 'grupa 1', 'grupa 2', 'para 2']);
        expect(order({1, 2}), ['grupa 1', 'grupa 2', 'para 2']);
        expect(order({1, 2, 3}), ['grupa 2', 'para 2']);
      },
    );

    test(
      'groups by name: the start of a word or a fragment; one fully chosen is left out',
      () {
        const GroupOption group = GroupOption(
          id: 1,
          name: 'Planszówkowicze',
          memberIds: [1, 2],
        );
        expect(searchGroups([group], 'plansz', {}), [group]);
        expect(searchGroups([group], 'szow', {}), [group]);
        expect(searchGroups([group], 'plansz', {1, 2}), isEmpty);
      },
    );
  });

  group('activities', () {
    const List<ActivityOption> activities = [
      ActivityOption(
        id: 1,
        name: 'Kawa',
        parentId: 9,
        parentName: 'Jedzenie',
        recentCount: 30,
      ),
      ActivityOption(
        id: 2,
        name: 'Kolacja',
        parentId: 9,
        parentName: 'Jedzenie',
        recentCount: 9,
      ),
      ActivityOption(id: 3, name: 'Kino', recentCount: 10),
      ActivityOption(id: 4, name: 'Kręgle', recentCount: 0),
      ActivityOption(id: 5, name: 'Planszówki', recentCount: 25),
    ];

    test(
      'starts a word first, then inside; the most frequent in 365 days first',
      () {
        expect(
          [for (final a in searchActivities(activities, 'k', {})) a.id],
          [1, 3, 2, 4, 5],
        );
        expect(
          [for (final a in searchActivities(activities, 'kregl', {})) a.id],
          [4],
        );
        expect(
          [
            for (final a in searchActivities(activities, 'k', {1, 3})) a.id,
          ],
          [2, 4, 5],
        );
      },
    );

    test('"Częste": the most frequent, never used and chosen left out', () {
      expect(
        [for (final a in frequentActivities(activities, {})) a.id],
        [1, 5, 3, 2],
      );
      expect(
        [
          for (final a in frequentActivities(activities, {1})) a.id,
        ],
        [5, 3, 2],
      );
    });

    test('a new activity may not repeat a name — case and tails aside', () {
      expect(activityNamed(activities, ' kregle ')?.id, 4);
      expect(activityNamed(activities, 'KAWA')?.id, 1);
      expect(activityNamed(activities, 'Kręgle testowe'), isNull);
    });
  });
}
