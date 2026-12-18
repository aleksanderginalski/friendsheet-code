// Suggestions of the "Nowe spotkanie" screen (vault 05_DESIGN/nowe-spotkanie.md → Search rules) — pure functions over
// what suggestions.dart read once when the screen opened. The journal holds about 160 people and 70 activities, so the
// search runs in memory, never a query per letter.
//
// From the first version (its person_search_helper.dart and add_meeting_provider.dart): a fragment anywhere in the
// first name, last name, "first last" or a nickname; case does not matter; spaces at the ends are cut; an empty query
// suggests nothing; whoever is chosen is not suggested again. New here (decision N3): Polish letters fold ("l" finds
// "ł"), several words each match the start of a word, and the order is "starts a word" → "inside a word", then the
// most recently seen first.

/// [text] in lower case with the Polish diacritics folded: "Łżyna" → "lzyna".
String foldPolish(String text) {
  final StringBuffer out = StringBuffer();
  for (final int rune in text.toLowerCase().runes) {
    final String c = String.fromCharCode(rune);
    out.write(_folds[c] ?? c);
  }
  return out.toString();
}

const Map<String, String> _folds = {
  'ą': 'a',
  'ć': 'c',
  'ę': 'e',
  'ł': 'l',
  'ń': 'n',
  'ó': 'o',
  'ś': 's',
  'ź': 'z',
  'ż': 'z',
};

/// The folded words of [text], split on spaces and hyphens ("Testowa-Przykładowska" is two words).
List<String> foldedWords(String text) => foldPolish(
  text,
).split(RegExp(r'[\s\-]+')).where((w) => w.isNotEmpty).toList();

/// A person as the add screen knows it. [id] is negative for a person typed on this screen and not saved yet.
class PersonOption {
  const PersonOption({
    required this.id,
    required this.firstName,
    this.lastName,
    this.nicknames = const [],
    this.lastSeenDay,
  });

  final int id;
  final String firstName;
  final String? lastName;
  final List<String> nicknames;

  /// `YYYY-MM-DD` of the latest meeting with this person, up to today; null when never seen.
  final String? lastSeenDay;

  bool get isNew => id < 0;

  String get fullName {
    final String? last = lastName;
    return last == null || last.isEmpty ? firstName : '$firstName $last';
  }
}

/// A pair: two people (ADR-003) and the latest day both were at one meeting.
class PairOption {
  const PairOption({
    required this.id,
    required this.personAId,
    required this.personBId,
    this.lastTogetherDay,
  });

  final int id;
  final int personAId;
  final int personBId;
  final String? lastTogetherDay;

  List<int> get personIds => [personAId, personBId];
}

/// A group with its people in their order and the latest day at least two of them were at one meeting.
class GroupOption {
  const GroupOption({
    required this.id,
    required this.name,
    required this.memberIds,
    this.lastSeenDay,
    this.icon,
  });

  final int id;
  final String name;
  final List<int> memberIds;
  final String? lastSeenDay;

  /// The group's icon key (ISSUE-014); none — the group icon.
  final String? icon;
}

/// An activity that can be chosen at a meeting. [id] is negative for one typed on this screen and not saved yet.
class ActivityOption {
  const ActivityOption({
    required this.id,
    required this.name,
    this.parentId,
    this.parentName,
    this.icon,
    this.recentCount = 0,
  });

  final int id;
  final String name;
  final int? parentId;
  final String? parentName;

  /// The icon key (ISSUE-014, activity_keys.dart); null for one typed here — it gets "inna".
  final String? icon;

  /// Meetings in the last 365 days that hold this activity (the stored links — a parent is stored with each child).
  final int recentCount;

  bool get isNew => id < 0;
}

/// A suggested person and, when only a nickname matched, that nickname (shown next to the name).
class PersonMatch {
  const PersonMatch(this.person, {this.viaNickname});

  final PersonOption person;
  final String? viaNickname;
}

/// People matching [query], best first, at most [limit]; [chosen] are left out.
List<PersonMatch> searchPersons(
  List<PersonOption> people,
  String query,
  Set<int> chosen, {
  int limit = 5,
}) {
  final List<String> words = foldedWords(query);
  if (words.isEmpty) return const [];
  final String whole = foldPolish(query.trim());
  final List<(PersonMatch, int)> found = [];
  for (final PersonOption p in people) {
    if (chosen.contains(p.id)) continue;
    final List<String> own = foldedWords(p.fullName);
    final List<List<String>> nicks = [
      for (final n in p.nicknames) foldedWords(n),
    ];
    bool startsOwn(String w) => own.any((x) => x.startsWith(w));
    bool startsNick(String w) =>
        nicks.any((n) => n.any((x) => x.startsWith(w)));
    int tier;
    String? via;
    if (words.every((w) => startsOwn(w) || startsNick(w))) {
      tier = 0;
      if (!words.every(startsOwn)) {
        via = _nicknameWhere(
          p,
          (n) => words.any((w) => n.any((x) => x.startsWith(w))),
        );
      }
    } else if (foldPolish(p.fullName).contains(whole)) {
      tier = 1;
    } else {
      via = _nicknameWhere(p, (n) => foldPolish(n.join(' ')).contains(whole));
      if (via == null) continue;
      tier = 1;
    }
    found.add((PersonMatch(p, viaNickname: via), tier));
  }
  found.sort((a, b) {
    final int byTier = a.$2.compareTo(b.$2);
    if (byTier != 0) return byTier;
    final int bySeen = _laterFirst(
      a.$1.person.lastSeenDay,
      b.$1.person.lastSeenDay,
    );
    if (bySeen != 0) return bySeen;
    return foldPolish(
      a.$1.person.fullName,
    ).compareTo(foldPolish(b.$1.person.fullName));
  });
  return [for (final f in found.take(limit)) f.$1];
}

String? _nicknameWhere(PersonOption p, bool Function(List<String> words) test) {
  for (final String n in p.nicknames) {
    if (test(foldedWords(n))) return n;
  }
  return null;
}

/// Groups whose name matches [query], at most [limit]; a group whose people are all [chosen] is left out.
List<GroupOption> searchGroups(
  List<GroupOption> groups,
  String query,
  Set<int> chosen, {
  int limit = 2,
}) {
  final List<String> words = foldedWords(query);
  if (words.isEmpty) return const [];
  final String whole = foldPolish(query.trim());
  return groups
      .where((g) => !g.memberIds.every(chosen.contains))
      .where((g) {
        final List<String> own = foldedWords(g.name);
        return words.every((w) => own.any((x) => x.startsWith(w))) ||
            foldPolish(g.name).contains(whole);
      })
      .take(limit)
      .toList();
}

/// Activities matching [query], best first, at most [limit]; [chosen] are left out. Order: the query starts a word,
/// then stands inside one; in each, the most frequent in the last 365 days first.
List<ActivityOption> searchActivities(
  List<ActivityOption> activities,
  String query,
  Set<int> chosen, {
  int limit = 6,
}) {
  final List<String> words = foldedWords(query);
  if (words.isEmpty) return const [];
  final String whole = foldPolish(query.trim());
  final List<(ActivityOption, int)> found = [];
  for (final ActivityOption a in activities) {
    if (chosen.contains(a.id)) continue;
    final List<String> own = foldedWords(a.name);
    if (words.every((w) => own.any((x) => x.startsWith(w)))) {
      found.add((a, 0));
    } else if (foldPolish(a.name).contains(whole)) {
      found.add((a, 1));
    }
  }
  found.sort((a, b) {
    final int byTier = a.$2.compareTo(b.$2);
    if (byTier != 0) return byTier;
    final int byCount = b.$1.recentCount.compareTo(a.$1.recentCount);
    if (byCount != 0) return byCount;
    return foldPolish(a.$1.name).compareTo(foldPolish(b.$1.name));
  });
  return [for (final f in found.take(limit)) f.$1];
}

/// The activity named exactly [name] — case and Polish letters aside — or null. A new activity may not repeat one.
ActivityOption? activityNamed(List<ActivityOption> activities, String name) {
  final String key = foldPolish(name.trim());
  for (final ActivityOption a in activities) {
    if (foldPolish(a.name.trim()) == key) return a;
  }
  return null;
}

/// The person with the same first and last name — case and Polish letters aside — or null. A new person with the
/// same name needs a nickname (the first version's rule).
PersonOption? personNamed(
  List<PersonOption> people,
  String firstName,
  String? lastName,
) {
  final String key = personNameKey(firstName, lastName);
  for (final PersonOption p in people) {
    if (personNameKey(p.firstName, p.lastName) == key) return p;
  }
  return null;
}

/// The first and last name as the twin rule compares them: case and Polish letters aside, spaces at the ends cut.
String personNameKey(String first, String? last) =>
    '${foldPolish(first.trim())}|${foldPolish((last ?? '').trim())}';

/// "Ostatnio widziani": up to [limit] people from the latest meetings, [chosen] left out.
List<PersonOption> recentPersons(
  List<PersonOption> people,
  Set<int> chosen, {
  int limit = 8,
}) {
  final List<PersonOption> seen = people
      .where((p) => p.lastSeenDay != null && !chosen.contains(p.id))
      .toList();
  seen.sort((a, b) {
    final int bySeen = _laterFirst(a.lastSeenDay, b.lastSeenDay);
    return bySeen != 0
        ? bySeen
        : foldPolish(a.fullName).compareTo(foldPolish(b.fullName));
  });
  return seen.take(limit).toList();
}

/// One shortcut under "Pary i grupy".
sealed class PeopleShortcut {
  const PeopleShortcut();

  String? get lastDay;
  List<int> get personIds;
}

class PairShortcut extends PeopleShortcut {
  const PairShortcut(this.pair);

  final PairOption pair;

  @override
  String? get lastDay => pair.lastTogetherDay;

  @override
  List<int> get personIds => pair.personIds;
}

class GroupShortcut extends PeopleShortcut {
  const GroupShortcut(this.group);

  final GroupOption group;

  @override
  String? get lastDay => group.lastSeenDay;

  @override
  List<int> get personIds => group.memberIds;
}

/// "Pary i grupy": up to [limit], by the latest meeting with at least two of their people; one whose people are all
/// [chosen] is left out. Never-seen pairs and groups come last, pairs before groups.
List<PeopleShortcut> pairsAndGroups(
  List<PairOption> pairs,
  List<GroupOption> groups,
  Set<int> chosen, {
  int limit = 6,
}) {
  final List<PeopleShortcut> all = [
    for (final p in pairs) PairShortcut(p),
    for (final g in groups) GroupShortcut(g),
  ].where((s) => !s.personIds.every(chosen.contains)).toList();
  // A stable sort keeps pairs before groups among equals.
  final List<(int, PeopleShortcut)> indexed = [
    for (int i = 0; i < all.length; i++) (i, all[i]),
  ];
  indexed.sort((a, b) {
    final int bySeen = _laterFirst(a.$2.lastDay, b.$2.lastDay);
    return bySeen != 0 ? bySeen : a.$1.compareTo(b.$1);
  });
  return [for (final s in indexed.take(limit)) s.$2];
}

/// "Częste": up to [limit] activities most frequent in the last 365 days, [chosen] and never-used ones left out.
List<ActivityOption> frequentActivities(
  List<ActivityOption> activities,
  Set<int> chosen, {
  int limit = 6,
}) {
  final List<ActivityOption> used = activities
      .where((a) => a.recentCount > 0 && !chosen.contains(a.id))
      .toList();
  used.sort((a, b) {
    final int byCount = b.recentCount.compareTo(a.recentCount);
    return byCount != 0
        ? byCount
        : foldPolish(a.name).compareTo(foldPolish(b.name));
  });
  return used.take(limit).toList();
}

/// The name on a tile — the first label no one else in the journal has (ui review 2026-12-16: a tile adds a person with
/// one tap, so two tiles must never read the same): the first name → "Testyna W." → "Testyna Wymyślińska" →
/// "Testyna · Testa" (a nickname) → the full name. It always starts with the first name, so the initial on the disc
/// fits. Twins of first and last name without a nickname stay alike — the suggestion row tells them apart
/// ([personHint]). The screen reader always gets the full name.
String shortName(PersonOption person, List<PersonOption> everyone) {
  for (final String? Function(PersonOption) level in _labelLevels) {
    final String? mine = level(person);
    if (mine == null) continue;
    final String key = foldPolish(mine);
    final bool taken = everyone.any((o) {
      if (o.id == person.id) return false;
      final String? theirs = level(o);
      return theirs != null && foldPolish(theirs) == key;
    });
    if (!taken) return mine;
  }
  return person.fullName;
}

final List<String? Function(PersonOption)> _labelLevels = [
  (p) => p.firstName.trim(),
  (p) => _hasLast(p) ? '${p.firstName.trim()} ${p.lastName!.trim()[0]}.' : null,
  (p) => _hasLast(p) ? '${p.firstName.trim()} ${p.lastName!.trim()}' : null,
  (p) => p.nicknames.isEmpty
      ? null
      : '${p.firstName.trim()} · ${p.nicknames.first}',
];

bool _hasLast(PersonOption p) => (p.lastName ?? '').trim().isNotEmpty;

/// What tells a person apart in a suggestion or a sentence: the first nickname, else the latest meeting, else that
/// there was none yet (ui review 2026-12-16: twins without a nickname looked the same).
String personHint(PersonOption person) => person.nicknames.isNotEmpty
    ? 'ksywka: ${person.nicknames.first}'
    : person.lastSeenDay != null
    ? 'ostatnio ${person.lastSeenDay}'
    : 'jeszcze bez spotkań';

/// Whether another person has exactly this first and last name — the suggestion then shows a nickname.
bool hasNameTwin(PersonOption person, List<PersonOption> everyone) {
  final String key = personNameKey(person.firstName, person.lastName);
  return everyone.any(
    (o) => o.id != person.id && personNameKey(o.firstName, o.lastName) == key,
  );
}

/// Later days first; a null day (never) last.
int _laterFirst(String? a, String? b) {
  if (a == b) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return b.compareTo(a);
}
