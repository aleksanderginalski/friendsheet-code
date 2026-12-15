import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'app/friendsheet_app.dart';
import 'backup/background.dart';
import 'backup/background_backup.dart';
import 'backup/backup_documents.dart';
import 'backup/backup_service.dart';
import 'backup/backup_settings.dart';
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
  const PlatformBackground background = PlatformBackground();
  final BackupService backup = BackupService(
    database: database,
    location: location,
    workDir: _backupWorkDir(await getTemporaryDirectory()),
    settings: BackupSettingsStore(backupSettingsFile(location)),
    documents: const PlatformBackupDocuments(),
    lock: background,
    background: background,
  );
  // The start is a trigger too (ISSUE-006): it catches any change that no write notified. In the background, so the
  // first screen does not wait for it.
  unawaited(backup.requestBackgroundOnStart());
  runApp(
    FriendsheetApp(
      database: database,
      location: location,
      documents: const PlatformCopyDocuments(),
      cacheDirectory: getTemporaryDirectory,
      backup: backup,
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

/// Scratch space of every backup, from the button or the background — one at a time (the data lock). Private to the
/// app; the snapshot in it is the data in the clear, so the backup empties it before and after use, and the start
/// empties what a killed backup left.
Directory _backupWorkDir(Directory cache) => Directory('${cache.path}/backup');

/// The background backup (ISSUE-006): `BackupWorker` in `BackgroundBackup.kt` runs this in a headless engine, with the
/// time of the first unsaved change (ms since the epoch) as the only argument. Nothing in Dart calls it, so
/// `vm:entry-point` keeps it in release builds.
@pragma('vm:entry-point')
Future<void> backgroundBackupMain(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  const PlatformBackground background = PlatformBackground();
  final int? firstChange = args.isEmpty ? null : int.tryParse(args.first);
  BackgroundRun run;
  try {
    run = await runBackgroundBackup(
      dataDir: await getApplicationSupportDirectory(),
      workDir: _backupWorkDir(await getTemporaryDirectory()),
      lock: background,
      documents: const PlatformBackupDocuments(),
      firstChangeAt: firstChange == null
          ? DateTime.now()
          : DateTime.fromMillisecondsSinceEpoch(firstChange, isUtc: true),
    );
  } on Object {
    run = (outcome: BackgroundOutcome.retry, wait: Duration.zero);
  }
  await background.finished(run);
}
