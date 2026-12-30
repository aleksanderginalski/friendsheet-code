import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:friendsheet/packages/photo_package.dart';
import 'package:friendsheet/photos/photo_preparer.dart';
import 'package:image/image.dart' as img;

// The computer's half of ADR-005: the photo the app keeps — JPEG 85, the longer side at most 2048 px, upright, without
// EXIF — made here with the `image` package (tools and tests only, never in the app). On the phone the same is done by
// PhotoPreparation.kt; the phone checks the result again before it takes a package (ADR-006 point 4).

/// The kept copy of [original]'s bytes; null when it is not a picture this tool opens (HEIC, a damaged file).
Uint8List? prepareForPackage(Uint8List original) {
  img.Image? image;
  try {
    image = img.decodeImage(original);
  } on Object {
    return null;
  }
  if (image == null) return null;
  image = img.bakeOrientation(image);
  if (max(image.width, image.height) > photoMaxEdge) {
    image = img.copyResize(
      image,
      width: image.width >= image.height ? photoMaxEdge : null,
      height: image.width >= image.height ? null : photoMaxEdge,
      interpolation: img.Interpolation.average,
    );
  }
  if (image.hasAlpha || image.hasPalette) {
    // A PNG's transparency would turn black.
    final img.Image flat = img.Image(width: image.width, height: image.height)
      ..clear(img.ColorRgb8(255, 255, 255));
    image = img.compositeImage(flat, image.convert(numChannels: 4));
  }
  image
    ..exif = img.ExifData()
    ..iccProfile = null
    ..textData = null;
  return img.encodeJpg(
    image,
    quality: photoJpegQuality,
    chroma: img.JpegChroma.yuv420,
  );
}

/// [prepareForPackage] from file to file, off this isolate. A function of its own: a closure in the loop below would
/// drag the caller's callback into the new isolate, which refuses it.
Future<bool> _prepareApart(String from, String to) => Isolate.run(() {
  final Uint8List? kept = prepareForPackage(File(from).readAsBytesSync());
  if (kept == null) return false;
  File(to).writeAsBytesSync(kept);
  return true;
});

class BuiltPackage {
  const BuiltPackage({
    required this.file,
    required this.photos,
    required this.unreadable,
  });

  final File file;
  final int photos;

  /// Files that are not a picture this tool opens: left out.
  final int unreadable;
}

/// Prepares [chosen] and writes the package into [output]. [onProgress] gets the number of photos done.
Future<BuiltPackage> buildPhotoPackage(
  List<({File file, String meetingLegacyId})> chosen,
  Directory output, {
  required DateTime now,
  void Function(int done)? onProgress,
  int workers = 3,
}) async {
  await output.create(recursive: true);
  final Directory work = await output.createTemp('praca-');
  try {
    final List<File?> prepared = List.filled(chosen.length, null);
    int next = 0, done = 0;
    Future<void> worker() async {
      while (next < chosen.length) {
        final int i = next++;
        final String from = chosen[i].file.path, to = '${work.path}/$i.jpg';
        final bool ok = await _prepareApart(from, to);
        if (ok) prepared[i] = File(to);
        onProgress?.call(++done);
      }
    }

    await Future.wait([for (int i = 0; i < workers; i++) worker()]);
    final String day = now.toIso8601String().substring(0, 10);
    final File file = File('${output.path}/paczka-zdjec-$day.tar');
    final int listed = await writePhotoPackage(
      [
        for (int i = 0; i < chosen.length; i++)
          if (prepared[i] case final File kept)
            (file: kept, meetingLegacyId: chosen[i].meetingLegacyId),
      ],
      file,
      createdAt: now,
    );
    return BuiltPackage(
      file: file,
      photos: listed,
      unreadable: prepared.where((p) => p == null).length,
    );
  } finally {
    await work.delete(recursive: true);
  }
}
