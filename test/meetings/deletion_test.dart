import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/meetings/deletion.dart';
import 'package:friendsheet/photos/photo_store.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';

// ISSUE-010 condition 5: a deletion takes the meeting with its notes and links and nothing more; "Cofnij" puts the same
// rows back with the same ids — the fingerprint of before (Grobing's ADR-022). One transaction each way. Made-up data.
// Since ISSUE-017 (ADR-005) a photo left without any link goes with the meeting, and "Cofnij" refuses when its file is
// gone; a photo linked elsewhere too stays.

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
    'the meeting, its 2 notes, 3 people links, 4 activity links, 1 photo link and the photo left without a link go — nothing else',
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
        0,
        reason: 'no link points at the photo any more (ISSUE-017)',
      );
    },
  );

  test('a photo also at a person stays; its person link too', () async {
    await db.customStatement(
      'INSERT INTO person_media (person_id, media_id, position) VALUES (${P.testyna}, 1, 0)',
    );
    final MeetingSnapshot taken = await deleteMeeting(db, M.planszowki);
    expect(taken.photos, isEmpty);
    expect((await rows(db, 'SELECT COUNT(*) AS n FROM media')).single['n'], 1);
    expect(
      (await rows(db, 'SELECT COUNT(*) AS n FROM person_media')).single['n'],
      1,
    );
  });

  test(
    '"Cofnij" with the photo\'s file: the photo and its link back, the fingerprint of before',
    () async {
      final Directory media = Directory.systemTemp.createTempSync('fs-media-');
      addTearDown(() => media.deleteSync(recursive: true));
      File('${media.path}/testowe/zdjecie.jpg')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      final String before = await fingerprintOf(db);
      final MeetingSnapshot taken = await deleteMeeting(db, M.planszowki);
      expect(taken.photos.map((m) => m.id), [1]);
      await restoreMeeting(db, taken, mediaDir: media);
      expect(await fingerprintOf(db), before);
    },
  );

  test(
    '"Cofnij" when a sweep took the photo\'s file: PhotoFileMissing, nothing written',
    () async {
      final Directory media = Directory.systemTemp.createTempSync('fs-media-');
      addTearDown(() => media.deleteSync(recursive: true));
      final MeetingSnapshot taken = await deleteMeeting(db, M.planszowki);
      final String after = await fingerprintOf(db);
      await expectLater(
        restoreMeeting(db, taken, mediaDir: media),
        throwsA(isA<PhotoFileMissing>()),
      );
      expect(await fingerprintOf(db), after);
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

  for (final String step in ['links', 'photos', 'meeting']) {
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
