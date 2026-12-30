import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../backup/tar_reader.dart';
import '../backup/tar_writer.dart';
import '../photos/jpeg_header.dart';
import '../photos/photo_preparer.dart';

// A package of photos made on the computer (ISSUE-018, vault ADR-006): a tar with `paczka.json` first and then the
// photos. The computer's tool writes it (tool/photo_folder.dart), the phone reads it. It holds no name, no person and
// no date: a meeting is its id from the first version (`meetings.legacy_id`, ADR-001).
//
// Pure Dart, so tests and tool/photo_package_check.dart run the same code as the phone.

const String packageFormat = 'friendsheet-package';
const int packageVersion = 1;
const String photosKind = 'photos';
const String packageManifestName = 'paczka.json';
const String packagePhotoPrefix = 'photos/';

/// The most bytes a package may unpack to. The real folder makes about 150 MB (H3).
const int packageMaxBytes = 2 * 1024 * 1024 * 1024;

final RegExp _photoPath = RegExp(r'^photos/[0-9a-f]{32}\.jpg$');

/// One photo of a package and the meeting it goes to.
class PackagePhoto {
  const PackagePhoto({
    required this.file,
    required this.sha256,
    required this.meetingLegacyId,
  });

  /// `<32 hex>.jpg` — the start of [sha256], so the same photo always has the same name (ADR-006 point 3).
  final String file;
  final String sha256;
  final String meetingLegacyId;
}

/// Why a package was refused — the screen's sentence for each is in photo_package_screen.dart.
enum PackageProblem {
  /// Not a package of this app at all.
  notAPackage,

  /// Made by a newer tool than this app knows.
  newer,

  /// A file is missing, extra or not what the list says.
  damaged,

  /// A photo is not a JPEG, is larger than 2048 px or still carries the camera's metadata.
  photoRefused,

  /// More than [packageMaxBytes], or the phone is out of space.
  noSpace,
}

class PackageRefused implements Exception {
  const PackageRefused(this.problem);

  final PackageProblem problem;

  @override
  String toString() => 'PackageRefused: ${problem.name}';
}

/// A checked package, unpacked: its photos lie in [directory] under `photos/`.
class OpenedPhotoPackage {
  const OpenedPhotoPackage({required this.directory, required this.photos});

  final Directory directory;

  /// In the package's order — the order they get at their meetings.
  final List<PackagePhoto> photos;

  File fileOf(PackagePhoto photo) =>
      File('${directory.path}/$packagePhotoPrefix${photo.file}');
}

/// The name of a photo whose bytes have [sha256].
String packagePhotoName(String sha256) => '${sha256.substring(0, 32)}.jpg';

/// Unpacks [archive] into [target] (emptied first) and checks all of it. Throws [PackageRefused] — with [target] gone —
/// when anything at all is wrong: a package is taken whole or not at all.
Future<OpenedPhotoPackage> openPhotoPackage(
  File archive,
  Directory target, {
  int maxBytes = packageMaxBytes,
}) async {
  if (await target.exists()) await target.delete(recursive: true);
  await target.create(recursive: true);
  bool ok = false;
  try {
    final List<TarEntry> entries = await extractTar(
      archive.openRead(),
      target,
      maxBytes: maxBytes,
      accept: (path) =>
          path == packageManifestName || _photoPath.hasMatch(path),
    );
    if (entries.isEmpty || entries.first.path != packageManifestName) {
      throw const PackageRefused(PackageProblem.notAPackage);
    }
    final List<PackagePhoto> photos = _readManifest(
      await File('${target.path}/$packageManifestName').readAsBytes(),
    );
    final Map<String, String> inArchive = {
      for (final TarEntry e in entries.skip(1)) e.path: e.sha256,
    };
    final Set<String> listed = {};
    for (final PackagePhoto photo in photos) {
      final String path = '$packagePhotoPrefix${photo.file}';
      if (inArchive[path] != photo.sha256) {
        throw const PackageRefused(PackageProblem.damaged);
      }
      if (!listed.add(path)) continue;
      final JpegHeader? header = readJpegHeader(
        await File('${target.path}/$path').readAsBytes(),
      );
      if (header == null ||
          header.hasMetadata ||
          header.width > photoMaxEdge ||
          header.height > photoMaxEdge) {
        throw const PackageRefused(PackageProblem.photoRefused);
      }
    }
    // A file the list does not know would be a photo the author never agreed to.
    if (listed.length != inArchive.length) {
      throw const PackageRefused(PackageProblem.damaged);
    }
    ok = true;
    return OpenedPhotoPackage(directory: target, photos: photos);
  } on TarFormatException catch (e) {
    // The first header decides: a picked photo or a backup is "not a package", a cut package is "damaged".
    throw PackageRefused(
      await _startsLikeAPackage(archive) &&
              e.message != 'Unexpected file in archive'
          ? PackageProblem.damaged
          : PackageProblem.notAPackage,
    );
  } on TarBudgetException {
    throw const PackageRefused(PackageProblem.noSpace);
  } on FileSystemException catch (e) {
    throw PackageRefused(
      e.osError?.errorCode == 28
          ? PackageProblem.noSpace
          : PackageProblem.damaged,
    );
  } finally {
    if (!ok) await _deleteQuietly(target);
  }
}

Future<bool> _startsLikeAPackage(File archive) async {
  try {
    final List<int> head = await archive
        .openRead(0, packageManifestName.length)
        .expand((b) => b)
        .toList();
    return latin1.decode(head) == packageManifestName;
  } on FileSystemException {
    return false;
  }
}

List<PackagePhoto> _readManifest(Uint8List bytes) {
  final Object? json;
  try {
    json = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw const PackageRefused(PackageProblem.notAPackage);
  }
  if (json is! Map<String, Object?> || json['format'] != packageFormat) {
    throw const PackageRefused(PackageProblem.notAPackage);
  }
  final Object? version = json['version'];
  if (version is! int) throw const PackageRefused(PackageProblem.damaged);
  if (version > packageVersion || json['kind'] != photosKind) {
    throw const PackageRefused(PackageProblem.newer);
  }
  final Object? photos = json['photos'];
  if (photos is! List<Object?> || photos.isEmpty) {
    throw const PackageRefused(PackageProblem.damaged);
  }
  final RegExp digest = RegExp(r'^[0-9a-f]{64}$');
  return [
    for (final Object? p in photos)
      switch (p) {
        {
          'file': final String file,
          'sha256': final String sha,
          'meeting': final String meeting,
        }
            when digest.hasMatch(sha) &&
                file == packagePhotoName(sha) &&
                meeting.isNotEmpty =>
          PackagePhoto(file: file, sha256: sha, meetingLegacyId: meeting),
        _ => throw const PackageRefused(PackageProblem.damaged),
      },
  ];
}

/// Writes a package of [photos] — each a prepared JPEG (ADR-005) and its meeting — to [output], whole or not at all.
/// The same photo at the same meeting goes in once. Returns how many photos are listed.
Future<int> writePhotoPackage(
  List<({File file, String meetingLegacyId})> photos,
  File output, {
  required DateTime createdAt,
}) async {
  final List<PackagePhoto> listed = [];
  final Map<String, File> files = {};
  final Set<(String, String)> seen = {};
  for (final (:File file, :String meetingLegacyId) in photos) {
    final String digest = (await sha256.bind(file.openRead()).first).toString();
    if (!seen.add((digest, meetingLegacyId))) continue;
    listed.add(
      PackagePhoto(
        file: packagePhotoName(digest),
        sha256: digest,
        meetingLegacyId: meetingLegacyId,
      ),
    );
    files.putIfAbsent(packagePhotoName(digest), () => file);
  }
  final Uint8List manifest = utf8.encode(
    const JsonEncoder.withIndent(' ').convert({
      'format': packageFormat,
      'version': packageVersion,
      'kind': photosKind,
      'createdAt': createdAt.toUtc().toIso8601String(),
      'photos': [
        for (final PackagePhoto p in listed)
          {'file': p.file, 'sha256': p.sha256, 'meeting': p.meetingLegacyId},
      ],
    }),
  );
  final File temporary = File('${output.path}.czesc');
  final IOSink sink = temporary.openWrite();
  try {
    sink
      ..add(tarFileHeader(packageManifestName, manifest.length, createdAt))
      ..add(manifest)
      ..add(tarPadding(manifest.length));
    for (final MapEntry<String, File> e in files.entries) {
      final Uint8List bytes = await e.value.readAsBytes();
      sink
        ..add(
          tarFileHeader('$packagePhotoPrefix${e.key}', bytes.length, createdAt),
        )
        ..add(bytes)
        ..add(tarPadding(bytes.length));
      await sink.flush();
    }
    sink.add(tarEnd());
    await sink.flush();
  } finally {
    await sink.close();
  }
  if (await output.exists()) await output.delete();
  await temporary.rename(output.path);
  return listed.length;
}

Future<void> _deleteQuietly(Directory directory) async {
  try {
    if (await directory.exists()) await directory.delete(recursive: true);
  } on FileSystemException {
    // Whatever stays goes at the app's next start (clearPhotoStaging).
  }
}
