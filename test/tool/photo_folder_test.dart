import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/packages/photo_package.dart';
import 'package:friendsheet/photos/jpeg_header.dart';
import 'package:image/image.dart' as img;

import '../../tool/photo_folder.dart' show isInsideRepo;
import '../../tool/photo_folder/approval_page.dart';
import '../../tool/photo_folder/approval_server.dart';
import '../../tool/photo_folder/package_builder.dart';
import '../../tool/photo_folder/photo_folder.dart';
import '../../tool/photo_folder/photo_list.dart';
import '../../tool/photo_package_check.dart' show runPhotoPackageCheck;
import '../support/fake_copy.dart';
import '../support/package_fixtures.dart';

// ISSUE-018, the computer's side: the list, the author's decisions, the approval server and the package it builds.
// Made-up photos, list and people.
void main() {
  late Directory dir, photos, output;
  late File copy, list;

  const String header =
      'plik;data zdjecia;skad data;pewnosc;data spotkania;spotkanie;osoby;id spotkania';

  /// The day of made-up meeting [n], from the copy itself.
  late Map<String, String> days;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('friendsheet_folder_');
    photos = await Directory('${dir.path}/zdjecia').create();
    output = Directory('${dir.path}/wynik');
    copy = File('${dir.path}/kopia.json')
      ..writeAsStringSync(jsonEncode(fakeCopy()));
    list = File('${dir.path}/spis.csv');
    list.writeAsStringSync(header);
    final PhotoFolder empty = await PhotoFolder.open(
      copy: copy,
      list: list,
      photos: photos,
      output: output,
    );
    days = {
      for (final FolderMeeting m in empty.meetings.values) m.legacyId: m.day,
    };
  });
  tearDown(() => dir.delete(recursive: true));

  Future<PhotoFolder> open() =>
      PhotoFolder.open(copy: copy, list: list, photos: photos, output: output);

  /// Five photos: sure, sure whose meeting moved, probable, without a meeting, and a row without a file.
  Future<PhotoFolder> five() async {
    final String a = meetingId(1), b = meetingId(2);
    list.writeAsStringSync(
      '\u{FEFF}${[header, 'a.jpg;${days[a]};nazwa pliku;PEWNE;${days[a]};x;y;$a', 'b.jpg;${days[a]};nazwa pliku;PEWNE;1999-01-01;x;y;$a', 'c.jpg;${days[b]};aparat;PRAWDOPODOBNE - jedno tego dnia;${days[b]};"x; ""y""";y;$b', 'd.jpg;;brak daty;BRAK DATY;;;;', 'nie-ma.jpg;${days[b]};aparat;PEWNE;${days[b]};x;y;$b'].join('\r\n')}\r\n',
    );
    for (final (int seed, String name) in [
      (1, 'a'),
      (2, 'b'),
      (3, 'c'),
      (4, 'd'),
      (5, 'poza-spisem'),
    ]) {
      File(
        '${photos.path}/$name.jpg',
      ).writeAsBytesSync(tinyJpeg(seed, exif: true));
    }
    return open();
  }

  group('the list', () {
    test(
      'certainty, a meeting that moved, missing and unlisted files',
      () async {
        final PhotoFolder folder = await five();
        expect(
          [for (final ListedPhoto p in folder.photos) folder.certaintyOf(p)],
          [
            Certainty.sure,
            Certainty.proposed,
            Certainty.proposed,
            Certainty.unknown,
          ],
        );
        expect((folder.missingFiles, folder.unlistedFiles), (1, 1));
      },
    );

    test('a table without a column it needs names the column, not a value', () {
      expect(
        () => readPhotoList(utf8.encode('plik;pewnosc\nWymysl.jpg;PEWNE')),
        throwsA(
          isA<PhotoListException>().having(
            (e) => e.message,
            'message',
            contains('data zdjecia'),
          ),
        ),
      );
      expect(
        () => readPhotoList(utf8.encode('$header\nWymysl.jpg;x')),
        throwsA(
          isA<PhotoListException>().having(
            (e) => e.message,
            'message',
            isNot(contains('Wymysl')),
          ),
        ),
      );
    });
  });

  group('decisions', () {
    test(
      'only the sure one goes in by itself; the author\'s word changes any of them and survives a restart',
      () async {
        PhotoFolder folder = await five();
        List<String> chosen() => [
          for (final c in folder.chosen()) c.file.uri.pathSegments.last,
        ];
        expect(chosen(), ['a.jpg']);
        await folder.decide(folder.photos[2], GoesTo(meetingId(3)));
        await folder.decide(folder.photos[3], GoesTo(meetingId(1)));
        await folder.decide(folder.photos[0], const Skipped());
        folder = await open();
        expect(chosen(), unorderedEquals(['c.jpg', 'd.jpg']));
        expect(folder.targetOf(folder.photos[2]), meetingId(3));
        await folder.decide(folder.photos[0], null);
        expect(chosen(), contains('a.jpg'));
        expect(folder.chosen(proposedToo: true), hasLength(4));
        expect(
          () => folder.decide(folder.photos[1], const GoesTo('nie-ma')),
          throwsArgumentError,
        );
      },
    );
  });

  group('the kept photo', () {
    test(
      'at most 2048 px, upright, without EXIF; a small one keeps its size',
      () {
        final JpegHeader large = readJpegHeader(
          prepareForPackage(
            tinyJpeg(1, width: 3000, height: 1500, exif: true),
          )!,
        )!;
        expect(
          (large.width, large.height, large.hasMetadata),
          (2048, 1024, false),
        );
        final Uint8List turned = prepareForPackage(
          tinyJpeg(1, width: 40, height: 20, orientation: 6),
        )!;
        final JpegHeader header = readJpegHeader(turned)!;
        expect(
          (header.width, header.height, header.hasMetadata),
          (20, 40, false),
        );
        // Orientation 6: the dark corner from the top left stands at the top right.
        final img.Image image = img.decodeJpg(turned)!;
        expect(image.getPixel(18, 1).luminance, lessThan(40));
        expect(image.getPixel(1, 1).luminance, greaterThan(40));
      },
    );

    test(
      'a PNG with transparency gets a white ground; something else is null',
      () {
        final img.Image clear = img.Image(width: 10, height: 10, numChannels: 4)
          ..clear(img.ColorRgba8(0, 0, 0, 0));
        final img.Image kept = img.decodeJpg(
          prepareForPackage(img.encodePng(clear))!,
        )!;
        expect(kept.getPixel(5, 5).r, greaterThan(250));
        expect(
          prepareForPackage(Uint8List.fromList(utf8.encode('to nie zdjęcie'))),
          isNull,
        );
      },
    );
  });

  test(
    'the package opens on the phone\'s side; an unreadable file is left out and counted',
    () async {
      final PhotoFolder folder = await five();
      File('${photos.path}/c.jpg').writeAsStringSync('zepsute');
      await folder.decide(folder.photos[2], GoesTo(meetingId(2)));
      final List<int> progress = [];
      final BuiltPackage built = await buildPhotoPackage(
        folder.chosen(),
        output,
        now: DateTime(2026, 12, 30),
        onProgress: progress.add,
      );
      expect((built.photos, built.unreadable), (1, 1));
      expect(progress, [1, 2]);
      expect(built.file.uri.pathSegments.last, 'paczka-zdjec-2026-12-30.tar');
      expect(
        output
            .listSync()
            .map((e) => e.uri.pathSegments.lastWhere((s) => s.isNotEmpty))
            .toSet(),
        {PhotoFolder.decisionsName, 'paczka-zdjec-2026-12-30.tar'},
      );
      final OpenedPhotoPackage opened = await openPhotoPackage(
        built.file,
        Directory('${dir.path}/otwarta'),
      );
      expect(opened.photos.single.meetingLegacyId, meetingId(1));
    },
  );

  group('the server', () {
    late ApprovalServer server;
    late PhotoFolder folder;
    final HttpClient client = HttpClient();
    setUp(() async {
      folder = await five();
      server = await ApprovalServer.start(folder, output);
    });
    tearDown(() => server.close());

    Future<(int, List<int>)> ask(
      String method,
      Uri uri, {
      Object? body,
      Map<String, String> headers = const {},
    }) async {
      final HttpClientRequest r = await client.openUrl(method, uri);
      headers.forEach((k, v) => r.headers.set(k, v));
      if (body != null) r.write(jsonEncode(body));
      final HttpClientResponse a = await r.close();
      return (a.statusCode, await a.expand((b) => b).toList());
    }

    test(
      'stands on this computer only, and answers only under its own address',
      () async {
        expect(server.address.host, '127.0.0.1');
        expect((await ask('GET', server.address)).$1, 200);
        expect((await ask('GET', server.address.resolve('/data'))).$1, 404);
        expect((await ask('GET', server.address.resolve('/'))).$1, 404);
        expect(
          (await ask(
            'GET',
            server.address.resolve('data'),
            headers: {'host': 'zla.strona'},
          )).$1,
          404,
        );
        expect(
          (await ask(
            'POST',
            server.address.resolve('decision'),
            body: {'photo': 0, 'meeting': null},
            headers: {'origin': 'http://zla.strona'},
          )).$1,
          404,
        );
        expect(folder.decisionOf(folder.photos[0]), isNull);
        for (final String path in [
          'photo/99',
          'photo/-1',
          'photo/x',
          'font/..%2F..%2Fpubspec.yaml',
          'font/nie.ttf',
        ]) {
          expect(
            (await ask('GET', server.address.resolve(path))).$1,
            404,
            reason: path,
          );
        }
      },
    );

    test('gives the photos and meetings, takes decisions, builds', () async {
      final Map<String, Object?> data =
          jsonDecode(
                utf8.decode(
                  (await ask('GET', server.address.resolve('data'))).$2,
                ),
              )
              as Map<String, Object?>;
      expect(data['photos'], hasLength(4));
      expect(data['meetings'], hasLength(folder.meetings.length));
      expect(
        (await ask('GET', server.address.resolve('photo/0'))).$2,
        await folder.fileOf(folder.photos[0]).readAsBytes(),
      );
      expect(
        (await ask('GET', server.address.resolve('font/Nunito-Bold.ttf'))).$1,
        200,
      );
      // Several at once, as with quick keys: every one is kept.
      await Future.wait([
        ask(
          'POST',
          server.address.resolve('decision'),
          body: {'photo': 1, 'meeting': meetingId(2)},
        ),
        ask(
          'POST',
          server.address.resolve('decision'),
          body: {'photo': 2, 'meeting': meetingId(3)},
        ),
        ask(
          'POST',
          server.address.resolve('decision'),
          body: {'photo': 3, 'meeting': null},
        ),
      ]);
      expect(
        (jsonDecode(folder.decisionsFile.readAsStringSync())
            as Map<String, Object?>),
        hasLength(3),
      );
      expect(
        (await ask(
          'POST',
          server.address.resolve('decision'),
          body: {'photo': 1, 'meeting': 'nie-ma'},
        )).$1,
        500,
      );
      expect(
        (await ask(
          'POST',
          server.address.resolve('decision'),
          body: {'photo': 77},
        )).$1,
        400,
      );
      final (int status, List<int> body) = await ask(
        'POST',
        server.address.resolve('build'),
        body: {},
      );
      expect(status, 200);
      expect(
        (jsonDecode(utf8.decode(body)) as Map<String, Object?>)['photos'],
        3,
      );
    });
  });

  test(
    'the gate on a made-up folder: all agrees, only numbers printed, nothing left behind',
    () async {
      await five();
      final StringBuffer out = StringBuffer();
      final Directory work = await Directory('${dir.path}/praca').create();
      expect(
        await runPhotoPackageCheck(
          copy: copy,
          list: list,
          photos: photos,
          folder: work,
          out: out,
        ),
        isTrue,
        reason: '$out',
      );
      expect('$out', contains('pewne 1, z proponowanym spotkaniem 3'));
      expect('$out', isNot(contains('.jpg')));
      for (final FolderMeeting m in (await open()).meetings.values) {
        expect('$out', isNot(contains(m.name)));
      }
      expect(work.listSync(), isEmpty);
    },
  );

  test('the output folder must lie outside every repo', () {
    expect(isInsideRepo(Directory.current), isTrue);
    expect(
      isInsideRepo(Directory('${Directory.current.path}/build/x')),
      isTrue,
    );
    expect(isInsideRepo(dir), isFalse);
  });

  test('the page: colours of theme.dart, nothing from outside this computer', () {
    String css(Color c) =>
        '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    for (final FriendsheetPalette p in [
      FriendsheetPalette.light,
      FriendsheetPalette.dark,
    ]) {
      expect(
        approvalPage,
        contains(
          '--bg: ${css(p.background)}; --surface: ${css(p.surface)}; --text: ${css(p.text)}; '
          '--muted: ${css(p.textMuted)}; --line: ${css(p.outline)};',
        ),
      );
      expect(
        approvalPage,
        contains(
          '--accent: ${css(p.primary)}; --lip: ${css(p.primaryLip)}; --on: ${css(p.onPrimary)}; '
          '--error: ${css(p.error)};',
        ),
      );
    }
    expect(approvalPage, isNot(contains('http')));
  });
}
