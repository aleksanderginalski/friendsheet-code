import 'dart:io';

import 'package:flutter/services.dart';

/// What the system says about a picked document.
class DocumentInfo {
  const DocumentInfo({this.name, this.size, this.writable = false});

  /// The name the window showed, for the screen; null when the provider does not say.
  final String? name;

  /// Bytes, or null when the provider does not know (remote files may not).
  final int? size;

  /// Whether the provider lets the app write the document (`FLAG_SUPPORTS_WRITE`): a restored phone may then keep
  /// backing up to the file it was restored from (ISSUE-007; Grobing ISSUE-009, D3).
  final bool writable;
}

/// Files picked by the author in the system "open" window (Storage Access Framework) — taken from Grobing's
/// `documents.dart`, reading side: the first version's copy for the import (ISSUE-005), the backup file and the key file
/// for the restore (ISSUE-007). No plugin and no permission: the window grants access to the one file picked, and only
/// the restore keeps it, for the backup file (`BackupDocuments.keepAccess`).
abstract interface class CopyDocuments {
  /// Opens the "open" window; the document's URI, or null when the author closes the window.
  Future<String?> openDocument();

  Future<DocumentInfo> documentInfo(String uri);

  /// Copies [uri] into [target]; fails with code `too_large` once more than [maxBytes] arrive and leaves no partial
  /// [target] behind. Other codes: `not_found`, `no_access`, `read_failed`.
  Future<void> readFile(String uri, File target, {required int maxBytes});

  /// Bytes free in the app's private storage, where the restore stages its files.
  Future<int> freeSpace();
}

/// [CopyDocuments] over the native channel in `CopyDocuments.kt`.
class PlatformCopyDocuments implements CopyDocuments {
  const PlatformCopyDocuments();

  static const MethodChannel _channel = MethodChannel(
    'com.friendsheet.journal/documents',
  );

  @override
  Future<String?> openDocument() =>
      _channel.invokeMethod<String>('openDocument');

  @override
  Future<DocumentInfo> documentInfo(String uri) async {
    final Map<Object?, Object?> info = (await _channel
        .invokeMapMethod<Object?, Object?>('documentInfo', {'uri': uri}))!;
    return DocumentInfo(
      name: info['name'] as String?,
      size: info['size'] as int?,
      writable: info['writable'] as bool? ?? false,
    );
  }

  @override
  Future<void> readFile(String uri, File target, {required int maxBytes}) =>
      _channel.invokeMethod<void>('readFile', {
        'uri': uri,
        'path': target.path,
        'maxBytes': maxBytes,
      });

  @override
  Future<int> freeSpace() async =>
      (await _channel.invokeMethod<int>('freeSpace'))!;
}
