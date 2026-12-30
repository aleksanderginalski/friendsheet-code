import 'dart:io';
import 'dart:typed_data';

import 'package:friendsheet/packages/photo_package.dart';
import 'package:image/image.dart' as img;

// ISSUE-018: made-up photos for packages — plain colours drawn here, never an image file in the repo.

/// A real, small JPEG of one colour, different for every [seed]; with [exif] it carries a made-up place.
Uint8List tinyJpeg(
  int seed, {
  int width = 32,
  int height = 24,
  bool exif = false,
  int? orientation,
}) {
  final img.Image image = img.Image(width: width, height: height)
    ..clear(
      img.ColorRgb8((seed * 53) % 256, (seed * 97) % 256, (seed * 29) % 256),
    );
  // One dark corner, so a turned photo can be told from one that is not.
  img.fillRect(
    image,
    x1: 0,
    y1: 0,
    x2: width ~/ 4,
    y2: height ~/ 4,
    color: img.ColorRgb8(0, 0, 0),
  );
  if (exif) {
    image.exif.imageIfd['Make'] = 'Wymyślony aparat';
    image.exif.gpsIfd.setGpsLocation(latitude: 1, longitude: 2);
  }
  if (orientation != null) image.exif.imageIfd.orientation = orientation;
  return img.encodeJpg(image, quality: 90);
}

/// A package in [dir] with [photos]: the seed of a made-up photo and the first version's id of its meeting.
Future<File> packageOf(
  Directory dir,
  List<(int, String)> photos, {
  String name = 'paczka.tar',
}) async {
  final Directory work = await Directory('${dir.path}/zrodla').create();
  final List<({File file, String meetingLegacyId})> files = [];
  for (int i = 0; i < photos.length; i++) {
    final File file = File('${work.path}/$i.jpg');
    await file.writeAsBytes(tinyJpeg(photos[i].$1));
    files.add((file: file, meetingLegacyId: photos[i].$2));
  }
  final File out = File('${dir.path}/$name');
  await writePhotoPackage(files, out, createdAt: DateTime.utc(2026, 12, 30));
  await work.delete(recursive: true);
  return out;
}
