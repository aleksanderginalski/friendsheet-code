import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:friendsheet/backup/age/age.dart';
import 'package:friendsheet/backup/backup_archive.dart';
import 'package:friendsheet/backup/backup_history.dart';
import 'package:friendsheet/backup/tar_writer.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/copy_documents.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:sqlite3/sqlite3.dart';

import 'backup_fakes.dart';
import 'fake_copy.dart';

// ISSUE-007: the restore's "open" window, made-up backups as the app writes them, and backups changed on purpose —
// made-up data and made-up passphrases only.

const String restorePassphrase = 'testowe hasło przywracania';

/// The system "open" window and the provider behind it: picked files are real files of the test.
class FakeRestoreDocuments implements CopyDocuments {
  final Map<String, File> files = {};

  /// A size the provider reports instead of the file's real one (null = "unknown").
  final Map<String, int?> reportedSize = {};
  bool writable = true;
  int free = 1 << 34;

  /// What the next "open" windows answer: a URI, or null for "closed".
  final List<String?> picks = [];

  /// A channel code thrown when a file is read.
  final Map<String, String> readErrors = {};

  /// When set, reading the URI waits for it — a step the test can catch in the middle.
  final Map<String, Completer<void>> readGates = {};
  final List<String> read = [];

  String add(File file, {String? name}) {
    final String uri =
        'content://testowy.dostawca/${name ?? file.uri.pathSegments.last}';
    files[uri] = file;
    return uri;
  }

  @override
  Future<String?> openDocument() async =>
      picks.isEmpty ? null : picks.removeAt(0);

  @override
  Future<DocumentInfo> documentInfo(String uri) async => DocumentInfo(
    name: Uri.parse(uri).pathSegments.last,
    size: reportedSize.containsKey(uri)
        ? reportedSize[uri]
        : files[uri]!.lengthSync(),
    writable: writable,
  );

  @override
  Future<void> readFile(
    String uri,
    File target, {
    required int maxBytes,
  }) async {
    read.add(uri);
    final Completer<void>? gate = readGates[uri];
    if (gate != null) await gate.future;
    final String? error = readErrors[uri];
    if (error != null) throw PlatformException(code: error);
    final File source = files[uri]!;
    if (await source.length() > maxBytes) {
      throw PlatformException(code: 'too_large');
    }
    await source.copy(target.path);
  }

  @override
  Future<int> freeSpace() async => free;
}

/// A database file holding the made-up copy (fake_copy.dart), less its [withoutMeetings] newest meetings — or an empty
/// database at schema v1.
Future<File> madeUpDatabase(
  File file, {
  int withoutMeetings = 0,
  bool empty = false,
}) async {
  await file.parent.create(recursive: true);
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase(file));
  try {
    if (empty) {
      await db.customSelect('SELECT 1').get();
    } else {
      final ImportReport report = await importCopy(db, fakeCopy());
      if (!report.imported) throw StateError('the made-up copy was refused');
      await deleteNewestMeetings(db, withoutMeetings);
    }
  } finally {
    await db.close();
  }
  return file;
}

/// Turns [file], just made by the app, into what an app at schema v1 had: the same rows, without the tables that came
/// later (`test/drift/friendsheet/migration_test.dart` checks it against the saved v1 schema).
Future<File> asV1(File file) async {
  final Database raw = sqlite3.open(file.path);
  try {
    for (final String table in tablesAddedIn.keys) {
      raw.execute('DROP TABLE $table');
    }
    raw.userVersion = 1;
  } finally {
    raw.close();
  }
  return file;
}

/// Deletes the [count] meetings with the highest ids, with everything that points at them.
Future<void> deleteNewestMeetings(FriendsheetDatabase db, int count) async {
  if (count == 0) return;
  const String newest = 'SELECT id FROM meetings ORDER BY id DESC LIMIT ?';
  for (final String table in [
    'notes',
    'meeting_persons',
    'meeting_activities',
    'meeting_media',
  ]) {
    await db.customStatement(
      'DELETE FROM $table WHERE meeting_id IN ($newest)',
      [count],
    );
  }
  await db.customStatement('DELETE FROM meetings WHERE id IN ($newest)', [
    count,
  ]);
}

/// The "Stan danych" state of a database file at its own schema version: nothing migrates it. Opened for writing, never
/// created, because a file left with a `-wal` next to it cannot be read any other way.
Future<DataState> stateOfFile(
  File file, {
  Directory? mediaDir,
  Set<String> without = const {},
}) async {
  final Database raw = sqlite3.open(file.path, mode: OpenMode.readWrite);
  final ReadOnlyDatabase db = ReadOnlyDatabase(
    NativeDatabase.opened(raw),
    raw.userVersion,
  );
  try {
    return await readDataState(
      db,
      mediaDir: mediaDir ?? Directory('${file.parent.path}/media'),
      without: without,
    );
  } finally {
    await db.close();
  }
}

/// The key file as the app's setup writes it: [identity] in the `age-keygen` format, encrypted with [passphrase]. A low
/// [workFactor] keeps tests fast; the restore accepts up to 20.
Future<File> writeKeyFile(
  File target,
  X25519Identity identity, {
  String passphrase = restorePassphrase,
  int workFactor = 10,
}) async {
  final BytesBuilder out = BytesBuilder(copy: false);
  await for (final List<int> chunk in ageEncrypt(
    Stream.value(
      utf8.encode(encodeIdentityFile(identity, DateTime.utc(2026, 12, 15))),
    ),
    [ScryptRecipient(passphrase, workFactor: workFactor)],
  )) {
    out.add(chunk);
  }
  await target.parent.create(recursive: true);
  return target.writeAsBytes(out.takeBytes(), flush: true);
}

class TestBackup {
  const TestBackup({
    required this.backup,
    required this.key,
    required this.identity,
    required this.manifest,
  });

  final File backup;
  final File key;
  final X25519Identity identity;
  final BackupManifest manifest;
}

/// A backup in [dir] written by the app's own code: [days] maps a day (`YYYY-MM-DD`) to a database file; the newest day
/// is also the backup's current database, as the app's backups have it.
Future<TestBackup> writeTestBackup(
  Directory dir, {
  required Map<String, File> days,
  DateTime? createdAt,
  X25519Identity? identity,
  int workFactor = 10,
}) async {
  await dir.create(recursive: true);
  final List<String> sorted = days.keys.toList()..sort();
  final Directory history = Directory('${dir.path}/zrodlo-history')
    ..createSync(recursive: true);
  final List<DayState> states = [
    for (final String day in sorted)
      (day: day, file: days[day]!.copySync('${history.path}/$day.db')),
  ];
  final File snapshot = days[sorted.last]!.copySync(
    '${dir.path}/zrodlo-$backupDatabaseName',
  );
  final X25519Identity id = identity ?? X25519Identity.generate();
  final File output = File('${dir.path}/$backupFileName');
  final BackupManifest manifest = await writeEncryptedBackup(
    snapshot: snapshot,
    days: states,
    mediaDir: Directory('${dir.path}/zrodlo-media'),
    recipient: id.recipient,
    output: output,
    createdAt: createdAt ?? DateTime.utc(2026, 12, 15, 13),
  );
  final File key = await writeKeyFile(
    File('${dir.path}/$backupKeyFileName'),
    id,
    workFactor: workFactor,
  );
  return TestBackup(backup: output, key: key, identity: id, manifest: manifest);
}

/// [backup] opened as a PC opens it, changed by [change] (files) and [editManifest] (its JSON), and written back as an
/// archive in the format's order, encrypted to the same key. With [resum], the manifest's sizes and SHA-256 follow the
/// changed files, so only the deeper checks can catch the change.
Future<File> repack(
  TestBackup backup,
  Directory work, {
  void Function(Directory opened)? change,
  void Function(Map<String, Object?> manifest)? editManifest,
  bool resum = false,
  bool gzipped = true,
  String name = 'przepakowana.age',
}) async {
  final Directory opened = Directory('${work.path}/otwarta-$name');
  await openBackupFile(backup.backup, backup.identity, opened);
  change?.call(opened);
  final File manifestFile = File('${opened.path}/$backupManifestName');
  final Map<String, Object?> manifest =
      jsonDecode(manifestFile.readAsStringSync()) as Map<String, Object?>;
  final List<String> paths = [
    for (final File f in opened.listSync(recursive: true).whereType<File>())
      f.path.substring(opened.path.length + 1).replaceAll(r'\', '/'),
  ]..remove(backupManifestName);
  int rank(String p) => p == backupDatabaseName
      ? 0
      : p.startsWith('history/')
      ? 1
      : p.startsWith('media/')
      ? 2
      : 3;
  paths.sort((a, b) {
    final int r = rank(a).compareTo(rank(b));
    return r != 0 ? r : a.compareTo(b);
  });
  if (resum) {
    manifest['files'] = [
      for (final String p in paths)
        {
          'path': p,
          'size': File('${opened.path}/$p').lengthSync(),
          'sha256': sha256Hex(File('${opened.path}/$p').readAsBytesSync()),
        },
    ];
  }
  editManifest?.call(manifest);
  final BytesBuilder tar = BytesBuilder(copy: false);
  final DateTime t = DateTime.utc(2026, 12, 15);
  void add(String path, List<int> bytes) {
    tar
      ..add(tarFileHeader(path, bytes.length, t))
      ..add(bytes)
      ..add(tarPadding(bytes.length));
  }

  for (final String p in paths) {
    add(p, File('${opened.path}/$p').readAsBytesSync());
  }
  add(backupManifestName, utf8.encode(jsonEncode(manifest)));
  tar.add(tarEnd());
  final List<int> archive = tar.takeBytes();
  return encryptTo(
    gzipped ? gzip.encode(archive) : archive,
    backup.identity,
    File('${work.path}/$name'),
  );
}

/// [bytes] as an age file to [identity]'s public key.
Future<File> encryptTo(
  List<int> bytes,
  X25519Identity identity,
  File out,
) async {
  final BytesBuilder b = BytesBuilder(copy: false);
  await for (final List<int> chunk in ageEncrypt(Stream.value(bytes), [
    identity.recipient,
  ])) {
    b.add(chunk);
  }
  await out.parent.create(recursive: true);
  return out.writeAsBytes(b.takeBytes(), flush: true);
}

String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();
