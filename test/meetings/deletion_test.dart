import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/meetings/deletion.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';

// ISSUE-010 condition 5: a deletion takes the meeting with its notes and links and nothing more; "Cofnij" puts the same
// rows back with the same ids — the fingerprint of before (Grobing's ADR-022). One transaction each way. Made-up data.

const List<String> _tables = [
  'meetings',
  'notes',
  'meeting_persons',
  'meeting_activities',
  'meeting_media',
  'persons',
  'nicknames',
  'activities',
];

Future<Map<String, int>> counts(FriendsheetDatabase db) async => {
  for (final String t in _tables)
    t: (await rows(db, 'SELECT COUNT(*) AS n FROM $t')).single['n']! as int,
};

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
    await db.customStatement(
      "INSERT INTO media (id, relative_path) VALUES (1, 'testowe/zdjecie.jpg')",
    );
    await db.customStatement(
      'INSERT INTO meeting_media (meeting_id, media_id, position) VALUES (${M.planszowki}, 1, 0)',
    );
  });
  tearDown(() => db.close());

  test(
    'the meeting, its 2 notes, 3 people links, 4 activity links and 1 photo link go — nothing else',
    () async {
      final Map<String, int> before = await counts(db);
      await deleteMeeting(db, M.planszowki);
      final Map<String, int> after = await counts(db);
      expect(after, {
        ...before,
        'meetings': before['meetings']! - 1,
        'notes': before['notes']! - 2,
        'meeting_persons': before['meeting_persons']! - 3,
        'meeting_activities': before['meeting_activities']! - 4,
        'meeting_media': before['meeting_media']! - 1,
      });
      expect(
        await rows(
          db,
          'SELECT COUNT(*) AS n FROM media',
        ).then((r) => r.single['n']),
        1,
        reason: 'the photo stays',
      );
    },
  );

  test(
    '"Cofnij": the same rows with the same ids — the fingerprint of before',
    () async {
      final String before = await fingerprintOf(db);
      final MeetingSnapshot taken = await deleteMeeting(db, M.planszowki);
      expect(await fingerprintOf(db), isNot(before));
      await restoreMeeting(db, taken);
      expect(await fingerprintOf(db), before);
    },
  );

  test(
    'every meeting deleted and put back: the fingerprint of before each time',
    () async {
      final String before = await fingerprintOf(db);
      for (final int id in [
        M.planszowki,
        M.spacer,
        M.bezOsob,
        M.wyjazd,
        M.kawa,
        M.obiad,
      ]) {
        await restoreMeeting(db, await deleteMeeting(db, id));
        expect(await fingerprintOf(db), before, reason: 'meeting $id');
      }
    },
  );

  for (final String step in ['links', 'meeting']) {
    test('a deletion broken after "$step": nothing deleted', () async {
      final String before = await fingerprintOf(db);
      await expectLater(
        deleteMeeting(
          db,
          M.planszowki,
          afterStep: (s) async {
            if (s == step) throw StateError('przerwane w teście');
          },
        ),
        throwsStateError,
      );
      expect(await fingerprintOf(db), before);
    });
  }

  test(
    'a meeting that is not there: MeetingNotFound, nothing written',
    () async {
      final String before = await fingerprintOf(db);
      await expectLater(
        deleteMeeting(db, 999),
        throwsA(isA<MeetingNotFound>()),
      );
      expect(await fingerprintOf(db), before);
    },
  );

  test(
    '"Cofnij" when the same id is taken meanwhile: fails and writes nothing',
    () async {
      final MeetingSnapshot taken = await deleteMeeting(db, M.obiad);
      await db.customStatement(
        'INSERT INTO meetings (id, name, day, weight, created_at, updated_at) VALUES '
        "(${M.obiad}, 'Wymyślone w międzyczasie', '2026-12-16', 3, "
        "'2026-12-16T10:00:00.000000Z', '2026-12-16T10:00:00.000000Z')",
      );
      final String before = await fingerprintOf(db);
      await expectLater(restoreMeeting(db, taken), throwsA(anything));
      expect(await fingerprintOf(db), before);
    },
  );
}
