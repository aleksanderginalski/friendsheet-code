import 'dart:io';
import 'dart:typed_data';

import 'package:friendsheet/app/photo_picker.dart';
import 'package:friendsheet/photos/photo_preparer.dart';

// ISSUE-017: fakes for the photo path — no system window, no native code. The "photos" are a few made-up bytes,
// different for every one; never an image file in the repo (the personal-data guard refuses those).

/// Writes made-up bytes instead of a JPEG; [failWith] or [throwOther] makes the next preparations fail.
class FakePreparer implements PhotoPreparer {
  PhotoFailure? failWith;
  bool throwOther = false;

  /// Prepared so far.
  int count = 0;

  /// When set, every preparation waits for it — a test can look at the screen "while adding".
  Future<void>? gate;

  @override
  Future<void> prepare(File source, File target) async {
    if (gate != null) await gate;
    final PhotoFailure? failure = failWith;
    if (failure != null) throw PhotoPreparationFailed(failure);
    if (throwOther) throw StateError('w teście');
    final int n = count++;
    await target.writeAsBytes(
      Uint8List.fromList([
        0xFF,
        0xD8,
        for (int i = 0; i < 64; i++) (n * 7 + i) & 0xFF,
      ]),
    );
  }
}

/// Returns [next] (made-up files) once per call and remembers what was discarded.
class FakePicker implements PhotoPicker {
  FakePicker(this.dir);

  final Directory dir;
  int next = 1;
  int picks = 0;
  final List<File> discarded = [];

  @override
  Future<List<File>> pickMany() async {
    picks++;
    return [
      for (int i = 0; i < next; i++)
        File('${dir.path}/wybrane-$picks-$i.jpg')..writeAsBytesSync([i]),
    ];
  }

  @override
  Future<void> discard(File picked) async {
    discarded.add(picked);
    if (picked.existsSync()) picked.deleteSync();
  }
}
