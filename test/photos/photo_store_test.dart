import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/meetings/meeting_writer.dart';
import 'package:friendsheet/photos/photo_list.dart';
import 'package:friendsheet/photos/photo_preparer.dart';
import 'package:friendsheet/photos/photo_store.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/photo_fakes.dart';

// ISSUE-017 conditions 2, 4, 6 (vault ADR-005, Grobing's ADR-008 point 3): the file before the row, rows only on deletion,
// "Cofnij" with the same id and place, the sweep only for files without a row older than an hour. Made-up data, photos
// of a few bytes.

void main() {
  late FriendsheetDatabase db;
  late Directory dir;
  late Directory media;
  late Directory staging;
  late DateTime now;
  late PhotoStore store;
  late FakePreparer preparer;
  late File picked;

  Future<String> fingerprint() async =>
      (await readDataState(db, mediaDir: media)).fingerprint;

  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
    dir = Directory.systemTemp.createTempSync('fs-photos-');
    media = Directory('${dir.path}/media');
    staging = Directory('${dir.path}/photos-incoming');
    now = DateTime(2026, 12, 19, 20);
    preparer = FakePreparer();
    store = PhotoStore(
      database: db,
      mediaDir: media,
      stagingDir: staging,
      preparer: preparer,
      clock: () => now,
    );
    picked = File('${dir.path}/wybrane.jpg')..writeAsBytesSync([0]);
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  group('adding (condition 2)', () {
    test(
      'three photos: files in media/zdjecia with random names, rows in order 0, 1, 2, the time "now"',
      () async {
        final List<int> ids = [
          for (int i = 0; i < 3; i++)
            await store.add(const MeetingPhotos(M.planszowki), picked),
        ];
        final List<PhotoItem> photos = await readMeetingPhotos(
          db,
          M.planszowki,
        );
        expect(photos.map((p) => p.mediaId), ids);
        expect(
          (await rows(
            db,
            'SELECT position FROM meeting_media WHERE meeting_id = ? ORDER BY position',
            [M.planszowki],
          )).map((r) => r['position']),
          [0, 1, 2],
        );
        for (final PhotoItem p in photos) {
          expect(
            p.relativePath,
            matches(RegExp(r'^zdjecia/[0-9a-f]{32}\.jpg$')),
          );
          final File file = File('${media.path}/${p.relativePath}');
          expect(file.existsSync(), isTrue);
          expect(file.lastModifiedSync().difference(now).inSeconds.abs(), 0);
        }
        expect(staging.listSync(), isEmpty, reason: 'nothing waits after');
        expect(listMediaFiles(media), hasLength(3));
      },
    );

    test('a person\'s photos have their own order', () async {
      await store.add(const PersonPhotos(P.testyna), picked);
      await store.add(const PersonPhotos(P.testyna), picked);
      await store.add(const PersonPhotos(P.przykladek), picked);
      expect(await readPersonPhotos(db, P.testyna), hasLength(2));
      expect(
        (await rows(
          db,
          'SELECT person_id, position FROM person_media ORDER BY person_id, position',
        )).map((r) => '${r['person_id']}:${r['position']}'),
        ['${P.testyna}:0', '${P.testyna}:1', '${P.przykladek}:0'],
      );
    });

    for (final PhotoFailure reason in PhotoFailure.values) {
      test(
        'a photo that cannot be prepared (${reason.name}): its reason, no file anywhere, no row',
        () async {
          preparer.failWith = reason;
          await expectLater(
            store.add(const MeetingPhotos(M.planszowki), picked),
            throwsA(
              isA<PhotoPreparationFailed>().having(
                (e) => e.reason,
                'reason',
                reason,
              ),
            ),
          );
          expect(staging.existsSync() ? staging.listSync() : [], isEmpty);
          expect(listMediaFiles(media), isEmpty);
          expect(await readMeetingPhotos(db, M.planszowki), isEmpty);
        },
      );
    }

    test(
      'a preparer that throws anything else: "failed", nothing left',
      () async {
        preparer.throwOther = true;
        await expectLater(
          store.add(const MeetingPhotos(M.planszowki), picked),
          throwsA(
            isA<PhotoPreparationFailed>().having(
              (e) => e.reason,
              'reason',
              PhotoFailure.failed,
            ),
          ),
        );
        expect(staging.listSync(), isEmpty);
      },
    );

    test(
      'the meeting gone meanwhile: PhotoOwnerNotFound, no row; the placed file is left for the sweep',
      () async {
        await expectLater(
          store.add(const MeetingPhotos(999), picked),
          throwsA(isA<PhotoOwnerNotFound>()),
        );
        expect(
          (await rows(db, 'SELECT COUNT(*) AS n FROM media')).single['n'],
          0,
        );
        expect(listMediaFiles(media), hasLength(1));
        expect(
          await sweepOrphanMedia(
            db,
            media,
            now: now.add(const Duration(hours: 2)),
          ),
          1,
        );
      },
    );

    test(
      'interrupted between the move and the row: a file without a row, never a row without a file',
      () async {
        final File staged = await store.prepare(picked);
        await store.place(staged);
        // The app dies here.
        expect(listMediaFiles(media), hasLength(1));
        expect(
          (await rows(db, 'SELECT COUNT(*) AS n FROM media')).single['n'],
          0,
        );
      },
    );

    test('the start empties the staging directory', () async {
      final DataLocation location = DataLocation.inDirectory(dir);
      final Directory waiting = photoStagingDir(location)
        ..createSync(recursive: true);
      File('${waiting.path}/x.jpg').writeAsBytesSync([1]);
      await clearPhotoStaging(location);
      expect(waiting.existsSync(), isFalse);
    });
  });

  group('deleting and "Cofnij" (condition 4)', () {
    late List<int> ids;
    setUp(() async {
      ids = [
        for (int i = 0; i < 3; i++)
          await store.add(const MeetingPhotos(M.planszowki), picked),
      ];
    });

    test(
      'the middle photo: its link and media row go, the later one moves up, the file stays',
      () async {
        final PhotoDeletion d = await deletePhoto(
          db,
          const MeetingPhotos(M.planszowki),
          ids[1],
        );
        expect(d.position, 1);
        expect(d.media, isNotNull);
        expect(
          (await readMeetingPhotos(db, M.planszowki)).map((p) => p.mediaId),
          [ids[0], ids[2]],
        );
        expect(
          (await rows(
            db,
            'SELECT position FROM meeting_media ORDER BY position',
          )).map((r) => r['position']),
          [0, 1],
        );
        expect(listMediaFiles(media), hasLength(3), reason: 'for the sweep');
      },
    );

    test(
      'every photo deleted and put back: the fingerprint of before',
      () async {
        final String before = await fingerprint();
        for (final int id in ids) {
          final PhotoDeletion d = await deletePhoto(
            db,
            const MeetingPhotos(M.planszowki),
            id,
          );
          expect(await fingerprint(), isNot(before));
          await restorePhoto(db, media, d);
          expect(await fingerprint(), before, reason: 'photo $id');
        }
      },
    );

    test(
      '"Cofnij" when the sweep took the file: PhotoFileMissing, nothing written',
      () async {
        final PhotoDeletion d = await deletePhoto(
          db,
          const MeetingPhotos(M.planszowki),
          ids[0],
        );
        await sweepOrphanMedia(
          db,
          media,
          now: now.add(const Duration(hours: 2)),
        );
        final String after = await fingerprint();
        await expectLater(
          restorePhoto(db, media, d),
          throwsA(isA<PhotoFileMissing>()),
        );
        expect(await fingerprint(), after);
      },
    );

    test('a photo that is not there: PhotoNotFound, nothing written', () async {
      final String before = await fingerprint();
      await expectLater(
        deletePhoto(db, const MeetingPhotos(M.spacer), ids[0]),
        throwsA(isA<PhotoNotFound>()),
      );
      expect(await fingerprint(), before);
    });

    for (final String step in ['link', 'media']) {
      test('a deletion broken after "$step": nothing deleted', () async {
        final String before = await fingerprint();
        await expectLater(
          deletePhoto(
            db,
            const MeetingPhotos(M.planszowki),
            ids[0],
            afterStep: (s) async {
              if (s == step) throw StateError('przerwane w teście');
            },
          ),
          throwsStateError,
        );
        expect(await fingerprint(), before);
      });
    }

    test(
      'a photo linked to a meeting and a person: deleted at the meeting, its row stays; "Cofnij" — the same',
      () async {
        await db.customStatement(
          'INSERT INTO person_media (person_id, media_id, position) VALUES (${P.testyna}, ${ids[0]}, 0)',
        );
        final String before = await fingerprint();
        final PhotoDeletion d = await deletePhoto(
          db,
          const MeetingPhotos(M.planszowki),
          ids[0],
        );
        expect(d.media, isNull);
        expect(await readPersonPhotos(db, P.testyna), hasLength(1));
        await restorePhoto(db, media, d);
        expect(await fingerprint(), before);
      },
    );

    test(
      'a person\'s photo deleted and put back: the fingerprint of before',
      () async {
        await store.add(const PersonPhotos(P.przykladek), picked);
        final int personPhoto = (await readPersonPhotos(
          db,
          P.przykladek,
        )).single.mediaId;
        final String before = await fingerprint();
        final PhotoDeletion d = await deletePhoto(
          db,
          const PersonPhotos(P.przykladek),
          personPhoto,
        );
        expect(await readPersonPhotos(db, P.przykladek), isEmpty);
        await restorePhoto(db, media, d);
        expect(await fingerprint(), before);
      },
    );
  });

  group('the sweep (condition 6)', () {
    test(
      'an old file without a row goes, a young one stays, a file with a row never; empty folders go',
      () async {
        final int id = await store.add(
          const MeetingPhotos(M.planszowki),
          picked,
        );
        final File named = File(
          '${media.path}/${(await readMeetingPhotos(db, M.planszowki)).single.relativePath}',
        );
        await named.setLastModified(now.subtract(const Duration(days: 30)));
        final File old = File('${media.path}/zdjecia/stara.jpg')
          ..writeAsBytesSync([1]);
        await old.setLastModified(now.subtract(const Duration(minutes: 61)));
        final File young = File('${media.path}/zdjecia/mloda.jpg')
          ..writeAsBytesSync([2]);
        await young.setLastModified(now.subtract(const Duration(minutes: 59)));
        final Directory empty = Directory('${media.path}/pusty/glebiej')
          ..createSync(recursive: true);
        expect(await sweepOrphanMedia(db, media, now: now), 1);
        expect(old.existsSync(), isFalse);
        expect(young.existsSync(), isTrue);
        expect(named.existsSync(), isTrue, reason: 'photo $id has its row');
        expect(empty.existsSync(), isFalse);
        expect(Directory('${media.path}/pusty').existsSync(), isFalse);
      },
    );

    test('no media folder: nothing to do', () async {
      expect(await sweepOrphanMedia(db, Directory('${dir.path}/brak')), 0);
    });
  });

  group('photos picked on "Nowe spotkanie" (condition 1)', () {
    MeetingDraft draft(List<String> photos) => MeetingDraft(
      day: fixtureToday,
      name: 'Wymyślone ze zdjęciami',
      people: const [ExistingPerson(P.testyna)],
      activities: const [ExistingActivity(A.spacer)],
      photos: photos,
    );

    test('written with the meeting, in the row\'s order', () async {
      final List<String> placed = [
        for (int i = 0; i < 2; i++)
          await store.place(await store.prepare(picked)),
      ];
      final int id = await saveNewMeeting(db, draft(placed), now: fixtureNow);
      expect(
        (await readMeetingPhotos(db, id)).map((p) => p.relativePath),
        placed,
      );
    });

    test(
      'a save broken after the photos: no meeting and no photo row; the files are left for the sweep',
      () async {
        final List<String> placed = [
          await store.place(await store.prepare(picked)),
        ];
        final String before = await fingerprint();
        await expectLater(
          saveNewMeeting(
            db,
            draft(placed),
            now: fixtureNow,
            afterStep: (s) async {
              if (s == 'photos') throw StateError('przerwane w teście');
            },
          ),
          throwsStateError,
        );
        expect(await fingerprint(), before);
      },
    );
  });
}
