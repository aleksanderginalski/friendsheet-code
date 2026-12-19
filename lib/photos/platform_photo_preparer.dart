import 'dart:io';

import 'package:flutter/services.dart';

import '../data/data_state.dart';
import 'photo_preparer.dart';

/// [PhotoPreparer] over the native channel in `PhotoPreparation.kt` (ISSUE-017). Its error codes carry no path and no
/// pixel — only what the screen needs to say.
class PlatformPhotoPreparer implements PhotoPreparer {
  const PlatformPhotoPreparer();

  static const MethodChannel _channel = MethodChannel(
    'com.friendsheet.journal/photos',
  );

  @override
  Future<void> prepare(File source, File target) async {
    try {
      await _channel.invokeMethod<void>('prepare', {
        'source': source.path,
        'target': target.path,
        'maxEdge': photoMaxEdge,
        'quality': photoJpegQuality,
      });
    } on PlatformException catch (e) {
      throw PhotoPreparationFailed(switch (e.code) {
        'unreadable' => PhotoFailure.unreadable,
        'no_space' => PhotoFailure.noSpace,
        _ => PhotoFailure.failed,
      });
    }
  }
}

const MethodChannel _photos = MethodChannel('com.friendsheet.journal/photos');

/// [MediaDigester] over the native channel (`PhotoPreparation.kt` → `sha256`, Android's `MessageDigest`): ~30× faster
/// than Dart on the emulator (ISSUE-017 step 0). When the channel fails, the Dart one — never a wrong or a missing
/// digest.
Future<Map<String, List<int>>> platformMediaDigests(
  Directory mediaDir,
  List<File> files,
) async {
  try {
    final List<Object?>? digests = await _photos.invokeListMethod<Object?>(
      'sha256',
      {
        'paths': [for (final File f in files) f.path],
      },
    );
    if (digests == null || digests.length != files.length) {
      throw StateError('digests');
    }
    return {
      for (int i = 0; i < files.length; i++)
        mediaRelativePath(mediaDir, files[i]): digests[i]! as Uint8List,
    };
  } on Object {
    return digestMediaFiles(mediaDir, files);
  }
}
