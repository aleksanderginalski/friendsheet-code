import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';

import '../data/data_location.dart';
import '../data/data_state.dart';
import '../data/database.dart';

// What the app remembers about the last import (ISSUE-010, D4 = a — the author at stop #1, 2026-12-16): the data
// fingerprint right after it. Until the switch (ISSUE-023) the first version is where meetings are written and
// corrected; an import replaces everything, so a correction, a deletion or a new entry made here since the last import
// would be undone without a word. The import compares the data with this fingerprint and refuses when they differ
// (importer.dart). A deletion put back with "Cofnij" leaves the fingerprint as it was, so it does not count.
//
// Kept in `import.json` next to the database, **not in it** — like `backup.json`: inside, the record would change the
// fingerprint it records and need a schema change.
//
// A schema change changes the fingerprint too — it counts every table, an empty one as well — though the data is the
// same. The record therefore keeps its schema version, and the comparison leaves out the tables added since, as long as
// they are empty (ISSUE-033, vault ADR-007). The migration writes nothing here, so there is no step to interrupt. A
// record without a version was written at schema v1.

/// Where the fingerprint after the last import is kept, and how the data's fingerprint is taken.
abstract interface class ImportMemory {
  /// The fingerprint written after the last import; null when there is none or it cannot be read.
  Future<String?> lastFingerprint();

  /// Remembers [fingerprint] — the data right after an import.
  Future<void> remember(String fingerprint);

  /// The fingerprint of [db] now (data_state.dart → readDataState).
  Future<String> fingerprintOf(GeneratedDatabase db);

  /// Whether [db] still holds exactly what the last import left. False without a record, or with an unreadable one.
  Future<bool> unchanged(GeneratedDatabase db);
}

/// Whether [db] has the fingerprint [recorded] at schema [version]: the tables that came later do not count while they
/// are empty.
Future<bool> _stillAs(
  GeneratedDatabase db, {
  required String recorded,
  required int version,
  required Future<DataState> Function(Set<String> without) read,
}) async {
  final Set<String> later = {
    for (final MapEntry<String, int> t in tablesAddedIn.entries)
      if (t.value > version) t.key,
  };
  for (final String table in later) {
    final QueryRow row = await db
        .customSelect('SELECT count(*) AS n FROM "$table"')
        .getSingle();
    if (row.read<int>('n') > 0) return false;
  }
  return (await read(later)).fingerprint == recorded;
}

/// The phone's: `import.json` next to the database, written whole or not at all (a temporary file renamed over it).
class FileImportMemory implements ImportMemory {
  FileImportMemory(this.location);

  final DataLocation location;

  File get file => File('${location.databaseFile.parent.path}/import.json');

  @override
  Future<String?> lastFingerprint() async => (await _record())?.fingerprint;

  Future<({String fingerprint, int schema})?> _record() async {
    try {
      if (!await file.exists()) return null;
      final Object? json = jsonDecode(await file.readAsString());
      if (json is! Map<String, Object?>) return null;
      final Object? fingerprint = json['fingerprint'];
      final Object schema = json['schema'] ?? 1;
      return fingerprint is String && schema is int
          ? (fingerprint: fingerprint, schema: schema)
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
        'schema': FriendsheetDatabase.currentSchemaVersion,
        'at': DateTime.now().toUtc().toIso8601String(),
      }),
      flush: true,
    );
    await temporary.rename(file.path);
  }

  @override
  Future<String> fingerprintOf(GeneratedDatabase db) async =>
      (await readDataState(db, mediaDir: location.mediaDir)).fingerprint;

  @override
  Future<bool> unchanged(GeneratedDatabase db) async {
    final ({String fingerprint, int schema})? record = await _record();
    return record != null &&
        await _stillAs(
          db,
          recorded: record.fingerprint,
          version: record.schema,
          read: (without) =>
              readDataState(db, mediaDir: location.mediaDir, without: without),
        );
  }
}

/// For a database in memory (`tool/edit_delete_check.dart` on a PC): no photos, nothing written to disk.
class InMemoryImportMemory implements ImportMemory {
  String? _last;

  @override
  Future<String?> lastFingerprint() async => _last;

  @override
  Future<void> remember(String fingerprint) async => _last = fingerprint;

  @override
  Future<bool> unchanged(GeneratedDatabase db) async =>
      _last != null && _last == await fingerprintOf(db);

  @override
  Future<String> fingerprintOf(GeneratedDatabase db) async =>
      (await readDataState(
        db,
        mediaDir: Directory('.'),
        mediaFiles: const [],
      )).fingerprint;
}
