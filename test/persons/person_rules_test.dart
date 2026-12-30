import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/meetings/search.dart';
import 'package:friendsheet/persons/person_rules.dart';

// ISSUE-012 (vault backlog/issues/ISSUE-012-persons.md; 05_DESIGN/lista-osob.md, osoba.md): the pure rules of the
// people's screens — condition 1 (Polish order, letters, the search), 3 and 4 (the twin rule), 6 (birthdays) and
// 7 (twins without a nickname). Made-up people only.

PersonOption person(
  int id,
  String first, [
  String? last,
  List<String> nicknames = const [],
]) => PersonOption(
  id: id,
  firstName: first,
  lastName: last,
  nicknames: nicknames,
);

void main() {
  group('condition 1: the order of the Polish alphabet (LO-c)', () {
    test('a letter with a diacritic after its base letter, case aside', () {
      final List<PersonOption> people = [
        person(1, 'Łucja'),
        person(2, 'Lucyna'),
        person(3, 'Marek'),
        person(4, 'Żaneta'),
        person(5, 'Źdźisław'),
        person(6, 'Zenon'),
        person(7, 'ąbel'),
        person(8, 'Abel'),
        person(9, 'Bartek'),
        person(10, 'Śnieżka'),
        person(11, 'Sara'),
        person(12, 'Tadeusz'),
      ];
      expect(
        [for (final p in alphabetical(people)) p.firstName],
        [
          'Abel',
          'ąbel',
          'Bartek',
          'Lucyna',
          'Łucja',
          'Marek',
          'Sara',
          'Śnieżka',
          'Tadeusz',
          'Zenon',
          'Źdźisław',
          'Żaneta',
        ],
      );
    });

    test(
      'by the full name; the same name by id; a name not starting with a letter last',
      () {
        final List<PersonOption> people = [
          person(5, '3D', 'Testowy'),
          person(4, 'Testyna', 'Zmyślska'),
          person(3, 'Testyna', 'Wymyślińska'),
          person(2, 'Testyna', 'Wymyślińska'),
          person(1, '  Testyna'),
        ];
        expect([for (final p in alphabetical(people)) p.id], [1, 2, 3, 4, 5]);
      },
    );

    test('letters: capitals, "Ł" its own, "#" for no letter', () {
      expect(letterOf(person(1, 'łucja')), 'Ł');
      expect(letterOf(person(2, 'Żaneta')), 'Ż');
      expect(letterOf(person(3, '3D')), '#');
      expect(letterOf(person(4, '   ')), '#');
      expect(letterOf(person(5, ' testyna')), 'T');
    });
  });

  group(
    'condition 1: the search of the list (nowe-spotkanie.md → Search rules 1–3)',
    () {
      final List<PersonOption> people = [
        person(1, 'Testyna', 'Wymyślińska', ['Zmyślka']),
        person(2, 'Przykładek', 'Zmyślony'),
        person(3, 'Łżyna', 'Zmyślona'),
        person(4, 'Testyna', 'Zmyślska'),
        person(5, 'Żartomir', 'Testowy'),
      ];
      List<int> ids(String q) => [
        for (final m in findPeople(people, q)) m.person.id,
      ];

      test(
        'first name, last name, "first last", a nickname — in alphabetical order',
        () {
          expect(ids('testyna'), [1, 4]);
          expect(ids('wymysl'), [1]);
          expect(ids('testyna zmy'), [
            1,
            4,
          ]); // "Zmyślka" is Testyna W.'s nickname
          expect(ids('zmy'), [3, 2, 1, 4]); // Ł after L, before P
          expect(ids('lzyna'), [3]);
          expect(ids('  ŻARTOMIR  '), [5]);
          expect(ids(''), isEmpty);
          expect(
            ids(' - '),
            isEmpty,
            reason: 'no word: no crash (qa, ISSUE-012)',
          );
          expect(ids('nikogo'), isEmpty);
        },
      );

      test('the nickname that matched comes with the person', () {
        final PersonMatch m = findPeople(people, 'zmyslk').single;
        expect(m.person.id, 1);
        expect(m.viaNickname, 'Zmyślka');
      });
    },
  );

  group('conditions 3, 4: the twin rule (data-model.md → Rules)', () {
    final List<PersonOption> others = [person(1, 'Testyna', 'Wymyślińska')];
    test(
      'the same first and last name, case and Polish letters aside, needs a nickname',
      () {
        expect(nicknameNeeded(others, 'testyna', 'WYMYSLINSKA', null), isTrue);
        expect(
          nicknameNeeded(others, ' Testyna ', ' Wymyślińska ', '  '),
          isTrue,
        );
        expect(
          nicknameNeeded(others, 'Testyna', 'Wymyślińska', 'Zmyślka'),
          isFalse,
        );
        expect(nicknameNeeded(others, 'Testyna', null, null), isFalse);
        expect(nicknameNeeded(others, 'Testyna', 'Zmyślska', null), isFalse);
      },
    );
  });

  group('condition 7: twins without a nickname (#LO3)', () {
    test('only people without a nickname sharing the name, grouped by it', () {
      final List<List<PersonOption>> twins = twinsWithoutNickname([
        person(1, 'Testowina', 'Wymyślińska'),
        person(2, 'testowina', 'wymyslinska'),
        person(3, 'Testowina', 'Wymyślińska', ['Zmyślinka']),
        person(4, 'Przykładek', 'Zmyślony'),
        person(5, 'Przykładek', 'Zmyślony'),
        person(6, 'Przykładek', 'Zmyślony'),
        person(7, 'Żartomir'),
      ]);
      expect(
        [
          for (final g in twins) [for (final p in g) p.id],
        ],
        [
          [4, 5, 6],
          [2, 1], // "wymyslinska" before "wymyślińska": s before ś
        ],
      );
    });

    test(
      'one with a nickname and one without are not twins without a nickname',
      () {
        expect(
          twinsWithoutNickname([
            person(1, 'Testowina', 'Wymyślińska'),
            person(2, 'Testowina', 'Wymyślińska', ['Zmyślinka']),
          ]),
          isEmpty,
        );
      },
    );

    test(
      'after a nickname the tiles of "Nowe spotkanie" tell the twins apart (shortName)',
      () {
        final List<PersonOption> before = [
          person(1, 'Testowina', 'Wymyślińska'),
          person(2, 'Testowina', 'Wymyślińska'),
        ];
        expect(shortName(before[0], before), shortName(before[1], before));
        final List<PersonOption> after = [
          person(1, 'Testowina', 'Wymyślińska', ['Zmyślinka']),
          person(2, 'Testowina', 'Wymyślińska'),
        ];
        expect(shortName(after[0], after), isNot(shortName(after[1], after)));
        expect(shortName(after[0], after), 'Testowina · Zmyślinka');
      },
    );
  });

  group('condition 6: birthdays', () {
    test('29 February yes; 30 February, 31 April, month 13, day 0 no', () {
      expect(isBirthday(2, 29), isTrue);
      expect(isBirthday(12, 31), isTrue);
      expect(isBirthday(2, 30), isFalse);
      expect(isBirthday(4, 31), isFalse);
      expect(isBirthday(13, 1), isFalse);
      expect(isBirthday(1, 0), isFalse);
      expect(
        [for (int m = 1; m <= 12; m++) birthdayDaysIn(m)],
        [
          31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31, //
        ],
      );
    });

    test('"14 marca" — a hard space keeps the day with its month', () {
      expect(birthdayText(3, 14), '14 marca');
      expect(birthdayText(9, 1), '1 września');
      expect(birthdayText(2, 29), '29 lutego');
    });

    test(
      'days to the next birthday: today, tomorrow, after the turn of the year',
      () {
        expect(daysUntilBirthday(12, 17, '2026-12-17'), 0);
        expect(daysUntilBirthday(12, 18, '2026-12-17'), 1);
        expect(daysUntilBirthday(12, 16, '2026-12-17'), 364);
        expect(daysUntilBirthday(1, 1, '2026-12-17'), 15);
        expect(daysUntilBirthday(3, 14, '2026-12-17'), 87);
      },
    );

    test(
      '29 February: to 1 March in a common year, to 29 February in a leap one',
      () {
        expect(daysUntilBirthday(2, 29, '2027-02-27'), 2); // 2027: 1 March
        expect(daysUntilBirthday(2, 29, '2028-02-27'), 2); // 2028: 29 February
        expect(daysUntilBirthday(2, 29, '2028-02-29'), 0);
      },
    );

    test('"dziś", "jutro", "za N dni"', () {
      expect(untilText(0), 'dziś');
      expect(untilText(1), 'jutro');
      expect(untilText(87), 'za\u00a087\u00a0dni');
    });
  });
}
