import '../meetings/search.dart';

// The rules of the people's screens (ISSUE-012; vault 05_DESIGN/lista-osob.md and osoba.md) — pure functions, without
// Flutter, so the PC tools use them too (tool/person_check.dart).
//
// From the first version (its persons_list_provider.dart, person_sort.dart, person_detail_screen.dart): the list in
// alphabetical order of the full name; a person with the first and last name of another needs a nickname; a birthday is
// a month and a day, never a year, February with 29 days. New here: the order of the Polish alphabet ("Ł" after "L",
// not "lz" as the first version mapped it), the twins without a nickname found and shown (lista-osob.md #LO3), the days
// until the birthday (osoba.md R-a).

/// The order key of [text] in the Polish alphabet, case aside: every character is followed by "0", and a letter with a
/// diacritic is its base letter followed by "1" ("ż" by "2") — so "a" < "ą" < "b", "l" < "ł" < "m" and "z" < "ź" < "ż".
String polishSortKey(String text) {
  final StringBuffer out = StringBuffer();
  for (final int rune in text.toLowerCase().runes) {
    final String c = String.fromCharCode(rune);
    out.write(_diacritics[c] ?? '${c}0');
  }
  return out.toString();
}

const Map<String, String> _diacritics = {
  'ą': 'a1',
  'ć': 'c1',
  'ę': 'e1',
  'ł': 'l1',
  'ń': 'n1',
  'ó': 'o1',
  'ś': 's1',
  'ź': 'z1',
  // The Polish alphabet ends z, ź, ż.
  'ż': 'z2',
};

final RegExp _letter = RegExp(r'\p{L}', unicode: true);

/// The letter header a person stands under (lista-osob.md #LO5): the first letter of the first name in capitals —
/// "Ł" is its own — or "#" when the name does not start with a letter.
String letterOf(PersonOption person) {
  final String first = person.firstName.trim();
  if (first.isEmpty) return '#';
  final String c = String.fromCharCode(first.runes.first);
  return _letter.hasMatch(c) ? c.toUpperCase() : '#';
}

/// Alphabetical order of the people's list (LO-c): by the full name in the Polish alphabet; names not starting with a
/// letter last ("#"); equal names by id, so the order never jumps.
int comparePeople(PersonOption a, PersonOption b) {
  final bool aLetter = letterOf(a) != '#', bLetter = letterOf(b) != '#';
  if (aLetter != bLetter) return aLetter ? -1 : 1;
  final int byName = polishSortKey(
    a.fullName.trim(),
  ).compareTo(polishSortKey(b.fullName.trim()));
  return byName != 0 ? byName : a.id.compareTo(b.id);
}

/// [people] in the list's order.
List<PersonOption> alphabetical(Iterable<PersonOption> people) =>
    people.toList()..sort(comparePeople);

/// The people matching [query] by the rules of "Nowe spotkanie" (nowe-spotkanie.md → Search rules 1–3: first name, last
/// name, "first last", each nickname; a fragment; case and Polish letters aside) — every one of them, in alphabetical
/// order (LO-c), with the nickname that matched.
List<PersonMatch> findPeople(List<PersonOption> people, String query) {
  // A copy: with no word in the query ("-") the search hands back a constant empty list (qa, ISSUE-012).
  final List<PersonMatch> found = [
    ...searchPersons(people, query, const {}, limit: people.length),
  ];
  return found..sort((a, b) => comparePeople(a.person, b.person));
}

/// The first version's rule (data-model.md → Rules): a person with the first and last name of someone in [others] —
/// case and Polish letters aside — needs a nickname. Whether that is missing.
bool nicknameNeeded(
  List<PersonOption> others,
  String firstName,
  String? lastName,
  String? nickname,
) =>
    personNamed(others, firstName, lastName) != null &&
    (nickname ?? '').trim().isEmpty;

/// The people without a nickname who share their first and last name with another one without a nickname — on the
/// tiles of "Nowe spotkanie" they look the same (lista-osob.md #LO3, osoba.md R3). By the name they share, each group in
/// the list's order.
List<List<PersonOption>> twinsWithoutNickname(List<PersonOption> people) {
  final Map<String, List<PersonOption>> byName = {};
  for (final PersonOption p in people) {
    if (p.nicknames.isNotEmpty) continue;
    byName.putIfAbsent(personNameKey(p.firstName, p.lastName), () => []).add(p);
  }
  return [
    for (final List<PersonOption> group in byName.values)
      if (group.length > 1) alphabetical(group),
  ]..sort((a, b) => comparePeople(a.first, b.first));
}

/// The months in the genitive, as a birthday says them: "14 marca".
const List<String> monthsGenitive = [
  'stycznia',
  'lutego',
  'marca',
  'kwietnia',
  'maja',
  'czerwca',
  'lipca',
  'sierpnia',
  'września',
  'października',
  'listopada',
  'grudnia',
];

/// The months as the birthday's sheet names them on its tiles (osoba.md #R11) and, in full, for the screen reader.
const List<String> monthsShort = [
  'sty',
  'lut',
  'mar',
  'kwi',
  'maj',
  'cze',
  'lip',
  'sie',
  'wrz',
  'paź',
  'lis',
  'gru',
];

const List<String> monthsFull = [
  'styczeń',
  'luty',
  'marzec',
  'kwiecień',
  'maj',
  'czerwiec',
  'lipiec',
  'sierpień',
  'wrzesień',
  'październik',
  'listopad',
  'grudzień',
];

/// The days a birthday may have in [month] — February 29 (data-model.md → `persons`; the first version's picker).
int birthdayDaysIn(int month) =>
    const [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1];

/// Whether [month] and [day] make a birthday: 29 February yes, 31 April no.
bool isBirthday(int month, int day) =>
    month >= 1 && month <= 12 && day >= 1 && day <= birthdayDaysIn(month);

/// "14 marca" — the number kept with its month by a hard space.
String birthdayText(int month, int day) => '$day ${monthsGenitive[month - 1]}';

/// Days from [today] (`YYYY-MM-DD`) to the next birthday on [month]/[day]; 0 = today. 29 February in a year without it
/// counts to 1 March, as the first version did (osoba.md → States; the widget's own day is ISSUE-021).
int daysUntilBirthday(int month, int day, String today) {
  final DateTime t = DateTime.utc(
    int.parse(today.substring(0, 4)),
    int.parse(today.substring(5, 7)),
    int.parse(today.substring(8, 10)),
  );
  // DateTime rolls 29 February of a common year over to 1 March.
  DateTime next = DateTime.utc(t.year, month, day);
  if (next.isBefore(t)) next = DateTime.utc(t.year + 1, month, day);
  return next.difference(t).inDays;
}

/// "dziś", "jutro", "za 87 dni" (osoba.md R5).
String untilText(int days) => switch (days) {
  0 => 'dziś',
  1 => 'jutro',
  _ => 'za\u00a0$days\u00a0dni',
};
