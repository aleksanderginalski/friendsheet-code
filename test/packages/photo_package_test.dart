import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/backup/tar_writer.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/packages/photo_package.dart';
import 'package:friendsheet/packages/photo_package_loader.dart';
import 'package:friendsheet/photos/jpeg_header.dart';
import 'package:friendsheet/photos/photo_list.dart';
import 'package:friendsheet/photos/photo_store.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/package_fixtures.dart';

// ISSUE-018: the package from the computer (vault ADR-006) — read whole or refused whole, added in one transaction,
// recognised the second time, taken back with "Cofnij". Made-up photos and people.
void main() {
  late Directory dir;
  late Directory mediaDir;
  late Directory staging;
  late FriendsheetDatabase db;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('friendsheet_paczka_');
    mediaDir = Directory('${dir.path}/media');
    staging = Directory('${dir.path}/photos-incoming/paczka');
    db = memoryDatabase();
    await smallJournal(db);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  const String first = 'TestoweSpotkanie1', second = 'TestoweSpotkanie2';

  Future<String> fingerprint() async =>
      (await readDataState(db, mediaDir: mediaDir)).fingerprint;

  Future<void> refused(
    File file,
    PackageProblem problem, {
    int? maxBytes,
  }) async {
    await expectLater(
      openPhotoPackage(file, staging, maxBytes: maxBytes ?? packageMaxBytes),
      throwsA(
        isA<PackageRefused>().having((e) => e.problem, 'problem', problem),
      ),
    );
    expect(staging.existsSync(), isFalse, reason: 'nothing unpacked stays');
  }

  /// A package put together by hand, to break one thing in it.
  Future<File> raw(
    Object? manifest,
    Map<String, List<int>> files, {
    bool end = true,
  }) async {
    final DateTime at = DateTime.utc(2026);
    final BytesBuilder out = BytesBuilder();
    void entry(String path, List<int> bytes) => out
      ..add(tarFileHeader(path, bytes.length, at))
      ..add(bytes)
      ..add(tarPadding(bytes.length));
    entry(packageManifestName, utf8.encode(jsonEncode(manifest)));
    files.forEach(entry);
    if (end) out.add(tarEnd());
    return File('${dir.path}/reczna.tar')..writeAsBytesSync(out.toBytes());
  }

  Map<String, Object?> manifestOf(
    List<List<int>> photos, {
    int version = 1,
    String kind = 'photos',
  }) => {
    'format': 'friendsheet-package',
    'version': version,
    'kind': kind,
    'photos': [
      for (final List<int> p in photos)
        {
          'file': packagePhotoName('${sha256.convert(p)}'),
          'sha256': '${sha256.convert(p)}',
          'meeting': first,
        },
    ],
  };
  Map<String, List<int>> filesOf(List<List<int>> photos) => {
    for (final List<int> p in photos)
      '$packagePhotoPrefix${packagePhotoName('${sha256.convert(p)}')}': p,
  };

  group('the package', () {
    test('comes back as it was written, in its order', () async {
      final File file = await packageOf(dir, [
        (1, first),
        (2, second),
        (3, first),
      ]);
      final OpenedPhotoPackage opened = await openPhotoPackage(file, staging);
      expect(
        [for (final PackagePhoto p in opened.photos) p.meetingLegacyId],
        [first, second, first],
      );
      expect(await opened.fileOf(opened.photos[1]).readAsBytes(), tinyJpeg(2));
    });

    test(
      'holds no name, person or day — only ids, digests and photos',
      () async {
        final String text = latin1.decode(
          await (await packageOf(dir, [(1, first)])).readAsBytes(),
        );
        for (final Map<String, Object?> m in await rows(
          db,
          'SELECT name, day FROM meetings',
        )) {
          expect(text, isNot(contains(m['name']! as String)));
          expect(text, isNot(contains(m['day']! as String)));
        }
      },
    );

    test('the same photo twice at one meeting is listed once', () async {
      final File file = await packageOf(dir, [
        (1, first),
        (1, first),
        (1, second),
      ]);
      expect((await openPhotoPackage(file, staging)).photos, hasLength(2));
    });

    test('something else is not a package', () async {
      final File photo = File('${dir.path}/zdjecie.jpg')
        ..writeAsBytesSync(tinyJpeg(1));
      await refused(photo, PackageProblem.notAPackage);
      await refused(
        File('${dir.path}/pusty')..createSync(),
        PackageProblem.notAPackage,
      );
      await refused(
        await raw({'format': 'co innego'}, {}),
        PackageProblem.notAPackage,
      );
    });

    test('a newer version or another kind asks for a newer app', () async {
      final List<int> p = tinyJpeg(1);
      await refused(
        await raw(manifestOf([p], version: 2), filesOf([p])),
        PackageProblem.newer,
      );
      await refused(
        await raw(manifestOf([p], kind: 'cos'), filesOf([p])),
        PackageProblem.newer,
      );
    });

    test('cut, changed, missing or extra file: damaged', () async {
      final List<int> a = tinyJpeg(1), b = tinyJpeg(2);
      final File whole = await packageOf(dir, [(1, first), (2, first)]);
      final Uint8List bytes = await whole.readAsBytes();
      await refused(
        File('${dir.path}/ucieta.tar')
          ..writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2)),
        PackageProblem.damaged,
      );
      await refused(
        await raw(manifestOf([a, b]), filesOf([a])),
        PackageProblem.damaged,
      );
      await refused(
        await raw(manifestOf([a]), filesOf([a, b])),
        PackageProblem.damaged,
      );
      final Map<String, List<int>> swapped = {
        filesOf([a]).keys.single: b,
      };
      await refused(
        await raw(manifestOf([a]), swapped),
        PackageProblem.damaged,
      );
      await refused(
        await raw(manifestOf([a]), filesOf([a]), end: false),
        PackageProblem.damaged,
      );
      await refused(await raw(manifestOf([]), {}), PackageProblem.damaged);
    });

    test('a file outside photos/ is never unpacked', () async {
      final List<int> a = tinyJpeg(1);
      await refused(
        await raw(manifestOf([a]), {
          ...filesOf([a]),
          'baza.db': [1],
        }),
        PackageProblem.notAPackage,
      );
    });

    test(
      'a photo with EXIF, over 2048 px or not a JPEG is refused with all the rest',
      () async {
        final List<int> good = tinyJpeg(1);
        for (final List<int> bad in [
          tinyJpeg(2, exif: true),
          tinyJpeg(2, width: 2049, height: 8),
          [1, 2, 3, 4],
        ]) {
          await refused(
            await raw(manifestOf([good, bad]), filesOf([good, bad])),
            PackageProblem.photoRefused,
          );
        }
        final File largest = await raw(
          manifestOf([tinyJpeg(2, width: 2048, height: 8)]),
          filesOf([tinyJpeg(2, width: 2048, height: 8)]),
        );
        expect((await openPhotoPackage(largest, staging)).photos, hasLength(1));
      },
    );

    test('more than the budget: no space', () async {
      await refused(
        await packageOf(dir, [(1, first)]),
        PackageProblem.noSpace,
        maxBytes: 300,
      );
    });
  });

  group('jpeg header', () {
    test('size and metadata', () {
      final JpegHeader plain = readJpegHeader(
        tinyJpeg(1, width: 40, height: 30),
      )!;
      expect((plain.width, plain.height, plain.hasMetadata), (40, 30, false));
      expect(readJpegHeader(tinyJpeg(1, exif: true))!.hasMetadata, isTrue);
    });

    test('anything cut short is null, never an error', () {
      final Uint8List whole = tinyJpeg(1);
      for (int n = 0; n < whole.length; n += 7) {
        readJpegHeader(Uint8List.sublistView(whole, 0, n));
      }
      expect(readJpegHeader(Uint8List(0)), isNull);
      expect(
        readJpegHeader(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9])),
        isNull,
      );
    });
  });

  group('adding', () {
    Future<OpenedPhotoPackage> open(List<(int, String)> photos) async =>
        openPhotoPackage(await packageOf(dir, photos), staging);

    test(
      'the plan counts and writes nothing; a meeting not in the journal is left out',
      () async {
        final String before = await fingerprint();
        final OpenedPhotoPackage opened = await open([
          (1, first),
          (2, first),
          (3, second),
          (4, 'NieMaTakiego'),
        ]);
        final PhotoPackagePlan plan = await planPhotoPackage(db, opened.photos);
        expect((plan.photoCount, plan.already, plan.withoutMeeting), (3, 0, 1));
        final List<String> days = [for (final m in plan.meetings) m.day];
        expect(days, [...days]..sort((a, b) => b.compareTo(a)));
        expect(await fingerprint(), before);
      },
    );

    test(
      'photos stand after the ones already there, in the order of the package',
      () async {
        final int meeting = (await planPhotoPackage(
          db,
          (await open([(1, first)])).photos,
        )).meetings.single.id;
        final File own = File('${mediaDir.path}/$photoFolder/wlasne.jpg');
        await own.create(recursive: true);
        await addPlaced(db, MeetingPhotos(meeting), '$photoFolder/wlasne.jpg');
        final OpenedPhotoPackage opened = await open([(5, first), (6, first)]);
        final PackageAddition added = await addPhotoPackage(
          db,
          mediaDir,
          opened,
        );
        expect(added.photoCount, 2);
        final List<PhotoItem> photos = await readMeetingPhotos(db, meeting);
        expect(
          [for (final PhotoItem p in photos) p.relativePath],
          [
            '$photoFolder/wlasne.jpg',
            for (final PackagePhoto p in opened.photos)
              '$photoFolder/${p.file}',
          ],
        );
        for (final PhotoItem p in photos.skip(1)) {
          expect(
            File('${mediaDir.path}/${p.relativePath}').existsSync(),
            isTrue,
          );
        }
      },
    );

    test(
      'the same package again adds nothing; with one more photo — only that one',
      () async {
        await addPhotoPackage(
          db,
          mediaDir,
          await open([(1, first), (2, second)]),
        );
        final String after = await fingerprint();
        final PhotoPackagePlan plan = await planPhotoPackage(
          db,
          (await open([(1, first), (2, second)])).photos,
        );
        expect((plan.photoCount, plan.already), (0, 2));
        expect(
          (await addPhotoPackage(
            db,
            mediaDir,
            await open([(1, first), (2, second)]),
          )).photoCount,
          0,
        );
        expect(await fingerprint(), after);
        expect(
          (await addPhotoPackage(
            db,
            mediaDir,
            await open([(1, first), (2, second), (3, first)]),
          )).photoCount,
          1,
        );
      },
    );

    test('one photo at two meetings: one file, one row, two links', () async {
      await addPhotoPackage(
        db,
        mediaDir,
        await open([(1, first), (1, second)]),
      );
      expect(await rows(db, 'SELECT id FROM media'), hasLength(1));
      expect(
        await rows(db, 'SELECT meeting_id FROM meeting_media'),
        hasLength(2),
      );
      expect(listMediaFiles(mediaDir), hasLength(1));
    });

    test(
      'interrupted after the files or in the middle of the rows: no row, and loading again finishes',
      () async {
        final String before = await fingerprint();
        for (final String stop in ['files', 'meeting']) {
          final OpenedPhotoPackage opened = await open([
            (1, first),
            (2, second),
          ]);
          await expectLater(
            addPhotoPackage(
              db,
              mediaDir,
              opened,
              afterStep: (s) async {
                if (s == stop) throw StateError('przerwane w teście');
              },
            ),
            throwsStateError,
          );
          expect(await rows(db, 'SELECT id FROM media'), isEmpty);
          expect(
            await rows(db, 'SELECT meeting_id FROM meeting_media'),
            isEmpty,
          );
        }
        // The files wait for the sweep, which spares young ones and takes old ones.
        expect(await sweepOrphanMedia(db, mediaDir), 0);
        final PackageAddition added = await addPhotoPackage(
          db,
          mediaDir,
          await open([(1, first), (2, second)]),
        );
        expect(added.photoCount, 2);
        await undoPhotoPackage(db, added);
        expect(
          await sweepOrphanMedia(
            db,
            mediaDir,
            now: DateTime.now().add(const Duration(hours: 2)),
          ),
          2,
        );
        expect(await fingerprint(), before);
      },
    );

    test(
      '"Cofnij" takes the package and leaves the photos added by hand',
      () async {
        await addPhotoPackage(db, mediaDir, await open([(9, first)]));
        final String before = await fingerprint();
        final PackageAddition added = await addPhotoPackage(
          db,
          mediaDir,
          await open([(1, first), (9, first), (2, second)]),
        );
        expect(added.photoCount, 2);
        // One of them deleted by hand in between: skipped, not an error.
        await deletePhoto(
          db,
          MeetingPhotos(added.links.first.meetingId),
          added.links.first.mediaId,
        );
        await undoPhotoPackage(db, added);
        await sweepOrphanMedia(
          db,
          mediaDir,
          now: DateTime.now().add(const Duration(hours: 2)),
        );
        expect(await fingerprint(), before);
      },
    );
  });
}
