import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart';

import '../data/data_state.dart';
import 'age/age.dart';
import 'backup_history.dart';
import 'tar_writer.dart';

// The backup file, format v1 (vault 04_ARCHITECTURE/backup-format.md, ADR-004): an age file to one X25519 recipient,
// holding a gzip-compressed ustar archive with
//   friendsheet.db          — a `VACUUM INTO` snapshot of the database
//   history/YYYY-MM-DD.db   — the day states, oldest first (backup_history.dart)
//   media/<path>            — every photo file, ordered by path (none before ISSUE-017)
//   manifest.json           — last, so each checksum is taken in the same pass that archives the file.
// Taken from Grobing's backup_archive.dart; the day states and gzip are Friendsheet's. The first real backup freezes
// this: restore must read every format version ever written, so any change is a new `format_version`, never an edit.

const int backupFormatVersion = 1;
const String backupDatabaseName = 'friendsheet.db';
const String backupHistoryPrefix = '$backupHistoryDirName/';
const String backupMediaPrefix = 'media/';
const String backupManifestName = 'manifest.json';

/// Suggested names in the "save as" window; the author may change them.
const String backupKeyFileName = 'friendsheet-klucz.age';
const String backupFileName = 'friendsheet-kopia.age';

class BackupException implements Exception {
  const BackupException(this.message);

  /// Polish, shown on the "Stan danych" screen. Never carries data, paths or secrets.
  final String message;

  @override
  String toString() => message;
}

class BackupFileEntry {
  const BackupFileEntry({
    required this.path,
    required this.size,
    required this.sha256,
  });

  factory BackupFileEntry.fromJson(Map<String, Object?> json) =>
      BackupFileEntry(
        path: json['path']! as String,
        size: json['size']! as int,
        sha256: json['sha256']! as String,
      );

  final String path;
  final int size;
  final String sha256;

  Map<String, Object?> toJson() => {
    'path': path,
    'size': size,
    'sha256': sha256,
  };
}

/// One day state inside a backup.
class BackupDayEntry {
  const BackupDayEntry({
    required this.day,
    required this.path,
    required this.schemaVersion,
    required this.dataFingerprint,
  });

  factory BackupDayEntry.fromJson(Map<String, Object?> json) => BackupDayEntry(
    day: json['day']! as String,
    path: json['path']! as String,
    schemaVersion: json['schema_version']! as int,
    dataFingerprint: json['data_fingerprint']! as String,
  );

  /// `YYYY-MM-DD`, the phone's calendar.
  final String day;
  final String path;

  /// `PRAGMA user_version` of this state: a state older than a schema change keeps its version (restore migrates it).
  final int schemaVersion;

  /// The "Stan danych" fingerprint of this state together with this backup's photo files — the backup holds the
  /// photos of today only, so that is what restoring this day would give.
  final String dataFingerprint;

  Map<String, Object?> toJson() => {
    'day': day,
    'path': path,
    'schema_version': schemaVersion,
    'data_fingerprint': dataFingerprint,
  };
}

class BackupManifest {
  const BackupManifest({
    required this.formatVersion,
    required this.createdAt,
    required this.schemaVersion,
    required this.recordCounts,
    required this.dataFingerprint,
    required this.history,
    required this.files,
  });

  factory BackupManifest.fromJson(Map<String, Object?> json) => BackupManifest(
    formatVersion: json['format_version']! as int,
    createdAt: DateTime.parse(json['created_at']! as String),
    schemaVersion: json['schema_version']! as int,
    recordCounts: (json['record_counts']! as Map<String, Object?>).map(
      (k, v) => MapEntry(k, v! as int),
    ),
    dataFingerprint: json['data_fingerprint']! as String,
    history: [
      for (final Object? d in json['history']! as List<Object?>)
        BackupDayEntry.fromJson(d! as Map<String, Object?>),
    ],
    files: [
      for (final Object? f in json['files']! as List<Object?>)
        BackupFileEntry.fromJson(f! as Map<String, Object?>),
    ],
  );

  final int formatVersion;

  /// When the snapshot was taken (UTC).
  final DateTime createdAt;

  /// `PRAGMA user_version` of the snapshot.
  final int schemaVersion;
  final Map<String, int> recordCounts;

  /// The "Stan danych" fingerprint of the backed-up data (`lib/data/data_state.dart`).
  final String dataFingerprint;

  /// The day states, oldest first.
  final List<BackupDayEntry> history;

  /// Every archived file except the manifest itself.
  final List<BackupFileEntry> files;

  Map<String, Object?> toJson() => {
    'format_version': formatVersion,
    'created_at': createdAt.toUtc().toIso8601String(),
    'schema_version': schemaVersion,
    'record_counts': recordCounts,
    'data_fingerprint': dataFingerprint,
    'history': [for (final BackupDayEntry d in history) d.toJson()],
    'files': [for (final BackupFileEntry f in files) f.toJson()],
  };
}

/// Writes the encrypted backup of [snapshot] (a `VACUUM INTO` copy of the database), the day states [days] and the
/// photos in [mediaDir] to [output], encrypted to [recipient]. Streams throughout: memory does not grow with the data.
/// Pure Dart — runs in a background isolate and on a PC.
Future<BackupManifest> writeEncryptedBackup({
  required File snapshot,
  required List<DayState> days,
  required Directory mediaDir,
  required X25519Recipient recipient,
  required File output,
  required DateTime createdAt,
}) async {
  // One list of photo files for the fingerprints and the archive: a photo added between two listings would be
  // archived but not counted.
  final List<File> media = listMediaFiles(mediaDir);
  // Every photo read once for all the fingerprints below (ISSUE-017 step 0).
  final Map<String, List<int>> digests = await digestMediaFiles(
    mediaDir,
    media,
  );

  // Counts and fingerprints read-only: the backup never writes to what it copies.
  final DataState state = await _readState(snapshot, mediaDir, media, digests);
  final List<BackupDayEntry> history = [
    for (final DayState d in days) await _dayEntry(d, mediaDir, media, digests),
  ];

  final List<BackupFileEntry> entries = [];
  late final BackupManifest manifest;
  final IOSink sink = output.openWrite();
  // A failure inside the stream (a file that changed, a photo name outside the format) is the one to report: closing a
  // sink whose stream failed throws its own "File closed", which must not replace it (qa, ISSUE-006 — the screen showed
  // "FileSystemException" instead of the Polish reason).
  try {
    await sink.addStream(
      ageEncrypt(
        _archive(
          sources: [
            (path: backupDatabaseName, file: snapshot),
            for (final DayState d in days)
              (path: '$backupHistoryPrefix${d.day}.db', file: d.file),
            for (final File f in media)
              (
                path: '$backupMediaPrefix${mediaRelativePath(mediaDir, f)}',
                file: f,
              ),
          ],
          createdAt: createdAt,
          entries: entries,
          manifest: () => manifest = BackupManifest(
            formatVersion: backupFormatVersion,
            createdAt: createdAt,
            schemaVersion: state.schemaVersion,
            recordCounts: state.rowCounts,
            dataFingerprint: state.fingerprint,
            history: history,
            files: List.unmodifiable(entries),
          ),
        ).transform(gzip.encoder),
        [recipient],
      ),
    );
    await sink.flush();
  } on Object {
    try {
      await sink.close();
    } on Object {
      // The stream's own failure is rethrown below.
    }
    rethrow;
  }
  await sink.close();
  return manifest;
}

Future<BackupDayEntry> _dayEntry(
  DayState d,
  Directory mediaDir,
  List<File> media,
  Map<String, List<int>> digests,
) async {
  final DataState s = await _readState(d.file, mediaDir, media, digests);
  return BackupDayEntry(
    day: d.day,
    path: '$backupHistoryPrefix${d.day}.db',
    schemaVersion: s.schemaVersion,
    dataFingerprint: s.fingerprint,
  );
}

/// [readDataState] of the database file [file], opened read-only and at its own version, so nothing migrates or
/// writes — a day state from before a schema change keeps its old version.
Future<DataState> _readState(
  File file,
  Directory mediaDir,
  List<File> media, [
  Map<String, List<int>>? digests,
]) async {
  final Database raw = sqlite3.open(file.path, mode: OpenMode.readOnly);
  final ReadOnlyDatabase db = ReadOnlyDatabase(
    NativeDatabase.opened(raw),
    raw.userVersion,
  );
  try {
    return await readDataState(
      db,
      mediaDir: mediaDir,
      mediaFiles: media,
      mediaDigests: digests,
    );
  } finally {
    await db.close();
  }
}

/// A database file read as it is: its schema version is the file's own, so drift neither creates nor migrates
/// anything. For [readDataState] on snapshots and day states; the backup and `tool/backup_check.dart` use it.
class ReadOnlyDatabase extends GeneratedDatabase {
  ReadOnlyDatabase(super.executor, this.schemaVersion);

  @override
  final int schemaVersion;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async =>
        throw StateError('A backup file is read, never created.'),
    onUpgrade: (_, _, _) async =>
        throw StateError('A backup file is read, never migrated.'),
  );
}

/// The tar stream: each file with its header and padding, checksummed while it is archived, then the manifest built
/// from those checksums, then the end blocks.
Stream<List<int>> _archive({
  required List<({String path, File file})> sources,
  required DateTime createdAt,
  required List<BackupFileEntry> entries,
  required BackupManifest Function() manifest,
}) async* {
  for (final ({String path, File file}) source in sources) {
    final int size = await source.file.length();
    try {
      yield tarFileHeader(source.path, size, createdAt);
    } on TarPathException {
      throw const BackupException(
        'Nazwa pliku zdjęcia nie mieści się w formacie kopii.',
      );
    }
    final _Sha256Sink digest = _Sha256Sink();
    int read = 0;
    await for (final List<int> chunk in source.file.openRead()) {
      read += chunk.length;
      if (read > size) break;
      digest.add(chunk);
      yield chunk;
    }
    if (read != size) {
      throw const BackupException(
        'Plik zmienił się w trakcie kopii. Spróbuj jeszcze raz.',
      );
    }
    yield tarPadding(size);
    entries.add(
      BackupFileEntry(path: source.path, size: size, sha256: digest.close()),
    );
  }
  final Uint8List json = Uint8List.fromList(
    utf8.encode(
      const JsonEncoder.withIndent('  ').convert(manifest().toJson()),
    ),
  );
  yield tarFileHeader(backupManifestName, json.length, createdAt);
  yield json;
  yield tarPadding(json.length);
  yield tarEnd();
}

class _Sha256Sink {
  _Sha256Sink() {
    _input = sha256.startChunkedConversion(_output);
  }

  final _DigestSink _output = _DigestSink();
  late final ByteConversionSink _input;

  void add(List<int> bytes) => _input.add(bytes);

  String close() {
    _input.close();
    _output.close();
    return _output.value.toString();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
