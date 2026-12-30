import 'dart:io';

import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' show Database;

import 'database.dart';

/// The tables whose words are the author's own: notes, nicknames and topics to talk about (ISSUE-020; vault
/// 05_DESIGN/pokazywanie.md → What disappears). In the showing mode they are empty. A table added by a later schema must
/// be put here or on the list of the shown ones in `test/data/show_database_test.dart`, or that test fails.
const List<String> privateTables = [
  'notes',
  'nicknames',
  'topics',
  'topic_persons',
];

/// The journal for the showing mode: a second connection to [file], which reads and cannot write, and in which every one
/// of [privateTables] is empty. The screens need no condition of their own to keep a note away — it never reaches them.
///
/// Opened while the app's own connection stays open; the file is there and has this app's schema.
FriendsheetDatabase openShowDatabase(File file) => FriendsheetDatabase(
  NativeDatabase.createInBackground(file, setup: hidePrivateTables),
);

/// Covers every private table of [raw] with an empty temporary one of the same name — SQLite looks for a name without a
/// schema in `temp` first — and then refuses every write. Runs before drift's first statement.
void hidePrivateTables(Database raw) {
  // A phone may have no directory SQLite would put temporary files in.
  raw.execute('PRAGMA temp_store = MEMORY');
  for (final String table in privateTables) {
    raw.execute(
      'CREATE TEMP TABLE "$table" AS SELECT * FROM main."$table" WHERE 0',
    );
  }
  raw.execute('PRAGMA query_only = ON');
}
