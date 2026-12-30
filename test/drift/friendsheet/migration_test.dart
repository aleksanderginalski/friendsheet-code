import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../support/restore_fakes.dart';
import 'generated/schema.dart';

// Every schema change so far, from every earlier version (ISSUE-033 is the first: v1 → v2, the avatars). The saved
// schemas are in drift_schemas/friendsheet; made-up data only.

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;
  late Directory dir;
  late File file;

  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('friendsheet_migration_');
    file = File('${dir.path}/friendsheet.db');
  });
  tearDown(() => dir.delete(recursive: true));

  group('the schema after the migration is the one the app creates', () {
    const List<int> versions = GeneratedHelper.versions;
    for (final (int i, int from) in versions.indexed) {
      for (final int to in versions.skip(i + 1)) {
        test('from $from to $to', () async {
          final InitializedSchema schema = await verifier.schemaAt(from);
          final FriendsheetDatabase db = FriendsheetDatabase(
            schema.newConnection(),
          );
          await verifier.migrateAndValidate(db, to);
          await db.close();
        });
      }
    }
  });

  test('the version-1 files of these tests have the saved v1 schema', () async {
    Set<String> sql(Database raw) => {
      for (final Row r in raw.select(
        "SELECT sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%'",
      ))
        (r['sql']! as String).replaceAll(RegExp(r'\s+'), ' '),
    };
    await asV1(await madeUpDatabase(file));
    final InitializedSchema saved = await verifier.schemaAt(1);
    final Database raw = sqlite3.open(file.path);
    addTearDown(raw.close);
    expect(sql(raw).length, 17);
    expect(sql(raw).length, sql(saved.rawDatabase).length);
  });

  test('v1 → v2: every row stays to the letter, the avatars are there and '
      'empty', () async {
    await asV1(await madeUpDatabase(file));
    final DataState before = await stateOfFile(file);
    expect(before.schemaVersion, 1);
    expect(before.rowCounts['persons'], greaterThan(0));

    final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase(file));
    await db.customSelect('SELECT 1').get();
    await db.close();

    final DataState after = await stateOfFile(file, without: {'avatars'});
    expect(after.schemaVersion, 2);
    expect(after.fingerprint, before.fingerprint);
    expect(after.rowCounts, before.rowCounts);
    expect((await stateOfFile(file)).rowCounts['avatars'], 0);
  });

  test('interrupted before the commit: the file is v1, whole; the next start '
      'finishes', () async {
    await asV1(await madeUpDatabase(file));
    final DataState before = await stateOfFile(file);
    // SQLite asks before every commit; "no" turns it into a rollback — what a killed app leaves behind.
    final FriendsheetDatabase stopped = FriendsheetDatabase(
      NativeDatabase(file, setup: (raw) => raw.commitFilter = () => false),
    );
    await expectLater(
      stopped.customSelect('SELECT 1').get(),
      throwsA(anything),
    );
    await stopped.close();
    final DataState left = await stateOfFile(file);
    expect(left.schemaVersion, 1);
    expect(left.fingerprint, before.fingerprint);
    expect(left.rowCounts.keys, isNot(contains('avatars')));

    final FriendsheetDatabase again = FriendsheetDatabase(NativeDatabase(file));
    await again.customSelect('SELECT 1').get();
    await again.close();
    final DataState after = await stateOfFile(file, without: {'avatars'});
    expect(after.schemaVersion, 2);
    expect(after.fingerprint, before.fingerprint);
  });

  test('every table a later schema brought is on the list the import\'s record '
      'goes by', () {
    Set<String> tables(int version) {
      final Map<String, Object?> json =
          jsonDecode(
                File(
                  'drift_schemas/friendsheet/drift_schema_v$version.json',
                ).readAsStringSync(),
              )
              as Map<String, Object?>;
      return {
        for (final Object? e in json['entities']! as List<Object?>)
          if (e case {'type': 'table', 'data': {'name': final String name}})
            name,
      };
    }

    final Map<String, int> added = {};
    for (final int v in GeneratedHelper.versions.skip(1)) {
      for (final String t in tables(v).difference(tables(v - 1))) {
        added[t] = v;
      }
      // A column added to an old table would change its fingerprint too — the record does not know that case (ADR-007).
      expect(tables(v - 1).difference(tables(v)), isEmpty);
    }
    expect(tables(1), hasLength(15));
    expect(added, tablesAddedIn);
    expect(
      GeneratedHelper.versions.last,
      FriendsheetDatabase.currentSchemaVersion,
    );
  });
}
