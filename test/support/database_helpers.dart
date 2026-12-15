import 'dart:io';

import 'package:drift/drift.dart' show QueryRow, Variable, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';

/// A fresh, empty database in memory. Tests open several at once on purpose (a fresh one against a used one), each
/// with its own executor, so drift's warning about one class opened twice does not apply.
FriendsheetDatabase memoryDatabase() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  return FriendsheetDatabase(NativeDatabase.memory());
}

/// The data fingerprint of [db] — ADR-001's measure of "the same data". No photos exist yet.
Future<String> fingerprintOf(FriendsheetDatabase db) async =>
    (await readDataState(
      db,
      mediaDir: Directory('.'),
      mediaFiles: const [],
    )).fingerprint;

/// The rows of [sql] as plain maps; [args] are texts or integers for `?`.
Future<List<Map<String, Object?>>> rows(
  FriendsheetDatabase db,
  String sql, [
  List<Object> args = const [],
]) async => [
  for (final QueryRow row
      in await db
          .customSelect(
            sql,
            variables: [
              for (final Object a in args)
                a is int ? Variable<int>(a) : Variable<String>(a as String),
            ],
          )
          .get())
    row.data,
];
