import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/importer.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';

// The fingerprint is ISSUE-004's measure of "the same data" (AC-6, ADR-001). Equal fingerprints mean something only if
// a single changed value — an id included — changes it. Its screen comes with ISSUE-005.
void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await importCopy(db, fakeCopy());
  });
  tearDown(() => db.close());

  test(
    'two reads of the same data give the same fingerprint, schema version and row counts',
    () async {
      final DataState a = await readDataState(db, mediaDir: Directory('brak'));
      final DataState b = await readDataState(db, mediaDir: Directory('brak'));
      expect(b.fingerprint, a.fingerprint);
      expect(a.schemaVersion, FriendsheetDatabase.currentSchemaVersion);
      expect(a.rowCounts['meetings'], 6);
      expect(a.rowCounts.keys, isNot(contains('sqlite_sequence')));
      expect(a.mediaFileCount, 0);
      expect(a.shortFingerprint, hasLength(16));
    },
  );

  for (final (String what, String sql) in [
    (
      'one letter of one note',
      "UPDATE notes SET content = content || '.' WHERE position = 2",
    ),
    ('one id', 'UPDATE notes SET id = 99 WHERE id = 4'),
    (
      'one empty text against null',
      "UPDATE persons SET last_name = '' WHERE last_name IS NULL",
    ),
    (
      'one microsecond',
      "UPDATE meetings SET created_at = replace(created_at, '003004Z', '003005Z')",
    ),
    (
      'one row more',
      "INSERT INTO media (relative_path) VALUES ('testowe.jpg')",
    ),
  ]) {
    test('changes with $what', () async {
      final String before = await fingerprintOf(db);
      await db.customStatement(sql);
      expect(await fingerprintOf(db), isNot(before));
    });
  }
}
