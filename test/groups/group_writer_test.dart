import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/groups/group_writer.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';

// ISSUE-013 (vault backlog/issues/ISSUE-013-pairs-groups.md, *Implementation plan* → AC → evidence): the write path of
// groups — conditions 3 (founded and renamed, D5), 4 (the people: from the group and from a person — one path; places
// 0, 1, 2… without gaps; "Cofnij"), 5 (deleted and put back) and 7 (the import refuses after each kind of change, goes
// on after "Cofnij"). Each change is one transaction: an interruption leaves the fingerprint of before. Only made-up
// people.

/// Every table whole, but `friend_groups` and `group_members` without group [g]'s rows: what a change of one group must
/// not touch (meetings and their `updated_at` included).
Future<String> othersOf(FriendsheetDatabase db, int g) async {
  final List<String> parts = [];
  for (final r in await rows(
    db,
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
  )) {
    final String t = r['name']! as String;
    final String sql = switch (t) {
      'friend_groups' =>
        'SELECT * FROM friend_groups WHERE id != $g ORDER BY id',
      'group_members' =>
        'SELECT * FROM group_members WHERE group_id != $g ORDER BY group_id, person_id',
      _ => 'SELECT * FROM $t',
    };
    parts.add('$t: ${await rows(db, sql)}');
  }
  return parts.join('\n');
}

/// The people of group [g] with their places, by place.
Future<List<(int, int)>> placesOf(FriendsheetDatabase db, int g) async => [
  for (final r in await rows(
    db,
    'SELECT person_id, position FROM group_members WHERE group_id = ? ORDER BY position',
    [g],
  ))
    (r['person_id']! as int, r['position']! as int),
];

Future<Map<String, Object?>> groupRow(FriendsheetDatabase db, int g) async =>
    (await rows(db, 'SELECT * FROM friend_groups WHERE id = ?', [g])).single;

Future<void> Function(String) failAfter(String step) => (s) async {
  if (s == step) throw StateError('przerwane po $step');
};

void main() {
  late FriendsheetDatabase db;
  final DateTime now = DateTime.utc(2026, 12, 17, 12, 0, 0, 0, 7);
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  group('condition 3: a group founded and renamed', () {
    test(
      'trimmed, created now, no legacy_id, no icon, no people; only its row',
      () async {
        final String before = await othersOf(db, -1);
        final int id = await createGroup(db, '  Wymyślona drużyna ', now: now);
        final Map<String, Object?> row = await groupRow(db, id);
        expect(row['name'], 'Wymyślona drużyna');
        expect(row['legacy_id'], isNull);
        expect(row['icon'], isNull);
        expect(
          (await (db.select(
            db.friendGroups,
          )..where((g) => g.id.equals(id))).getSingle()).createdAt,
          now,
        );
        expect(await placesOf(db, id), isEmpty);
        expect(await othersOf(db, id), before);
      },
    );

    test(
      'empty, 51 units, or the name of another group (D5: case, Polish letters, spaces aside): refused, nothing written',
      () async {
        final String before = await fingerprintOf(db);
        for (final String name in [
          '',
          '   ',
          'x' * 51,
          'zmyslona PACZKA',
          '  Zmyślona paczka ',
        ]) {
          await expectLater(
            createGroup(db, name, now: now),
            throwsA(isA<GroupRejected>()),
            reason: name,
          );
        }
        expect(await fingerprintOf(db), before);
        // 50 units is the limit itself; an emoji counts as two (as a meeting's name).
        await createGroup(db, 'x' * 50, now: now);
        await expectLater(
          createGroup(db, '${'y' * 49}😀', now: now),
          throwsA(isA<GroupRejected>()),
        );
        expect(groupNameTaken(['Zmyślona paczka'], 'ZMYSLONA paczka '), isTrue);
        expect(
          groupNameTaken(['Zmyślona paczka'], 'Zmyślona paczka 2'),
          isFalse,
        );
      },
    );

    test('interrupted after the row: nothing stays', () async {
      final String before = await fingerprintOf(db);
      await expectLater(
        createGroup(db, 'Testowa', now: now, afterStep: failAfter('group')),
        throwsStateError,
      );
      expect(await fingerprintOf(db), before);
    });

    test(
      'renamed: only the name; the same text writes nothing; an untouched imported name keeps its spaces',
      () async {
        // An imported name with spaces at its ends, as the first version kept it.
        await (db.update(
          db.friendGroups,
        )..where((g) => g.id.equals(paczkaId))).write(
          FriendGroupsCompanion(
            name: const Value(' Zmyślona paczka '),
            icon: const Value('group_work'),
            createdAt: Value(DateTime.utc(2015, 1, 1)),
          ),
        );
        final Map<String, Object?> stored = await groupRow(db, paczkaId);
        final List<(int, int)> people = await placesOf(db, paczkaId);
        final String before = await fingerprintOf(db);
        expect(await renameGroup(db, paczkaId, ' Zmyślona paczka '), isFalse);
        // Typed without the spaces it is a change: written trimmed.
        expect(await renameGroup(db, paczkaId, 'Zmyślona paczka'), isTrue);
        expect((await groupRow(db, paczkaId))['name'], 'Zmyślona paczka');
        await (db.update(
          db.friendGroups,
        )..where((g) => g.id.equals(paczkaId))).write(
          const FriendGroupsCompanion(name: Value(' Zmyślona paczka ')),
        );
        expect(await fingerprintOf(db), before);
        final String others = await othersOf(db, paczkaId);
        expect(await renameGroup(db, paczkaId, '  Testowa paczka  '), isTrue);
        final Map<String, Object?> row = await groupRow(db, paczkaId);
        expect(row['name'], 'Testowa paczka');
        for (final String column in ['id', 'legacy_id', 'icon', 'created_at']) {
          expect(row[column], stored[column], reason: column);
        }
        expect(await placesOf(db, paczkaId), people);
        expect(await othersOf(db, paczkaId), others);
      },
    );

    test(
      'renamed to another group\'s name, to empty, or a group gone: refused, nothing written',
      () async {
        final int other = await createGroup(db, 'Wymyślona drużyna', now: now);
        final String before = await fingerprintOf(db);
        for (final String name in ['WYMYSLONA druzyna', '', '  ', 'x' * 51]) {
          await expectLater(
            renameGroup(db, paczkaId, name),
            throwsA(isA<GroupRejected>()),
            reason: name,
          );
        }
        await expectLater(
          renameGroup(db, 999, 'Testowa'),
          throwsA(isA<GroupRejected>()),
        );
        expect(await fingerprintOf(db), before);
        // Its own name in another case is no repetition.
        expect(await renameGroup(db, other, 'WYMYŚLONA drużyna'), isTrue);
      },
    );
  });

  group('condition 4: the people of a group (D3 = S-a, one path)', () {
    late int g;
    setUp(() async {
      g = await createGroup(db, 'Wymyślona piątka', now: now);
      await setMembers(db, {
        g: [P.testyna, P.przykladek, P.lzyna, P.testynaZ, P.zartomir],
      });
    });

    test(
      'the second leaves, two join: the rest in its order, the new at the end, places 0–5; "Cofnij" → the same fingerprint',
      () async {
        final String before = await fingerprintOf(db);
        final String others = await othersOf(db, g);
        final MembersSnapshot? taken = await setMembers(db, {
          g: [Q.twinNick, P.testyna, P.lzyna, P.testynaZ, P.zartomir, Q.twinA],
        });
        expect(await placesOf(db, g), [
          (P.testyna, 0),
          (P.lzyna, 1),
          (P.testynaZ, 2),
          (P.zartomir, 3),
          (Q.twinNick, 4),
          (Q.twinA, 5),
        ]);
        expect(await othersOf(db, g), others, reason: 'only this group');
        await restoreMembers(db, taken!);
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'everyone taken away: an empty group stays; "Cofnij" → all back',
      () async {
        final String before = await fingerprintOf(db);
        final MembersSnapshot? taken = await setMembers(db, {g: []});
        expect(await placesOf(db, g), isEmpty);
        expect(await groupRow(db, g), isNotNull);
        await restoreMembers(db, taken!);
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'the same people again, or listed twice: nothing written (null)',
      () async {
        final String before = await fingerprintOf(db);
        expect(
          await setMembers(db, {
            g: [P.testyna, P.przykladek, P.lzyna, P.testynaZ, P.zartomir],
          }),
          isNull,
        );
        expect(
          await setMembers(db, {
            g: [
              P.testyna,
              P.testyna,
              P.przykladek,
              P.lzyna,
              P.testynaZ,
              P.zartomir,
            ],
          }),
          isNull,
        );
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'interrupted after the leaving or after the places: the fingerprint of before',
      () async {
        final String before = await fingerprintOf(db);
        for (final String step in ['left', 'placed']) {
          await expectLater(
            setMembers(db, {
              g: [P.lzyna, Q.twinB],
            }, afterStep: failAfter(step)),
            throwsStateError,
          );
          expect(await fingerprintOf(db), before, reason: step);
        }
      },
    );

    test(
      'a group or a person gone: refused, nothing written — several groups at once all or nothing',
      () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          setMembers(db, {
            999: [P.testyna],
          }),
          throwsA(isA<GroupRejected>()),
        );
        await expectLater(
          setMembers(db, {
            g: [P.testyna],
            paczkaId: [P.testyna, 999],
          }),
          throwsA(isA<GroupRejected>()),
        );
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'from a person (#R16): out of three groups, into a new one at its end; "Cofnij" → the same fingerprint',
      () async {
        final int third = await createGroup(db, 'Trzecia zmyślona', now: now);
        await setMembers(db, {
          third: [Q.twinA, P.testyna],
        });
        final int fourth = await createGroup(db, 'Czwarta zmyślona', now: now);
        await setMembers(db, {
          fourth: [Q.twinB],
        });
        // Testyna: paczka (place 0), g (0), third (1).
        final String before = await fingerprintOf(db);
        final MembersSnapshot? taken = await setPersonGroups(db, P.testyna, {
          fourth,
        });
        expect(await placesOf(db, paczkaId), [(P.lzyna, 0)]);
        expect(await placesOf(db, g), [
          (P.przykladek, 0),
          (P.lzyna, 1),
          (P.testynaZ, 2),
          (P.zartomir, 3),
        ]);
        expect(await placesOf(db, third), [(Q.twinA, 0)]);
        expect(await placesOf(db, fourth), [(Q.twinB, 0), (P.testyna, 1)]);
        await restoreMembers(db, taken!);
        expect(await fingerprintOf(db), before);
        expect(
          await setPersonGroups(db, P.testyna, {paczkaId, g, third}),
          isNull,
          reason: 'unchanged',
        );
        await expectLater(
          setPersonGroups(db, 999, {g}),
          throwsA(isA<GroupRejected>()),
        );
        expect(await fingerprintOf(db), before);
      },
    );

    test('"Cofnij" after the group went: refused, nothing written', () async {
      final MembersSnapshot? taken = await setMembers(db, {g: []});
      await deleteGroup(db, g);
      final String before = await fingerprintOf(db);
      await expectLater(
        restoreMembers(db, taken!),
        throwsA(isA<GroupRejected>()),
      );
      expect(await fingerprintOf(db), before);
    });
  });

  group('condition 5: a group deleted', () {
    test(
      'the people and their meetings stay; "Cofnij" → the same id, legacy_id, icon, date and order',
      () async {
        await (db.update(
          db.friendGroups,
        )..where((g) => g.id.equals(paczkaId))).write(
          FriendGroupsCompanion(
            icon: const Value('group_work'),
            createdAt: Value(DateTime.utc(2015, 1, 1)),
          ),
        );
        final String before = await fingerprintOf(db);
        final String others = await othersOf(db, paczkaId);
        final GroupSnapshot taken = await deleteGroup(db, paczkaId);
        expect(
          await rows(db, 'SELECT * FROM friend_groups WHERE id = ?', [
            paczkaId,
          ]),
          isEmpty,
        );
        expect(await placesOf(db, paczkaId), isEmpty);
        expect(await othersOf(db, paczkaId), others);
        await restoreGroup(db, taken);
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'interrupted after the people: everything stays; a gone group: refused; "Cofnij" onto a taken id: refused',
      () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          deleteGroup(db, paczkaId, afterStep: failAfter('members')),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
        await expectLater(deleteGroup(db, 999), throwsA(isA<GroupRejected>()));
        final GroupSnapshot taken = await deleteGroup(db, paczkaId);
        await db
            .into(db.friendGroups)
            .insert(
              FriendGroupsCompanion.insert(
                id: const Value(paczkaId),
                name: 'Zajęte miejsce',
              ),
            );
        final String occupied = await fingerprintOf(db);
        await expectLater(restoreGroup(db, taken), throwsA(anything));
        expect(await fingerprintOf(db), occupied);
      },
    );
  });

  group(
    'condition 7: the next import refuses after every kind of change (D4 = a)',
    () {
      late Directory dir;
      late FileImportMemory memory;
      late FriendsheetDatabase imported;
      late int g;
      late List<int> people;
      setUp(() async {
        dir = await Directory.systemTemp.createTemp('friendsheet_import013g_');
        memory = FileImportMemory(DataLocation.inDirectory(dir));
        imported = memoryDatabase();
        expect(
          (await importCopy(imported, fakeCopy(), memory: memory)).imported,
          isTrue,
        );
        g =
            (await rows(
                  imported,
                  'SELECT group_id FROM group_members GROUP BY group_id HAVING COUNT(*) > 1 ORDER BY group_id LIMIT 1',
                )).single['group_id']!
                as int;
        people = [
          for (final r in await rows(
            imported,
            'SELECT person_id FROM group_members WHERE group_id = ? ORDER BY position',
            [g],
          ))
            r['person_id']! as int,
        ];
      });
      tearDown(() async {
        await imported.close();
        await dir.delete(recursive: true);
      });

      Future<void> refuses({bool madeHere = false}) async {
        final String before = await fingerprintOf(imported);
        final ImportReport report = await importCopy(
          imported,
          fakeCopy(),
          memory: memory,
        );
        expect(report.imported, isFalse);
        expect(
          report.problems.map((p) => p.message),
          contains(madeHere ? madeHereMessage(1) : changedHereMessage),
        );
        expect(await fingerprintOf(imported), before);
      }

      Future<void> goesOn() async => expect(
        (await importCopy(imported, fakeCopy(), memory: memory)).imported,
        isTrue,
      );

      test('after a group founded (a record no copy holds)', () async {
        await createGroup(imported, 'Wymyślona nowa', now: now);
        await refuses(madeHere: true);
      });

      test('after a group renamed', () async {
        await renameGroup(imported, g, 'Testowa po poprawce');
        await refuses();
      });

      test('after a person added to a group', () async {
        final int outside =
            (await rows(
                  imported,
                  'SELECT id FROM persons WHERE id NOT IN (SELECT person_id FROM group_members WHERE group_id = ?) '
                  'ORDER BY id LIMIT 1',
                  [g],
                )).single['id']!
                as int;
        await setMembers(imported, {
          g: [...people, outside],
        });
        await refuses();
      });

      test(
        'after a person taken away from the group; after "Cofnij" it goes on',
        () async {
          final MembersSnapshot? taken = await setMembers(imported, {
            g: people.skip(1).toList(),
          });
          await refuses();
          await restoreMembers(imported, taken!);
          await goesOn();
        },
      );

      test(
        'after the groups of a person changed; after "Cofnij" it goes on',
        () async {
          final MembersSnapshot? taken = await setPersonGroups(
            imported,
            people.first,
            {},
          );
          await refuses();
          await restoreMembers(imported, taken!);
          await goesOn();
        },
      );

      test('after a group deleted; after "Cofnij" it goes on', () async {
        final GroupSnapshot taken = await deleteGroup(imported, g);
        await refuses();
        await restoreGroup(imported, taken);
        await goesOn();
      });
    },
  );
}
