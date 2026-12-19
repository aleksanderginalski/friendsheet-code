import 'dart:io';

// The photo the app keeps (ISSUE-017, vault ADR-005 — Grobing's ADR-008): a 2048 px JPEG without EXIF, made by the
// native side (`PhotoPreparation.kt`). Pure Dart here, so the data path (photo_store.dart) runs on a PC and in tests
// with a fake; the channel is in platform_photo_preparer.dart.

/// The longer side of every photo the app keeps, in pixels (PROJECT_BRIEF → Architecture, ADR-005).
const int photoMaxEdge = 2048;

/// JPEG quality of the kept photo (ADR-005).
const int photoJpegQuality = 85;

/// Why a photo was not prepared — what the screen tells the author (05_DESIGN/zdjecia.md #Z6).
enum PhotoFailure {
  /// Not a picture Android can open (damaged, or a format it does not decode).
  unreadable,

  /// The phone is out of space.
  noSpace,

  /// Anything else.
  failed,
}

/// A photo could not be prepared; nothing was added.
class PhotoPreparationFailed implements Exception {
  const PhotoPreparationFailed(this.reason);

  final PhotoFailure reason;

  @override
  String toString() => 'PhotoPreparationFailed: ${reason.name}';
}

/// Makes the photo the app keeps out of a picked one.
abstract interface class PhotoPreparer {
  /// Writes [target]: a JPEG, the longer side at most [photoMaxEdge] (a smaller photo keeps its size), upright,
  /// without EXIF. Throws [PhotoPreparationFailed] when it cannot.
  Future<void> prepare(File source, File target);
}
