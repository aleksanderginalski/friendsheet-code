import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';

// ISSUE-003 AC-5: what the app creates is what the code says. The way from the earlier versions is in
// migration_test.dart.
void main() {
  test(
    'a database created by the app matches the code\'s own schema',
    () async {
      final FriendsheetDatabase db = FriendsheetDatabase(
        NativeDatabase.memory(),
      );
      addTearDown(db.close);

      await db.validateDatabaseSchema();
    },
  );
}
