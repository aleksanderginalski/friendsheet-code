import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/meetings/search.dart';
import 'package:friendsheet/persons/birthday_calendar.dart';

// ISSUE-021: the birthdays the widget lives on (vault 05_DESIGN/widget-urodzin.md). Only made-up people.

PersonBirthday _person(
  int id,
  String first,
  int? month,
  int? day, {
  String last = 'Wymyślna',
  List<String> nicknames = const [],
}) => PersonBirthday(
  person: PersonOption(
    id: id,
    firstName: first,
    lastName: last,
    nicknames: nicknames,
  ),
  month: month,
  day: day,
);

void main() {
  /// "days from today: name, date".
  List<String> near(List<PersonBirthday> people, String today, {int to = 400}) {
    final int t = epochDay(today);
    return [
      for (final BirthdayDay d in birthdayCalendar(people, today))
        if (d.day - t <= to)
          '${d.day - t}: ${d.name}, ${d.date.replaceAll('\u00a0', '_')}',
    ];
  }

  test('days are counted from 1 January 1970, as Android counts them', () {
    expect(epochDay('1970-01-01'), 0);
    expect(epochDay('1970-01-02'), 1);
    expect(epochDay('2026-12-30'), 20817);
  });

  test(
    'every birthday from ten days back to three years ahead, by the day',
    () {
      final List<BirthdayDay> days = birthdayCalendar([
        _person(1, 'Testyna', 1, 2),
        _person(2, 'Figlina', 12, 30),
        _person(3, 'Bajdusz', null, null),
        _person(4, 'Zmyślimir', 12, 19),
      ], '2026-12-30');
      final int t = epochDay('2026-12-30');
      expect(
        [for (final BirthdayDay d in days) (d.person.id, d.day - t)],
        [
          // 19 December 2026 is eleven days back, so its next is the first one.
          (2, 0),
          (1, 3),
          (4, 354),
          (2, 365),
          (1, 368),
          (4, 720),
          (2, 731),
          (1, 734),
          (4, 1085),
          (2, 1096),
        ],
      );
    },
  );

  test('the turn of the year: yesterday and tomorrow are in two years', () {
    final List<PersonBirthday> people = [
      _person(1, 'Testyna', 12, 31),
      _person(2, 'Figlina', 1, 2),
    ];
    expect(near(people, '2027-01-01', to: 7), [
      '-1: Testyna Wymyślna, 31_grudnia',
      '1: Figlina Wymyślna, 2_stycznia',
    ]);
  });

  test('29 February: its day in a leap year, 1 March in a common one', () {
    final List<PersonBirthday> people = [_person(1, 'Testyna', 2, 29)];
    expect(near(people, '2028-02-28', to: 7), [
      '1: Testyna Wymyślna, 29_lutego',
    ]);
    expect(near(people, '2027-02-28', to: 7), [
      '1: Testyna Wymyślna, 1_marca (z_29_lutego)',
    ]);
  });

  test('on one day in the order of the list of people', () {
    expect(
      near(
        [
          _person(1, 'Żartomir', 1, 5),
          _person(2, 'Łatomir', 1, 5),
          _person(3, 'Lipomir', 1, 5),
        ],
        '2027-01-05',
        to: 0,
      ),
      [
        '0: Lipomir Wymyślna, 5_stycznia',
        '0: Łatomir Wymyślna, 5_stycznia',
        '0: Żartomir Wymyślna, 5_stycznia',
      ],
    );
  });

  test('a nickname only where someone has the same first and last name', () {
    expect(
      near(
        [
          _person(1, 'Testyna', 1, 5, nicknames: ['Tyśka', 'Tynia']),
          _person(2, 'testyna', null, null, nicknames: ['Druga']),
          _person(3, 'Figlina', 1, 6, nicknames: ['Figa']),
        ],
        '2027-01-05',
        to: 7,
      ),
      [
        '0: Testyna Wymyślna (Tyśka), 5_stycznia',
        '1: Figlina Wymyślna, 6_stycznia',
      ],
    );
  });

  test('nobody with a birthday: an empty calendar', () {
    expect(
      birthdayCalendar([_person(1, 'Testyna', null, null)], '2026-12-30'),
      isEmpty,
    );
  });
}
