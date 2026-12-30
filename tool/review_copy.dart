// A made-up journal of several years for looking at the app at a real journal's density (ISSUE-019 and later): forty
// people, pairs, a group that never meets complete, evenings with a number at the end of the name, a year when somebody
// drifts away, meetings with many notes, a planned one, birthdays around the day it is made for.
//
//   dart run tool/write_fake_copy.dart <out.json> --review [--today=2026-12-30]
//
// Every name is invented: surnames only from the stems "Wymyśl-", "Testow-", "Zmyśl-" and "Przykład-", first names that
// nobody has (friendsheet-agents personal-data.md). Notes are ordinary sentences written for this file — no piece of
// anybody's journal. Deterministic: the same day gives the same tree.
import 'dart:convert';

import '../test/support/fake_copy.dart';

/// First and last name; the number of a person is the place on the list, from 1.
const List<(String, String)> reviewPeople = [
  ('Testyna', 'Wymyślińska'), // 1 — a pair with 2, the closest
  ('Zmyślimir', 'Przykładowski'),
  ('Figlina', 'Testowska'), // 3 — a pair with 4
  ('Żartomir', 'Zmyślak'),
  ('Bajdusz', 'Wymyślny'),
  ('Łżyna', 'Przykładowska'), // 6
  ('Rzekomir', 'Testowiak'), // 7 — running
  ('Psotka', 'Zmyślińska'),
  ('Fikcjusz', 'Wymyślak'), // 9 — a pair with 10; coffee after work
  ('Klechda', 'Testowicz'),
  ('Omamir', 'Przykładny'),
  ('Dowcipna', 'Zmyślanka'),
  ('Humorek', 'Wymyślicki'),
  ('Imaginata', 'Testowna'),
  ('Wymyślina', 'Wymyślińska'), // 15 — the family, a pair with 16
  ('Testomir', 'Wymyśliński'),
  ('Przykładka', 'Wymyślińska'),
  ('Zmyślibor', 'Wymyśliński'),
  ('Blagosław', 'Testowski'), // 19 — the training
  ('Chochlina', 'Przykładzka'),
  ('Domysław', 'Zmyślnicki'),
  ('Ściemina', 'Testowianka'), // 22 — walks with the dog
  ('Mitomir', 'Wymyślik'),
  ('Legenda', 'Zmyślewska'), // 24 — old friends, seen less and less
  ('Urojek', 'Przykładek'),
  ('Niebywalina', 'Testowa'),
  ('Koncept', 'Wymyślski'),
  ('Fantazja', 'Zmyślska'),
  ('Hipotek', 'Testowny'),
  ('Ewentualna', 'Przykładna'),
  ('Banialuk', 'Zmyślony'), // 31 — a pair with 32
  ('Facecja', 'Wymyślona'),
  ('Anegdot', 'Testowy'),
  ('Gawęda', 'Przykładowa'),
  ('Kalambur', 'Zmyślnik'),
  ('Opowiastka', 'Testowiczka'),
  ('Rebus', 'Wymyślacz'),
  ('Szarada', 'Zmyślaczka'),
  ('Trafunek', 'Przykładnik'), // 39 and 40 — never at a meeting
  ('Ułuda', 'Testownik'),
];

const Map<int, List<String>> _nicknames = {
  2: ['Zmyślik'],
  4: ['Żarcik', 'Testowiec'],
  9: ['Fikcja'],
  22: ['Ściemka'],
};

const List<(int, int)> _pairs = [(1, 2), (3, 4), (9, 10), (15, 16), (31, 32)];

/// Birthdays as days from the day the copy is made for: today, around it, and just outside of what a widget with a week
/// ahead and two days back shows.
const Map<int, int> _birthdaysFromToday = {
  5: 0,
  12: 1,
  3: 4,
  20: 7,
  28: 8,
  9: -1,
  17: -2,
  30: -3,
  1: 74,
  2: 199,
  7: 131,
  15: 250,
  16: 38,
  22: 305,
};

const List<(String, String, List<int>)> _groups = [
  ('Zmyślona paczka', 'party', [1, 2, 3, 4, 5, 6]),
  ('Wymyślona rodzina', 'family', [15, 16, 17, 18]),
  ('Testowa drużyna', 'sport', [19, 20, 21]),
  // Never complete: "at least N of M" has something to do.
  (
    'Przykładowe biuro',
    'suit',
    [7, 8, 9, 10, 11, 12, 13, 14, 23, 31, 32, 33, 34, 35],
  ),
];

/// Name, icon key, parent (its place on the list, from 1), whether it can be picked.
const List<(String, String, int?, bool)> _activities = [
  ('Planszówki', 'game', null, true), // 1
  ('Jedzenie i picie', 'meal', null, true),
  ('Kawa', 'coffee', 2, true), // 3
  ('Obiad', 'cook', 2, true),
  ('Kolacja', 'meal', 2, true), // 5
  ('Sport', 'sport', null, true),
  ('Bieganie', 'running', 6, true), // 7
  ('Siłownia', 'gym', 6, true),
  ('Rower', 'bicycle', 6, true), // 9
  ('Wyjścia', 'city', null, false),
  ('Kino', 'cinema', 10, true), // 11
  ('Koncert', 'guitar', 10, true),
  ('Spacer', 'walk', null, true), // 13
  ('Wyjazd', 'backpack', null, true),
  ('Góry', 'mountain', 14, true), // 15
  ('Święto', 'cake', null, true),
];

/// A meeting that comes back: how often in each year, who is always there and who sometimes.
class _Habit {
  const _Habit(
    this.name, {
    required this.perYear,
    this.always = const [],
    this.sometimes = const [],
    this.some = (0, 0),
    required this.activities,
    required this.weight,
    this.from = (1, 8),
    this.to = (12, 22),
    this.numbered = '',
    this.noteEvery = 4,
  });

  final String name;

  /// Year → how many; a year later than the last one has as many as the last.
  final Map<int, int> perYear;
  final List<int> always;
  final List<int> sometimes;

  /// How many of [sometimes] come, from – to.
  final (int, int) some;
  final List<int> activities;
  final int weight;

  /// Month and day between which its meetings are spread.
  final (int, int) from;
  final (int, int) to;

  /// What joins the running number to the name: " ", " nr "; empty — no number.
  final String numbered;

  /// Every which one has notes; 0 — none.
  final int noteEvery;

  int count(int year) {
    final int last = perYear.keys.reduce((a, b) => a > b ? a : b);
    return perYear[year] ?? (year > last ? perYear[last]! : 0);
  }
}

const List<_Habit> _habits = [
  _Habit(
    'Planszówki u Testyny',
    perYear: {2021: 4, 2022: 6, 2023: 8, 2024: 10, 2025: 9, 2026: 11},
    always: [1, 2],
    sometimes: [3, 4, 5, 6],
    some: (2, 4),
    activities: [1],
    weight: 3,
    numbered: ' ',
    noteEvery: 2,
  ),
  _Habit(
    'Bieganie',
    perYear: {2022: 3, 2023: 12, 2024: 15, 2025: 8, 2026: 4},
    always: [7],
    sometimes: [8],
    some: (0, 1),
    activities: [7],
    weight: 1,
    from: (3, 10),
    to: (10, 20),
    noteEvery: 6,
  ),
  _Habit(
    'Kawa po pracy',
    perYear: {
      2019: 6,
      2020: 3,
      2021: 8,
      2022: 8,
      2023: 6,
      2024: 6,
      2025: 9,
      2026: 12,
    },
    sometimes: [9, 10, 11, 12, 13, 14],
    some: (1, 3),
    activities: [3, 2],
    weight: 2,
  ),
  _Habit(
    'Obiad u Wymyślińskich',
    perYear: {2019: 4, 2020: 5, 2021: 4, 2022: 4, 2023: 4, 2024: 5, 2026: 4},
    always: [15, 16],
    sometimes: [17, 18],
    some: (1, 2),
    activities: [4, 2],
    weight: 3,
    noteEvery: 3,
  ),
  _Habit(
    'Trening',
    perYear: {2025: 14, 2026: 20},
    sometimes: [19, 20, 21],
    some: (1, 3),
    activities: [8, 6],
    weight: 2,
    numbered: ' nr ',
    noteEvery: 9,
  ),
  _Habit(
    'Spacer z psem',
    perYear: {2023: 5, 2024: 7, 2025: 9, 2026: 8},
    always: [22],
    activities: [13],
    weight: 2,
    noteEvery: 5,
  ),
  _Habit(
    'Zjazd starej ekipy',
    perYear: {2019: 6, 2020: 4, 2021: 3, 2022: 2, 2023: 1, 2024: 0},
    always: [24, 25],
    sometimes: [26, 27, 28, 29, 30],
    some: (2, 5),
    activities: [5, 2],
    weight: 5,
    noteEvery: 2,
  ),
  _Habit(
    'Kino',
    perYear: {2019: 2, 2020: 1, 2021: 2, 2022: 3, 2023: 3, 2024: 4, 2026: 5},
    sometimes: [1, 3, 6, 12, 23, 31, 36],
    some: (1, 3),
    activities: [11],
    weight: 2,
  ),
  _Habit(
    'Kolacja',
    perYear: {2020: 2, 2021: 3, 2022: 4, 2023: 4, 2024: 5, 2025: 6, 2026: 6},
    sometimes: [1, 2, 3, 4, 31, 32],
    some: (2, 4),
    activities: [5],
    weight: 3,
    noteEvery: 3,
  ),
  _Habit(
    'Koncert',
    perYear: {2019: 1, 2022: 2, 2023: 2, 2024: 1, 2025: 3, 2026: 3},
    sometimes: [5, 6, 13, 23, 37, 38],
    some: (1, 3),
    activities: [12],
    weight: 3,
  ),
  _Habit(
    'Rower nad jeziorem',
    perYear: {2021: 2, 2022: 3, 2023: 2, 2024: 3, 2025: 2, 2026: 3},
    always: [4],
    sometimes: [5, 7, 21],
    some: (0, 2),
    activities: [9],
    weight: 3,
    from: (4, 20),
    to: (9, 25),
    noteEvery: 2,
  ),
  _Habit(
    'Góry z paczką',
    perYear: {2021: 1, 2022: 1, 2023: 2, 2024: 1, 2025: 1, 2026: 2},
    always: [1, 2, 3, 4],
    sometimes: [5, 6, 7],
    some: (1, 3),
    activities: [15, 14],
    weight: 13,
    from: (6, 5),
    to: (9, 12),
    noteEvery: 1,
  ),
  _Habit(
    'Wakacje',
    perYear: {2022: 1},
    always: [1, 2],
    activities: [14],
    weight: 21,
    from: (7, 14),
    to: (7, 20),
    noteEvery: 1,
  ),
  _Habit(
    'Impreza w biurze',
    perYear: {2019: 1},
    always: [9],
    sometimes: [7, 8, 10, 11, 12, 13, 14, 23, 31, 32, 33, 34, 35],
    some: (7, 11),
    activities: [16],
    weight: 3,
    from: (12, 10),
    to: (12, 18),
    noteEvery: 1,
  ),
  _Habit(
    'Urodziny Zmyślimira',
    perYear: {2021: 1},
    always: [1, 2, 3, 4, 5],
    sometimes: [6, 15, 16, 22, 31, 32, 36, 37],
    some: (2, 6),
    activities: [16],
    weight: 8,
    from: (7, 10),
    to: (7, 19),
    noteEvery: 1,
  ),
];

/// Ordinary sentences for the notes; none of them says who.
const List<String> _notes = [
  'Wygrana jednym punktem w ostatniej rundzie',
  'Sernik do powtórki, kawa już nie',
  'Deszcz przez pół drogi, termos uratował dzień',
  'Nowa praca od lutego — dopytać, jak idzie',
  'Pierogi za słone, a i tak zniknęły',
  'Umowa na rower w maju',
  'Pożyczona książka wraca na wiosnę',
  'Pies ukradł kanapkę i uciekł pod stół',
  'Bilety kupione pół roku wcześniej, warto było',
  'Zgubiony szalik znalazł się w plecaku',
  'Najlepszy widok zaraz za schroniskiem',
  'Rozmowa do drugiej w nocy o niczym ważnym',
  'Pierwsze dziesięć kilometrów bez przerwy',
  'Zdjęcie grupowe dopiero za piątym razem',
  'Remont kuchni skończony, płytki krzywe',
  'Karaoke. Nigdy więcej. Do następnego razu',
  'Kompot z tych samych śliwek co rok temu',
  'Film słaby, dyskusja po filmie świetna',
  'Nowa gra: zasady dłuższe niż rozgrywka',
  'Spóźnione wszystkie pociągi oprócz naszego',
  'Przepis na zupę obiecany po raz trzeci',
  'Kaktus w prezencie, przeżyje każdego',
  'Zepsuta winda, dziewiąte piętro pieszo',
  'Plan na wyjazd zapisany na serwetce',
];

/// (person, text, label, days before the day of the copy, days before it when discussed)
const List<(int, String, String?, int, int?)> _topics = [
  (1, 'Testowa przeprowadzka — jak poszła', 'January 2027', 40, null),
  (2, 'Testowa przeprowadzka — jak poszła', 'January 2027', 40, null),
  (1, 'Wymyślony kurs ceramiki', null, 12, null),
  (3, 'Zmyślona gra do oddania', null, 70, null),
  (4, 'Przykładowy remont balkonu', 'March 2027', 30, null),
  (5, 'Wymyślona książka — czy doczytana', null, 25, null),
  (7, 'Testowy maraton — czas na mecie', null, 200, 60),
  (9, 'Zmyślony awans', null, 15, null),
  (10, 'Zmyślony awans', null, 15, null),
  (15, 'Przykładowy przepis na zupę', null, 9, null),
  (16, 'Testowe wyniki badań', null, 80, 20),
  (22, 'Wymyślone szczenię — imię', null, 6, null),
  (24, 'Zmyślony wyjazd za granicę', null, 900, null),
];

/// A repeatable number from [seed]: the same journal every time and on every computer.
int _mix(int seed) {
  int x = (seed * 2654435761) & 0xFFFFFFFF;
  x ^= x >> 15;
  x = (x * 2246822519) & 0xFFFFFFFF;
  return x ^ (x >> 13);
}

/// The journal as it would be on [today] (its year, month and day).
Map<String, Object?> reviewFakeCopy({DateTime? today}) {
  final DateTime given = today ?? DateTime(2026, 12, 30);
  final DateTime now = DateTime.utc(given.year, given.month, given.day);
  const String u = 'users/$fakeUserId';
  final DateTime start = DateTime.utc(2019, 1, 2, 12);
  final String stamp = now.add(const Duration(hours: 20)).toIso8601String();

  Map<String, Object?> doc(
    String path,
    Map<String, Object?> data, [
    Map<String, Object?> collections = const {},
  ]) => {
    'path': path,
    'exists': true,
    'createTime': stamp,
    'updateTime': stamp,
    'data': data,
    'collections': collections,
  };

  String monthDay(DateTime d) =>
      '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  final Map<int, int> partner = {
    for (final (int a, int b) in _pairs) ...{a: b, b: a},
  };
  int topic = 0;
  final List<Map<String, Object?>> persons = [
    for (int n = 1; n <= reviewPeople.length; n++)
      doc(
        '$u/persons/${personId(n)}',
        {
          'firstName': reviewPeople[n - 1].$1,
          'lastName': reviewPeople[n - 1].$2,
          'nicknames': ?_nicknames[n],
          if (_birthdaysFromToday[n] case final int days)
            'birthDayMonth': monthDay(now.add(Duration(days: days))),
          if (partner[n] case final int other) ...{
            'partnerId': personId(other),
            'partnerLinkedAt': instant(
              start.add(Duration(days: n < other ? n : other)),
            ),
          },
          'createdAt': instant(start.add(Duration(minutes: n))),
          'userId': fakeUserId,
        },
        {
          if (_topics.any((t) => t.$1 == n))
            'catch_up_topics': [
              for (final (_, String text, String? label, int days, int? talked)
                  in _topics.where((t) => t.$1 == n))
                doc(
                  '$u/persons/${personId(n)}/catch_up_topics/${topicId(++topic)}',
                  {
                    'text': text,
                    'contextLabel': ?label,
                    'isArchived': talked != null,
                    if (talked != null)
                      'archivedAt': instant(
                        now.subtract(Duration(days: talked)),
                      ),
                    'createdAt': instant(now.subtract(Duration(days: days))),
                    'userId': fakeUserId,
                  },
                ),
            ],
        },
      ),
  ];

  // (day, name, people, activities, weight, notes)
  final List<(DateTime, String, List<int>, List<int>, int, List<String>)> rows =
      [];
  int noteAt = 0;
  List<String> notes(int count) => [
    for (int k = 0; k < count; k++) _notes[(noteAt++ * 7) % _notes.length],
  ];
  for (final (int h, _Habit habit) in _habits.indexed) {
    int number = 0;
    for (int year = 2019; year <= now.year; year++) {
      final DateTime from = DateTime.utc(year, habit.from.$1, habit.from.$2);
      final int span = DateTime.utc(
        year,
        habit.to.$1,
        habit.to.$2,
      ).difference(from).inDays;
      final int count = habit.count(year);
      for (int i = 0; i < count; i++) {
        number++;
        final int r = _mix(h * 1009 + year * 31 + i);
        final int step = span ~/ count;
        final DateTime day = from.add(
          Duration(days: i * step + r % (step < 1 ? 1 : step)),
        );
        if (day.isAfter(now)) continue;
        final int some =
            habit.some.$1 + (r >> 5) % (habit.some.$2 - habit.some.$1 + 1);
        final List<int> guests = [...habit.sometimes]
          ..sort((a, b) => _mix(r + a * 97).compareTo(_mix(r + b * 97)));
        rows.add((
          day,
          habit.numbered.isEmpty
              ? habit.name
              : '${habit.name}${habit.numbered}$number',
          [...habit.always, ...guests.take(some)],
          habit.activities,
          habit.weight,
          habit.noteEvery > 0 && number % habit.noteEvery == 0
              ? notes(1 + (r >> 9) % 3)
              : const [],
        ));
      }
    }
  }
  // Single meetings: one with many notes and people, one without people, the last days, a planned one.
  rows
    ..add((
      DateTime.utc(2026, 12, 6),
      'Mikołajki',
      [1, 2, 3, 4, 5, 6, 15, 16, 17, 18, 22, 31, 32],
      const [16, 5],
      8,
      notes(12),
    ))
    ..add((
      DateTime.utc(2026, 5, 2),
      'Samotny spacer',
      const [],
      const [13],
      1,
      notes(1),
    ))
    ..add((
      DateTime.utc(2026, 12, 26),
      'Kolędowanie',
      [15, 16, 17],
      [16],
      5,
      [...notes(2)],
    ))
    ..add((
      DateTime.utc(2026, 12, 29),
      'Lodowisko',
      [3, 4, 6],
      [6],
      3,
      notes(1),
    ))
    ..add((
      now.add(const Duration(days: 24)),
      'Kulig',
      [1, 2, 3, 4, 5, 6],
      const [14],
      5,
      const [],
    ))
    ..sort((a, b) => a.$1.compareTo(b.$1));

  final List<Map<String, Object?>> meetings = [];
  for (final (int i, (day, name, people, picked, weight, texts))
      in rows.indexed) {
    // 17:00 UTC is the same day in Poland, summer and winter; written down that evening, a planned one today.
    final DateTime evening = day.add(const Duration(hours: 21));
    final DateTime createdAt = day.isAfter(now)
        ? now.add(const Duration(hours: 9))
        : evening.add(Duration(minutes: i % 50));
    meetings.add(
      doc('$u/meetings/${meetingId(i + 1)}', {
        'name': name,
        'date': instant(day.add(const Duration(hours: 17))),
        'weight': weight,
        'participantIds': [for (final int p in people) personId(p)],
        'categoryIds': [for (final int a in picked) activityId(a)],
        if (texts.isNotEmpty) 'notes': texts,
        'createdAt': instant(createdAt),
        'updatedAt': instant(createdAt),
        'userId': fakeUserId,
      }),
    );
  }

  final List<Map<String, Object?>> activities = [
    for (final (int i, (String name, String icon, int? parent, bool pick))
        in _activities.indexed)
      doc('$u/activity_categories/${activityId(i + 1)}', {
        'name': name,
        'iconIdentifier': icon,
        'parentCategoryId': parent == null ? null : activityId(parent),
        'isSelectableAsActivity': pick,
        'isGlobal': false,
        'createdAt': instant(start.add(Duration(hours: i))),
        'userId': fakeUserId,
      }),
  ];
  final List<Map<String, Object?>> groups = [
    for (final (int i, (String name, String icon, List<int> people))
        in _groups.indexed)
      doc('$u/friend_groups/${groupId(i + 1)}', {
        'name': name,
        'iconIdentifier': icon,
        'personIds': [for (final int p in people) personId(p)],
        'createdAt': instant(start.add(Duration(days: 40 + i))),
        'userId': fakeUserId,
      }),
  ];

  final Map<String, Object?> copy = {
    'startedAt': stamp,
    'finishedAt': stamp,
    'project': 'testowy-projekt',
    'user': {
      'path': u,
      'exists': true,
      'createTime': stamp,
      'updateTime': stamp,
      'data': {'onboardingCompletedAt': instant(start)},
      'collections': {
        'activity_categories': activities,
        'friend_groups': groups,
        'meetings': meetings,
        'persons': persons,
      },
    },
    'legacyRootDocuments': <String, Object?>{},
    'counts': {
      'users/*': 1,
      'users/*/activity_categories/*': activities.length,
      'users/*/friend_groups/*': groups.length,
      'users/*/meetings/*': meetings.length,
      'users/*/persons/*': persons.length,
      'users/*/persons/*/catch_up_topics/*': _topics.length,
      'users/*/sharing_tokens/*': 0,
    },
  };
  return jsonDecode(jsonEncode(copy)) as Map<String, Object?>;
}
