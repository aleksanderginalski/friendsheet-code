// The icon keys of activities and groups (ISSUE-014; vault 05_DESIGN/aktywnosci.md → Icons). The first version stored
// a key per activity and group (`activities.icon`, `friend_groups.icon`) and drew a picture for it; this app shows a
// Material icon for the key instead (lib/app/activity_icons.dart) — the meaning of each key taken from the old picture.
// Here are only the keys, their Polish labels for the screen reader and the groups of the icon grid, without Flutter,
// so the PC tools can count the keys of a copy (tool/activity_check.dart).

/// One key: what the database stores and what the screen reader says.
class IconKey {
  const IconKey(this.key, this.label);

  final String key;
  final String label;
}

/// A group of the icon grid (aktywnosci.md #A7); [title] null for the first row ("inna" alone).
class IconKeyGroup {
  const IconKeyGroup(this.title, this.keys);

  final String? title;
  final List<IconKey> keys;
}

/// The key of "inna" — what an activity typed on "Nowe spotkanie" gets, and what an unknown key shows.
const String otherIconKey = 'category';

/// Every key in the order of the grid: "inna" first, then by subject.
const List<IconKeyGroup> iconKeyGroups = [
  IconKeyGroup(null, [IconKey(otherIconKey, 'inna')]),
  IconKeyGroup('Jedzenie i picie', [
    IconKey('coffee', 'kawa'),
    IconKey('meal', 'jedzenie'),
    IconKey('cook', 'gotowanie'),
    IconKey('cake', 'tort'),
    IconKey('drink', 'piwo'),
    IconKey('drink2', 'napój'),
    IconKey('bootles', 'butelki'),
  ]),
  IconKeyGroup('Ruch', [
    IconKey('walk', 'spacer'),
    IconKey('running', 'bieg'),
    IconKey('bicycle', 'rower'),
    IconKey('gym', 'siłownia'),
    IconKey('pool', 'basen'),
    IconKey('ski', 'narty'),
    IconKey('boat', 'łódka'),
    IconKey('sport', 'sport'),
  ]),
  IconKeyGroup('Wyjścia', [
    IconKey('cinema', 'kino'),
    IconKey('party', 'impreza'),
    IconKey('dance', 'taniec'),
    IconKey('sing', 'śpiew'),
    IconKey('guitar', 'muzyka'),
    IconKey('museum', 'muzeum'),
    IconKey('city', 'miasto'),
    IconKey('date', 'randka'),
    IconKey('suit', 'elegancko'),
    IconKey('superhero', 'superbohater'),
  ]),
  IconKeyGroup('Natura', [
    IconKey('forrest', 'las'),
    IconKey('mountain', 'góra'),
    IconKey('mountain2', 'góry'),
    IconKey('fire', 'ognisko'),
    IconKey('fire2', 'kominek'),
    IconKey('plant', 'roślina'),
    IconKey('plant2', 'kwiat'),
    IconKey('sauna', 'sauna'),
  ]),
  IconKeyGroup('Podróże', [
    IconKey('plane', 'samolot'),
    IconKey('map', 'mapa'),
    IconKey('map2', 'zwiedzanie'),
    IconKey('backpack', 'plecak'),
  ]),
  IconKeyGroup('W domu i z bliskimi', [
    IconKey('house', 'dom'),
    IconKey('house2', 'dom z ogrodem'),
    IconKey('family', 'rodzina'),
    IconKey('meeting', 'przy stole'),
    IconKey('rest', 'odpoczynek'),
    IconKey('phone', 'telefon'),
    IconKey('laptop', 'komputer'),
    IconKey('game', 'gra'),
    IconKey('book', 'książka'),
    IconKey('paint', 'malowanie'),
    IconKey('camera', 'aparat'),
    IconKey('ring', 'pierścionek'),
    IconKey('holiday', 'święta'),
    IconKey('money', 'pieniądze'),
  ]),
];

/// Key → its label, for every key of [iconKeyGroups].
final Map<String, String> iconKeyLabels = {
  for (final IconKeyGroup g in iconKeyGroups)
    for (final IconKey k in g.keys) k.key: k.label,
};

/// Whether [key] is one of the keys this app shows an icon for. An unknown or empty key shows "inna".
bool isKnownIconKey(String? key) =>
    key != null && iconKeyLabels.containsKey(key);

/// What the screen reader says for the icon of [key]: an unknown or empty key is "inna".
String iconKeyLabel(String? key) => iconKeyLabels[key] ?? 'inna';
