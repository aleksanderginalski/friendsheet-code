// A made-up copy of the first version's account written to a file, for the import from the "Stan danych" screen
// (ISSUE-005): pushed to the emulator's Downloads and picked in the system "open" window, like the real copy would be.
//
//   dart run tool/write_fake_copy.dart <out.json>          the small copy of the tests (test/support/fake_copy.dart)
//   dart run tool/write_fake_copy.dart <out.json> --full   a copy of the real one's size (vault kickoff/RECON.md)
//   dart run tool/write_fake_copy.dart <out.json> --broken the small copy with one unknown field — the import refuses it
//
// Never a piece of real data: people only from the stems "Wymyśl-", "Testow-", "Zmyśl-" and "Przykład-"
// (friendsheet-agents personal-data.md). The file goes outside every repo (the .gitignore does not cover *.json).
import 'dart:convert';
import 'dart:io';

import '../test/support/fake_copy.dart';

Future<void> main(List<String> args) async {
  final List<String> paths = args.where((a) => !a.startsWith('--')).toList();
  if (paths.length != 1) {
    stderr.writeln(
      'usage: dart run tool/write_fake_copy.dart <out.json> [--full | --broken]',
    );
    exitCode = 64;
    return;
  }
  final Map<String, Object?> copy;
  if (args.contains('--full')) {
    copy = fullSizeFakeCopy();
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
  const List<String> icons = [
    'star',
    'local_cafe',
    'park',
    'sports_soccer',
    'restaurant',
    'movie',
    'music_note',
    'hiking',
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

  // Topics: 141 spread over the people, the first 18 archived.
  final Map<int, List<Map<String, Object?>>> topicsByPerson = {};
  for (int k = 1; k <= 141; k++) {
    final int person = (k * 7) % 157 + 1;
    topicsByPerson
        .putIfAbsent(person, () => [])
        .add(
          doc('$u/persons/${personId(person)}/catch_up_topics/${topicId(k)}', {
            'text': 'Przykładowy temat do rozmowy numer $k',
            if (k % 3 == 0) 'contextLabel': 'Testowy kontekst $k',
            'isArchived': k <= 18,
            if (k <= 18) 'archivedAt': instant(t0.add(Duration(days: 60 + k))),
            'createdAt': instant(t0.add(Duration(days: 30, minutes: k))),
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
            'partnerLinkedAt': instant(
              t0.add(Duration(days: 10, hours: (n - (n.isEven ? 0 : 1)))),
            ),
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

/// The first version's weights (`lib/import/firebase_copy.dart` → `meetingWeights`), here so this file does not
/// depend on the app.
const List<int> meetingWeightsForFake = [1, 2, 3, 5, 8, 13, 21];
