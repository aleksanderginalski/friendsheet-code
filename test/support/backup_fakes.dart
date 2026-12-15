import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:friendsheet/backup/age/age.dart';
import 'package:friendsheet/backup/background.dart';
import 'package:friendsheet/backup/backup_archive.dart';
import 'package:friendsheet/backup/backup_documents.dart';
import 'package:friendsheet/backup/backup_service.dart';
import 'package:friendsheet/backup/backup_settings.dart';
import 'package:friendsheet/backup/tar_reader.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';

// ISSUE-006: the backup's system windows, data lock and WorkManager, made up for tests — taken from Grobing's
// test/support/backup_fakes.dart and cut to what Friendsheet's backup uses.

/// The system "save as" window and the provider behind it, as files in [root]. Each [createDocument] answers with the
/// next entry of [answers]: a file name, or null for "the author closed the window".
class FakeBackupDocuments implements BackupDocuments {
  FakeBackupDocuments(this.root, {List<String?>? answers})
    : _answers = answers ?? [backupKeyFileName, backupFileName];

  final Directory root;
  final List<String?> _answers;
  final Set<String> kept = {};
  final List<String> suggestedNames = [];

  /// When set, [writeFile] fails like the native side does.
  PlatformException? writeError;

  /// A failure for one document only, by its name — e.g. the backup file, after the key file was saved.
  final Map<String, PlatformException> writeErrorFor = {};

  /// When set, [createDocument] waits for it — the system window still open.
  Completer<void>? windowGate;

  /// When set, [createDocument] throws it — e.g. an `Error`, not an `Exception`.
  Object? createError;

  /// When set, [writeFile] waits for it — a backup the test can catch in the middle.
  Completer<void>? writeGate;

  File fileFor(String uri) => File('${root.path}/${Uri.parse(uri).path}');

  static String uriOf(String name) => 'content://fake/$name';

  /// Adds answers for the next windows (a second setup).
  void answer(List<String?> names) => _answers.addAll(names);

  @override
  Future<String?> createDocument(String suggestedName) async {
    suggestedNames.add(suggestedName);
    if (windowGate != null) await windowGate!.future;
    if (createError != null) throw createError!;
    final String? name = _answers.removeAt(0);
    if (name == null) return null;
    final String uri = uriOf(name);
    fileFor(uri).createSync(recursive: true);
    return uri;
  }

  @override
  Future<void> keepAccess(String uri) async => kept.add(uri);

  @override
  Future<void> releaseAccess(String uri) async => kept.remove(uri);

  @override
  Future<bool> hasAccess(String uri) async => kept.contains(uri);

  /// Completed when a [writeFile] starts — the backup has its snapshot and is writing to "Drive".
  final Completer<void> writeStarted = Completer<void>();

  @override
  Future<void> writeFile(String uri, File file) async {
    if (!writeStarted.isCompleted) writeStarted.complete();
    if (writeGate != null) await writeGate!.future;
    if (writeError != null) throw writeError!;
    final PlatformException? forThis =
        writeErrorFor[Uri.parse(uri).pathSegments.last];
    if (forThis != null) throw forThis;
    await file.copy(fileFor(uri).path);
  }
}

/// The native data lock as one object several users can share — like two Flutter engines in one process.
class FakeDataLock implements DataLock {
  bool held = false;

  /// How many times the lock was taken.
  int acquired = 0;

  @override
  Future<bool> tryAcquire() async {
    if (held) return false;
    held = true;
    acquired++;
    return true;
  }

  @override
  Future<void> release() async => held = false;
}

/// WorkManager as a counter of requests.
class FakeBackgroundBackups implements BackgroundBackups {
  int requests = 0;

  /// When set, [request] fails like a broken channel.
  Object? error;

  @override
  Future<void> request() async {
    if (error != null) throw error!;
    requests++;
  }
}

/// The identity inside a key file the setup wrote — what a PC does with the key file and the passphrase.
Future<X25519Identity> identityFromKeyFile(
  File keyFile,
  String passphrase,
) async {
  final List<int> plain = [];
  await for (final List<int> chunk in ageDecrypt(keyFile.openRead(), [
    ScryptIdentity(passphrase),
  ])) {
    plain.addAll(chunk);
  }
  final String line = utf8
      .decode(plain)
      .split('\n')
      .singleWhere((l) => l.startsWith('AGE-SECRET-KEY-1'));
  return X25519Identity.parse(line);
}

/// Opens a backup file as a PC does — age, then gzip, then tar — into [into]; the archive's entries in order.
Future<List<TarEntry>> openBackupFile(
  File backup,
  AgeIdentity identity,
  Directory into,
) async {
  await into.create(recursive: true);
  return extractTar(
    ageDecrypt(backup.openRead(), [identity]).transform(gzip.decoder),
    into,
    maxBytes: 1 << 30,
  );
}

/// The manifest of a backup opened by [openBackupFile].
BackupManifest manifestIn(Directory opened) => BackupManifest.fromJson(
  jsonDecode(File('${opened.path}/$backupManifestName').readAsStringSync())
      as Map<String, Object?>,
);

/// A [BackupService] with everything under [tmp]: data (`data/`), scratch space (`cache/backup`), settings, "Drive"
/// ([FakeBackupDocuments.root]).
BackupService backupServiceIn(
  Directory tmp,
  FriendsheetDatabase db,
  BackupDocuments documents, {
  DateTime Function()? clock,
  DataLock? lock,
  BackgroundBackups? background,
}) {
  final DataLocation location = DataLocation.inDirectory(
    Directory('${tmp.path}/data'),
  );
  return BackupService(
    database: db,
    location: location,
    workDir: Directory('${tmp.path}/cache/backup'),
    settings: BackupSettingsStore(backupSettingsFile(location)),
    documents: documents,
    lock: lock ?? FakeDataLock(),
    background: background,
    clock: clock,
  );
}
