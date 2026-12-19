import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:drift/drift.dart' show TableUpdate;
import 'package:flutter/services.dart';

import '../data/data_location.dart';
import '../data/database.dart';
import '../photos/photo_store.dart';
import 'age/age.dart';
import 'background.dart';
import 'backup_archive.dart';
import 'backup_documents.dart';
import 'backup_history.dart';
import 'backup_settings.dart';
import 'data_stamp.dart';

// The backup (ISSUE-006, vault ADR-004 and 04_ARCHITECTURE/backup-format.md), taken from Grobing's backup_service.dart
// (its ISSUE-008 and ISSUE-010); its photo sweep since ISSUE-017 (vault ADR-005). New here: every backup first records
// the day's state (backup_history.dart) and carries all of them.

/// Where the one-time setup is, for the progress line on screen (vault 05_DESIGN/konfiguracja-kopii.md, #8).
enum BackupSetupStep { protectingKey, savingKey, savingBackup, firstBackup }

/// `backup.json` next to the database: what the app remembers about the backup.
File backupSettingsFile(DataLocation location) =>
    File('${location.databaseFile.parent.path}/backup.json');

/// `history/` next to the database: the day states.
Directory backupHistoryDir(DataLocation location) =>
    Directory('${location.databaseFile.parent.path}/$backupHistoryDirName');

/// One encrypted file in the author's Drive, overwritten by every backup, holding the database, its day states and the
/// photos. The phone keeps only the public key, so a backup never needs the passphrase; the secret key lives in a
/// separate file, encrypted with the passphrase. Opening = key file + passphrase + backup file. Besides the button, the
/// backup runs in the background some minutes after the data changed.
class BackupService {
  BackupService({
    required this.database,
    required this.location,
    required this.workDir,
    required this.settings,
    required this.documents,
    required this.lock,
    this.background,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final FriendsheetDatabase database;
  final DataLocation location;

  /// Private scratch space for the snapshot and the encrypted file; emptied before and after use.
  final Directory workDir;
  final BackupSettingsStore settings;
  final BackupDocuments documents;

  /// Held by the setup and every backup — and by the import of the first version's copy.
  final DataLock lock;

  /// Null where nothing asks for background backups: in the background run itself, and in tests.
  final BackgroundBackups? background;
  final DateTime Function() _clock;

  bool _running = false;

  BackupHistory get history => BackupHistory(backupHistoryDir(location));

  Future<BackupSettings?> readSettings() => settings.read();

  /// [sweepOrphanMedia], never failing the backup: a file that stays goes with the next sweep.
  Future<void> _sweepMedia() async {
    try {
      await sweepOrphanMedia(database, location.mediaDir, now: _clock());
    } on Object {
      // The next sweep tries again.
    }
  }

  /// One-time setup: a new key, the key file protected with [passphrase], the backup file, then the first backup.
  /// Returns null when the author closes a "save as" window — nothing is configured then (a key file saved before that
  /// is useless on its own). Running it again replaces the key; the day states stay on the phone and go into the new
  /// backup (decision K4).
  ///
  /// Holds the data lock throughout: the "save as" window counts as leaving the app, and a background backup finishing
  /// with the old key would overwrite the new settings.
  Future<BackupSettings?> setUp(
    String passphrase, {
    void Function(BackupSetupStep step)? onStep,
  }) async {
    if (passphrase.isEmpty) throw const BackupException('Wpisz hasło.');
    await _acquire();
    try {
      if (await _configure(passphrase, onStep) == null) return null;
      onStep?.call(BackupSetupStep.firstBackup);
      return await backUpWhileLocked();
    } finally {
      await lock.release();
    }
  }

  /// Everything of [setUp] before the first backup; null when a window was closed.
  Future<BackupSettings?> _configure(
    String passphrase,
    void Function(BackupSetupStep step)? onStep,
  ) async {
    final DateTime createdAt = _clock();
    try {
      await _resetWorkDir();
      onStep?.call(BackupSetupStep.protectingKey);
      // scrypt (work factor 18) takes seconds and hundreds of MB in pure Dart (Grobing SPIKE-003, M4): off the UI
      // isolate.
      final ({String recipient, Uint8List keyFile}) key =
          await _protectedKeyFileInBackground(passphrase, createdAt);
      final File keyFile = File('${workDir.path}/klucz.age.part');
      await keyFile.writeAsBytes(key.keyFile, flush: true);

      onStep?.call(BackupSetupStep.savingKey);
      final String? keyUri = await documents.createDocument(backupKeyFileName);
      if (keyUri == null) return null;
      await documents.writeFile(keyUri, keyFile);

      onStep?.call(BackupSetupStep.savingBackup);
      final String? backupUri = await documents.createDocument(backupFileName);
      if (backupUri == null) return null;
      await documents.keepAccess(backupUri);

      final BackupSettings? previous = await settings.read();
      if (previous != null && previous.documentUri != backupUri) {
        // The old file stays in Drive; the app just stops holding a permission it no longer uses.
        try {
          await documents.releaseAccess(previous.documentUri);
        } on PlatformException {
          // Already gone — nothing to release.
        }
      }
      final BackupSettings configured = BackupSettings(
        recipient: key.recipient,
        documentUri: backupUri,
        // A new key starts a new record of attempts; an old failure would describe the old file.
      );
      await settings.write(configured);
      return configured;
    } on PlatformException catch (e) {
      throw BackupException(_documentProblem(e));
    } finally {
      await _deleteWorkDir();
    }
  }

  /// Writes a backup now and records the outcome, which the returned settings carry: a failure is a result to show,
  /// not an exception. Throws only when the backup is not configured, already runs, or another operation holds the
  /// data lock.
  Future<BackupSettings> backUpNow() async {
    await _acquire();
    try {
      return await backUpWhileLocked();
    } finally {
      await lock.release();
    }
  }

  /// [backUpNow] for a caller that already holds the [lock] — the setup and the background run.
  Future<BackupSettings> backUpWhileLocked({bool inBackground = false}) async {
    final BackupSettings? current = await settings.read();
    if (current == null) {
      throw const BackupException('Kopia nie jest skonfigurowana.');
    }
    if (_running) throw const BackupException('Kopia już trwa.');
    _running = true;
    try {
      final DateTime createdAt = _clock().toUtc();
      // Photo files without a row (deleted photos, interrupted additions) go first, under the data lock this backup
      // holds — never a file a row names, never one younger than an hour (ISSUE-017, ADR-005).
      await _sweepMedia();
      // Before the snapshot: a change after this point makes the stamps differ, so the next trigger backs it up — at
      // worst once too often, never once too few.
      final String stamp = await dataStamp(location);
      await _resetWorkDir();
      final File snapshot = File('${workDir.path}/$backupDatabaseName');
      final String outputPath = '${workDir.path}/kopia.age.part';

      // A consistent copy of the database while the app keeps it open.
      await database.customStatement('VACUUM INTO ?', [snapshot.path]);
      // The day's state is a fact about the data, whatever happens in Drive next: recorded first.
      final BackupHistory days = history;
      await days.record(snapshot, BackupHistory.dayOf(createdAt));
      final List<DayState> states = days.states();

      await _writeEncryptedBackupInBackground(
        snapshotPath: snapshot.path,
        days: [for (final DayState s in states) (s.day, s.file.path)],
        mediaPath: location.mediaDir.path,
        recipient: current.recipient,
        outputPath: outputPath,
        createdAt: createdAt,
      );

      if (!await documents.hasAccess(current.documentUri)) {
        throw const BackupException(
          'Aplikacja nie ma już dostępu do pliku kopii. Skonfiguruj kopię od nowa.',
        );
      }
      await documents.writeFile(current.documentUri, File(outputPath));

      final BackupSettings updated = current.succeeded(
        _clock(),
        stamp: stamp,
        inBackground: inBackground,
        days: states.length,
        oldestDay: states.isEmpty ? null : states.first.day,
      );
      await settings.write(updated);
      return updated;
    } on Object catch (e) {
      final BackupSettings updated = current.failed(_clock(), _describe(e));
      await settings.write(updated);
      return updated;
    } finally {
      _running = false;
      await _deleteWorkDir();
    }
  }

  /// True when the backup is configured and the data differs from what the last successful backup holds.
  Future<bool> changedSinceLastBackup() async {
    final BackupSettings? current = await settings.read();
    if (current == null) return false;
    return current.lastSuccessStamp != await dataStamp(location);
  }

  /// Every write through drift asks for a background backup — at the moment the work arises, so closing the app right
  /// after cannot lose it (Grobing's stop #2: leaving the app alone lost the race with swiping it away). A burst of
  /// writes makes at most one request at a time, and none is lost. Writes by `customStatement`, like the import's, do
  /// not notify: their caller asks itself ([requestBackgroundIfChanged]).
  StreamSubscription<Set<TableUpdate>> watchChanges() =>
      database.tableUpdates().listen((_) => _requestCoalesced());

  bool _requesting = false;
  bool _requestAgain = false;

  Future<void> _requestCoalesced() async {
    if (_requesting) {
      _requestAgain = true;
      return;
    }
    _requesting = true;
    try {
      do {
        _requestAgain = false;
        await requestBackgroundIfChanged();
      } while (_requestAgain);
    } finally {
      _requesting = false;
    }
  }

  /// Asks Android for a background backup when the data changed since the last successful one. Never throws — the
  /// app goes on, and the next trigger asks again.
  Future<void> requestBackgroundIfChanged() async {
    final BackgroundBackups? background = this.background;
    if (background == null) return;
    try {
      if (await changedSinceLastBackup()) await background.request();
    } on Object {
      // Nothing to show: no screen asked for this.
    }
  }

  /// The start trigger, asked once the database is open: it catches a change no write notified. A killed backup's
  /// scratch folder — the data in the clear — goes first, when no backup holds the lock. A database that fails to
  /// open asks nothing: the screens show that error.
  Future<void> requestBackgroundOnStart() async {
    try {
      await database.customSelect('SELECT 1').get();
    } on Object {
      return;
    }
    try {
      if (await lock.tryAcquire()) {
        try {
          await _deleteWorkDir();
        } finally {
          await lock.release();
        }
      }
    } on Object {
      // The next backup empties it before use anyway.
    }
    await requestBackgroundIfChanged();
  }

  Future<void> _acquire() async {
    if (!await lock.tryAcquire()) {
      throw const BackupException(dataBusyMessage);
    }
  }

  Future<void> _resetWorkDir() async {
    await _deleteWorkDir();
    await workDir.create(recursive: true);
  }

  /// The snapshot is the author's data in the clear: it never outlives the backup that made it.
  Future<void> _deleteWorkDir() async {
    if (await workDir.exists()) await workDir.delete(recursive: true);
  }
}

// The closures sent to Isolate.run are created in these top-level functions, so they capture only the strings passed
// in — never the service, its database connection or the channel.

Future<({String recipient, Uint8List keyFile})> _protectedKeyFileInBackground(
  String passphrase,
  DateTime createdAt,
) => Isolate.run(() => _protectedKeyFile(passphrase, createdAt));

/// Hashing, tar, gzip and encryption off the UI isolate.
Future<void> _writeEncryptedBackupInBackground({
  required String snapshotPath,
  required List<(String, String)> days,
  required String mediaPath,
  required String recipient,
  required String outputPath,
  required DateTime createdAt,
}) => Isolate.run(() async {
  await writeEncryptedBackup(
    snapshot: File(snapshotPath),
    days: [
      for (final (String day, String path) in days)
        (day: day, file: File(path)),
    ],
    mediaDir: Directory(mediaPath),
    recipient: X25519Recipient.parse(recipient),
    output: File(outputPath),
    createdAt: createdAt,
  );
});

/// Runs in a background isolate: a new identity, its file in the `age-keygen` format, encrypted with the passphrase.
/// Only the public key and the encrypted file leave this function.
Future<({String recipient, Uint8List keyFile})> _protectedKeyFile(
  String passphrase,
  DateTime createdAt,
) async {
  final X25519Identity identity = X25519Identity.generate();
  final BytesBuilder out = BytesBuilder(copy: false);
  await for (final List<int> chunk in ageEncrypt(
    Stream.value(utf8.encode(encodeIdentityFile(identity, createdAt))),
    [ScryptRecipient(passphrase)],
  )) {
    out.add(chunk);
  }
  return (recipient: identity.recipient.encode(), keyFile: out.takeBytes());
}

/// A message for the screen — never paths, file contents or the passphrase (vault 05_DESIGN/stan-danych.md →
/// *Komunikaty nieudanej kopii*).
String _describe(Object error) => switch (error) {
  BackupException(:final String message) => message,
  final PlatformException e => _documentProblem(e),
  FileSystemException(:final OSError? osError) when osError?.errorCode == 28 =>
    'Brak miejsca w telefonie na przygotowanie kopii.',
  _ => 'Kopia nie powiodła się (${error.runtimeType}).',
};

String _documentProblem(PlatformException e) => switch (e.code) {
  'not_found' => 'Pliku kopii nie ma już w Dysku. Skonfiguruj kopię od nowa.',
  'no_access' =>
    'Aplikacja nie ma już dostępu do pliku kopii. Skonfiguruj kopię od nowa.',
  _ => 'Nie udało się zapisać pliku w Dysku (${e.code}).',
};
