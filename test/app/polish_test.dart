import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/polish.dart';

// ISSUE-010: the Polish forms of the list and the meeting's screen — the month header (lista-spotkan.md #5), the
// weekday and the distance in time (spotkanie.md #P3, P-b). Hard spaces keep a number with its word.

const String nb = ' ';

void main() {
  test('month headers in the nominative, capitalised', () {
    expect(monthTitle('2026-12'), 'Grudzień 2026');
    expect(monthTitle('2009-06'), 'Czerwiec 2009');
    expect(monthTitle('2011-02'), 'Luty 2011');
  });

  test('the weekday of a day', () {
    expect(weekday('2026-12-16'), 'środa');
    expect(weekday('2009-06-12'), 'piątek');
    expect(weekday('2027-04-17'), 'sobota');
    expect(weekday('2026-12-13'), 'niedziela');
  });

  group('distance in time', () {
    const String today = '2026-12-16';
    test('today, yesterday, tomorrow', () {
      expect(distanceInTime('2026-12-16', today), 'dziś');
      expect(distanceInTime('2026-12-15', today), 'wczoraj');
      expect(distanceInTime('2026-12-17', today), 'jutro');
    });
    test('days up to 30', () {
      expect(distanceInTime('2026-12-14', today), '2${nb}dni temu');
      expect(distanceInTime('2026-11-16', today), '30${nb}dni temu');
      expect(distanceInTime('2026-12-24', today), 'za${nb}8${nb}dni');
    });
    test('months up to 11, with Polish forms', () {
      expect(distanceInTime('2026-11-03', today), 'miesiąc temu');
      expect(distanceInTime('2026-09-16', today), '3${nb}miesiące temu');
      expect(distanceInTime('2026-07-16', today), '5${nb}miesięcy temu');
      expect(distanceInTime('2027-04-17', today), 'za${nb}4${nb}miesiące');
    });
    test('years, with Polish forms', () {
      expect(distanceInTime('2025-12-16', today), 'rok temu');
      expect(distanceInTime('2024-12-01', today), '2${nb}lata temu');
      expect(distanceInTime('2020-06-26', today), '6${nb}lat temu');
      expect(distanceInTime('2009-06-12', today), '17${nb}lat temu');
      expect(distanceInTime('2004-12-16', today), '22${nb}lata temu');
      expect(distanceInTime('2014-12-16', today), '12${nb}lat temu');
      expect(distanceInTime('2027-12-17', today), 'za${nb}rok');
    });
  });
}
