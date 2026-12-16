/// Polish forms for counts on the screens (ISSUE-009): 1 spotkanie, 2–4 spotkania, 5 spotkań — and 22 spotkania, but
/// 12 spotkań (the teens take the "many" form).
String plural(int n, String one, String few, String many) {
  if (n == 1) return one;
  final int tens = n % 100, units = n % 10;
  if (units >= 2 && units <= 4 && (tens < 12 || tens > 14)) return few;
  return many;
}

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
