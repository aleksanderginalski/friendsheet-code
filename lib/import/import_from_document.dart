// The import from the "Stan danych" screen (ISSUE-005): the author picks the first version's copy in the system
// window, the app copies it into its own cache, imports it with ISSUE-004's engine and deletes the copy.
//
// Interrupted anywhere, the data stays as it was: the cache copy is not the data, and the import is one transaction
// (importer.dart). A cache copy left behind by a killed app is deleted at the start of the next import. The picked
// file is only read.
//
// ISSUE-006: the import holds the data lock from before the window to its end, like every backup, so it never runs
// into a backup reading the same database file; a committed import asks for a background backup, because its
// `customStatement` writes notify no drift stream.
import 'dart:io';

import 'package:flutter/services.dart';

import '../backup/background.dart';
import '../data/database.dart';
import 'copy_documents.dart';
import 'import_record.dart';
import 'importer.dart';

/// The largest file the import reads: it holds the whole file in memory. The real copy has 1,3 MB.
const int copyMaxBytes = 50 * 1024 * 1024;

/// The cache copy's name inside the app's temporary directory.
const String importCacheFileName = 'import-kopii.json';

/// What happened after the author tapped "Wczytaj kopię".
sealed class DocumentImport {
  const DocumentImport();
}

/// The window was closed without a file: nothing happened.
class ImportCancelled extends DocumentImport {
  const ImportCancelled();
}

/// The file could not be read: nothing was imported. [message] never holds a path or content.
class ImportReadFailed extends DocumentImport {
  const ImportReadFailed(this.message, {this.name, this.size});

  final String message;
  final String? name;
  final int? size;
}

/// The import itself failed with an unexpected error. The transaction rolls back, so whatever the screen reads next
/// is what the app holds. [errorType] is the error's type only, never its text, which could quote data.
class ImportFailed extends DocumentImport {
  const ImportFailed(this.errorType, {this.name, this.size});

  final String errorType;
  final String? name;
  final int? size;
}

/// The import ran: [report] says whether it committed or refused.
class ImportDone extends DocumentImport {
  const ImportDone(this.report, {this.name, this.size, required this.elapsed});

  final ImportReport report;
  final String? name;
  final int? size;

  /// From the file picked to the end of the import — the time ISSUE-005 measures.
  final Duration elapsed;
}

/// Opens the system window and imports the picked copy into [db], with [cacheDir] for the temporary copy.
///
/// [lock] is the data lock the backup holds too: taken before the window opens, released at the end; taken elsewhere
/// → a refusal with [dataBusyMessage], before any window. [onPicked] is called once a file is picked, before anything
/// is read — the screen shows its progress from then on. [onImported] is called after a committed import, for the
/// backup.
Future<DocumentImport> importFromDocument(
  FriendsheetDatabase db,
  CopyDocuments documents,
  Directory cacheDir, {
  required DataLock lock,
  ImportMemory? memory,
  void Function()? onPicked,
  Future<void> Function()? onImported,
}) async {
  if (!await lock.tryAcquire()) {
    return const ImportReadFailed(dataBusyMessage);
  }
  final DocumentImport result;
  try {
    result = await _importLocked(
      db,
      documents,
      cacheDir,
      memory: memory,
      onPicked: onPicked,
    );
  } finally {
    await lock.release();
  }
  if (result is ImportDone && result.report.imported) {
    await onImported?.call();
  }
  return result;
}

Future<DocumentImport> _importLocked(
  FriendsheetDatabase db,
  CopyDocuments documents,
  Directory cacheDir, {
  ImportMemory? memory,
  void Function()? onPicked,
}) async {
  final File cache = File('${cacheDir.path}/$importCacheFileName');
  await _deleteIfThere(cache);

  final String? uri;
  try {
    uri = await documents.openDocument();
  } on PlatformException catch (e) {
    return ImportReadFailed(_readMessage(e.code));
  }
  if (uri == null) return const ImportCancelled();
  onPicked?.call();

  final Stopwatch clock = Stopwatch()..start();
  DocumentInfo info = const DocumentInfo();
  try {
    info = await documents.documentInfo(uri);
  } on PlatformException {
    // Name and size are for the screen only; reading the file decides whether the import can go on.
  }

  try {
    try {
      await documents.readFile(uri, cache, maxBytes: copyMaxBytes);
    } on PlatformException catch (e) {
      return ImportReadFailed(
        _readMessage(e.code),
        name: info.name,
        size: info.size,
      );
    }
    final ImportReport report;
    try {
      report = await importCopyFile(db, cache, memory: memory);
    } catch (e) {
      return ImportFailed(
        e.runtimeType.toString(),
        name: info.name,
        size: info.size,
      );
    }
    return ImportDone(
      report,
      name: info.name,
      size: info.size,
      elapsed: clock.elapsed,
    );
  } finally {
    await _deleteIfThere(cache);
  }
}

String _readMessage(String code) => switch (code) {
  'too_large' =>
    'plik jest większy niż ${copyMaxBytes ~/ (1024 * 1024)} MB — to nie jest kopia pierwszej wersji',
  'not_found' => 'pliku nie ma już w tym miejscu',
  'no_access' => 'system nie dał dostępu do pliku',
  'busy' => 'okno wyboru pliku jest już otwarte',
  _ => 'nie da się odczytać pliku',
};

Future<void> _deleteIfThere(File file) async {
  if (await file.exists()) await file.delete();
}
