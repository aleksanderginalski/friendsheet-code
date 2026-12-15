// The day of a meeting in the Polish calendar, worked out from the first version's instant (ADR-002, D1 of ISSUE-003).
//
// Never through the device's time zone: the emulator runs in UTC and the author's phone in Poland, and 83 meetings of
// the copy from 2026-12-14 fall on another day in UTC. The rule is the EU one, which Poland follows: Central European
// Summer Time (UTC+2) from the last Sunday of March, 01:00 UTC, to the last Sunday of October, 01:00 UTC; Central
// European Time (UTC+1) otherwise. The end in October holds from 1996; the oldest meeting is from 2006.

/// The first year the rule above describes.
const int polishDayFirstYear = 1996;

/// Whether [polishCalendarDay] knows the Polish day of [instant].
bool isPolishDayKnown(DateTime instant) =>
    instant.toUtc().year >= polishDayFirstYear;

/// `YYYY-MM-DD` of [instant] in the Polish calendar. Throws [RangeError] for an instant before 1996 — see
/// [isPolishDayKnown].
String polishCalendarDay(DateTime instant) {
  final DateTime utc = instant.toUtc();
  if (!isPolishDayKnown(utc)) {
    throw RangeError(
      'No Polish day rule before $polishDayFirstYear: ${utc.year}',
    );
  }
  final DateTime summerStart = _lastSundayAt0100Utc(utc.year, DateTime.march);
  final DateTime summerEnd = _lastSundayAt0100Utc(utc.year, DateTime.october);
  final bool summer = !utc.isBefore(summerStart) && utc.isBefore(summerEnd);
  final DateTime wall = utc.add(Duration(hours: summer ? 2 : 1));
  return '${_digits(wall.year, 4)}-${_digits(wall.month, 2)}-${_digits(wall.day, 2)}';
}

DateTime _lastSundayAt0100Utc(int year, int month) {
  final DateTime lastDay = DateTime.utc(year, month + 1, 0);
  // weekday: Monday 1 … Sunday 7, so `% 7` is the number of days back to Sunday.
  return DateTime.utc(year, month, lastDay.day - lastDay.weekday % 7, 1);
}

String _digits(int value, int width) => value.toString().padLeft(width, '0');
