import 'dart:typed_data';

// What a JPEG says about itself before its pixels (ISSUE-018, vault ADR-006): its size and whether it still carries
// the camera's metadata. A photo from a package was made on the computer, so the phone checks that it is what
// PhotoPreparation.kt would have made (ADR-005): at most 2048 px and without EXIF — no place, no date, no phone model.

class JpegHeader {
  const JpegHeader({
    required this.width,
    required this.height,
    required this.hasMetadata,
  });

  final int width;
  final int height;

  /// An EXIF or XMP block (APP1) or Photoshop's (APP13): any of them can hold the place where the photo was taken.
  final bool hasMetadata;
}

/// Reads the segments of [bytes] up to the image itself; null when it is not a whole JPEG header.
JpegHeader? readJpegHeader(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
  int at = 2;
  int? width, height;
  bool metadata = false;
  while (at + 4 <= bytes.length) {
    if (bytes[at] != 0xFF) return null;
    final int marker = bytes[at + 1];
    // Fill bytes before a marker.
    if (marker == 0xFF) {
      at++;
      continue;
    }
    // Markers without a length: TEM and RST0–RST7.
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      at += 2;
      continue;
    }
    // The end before any picture.
    if (marker == 0xD9) return null;
    final int length = (bytes[at + 2] << 8) | bytes[at + 3];
    if (length < 2 || at + 2 + length > bytes.length) return null;
    if (marker == 0xE1 || marker == 0xED) metadata = true;
    // The frame header: SOF0–SOF15 without DHT (C4), JPG (C8) and DAC (CC).
    if (marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC) {
      if (length < 8) return null;
      height = (bytes[at + 5] << 8) | bytes[at + 6];
      width = (bytes[at + 7] << 8) | bytes[at + 8];
    }
    // The scan: pixels from here on.
    if (marker == 0xDA) {
      if (width == null || height == null || width == 0 || height == 0) {
        return null;
      }
      return JpegHeader(width: width, height: height, hasMetadata: metadata);
    }
    at += 2 + length;
  }
  return null;
}
