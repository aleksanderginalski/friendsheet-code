import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/backup/age/age.dart';
import 'package:friendsheet/backup/backup_archive.dart';
import 'package:friendsheet/backup/backup_service.dart';
import 'package:friendsheet/backup/backup_settings.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/photos/photo_list.dart';
import 'package:friendsheet/photos/photo_store.dart';

import '../support/backup_fakes.dart';
import '../support/database_helpers.dart';
import '../support/fake_copy.dart';
import '../support/meeting_fixtures.dart';
import '../support/photo_fakes.dart';
import '../support/restore_fakes.dart';

// ISSUE-017 conditions 3, 6, 7, 8, 9 on the paths that existed before photos (vault ADR-005): the fingerprint with the
// photos' digests given or read natively is the same; a backup reads every photo once and its day states keep their
// fingerprints; a backup sweeps first; the import counts a photo once and goes on once photos are gone (D1 = a); the
// person's screen reads the photos of their meetings newest first (D2 = Z-b). Made-up data only.

void main() {
  late Directory dir;
  late Directory media;
  late FriendsheetDatabase db;
  late PhotoStore store;
  late DateTime now;
  late File picked;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('fs-photo-paths-');
    db = memoryDatabase();
    now = DateTime(2026, 12, 19, 20);
    picked = File('${dir.path}/wybrane.jpg')..writeAsBytesSync([0]);
  });
  tearDown(() async {
    mediaDigester = digestMediaFiles;
    await db.close();
    dir.deleteSync(recursive: true);
  });

  void storeIn(Directory mediaDir) {
    media = mediaDir;
    store = PhotoStore(
      database: db,
      mediaDir: mediaDir,
      stagingDir: Directory('${dir.path}/photos-incoming'),
      preparer: FakePreparer(),
      clock: () => now,
    );
  }

  group('the fingerprint (condition 8)', () {
    setUp(() async {
      await smallJournal(db);
      storeIn(Directory('${dir.path}/media'));
      for (int i = 0; i < 3; i++) {
        await store.add(const MeetingPhotos(M.planszowki), picked);
      }
    });

    test(
      'digests given, read by another digester or by Dart: the same fingerprint, every photo read once',
      () async {
        final String dart = (await readDataState(
          db,
          mediaDir: media,
        )).fingerprint;
        int calls = 0;
        mediaDigester = (dir, files) async {
          calls++;
          return digestMediaFiles(dir, files);
        };
        expect((await readDataState(db, mediaDir: media)).fingerprint, dart);
        expect(calls, 1);
        final Map<String, List<int>> digests = await digestMediaFiles(
          media,
          listMediaFiles(media),
        );
        expect(
          (await readDataState(
            db,
            mediaDir: media,
            mediaDigests: digests,
          )).fingerprint,
          dart,
        );
        expect(calls, 1, reason: 'given digests need no reading');
      },
    );

    test(
      '"Stan danych" counts rows; the fingerprint changes with a photo and comes back after "Cofnij"',
      () async {
        final DataState before = await readDataState(db, mediaDir: media);
        expect(before.rowCounts['media'], 3);
        expect(before.mediaFileCount, 3);
        final int id = await store.add(const PersonPhotos(P.testyna), picked);
        final DataState added = await readDataState(db, mediaDir: media);
        expect(added.fingerprint, isNot(before.fingerprint));
        expect(added.rowCounts['media'], 4);
        final PhotoDeletion d = await deletePhoto(
          db,
          const PersonPhotos(P.testyna),
          id,
        );
        await restorePhoto(db, media, d);
        expect(
          (await readDataState(db, mediaDir: media)).fingerprint,
          added.fingerprint,
        );
      },
    );
  });

  group('the backup (conditions 6, 7)', () {
    test(
      'every photo once for all fingerprints: each day state keeps its own fingerprint with this backup\'s photos',
      () async {
        await smallJournal(db);
        storeIn(Directory('${dir.path}/media'));
        await store.add(const MeetingPhotos(M.planszowki), picked);
        final File day1 = File('${dir.path}/2026-12-17.db');
        await db.customStatement('VACUUM INTO ?', [day1.path]);
        await store.add(const MeetingPhotos(M.spacer), picked);
        final File day2 = File('${dir.path}/2026-12-18.db');
        await db.customStatement('VACUUM INTO ?', [day2.path]);
        await store.add(const PersonPhotos(P.testyna), picked);
        final File snapshot = File('${dir.path}/migawka.db');
        await db.customStatement('VACUUM INTO ?', [snapshot.path]);
        final BackupManifest manifest = await writeEncryptedBackup(
          snapshot: snapshot,
          days: [
            (day: '2026-12-17', file: day1),
            (day: '2026-12-18', file: day2),
          ],
          mediaDir: media,
          recipient: X25519Identity.generate().recipient,
          output: File('${dir.path}/kopia.age'),
          createdAt: now.toUtc(),
        );
        expect(
          manifest.dataFingerprint,
          (await readDataState(db, mediaDir: media)).fingerprint,
        );
        expect(manifest.history.map((h) => h.dataFingerprint), [
          (await stateOfFile(day1, mediaDir: media)).fingerprint,
          (await stateOfFile(day2, mediaDir: media)).fingerprint,
        ]);
        expect(
          manifest.files.where((f) => f.path.startsWith(backupMediaPrefix)),
          hasLength(3),
        );
      },
    );

    test(
      'a backup sweeps first: an old file without a row is not in it, a young one and the named ones are',
      () async {
        final FakeBackupDocuments drive = FakeBackupDocuments(
          Directory('${dir.path}/drive'),
        );
        final BackupService service = backupServiceIn(
          dir,
          db,
          drive,
          clock: () => now,
        );
        final DataLocation location = DataLocation.inDirectory(
          Directory('${dir.path}/data'),
        );
        await importCopy(db, fakeCopy());
        storeIn(location.mediaDir);
        await store.add(
          PhotoOwnerOf.firstMeeting(
            (await rows(db, 'SELECT MIN(id) AS id FROM meetings')).single['id']!
                as int,
          ),
          picked,
        );
        final File old = File('${media.path}/zdjecia/stara.jpg')
          ..writeAsBytesSync([1]);
        await old.setLastModified(now.subtract(const Duration(hours: 2)));
        final File young = File('${media.path}/zdjecia/mloda.jpg')
          ..writeAsBytesSync([2]);
        await young.setLastModified(now);
        final BackupSettings? settings = await service.setUp(
          'testowe hasło z kilku słów',
        );
        expect(settings!.lastAttemptFailed, isFalse);
        expect(old.existsSync(), isFalse);
        expect(young.existsSync(), isTrue);
        final X25519Identity identity = await identityFromKeyFile(
          drive.fileFor(FakeBackupDocuments.uriOf(backupKeyFileName)),
          'testowe hasło z kilku słów',
        );
        final Directory opened = Directory('${dir.path}/o');
        await openBackupFile(
          drive.fileFor(FakeBackupDocuments.uriOf(backupFileName)),
          identity,
          opened,
        );
        expect(
          listMediaFiles(Directory('${opened.path}/media'))
              .map(
                (f) => mediaRelativePath(Directory('${opened.path}/media'), f),
              )
              .toSet(),
          {
            (await readMeetingPhotos(
              db,
              (await rows(
                    db,
                    'SELECT MIN(id) AS id FROM meetings',
                  )).single['id']!
                  as int,
            )).single.relativePath,
            'zdjecia/mloda.jpg',
          },
        );
        expect(
          manifestIn(opened).dataFingerprint,
          (await readDataState(db, mediaDir: media)).fingerprint,
        );
      },
    );
  });

  group('the import (condition 9, D1 = a)', () {
    late DataLocation location;
    late FileImportMemory memory;
    setUp(() async {
      location = DataLocation.inDirectory(Directory('${dir.path}/dane'));
      location.databaseFile.parent.createSync(recursive: true);
      memory = FileImportMemory(location);
      expect(
        (await importCopy(db, fakeCopy(), memory: memory)).imported,
        isTrue,
      );
      storeIn(location.mediaDir);
    });

    Future<int> firstMeeting() async =>
        (await rows(db, 'SELECT MIN(id) AS id FROM meetings')).single['id']!
            as int;

    test(
      'a photo added: the import refuses — "1 wpis", not one more per link — and changes nothing',
      () async {
        await store.add(MeetingPhotos(await firstMeeting()), picked);
        final String before = await memory.fingerprintOf(db);
        final ImportReport r = await importCopy(db, fakeCopy(), memory: memory);
        expect(r.imported, isFalse);
        expect(r.problems.map((p) => p.message), contains(madeHereMessage(1)));
        expect(await memory.fingerprintOf(db), before);
      },
    );

    test(
      'the photo deleted: refused until the sweep takes its file, then the import goes on',
      () async {
        final int meeting = await firstMeeting();
        final int id = await store.add(MeetingPhotos(meeting), picked);
        await deletePhoto(db, MeetingPhotos(meeting), id);
        expect(
          (await importCopy(db, fakeCopy(), memory: memory)).imported,
          isFalse,
          reason: 'the file is still in media/',
        );
        await sweepOrphanMedia(
          db,
          location.mediaDir,
          now: now.add(const Duration(hours: 2)),
        );
        expect(
          (await importCopy(db, fakeCopy(), memory: memory)).imported,
          isTrue,
        );
      },
    );

    test(
      'a deletion put back with "Cofnij" is still a photo: refused',
      () async {
        final int meeting = await firstMeeting();
        final int id = await store.add(MeetingPhotos(meeting), picked);
        await restorePhoto(
          db,
          location.mediaDir,
          await deletePhoto(db, MeetingPhotos(meeting), id),
        );
        expect(
          (await importCopy(db, fakeCopy(), memory: memory)).imported,
          isFalse,
        );
      },
    );
  });

  test(
    'Z-b: the photos of a person\'s meetings, newest meeting first, in each its order; another person\'s not',
    () async {
      await smallJournal(db);
      storeIn(Directory('${dir.path}/media'));
      final int a = await store.add(const MeetingPhotos(M.planszowki), picked);
      final int b = await store.add(const MeetingPhotos(M.kawa), picked);
      final int c = await store.add(const MeetingPhotos(M.kawa), picked);
      await store.add(const PersonPhotos(P.testyna), picked);
      final List<MeetingPhotoItem> photos = await readPersonMeetingPhotos(
        db,
        P.testyna,
      );
      final Set<int> hers = {
        for (final r in await rows(
          db,
          'SELECT meeting_id FROM meeting_persons WHERE person_id = ?',
          [P.testyna],
        ))
          r['meeting_id']! as int,
      };
      expect(photos.map((p) => p.mediaId), [
        if (hers.contains(M.kawa)) ...[b, c],
        if (hers.contains(M.planszowki)) a,
      ]);
      expect(
        photos.every((p) => p.meetingName.isNotEmpty && p.day.length == 10),
        isTrue,
      );
      expect(await readPersonMeetingPhotos(db, P.zartomir), isEmpty);
    },
  );
}

/// The owner of the first meeting of an imported copy.
abstract final class PhotoOwnerOf {
  static PhotoOwner firstMeeting(int id) => MeetingPhotos(id);
}
