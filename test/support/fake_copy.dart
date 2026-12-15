// A made-up copy of the first version's Firebase account, in the shape of the real one (vault data-model.md → Map;
// ISSUE-003 `copy_shape` on the copy from 2026-12-14) — never a piece of it. People only from the stems "Wymyśl-",
// "Testow-", "Zmyśl-" and "Przykład-" (friendsheet-agents personal-data.md).
//
// Built through `jsonDecode(jsonEncode(…))`, so every map and list has the types the import meets in a real file, and
// every call returns a fresh tree a test may change.
import 'dart:convert';

const String fakeUserId = 'TestowyUzytkownik001';

String meetingId(int n) => 'TestoweSpotkanie${_n(n, 4)}';
String personId(int n) => 'WymyslonaOsoba${_n(n, 6)}';
String activityId(int n) => 'TestowaAktywnosc${_n(n, 4)}';
String groupId(int n) => 'ZmyslonaGrupa${_n(n, 7)}';
String topicId(int n) => 'PrzykladowyTemat${_n(n, 4)}';

String _n(int n, int width) => n.toString().padLeft(width, '0');

/// A Firestore instant as the copy writes it: `seconds` + `nanoseconds` carry it, and `__timestamp__` has only
/// milliseconds — like the real copy, where the two differ in 2296 instants.
Map<String, Object?> instant(DateTime utc) {
  final int micros = utc.microsecondsSinceEpoch;
  final DateTime millis = DateTime.fromMillisecondsSinceEpoch(
    micros ~/ 1000,
    isUtc: true,
  );
  return {
    '__timestamp__': millis.toIso8601String(),
    'seconds': micros ~/ 1000000,
    'nanoseconds': (micros % 1000000) * 1000,
  };
}

Map<String, Object?> _doc(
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

const String _u = 'users/$fakeUserId';

/// A name of exactly 50 UTF-16 code units — the longest the first version allows.
final String fiftyCharacterName = 'Wymyślone spotkanie ${'x' * 30}';

/// A meeting name with an emoji of several code points and a space at the end, kept as it is.
const String emojiName = 'Wymyślone spotkanie 🧑‍🤝‍🧑 Zażółć ';

/// The days the import must give the fake meetings, by meeting number (ADR-002: the Polish calendar).
const Map<int, String> fakeMeetingDays = {
  1: '2026-01-15', // 2026-01-14 23:00 UTC = midnight CET
  2: '2026-07-02', // 2026-07-01 22:00 UTC = midnight CEST
  3: '2006-03-21', // midnight UTC, as from the first migration's spreadsheet
  4: '2025-05-10', // any time of day
  5: '2026-03-29', // the morning summer time begins
  6: '2027-04-17', // planned, in the future
};

/// The control numbers of [fakeCopy], under `controlCountLabels`.
const Map<String, int> fakeCopyCounts = {
  'spotkania': 6,
  'spotkania bez uczestników': 2,
  'spotkania z notatką': 2,
  'notatki': 4,
  'uczestnictwa': 6,
  'aktywności przy spotkaniach': 7,
  'osoby': 5,
  'osoby z urodzinami': 2,
  'osoby z ksywką': 1,
  'ksywki': 2,
  'pary': 1,
  'aktywności': 4,
  'aktywności główne': 2,
  'grupy': 2,
  'przypisania do grup': 4,
  'tematy': 3,
  'tematy w archiwum': 1,
};

/// The whole copy. Covers: a pair, a person without `lastName` and one with an empty one, birthdays (29 February
/// too), nicknames absent / `null` / empty / present, topics archived and not, `contextLabel` absent / `null` / set,
/// a child activity older than its parent, ties of `createdAt` (decided by `legacy_id`), notes absent / `null` / empty /
/// present, meetings without participants, Polish letters and emoji.
Map<String, Object?> fakeCopy() {
  final DateTime t = DateTime.utc(2024, 2, 3, 4, 5, 6, 789, 123);
  final List<Map<String, Object?>> persons = [
    _doc(
      '$_u/persons/${personId(1)}',
      {
        'firstName': 'Wymyślona',
        'lastName': 'Testowska',
        'birthDayMonth': '02-29',
        'nicknames': ['Zmyślka 🙂', 'Testka'],
        'partnerId': personId(2),
        'partnerLinkedAt': instant(t.add(const Duration(days: 9))),
        'createdAt': instant(t),
        'userId': fakeUserId,
      },
      {
        'catch_up_topics': [
          _doc('$_u/persons/${personId(1)}/catch_up_topics/${topicId(1)}', {
            'text': 'Przykładowy temat: Zażółć gęślą jaźń 🙂',
            'contextLabel': 'Lipiec 2026',
            'isArchived': true,
            'archivedAt': instant(t.add(const Duration(days: 30))),
            'createdAt': instant(t.add(const Duration(days: 20))),
            'userId': fakeUserId,
          }),
        ],
      },
    ),
    _doc('$_u/persons/${personId(2)}', {
      'firstName': 'Zmyślony',
      'lastName': 'Testowski',
      'birthDayMonth': '12-31',
      'nicknames': null,
      'partnerId': personId(1),
      'partnerLinkedAt': instant(t.add(const Duration(days: 9))),
      'createdAt': instant(t.add(const Duration(days: 1))),
      'userId': fakeUserId,
    }),
    // No lastName at all, and a topic without contextLabel.
    _doc(
      '$_u/persons/${personId(3)}',
      {
        'firstName': 'Przykładowa',
        'createdAt': instant(t.add(const Duration(days: 2))),
        'userId': fakeUserId,
        'linkedUserId': 'TestowyUzytkownik002',
      },
      {
        'catch_up_topics': [
          _doc('$_u/persons/${personId(3)}/catch_up_topics/${topicId(2)}', {
            'text': 'Przykładowy temat drugi',
            'isArchived': false,
            'createdAt': instant(t.add(const Duration(days: 21))),
            'userId': fakeUserId,
          }),
        ],
      },
    ),
    // An empty lastName, an empty list of nicknames; the same createdAt as person 5 — legacy_id decides (ADR-001).
    _doc('$_u/persons/${personId(5)}', {
      'firstName': 'Testowy',
      'lastName': '',
      'nicknames': <String>[],
      'createdAt': instant(t.add(const Duration(days: 3))),
      'userId': fakeUserId,
    }),
    _doc(
      '$_u/persons/${personId(4)}',
      {
        'firstName': 'Wymyślony',
        'lastName': 'Zmyślak',
        'createdAt': instant(t.add(const Duration(days: 3))),
        'userId': fakeUserId,
      },
      {
        'catch_up_topics': [
          _doc('$_u/persons/${personId(4)}/catch_up_topics/${topicId(3)}', {
            'text': 'Przykładowy temat trzeci',
            'contextLabel': null,
            'isArchived': false,
            'createdAt': instant(t.add(const Duration(days: 22))),
            'userId': fakeUserId,
          }),
        ],
      },
    ),
  ];

  final List<Map<String, Object?>> activities = [
    // A child created before its parent: its id is lower, yet it must be written after it.
    _doc('$_u/activity_categories/${activityId(3)}', {
      'name': 'Testowa aktywność podrzędna',
      'iconIdentifier': 'sports_soccer',
      'parentCategoryId': activityId(1),
      'isSelectableAsActivity': true,
      'isGlobal': false,
      'copiedFromId': 'TestowySzablon000001',
      'createdAt': instant(t.subtract(const Duration(days: 10))),
      'userId': fakeUserId,
    }),
    _doc('$_u/activity_categories/${activityId(1)}', {
      'name': 'Testowa aktywność główna',
      'iconIdentifier': 'star',
      'parentCategoryId': null,
      'isSelectableAsActivity': false,
      'isGlobal': false,
      'createdAt': instant(t.subtract(const Duration(days: 5))),
      'userId': fakeUserId,
    }),
    _doc('$_u/activity_categories/${activityId(2)}', {
      'name': 'Zmyślona aktywność',
      'iconIdentifier': 'local_cafe',
      'isSelectableAsActivity': true,
      'isGlobal': false,
      'createdAt': instant(t.subtract(const Duration(days: 4))),
      'userId': fakeUserId,
    }),
    _doc('$_u/activity_categories/${activityId(4)}', {
      'name': 'Przykładowa aktywność podrzędna',
      'iconIdentifier': 'park',
      'parentCategoryId': activityId(2),
      'isSelectableAsActivity': true,
      'isGlobal': false,
      'createdAt': instant(t.subtract(const Duration(days: 3))),
      'userId': fakeUserId,
    }),
  ];

  Map<String, Object?> meeting(
    int n,
    String name,
    DateTime date, {
    required int weight,
    required DateTime createdAt,
    List<String> participants = const [],
    List<String> activities = const [],
    Object? notes = _absent,
  }) => _doc('$_u/meetings/${meetingId(n)}', {
    'name': name,
    'date': instant(date),
    'weight': weight,
    'participantIds': participants,
    'categoryIds': activities,
    if (!identical(notes, _absent)) 'notes': notes,
    'createdAt': instant(createdAt),
    'updatedAt': instant(createdAt.add(const Duration(hours: 2))),
    'userId': fakeUserId,
  });

  final List<Map<String, Object?>> meetings = [
    meeting(
      1,
      emojiName,
      DateTime.utc(2026, 1, 14, 23),
      weight: 3,
      createdAt: DateTime.utc(2026, 1, 15, 20, 1, 2, 3, 4),
      participants: [personId(2), personId(1), personId(3)],
      activities: [activityId(3), activityId(1)],
      notes: [
        'Zmyślona notatka pierwsza 🙂',
        'Zmyślona notatka: Zażółć gęślą jaźń',
        'Zmyślona notatka trzecia',
      ],
    ),
    meeting(
      2,
      'Wymyślone spotkanie bez nikogo',
      DateTime.utc(2026, 7, 1, 22),
      weight: 1,
      createdAt: DateTime.utc(2026, 7, 2, 21),
      activities: [activityId(2)],
      notes: ['Zmyślona notatka przy spotkaniu bez nikogo'],
    ),
    meeting(
      3,
      'Testowe spotkanie z arkusza',
      DateTime.utc(2006, 3, 21),
      weight: 21,
      createdAt: DateTime.utc(2026, 3, 1, 12),
      participants: [personId(4)],
      activities: [activityId(4)],
      notes: <String>[],
    ),
    meeting(
      4,
      'Testowe spotkanie o dowolnej porze',
      DateTime.utc(2025, 5, 10, 13, 45, 12, 345, 678),
      weight: 8,
      createdAt: DateTime.utc(2025, 5, 10, 20),
      participants: [personId(5)],
      activities: [activityId(1)],
      notes: null,
    ),
    // The same createdAt as meeting 6 — legacy_id decides (ADR-001).
    meeting(
      5,
      fiftyCharacterName,
      DateTime.utc(2026, 3, 29, 1),
      weight: 13,
      createdAt: DateTime.utc(2026, 3, 1, 12),
      activities: [activityId(2)],
    ),
    meeting(
      6,
      'Przykładowe spotkanie zaplanowane',
      DateTime.utc(2027, 4, 16, 22),
      weight: 5,
      createdAt: DateTime.utc(2026, 3, 1, 12),
      participants: [personId(1)],
      activities: [activityId(1)],
    ),
  ];

  final List<Map<String, Object?>> groups = [
    _doc('$_u/friend_groups/${groupId(1)}', {
      'name': 'Testowa grupa',
      'iconIdentifier': 'group_work',
      'personIds': [personId(3), personId(1), personId(5)],
      'createdAt': instant(t.add(const Duration(days: 40))),
      'userId': fakeUserId,
    }),
    _doc('$_u/friend_groups/${groupId(2)}', {
      'name': 'Zmyślona grupa',
      'iconIdentifier': 'family_restroom',
      'personIds': [personId(4)],
      'createdAt': instant(t.add(const Duration(days: 41))),
      'userId': fakeUserId,
    }),
  ];

  final Map<String, Object?> copy = {
    'startedAt': '2026-12-14T20:00:00.000Z',
    'finishedAt': '2026-12-14T20:01:00.000Z',
    'project': 'testowy-projekt',
    'user': {
      'path': _u,
      'exists': true,
      'createTime': '2026-12-14T20:00:00.000000Z',
      'updateTime': '2026-12-14T20:00:00.000000Z',
      'data': {'onboardingCompletedAt': instant(t)},
      'collections': {
        'activity_categories': activities,
        'friend_groups': groups,
        'meetings': meetings,
        'persons': persons,
        'sharing_tokens': [
          _doc('$_u/sharing_tokens/TestowyToken00000001', {
            'token': 'testowy-token',
            'isUsed': false,
            'createdAt': instant(t),
            'expiresAt': instant(t.add(const Duration(days: 1))),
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
      'users/*/persons/*/catch_up_topics/*': 3,
      'users/*/sharing_tokens/*': 1,
    },
  };
  return jsonDecode(jsonEncode(copy)) as Map<String, Object?>;
}

const Object _absent = Object();

// Access to the parts of a fresh copy, for tests that change one thing.

Map<String, Object?> collections(Map<String, Object?> copy) =>
    (copy['user']! as Map<String, Object?>)['collections']!
        as Map<String, Object?>;

List<Object?> documents(Map<String, Object?> copy, String collection) =>
    collections(copy)[collection]! as List<Object?>;

Map<String, Object?> document(
  Map<String, Object?> copy,
  String collection,
  String legacyId,
) => documents(copy, collection).cast<Map<String, Object?>>().singleWhere(
  (d) => (d['path']! as String).endsWith('/$legacyId'),
);

Map<String, Object?> data(
  Map<String, Object?> copy,
  String collection,
  String legacyId,
) => document(copy, collection, legacyId)['data']! as Map<String, Object?>;

Map<String, Object?> topicData(
  Map<String, Object?> copy,
  int person,
  int topic,
) =>
    ((document(copy, 'persons', personId(person))['collections']!
                    as Map<String, Object?>)['catch_up_topics']!
                as List<Object?>)
            .cast<Map<String, Object?>>()
            .singleWhere(
              (d) => (d['path']! as String).endsWith('/${topicId(topic)}'),
            )['data']!
        as Map<String, Object?>;
