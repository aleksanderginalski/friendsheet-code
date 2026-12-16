import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';

import '../data/data_location.dart';
import '../data/data_state.dart';

// What the app remembers about the last import (ISSUE-010, D4 = a — the author at stop #1, 2026-12-16): the data
// fingerprint right after it. Until the switch (ISSUE-023) the first version is where meetings are written and
// corrected; an import replaces everything, so a correction, a deletion or a new entry made here since the last import
// would be undone without a word. The import compares the data with this fingerprint and refuses when they differ
// (importer.dart). A deletion put back with "Cofnij" leaves the fingerprint as it was, so it does not count.
//
// Kept in `import.json` next to the database, **not in it** — like `backup.json`: inside, the record would change the
// fingerprint it records and need a schema change. A schema change before ISSUE-023 (ISSUE-017) changes the fingerprint
// too, so its migration must write the record again when it matched before the migration.

/// Where the fingerprint after the last import is kept, and how the data's fingerprint is taken.
abstract interface class ImportMemory {
  /// The fingerprint written after the last import; null when there is none or it cannot be read.
  Future<String?> lastFingerprint();

  /// Remembers [fingerprint] — the data right after an import.
  Future<void> remember(String fingerprint);

  /// The fingerprint of [db] now (data_state.dart → readDataState).
  Future<String> fingerprintOf(GeneratedDatabase db);
}

/// The phone's: `import.json` next to the database, written whole or not at all (a temporary file renamed over it).
class FileImportMemory implements ImportMemory {
  FileImportMemory(this.location);

  final DataLocation location;

  File get file => File('${location.databaseFile.parent.path}/import.json');

  @override
  Future<String?> lastFingerprint() async {
    try {
      if (!await file.exists()) return null;
      final Object? json = jsonDecode(await file.readAsString());
      return json is Map<String, Object?> && json['fingerprint'] is String
          ? json['fingerprint']! as String
          : null;
    } on Object {
      // Unreadable is unknown: the import refuses, the safe side.
      return null;
    }
  }

  @override
  Future<void> remember(String fingerprint) async {
    final File temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({
        'fingerprint': fingerprint,
        'at': DateTime.now().toUtc().toIso8601String(),
      }),
      flush: true,
    );
    await temporary.rename(file.path);
  }

  @override
  Future<String> fingerprintOf(GeneratedDatabase db) async =>
      (await readDataState(db, mediaDir: location.mediaDir)).fingerprint;
}

/// For a database in memory (`tool/edit_delete_check.dart` on a PC): no photos, nothing written to disk.
class InMemoryImportMemory implements ImportMemory {
  String? _last;

  @override
  Future<String?> lastFingerprint() async => _last;

  @override
  Future<void> remember(String fingerprint) async => _last = fingerprint;

  @override
  Future<String> fingerprintOf(GeneratedDatabase db) async =>
      (await readDataState(
        db,
        mediaDir: Directory('.'),
        mediaFiles: const [],
      )).fingerprint;
}
