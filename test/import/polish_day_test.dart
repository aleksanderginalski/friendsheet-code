import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/import/polish_day.dart';

// ADR-002: the meeting's day is its day in the Polish calendar, worked out by the EU rule (CEST from the last Sunday of
// March, 01:00 UTC, to the last Sunday of October, 01:00 UTC), never by the device's time zone. The real copy was
// checked against this computer's calendar by tool/import_check.dart; these tests pin the rule itself.
void main() {
  test(
    'Polish midnight in winter (23:00 UTC) and in summer (22:00 UTC) is the next day',
    () {
      expect(polishCalendarDay(DateTime.utc(2026, 1, 14, 23)), '2026-01-15');
      expect(
        polishCalendarDay(DateTime.utc(2026, 1, 14, 22, 59, 59, 999, 999)),
        '2026-01-14',
      );
      expect(polishCalendarDay(DateTime.utc(2026, 7, 1, 22)), '2026-07-02');
      expect(
        polishCalendarDay(DateTime.utc(2026, 7, 1, 21, 59, 59, 999, 999)),
        '2026-07-01',
      );
    },
  );

  test(
    'midnight UTC — the first migration\'s spreadsheet — stays the same day',
    () {
      expect(polishCalendarDay(DateTime.utc(2006, 3, 21)), '2006-03-21');
      expect(polishCalendarDay(DateTime.utc(2026, 8, 31)), '2026-08-31');
    },
  );

  // Day-changing instants sit at 22:00–23:00 UTC, so each switch is probed there: 22:30 UTC is 23:30 in winter time and
  // 00:30 of the next day in summer time.
  const Map<int, (int, int)> switches = {
    // year: (day in March, day in October) — the last Sundays, from the EU's published dates
    2006: (26, 29),
    2020: (29, 25),
    2021: (28, 31),
    2022: (27, 30),
    2023: (26, 29),
    2024: (31, 27),
    2025: (30, 26),
    2026: (29, 25),
    2027: (28, 31),
  };
  switches.forEach((year, days) {
    final (int march, int october) = days;
    test('summer time $year: from $year-03-$march to $year-10-$october', () {
      String at2230(int month, int day) =>
          polishCalendarDay(DateTime.utc(year, month, day, 22, 30));
      String d(int month, int day) {
        // Through DateTime, so 31 March + 1 is 1 April.
        final DateTime date = DateTime.utc(year, month, day);
        return '$year-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      }

      // The Saturday before: still winter time.
      expect(at2230(3, march - 1), d(3, march - 1));
      // The Sunday it begins: summer time, so past midnight.
      expect(at2230(3, march), d(3, march + 1));
      // The Saturday before it ends: still summer time.
      expect(at2230(10, october - 1), d(10, october));
      // The Sunday it ends: winter time again.
      expect(at2230(10, october), d(10, october));
    });
  });

  test('a local DateTime gives the same day as its UTC instant', () {
    final DateTime utc = DateTime.utc(2026, 1, 14, 23, 30);
    expect(polishCalendarDay(utc.toLocal()), polishCalendarDay(utc));
  });

  test('before 1996 the rule is unknown: refused, not guessed', () {
    expect(isPolishDayKnown(DateTime.utc(1995, 12, 31, 12)), isFalse);
    expect(isPolishDayKnown(DateTime.utc(1996)), isTrue);
    expect(() => polishCalendarDay(DateTime.utc(1990, 6, 1)), throwsRangeError);
  });

  test('every day of 2006–2027 at noon UTC is the same calendar day', () {
    for (
      DateTime d = DateTime.utc(2006, 1, 1, 12);
      d.year < 2028;
      d = d.add(const Duration(days: 1))
    ) {
      final String expected =
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      expect(polishCalendarDay(d), expected);
    }
  });
}
