/// Rules of a meeting that SQL does not keep (vault 04_ARCHITECTURE/data-model.md → Rules that are not tables). The
/// import checks a copy against them before it writes (ISSUE-004), the add screen's write path before it saves
/// (ISSUE-009) — one home, so the two cannot drift apart.
library;

/// The meeting weights of the first version (`Meeting.validWeights`).
const List<int> meetingWeights = [1, 2, 3, 5, 8, 13, 21];

/// The weight a new meeting starts with — the first version's default.
const int meetingDefaultWeight = 3;

/// The longest meeting name, counted like the first version (`name.length`, UTF-16 code units).
const int meetingNameMaxLength = 50;

/// `YYYY-MM-DD` of [local] — the calendar day as the phone shows it. A meeting's day is a date, never an instant
/// (ADR-002): it is taken from the local time, not from UTC.
String calendarDay(DateTime local) =>
    '${local.year.toString().padLeft(4, '0')}-'
    '${local.month.toString().padLeft(2, '0')}-'
    '${local.day.toString().padLeft(2, '0')}';

/// Whether [day] is a real `YYYY-MM-DD` date (no 2027-02-30).
bool isCalendarDay(String day) {
  final RegExpMatch? m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(day);
  if (m == null) return false;
  final int y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  final DateTime t = DateTime.utc(y, mo, d);
  return t.year == y && t.month == mo && t.day == d;
}
