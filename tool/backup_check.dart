// The backup on a PC, with the app's own code, for the data gate of ISSUE-006 (vault ISSUE-006 → decision D2 = a):
//
//   dart run tool/backup_check.dart measure <copy.json> <folder>   # size of a backup with 31 states (step 0)
//   dart run tool/backup_check.dart write   <copy.json> <folder>   # a backup of the copy, with a TEST key
//   dart run tool/backup_check.dart verify  <extracted folder>     # the unpacked backup against its manifest
//
// Between `write` and `verify` the official tools open the file (vault 04_ARCHITECTURE/backup-format.md):
//   age -d -i <folder>/test-tozsamosc.txt -o <folder>/kopia.tar.gz <folder>/friendsheet-kopia.age
//   tar -xzf <folder>/kopia.tar.gz -C <extracted folder>
//
// <folder> must be outside every repo (friendsheet-agents/.claude/rules/personal-data.md): with the real copy it holds
// the author's data, encrypted, and the test key that opens it. Delete it after the check. The database lives in
// memory; the only files with data are the snapshot (deleted at the end of `write`), the day state and the encrypted
// backup. Everything printed is numbers, fingerprints, sizes and "OK / NIEZGODNE" — never a name or a note — because
// the output may enter a Claude session and goes into the task's Verification. Exit code 0 only when all agrees.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:friendsheet/backup/age/age.dart';
import 'package:friendsheet/backup/backup_archive.dart';
import 'package:friendsheet/backup/backup_history.dart';
import 'package:friendsheet/backup/tar_writer.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:sqlite3/sqlite3.dart';

Future<void> main(List<String> args) async {
  final bool ok = switch (args) {
    ['measure', final String copy, final String folder] => await runMeasure(
      File(copy),
      Directory(folder),
      stdout,
    ),
    ['write', final String copy, final String folder] => await runWrite(
      File(copy),
      Directory(folder),
      stdout,
    ),
    ['verify', final String folder] => await runVerify(
      Directory(folder),
      stdout,
    ),
    _ => _usage(),
  };
  exitCode = ok ? 0 : 1;
}

bool _usage() {
  stderr.writeln(
    'usage: dart run tool/backup_check.dart measure|write <copy.json> <folder>  |  verify <folder>',
  );
  return false;
}

String _mb(int bytes) =>
    '${(bytes / (1024 * 1024)).toStringAsFixed(2).replaceAll('.', ',')} MB';

/// Imports [copy] into a database in memory and writes its `VACUUM INTO` snapshot to [snapshot].
Future<bool> _snapshotOf(File copy, File snapshot, StringSink out) async {
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  try {
    final ImportReport report = await importCopyFile(db, copy);
    if (!report.imported) {
      out.writeln(
        'NIEZGODNE import odmówił (${report.problems.length} problemów)',
      );
      return false;
    }
    await db.customStatement('VACUUM INTO ?', [snapshot.path]);
    return true;
  } finally {
    await db.close();
  }
}

/// Step 0 of the plan: the snapshot's size, gzipped, and a backup's tar with 31 copies of it (the database and 30 day
/// states), gzipped. Writes nothing but the snapshot, deleted at the end.
Future<bool> runMeasure(File copy, Directory folder, StringSink out) async {
  await folder.create(recursive: true);
  final File snapshot = File('${folder.path}/pomiar.db');
  try {
    if (!await _snapshotOf(copy, snapshot, out)) return false;
    final List<int> bytes = await snapshot.readAsBytes();
    final BytesBuilder tar = BytesBuilder(copy: false);
    final DateTime t = DateTime.utc(2026, 1, 1);
    for (int i = 0; i <= backupHistoryDays; i++) {
      tar
        ..add(
          tarFileHeader(
            i == 0 ? 'friendsheet.db' : 'history/$i.db',
            bytes.length,
            t,
          ),
        )
        ..add(bytes)
        ..add(tarPadding(bytes.length));
    }
    tar.add(tarEnd());
    final List<int> all = tar.takeBytes();
    final int packed = gzip.encode(all).length;
    out
      ..writeln(
        'baza: ${_mb(bytes.length)}, po gzipie ${_mb(gzip.encode(bytes).length)}',
      )
      ..writeln(
        'kopia z ${backupHistoryDays + 1} stanami: tar ${_mb(all.length)}, tar.gz ${_mb(packed)}',
      );
    final bool fits = packed <= 50 * 1024 * 1024;
    out.writeln(
      '${fits ? 'OK      ' : 'NIEZGODNE'} próg 50 MB (ADR-004 → co to obali)',
    );
    return fits;
  } finally {
    if (await snapshot.exists()) await snapshot.delete();
  }
}

/// A backup of [copy] in [folder], encrypted to a new TEST key whose identity file lies next to it — the format of
/// the app's backups, written by the app's code. Prints the numbers and the fingerprint the backup should give back.
Future<bool> runWrite(File copy, Directory folder, StringSink out) async {
  await folder.create(recursive: true);
  final File snapshot = File('${folder.path}/$backupDatabaseName');
  try {
    if (!await _snapshotOf(copy, snapshot, out)) return false;
    final Directory mediaDir = Directory('${folder.path}/media-puste');
    final DataState state = await _stateOf(snapshot, mediaDir);

    final BackupHistory history = BackupHistory(
      Directory('${folder.path}/$backupHistoryDirName'),
    );
    final DateTime now = DateTime.now().toUtc();
    await history.record(snapshot, BackupHistory.dayOf(now));

    final X25519Identity identity = X25519Identity.generate();
    await File(
      '${folder.path}/test-tozsamosc.txt',
    ).writeAsString(encodeIdentityFile(identity, now));
    final File output = File('${folder.path}/$backupFileName');
    final BackupManifest manifest = await writeEncryptedBackup(
      snapshot: snapshot,
      days: history.states(),
      mediaDir: mediaDir,
      recipient: identity.recipient,
      output: output,
      createdAt: now,
    );
    out
      ..writeln(
        'Kopia: ${_mb(await output.length())}, stanów dni: ${manifest.history.length}',
      )
      ..writeln('Wiersze tabel w kopii (schemat v${manifest.schemaVersion}):');
    manifest.recordCounts.forEach(
      (table, rows) => out.writeln('  $table: $rows'),
    );
    out.writeln('Odcisk w kopii: ${manifest.dataFingerprint}');
    final bool same = manifest.dataFingerprint == state.fingerprint;
    out.writeln(
      '${same ? 'OK      ' : 'NIEZGODNE'} odcisk w manifeście = odcisk migawki',
    );
    return same;
  } finally {
    // The snapshot is the data in the clear; the day state stays only as long as the folder (delete it after verify).
    if (await snapshot.exists()) await snapshot.delete();
  }
}

/// The unpacked backup in [folder] against its manifest: the file list, every size and SHA-256, `integrity_check`
/// of the database and of every day state, the row counts, and every fingerprint.
Future<bool> runVerify(Directory folder, StringSink out) async {
  bool ok = true;
  bool check(String what, bool passed) {
    out.writeln('${passed ? 'OK      ' : 'NIEZGODNE'} $what');
    ok &= passed;
    return passed;
  }

  final BackupManifest manifest = BackupManifest.fromJson(
    jsonDecode(await File('${folder.path}/$backupManifestName').readAsString())
        as Map<String, Object?>,
  );
  check(
    'format_version = $backupFormatVersion',
    manifest.formatVersion == backupFormatVersion,
  );

  final Set<String> onDisk = {
    for (final File f in folder.listSync(recursive: true).whereType<File>())
      f.path.substring(folder.path.length + 1).replaceAll(r'\', '/'),
  }..remove(backupManifestName);
  check(
    'pliki = manifest: ${onDisk.length} na dysku, ${manifest.files.length} w manifeście',
    onDisk.length == manifest.files.length &&
        manifest.files.every((f) => onDisk.contains(f.path)),
  );
  int sums = 0;
  for (final BackupFileEntry f in manifest.files) {
    final File file = File('${folder.path}/${f.path}');
    if (!await file.exists()) continue;
    final bool same =
        await file.length() == f.size &&
        (await sha256.bind(file.openRead()).first).toString() == f.sha256;
    if (same) sums++;
  }
  check(
    'rozmiar i SHA-256: $sums z ${manifest.files.length}',
    sums == manifest.files.length,
  );

  final Directory mediaDir = Directory('${folder.path}/media');
  final File database = File('${folder.path}/$backupDatabaseName');
  check('integrity_check: $backupDatabaseName', _integrity(database));
  final DataState state = await _stateOf(database, mediaDir);
  out.writeln('Wiersze tabel (schemat v${state.schemaVersion}):');
  state.rowCounts.forEach((table, rows) => out.writeln('  $table: $rows'));
  check(
    'liczby wierszy = manifest',
    _sameCounts(state.rowCounts, manifest.recordCounts),
  );
  out.writeln('Odcisk: ${state.fingerprint}');
  check('odcisk = manifest', state.fingerprint == manifest.dataFingerprint);

  for (final BackupDayEntry day in manifest.history) {
    final File file = File('${folder.path}/${day.path}');
    final bool intact = _integrity(file);
    final DataState s = intact ? await _stateOf(file, mediaDir) : state;
    check(
      'stan ${day.day}: integrity_check, schemat v${day.schemaVersion}, odcisk ${s.fingerprint.substring(0, 16)}',
      intact &&
          s.schemaVersion == day.schemaVersion &&
          s.fingerprint == day.dataFingerprint,
    );
  }
  return ok;
}

bool _sameCounts(Map<String, int> a, Map<String, int> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

bool _integrity(File file) {
  if (!file.existsSync()) return false;
  final Database raw = sqlite3.open(file.path, mode: OpenMode.readOnly);
  try {
    return raw.select('PRAGMA integrity_check').single.values.single == 'ok';
  } finally {
    raw.close();
  }
}

Future<DataState> _stateOf(File file, Directory mediaDir) async {
  final Database raw = sqlite3.open(file.path, mode: OpenMode.readOnly);
  final ReadOnlyDatabase db = ReadOnlyDatabase(
    NativeDatabase.opened(raw),
    raw.userVersion,
  );
  try {
    return await readDataState(db, mediaDir: mediaDir);
  } finally {
    await db.close();
  }
}
