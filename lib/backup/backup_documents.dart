import 'dart:io';

import 'package:flutter/services.dart';

/// The key file and the backup file the author places in the system "save as" window (Storage Access Framework). The
/// app keeps a permission to the backup file and nothing else — no API keys, no OAuth, no `INTERNET` permission: the
/// cloud app behind the window (Google Drive) uploads (vault ADR-004).
///
/// Taken from Grobing's `documents.dart` and cut down to writing (ISSUE-006); reading stays in
/// `lib/import/copy_documents.dart` until restore (ISSUE-007). Codes of a failed call: `not_found`, `no_access`,
/// `write_failed`, `busy`, `no_window`.
abstract interface class BackupDocuments {
  /// Opens the "save as" window with [suggestedName]; the document's URI, or null when the author closes the window.
  Future<String?> createDocument(String suggestedName);

  /// Keeps read and write access to [uri] across restarts. Fails with `no_access` when the provider granted read only.
  Future<void> keepAccess(String uri);

  Future<void> releaseAccess(String uri);

  /// Whether the persisted read and write access to [uri] still exists.
  Future<bool> hasAccess(String uri);

  /// Replaces the content of [uri] with [file] (mode `"wt"`: truncate, then write).
  Future<void> writeFile(String uri, File file);
}

/// [BackupDocuments] over the native channel in `BackupDocuments.kt`.
class PlatformBackupDocuments implements BackupDocuments {
  const PlatformBackupDocuments();

  static const MethodChannel _channel = MethodChannel(
    'com.friendsheet.journal/backup-documents',
  );

  @override
  Future<String?> createDocument(String suggestedName) =>
      _channel.invokeMethod<String>('createDocument', {'name': suggestedName});

  @override
  Future<void> keepAccess(String uri) =>
      _channel.invokeMethod<void>('keepAccess', {'uri': uri});

  @override
  Future<void> releaseAccess(String uri) =>
      _channel.invokeMethod<void>('releaseAccess', {'uri': uri});

  @override
  Future<bool> hasAccess(String uri) async =>
      await _channel.invokeMethod<bool>('hasAccess', {'uri': uri}) ?? false;

  @override
  Future<void> writeFile(String uri, File file) =>
      _channel.invokeMethod<void>('writeFile', {'uri': uri, 'path': file.path});
}
