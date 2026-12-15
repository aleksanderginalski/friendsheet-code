import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'app/friendsheet_app.dart';
import 'data/data_location.dart';
import 'data/database.dart';
import 'import/copy_documents.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final DataLocation location = DataLocation.inDirectory(
    await getApplicationSupportDirectory(),
  );
  // ISSUE-004: the database opens at every start, so the first start creates it and a file of another schema version
  // stops the app here, visibly, with the file untouched (database.dart → migration).
  final FriendsheetDatabase database = await openAppDatabase(location);
  runApp(
    FriendsheetApp(
      database: database,
      location: location,
      documents: const PlatformCopyDocuments(),
      cacheDirectory: getTemporaryDirectory,
    ),
  );
}

/// The database in the app's private support directory ([DataLocation]), opened and checked.
Future<FriendsheetDatabase> openAppDatabase(DataLocation location) async {
  final FriendsheetDatabase database = FriendsheetDatabase.atFile(
    location.databaseFile,
  );
  // drift opens lazily; the first query creates the file or checks its version now, not on the first screen.
  await database.customSelect('PRAGMA user_version').getSingle();
  return database;
}
