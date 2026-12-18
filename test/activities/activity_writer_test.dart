import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/activities/activity_writer.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/groups/group_writer.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/meetings/meeting_writer.dart';

import '../../tool/write_fake_copy.dart' as tool;
import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';

// ISSUE-014, writing activities (vault backlog/issues/ISSUE-014-activities.md → AC → evidence): conditions 2 (added),
// 3 (corrected), 4 (merged — D2 = a, with "Cofnij"), 5 (deleted — D1 = a, with "Cofnij"), 8 (the next import refuses
// after each kind of change) and the one name rule on "Nowe spotkanie". smallJournal: Jedzenie (cannot be chosen) with
// Kawa and Obiad; Gry with Planszówki; Spacer; Stare (cannot be chosen). Only made-up names.

final DateTime now = DateTime.utc(2026, 12, 18, 12);

void main() {
  late FriendsheetDatabase db;

  /// An imported activity without meetings or children (to delete): under Gry, icon "walk".
  const int wolne = 8;

  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
    await db
        .into(db.activities)
        .insert(
          ActivitiesCompanion.insert(
            id: const Value(wolne),
            legacyId: const Value('TestowaAktywnosc8'),
            name: 'Wymyślona wolna',
            icon: 'walk',
            parentId: const Value(A.gry),
            isSelectable: true,
            createdAt: DateTime.utc(2006, 1, 8, 20),
          ),
        );
  });
  tearDown(() => db.close());

  Future<List<int>> links(int meeting) async => [
    for (final r in await rows(
      db,
      'SELECT activity_id FROM meeting_activities WHERE meeting_id = ? ORDER BY position',
      [meeting],
    ))
      r['activity_id']! as int,
  ];
  Future<List<int>> places(int meeting) async => [
    for (final r in await rows(
      db,
      'SELECT position FROM meeting_activities WHERE meeting_id = ? ORDER BY position',
      [meeting],
    ))
      r['position']! as int,
  ];
  Future<Set<int>> holding(int activity) async => {
    for (final r in await rows(
      db,
      'SELECT meeting_id FROM meeting_activities WHERE activity_id = ?',
      [activity],
    ))
      r['meeting_id']! as int,
  };
  Future<DateTime> updated(int meeting) async => (await (db.select(
    db.meetings,
  )..where((m) => m.id.equals(meeting))).getSingle()).updatedAt;
  Future<int> bare() async =>
      (await rows(
            db,
            'SELECT COUNT(*) AS n FROM meetings m WHERE NOT EXISTS '
            '(SELECT 1 FROM meeting_activities l WHERE l.meeting_id = m.id)',
          )).single['n']!
          as int;
  Future<Activity> row(int id) =>
      (db.select(db.activities)..where((a) => a.id.equals(id))).getSingle();

  group('condition 2: an activity added', () {
    test(
      'trimmed, can be chosen, no legacy_id, created now, under a parent of the first level',
      () async {
        final String before = await fingerprintOf(db);
        final int id = await createActivity(
          db,
          '  Wymyślona nowa  ',
          icon: 'coffee',
          parentId: A.gry,
          now: now,
        );
        final Activity a = await row(id);
        expect(a.name, 'Wymyślona nowa');
        expect(a.icon, 'coffee');
        expect(a.parentId, A.gry);
        expect(a.isSelectable, isTrue);
        expect(a.legacyId, isNull);
        expect(a.createdAt, now);
        // Only its own row: without it the journal is as before (the fingerprint leaves the id counter out).
        await db.customStatement('DELETE FROM activities WHERE id = $id');
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'the default icon is "inna" (category), the first level by default',
      () async {
        final Activity a = await row(
          await createActivity(db, 'Zmyślona', now: now),
        );
        expect(a.icon, 'category');
        expect(a.parentId, isNull);
      },
    );

    test(
      'refused without a write: empty, 51 units, a repeated name (also of one that cannot be chosen, any case and '
      'Polish letters), a child as the parent, no such parent, an unknown icon',
      () async {
        final String before = await fingerprintOf(db);
        for (final Future<int> Function() attempt in [
          () => createActivity(db, '   ', now: now),
          () => createActivity(db, 'x' * 51, now: now),
          () => createActivity(db, ' STARE ', now: now),
          () => createActivity(db, 'jedzenie', now: now),
          () => createActivity(db, 'Planszowki', now: now),
          () => createActivity(db, 'Wymyślona', parentId: A.kawa, now: now),
          () => createActivity(db, 'Wymyślona', parentId: 999, now: now),
          () => createActivity(db, 'Wymyślona', icon: 'star', now: now),
        ]) {
          await expectLater(attempt(), throwsA(isA<ActivityRejected>()));
        }
        expect(await fingerprintOf(db), before);
        // 50 units is allowed.
        await createActivity(db, 'x' * 50, now: now);
      },
    );
  });

  group('condition 3: an activity corrected', () {
    test('as stored writes nothing', () async {
      final String before = await fingerprintOf(db);
      final Activity k = await row(A.kawa);
      expect(
        await updateActivity(
          db,
          A.kawa,
          name: k.name,
          icon: k.icon,
          parentId: k.parentId,
        ),
        isFalse,
      );
      expect(await fingerprintOf(db), before);
    });

    test(
      'an untouched imported name keeps its spaces; an unknown imported icon may stay; only the changed column',
      () async {
        await db.customStatement(
          "UPDATE activities SET name = ' Spacer ' WHERE id = ${A.spacer}",
        );
        expect(
          await updateActivity(
            db,
            A.spacer,
            name: ' Spacer ',
            icon: 'walk',
            parentId: null,
          ),
          isTrue,
        );
        final Activity a = await row(A.spacer);
        expect(a.name, ' Spacer ');
        expect(a.icon, 'walk');
        expect(a.legacyId, 'TestowaAktywnosc6');
        expect(a.createdAt, DateTime.utc(2006, 1, 6, 20));
        expect(a.isSelectable, isTrue);
        // A name trimmed to the stored one is no change either.
        expect(
          await updateActivity(
            db,
            A.kawa,
            name: ' Kawa ',
            icon: 'star',
            parentId: A.jedzenie,
          ),
          isFalse,
        );
      },
    );

    test(
      'a new parent: only parent_id, the meetings and their updated_at untouched (D3 = a)',
      () async {
        final List<int> before = await links(M.kawa);
        final DateTime was = await updated(M.kawa);
        await updateActivity(
          db,
          A.kawa,
          name: 'Kawa',
          icon: 'star',
          parentId: A.gry,
        );
        expect((await row(A.kawa)).parentId, A.gry);
        expect(await links(M.kawa), before);
        expect(await updated(M.kawa), was);
        // Back to the first level.
        await updateActivity(
          db,
          A.kawa,
          name: 'Kawa',
          icon: 'star',
          parentId: null,
        );
        expect((await row(A.kawa)).parentId, isNull);
      },
    );

    test(
      'refused without a write: another\'s name, a parent for one with children, itself or a child as the parent, '
      'a new unknown icon',
      () async {
        final String before = await fingerprintOf(db);
        for (final Future<bool> Function() attempt in [
          () => updateActivity(
            db,
            A.kawa,
            name: 'OBIAD',
            icon: 'star',
            parentId: A.jedzenie,
          ),
          () => updateActivity(
            db,
            A.gry,
            name: 'Gry',
            icon: 'star',
            parentId: A.jedzenie,
          ),
          () => updateActivity(
            db,
            A.spacer,
            name: 'Spacer',
            icon: 'star',
            parentId: A.spacer,
          ),
          () => updateActivity(
            db,
            A.spacer,
            name: 'Spacer',
            icon: 'star',
            parentId: A.kawa,
          ),
          () => updateActivity(
            db,
            A.spacer,
            name: 'Spacer',
            icon: 'nieznana',
            parentId: null,
          ),
        ]) {
          await expectLater(attempt(), throwsA(isA<ActivityRejected>()));
        }
        expect(await fingerprintOf(db), before);
      },
    );
  });

  group('condition 4: merging (D2 = a), "Cofnij" → the same fingerprint', () {
    late String start;
    setUp(() async {
      // A meeting with both Kawa and Obiad: merging one into the other only takes the source away there.
      await db
          .into(db.meetings)
          .insert(
            MeetingsCompanion.insert(
              id: const Value(7),
              name: 'Wymyślona kolacja',
              day: '2026-10-10',
              weight: 3,
              createdAt: DateTime.utc(2026, 10, 10, 20),
              updatedAt: DateTime.utc(2026, 10, 10, 20),
            ),
          );
      for (final (int i, int a) in [
        (0, A.obiad),
        (1, A.jedzenie),
        (2, A.kawa),
      ]) {
        await db
            .into(db.meetingActivities)
            .insert(
              MeetingActivitiesCompanion.insert(
                meetingId: 7,
                activityId: a,
                position: i,
              ),
            );
      }
      start = await fingerprintOf(db);
    });

    test(
      'the target takes the source\'s place; where the target is, the source just leaves; the union; places 0, 1, 2…',
      () async {
        final Set<int> union = {
          ...await holding(A.obiad),
          ...await holding(A.kawa),
        };
        final MergeSnapshot taken = await mergeActivity(
          db,
          A.kawa,
          A.obiad,
          now: now,
        );
        expect(taken.meetingCount, 3);
        expect(await links(M.kawa), [A.obiad, A.jedzenie]);
        expect(await links(M.planszowki), [
          A.planszowki,
          A.gry,
          A.obiad,
          A.jedzenie,
        ]);
        expect(await links(7), [A.obiad, A.jedzenie]);
        expect(await holding(A.obiad), union);
        for (final int m in [M.kawa, M.planszowki, 7]) {
          expect(await places(m), [
            for (int i = 0; i < (await links(m)).length; i++) i,
          ]);
          expect(
            await updated(m),
            now,
            reason: 'a merge is a change of the meeting',
          );
        }
        expect(await updated(M.obiad), DateTime.utc(2026, 11, 3, 20));
        expect(
          await rows(db, 'SELECT 1 FROM activities WHERE id = ?', [A.kawa]),
          isEmpty,
        );
        expect(await bare(), 0);
        await restoreMerge(db, taken);
        expect(await fingerprintOf(db), start);
      },
    );

    test(
      'a target of the second level brings its parent right after it where it is missing (D2 = a)',
      () async {
        final MergeSnapshot taken = await mergeActivity(
          db,
          A.spacer,
          A.planszowki,
          now: now,
        );
        expect(await links(M.spacer), [A.planszowki, A.gry]);
        expect(await links(M.wyjazd), [A.planszowki, A.gry]);
        await restoreMerge(db, taken);
        expect(await fingerprintOf(db), start);
      },
    );

    test(
      'a child into its own parent: the child leaves, nothing else',
      () async {
        final MergeSnapshot taken = await mergeActivity(
          db,
          A.kawa,
          A.jedzenie,
          now: now,
        );
        expect(await links(M.kawa), [A.jedzenie]);
        expect(await links(M.planszowki), [A.planszowki, A.gry, A.jedzenie]);
        expect(await bare(), 0);
        await restoreMerge(db, taken);
        expect(await fingerprintOf(db), start);
      },
    );

    test(
      'the source alone in a meeting: the meeting keeps an activity (Stare → Spacer)',
      () async {
        final MergeSnapshot taken = await mergeActivity(
          db,
          A.stare,
          A.spacer,
          now: now,
        );
        expect(await links(M.bezOsob), [A.spacer]);
        expect(await bare(), 0);
        await restoreMerge(db, taken);
        expect(await fingerprintOf(db), start);
      },
    );

    test(
      'refused without a write: a source with children, the same one, one that is not there',
      () async {
        for (final (int s, int t) in [
          (A.gry, A.spacer),
          (A.kawa, A.kawa),
          (A.kawa, 999),
          (999, A.kawa),
        ]) {
          await expectLater(
            mergeActivity(db, s, t, now: now),
            throwsA(isA<ActivityRejected>()),
          );
        }
        expect(await fingerprintOf(db), start);
      },
    );

    test('interrupted half-way: nothing written', () async {
      for (final String step in ['meeting', 'source']) {
        await expectLater(
          mergeActivity(
            db,
            A.kawa,
            A.obiad,
            now: now,
            afterStep: (s) async {
              if (s == step) throw StateError('przerwane');
            },
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), start, reason: step);
      }
    });

    test(
      '"Cofnij" after the meeting was changed meanwhile keeps its newer updated_at; an id taken meanwhile → refused, nothing written',
      () async {
        MergeSnapshot taken = await mergeActivity(
          db,
          A.kawa,
          A.obiad,
          now: now,
        );
        final DateTime later = DateTime.utc(2026, 12, 18, 13);
        await (db.update(db.meetings)..where((m) => m.id.equals(M.kawa))).write(
          MeetingsCompanion(updatedAt: Value(later)),
        );
        await restoreMerge(db, taken);
        expect(await updated(M.kawa), later);
        expect(await updated(M.planszowki), DateTime.utc(2009, 6, 12, 20));

        taken = await mergeActivity(db, A.kawa, A.obiad, now: now);
        await db
            .into(db.activities)
            .insert(
              ActivitiesCompanion.insert(
                id: const Value(A.kawa),
                name: 'Zajęte miejsce',
                icon: 'category',
                isSelectable: true,
                createdAt: now,
              ),
            );
        final String occupied = await fingerprintOf(db);
        await expectLater(restoreMerge(db, taken), throwsA(anything));
        expect(await fingerprintOf(db), occupied);
      },
    );
  });

  group('condition 5: deleting (D1 = a)', () {
    test(
      'one without meetings and children: its row only; "Cofnij" → the same id, legacy_id, icon, parent, created_at',
      () async {
        final String start = await fingerprintOf(db);
        final ActivitySnapshot taken = await deleteActivity(db, wolne);
        expect(
          await rows(db, 'SELECT 1 FROM activities WHERE id = ?', [wolne]),
          isEmpty,
        );
        await restoreActivity(db, taken);
        final Activity a = await row(wolne);
        expect(a.legacyId, 'TestowaAktywnosc8');
        expect(a.parentId, A.gry);
        expect(a.icon, 'walk');
        expect(await fingerprintOf(db), start);
      },
    );

    test(
      'refused without a write: one with meetings, one with children, one that is not there; "Cofnij" into a taken id',
      () async {
        final String start = await fingerprintOf(db);
        for (final int id in [A.spacer, A.gry, A.jedzenie, 999]) {
          await expectLater(
            deleteActivity(db, id),
            throwsA(isA<ActivityRejected>()),
          );
        }
        expect(await fingerprintOf(db), start);
        final ActivitySnapshot taken = await deleteActivity(db, wolne);
        await createActivity(db, 'Wymyślona zastępczyni', now: now);
        await db.customStatement(
          'UPDATE activities SET id = $wolne WHERE name = \'Wymyślona zastępczyni\'',
        );
        final String occupied = await fingerprintOf(db);
        await expectLater(restoreActivity(db, taken), throwsA(anything));
        expect(await fingerprintOf(db), occupied);
      },
    );
  });

  group('"Nowe spotkanie": a new activity repeats no name (ISSUE-014)', () {
    MeetingDraft draft(String activity) => MeetingDraft(
      day: fixtureToday,
      name: 'Wymyślone spotkanie',
      weight: 3,
      note: '',
      people: const [ExistingPerson(P.testyna)],
      activities: [NewActivity(activity)],
    );

    test(
      'the name of one that cannot be chosen is refused now — any case and Polish letters',
      () async {
        for (final String name in ['Stare', 'JEDZENIE', 'jedzenie ']) {
          await expectLater(
            saveNewMeeting(db, draft(name), now: now),
            throwsA(isA<MeetingDraftRejected>()),
          );
        }
        expect(
          await saveNewMeeting(db, draft('Zmyślona nowa'), now: now),
          isPositive,
        );
      },
    );
  });

  group(
    'condition 8: the next import refuses after every kind of change (D4 = a)',
    () {
      late Directory dir;
      late FileImportMemory memory;
      late FriendsheetDatabase imported;
      setUp(() async {
        dir = await Directory.systemTemp.createTemp('friendsheet_import014_');
        memory = FileImportMemory(DataLocation.inDirectory(dir));
        imported = memoryDatabase();
        expect(
          (await importCopy(
            imported,
            tool.showcaseFakeCopy(),
            memory: memory,
          )).imported,
          isTrue,
        );
      });
      tearDown(() async {
        await imported.close();
        await dir.delete(recursive: true);
      });

      Future<int> idOf(String name) async =>
          (await rows(imported, 'SELECT id FROM activities WHERE name = ?', [
                name,
              ])).single['id']!
              as int;

      Future<void> refuses({int madeHere = 0}) async {
        final String before = await fingerprintOf(imported);
        final ImportReport report = await importCopy(
          imported,
          tool.showcaseFakeCopy(),
          memory: memory,
        );
        expect(report.imported, isFalse);
        expect(
          report.problems.map((p) => p.message),
          contains(
            madeHere > 0 ? madeHereMessage(madeHere) : changedHereMessage,
          ),
        );
        expect(await fingerprintOf(imported), before);
      }

      Future<void> goesOn() async => expect(
        (await importCopy(
          imported,
          tool.showcaseFakeCopy(),
          memory: memory,
        )).imported,
        isTrue,
      );

      test('after an activity added (a record no copy holds)', () async {
        await createActivity(imported, 'Wymyślona nowa', now: now);
        await refuses(madeHere: 1);
      });

      test('after a name corrected', () async {
        final int id = await idOf('Kawa');
        await updateActivity(
          imported,
          id,
          name: 'Testowa kawa',
          icon: 'coffee',
          parentId: (await (imported.select(
            imported.activities,
          )..where((a) => a.id.equals(id))).getSingle()).parentId,
        );
        await refuses();
      });

      test('after an icon changed', () async {
        final int id = await idOf('Spacer');
        await updateActivity(
          imported,
          id,
          name: 'Spacer',
          icon: 'running',
          parentId: null,
        );
        await refuses();
      });

      test('after a parent changed', () async {
        await updateActivity(
          imported,
          await idOf('Kawa'),
          name: 'Kawa',
          icon: 'coffee',
          parentId: await idOf('Sport'),
        );
        await refuses();
      });

      test('after a merge; after its "Cofnij" the import goes on', () async {
        final MergeSnapshot taken = await mergeActivity(
          imported,
          await idOf('Kawa na mieście'),
          await idOf('Kawa'),
          now: now,
        );
        await refuses();
        await restoreMerge(imported, taken);
        await goesOn();
      });

      test('after a deletion; after its "Cofnij" the import goes on', () async {
        final ActivitySnapshot taken = await deleteActivity(
          imported,
          await idOf('Wymyślona gra'),
        );
        await refuses();
        await restoreActivity(imported, taken);
        await goesOn();
      });

      test('after a group\'s icon changed (#G8a)', () async {
        final int g =
            (await rows(
                  imported,
                  'SELECT id FROM friend_groups ORDER BY id LIMIT 1',
                )).single['id']!
                as int;
        final String name =
            (await rows(
                  imported,
                  'SELECT name FROM friend_groups WHERE id = ?',
                  [g],
                )).single['name']!
                as String;
        await updateGroup(imported, g, name, icon: 'game');
        await refuses();
      });
    },
  );
}
