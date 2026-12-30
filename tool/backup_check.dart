// The backup on a PC, with the app's own code, for the data gates of ISSUE-006 and ISSUE-007 (vault ISSUE-006 and
// ISSUE-007 → decision D2 = a):
//
//   dart run tool/backup_check.dart measure <copy.json> <folder>           # size of a backup with 31 states (step 0)
//   dart run tool/backup_check.dart write   <copy.json> <folder> [haslo]   # a backup of the copy, with a TEST key
//   dart run tool/backup_check.dart fake    <copy.json> <folder> <haslo>   # a made-up backup with 12 day states
//   dart run tool/backup_check.dart verify  <extracted folder>             # the unpacked backup against its manifest
//
// Between `write` and `verify` the official tools open the file (vault 04_ARCHITECTURE/backup-format.md):
//   age -d -i <folder>/test-tozsamosc.txt -o <folder>/kopia.tar.gz <folder>/friendsheet-kopia.age
//   tar -xzf <folder>/kopia.tar.gz -C <extracted folder>
//
// With [haslo] — a TEST passphrase, never the author's — `write` and `fake` also write `friendsheet-klucz.age`, the key
// file as the app's setup writes it: the restore screen opens the backup with it (ISSUE-007). `fake` takes a made-up
// copy (tool/write_fake_copy.dart) and makes the scene of the restore mockup: 12 days, the day before the newest has all
// the meetings, the newest lost 17 of them by mistake, older days have fewer.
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
    ['write', final String copy, final String folder, final String haslo] =>
      await runWrite(File(copy), Directory(folder), stdout, passphrase: haslo),
    ['fake', final String copy, final String folder, final String haslo] =>
      await runFake(File(copy), Directory(folder), haslo, stdout),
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
    'usage: dart run tool/backup_check.dart measure|write <copy.json> <folder> [haslo]  |  '
    'fake <copy.json> <folder> <haslo>  |  verify <folder>',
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
/// With [passphrase], also the key file the restore screen asks for.
Future<bool> runWrite(
  File copy,
  Directory folder,
  StringSink out, {
  String? passphrase,
}) async {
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
    if (passphrase != null) {
      await _writeKeyFile(folder, identity, passphrase, now);
    }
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

/// `friendsheet-klucz.age` in [folder]: [identity] in the `age-keygen` format, encrypted with the TEST [passphrase] —
/// the same file the app's setup writes (`backup_service.dart` → `_protectedKeyFile`).
Future<void> _writeKeyFile(
  Directory folder,
  X25519Identity identity,
  String passphrase,
  DateTime createdAt,
) async {
  final BytesBuilder keyFile = BytesBuilder(copy: false);
  await for (final List<int> chunk in ageEncrypt(
    Stream.value(utf8.encode(encodeIdentityFile(identity, createdAt))),
    [ScryptRecipient(passphrase)],
  )) {
    keyFile.add(chunk);
  }
  await File(
    '${folder.path}/$backupKeyFileName',
  ).writeAsBytes(keyFile.takeBytes(), flush: true);
}

/// How many meetings each of the 12 days of [runFake] lacks against the made-up copy, oldest day first: the older, the
/// fewer; the day before the newest has them all; the newest lost 17 by mistake (the restore mockup's scene).
const List<int> _fakeDaysMissing = [20, 18, 16, 14, 12, 10, 8, 6, 4, 2, 0, 17];

/// A made-up backup in [folder] with 12 day states ending today, the key file protected with the TEST [passphrase],
/// and the made-up data only (`tool/write_fake_copy.dart`). Prints each day's meetings and fingerprint.
Future<bool> runFake(
  File copy,
  Directory folder,
  String passphrase,
  StringSink out,
) async {
  await folder.create(recursive: true);
  final Directory mediaDir = Directory('${folder.path}/media-puste');
  final BackupHistory history = BackupHistory(
    Directory('${folder.path}/$backupHistoryDirName'),
  );
  final DateTime now = DateTime.now().toUtc();
  final File snapshot = File('${folder.path}/$backupDatabaseName');
  try {
    for (int i = 0; i < _fakeDaysMissing.length; i++) {
      final DateTime day = now.subtract(
        Duration(days: _fakeDaysMissing.length - 1 - i),
      );
      final FriendsheetDatabase db = FriendsheetDatabase(
        NativeDatabase.memory(),
      );
      try {
        final ImportReport report = await importCopyFile(db, copy);
        if (!report.imported) {
          out.writeln('NIEZGODNE import wymyślonej kopii odmówił');
          return false;
        }
        await _deleteNewestMeetings(db, _fakeDaysMissing[i]);
        if (await snapshot.exists()) await snapshot.delete();
        await db.customStatement('VACUUM INTO ?', [snapshot.path]);
      } finally {
        await db.close();
      }
      await history.record(snapshot, BackupHistory.dayOf(day));
    }
    // The snapshot left is the newest day's: the backup's current database.
    final X25519Identity identity = X25519Identity.generate();
    await _writeKeyFile(folder, identity, passphrase, now);
    final File output = File('${folder.path}/$backupFileName');
    final BackupManifest manifest = await writeEncryptedBackup(
      snapshot: snapshot,
      days: history.states(),
      mediaDir: mediaDir,
      recipient: identity.recipient,
      output: output,
      createdAt: now,
    );
    out.writeln(
      'Kopia: ${_mb(await output.length())}, stanów dni: ${manifest.history.length}',
    );
    for (final BackupDayEntry d in manifest.history) {
      final DataState s = await _stateOf(
        File('${folder.path}/${d.path}'),
        mediaDir,
      );
      out.writeln(
        '  ${d.day}: spotkania ${s.rowCounts['meetings']}, odcisk ${d.dataFingerprint.substring(0, 16)}',
      );
    }
    out.writeln('Odcisk w kopii: ${manifest.dataFingerprint.substring(0, 16)}');
    return true;
  } finally {
    if (await snapshot.exists()) await snapshot.delete();
    final Directory days = Directory('${folder.path}/$backupHistoryDirName');
    if (await days.exists()) await days.delete(recursive: true);
  }
}

/// Deletes the [count] meetings with the highest ids, with everything that points at them.
Future<void> _deleteNewestMeetings(FriendsheetDatabase db, int count) async {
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
  } on SqliteException {
    // Damage in the pages the check itself needs makes it throw instead of answering.
    return false;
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
