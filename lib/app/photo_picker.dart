import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path_provider/path_provider.dart';

/// Most photos picked at once (05_DESIGN/zdjecia.md F-g).
const int photoPickLimit = 20;

/// Picking photos from the gallery. Behind an interface so the screens can be tested without a system window.
abstract interface class PhotoPicker {
  /// Up to [photoPickLimit] photos as files the app may read, in the order the system window returns them; empty when
  /// the author cancels.
  Future<List<File>> pickMany();

  /// Removes the copy [pickMany] left in the app's cache, once the app has its own.
  Future<void> discard(File picked);
}

/// [PhotoPicker] over the image_picker package with the Android Photo Picker (ISSUE-017, vault ADR-005 — Grobing's
/// photo_picker.dart): every photo on the phone, no storage, photo or camera permission. The photo comes back at its
/// original size; the app makes its own copy (`PhotoPreparer`).
class SystemPhotoPicker implements PhotoPicker {
  const SystemPhotoPicker();

  /// image_picker_android 0.8.13+17 uses the Android Photo Picker only when asked to: by default it sends
  /// ACTION_GET_CONTENT.
  static void _usePhotoPicker() {
    final ImagePickerPlatform platform = ImagePickerPlatform.instance;
    if (platform is ImagePickerAndroid) platform.useAndroidPhotoPicker = true;
  }

  @override
  Future<List<File>> pickMany() async {
    _usePhotoPicker();
    final List<XFile> picked = await ImagePicker().pickMultiImage(
      limit: photoPickLimit,
      requestFullMetadata: false,
    );
    return [for (final XFile f in picked.take(photoPickLimit)) File(f.path)];
  }

  /// Only a file inside the app's cache, where the package copies what it returns — never anything outside the app.
  @override
  Future<void> discard(File picked) async {
    final String cache = (await getTemporaryDirectory()).path;
    if (!picked.absolute.path.startsWith('$cache${Platform.pathSeparator}')) {
      return;
    }
    try {
      await picked.delete();
    } on FileSystemException {
      // Already gone.
    }
  }
}
