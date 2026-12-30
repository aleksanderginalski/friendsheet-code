import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

// ISSUE-003: schema v1 (vault 04_ARCHITECTURE/data-model.md). Made-up people and meetings only — names from the stems
// "Wymyśl-" and "Testow-" (personal-data.md).

final DateTime _at = DateTime.fromMicrosecondsSinceEpoch(
  1765745622123456,
  isUtc: true,
);

FriendsheetDatabase _memory() {
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  addTearDown(db.close);
  return db;
}

Future<int> _person(
  FriendsheetDatabase db, {
  String first = 'Wymyślona',
  String? last = 'Testowska',
  String? legacyId,
}) => db
    .into(db.persons)
    .insert(
      PersonsCompanion.insert(
        firstName: first,
        lastName: Value(last),
        legacyId: Value(legacyId),
        createdAt: _at,
      ),
    );

Future<int> _meeting(
  FriendsheetDatabase db, {
  String day = '2026-12-14',
  String? legacyId,
}) => db
    .into(db.meetings)
    .insert(
      MeetingsCompanion.insert(
        name: 'Wymyślone spotkanie',
        day: day,
        weight: 3,
        createdAt: _at,
        updatedAt: _at,
        legacyId: Value(legacyId),
      ),
    );

Future<int> _activity(
  FriendsheetDatabase db, {
  String? legacyId,
  int? parentId,
}) => db
    .into(db.activities)
    .insert(
      ActivitiesCompanion.insert(
        name: 'Wymyślona aktywność',
        icon: 'testowa_ikona',
        isSelectable: true,
        createdAt: _at,
        legacyId: Value(legacyId),
        parentId: Value(parentId),
      ),
    );

Future<int> _group(FriendsheetDatabase db, {String? legacyId}) => db
    .into(db.friendGroups)
    .insert(
      FriendGroupsCompanion.insert(
        name: 'Wymyślona grupa',
        legacyId: Value(legacyId),
      ),
    );

Future<int> _topic(FriendsheetDatabase db, {String? legacyId}) => db
    .into(db.topics)
    .insert(
      TopicsCompanion.insert(
        content: 'Testowy temat',
        createdAt: _at,
        legacyId: Value(legacyId),
      ),
    );

final Matcher _refused = throwsA(isA<sqlite.SqliteException>());

Future<int> _scalar(FriendsheetDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).data.values.single! as int;

void main() {
  group('opening', () {
    test(
      'a new database has user_version 2, the 16 tables and 2 indexes of the model, foreign keys on',
      () async {
        final FriendsheetDatabase db = _memory();

        expect(await _scalar(db, 'PRAGMA user_version'), 2);
        expect(await _scalar(db, 'PRAGMA foreign_keys'), 1);
        final List<String> tables =
            (await db
                    .customSelect(
                      "SELECT name FROM sqlite_master WHERE type = 'table' "
                      "AND name NOT LIKE 'sqlite_%' ORDER BY name",
                    )
                    .get())
                .map((r) => r.read<String>('name'))
                .toList();
        expect(tables, [
          'activities',
          'avatars',
          'friend_groups',
          'group_members',
          'media',
          'meeting_activities',
          'meeting_media',
          'meeting_persons',
          'meetings',
          'nicknames',
          'notes',
          'pairs',
          'person_media',
          'persons',
          'topic_persons',
          'topics',
        ]);
        final List<String> indexes =
            (await db
                    .customSelect(
                      "SELECT name FROM sqlite_master WHERE type = 'index' "
                      "AND name NOT LIKE 'sqlite_%' ORDER BY name",
                    )
                    .get())
                .map((r) => r.read<String>('name'))
                .toList();
        expect(indexes, ['meeting_persons_person', 'meetings_day']);
      },
    );

    group('on a file', () {
      late Directory dir;
      late File file;

      setUp(() {
        dir = Directory.systemTemp.createTempSync('friendsheet_qa_');
        file = File('${dir.path}/friendsheet.db');
      });

      tearDown(() => dir.deleteSync(recursive: true));

      test(
        'a database newer than the app does not open, and its rows and version stay',
        () async {
          final sqlite.Database raw = sqlite.sqlite3.open(file.path)
            ..execute('CREATE TABLE sentinel (x TEXT)')
            ..execute("INSERT INTO sentinel VALUES ('wiersz kontrolny')")
            ..execute('PRAGMA user_version = 3');
          raw.close();

          final FriendsheetDatabase db = FriendsheetDatabase(
            NativeDatabase(file),
          );
          await expectLater(
            db.customSelect('SELECT 1').get(),
            throwsA(isA<StateError>()),
          );
          await db.close();

          final sqlite.Database after = sqlite.sqlite3.open(file.path);
          try {
            expect(after.select('PRAGMA user_version').single.values.single, 3);
            expect(
              after.select('SELECT x FROM sentinel').single['x'],
              'wiersz kontrolny',
            );
            expect(
              after.select(
                "SELECT name FROM sqlite_master WHERE name = 'meetings'",
              ),
              isEmpty,
            );
          } finally {
            after.close();
          }
        },
      );

      test(
        'a creation that fails at its last step leaves no table of the model behind',
        () async {
          // The last thing created is the index meeting_persons_person (indexes come after the tables, and drift
          // creates them without IF NOT EXISTS). An object of that name already in the file makes that step fail after
          // all 16 tables were created — the transaction must take them back.
          final sqlite.Database raw = sqlite.sqlite3.open(file.path)
            ..execute('CREATE TABLE sentinel (x TEXT)')
            ..execute('CREATE INDEX meeting_persons_person ON sentinel (x)');
          raw.close();

          final FriendsheetDatabase db = FriendsheetDatabase(
            NativeDatabase(file),
          );
          await expectLater(
            db.customSelect('SELECT 1').get(),
            throwsA(anything),
          );
          await db.close();

          final sqlite.Database after = sqlite.sqlite3.open(file.path);
          try {
            expect(after.select('PRAGMA user_version').single.values.single, 0);
            expect(
              after
                  .select(
                    "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name",
                  )
                  .map((r) => r['name'])
                  .toList(),
              ['sentinel'],
            );
          } finally {
            after.close();
          }
        },
      );

      test(
        'a created file opens again as version 2 with the same tables',
        () async {
          FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase(file));
          await _meeting(db);
          await db.close();

          db = FriendsheetDatabase(NativeDatabase(file));
          try {
            expect(await _scalar(db, 'PRAGMA user_version'), 2);
            expect(await _scalar(db, 'SELECT count(*) FROM meetings'), 1);
          } finally {
            await db.close();
          }
        },
      );
    });
  });

  group('AC-2: every carried-over record keeps its old id', () {
    test(
      'legacy_id is unique in each of the five tables, and empty many times',
      () async {
        final FriendsheetDatabase db = _memory();
        final Map<String, Future<int> Function(String?)> inserts = {
          'meetings': (id) => _meeting(db, legacyId: id),
          'persons': (id) => _person(db, legacyId: id),
          'activities': (id) => _activity(db, legacyId: id),
          'friend_groups': (id) => _group(db, legacyId: id),
          'topics': (id) => _topic(db, legacyId: id),
        };
        for (final MapEntry<String, Future<int> Function(String?)> e
            in inserts.entries) {
          await e.value('TestowyId00000000001');
          await expectLater(
            e.value('TestowyId00000000001'),
            _refused,
            reason: e.key,
          );
          await e.value(null);
          await e.value(null);
          expect(
            await _scalar(
              db,
              'SELECT count(*) FROM ${e.key} WHERE legacy_id IS NULL',
            ),
            2,
            reason: e.key,
          );
        }
      },
    );

    test(
      'a note and a nickname are found by their parent and place: the same place twice is refused',
      () async {
        final FriendsheetDatabase db = _memory();
        final int meeting = await _meeting(
          db,
          legacyId: 'TestowyId00000000002',
        );
        final int person = await _person(db);

        await db
            .into(db.notes)
            .insert(
              NotesCompanion.insert(
                meetingId: meeting,
                position: 0,
                content: 'Pierwsza',
              ),
            );
        await expectLater(
          db
              .into(db.notes)
              .insert(
                NotesCompanion.insert(
                  meetingId: meeting,
                  position: 0,
                  content: 'Druga',
                ),
              ),
          _refused,
        );
        await db
            .into(db.nicknames)
            .insert(
              NicknamesCompanion.insert(
                personId: person,
                position: 0,
                content: 'Zmyślka',
              ),
            );
        await expectLater(
          db
              .into(db.nicknames)
              .insert(
                NicknamesCompanion.insert(
                  personId: person,
                  position: 0,
                  content: 'Wymyślka',
                ),
              ),
          _refused,
        );
      },
    );
  });

  group('AC-3: a note is its own record with an order', () {
    test(
      'three notes come back in their order, Polish letters and emoji unchanged',
      () async {
        final FriendsheetDatabase db = _memory();
        final int meeting = await _meeting(db);
        const List<String> texts = [
          'Zażółć gęślą jaźń',
          'Wymyślona notatka 🎉🧁',
          'ŹDŹBŁO, ćma i łódź — „cudzysłów”',
        ];
        // Written backwards, so the order comes from position, not from the insert.
        for (int i = texts.length - 1; i >= 0; i--) {
          await db
              .into(db.notes)
              .insert(
                NotesCompanion.insert(
                  meetingId: meeting,
                  position: i,
                  content: texts[i],
                ),
              );
        }
        final List<Note> back =
            await (db.select(db.notes)
                  ..where((n) => n.meetingId.equals(meeting))
                  ..orderBy([(n) => OrderingTerm(expression: n.position)]))
                .get();
        expect(back.map((n) => n.content).toList(), texts);
      },
    );

    test('a meeting has any number of notes, and none', () async {
      final FriendsheetDatabase db = _memory();
      final int empty = await _meeting(db);
      final int full = await _meeting(db);
      for (int i = 0; i < 34; i++) {
        await db
            .into(db.notes)
            .insert(
              NotesCompanion.insert(
                meetingId: full,
                position: i,
                content: 'Testowa $i',
              ),
            );
      }
      expect(
        await _scalar(
          db,
          'SELECT count(*) FROM notes WHERE meeting_id = $full',
        ),
        34,
      );
      expect(
        await _scalar(
          db,
          'SELECT count(*) FROM notes WHERE meeting_id = $empty',
        ),
        0,
      );
    });
  });

  group('AC-4: photos have their place at a meeting and a person', () {
    test(
      'one photo at a meeting and at two people; twice at one meeting refused',
      () async {
        final FriendsheetDatabase db = _memory();
        final int meeting = await _meeting(db);
        final int a = await _person(db);
        final int b = await _person(db, first: 'Wymyślony', last: 'Testowski');
        final int photo = await db
            .into(db.media)
            .insert(MediaCompanion.insert(relativePath: 'zdjecia/testowe.jpg'));

        await db
            .into(db.meetingMedia)
            .insert(
              MeetingMediaCompanion.insert(
                meetingId: meeting,
                mediaId: photo,
                position: 0,
              ),
            );
        await db
            .into(db.personMedia)
            .insert(
              PersonMediaCompanion.insert(
                personId: a,
                mediaId: photo,
                position: 0,
              ),
            );
        await db
            .into(db.personMedia)
            .insert(
              PersonMediaCompanion.insert(
                personId: b,
                mediaId: photo,
                position: 0,
              ),
            );

        expect(await _scalar(db, 'SELECT count(*) FROM media'), 1);
        expect(
          await _scalar(
            db,
            'SELECT count(*) FROM person_media WHERE media_id = $photo',
          ),
          2,
        );
        await expectLater(
          db
              .into(db.meetingMedia)
              .insert(
                MeetingMediaCompanion.insert(
                  meetingId: meeting,
                  mediaId: photo,
                  position: 1,
                ),
              ),
          _refused,
        );
        await expectLater(
          db
              .into(db.media)
              .insert(
                MediaCompanion.insert(relativePath: 'zdjecia/testowe.jpg'),
              ),
          _refused,
          reason: 'one file, one record',
        );
      },
    );
  });

  group('the shape of the old data fits', () {
    test(
      'a link to a missing record is refused: foreign keys are on',
      () async {
        final FriendsheetDatabase db = _memory();
        final int meeting = await _meeting(db);
        await expectLater(
          db
              .into(db.meetingPersons)
              .insert(
                MeetingPersonsCompanion.insert(
                  meetingId: meeting,
                  personId: 999,
                  position: 0,
                ),
              ),
          _refused,
        );
      },
    );

    test(
      'a meeting without participants is valid (17 in the old data)',
      () async {
        final FriendsheetDatabase db = _memory();
        await _meeting(db);
        expect(await _scalar(db, 'SELECT count(*) FROM meetings'), 1);
        expect(await _scalar(db, 'SELECT count(*) FROM meeting_persons'), 0);
      },
    );

    test(
      'the day is a real calendar date in YYYY-MM-DD, the future included',
      () async {
        final FriendsheetDatabase db = _memory();
        await _meeting(db, day: '2027-04-17');
        await _meeting(db, day: '2006-03-21');
        await _meeting(db, day: '2028-02-29');
        for (final String bad in [
          '2027-02-30',
          '2027-4-17',
          '17.04.2027',
          '2027-04-17T00:00:00',
          '',
        ]) {
          await expectLater(_meeting(db, day: bad), _refused, reason: bad);
        }
      },
    );

    test('an instant keeps its microseconds and stays UTC', () async {
      final FriendsheetDatabase db = _memory();
      final int id = await _meeting(db);
      final Meeting back = await (db.select(
        db.meetings,
      )..where((m) => m.id.equals(id))).getSingle();
      expect(back.createdAt, _at);
      expect(back.createdAt.isUtc, isTrue);
      expect(back.createdAt.microsecond, 456);
      final String raw =
          (await db.customSelect('SELECT created_at FROM meetings').getSingle())
              .read<String>('created_at');
      expect(raw, endsWith('.123456Z'));
    });

    test(
      'a birthday is a month and a day, both or none, within the calendar',
      () async {
        final FriendsheetDatabase db = _memory();
        Future<int> born(int? month, int? day) => db
            .into(db.persons)
            .insert(
              PersonsCompanion.insert(
                firstName: 'Wymyślona',
                createdAt: _at,
                birthMonth: Value(month),
                birthDay: Value(day),
              ),
            );
        await born(null, null);
        await born(12, 31);
        await born(2, 29);
        await expectLater(born(5, null), _refused);
        await expectLater(born(null, 5), _refused);
        await expectLater(born(13, 1), _refused);
        await expectLater(born(0, 1), _refused);
        await expectLater(born(1, 32), _refused);
      },
    );

    test('a person without a last name is valid', () async {
      final FriendsheetDatabase db = _memory();
      final int id = await _person(db, last: null);
      final Person back = await (db.select(
        db.persons,
      )..where((p) => p.id.equals(id))).getSingle();
      expect(back.lastName, null);
    });

    test(
      'a pair is one row of two different people, lower id first, each once per column',
      () async {
        final FriendsheetDatabase db = _memory();
        final int a = await _person(db);
        final int b = await _person(db, first: 'Wymyślony');
        final int c = await _person(db, first: 'Testowy');
        Future<int> pair(int x, int y) => db
            .into(db.pairs)
            .insert(
              PairsCompanion.insert(personAId: x, personBId: y, linkedAt: _at),
            );

        await expectLater(pair(b, a), _refused, reason: 'higher id first');
        await expectLater(pair(a, a), _refused, reason: 'one person twice');
        await pair(a, b);
        await expectLater(pair(a, c), _refused, reason: 'a twice as person_a');
        expect(await _scalar(db, 'SELECT count(*) FROM pairs'), 1);
        final Pair back = await db.select(db.pairs).getSingle();
        expect(back.linkedAt, _at);
      },
    );

    test(
      'a topic may be for several people, and is archived when archived_at is set',
      () async {
        final FriendsheetDatabase db = _memory();
        final int topic = await _topic(db);
        final int a = await _person(db);
        final int b = await _person(db, first: 'Wymyślony');
        await db
            .into(db.topicPersons)
            .insert(TopicPersonsCompanion.insert(topicId: topic, personId: a));
        await db
            .into(db.topicPersons)
            .insert(TopicPersonsCompanion.insert(topicId: topic, personId: b));
        await expectLater(
          db
              .into(db.topicPersons)
              .insert(
                TopicPersonsCompanion.insert(topicId: topic, personId: a),
              ),
          _refused,
        );
        await (db.update(db.topics)..where((t) => t.id.equals(topic))).write(
          TopicsCompanion(archivedAt: Value(_at)),
        );
        expect(
          await _scalar(
            db,
            'SELECT count(*) FROM topics WHERE archived_at IS NOT NULL',
          ),
          1,
        );
      },
    );

    test(
      'activities form a tree; a meeting links activities of both levels, each once',
      () async {
        final FriendsheetDatabase db = _memory();
        final int parent = await _activity(db);
        final int child = await _activity(db, parentId: parent);
        final int meeting = await _meeting(db);
        await db
            .into(db.meetingActivities)
            .insert(
              MeetingActivitiesCompanion.insert(
                meetingId: meeting,
                activityId: parent,
                position: 0,
              ),
            );
        await db
            .into(db.meetingActivities)
            .insert(
              MeetingActivitiesCompanion.insert(
                meetingId: meeting,
                activityId: child,
                position: 1,
              ),
            );
        await expectLater(
          db
              .into(db.meetingActivities)
              .insert(
                MeetingActivitiesCompanion.insert(
                  meetingId: meeting,
                  activityId: child,
                  position: 2,
                ),
              ),
          _refused,
        );
        await expectLater(_activity(db, parentId: 999), _refused);
      },
    );

    test(
      'groups keep members in order, each person once; a person is at a meeting once',
      () async {
        final FriendsheetDatabase db = _memory();
        final int group = await _group(db);
        final int meeting = await _meeting(db);
        final List<int> people = [
          for (int i = 0; i < 3; i++) await _person(db, first: 'Testowa $i'),
        ];
        for (int i = 0; i < people.length; i++) {
          await db
              .into(db.groupMembers)
              .insert(
                GroupMembersCompanion.insert(
                  groupId: group,
                  personId: people[2 - i],
                  position: i,
                ),
              );
          await db
              .into(db.meetingPersons)
              .insert(
                MeetingPersonsCompanion.insert(
                  meetingId: meeting,
                  personId: people[2 - i],
                  position: i,
                ),
              );
        }
        final List<GroupMember> members = await (db.select(
          db.groupMembers,
        )..orderBy([(m) => OrderingTerm(expression: m.position)])).get();
        expect(
          members.map((m) => m.personId).toList(),
          people.reversed.toList(),
        );
        await expectLater(
          db
              .into(db.groupMembers)
              .insert(
                GroupMembersCompanion.insert(
                  groupId: group,
                  personId: people.first,
                  position: 3,
                ),
              ),
          _refused,
        );
        await expectLater(
          db
              .into(db.meetingPersons)
              .insert(
                MeetingPersonsCompanion.insert(
                  meetingId: meeting,
                  personId: people.first,
                  position: 3,
                ),
              ),
          _refused,
        );
      },
    );

    test(
      'deleting a person who was at a meeting is refused, not left dangling',
      () async {
        final FriendsheetDatabase db = _memory();
        final int meeting = await _meeting(db);
        final int person = await _person(db);
        await db
            .into(db.meetingPersons)
            .insert(
              MeetingPersonsCompanion.insert(
                meetingId: meeting,
                personId: person,
                position: 0,
              ),
            );
        await expectLater(
          (db.delete(db.persons)..where((p) => p.id.equals(person))).go(),
          _refused,
        );
        expect(await _scalar(db, 'SELECT count(*) FROM meeting_persons'), 1);
      },
    );
  });
}
