/// Polish forms for counts on the screens (ISSUE-009): 1 spotkanie, 2–4 spotkania, 5 spotkań — and 22 spotkania, but
/// 12 spotkań (the teens take the "many" form).
String plural(int n, String one, String few, String many) {
  if (n == 1) return one;
  final int tens = n % 100, units = n % 10;
  if (units >= 2 && units <= 4 && (tens < 12 || tens > 14)) return few;
  return many;
}

const List<String> _months = [
  'Styczeń',
  'Luty',
  'Marzec',
  'Kwiecień',
  'Maj',
  'Czerwiec',
  'Lipiec',
  'Sierpień',
  'Wrzesień',
  'Październik',
  'Listopad',
  'Grudzień',
];

const List<String> _weekdays = [
  'poniedziałek',
  'wtorek',
  'środa',
  'czwartek',
  'piątek',
  'sobota',
  'niedziela',
];

/// The month header of the list (lista-spotkan.md #5): `2026-12` → "Grudzień 2026".
String monthTitle(String yearMonth) {
  final int month = int.parse(yearMonth.substring(5, 7));
  return '${_months[month - 1]} ${yearMonth.substring(0, 4)}';
}

/// The day of the week of a `YYYY-MM-DD` day: "piątek".
String weekday(String day) => _weekdays[_date(day).weekday - 1];

/// How far [day] is from [today] (both `YYYY-MM-DD`), as the meeting's screen says it (spotkanie.md #P3, P-b):
/// "dziś", "wczoraj", "5 dni temu" (up to 30), "3 miesiące temu" (up to 11), "rok temu", "11 lat temu"; ahead —
/// "jutro", "za 5 dni", "za 4 miesiące", "za rok". A hard space keeps the number with its word.
String distanceInTime(String day, String today) {
  final DateTime d = _date(day), t = _date(today);
  final int days = t.difference(d).inDays;
  if (days == 0) return 'dziś';
  if (days == 1) return 'wczoraj';
  if (days == -1) return 'jutro';
  final bool ahead = days < 0;
  final int n = days.abs();
  String span;
  if (n <= 30) {
    span = '$n dni';
  } else {
    final (DateTime from, DateTime to) = ahead ? (t, d) : (d, t);
    int months =
        (to.year - from.year) * 12 +
        to.month -
        from.month -
        (to.day < from.day ? 1 : 0);
    if (months < 1) months = 1;
    if (months < 12) {
      span = months == 1
          ? 'miesiąc'
          : '$months ${plural(months, 'miesiąc', 'miesiące', 'miesięcy')}';
    } else {
      final int years = months ~/ 12;
      span = years == 1
          ? 'rok'
          : '$years ${plural(years, 'rok', 'lata', 'lat')}';
    }
  }
  return ahead ? 'za\u00a0$span' : '$span temu';
}

DateTime _date(String day) => DateTime.utc(
  int.parse(day.substring(0, 4)),
  int.parse(day.substring(5, 7)),
  int.parse(day.substring(8, 10)),
);

/// [n] with a hard space between thousands from five digits on ("9999", "10 000") — the Polish norm leaves four-digit
/// numbers whole. The hard space keeps the number on one line.
String groupedNumber(int n) {
  final String digits = n.abs().toString();
  if (digits.length < 5) return n.toString();
  final StringBuffer out = StringBuffer(n < 0 ? '-' : '');
  for (int i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(' ');
    out.write(digits[i]);
  }
  return out.toString();
}

/// Who was at a meeting, in one line (lista-spotkan.md #6, spotkanie.md #P11): the first three [labels] and "+N" for
/// the rest — "Testyna W., Przykładek, Zmyślek +2"; nobody — "bez osób".
String whoLine(List<String> labels) => labels.isEmpty
    ? 'bez osób'
    : labels.take(3).join(', ') +
          (labels.length > 3 ? ' +${labels.length - 3}' : '');
