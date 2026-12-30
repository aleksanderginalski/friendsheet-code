import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:friendsheet/import/copy_documents.dart';

/// The system "open" window, made up for tests (ISSUE-005): it "picks" [content] — a made-up copy — or nothing, and
/// fails with the native channel's codes on demand.
class FakeCopyDocuments implements CopyDocuments {
  FakeCopyDocuments({
    this.content,
    this.bytes,
    this.name = 'kopia-wymyslona.json',
    this.openError,
    this.infoError = false,
    this.readError,
    this.readGate,
    this.openGate,
  });

  /// What the picked file holds; null = the author closes the window.
  String? content;

  /// A picked file that is not text (a photo package, ISSUE-018); wins over [content].
  List<int>? bytes;

  List<int>? get _picked =>
      bytes ?? (content == null ? null : utf8.encode(content!));
  String? name;

  /// A channel code thrown by [openDocument] / [readFile].
  String? openError;
  bool infoError;
  String? readError;

  /// When set, [readFile] waits for it — an import the test can catch in the middle.
  Completer<void>? readGate;

  /// When set, [openDocument] waits for it — the system window still open.
  Completer<void>? openGate;

  int opened = 0;
  int? lastMaxBytes;
  File? lastTarget;

  /// Free bytes in the app's storage (ISSUE-007: the restore checks it; the import does not).
  int free = 1 << 34;

  static const String uri = 'content://testowy.dostawca/document/kopia';

  @override
  Future<String?> openDocument() async {
    opened++;
    if (openGate != null) await openGate!.future;
    if (openError != null) throw PlatformException(code: openError!);
    return _picked == null ? null : uri;
  }

  @override
  Future<DocumentInfo> documentInfo(String uri) async {
    if (infoError) throw PlatformException(code: 'no_access');
    return DocumentInfo(name: name, size: _picked!.length);
  }

  @override
  Future<void> readFile(
    String uri,
    File target, {
    required int maxBytes,
  }) async {
    lastMaxBytes = maxBytes;
    lastTarget = target;
    if (readGate != null) await readGate!.future;
    if (readError != null) throw PlatformException(code: readError!);
    await target.writeAsBytes(_picked!);
  }

  @override
  Future<int> freeSpace() async => free;
}
