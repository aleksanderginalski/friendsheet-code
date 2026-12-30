import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';

import '../data/data_location.dart';
import '../import/copy_documents.dart';
import '../photos/photo_store.dart';
import 'photo_package.dart';

// A photo package picked in the system window (ISSUE-018; 05_DESIGN/paczka-z-komputera.md #K1): copied into the app's
// cache, unpacked and checked next to the data — the photos later only move — and the cache copy deleted. Nothing is
// written to the journal here.

/// The cache copy's name inside the app's temporary directory.
const String packageCacheFileName = 'paczka-z-komputera.tar';

/// Where a package waits for the author's word: inside the staging folder of photos, which the app empties at its
/// start (`clearPhotoStaging`).
Directory packageStagingDir(DataLocation location) =>
    Directory('${photoStagingDir(location).path}/paczka');

sealed class PickedPackage {
  const PickedPackage();
}

/// The window was closed without a file.
class PackageNotPicked extends PickedPackage {
  const PackageNotPicked();
}

/// Nothing was added; [message] says why and what to do. It never holds a path or content.
class PackageNotOpened extends PickedPackage {
  const PackageNotOpened(this.message);

  final String message;
}

class PackageOpened extends PickedPackage {
  const PackageOpened(this.package);

  final OpenedPhotoPackage package;
}

/// Opens the system window and unpacks the picked package. [onPicked] is called once a file is picked — the screen
/// shows its progress from then on.
Future<PickedPackage> pickPhotoPackage(
  CopyDocuments documents,
  Directory cacheDir,
  DataLocation location, {
  void Function()? onPicked,
}) async {
  final File cache = File('${cacheDir.path}/$packageCacheFileName');
  if (await cache.exists()) await cache.delete();
  final String? uri;
  try {
    uri = await documents.openDocument();
  } on PlatformException catch (e) {
    return PackageNotOpened(_readMessage(e.code));
  }
  if (uri == null) return const PackageNotPicked();
  onPicked?.call();
  try {
    final int? size = (await documents.documentInfo(uri)).size;
    // The cache copy and the unpacked photos stand side by side for a moment.
    if (size != null && await documents.freeSpace() < size * 2 + _spare) {
      return PackageNotOpened(packageProblemMessage(PackageProblem.noSpace));
    }
  } on PlatformException {
    // The size is a courtesy; reading decides.
  }
  try {
    await documents.readFile(uri, cache, maxBytes: packageMaxBytes);
    return PackageOpened(
      await _openApart(cache.path, packageStagingDir(location).path),
    );
  } on PlatformException catch (e) {
    return PackageNotOpened(_readMessage(e.code));
  } on PackageRefused catch (e) {
    return PackageNotOpened(packageProblemMessage(e.problem));
  } finally {
    if (await cache.exists()) await cache.delete();
  }
}

/// Off the main thread: every photo is hashed and checked. A function of its own, so nothing of the caller goes along.
Future<OpenedPhotoPackage> _openApart(String archive, String target) =>
    Isolate.run(() => openPhotoPackage(File(archive), Directory(target)));

const int _spare = 50 * 1024 * 1024;

/// #K1: why the package did not open, and what to do.
String packageProblemMessage(PackageProblem problem) => switch (problem) {
  PackageProblem.notAPackage =>
    'To nie jest paczka zdjęć z\u00a0komputera. Wybierz plik, który zrobiło narzędzie na komputerze.',
  PackageProblem.newer =>
    'Tę paczkę zrobiło nowsze narzędzie. Zaktualizuj aplikację i\u00a0wczytaj ją jeszcze raz.',
  PackageProblem.damaged =>
    'Paczka jest uszkodzona, więc nic nie dodano. Skopiuj ją z\u00a0komputera jeszcze raz.',
  PackageProblem.photoRefused =>
    'Zdjęcie w\u00a0paczce jest za duże albo ma w\u00a0sobie dane z\u00a0aparatu, więc nic nie dodano. '
        'Zrób paczkę na komputerze jeszcze raz.',
  PackageProblem.noSpace =>
    'W\u00a0telefonie brakuje miejsca na tę paczkę. Zwolnij miejsce i\u00a0wczytaj ją jeszcze raz.',
};

String _readMessage(String code) => switch (code) {
  'too_large' => packageProblemMessage(PackageProblem.notAPackage),
  'not_found' => 'Pliku nie ma już w\u00a0tym miejscu.',
  'no_access' => 'System nie dał dostępu do pliku.',
  'busy' => 'Okno wyboru pliku jest już otwarte.',
  _ => 'Nie da się odczytać pliku. Wybierz go jeszcze raz.',
};
