import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/meetings/meeting_rules.dart';
import 'package:friendsheet/meetings/meeting_writer.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';

// ISSUE-009 condition 4 (the rules of the model, one transaction), 5 (the data before the entry untouched) and 7 (the
// next import refuses instead of deleting what the screen added — D4 = refusal, stop #1 2026-12-16). Only made-up people.

final DateTime at = DateTime.utc(2026, 12, 16, 20, 30);

/// A small journal: two people (one with a twin name), a tree of activities (a parent not to choose, one to choose).
Future<void> journal(FriendsheetDatabase db) async {
  Future<int> person(String first, String? last) => db
      .into(db.persons)
      .insert(
        PersonsCompanion.insert(
          firstName: first,
          lastName: Value(last),
          createdAt: at,
        ),
      );
  Future<int> activity(String name, {int? parent, bool selectable = true}) => db
      .into(db.activities)
      .insert(
        ActivitiesCompanion.insert(
          name: name,
          icon: 'star',
          parentId: Value(parent),
          isSelectable: selectable,
          createdAt: at,
        ),
      );
  await person('Testyna', 'Wymyślińska'); // 1
  await person('Przykładek', 'Zmyślony'); // 2
  await person('Łżyna', 'Zmyślona'); // 3
  final int food = await activity('Jedzenie', selectable: false); // 1
  await activity('Kawa', parent: food); // 2
  await activity('Obiad', parent: food); // 3
  final int games = await activity('Gry'); // 4
  await activity('Planszówki', parent: games); // 5
}

MeetingDraft draft({
  String day = '2026-12-16',
  String name = 'Planszówki u Testyny',
  int weight = meetingDefaultWeight,
  String note = '',
  List<DraftPerson> people = const [ExistingPerson(1), ExistingPerson(2)],
  List<DraftActivity> activities = const [ExistingActivity(5)],
}) => MeetingDraft(
  day: day,
  name: name,
  weight: weight,
  note: note,
  people: people,
  activities: activities,
);

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await journal(db);
  });
  tearDown(() => db.close());

  test(
    'a meeting with its people, activities and note — in the order chosen, positions from 0, no legacy id',
    () async {
      final int id = await saveNewMeeting(
        db,
        draft(
          name: '  Planszówki u Testyny  ',
          note: '  Przykładek wygrał 🙂 zażółć gęślą jaźń  ',
          people: const [ExistingPerson(2), ExistingPerson(1)],
        ),
        now: at,
      );
      final Map<String, Object?> m = (await rows(
        db,
        'SELECT * FROM meetings WHERE id = ?',
        [id],
      )).single;
      expect(
        m['name'],
        'Planszówki u Testyny',
        reason: 'spaces at the ends cut',
      );
      expect(m['day'], '2026-12-16');
      expect(m['weight'], meetingDefaultWeight);
      expect(m['legacy_id'], isNull);
      expect(m['created_at'], m['updated_at']);
      expect(
        await rows(
          db,
          'SELECT person_id, position FROM meeting_persons WHERE meeting_id = ? ORDER BY position',
          [id],
        ),
        [
          {'person_id': 2, 'position': 0},
          {'person_id': 1, 'position': 1},
        ],
      );
      expect(
        await rows(db, 'SELECT meeting_id, position, content FROM notes'),
        [
          {
            'meeting_id': id,
            'position': 0,
            'content': 'Przykładek wygrał 🙂 zażółć gęślą jaźń',
          },
        ],
      );
    },
  );

  test(
    'a child stores its parent right after it, without repeats: child 1, parent, child 2 (the first version)',
    () async {
      final int id = await saveNewMeeting(
        db,
        draft(
          activities: const [
            ExistingActivity(2),
            ExistingActivity(3),
            ExistingActivity(4),
          ],
        ),
        now: at,
      );
      expect(
        [
          for (final r in await rows(
            db,
            'SELECT activity_id FROM meeting_activities WHERE meeting_id = ? ORDER BY position',
            [id],
          ))
            r['activity_id'],
        ],
        [2, 1, 3, 4],
      );
      // A chosen parent that a child brings too is stored once.
      final int other = await saveNewMeeting(
        db,
        draft(activities: const [ExistingActivity(4), ExistingActivity(5)]),
        now: at,
      );
      expect(
        [
          for (final r in await rows(
            db,
            'SELECT activity_id, position FROM meeting_activities WHERE meeting_id = ? ORDER BY position',
            [other],
          ))
            (r['activity_id'], r['position']),
        ],
        [(4, 0), (5, 1)],
      );
    },
  );

  test(
    'an empty note is no note; the weight and the day are kept as given',
    () async {
      final int id = await saveNewMeeting(
        db,
        draft(note: '   ', weight: 21, day: '2027-04-17'),
        now: at,
      );
      expect(
        await rows(db, 'SELECT * FROM notes WHERE meeting_id = ?', [id]),
        isEmpty,
      );
      final Map<String, Object?> m = (await rows(
        db,
        'SELECT day, weight FROM meetings WHERE id = ?',
        [id],
      )).single;
      expect(m, {'day': '2027-04-17', 'weight': 21});
    },
  );

  test(
    'a person and an activity typed on the screen are written with the meeting — first level, to choose, icon "category"',
    () async {
      final int id = await saveNewMeeting(
        db,
        draft(
          people: const [
            ExistingPerson(1),
            NewPerson(firstName: ' Wymyślek ', lastName: ' '),
            NewPerson(
              firstName: 'Testyna',
              lastName: 'Wymyślińska',
              nickname: ' Testa ',
            ),
          ],
          activities: const [NewActivity(' Kręgle testowe ')],
        ),
        now: at,
      );
      expect(
        await rows(
          db,
          'SELECT id, first_name, last_name, legacy_id FROM persons WHERE id > 3 ORDER BY id',
        ),
        [
          {
            'id': 4,
            'first_name': 'Wymyślek',
            'last_name': null,
            'legacy_id': null,
          },
          {
            'id': 5,
            'first_name': 'Testyna',
            'last_name': 'Wymyślińska',
            'legacy_id': null,
          },
        ],
      );
      expect(
        await rows(db, 'SELECT person_id, position, content FROM nicknames'),
        [
          {'person_id': 5, 'position': 0, 'content': 'Testa'},
        ],
      );
      expect(
        await rows(
          db,
          'SELECT name, icon, parent_id, is_selectable FROM activities WHERE id = 6',
        ),
        [
          {
            'name': 'Kręgle testowe',
            'icon': newActivityIcon,
            'parent_id': null,
            'is_selectable': 1,
          },
        ],
      );
      expect(
        [
          for (final r in await rows(
            db,
            'SELECT person_id FROM meeting_persons WHERE meeting_id = ? ORDER BY position',
            [id],
          ))
            r['person_id'],
        ],
        [1, 4, 5],
      );
    },
  );

  group('a rule broken: nothing is written', () {
    Future<void> rejected(MeetingDraft d, String problem) async {
      final String before = await fingerprintOf(db);
      await expectLater(
        saveNewMeeting(db, d, now: at),
        throwsA(
          isA<MeetingDraftRejected>().having(
            (e) => e.problems,
            'problems',
            contains(problem),
          ),
        ),
      );
      expect(await fingerprintOf(db), before);
      expect(await rows(db, 'SELECT COUNT(*) AS n FROM meetings'), [
        {'n': 0},
      ]);
    }

    test(
      'the name: empty after cutting spaces, longer than 50 UTF-16 units',
      () async {
        await rejected(draft(name: '   '), 'spotkanie: pusta nazwa');
        await rejected(
          draft(name: 'x' * 51),
          'spotkanie: nazwa dłuższa niż 50 znaków',
        );
        // 25 emoji of two units each = 50 units: allowed, like the import.
        expect(
          await saveNewMeeting(db, draft(name: '🙂' * 25), now: at),
          isPositive,
        );
      },
    );

    test(
      'the weight outside 1, 2, 3, 5, 8, 13, 21; a day that is no date',
      () async {
        await rejected(
          draft(weight: 4),
          'spotkanie: waga spoza 1, 2, 3, 5, 8, 13, 21',
        );
        await rejected(
          draft(day: '2027-02-30'),
          'spotkanie: dzień nie jest datą',
        );
        await rejected(
          draft(day: '16.12.2026'),
          'spotkanie: dzień nie jest datą',
        );
      },
    );

    test('no people, no activities, the same one twice', () async {
      await rejected(draft(people: const []), 'spotkanie: brak osób');
      await rejected(draft(activities: const []), 'spotkanie: brak aktywności');
      await rejected(
        draft(people: const [ExistingPerson(1), ExistingPerson(1)]),
        'spotkanie: ta sama osoba dwa razy',
      );
      await rejected(
        draft(activities: const [ExistingActivity(2), ExistingActivity(2)]),
        'spotkanie: ta sama aktywność dwa razy',
      );
    });

    test(
      'a person or an activity that is not in the journal; an activity not to choose',
      () async {
        await rejected(
          draft(people: const [ExistingPerson(99)]),
          'spotkanie: osoby nie ma w dzienniku',
        );
        await rejected(
          draft(activities: const [ExistingActivity(1)]),
          'spotkanie: aktywności nie można wybrać',
        );
      },
    );

    test(
      'a new person: an empty first name; the name of another without a nickname — case and tails aside',
      () async {
        await rejected(
          draft(people: const [NewPerson(firstName: ' ')]),
          'nowa osoba: puste imię',
        );
        await rejected(
          draft(
            people: const [NewPerson(firstName: 'lzyna', lastName: 'ZMYSLONA')],
          ),
          'nowa osoba: takie imię i nazwisko już jest, potrzebna ksywka',
        );
        await rejected(
          draft(
            people: const [
              NewPerson(firstName: 'Wymyślek', nickname: 'W1'),
              NewPerson(firstName: 'Wymyślek'),
            ],
          ),
          'nowa osoba: takie imię i nazwisko już jest, potrzebna ksywka',
        );
      },
    );

    test('a new activity with the name of one to choose', () async {
      await rejected(
        draft(activities: const [NewActivity('KAWA')]),
        'nowa aktywność: taka nazwa już jest',
      );
      await rejected(
        draft(activities: const [NewActivity(' ')]),
        'nowa aktywność: pusta nazwa',
      );
    });
  });

  for (final String step in [
    'persons',
    'activities',
    'meeting',
    'links',
    'note',
  ]) {
    test(
      'a failure half-way (after "$step") leaves the database as it was — one transaction',
      () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          saveNewMeeting(
            db,
            draft(
              note: 'Zmyślona notatka',
              people: const [
                ExistingPerson(1),
                NewPerson(firstName: 'Wymyślek'),
              ],
              activities: const [
                ExistingActivity(2),
                NewActivity('Kręgle testowe'),
              ],
            ),
            now: at,
            afterStep: (s) async {
              if (s == step) throw StateError('przerwane w teście');
            },
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
        for (final String table in [
          'meetings',
          'meeting_persons',
          'meeting_activities',
          'notes',
        ]) {
          expect(await rows(db, 'SELECT COUNT(*) AS n FROM $table'), [
            {'n': 0},
          ], reason: table);
        }
        expect(await rows(db, 'SELECT COUNT(*) AS n FROM persons'), [
          {'n': 3},
        ]);
        expect(await rows(db, 'SELECT COUNT(*) AS n FROM activities'), [
          {'n': 5},
        ]);
      },
    );
  }

  group('with the imported copy', () {
    late FriendsheetDatabase imported;
    setUp(() async {
      imported = memoryDatabase();
      expect((await importCopy(imported, fakeCopy())).problems, isEmpty);
    });
    tearDown(() => imported.close());

    /// Every row of every table, as text — to compare the data before and after.
    Future<Map<String, Set<String>>> everything(
      FriendsheetDatabase d,
    ) async => {
      for (final String table in [
        'meetings',
        'notes',
        'persons',
        'nicknames',
        'pairs',
        'meeting_persons',
        'activities',
        'meeting_activities',
        'friend_groups',
        'group_members',
        'topics',
        'topic_persons',
      ])
        table: {
          for (final r in await rows(d, 'SELECT * FROM $table')) r.toString(),
        },
    };

    test(
      'condition 5: the entry only adds rows — every row from before is there, unchanged',
      () async {
        final Map<String, Set<String>> before = await everything(imported);
        final int person =
            (await rows(
                  imported,
                  'SELECT MIN(id) AS id FROM persons',
                )).single['id']!
                as int;
        final int activity =
            (await rows(
                  imported,
                  'SELECT MIN(id) AS id FROM activities WHERE is_selectable = 1',
                )).single['id']!
                as int;
        await saveNewMeeting(
          imported,
          draft(
            note: 'Zmyślona notatka',
            people: [
              ExistingPerson(person),
              const NewPerson(firstName: 'Wymyślek', lastName: 'Testowicz'),
            ],
            activities: [
              ExistingActivity(activity),
              const NewActivity('Kręgle testowe'),
            ],
          ),
          now: at,
        );
        final Map<String, Set<String>> after = await everything(imported);
        for (final String table in before.keys) {
          expect(
            after[table]!.containsAll(before[table]!),
            isTrue,
            reason: '$table: a row changed or vanished',
          );
        }
        expect(after['meetings']!.length, before['meetings']!.length + 1);
        expect(after['persons']!.length, before['persons']!.length + 1);
        expect(after['activities']!.length, before['activities']!.length + 1);
        expect(after['notes']!.length, before['notes']!.length + 1);
      },
    );

    for (final (String what, MeetingDraft Function(int, int) entry) in [
      (
        'a meeting',
        (int p, int a) => draft(
          people: [ExistingPerson(p)],
          activities: [ExistingActivity(a)],
        ),
      ),
      (
        'a meeting with a new person only',
        (int p, int a) => draft(
          people: const [NewPerson(firstName: 'Wymyślek')],
          activities: [ExistingActivity(a)],
        ),
      ),
      (
        'a meeting with a new activity only',
        (int p, int a) => draft(
          people: [ExistingPerson(p)],
          activities: const [NewActivity('Kręgle testowe')],
        ),
      ),
    ]) {
      test(
        'condition 7 (D4 = refusal): after $what from the screen the import refuses and changes nothing',
        () async {
          final int p =
              (await rows(
                    imported,
                    'SELECT MIN(id) AS id FROM persons',
                  )).single['id']!
                  as int;
          final int a =
              (await rows(
                    imported,
                    'SELECT MIN(id) AS id FROM activities WHERE is_selectable = 1',
                  )).single['id']!
                  as int;
          await saveNewMeeting(imported, entry(p, a), now: at);
          final String before = await fingerprintOf(imported);
          final ImportReport report = await importCopy(imported, fakeCopy());
          // D5 = a (ISSUE-010): the number of records in the sentence.
          expect(
            report.problems.single.message,
            madeHereMessage(await recordsMadeInThisApp(imported)),
          );
          expect(report.problems.single.count, 1);
          expect(await fingerprintOf(imported), before);
        },
      );
    }
  });
}
