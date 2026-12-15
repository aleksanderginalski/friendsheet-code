import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3/sqlite3.dart';

import '../data/data_state.dart';
import '../data/database.dart';
import '../import/copy_documents.dart';
import 'age/age.dart';
import 'background.dart';
import 'backup_archive.dart';
import 'backup_documents.dart';
import 'backup_history.dart';
import 'backup_settings.dart';
import 'restore_swap.dart';
import 'tar_reader.dart';

// Restore (ISSUE-007; vault 05_DESIGN/odtworzenie.md, backup-format.md): taken from Grobing's restore_service.dart (its
// ISSUE-009) and split in two steps, because the day states a backup holds are known only once it is decrypted:
//   1. [RestoreService.open] — key file + passphrase + backup file are checked and the backup unpacked into a private
//      staging directory; the phone's data is not touched;
//   2. [RestoreService.restore] — the chosen day's state replaces the phone's data (restore_swap.dart).
// Each step holds the data lock on its own: between them the screen may wait for the author as long as it likes, and
// the background backup — which reads only the live data — must not wait with it.

/// Where step 1 is, for the line on screen (odtworzenie.md → *Kroki otwierania*).
enum RestoreOpenStep {
  checkingSpace,
  unlockingKey,
  copying,
  decrypting,
  verifying,
  readingDays,
}

/// Where step 2 is (odtworzenie.md #23).
enum RestoreStep { migrating, replacing }

/// What happens to the backup after a restore (Grobing ISSUE-009, D3).
enum RestoredBackup {
  /// This phone already had a backup set up: same key, same file.
  kept,

  /// A fresh phone: the backup goes on with the restored key, to the file it was restored from — the author's key
  /// file keeps opening new backups.
  continued,

  /// A fresh phone whose provider would not let the app write the backup file.
  notConfigured,
}

/// One state a backup can be restored to: the backup's current database (the newest) or a day state.
class RestoreDay {
  const RestoreDay({
    required this.day,
    required this.newest,
    required this.schemaVersion,
    required this.fingerprint,
    required this.rowCounts,
  });

  /// `YYYY-MM-DD`, the calendar of the phone that made the backup.
  final String day;

  /// The backup's current database (`friendsheet.db`) — the day of the backup itself.
  final bool newest;
  final int schemaVersion;

  /// The fingerprint this state gives once restored with the backup's photos (manifest).
  final String fingerprint;

  /// Rows of every table, or null when the state cannot be read: such a day cannot be chosen (odtworzenie.md O9).
  final Map<String, int>? rowCounts;

  bool get damaged => rowCounts == null;
}

/// Step 2's refusal for a day whose state does not hold once checked: the screen greys it out (odtworzenie.md O9).
class RestoreDayDamaged extends BackupException {
  const RestoreDayDamaged() : super(_damagedDay);
}

/// The opened backup is gone before step 2 (the app was killed between the steps): the screen goes back to step 1.
class RestoreOpenedGone extends BackupException {
  const RestoreOpenedGone() : super(_openedGone);
}

/// A backup opened and checked by step 1, waiting in the staging directory for the author's choice.
class OpenedBackup {
  const OpenedBackup({
    required this.createdAt,
    required this.days,
    required this.stateCount,
    required this.oldestDay,
    required this.backupUri,
    required this.backupSize,
    required this.recipient,
    required this.writable,
  });

  /// When the backup was made (UTC).
  final DateTime createdAt;

  /// Newest first; the first is the backup's current database.
  final List<RestoreDay> days;

  /// The day states the backup holds (manifest `history[]`) and the oldest of them — "Stany bazy w kopii".
  final int stateCount;
  final String? oldestDay;

  /// The file in the "open" window, for a fresh phone to keep backing up to (D3).
  final String backupUri;

  /// Bytes actually read — a provider may report a stale size (ISSUE-007, step 0).
  final int backupSize;

  /// The public key of the key file (`age1…`), never the secret one.
  final String recipient;

  /// Whether the provider lets the app write the backup file.
  final bool writable;

  RestoreDay get newest => days.first;
}

class RestoreResult {
  const RestoreResult({
    required this.createdAt,
    required this.day,
    required this.dataFingerprint,
    required this.schemaFrom,
    required this.schemaTo,
    required this.backup,
  });

  /// When the restored backup was made.
  final DateTime createdAt;

  /// The day restored; null for the backup's newest state.
  final String? day;

  /// The restored state's fingerprint in the backup — the data's own, unless a migration ran ([schemaFrom] <
  /// [schemaTo]), which changes the fingerprint by definition.
  final String dataFingerprint;
  final int schemaFrom;
  final int schemaTo;
  final RestoredBackup backup;
}

/// Opens a database file with the app's own migrations (`FriendsheetDatabase` on the phone; a later version in tests).
typedef RestoreDatabaseOpener = GeneratedDatabase Function(File file);

class RestoreService {
  RestoreService({
    required this.dataDir,
    required this.database,
    required this.settings,
    required this.documents,
    required this.backupDocuments,
    required this.lock,
    this.schemaVersion = FriendsheetDatabase.currentSchemaVersion,
    RestoreDatabaseOpener? openDatabase,
  }) : _openDatabase = openDatabase ?? FriendsheetDatabase.atFile;

  /// The app's data directory: `friendsheet.db`, `media/`, `history/`, `backup.json` (`DataLocation.inDirectory`).
  final Directory dataDir;

  /// The live database; closed right before the swap.
  final GeneratedDatabase database;
  final BackupSettingsStore settings;

  /// The "open" window and reading of picked files.
  final CopyDocuments documents;

  /// Keeps the permission to the backup file when a fresh phone goes on backing up to it (D3).
  final BackupDocuments backupDocuments;

  /// The data lock, held by each step on its own.
  final DataLock lock;

  /// The app's schema version: older states are migrated, a newer backup refused.
  final int schemaVersion;
  final RestoreDatabaseOpener _openDatabase;

  /// Free space kept after the restore's own needs (Grobing ISSUE-009, D2).
  static const int spaceMargin = 200 * 1024 * 1024;

  /// A key file is a few hundred bytes; anything much larger is not one.
  static const int keyFileMaxBytes = 64 * 1024;

  /// scrypt work factor accepted from a key file: 2^20 needs ~1 GB of memory; the official default (and the app's) is
  /// 18; the official limit of 22 (~4 GB) would not fit a phone.
  static const int maxWorkFactor = 20;

  bool _databaseClosed = false;

  /// True once the live database was closed for the swap: the app must reopen its data, whether the restore finished
  /// or not (`completePendingRestore` decides which data that is).
  bool get databaseClosed => _databaseClosed;

  Directory get _staging => restoreStagingDir(dataDir);
  Directory get _opened =>
      Directory('${dataDir.path}/$restoreStagingName/$_openedName');

  /// The system "open" window.
  Future<String?> pickFile() => documents.openDocument();

  Future<DocumentInfo> describe(String uri) => documents.documentInfo(uri);

  /// Step 1. Nothing the phone holds changes; a refusal leaves no staged file behind.
  Future<OpenedBackup> open({
    required String backupUri,
    required String keyUri,
    required String passphrase,
    void Function(RestoreOpenStep step)? onStep,
  }) async {
    if (passphrase.isEmpty) throw const BackupException('Wpisz hasło.');
    if (!await lock.tryAcquire()) throw const BackupException(dataBusyMessage);
    try {
      return await _openLocked(backupUri, keyUri, passphrase, onStep);
    } on Object catch (e) {
      await _delete(_staging);
      if (e is BackupException) rethrow;
      throw BackupException(_describe(e));
    } finally {
      await lock.release();
    }
  }

  Future<OpenedBackup> _openLocked(
    String backupUri,
    String keyUri,
    String passphrase,
    void Function(RestoreOpenStep step)? onStep,
  ) async {
    await _delete(_staging);
    final Directory opened = _opened;
    await opened.create(recursive: true);
    final Directory scratch = Directory('${_staging.path}/$_scratchName');
    await scratch.create(recursive: true);

    onStep?.call(RestoreOpenStep.checkingSpace);
    final DocumentInfo info = await _document(
      () => documents.documentInfo(backupUri),
    );
    final int free = await documents.freeSpace();
    final int? size = info.size;
    if (size != null && free < size + spaceMargin) {
      throw BackupException(_tooLittleSpace(size, size + spaceMargin, free));
    }
    // The reading budget comes from the free space, never from the provider's size: a provider may report a stale one
    // (ISSUE-007, step 0 — 9858 B for a 2,3 MB file).
    final int readBudget = free - spaceMargin;
    if (readBudget <= 0) throw const BackupException(_noSpace);

    onStep?.call(RestoreOpenStep.unlockingKey);
    final File keyFile = File('${scratch.path}/klucz.age');
    await _document(
      () => documents.readFile(keyUri, keyFile, maxBytes: keyFileMaxBytes),
      tooLarge: _notAKeyFile,
    );
    final ({String identities, String recipient}) key = await _unlockKey(
      keyFile.path,
      passphrase,
    );
    await keyFile.delete();

    onStep?.call(RestoreOpenStep.copying);
    final File encrypted = File('${scratch.path}/kopia.age');
    await _document(
      () => documents.readFile(backupUri, encrypted, maxBytes: readBudget),
      tooLarge: _noSpace,
    );
    final int backupSize = await encrypted.length();
    if (await _looksLikeFirstVersionCopy(encrypted)) {
      throw const BackupException(_firstVersionCopy);
    }

    onStep?.call(RestoreOpenStep.decrypting);
    // The archive is gzip-compressed: what it unpacks to may be several times the file. The budget is what is still
    // free once the encrypted copy lies here.
    final int extractBudget = readBudget - backupSize;
    if (extractBudget <= 0) throw const BackupException(_noSpace);
    final List<TarEntry> entries = await _extract(
      encrypted.path,
      key.identities,
      opened.path,
      extractBudget,
    );
    await encrypted.delete();
    await _delete(scratch);

    onStep?.call(RestoreOpenStep.verifying);
    final BackupManifest manifest = await _verify(
      opened.path,
      entries,
      schemaVersion,
    );

    if (manifest.history.length > 1) onStep?.call(RestoreOpenStep.readingDays);
    final List<RestoreDay> days = await _readDays(
      opened.path,
      manifest,
      schemaVersion,
    );
    final List<String> historyDays = [
      for (final BackupDayEntry d in manifest.history) d.day,
    ]..sort();
    return OpenedBackup(
      createdAt: manifest.createdAt,
      days: days,
      stateCount: historyDays.length,
      oldestDay: historyDays.isEmpty ? null : historyDays.first,
      backupUri: backupUri,
      backupSize: backupSize,
      recipient: key.recipient,
      writable: info.writable,
    );
  }

  /// Deletes the unpacked backup: leaving the screen, "Wybierz inne pliki" (odtworzenie.md O10).
  Future<void> discard() => _delete(_staging);

  /// Step 2: [day] of [opened] replaces the phone's data. Until the live database is closed, a failure leaves the
  /// phone's data and the opened backup as they were, so the author may try again or choose another day.
  Future<RestoreResult> restore(
    OpenedBackup opened,
    RestoreDay day, {
    void Function(RestoreStep step)? onStep,
  }) async {
    if (day.damaged) throw const RestoreDayDamaged();
    if (!await lock.tryAcquire()) throw const BackupException(dataBusyMessage);
    final Directory incoming = restoreIncomingDir(dataDir);
    try {
      if (!await File('${_opened.path}/$backupDatabaseName').exists()) {
        throw const RestoreOpenedGone();
      }
      await _delete(incoming);
      await incoming.create(recursive: true);

      final File staged = File('${incoming.path}/$backupDatabaseName');
      final String source = day.newest
          ? '${_opened.path}/$backupDatabaseName'
          : '${_opened.path}/$backupHistoryPrefix${day.day}.db';
      await File(source).copy(staged.path);
      await _copyDirectory(
        Directory('${_opened.path}/media'),
        Directory('${incoming.path}/media'),
      );
      if (!day.newest) {
        // The current database was checked against the manifest in step 1; a day state is checked here, once chosen.
        await _verifyDay(
          staged.path,
          '${incoming.path}/media',
          day.fingerprint,
          day.schemaVersion,
        );
      }
      if (day.schemaVersion < schemaVersion) {
        onStep?.call(RestoreStep.migrating);
        await _migrate(staged, day.rowCounts!);
      }
      await _mergeHistory(Directory('${incoming.path}/$backupHistoryDirName'));
      final RestoredBackup backup = await _continueBackup(incoming, opened);

      onStep?.call(RestoreStep.replacing);
      _databaseClosed = true;
      await database.close();
      await commitRestore(dataDir);
      return RestoreResult(
        createdAt: opened.createdAt,
        day: day.newest ? null : day.day,
        dataFingerprint: day.fingerprint,
        schemaFrom: day.schemaVersion,
        schemaTo: schemaVersion,
        backup: backup,
      );
    } on Object catch (e) {
      if (!_databaseClosed) await _delete(incoming);
      if (e is BackupException) rethrow;
      throw BackupException(_describe(e));
    } finally {
      await lock.release();
    }
  }

  Future<void> _migrate(File staged, Map<String, int> before) async {
    final GeneratedDatabase db = _openDatabase(staged);
    try {
      // The first query opens the file and runs the app's migrations.
      final int version =
          (await db.customSelect('PRAGMA user_version').getSingle()).read<int>(
            'user_version',
          );
      if (version != schemaVersion || !await _integrityOk(db)) {
        throw const BackupException(_migrationFailed);
      }
      for (final MapEntry<String, int> table in before.entries) {
        final int count =
            (await db
                    .customSelect(
                      'SELECT count(*) AS c FROM ${_quote(table.key)}',
                    )
                    .getSingle())
                .read<int>('c');
        if (count != table.value) {
          throw const BackupException(_migrationFailed);
        }
      }
    } on BackupException {
      rethrow;
    } on Object {
      throw const BackupException(_migrationFailed);
    } finally {
      await db.close();
    }
  }

  /// The day states after the restore: the phone's and the backup's together, the backup's winning on the same day,
  /// the [backupHistoryDays] newest kept. A fresh phone gets the backup's 30 days, so its next backup does not wipe
  /// them from Drive; a phone that has its own loses none of them (vault ISSUE-007 → *Technical choices*).
  Future<void> _mergeHistory(Directory target) async {
    await target.create(recursive: true);
    for (final DayState s in BackupHistory(
      Directory('${dataDir.path}/$backupHistoryDirName'),
    ).states()) {
      await s.file.copy('${target.path}/${s.day}.db');
    }
    for (final DayState s in BackupHistory(
      Directory('${_opened.path}/$backupHistoryDirName'),
    ).states()) {
      await s.file.copy('${target.path}/${s.day}.db');
    }
    final List<DayState> all = BackupHistory(target).states();
    for (final DayState old in all.take(
      (all.length - backupHistoryDays).clamp(0, all.length),
    )) {
      await old.file.delete();
    }
  }

  /// Grobing ISSUE-009, D3: a phone with a backup keeps it; a fresh phone goes on with the restored key and file.
  Future<RestoredBackup> _continueBackup(
    Directory incoming,
    OpenedBackup opened,
  ) async {
    if (await settings.read() != null) return RestoredBackup.kept;
    if (!opened.writable) return RestoredBackup.notConfigured;
    try {
      await backupDocuments.keepAccess(opened.backupUri);
    } on PlatformException {
      return RestoredBackup.notConfigured;
    }
    // Swapped in with the data (restore_swap.dart), so it exists exactly when the data does. The last successful backup
    // is the one just restored from — it is in the file the phone goes on writing to — so "Stan danych" does not say
    // "kopii jeszcze nie było" and point to a new key (ui review U1 of ISSUE-007; Grobing ISSUE-009, stop #2). No data
    // stamp: the restored data is not yet in that file as the phone's own, so the background backup still comes, after
    // its usual quiet — until then the file keeps the state before the restore (decision D3 = A).
    await BackupSettingsStore(File('${incoming.path}/backup.json')).write(
      BackupSettings(
        recipient: opened.recipient,
        documentUri: opened.backupUri,
        lastSuccessAt: opened.createdAt,
        lastSuccessDays: opened.stateCount,
        lastSuccessOldestDay: opened.oldestDay,
      ),
    );
    return RestoredBackup.continued;
  }
}

const String _openedName = 'opened';
const String _scratchName = 'scratch';

const String _notAKeyFile =
    'To nie jest plik klucza Friendsheet. Wybierz plik klucza (np. friendsheet-klucz.age).';
const String _noSpace =
    'Za mało miejsca w telefonie na odtworzenie tej kopii. Zwolnij miejsce i spróbuj jeszcze raz.';
const String _mismatch =
    'Zawartość kopii nie zgadza się z jej opisem — plik jest uszkodzony.';
const String _migrationFailed =
    'Nie udało się przenieść danych z kopii do tej wersji aplikacji.';
const String _corruptDatabase =
    'Baza danych w kopii jest uszkodzona — odtworzenie odrzucone.';
const String _newerVersion =
    'Kopia pochodzi z nowszej wersji Friendsheet. Zaktualizuj aplikację ze sklepu i spróbuj jeszcze raz.';
const String _firstVersionCopy =
    'To wygląda na kopię pierwszej wersji. Wczytuje się ją na ekranie „Stan danych” przyciskiem „Wczytaj kopię”.';
const String _damagedDay =
    'Stan z tego dnia jest uszkodzony — wybierz inny dzień.';
const String _openedGone =
    'Otwarta kopia zniknęła z telefonu. Otwórz kopię jeszcze raz.';

String _tooLittleSpace(int size, int needed, int free) =>
    'Za mało miejsca w telefonie: kopia ma ${_mb(size)} MB, a odtworzenie potrzebuje ${_mb(needed)} MB wolnego '
    'miejsca (wolne: ${_mb(free)} MB). Zwolnij miejsce i spróbuj jeszcze raz.';

/// Runs a document-channel call, turning its errors into messages.
Future<T> _document<T>(Future<T> Function() call, {String? tooLarge}) async {
  try {
    return await call();
  } on PlatformException catch (e) {
    throw BackupException(switch (e.code) {
      'too_large' => tooLarge ?? _noSpace,
      'not_found' => 'Nie ma już tego pliku. Wybierz go jeszcze raz.',
      'no_access' =>
        'Aplikacja nie ma dostępu do tego pliku. Wybierz go jeszcze raz.',
      _ => 'Nie udało się odczytać pliku (${e.code}).',
    });
  }
}

/// A first version's copy is JSON; an age file starts with its own header line (odtworzenie.md O8).
Future<bool> _looksLikeFirstVersionCopy(File file) async {
  final RandomAccessFile raf = await file.open();
  try {
    final Uint8List head = await raf.read(64);
    final String text = latin1.decode(head).trimLeft();
    return !text.startsWith('age-encryption.org/') && text.startsWith('{');
  } finally {
    await raf.close();
  }
}

// The closures sent to Isolate.run are created in these top-level functions, so they capture only the values passed
// in — never the service, its database connection or the channels.

/// scrypt (seconds, hundreds of MB) off the UI isolate. Returns the identity file's text, which stays in memory only,
/// and its public key.
Future<({String identities, String recipient})> _unlockKey(
  String keyPath,
  String passphrase,
) async {
  try {
    return await Isolate.run(() async {
      final BytesBuilder out = BytesBuilder(copy: false);
      await for (final List<int> chunk in ageDecrypt(File(keyPath).openRead(), [
        ScryptIdentity(passphrase, maxWorkFactor: RestoreService.maxWorkFactor),
      ])) {
        out.add(chunk);
      }
      final String text = utf8.decode(out.takeBytes());
      final List<X25519Identity> identities = parseIdentityFile(text);
      if (identities.isEmpty) throw const FormatException('No identity');
      return (identities: text, recipient: identities.first.recipient.encode());
    });
  } on AgeException catch (e) {
    throw BackupException(switch (e.failure) {
      AgeFailure.noMatch => 'Złe hasło albo to nie jest plik klucza.',
      AgeFailure.header =>
        'Nie da się otworzyć pliku klucza: to nie jest plik klucza Friendsheet, jest uszkodzony albo wymaga więcej '
            'pamięci, niż ma telefon.',
      AgeFailure.hmac || AgeFailure.payload => 'Plik klucza jest uszkodzony.',
    });
  } on FormatException {
    throw const BackupException(_notAKeyFile);
  }
}

final RegExp _historyPath = RegExp(r'^history/(\d{4}-\d{2}-\d{2})\.db$');

/// Decrypts the backup file, decompresses it and extracts its archive into [openedPath], checksumming every file.
Future<List<TarEntry>> _extract(
  String encryptedPath,
  String identities,
  String openedPath,
  int budget,
) async {
  try {
    return await Isolate.run(
      () => extractTar(
        ageDecrypt(
          File(encryptedPath).openRead(),
          parseIdentityFile(identities),
        ).transform(gzip.decoder),
        Directory(openedPath),
        maxBytes: budget,
        accept: (path) =>
            path == backupDatabaseName ||
            path == backupManifestName ||
            _historyPath.hasMatch(path) ||
            path.startsWith(backupMediaPrefix),
      ),
    );
  } on AgeException catch (e) {
    throw BackupException(switch (e.failure) {
      AgeFailure.noMatch =>
        'Ten plik klucza nie otwiera tej kopii. Kopię zaszyfrowano innym kluczem — wybierz plik klucza z tej samej '
            'konfiguracji.',
      AgeFailure.header || AgeFailure.hmac =>
        'To nie jest plik kopii Friendsheet albo jest uszkodzony.',
      AgeFailure.payload => 'Plik kopii jest uszkodzony albo niepełny.',
    });
  } on TarFormatException {
    throw const BackupException(
      'Plik kopii ma zawartość, której Friendsheet nie zapisuje — odtworzenie odrzucone.',
    );
  } on TarBudgetException {
    throw const BackupException(_noSpace);
  } on FormatException {
    // Not gzip inside: not a backup this app wrote.
    throw const BackupException(
      'To nie jest plik kopii Friendsheet albo jest uszkodzony.',
    );
  }
}

/// On the extracted files: the manifest, every file against it, then the current database — `integrity_check`,
/// `user_version`, row counts and the fingerprint. Returns the manifest.
Future<BackupManifest> _verify(
  String openedPath,
  List<TarEntry> entries,
  int appSchemaVersion,
) => Isolate.run(() async {
  if (entries.isEmpty ||
      entries.last.path != backupManifestName ||
      entries.where((e) => e.path == backupDatabaseName).length != 1) {
    throw const BackupException(_mismatch);
  }
  final File manifestFile = File('$openedPath/$backupManifestName');
  final BackupManifest manifest;
  try {
    manifest = BackupManifest.fromJson(
      jsonDecode(await manifestFile.readAsString()) as Map<String, Object?>,
    );
  } on Object {
    throw const BackupException(_mismatch);
  }
  if (manifest.formatVersion > backupFormatVersion ||
      manifest.schemaVersion > appSchemaVersion) {
    throw const BackupException(_newerVersion);
  }
  if (manifest.formatVersion != backupFormatVersion ||
      manifest.schemaVersion < 1) {
    throw const BackupException(_mismatch);
  }

  final Map<String, TarEntry> archived = {
    for (final TarEntry e in entries.take(entries.length - 1)) e.path: e,
  };
  if (archived.length != manifest.files.length) {
    throw const BackupException(_mismatch);
  }
  for (final BackupFileEntry f in manifest.files) {
    final TarEntry? a = archived[f.path];
    if (a == null || a.size != f.size || a.sha256 != f.sha256) {
      throw const BackupException(_mismatch);
    }
  }
  // Every day state the manifest names is an archived file under its own day, once; and every archived day state is
  // named.
  final Set<String> days = {};
  for (final BackupDayEntry d in manifest.history) {
    final RegExpMatch? m = _historyPath.firstMatch(d.path);
    if (m == null ||
        m.group(1) != d.day ||
        !archived.containsKey(d.path) ||
        !days.add(d.day)) {
      throw const BackupException(_mismatch);
    }
  }
  if (archived.keys.where(_historyPath.hasMatch).length != days.length) {
    throw const BackupException(_mismatch);
  }
  await manifestFile.delete();

  final String dbPath = '$openedPath/$backupDatabaseName';
  final int version;
  try {
    final Database raw = sqlite3.open(dbPath, mode: OpenMode.readOnly);
    try {
      version = raw.userVersion;
    } finally {
      raw.close();
    }
  } on SqliteException {
    throw const BackupException(_corruptDatabase);
  }
  if (version != manifest.schemaVersion) {
    throw const BackupException(_mismatch);
  }

  // Read-only, and at its own version, so opening it never migrates or writes anything.
  final ReadOnlyDatabase db = ReadOnlyDatabase(
    NativeDatabase.opened(sqlite3.open(dbPath, mode: OpenMode.readOnly)),
    version,
  );
  try {
    if (!await _integrityOk(db)) {
      throw const BackupException(_corruptDatabase);
    }
    final DataState state = await readDataState(
      db,
      mediaDir: Directory('$openedPath/media'),
    );
    if (!mapEquals(state.rowCounts, manifest.recordCounts) ||
        state.fingerprint != manifest.dataFingerprint) {
      throw const BackupException(_mismatch);
    }
  } on SqliteException {
    throw const BackupException(_corruptDatabase);
  } finally {
    await db.close();
  }
  return manifest;
});

/// The states to choose from, newest first: the backup's current database, then every other day state. The newest day
/// state is the current database itself (backup-format.md: "Dzisiejszy stan jest też tutaj"), so it is not listed
/// twice. Each day state is opened read-only for its row counts; one that cannot be read is listed as damaged.
Future<List<RestoreDay>> _readDays(
  String openedPath,
  BackupManifest manifest,
  int appSchemaVersion,
) => Isolate.run(() async {
  final List<BackupDayEntry> history = [...manifest.history]
    ..sort((a, b) => b.day.compareTo(a.day));
  final BackupDayEntry? sameAsCurrent =
      history.isNotEmpty &&
          history.first.dataFingerprint == manifest.dataFingerprint
      ? history.first
      : null;
  final List<RestoreDay> days = [
    RestoreDay(
      day: sameAsCurrent?.day ?? BackupHistory.dayOf(manifest.createdAt),
      newest: true,
      schemaVersion: manifest.schemaVersion,
      fingerprint: manifest.dataFingerprint,
      rowCounts: Map.unmodifiable(manifest.recordCounts),
    ),
  ];
  for (final BackupDayEntry d in history) {
    if (identical(d, sameAsCurrent)) continue;
    days.add(
      RestoreDay(
        day: d.day,
        newest: false,
        schemaVersion: d.schemaVersion,
        fingerprint: d.dataFingerprint,
        rowCounts: d.schemaVersion > appSchemaVersion
            ? null
            : _dayCounts('$openedPath/${d.path}', d.schemaVersion),
      ),
    );
  }
  return days;
});

/// Rows of every table of a day state, after `quick_check`; null when the file cannot be read as the state the
/// manifest describes.
Map<String, int>? _dayCounts(String path, int schemaVersion) {
  try {
    final Database raw = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      if (raw.userVersion != schemaVersion ||
          raw.select('PRAGMA quick_check').single.values.single != 'ok') {
        return null;
      }
      final Map<String, int> counts = {};
      for (final Row t in raw.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
      )) {
        final String name = t['name'] as String;
        counts[name] =
            raw.select('SELECT count(*) AS c FROM ${_quote(name)}').single['c']
                as int;
      }
      return Map.unmodifiable(counts);
    } finally {
      raw.close();
    }
  } on Object {
    return null;
  }
}

/// A chosen day state, once copied into the restore: `integrity_check`, its version and its fingerprint with the
/// backup's photos, as the manifest has them.
Future<void> _verifyDay(
  String path,
  String mediaPath,
  String fingerprint,
  int version,
) => Isolate.run(() async {
  try {
    final Database raw = sqlite3.open(path, mode: OpenMode.readOnly);
    final ReadOnlyDatabase db = ReadOnlyDatabase(
      NativeDatabase.opened(raw),
      raw.userVersion,
    );
    try {
      if (raw.userVersion != version || !await _integrityOk(db)) {
        throw const RestoreDayDamaged();
      }
      final DataState state = await readDataState(
        db,
        mediaDir: Directory(mediaPath),
      );
      if (state.fingerprint != fingerprint) {
        throw const BackupException(_mismatch);
      }
    } finally {
      await db.close();
    }
  } on BackupException {
    rethrow;
  } on Object {
    throw const RestoreDayDamaged();
  }
});

Future<bool> _integrityOk(GeneratedDatabase db) async {
  final List<QueryRow> rows = await db
      .customSelect('PRAGMA integrity_check')
      .get();
  return rows.length == 1 && rows.single.data.values.single == 'ok';
}

Future<void> _copyDirectory(Directory from, Directory to) async {
  await to.create(recursive: true);
  if (!await from.exists()) return;
  await for (final FileSystemEntity e in from.list(
    recursive: true,
    followLinks: false,
  )) {
    final String relative = e.path.substring(from.path.length + 1);
    if (e is Directory) {
      await Directory('${to.path}/$relative').create(recursive: true);
    } else if (e is File) {
      final File target = File('${to.path}/$relative');
      await target.parent.create(recursive: true);
      await e.copy(target.path);
    }
  }
}

String _quote(String identifier) => '"${identifier.replaceAll('"', '""')}"';

String _mb(int bytes) => (bytes / (1024 * 1024)).ceil().toString();

/// A message for the screen — never paths, file contents or the passphrase.
String _describe(Object error) => switch (error) {
  FileSystemException(:final OSError? osError) when osError?.errorCode == 28 =>
    _noSpace,
  _ => 'Odtworzenie nie powiodło się (${error.runtimeType}).',
};

Future<void> _delete(Directory dir) async {
  if (await dir.exists()) await dir.delete(recursive: true);
}
