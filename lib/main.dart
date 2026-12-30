import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'app/friendsheet_app.dart';
import 'backup/background.dart';
import 'backup/background_backup.dart';
import 'backup/backup_documents.dart';
import 'backup/backup_service.dart';
import 'backup/backup_settings.dart';
import 'backup/restore_service.dart';
import 'backup/restore_swap.dart';
import 'data/data_location.dart';
import 'data/data_state.dart';
import 'data/database.dart';
import 'data/pre_update_snapshot.dart';
import 'import/copy_documents.dart';
import 'photos/photo_store.dart';
import 'photos/platform_photo_preparer.dart';
import 'widget/birthday_widget.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(_nunitoLicence);
  // The photos' SHA-256 for the fingerprint natively in this engine ("Stan danych", the import's check); a background
  // isolate and the background backup keep the Dart one (ISSUE-017).
  mediaDigester = platformMediaDigests;
  final DataLocation location = DataLocation.inDirectory(
    await getApplicationSupportDirectory(),
  );
  final Directory cache = await getTemporaryDirectory();
  // Nothing is being added at the start: photos prepared but never placed (an addition killed half-way) go now.
  await clearPhotoStaging(location);
  final AppData data = await openAppData(location, cache);
  // The birthdays on the home screen (ISSUE-021), and the person touched there, if that started the app.
  final BirthdayWidget birthdays = BirthdayWidget(
    file: birthdayWidgetFile(location.databaseFile.parent),
  );
  int? touched;
  try {
    touched = await touchedPerson(birthdays.home, data.database);
  } on Object {
    // The app opens on its start.
  }
  runApp(
    FriendsheetApp(
      database: data.database,
      location: location,
      documents: const PlatformCopyDocuments(),
      cacheDirectory: getTemporaryDirectory,
      backup: data.backup,
      restore: data.restore,
      reopen: () => openAppData(location, cache),
      birthdays: birthdays,
      touchedPerson: touched,
    ),
  );
}

/// The licence of the bundled typeface (ISSUE-008, pubspec.yaml → fonts), in the app's list of licences.
Stream<LicenseEntry> _nunitoLicence() async* {
  yield LicenseEntryWithLineBreaks(<String>[
    'Nunito',
  ], await rootBundle.loadString('assets/fonts/OFL-Nunito.txt'));
}

/// Opens the app's data — at the start, and again after a restore replaced it (ISSUE-007), in this order:
/// 1. a restore committed before an interruption is finished, and leftovers of one never committed are deleted
///    (`restore_swap.dart`): the data is the old or the new, never neither;
/// 2. a database about to migrate leaves a snapshot first (`pre_update_snapshot.dart`, ISSUE-007 condition 4);
/// 3. the database opens (ISSUE-004).
Future<AppData> openAppData(DataLocation location, Directory cache) async {
  final Directory dataDir = location.databaseFile.parent;
  await completePendingRestore(dataDir);
  takePreUpdateSnapshot(
    database: location.databaseFile,
    dir: preUpdateSnapshotDir(dataDir),
  );
  // A file of another schema version stops the app here, visibly, with the file untouched (database.dart → migration).
  final FriendsheetDatabase database = await openAppDatabase(location);
  const PlatformBackground background = PlatformBackground();
  final BackupSettingsStore settings = BackupSettingsStore(
    backupSettingsFile(location),
  );
  final BackupService backup = BackupService(
    database: database,
    location: location,
    workDir: _backupWorkDir(cache),
    settings: settings,
    documents: const PlatformBackupDocuments(),
    lock: background,
    background: background,
  );
  // The start is a trigger too (ISSUE-006): it catches any change that no write notified — after a restore, the restored
  // data. In the background, so the first screen does not wait for it.
  unawaited(backup.requestBackgroundOnStart());
  // Photo files without a row go at the start too, under the data lock (ISSUE-017, ADR-005); a backup holding the lock
  // sweeps them itself.
  unawaited(_sweepPhotosAtStart(database, location, background));
  return AppData(
    database: database,
    backup: backup,
    restore: RestoreService(
      dataDir: dataDir,
      database: database,
      settings: settings,
      documents: const PlatformCopyDocuments(),
      backupDocuments: const PlatformBackupDocuments(),
      lock: background,
    ),
  );
}

Future<void> _sweepPhotosAtStart(
  FriendsheetDatabase database,
  DataLocation location,
  DataLock lock,
) async {
  try {
    if (!await lock.tryAcquire()) return;
    try {
      await sweepOrphanMedia(database, location.mediaDir);
    } finally {
      await lock.release();
    }
  } on Object {
    // The next sweep — before a backup or at the next start — tries again.
  }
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
/// `vm:entry-point` keeps it in release builds. It never finishes a restore (only the app's start does): the app may be
/// between the restore's two steps.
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
