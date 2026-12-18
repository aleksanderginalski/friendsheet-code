// Rules of topics to talk about (ISSUE-015; vault 05_DESIGN/osoba.md #R17–#R19, ADR-004). No Flutter here — the gate
// script on the PC uses it too (tool/topic_check.dart).
//
// A topic belongs to one person. A pair's topic is two copies, one with each of them, as in the first version and as
// the import brought them (ADR-004): the copy is the partner's topic with the same text — trimmed, case aside, the old
// rule (`catch_up_topic_repository.dart`: `text.trim().toLowerCase()`, Polish letters NOT folded).
//
// "Kiedy wrócić" (`topics.context_label`) is kept in the first version's format — "July 2026": the English month and
// the year, set only together (D4 = K-a). One format for the imported topics and the new ones; on the screens always
// in Polish (osoba.md T-c).

/// How two topics are matched as copies of one another: the text trimmed, in lower case (the first version's rule).
String topicKey(String text) => text.trim().toLowerCase();

const List<String> _english = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// "w lipcu" — the month in the locative, with a hard space after the one-letter "w" (style.md → Tone 4).
const List<String> _inMonth = [
  'w styczniu',
  'w lutym',
  'w marcu',
  'w kwietniu',
  'w maju',
  'w czerwcu',
  'w lipcu',
  'w sierpniu',
  'we wrześniu',
  'w październiku',
  'w listopadzie',
  'w grudniu',
];

/// "Kiedy wrócić" as a month (1–12) and a year.
typedef When = ({int month, int year});

final RegExp _label = RegExp(r'^([A-Z][a-z]+) (\d{4})$');

/// The month and year of a label in the first version's format ("July 2026"); anything else — null.
When? parseWhen(String? label) {
  if (label == null) return null;
  final RegExpMatch? m = _label.firstMatch(label);
  if (m == null) return null;
  final int month = _english.indexOf(m.group(1)!) + 1;
  if (month == 0) return null;
  return (month: month, year: int.parse(m.group(2)!));
}

/// The stored label of [when] — "July 2026".
String whenLabel(When when) {
  RangeError.checkValueInInterval(when.month, 1, 12, 'month');
  return '${_english[when.month - 1]} ${when.year}';
}

/// The label as the screens show it: "w lipcu 2026"; a label outside the old format as it is stored; none — null.
String? whenPolish(String? label) {
  final When? when = parseWhen(label);
  if (when == null) return label;
  return '${_inMonth[when.month - 1]} ${when.year}';
}

/// The year a month picked without a year gets (osoba.md T-f): the nearest in which that month has not passed yet —
/// this month is this year.
int nearestYear(int month, DateTime today) =>
    month >= today.month ? today.year : today.year + 1;
