// A made-up copy of the first version's account written to a file, for the import from the "Stan danych" screen
// (ISSUE-005): pushed to the emulator's Downloads and picked in the system "open" window, like the real copy would be.
//
//   dart run tool/write_fake_copy.dart <out.json>          the small copy of the tests (test/support/fake_copy.dart)
//   dart run tool/write_fake_copy.dart <out.json> --full   a copy of the real one's size (vault kickoff/RECON.md)
//   dart run tool/write_fake_copy.dart <out.json> --broken the small copy with one unknown field — the import refuses it
//   dart run tool/write_fake_copy.dart <out.json> --showcase  a small diary for the README screenshots (ISSUE-034)
//   dart run tool/write_fake_copy.dart <out.json> --review [--today=2026-12-30]  years of a journal (review_copy.dart)
//
// Never a piece of real data: people only from the stems "Wymyśl-", "Testow-", "Zmyśl-" and "Przykład-"
// (friendsheet-agents personal-data.md). The file goes outside every repo (the .gitignore does not cover *.json).
import 'dart:convert';
import 'dart:io';

import '../test/support/fake_copy.dart';
import 'review_copy.dart';

Future<void> main(List<String> args) async {
  final List<String> paths = args.where((a) => !a.startsWith('--')).toList();
  if (paths.length != 1) {
    stderr.writeln(
      'usage: dart run tool/write_fake_copy.dart <out.json> [--full | --broken | --showcase | --review [--today=YYYY-MM-DD]]',
    );
    exitCode = 64;
    return;
  }
  final Map<String, Object?> copy;
  if (args.contains('--full')) {
    copy = fullSizeFakeCopy();
  } else if (args.contains('--showcase')) {
    copy = showcaseFakeCopy();
  } else if (args.contains('--review')) {
    final String? day = args
        .where((a) => a.startsWith('--today='))
        .firstOrNull
        ?.substring('--today='.length);
    copy = reviewFakeCopy(today: day == null ? null : DateTime.parse(day));
  } else if (args.contains('--broken')) {
    copy = fakeCopy();
    data(copy, 'meetings', meetingId(1))['testowePole'] = 'x';
  } else {
    copy = fakeCopy();
  }
  final File out = File(paths.single);
  // Indented by one space: it brings the full copy to about the real one's size (1,3 MB), so reading and decoding the
  // file take about as long.
  await out.writeAsString(const JsonEncoder.withIndent(' ').convert(copy));
  stdout.writeln('${out.path}: ${await out.length()} B');
}

/// The control numbers of [fullSizeFakeCopy], under `controlCountLabels` — those of the real copy from 2026-12-14
/// (vault ISSUE-004 → Verification), so the import does the same amount of work.
const Map<String, int> fullSizeFakeCopyCounts = {
  'spotkania': 1029,
  'spotkania bez uczestników': 17,
  'spotkania z notatką': 64,
  'notatki': 286,
  'uczestnictwa': 3907,
  'aktywności przy spotkaniach': 2383,
  'osoby': 157,
  'osoby z urodzinami': 47,
  'osoby z ksywką': 43,
  'ksywki': 57,
  'pary': 18,
  'aktywności': 67,
  'aktywności główne': 13,
  'grupy': 10,
  'przypisania do grup': 117,
  'tematy': 141,
  'tematy w archiwum': 18,
};

/// A made-up copy with the real copy's numbers and about its size (1,3 MB), deterministic: every call gives the same
/// tree. One meeting has 80 participants, the most the real copy has (vault RECON.md).
Map<String, Object?> fullSizeFakeCopy() {
  const String u = 'users/$fakeUserId';
  final DateTime t0 = DateTime.utc(2026, 3, 1, 12);

  Map<String, Object?> doc(
    String path,
    Map<String, Object?> data, [
    Map<String, Object?> collections = const {},
  ]) => {
    'path': path,
    'exists': true,
    'createTime': '2026-12-14T20:00:00.000000Z',
    'updateTime': '2026-12-14T20:00:00.000000Z',
    'data': data,
    'collections': collections,
  };

  const List<String> firstNames = [
    'Wymyślona',
    'Zmyślony',
    'Testowa',
    'Przykładowy',
    'Wymyślony',
    'Zmyślona',
    'Testowy',
    'Przykładowa',
  ];
  const List<String> lastNames = [
    'Testowska',
    'Zmyślak',
    'Wymyślińska',
    'Przykładowski',
    'Testowiak',
    'Zmyślonek',
  ];
  // The first version's icon keys (ISSUE-014, lib/activities/activity_keys.dart) — not Material names, which the map
  // does not know.
  const List<String> icons = [
    'game',
    'coffee',
    'walk',
    'sport',
    'meal',
    'cinema',
    'guitar',
    'backpack',
  ];

  // Activities: 13 at the top, 54 below them.
  final List<Map<String, Object?>> activities = [
    for (int n = 1; n <= 67; n++)
      doc('$u/activity_categories/${activityId(n)}', {
        'name': n <= 13
            ? 'Testowa aktywność główna $n'
            : 'Zmyślona aktywność $n',
        'iconIdentifier': icons[n % icons.length],
        'parentCategoryId': n <= 13 ? null : activityId((n - 14) % 13 + 1),
        'isSelectableAsActivity': n > 13 || n.isEven,
        'isGlobal': false,
        'createdAt': instant(t0.subtract(Duration(days: 400 - n))),
        'userId': fakeUserId,
      }),
  ];

  // Topics: 141 spread over the people, the first 18 archived. "Kiedy wrócić" in the first version's format ("July
  // 2026", ISSUE-015) on every third, a few in another. A pair's topic is two copies (ADR-004): 120–139 are ten topics
  // of the couple era, each with the same moment at both of a pair (100 & 101 … 118 & 119); 140 is a topic of 120 from
  // before linking and 141 its copy made at linking at 121.
  const List<String> months = [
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
  DateTime linkedAt(int a) => t0.add(Duration(days: 10, hours: a));
  final Map<int, List<Map<String, Object?>>> topicsByPerson = {};
  for (int k = 1; k <= 141; k++) {
    int person = (k * 7) % 157 + 1;
    String text = 'Przykładowy temat do rozmowy numer $k';
    DateTime created = t0.add(Duration(days: 30, minutes: k));
    if (k >= 120 && k <= 139) {
      final int j = (k - 120) ~/ 2;
      person = 100 + 2 * j + (k.isEven ? 0 : 1);
      text = 'Przykładowy wspólny temat pary $j';
      created = t0.add(Duration(days: 30, hours: j));
    } else if (k == 140) {
      person = 120;
      text = 'Przykładowy temat sprzed połączenia';
      created = linkedAt(120).subtract(const Duration(days: 2));
    } else if (k == 141) {
      person = 121;
      text = 'Przykładowy temat sprzed połączenia';
      created = linkedAt(120).add(const Duration(seconds: 2));
    }
    topicsByPerson
        .putIfAbsent(person, () => [])
        .add(
          doc('$u/persons/${personId(person)}/catch_up_topics/${topicId(k)}', {
            'text': text,
            if (k % 9 == 0)
              'contextLabel': 'Testowy kontekst $k'
            else if (k % 3 == 0)
              'contextLabel': '${months[k % 12]} ${2026 + k % 2}',
            'isArchived': k <= 18,
            if (k <= 18) 'archivedAt': instant(t0.add(Duration(days: 60 + k))),
            'createdAt': instant(created),
            'userId': fakeUserId,
          }),
        );
  }

  // People: 47 with a birthday (29 February too), 43 with nicknames (14 of them with two: 57), 18 pairs.
  String birthday(int n) {
    if (n == 1) return '02-29';
    final DateTime d = DateTime.utc(2025, 1, 1).add(Duration(days: n * 7));
    return '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  final List<Map<String, Object?>> persons = [
    for (int n = 1; n <= 157; n++)
      doc(
        '$u/persons/${personId(n)}',
        {
          'firstName': firstNames[n % firstNames.length],
          if (n % 10 != 0) 'lastName': lastNames[n % lastNames.length],
          if (n <= 47) 'birthDayMonth': birthday(n),
          if (n >= 50 && n <= 92)
            'nicknames': ['Zmyślka $n', if (n < 64) 'Testowiec $n'],
          if (n >= 100 && n <= 135) ...{
            'partnerId': personId(n.isEven ? n + 1 : n - 1),
            'partnerLinkedAt': instant(linkedAt(n - (n.isEven ? 0 : 1))),
          },
          'createdAt': instant(t0.subtract(Duration(days: 300, minutes: -n))),
          'userId': fakeUserId,
        },
        {
          if (topicsByPerson.containsKey(n))
            'catch_up_topics': topicsByPerson[n]!,
        },
      ),
  ];

  // Meetings from 2006-03-21 to the planned one on 2027-04-17. Participants: one meeting with 80, 17 with nobody,
  // 794 with four and 217 with three (3907 in all). Activities: two each, 325 with a third (2383). Notes: the first
  // 30 noted meetings have five, the next 34 four (286 in 64).
  final DateTime first = DateTime.utc(2006, 3, 21);
  final DateTime last = DateTime.utc(2027, 4, 16, 22);
  final int span = last.difference(first).inMinutes;
  final List<Map<String, Object?>> meetings = [];
  int withFour = 0;
  int noted = 0;
  for (int i = 1; i <= 1029; i++) {
    final DateTime date = i == 1029
        ? last
        : first.add(Duration(minutes: span * (i - 1) ~/ 1028));
    final List<String> participants;
    if (i == 500) {
      participants = [for (int p = 1; p <= 80; p++) personId(p)];
    } else if (i % 60 == 0 && i <= 1020) {
      participants = const [];
    } else {
      final int size = withFour < 794 ? 4 : 3;
      if (size == 4) withFour++;
      participants = [
        for (int p = 0; p < size; p++) personId((i * 5 + p * 31) % 157 + 1),
      ];
    }
    final int activityCount = i <= 325 ? 3 : 2;
    final List<String> meetingActivities = [
      for (int a = 0; a < activityCount; a++)
        activityId(14 + (i + a * 17) % 54),
    ];
    final bool hasNotes = i % 16 == 3 && noted < 64;
    List<String>? notes;
    if (hasNotes) {
      noted++;
      notes = [
        for (int k = 1; k <= (noted <= 30 ? 5 : 4); k++)
          k == 1
              ? 'Zmyślona notatka $i: Zażółć gęślą jaźń 🙂'
              : 'Zmyślona notatka $k',
      ];
    }
    final DateTime createdAt = i < 858
        ? DateTime.utc(2026, 3, 1, 12, 0, i)
        : date.add(const Duration(hours: 3));
    meetings.add(
      doc('$u/meetings/${meetingId(i)}', {
        'name': switch (i % 5) {
          0 => 'Wymyślone spotkanie 🧑‍🤝‍🧑 $i',
          1 => 'Testowe spotkanie przy kawie $i',
          2 => ' Zmyślony wieczór z grą $i',
          3 => 'Przykładowy spacer po parku $i',
          _ => 'Wymyślony obiad u znajomych $i',
        },
        'date': instant(date),
        'weight': meetingWeightsForFake[i % meetingWeightsForFake.length],
        'participantIds': participants,
        'categoryIds': meetingActivities,
        'notes': ?notes,
        'createdAt': instant(createdAt),
        'updatedAt': instant(createdAt.add(const Duration(minutes: 5))),
        'userId': fakeUserId,
      }),
    );
  }

  // Groups: 117 memberships, each person at most once per group.
  const List<int> groupSizes = [25, 20, 15, 12, 10, 10, 9, 7, 5, 4];
  final List<Map<String, Object?>> groups = [
    for (int g = 1; g <= 10; g++)
      doc('$u/friend_groups/${groupId(g)}', {
        'name': 'Testowa grupa $g',
        'iconIdentifier': icons[g % icons.length],
        'personIds': [
          for (int m = 0; m < groupSizes[g - 1]; m++)
            personId((g * 13 + m) % 157 + 1),
        ],
        'createdAt': instant(t0.add(Duration(days: 40 + g))),
        'userId': fakeUserId,
      }),
  ];

  final Map<String, Object?> copy = {
    'startedAt': '2026-12-14T20:00:00.000Z',
    'finishedAt': '2026-12-14T20:01:00.000Z',
    'project': 'testowy-projekt',
    'user': {
      'path': u,
      'exists': true,
      'createTime': '2026-12-14T20:00:00.000000Z',
      'updateTime': '2026-12-14T20:00:00.000000Z',
      'data': {'onboardingCompletedAt': instant(t0)},
      'collections': {
        'activity_categories': activities,
        'friend_groups': groups,
        'meetings': meetings,
        'persons': persons,
        'sharing_tokens': [
          doc('$u/sharing_tokens/TestowyToken00000001', {
            'token': 'testowy-token',
            'isUsed': false,
            'createdAt': instant(t0),
            'expiresAt': instant(t0.add(const Duration(days: 1))),
          }),
        ],
      },
    },
    'legacyRootDocuments': <String, Object?>{},
    'counts': {
      'users/*': 1,
      'users/*/activity_categories/*': activities.length,
      'users/*/friend_groups/*': groups.length,
      'users/*/meetings/*': meetings.length,
      'users/*/persons/*': persons.length,
      'users/*/persons/*/catch_up_topics/*': 141,
      'users/*/sharing_tokens/*': 1,
    },
  };
  return jsonDecode(jsonEncode(copy)) as Map<String, Object?>;
}

/// A small made-up diary to show in the README screenshots (ISSUE-034, D2 = W2): 29 meetings, the last on 2026-12-14,
/// a recurring board-game evening since 2024 for the search screenshot, eight people, one pair and two groups
/// (ISSUE-013). "Testowy Zmyślak" (6) has no pair and shares meetings with four others — "Najczęściej razem".
/// Deterministic: every call gives the same tree.
///
/// People and the group only from the made-up stems, like every other copy here. Meeting and activity names are
/// ordinary words, so the diary reads like a real one — and none can repeat a real meeting: the personal-data list holds
/// a meeting name only as a phrase of at least three words and 12 letters (friendsheet-agents build-stems.ps1), and
/// every name here is shorter or has a made-up person in it. Notes are made-up stems: no screenshot shows them.
Map<String, Object?> showcaseFakeCopy() {
  const String u = 'users/$fakeUserId';
  final DateTime t0 = DateTime.utc(2024, 9, 1, 12);

  Map<String, Object?> doc(
    String path,
    Map<String, Object?> data, [
    Map<String, Object?> collections = const {},
  ]) => {
    'path': path,
    'exists': true,
    'createTime': '2026-12-14T21:00:00.000000Z',
    'updateTime': '2026-12-14T21:00:00.000000Z',
    'data': data,
    'collections': collections,
  };

  // ISSUE-015: topics to talk about — every text from a made-up stem, as the topics of the full copy. The pair 1 & 2
  // (linked at t0 + 2 days) shares three open ones — one from before linking with its copy made at linking, two of the
  // couple era — and one discussed; 1 has one of the couple era alone. 4, 6, 7 and 8 have their own; 3, 5 and 9–11
  // none. "Mikołajki" (1–8) asks about 12 of them (nowe-spotkanie.md #13a). (person, text, label, created, discussed)
  final DateTime linked = t0.add(const Duration(days: 2));
  DateTime at(String day) => DateTime.parse('${day}T19:00:00Z');
  final List<(int, String, String?, DateTime, DateTime?)> topicRows = [
    (
      1,
      'Testowy przewodnik po Zmyślonowie — oddać',
      null,
      t0.add(const Duration(days: 1)),
      null,
    ),
    (
      2,
      'Testowy przewodnik po Zmyślonowie — oddać',
      null,
      linked.add(const Duration(seconds: 2)),
      null,
    ),
    (
      1,
      'Testowa przeprowadzka na Zmyśloną — jak poszła?',
      'January 2027',
      at('2026-11-20'),
      null,
    ),
    (
      2,
      'Testowa przeprowadzka na Zmyśloną — jak poszła?',
      'January 2027',
      at('2026-11-20'),
      null,
    ),
    (1, 'Przykładowy prezent na parapetówkę', null, at('2026-12-01'), null),
    (2, 'Przykładowy prezent na parapetówkę', null, at('2026-12-01'), null),
    (
      1,
      'Wymyślony kurs ceramiki — czy się zapisała',
      'February 2027',
      at('2026-12-02'),
      null,
    ),
    (
      1,
      'Zmyślony egzamin na prawo jazdy — wyniki',
      null,
      at('2026-10-01'),
      at('2026-12-03'),
    ),
    (
      2,
      'Zmyślony egzamin na prawo jazdy — wyniki',
      null,
      at('2026-10-01'),
      at('2026-12-03'),
    ),
    (
      6,
      'Zmyślona gra „Wymyślone Królestwa” — pożyczyć',
      null,
      at('2026-11-10'),
      null,
    ),
    (
      6,
      'Testowa praca w Przykładowie — pierwsze tygodnie',
      'December 2026',
      at('2026-11-25'),
      null,
    ),
    (
      4,
      'Wymyślone zdjęcia z wyjazdu do Testowa',
      null,
      at('2026-06-25'),
      at('2026-11-15'),
    ),
    (4, 'Przykładowy remont kuchni', 'March 2027', at('2026-12-08'), null),
    (
      7,
      'Przykładowa wystawa w Zmyślonowie',
      'January 2027',
      at('2026-12-10'),
      null,
    ),
    (7, 'Testowe szczenię — jak ma na imię', null, at('2026-12-11'), null),
    (
      7,
      'Wymyślony maraton — czy się zapisała',
      'April 2027',
      at('2026-12-12'),
      null,
    ),
    (8, 'Zmyślony projekt w pracy — jak idzie', null, at('2026-12-01'), null),
    (
      8,
      'Przykładowy urlop w Testowie — plany',
      'May 2027',
      at('2026-12-02'),
      null,
    ),
  ];
  final Map<int, List<Map<String, Object?>>> topicsOf = {};
  for (int k = 1; k <= topicRows.length; k++) {
    final (person, text, label, created, discussed) = topicRows[k - 1];
    topicsOf
        .putIfAbsent(person, () => [])
        .add(
          doc('$u/persons/${personId(person)}/catch_up_topics/${topicId(k)}', {
            'text': text,
            'contextLabel': ?label,
            'isArchived': discussed != null,
            if (discussed != null) 'archivedAt': instant(discussed),
            'createdAt': instant(created),
            'userId': fakeUserId,
          }),
        );
  }

  // People 1 and 2 are a pair; 4 has two nicknames; 1, 3 and 5 have a birthday (5 on 29 February). ISSUE-012: 9 and
  // 10 are twins of first and last name without a nickname (9 at one meeting, 10 at none); 11 is written down nowhere.
  const List<(String, String)> names = [
    ('Testowa', 'Wymyślińska'),
    ('Zmyślony', 'Przykładowski'),
    ('Przykładowa', 'Zmyślonek'),
    ('Wymyślony', 'Testowiak'),
    ('Zmyślona', 'Testowska'),
    ('Testowy', 'Zmyślak'),
    ('Wymyślona', 'Przykładowska'),
    ('Przykładowy', 'Wymyśliński'),
    ('Testowina', 'Wymyślińska'),
    ('Testowina', 'Wymyślińska'),
    ('Testowit', 'Zmyślny'),
  ];
  final List<Map<String, Object?>> persons = [
    for (int n = 1; n <= names.length; n++)
      doc(
        '$u/persons/${personId(n)}',
        {
          'firstName': names[n - 1].$1,
          'lastName': names[n - 1].$2,
          if (n == 4) 'nicknames': ['Wymyślak', 'Testowiec'],
          if (_showcaseBirthdays[n] case final String b) 'birthDayMonth': b,
          if (n <= 2) ...{
            'partnerId': personId(3 - n),
            'partnerLinkedAt': instant(linked),
          },
          'createdAt': instant(t0.add(Duration(minutes: n))),
          'userId': fakeUserId,
        },
        {'catch_up_topics': ?topicsOf[n]},
      ),
  ];

  // Activities (ISSUE-014): three families — "Jedzenie i picie" (Kawa, Kolacja, Kawa na mieście), "Sport" (Rower,
  // Bieganie), "Wyjścia" (Kino, Koncert; not to be picked itself, as in the import) — and some on their own;
  // "Kawa na mieście" to merge into "Kawa", "Wymyślona gra" without meetings to delete. The first version's icon keys.
  const List<(String, String, int?, bool)> activityRows = [
    ('Planszówki', 'game', null, true),
    ('Kawa', 'coffee', 11, true),
    ('Spacer', 'walk', null, true),
    ('Kolacja', 'meal', 11, true),
    ('Kino', 'cinema', 12, true),
    ('Koncert', 'guitar', 12, true),
    ('Wycieczka', 'backpack', null, true),
    ('Sport', 'sport', null, true),
    ('Rower', 'bicycle', 8, true),
    ('Bieganie', 'running', 8, true),
    ('Jedzenie i picie', 'meal', null, true),
    ('Wyjścia', 'party', null, false),
    ('Kawa na mieście', 'coffee', 11, true),
    ('Wymyślona gra', 'category', null, true),
  ];
  final List<Map<String, Object?>> activities = [
    for (int n = 1; n <= activityRows.length; n++)
      doc('$u/activity_categories/${activityId(n)}', {
        'name': activityRows[n - 1].$1,
        'iconIdentifier': activityRows[n - 1].$2,
        'parentCategoryId': activityRows[n - 1].$3 == null
            ? null
            : activityId(activityRows[n - 1].$3!),
        'isSelectableAsActivity': activityRows[n - 1].$4,
        'isGlobal': false,
        'createdAt': instant(t0.add(Duration(hours: n))),
        'userId': fakeUserId,
      }),
  ];

  // (day, name, people, activities, weight, notes) — oldest first.
  const List<(String, String, List<int>, List<int>, int, int)> rows = [
    ('2024-11-23', 'Planszówki u Testowej', [1, 2, 5, 6], [1], 3, 1),
    ('2025-03-15', 'Planszówki u Testowej', [1, 2, 4], [1], 3, 0),
    ('2025-06-21', 'Wyjazd w góry', [1, 2, 4, 5], [7], 8, 2),
    ('2025-10-04', 'Planszówki u Testowej', [1, 5, 6], [1], 3, 0),
    ('2026-01-17', 'Kino', [5, 7], [5], 2, 0),
    ('2026-03-08', 'Brunch', [1, 5, 7], [4], 3, 0),
    ('2026-05-23', 'Grill u Przykładowskich', [1, 2, 7, 8], [4], 5, 1),
    ('2026-07-11', 'Wakacje', [1, 2], [7], 13, 2),
    ('2026-09-05', 'Ognisko', [3, 4, 7, 8], [7], 5, 0),
    ('2026-09-12', 'Kawa po pracy', [5], [13, 11], 2, 0),
    ('2026-09-19', 'Wycieczka rowerowa', [4, 6], [9], 3, 0),
    ('2026-09-27', 'Urodziny Zmyślonego', [1, 2, 3, 4, 5, 6], [4], 8, 1),
    ('2026-10-03', 'Kawa', [7, 9], [2], 2, 0),
    ('2026-10-10', 'Wieczór filmowy', [1, 2], [5], 3, 0),
    ('2026-10-17', 'Bieganie', [6], [10], 1, 0),
    ('2026-10-24', 'Kolacja u Wymyślińskich', [1, 2, 3], [4], 5, 1),
    ('2026-11-01', 'Spacer z psem', [3], [3], 2, 0),
    ('2026-11-07', 'Planszówki u Testowej', [1, 2, 5, 6], [1], 3, 1),
    ('2026-11-14', 'Koncert', [7, 8], [6], 5, 0),
    ('2026-11-15', 'Kawa po pracy', [5], [13, 11, 2], 2, 0),
    ('2026-11-22', 'Mecz w pubie', [4, 6], [8], 3, 0),
    ('2026-11-28', 'Sushi', [1, 2], [4], 3, 0),
    ('2026-12-05', 'Wieczór gier', [1, 2, 4, 5, 6], [1], 5, 1),
    ('2026-12-06', 'Mikołajki', [1, 2, 3, 4, 5, 6, 7, 8], [4], 8, 2),
    ('2026-12-07', 'Kręgle', [4, 6, 8], [8], 2, 0),
    ('2026-12-09', 'Kawa', [3], [2], 2, 0),
    ('2026-12-12', 'Jarmark świąteczny', [7, 8], [3], 3, 0),
    ('2026-12-13', 'Spacer', [1, 2], [3], 2, 0),
    ('2026-12-14', 'Lepienie pierogów', [3, 5, 7], [4], 5, 1),
  ];
  final List<Map<String, Object?>> meetings = [];
  for (int i = 1; i <= rows.length; i++) {
    final (day, name, people, picked, weight, noteCount) = rows[i - 1];
    // 17:00 UTC is the same day in Poland, summer and winter; written down at 21:00 that evening.
    final DateTime date = DateTime.parse('${day}T17:00:00Z');
    final DateTime createdAt = date.add(const Duration(hours: 4));
    meetings.add(
      doc('$u/meetings/${meetingId(i)}', {
        'name': name,
        'date': instant(date),
        'weight': weight,
        'participantIds': [for (final int p in people) personId(p)],
        'categoryIds': [for (final int a in picked) activityId(a)],
        if (noteCount > 0)
          'notes': [
            for (int k = 1; k <= noteCount; k++) 'Wymyślona notatka $i.$k',
          ],
        'createdAt': instant(createdAt),
        'updatedAt': instant(createdAt.add(const Duration(minutes: 5))),
        'userId': fakeUserId,
      }),
    );
  }

  final List<Map<String, Object?>> groups = [
    doc('$u/friend_groups/${groupId(1)}', {
      'name': 'Wymyślona paczka',
      'iconIdentifier': 'party',
      'personIds': [personId(1), personId(2), personId(4), personId(5)],
      'createdAt': instant(t0.add(const Duration(days: 5))),
      'userId': fakeUserId,
    }),
    // ISSUE-013: a second group for the list of groups and the sheet of a person's groups; 4 is in both.
    doc('$u/friend_groups/${groupId(2)}', {
      'name': 'Zmyślona drużyna',
      // No icon (as an imported group may have none): the group icon.
      'iconIdentifier': '',
      'personIds': [personId(6), personId(4), personId(8)],
      'createdAt': instant(t0.add(const Duration(days: 40))),
      'userId': fakeUserId,
    }),
  ];

  final Map<String, Object?> copy = {
    'startedAt': '2026-12-14T21:00:00.000Z',
    'finishedAt': '2026-12-14T21:01:00.000Z',
    'project': 'testowy-projekt',
    'user': {
      'path': u,
      'exists': true,
      'createTime': '2026-12-14T21:00:00.000000Z',
      'updateTime': '2026-12-14T21:00:00.000000Z',
      'data': {'onboardingCompletedAt': instant(t0)},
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
      'users/*/persons/*/catch_up_topics/*': topicRows.length,
      'users/*/sharing_tokens/*': 0,
    },
  };
  return jsonDecode(jsonEncode(copy)) as Map<String, Object?>;
}

/// The first version's weights (`lib/import/firebase_copy.dart` → `meetingWeights`), here so this file does not
/// depend on the app.
const List<int> meetingWeightsForFake = [1, 2, 3, 5, 8, 13, 21];

/// The birthdays of the showcase's people (`MM-DD`, ISSUE-012): one in March, one at Christmas, one on 29 February.
const Map<int, String> _showcaseBirthdays = {
  1: '03-14',
  3: '12-24',
  5: '02-29',
};
