// Made-up photos (ISSUE-017): pictures drawn here, pixel by pixel — a sky, hills, a few round shapes and grain — so a
// JPEG made of them weighs about what a photo does. Never a photo from a disk or the network
// (friendsheet-agents/.claude/rules/personal-data.md), and never an image file in the repo (the personal-data guard
// refuses those): the files go to a folder outside every repo, and from there to the emulator's gallery.
//
//   dart run tool/fake_photos.dart <folder> [count] [width] [height]
//
// Then, for the emulator (README → Zdjęcia):
//   adb push <folder>/. /sdcard/Pictures/Wymyslone/
//   adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Pictures/Wymyslone/<file>
import 'dart:io';
import 'dart:typed_data';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln(
      'dart run tool/fake_photos.dart <folder> [count] [width] [height]',
    );
    exitCode = 64;
    return;
  }
  final Directory out = Directory(args[0])..createSync(recursive: true);
  final int count = args.length > 1 ? int.parse(args[1]) : 12;
  final int width = args.length > 2 ? int.parse(args[2]) : 3000;
  final int height = args.length > 3 ? int.parse(args[3]) : 2250;
  for (int i = 0; i < count; i++) {
    final File file = File(
      '${out.path}/wymyslone-${(i + 1).toString().padLeft(3, '0')}.png',
    );
    // Every other one standing, so the gallery has both shapes.
    final bool standing = i.isOdd;
    await file.writeAsBytes(
      fakePhotoPng(
        i,
        width: standing ? height : width,
        height: standing ? width : height,
      ),
    );
    stdout.writeln('${file.uri.pathSegments.last} ${file.lengthSync()} B');
  }
}

/// A made-up photo as a PNG: a sky, hills, [seed]-dependent round shapes and grain of ±[grain] per channel. Nobody and
/// nothing real is in it.
Uint8List fakePhotoPng(
  int seed, {
  int width = 3000,
  int height = 2250,
  int grain = 9,
}) {
  final Uint8List rgb = Uint8List(width * height * 3);
  int noise = 0x2545F491 ^ (seed * 7919);
  final List<(double, double, double, int, int, int)> shapes = [
    for (int s = 0; s < 4; s++)
      (
        ((seed * 37 + s * 53) % 100) / 100,
        0.45 + ((seed * 11 + s * 29) % 40) / 100,
        0.06 + ((seed * 13 + s * 17) % 10) / 100,
        60 + (seed * 47 + s * 71) % 180,
        40 + (seed * 23 + s * 97) % 160,
        30 + (seed * 59 + s * 31) % 150,
      ),
  ];
  final double horizon = 0.42 + (seed % 5) * 0.04;
  final double aspect = width / height;
  for (int y = 0; y < height; y++) {
    final double fy = y / height;
    for (int x = 0; x < width; x++) {
      final double fx = x / width;
      final double ridge =
          horizon + 0.06 * _wave(fx * 3 + seed) + 0.03 * _wave(fx * 9 + seed);
      int r, g, b;
      if (fy < ridge) {
        r = 110 + (fy * 120).round();
        g = 160 + (fy * 70).round();
        b = 235 - (fy * 40).round();
      } else {
        final double d = (fy - ridge) * 2;
        r = 70 + (d * 60).round() + (seed * 13) % 30;
        g = 120 - (d * 40).round();
        b = 55 + (d * 20).round();
      }
      for (final (double cx, double cy, double rr, int sr, int sg, int sb)
          in shapes) {
        final double dx = (fx - cx) * aspect;
        final double dy = fy - cy;
        if (dx * dx + dy * dy < rr * rr) {
          r = sr;
          g = sg;
          b = sb;
        }
      }
      noise = (noise * 1103515245 + 12345) & 0x7fffffff;
      final int n = (noise >> 8) % (2 * grain + 1) - grain;
      final int i = (y * width + x) * 3;
      rgb[i] = (r + n).clamp(0, 255);
      rgb[i + 1] = (g + n).clamp(0, 255);
      rgb[i + 2] = (b + n).clamp(0, 255);
    }
  }
  return _png(width, height, rgb);
}

double _wave(double t) {
  // A cheap smooth wave without dart:math's trigonometry cost per pixel mattering much.
  final double f = t - t.floorToDouble();
  return f < 0.5 ? 4 * f - 1 : 3 - 4 * f;
}

/// A minimal PNG (truecolour, 8 bits, no filter): signature, IHDR, IDAT, IEND — Grobing's fictional_photo.dart.
Uint8List _png(int width, int height, Uint8List rgb) {
  final BytesBuilder raw = BytesBuilder(copy: false);
  for (int y = 0; y < height; y++) {
    raw.addByte(0); // filter: none
    raw.add(Uint8List.sublistView(rgb, y * width * 3, (y + 1) * width * 3));
  }
  final ByteData header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 2) // colour type: RGB
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  return (BytesBuilder(copy: false)
        ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..add(_chunk('IHDR', header.buffer.asUint8List()))
        ..add(_chunk('IDAT', Uint8List.fromList(zlib.encode(raw.takeBytes()))))
        ..add(_chunk('IEND', Uint8List(0))))
      .takeBytes();
}

Uint8List _chunk(String type, Uint8List data) {
  final Uint8List typeBytes = Uint8List.fromList(type.codeUnits);
  final ByteData length = ByteData(4)..setUint32(0, data.length);
  int crc = 0xFFFFFFFF;
  for (final int byte in typeBytes) {
    crc = _crcTable[(crc ^ byte) & 0xFF] ^ (crc >> 8);
  }
  for (final int byte in data) {
    crc = _crcTable[(crc ^ byte) & 0xFF] ^ (crc >> 8);
  }
  final ByteData crcBytes = ByteData(4)..setUint32(0, crc ^ 0xFFFFFFFF);
  return (BytesBuilder(copy: false)
        ..add(length.buffer.asUint8List())
        ..add(typeBytes)
        ..add(data)
        ..add(crcBytes.buffer.asUint8List()))
      .takeBytes();
}

final List<int> _crcTable = List<int>.generate(256, (n) {
  int c = n;
  for (int k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});
