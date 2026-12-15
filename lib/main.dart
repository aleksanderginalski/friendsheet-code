import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'app/friendsheet_app.dart';
import 'data/data_location.dart';
import 'data/database.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // ISSUE-004: the database opens at every start, so the first start creates it and a file of another schema version
  // stops the app here, visibly, with the file untouched (database.dart → migration). No screen reads it yet; the
  // "Stan danych" screen (ISSUE-005) is the first to get it.
  await openAppDatabase();
  runApp(const FriendsheetApp());
}

/// The database in the app's private support directory ([DataLocation]), opened and checked.
Future<FriendsheetDatabase> openAppDatabase() async {
  final Directory support = await getApplicationSupportDirectory();
  final FriendsheetDatabase database = FriendsheetDatabase.atFile(
    DataLocation.inDirectory(support).databaseFile,
  );
  // drift opens lazily; the first query creates the file or checks its version now, not on the first screen.
  await database.customSelect('PRAGMA user_version').getSingle();
  return database;
}
