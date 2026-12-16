import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/meetings/meeting_details.dart';
import 'package:friendsheet/meetings/meeting_writer.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';

// ISSUE-010 condition 4: a correction by the rules of the write path, in one transaction, writing only what changed
// (nowe-spotkanie.md → Edit mode, E-b, E-c, E-d): every other row of the journal unchanged; `created_at`, `legacy_id`
// and the notes never; untouched links in the order of the import. Made-up data.

final DateTime correctedAt = DateTime.utc(2026, 12, 16, 21, 15, 0, 123, 456);

/// Every row of the journal except meeting [id] and its links and notes, as text.
Future<String> others(FriendsheetDatabase db, int id) async {
  final List<String> out = [];
  for (final (String table, String? column) in const [
    ('meetings', 'id'),
    ('notes', 'meeting_id'),
    ('meeting_persons', 'meeting_id'),
    ('meeting_activities', 'meeting_id'),
    ('meeting_media', 'meeting_id'),
    ('persons', null),
    ('nicknames', null),
    ('activities', null),
    ('pairs', null),
    ('friend_groups', null),
    ('group_members', null),
    ('topics', null),
    ('topic_persons', null),
  ]) {
    out.add(
      '$table: ${await rows(db, column == null ? 'SELECT * FROM $table ORDER BY 1, 2' : 'SELECT * FROM $table WHERE $column != $id ORDER BY 1, 2')}',
    );
  }
  return out.join('\n');
}

Future<Map<String, Object?>> meetingRow(FriendsheetDatabase db, int id) async =>
    (await rows(db, 'SELECT * FROM meetings WHERE id = ?', [id])).single;

Future<List<Object?>> links(
  FriendsheetDatabase db,
  String table,
  int id,
) async => [
  for (final r in await rows(
    db,
    'SELECT * FROM $table WHERE meeting_id = ? ORDER BY position',
    [id],
  ))
    r[table == 'meeting_persons' ? 'person_id' : 'activity_id'],
];

MeetingEdit same(MeetingDetails m, {String? name, String? day, int? weight}) =>
    MeetingEdit(
      day: day ?? m.day,
      name: name ?? m.name,
      weight: weight ?? m.weight,
      people: [for (final p in m.people) ExistingPerson(p.id)],
      activities: [for (final a in m.shownActivities) ExistingActivity(a.id)],
    );

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
  });
  tearDown(() => db.close());

  Future<MeetingDetails> stored(int id) async => (await readMeeting(db, id))!;

  test(
    'name, day, weight: only that row changes; updated_at = now; created_at, legacy_id and notes stay',
    () async {
      final String otherRows = await others(db, M.planszowki);
      final Map<String, Object?> before = await meetingRow(db, M.planszowki);
      final List<String> notes = (await stored(M.planszowki)).notes;
      final bool wrote = await updateMeeting(
        db,
        M.planszowki,
        same(
          await stored(M.planszowki),
          name: '  Planszówki u Testyny i Łżyny  ',
          day: '2009-06-13',
          weight: 8,
        ),
        now: correctedAt,
      );
      expect(wrote, isTrue);
      final Map<String, Object?> after = await meetingRow(db, M.planszowki);
      expect(
        after['name'],
        'Planszówki u Testyny i Łżyny',
        reason: 'a typed name is trimmed',
      );
      expect(after['day'], '2009-06-13');
      expect(after['weight'], 8);
      expect(after['created_at'], before['created_at']);
      expect(after['legacy_id'], before['legacy_id']);
      expect(after['updated_at'], isNot(before['updated_at']));
      expect(
        (await db.select(db.meetings).get())
            .firstWhere((m) => m.id == M.planszowki)
            .updatedAt,
        correctedAt,
      );
      expect((await stored(M.planszowki)).notes, notes);
      expect(await others(db, M.planszowki), otherRows);
    },
  );

  test(
    'untouched people and activities keep the import order — child, parent, child 2, parent',
    () async {
      await updateMeeting(
        db,
        M.planszowki,
        same(await stored(M.planszowki), weight: 2),
        now: correctedAt,
      );
      expect(await links(db, 'meeting_persons', M.planszowki), [
        P.testyna,
        P.przykladek,
        P.lzyna,
      ]);
      expect(await links(db, 'meeting_activities', M.planszowki), [
        A.planszowki,
        A.gry,
        A.kawa,
        A.jedzenie,
      ]);
    },
  );

  test(
    'people changed: their links rewritten in the new order from 0; the others stay',
    () async {
      final String otherRows = await others(db, M.planszowki);
      final MeetingDetails m = await stored(M.planszowki);
      await updateMeeting(
        db,
        M.planszowki,
        MeetingEdit(
          day: m.day,
          name: m.name,
          weight: m.weight,
          people: const [ExistingPerson(P.lzyna), ExistingPerson(P.testyna)],
          activities: [
            for (final a in m.shownActivities) ExistingActivity(a.id),
          ],
        ),
        now: correctedAt,
      );
      expect(await links(db, 'meeting_persons', M.planszowki), [
        P.lzyna,
        P.testyna,
      ]);
      expect(
        [
          for (final r in await rows(
            db,
            'SELECT position FROM meeting_persons WHERE meeting_id = ? ORDER BY position',
            [M.planszowki],
          ))
            r['position'],
        ],
        [0, 1],
      );
      expect(await others(db, M.planszowki), otherRows);
    },
  );

  test(
    'activities changed: each child stored with its parent again, without repeats',
    () async {
      final MeetingDetails m = await stored(M.planszowki);
      await updateMeeting(
        db,
        M.planszowki,
        MeetingEdit(
          day: m.day,
          name: m.name,
          weight: m.weight,
          people: [for (final p in m.people) ExistingPerson(p.id)],
          activities: const [
            ExistingActivity(A.kawa),
            ExistingActivity(A.obiad),
          ],
        ),
        now: correctedAt,
      );
      expect(await links(db, 'meeting_activities', M.planszowki), [
        A.kawa,
        A.jedzenie,
        A.obiad,
      ]);
    },
  );

  test(
    'an activity that cannot be chosen stays when kept; it cannot be added to another meeting',
    () async {
      final MeetingDetails none = await stored(M.bezOsob);
      expect(
        await updateMeeting(
          db,
          M.bezOsob,
          same(none, weight: 5),
          now: correctedAt,
        ),
        isTrue,
      );
      expect(await links(db, 'meeting_activities', M.bezOsob), [A.stare]);

      final MeetingDetails walk = await stored(M.spacer);
      final String before = await fingerprintOf(db);
      await expectLater(
        updateMeeting(
          db,
          M.spacer,
          MeetingEdit(
            day: walk.day,
            name: walk.name,
            weight: walk.weight,
            people: const [ExistingPerson(P.lzyna)],
            activities: const [
              ExistingActivity(A.spacer),
              ExistingActivity(A.stare),
            ],
          ),
          now: correctedAt,
        ),
        throwsA(isA<MeetingDraftRejected>()),
      );
      expect(await fingerprintOf(db), before);
    },
  );

  test(
    'E-b: a meeting without people may stay without; one with people may not lose them all',
    () async {
      expect(
        await updateMeeting(
          db,
          M.bezOsob,
          same(await stored(M.bezOsob), name: 'Bez osób, poprawione'),
          now: correctedAt,
        ),
        isTrue,
      );
      final MeetingDetails walk = await stored(M.spacer);
      final String before = await fingerprintOf(db);
      await expectLater(
        updateMeeting(
          db,
          M.spacer,
          MeetingEdit(
            day: walk.day,
            name: walk.name,
            weight: walk.weight,
            people: const [],
            activities: const [ExistingActivity(A.spacer)],
          ),
          now: correctedAt,
        ),
        throwsA(
          isA<MeetingDraftRejected>().having(
            (e) => e.problems,
            'problems',
            contains('spotkanie: brak osób'),
          ),
        ),
      );
      expect(await fingerprintOf(db), before);
    },
  );

  test(
    'E-c: nothing changed — nothing written, updated_at stays, the same fingerprint',
    () async {
      for (final int id in [
        M.planszowki,
        M.spacer,
        M.bezOsob,
        M.wyjazd,
        M.kawa,
        M.obiad,
      ]) {
        final String before = await fingerprintOf(db);
        expect(
          await updateMeeting(db, id, same(await stored(id)), now: correctedAt),
          isFalse,
          reason: 'meeting $id',
        );
        expect(await fingerprintOf(db), before, reason: 'meeting $id');
      }
    },
  );

  test(
    'an untouched name keeps the space at its start (the first version did not trim)',
    () async {
      await updateMeeting(
        db,
        M.spacer,
        same(await stored(M.spacer), weight: 5),
        now: correctedAt,
      );
      expect((await meetingRow(db, M.spacer))['name'], ' Spacer z Łżyną');
    },
  );

  test(
    'a new person and a new activity are written with the correction, in one transaction',
    () async {
      final MeetingDetails m = await stored(M.spacer);
      await updateMeeting(
        db,
        M.spacer,
        MeetingEdit(
          day: m.day,
          name: m.name,
          weight: m.weight,
          people: const [
            ExistingPerson(P.lzyna),
            NewPerson(firstName: 'Zmyślek', lastName: 'Testowski'),
          ],
          activities: const [
            ExistingActivity(A.spacer),
            NewActivity('Wymyślony bieg'),
          ],
        ),
        now: correctedAt,
      );
      final MeetingDetails after = await stored(M.spacer);
      expect(
        [for (final p in after.people) p.fullName],
        ['Łżyna Zmyślona', 'Zmyślek Testowski'],
      );
      expect(
        [for (final a in after.shownActivities) a.name],
        ['Spacer', 'Wymyślony bieg'],
      );
    },
  );

  for (final String step in ['persons', 'activities', 'meeting']) {
    test(
      'a correction broken after "$step": nothing written (the same fingerprint)',
      () async {
        final MeetingDetails m = await stored(M.planszowki);
        final String before = await fingerprintOf(db);
        await expectLater(
          updateMeeting(
            db,
            M.planszowki,
            const MeetingEdit(
              day: '2009-06-13',
              name: 'Inna nazwa',
              weight: 1,
              people: [ExistingPerson(P.lzyna)],
              activities: [ExistingActivity(A.obiad)],
            ),
            now: correctedAt,
            afterStep: (s) async {
              if (s == step) throw StateError('przerwane w teście');
            },
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
        expect(m.name, 'Planszówki u Testyny');
      },
    );
  }

  test(
    'rules broken — an empty name, a weight off the sequence, a day that is no date — nothing written',
    () async {
      final MeetingDetails m = await stored(M.planszowki);
      final String before = await fingerprintOf(db);
      for (final MeetingEdit bad in [
        same(m, name: '   '),
        same(m, weight: 4),
        same(m, day: '2027-02-30'),
      ]) {
        await expectLater(
          updateMeeting(db, M.planszowki, bad, now: correctedAt),
          throwsA(isA<MeetingDraftRejected>()),
        );
      }
      expect(await fingerprintOf(db), before);
    },
  );

  test('a meeting that is not there: rejected, nothing written', () async {
    final MeetingDetails m = await stored(M.planszowki);
    final String before = await fingerprintOf(db);
    await expectLater(
      updateMeeting(db, 999, same(m), now: correctedAt),
      throwsA(isA<MeetingDraftRejected>()),
    );
    expect(await fingerprintOf(db), before);
  });
}
