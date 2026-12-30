// The "Dotyka danych" gate of ISSUE-033 on a PC, with the app's own code — the first schema change, v1 → v2:
//
//   dart run tool/avatar_check.dart <copy.json> <work folder> [the copy's fingerprint at schema v1, or its beginning]
//
// The work folder must not exist yet and must be outside every repo (friendsheet-agents personal-data.md): a database
// with the data in the clear, its snapshot and a backup with a throw-away key stand there for the time of the check;
// the folder is deleted at the end. The copy is only read.
//
// The import writes a database file, which is then taken back to what the app at v1 left on the disk: no `avatars`,
// version 1, `import.json` without a schema. The gate (vault ISSUE-033 → When the task touches data): that file has the
// fingerprint the copy had before this task; the snapshot before the update holds the same data; a migration stopped
// before its commit leaves v1 whole; after it every table has the same rows and the fingerprint of the old tables is the
// same; the copy can be loaded again; an avatar for everybody changes nothing else and stops the import; a backup
// opened again has the same fingerprint; a person deleted with the avatar comes back with it; without avatars the
// import goes on. It prints numbers and short fingerprints only. Exit code 0 only when all agrees.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:friendsheet/avatar/avatar_look.dart';
import 'package:friendsheet/avatar/avatar_store.dart';
import 'package:friendsheet/avatar/figure.dart';
import 'package:friendsheet/backup/backup_archive.dart' show ReadOnlyDatabase;
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/data/pre_update_snapshot.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/persons/person_details.dart' show readPersonLinks;
import 'package:friendsheet/persons/person_writer.dart';
import 'package:sqlite3/sqlite3.dart';

import 'photo_check.dart' show OpenedBackup, backupAndOpen;
import 'photo_folder.dart' show isInsideRepo;

Future<void> main(List<String> args) async {
  if (args.length < 2 || args.length > 3) {
    stderr.writeln(
      'usage: dart run tool/avatar_check.dart <copy.json> <work folder> [fingerprint at v1]',
    );
    exitCode = 64;
    return;
  }
  final Directory work = Directory(args[1]);
  if (isInsideRepo(work) || work.existsSync()) {
    stderr.writeln('The work folder must be a new one, outside every repo.');
    exitCode = 64;
    return;
  }
  exitCode =
      await runAvatarCheck(
        File(args[0]),
        work,
        stdout,
        atV1: args.length == 3 ? args[2] : null,
      )
      ? 0
      : 1;
}

/// The tables this schema version did not have before.
const Set<String> _new = {'avatars'};

/// Runs the whole check on [copy] in the new folder [work], writing the report to [out]; whether everything agrees.
Future<bool> runAvatarCheck(
  File copy,
  Directory work,
  StringSink out, {
  String? atV1,
}) async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  bool ok = true;
  void check(String what, bool passed) {
    out.writeln('${passed ? 'OK      ' : 'NIEZGODNE'} $what');
    ok &= passed;
  }

  String short(String fingerprint) => fingerprint.substring(0, 16);
  work.createSync(recursive: true);
  final DataLocation location = DataLocation.inDirectory(work);
  final File file = location.databaseFile;
  final FileImportMemory memory = FileImportMemory(location);
  final String sourceBefore = await _sha256(copy);
  FriendsheetDatabase? open;
  try {
    // ---- 1. The import, then the file as the app at v1 left it.
    open = FriendsheetDatabase(NativeDatabase(file));
    final ImportReport first = await importCopyFile(open, copy, memory: memory);
    final String fresh = await memory.fingerprintOf(open);
    await open.close();
    open = null;
    if (!first.imported) {
      check('import do nowej bazy', false);
      return false;
    }
    _backToV1(file);
    final DataState v1 = await _stateOf(file);
    check(
      'baza v1: ${v1.rowCounts.length} tabel, wersja ${v1.schemaVersion}, ${_sum(v1)} wierszy, odcisk ${short(v1.fingerprint)}',
      v1.schemaVersion == 1 &&
          v1.rowCounts.keys.every((t) => !_new.contains(t)) &&
          _sum(v1) > 0,
    );
    if (atV1 != null) {
      check(
        'ten sam odcisk co przed zadaniem: ${atV1.length > 16 ? short(atV1) : atV1}',
        atV1.length >= 16 && v1.fingerprint.startsWith(atV1),
      );
    }
    memory.file.writeAsStringSync(
      jsonEncode({
        'fingerprint': v1.fingerprint,
        'at': '2026-12-19T12:00:00.000Z',
      }),
    );

    // ---- 2. The snapshot before the update.
    final Directory snapshots = preUpdateSnapshotDir(work);
    final File? snapshot = takePreUpdateSnapshot(
      database: file,
      dir: snapshots,
      log: (_) {},
    );
    if (snapshot == null) {
      check('migawka przed zmianą', false);
      return false;
    }
    final DataState kept = await _stateOf(snapshot);
    check(
      'migawka przed zmianą: wersja ${kept.schemaVersion}, odcisk ${short(kept.fingerprint)}',
      kept.schemaVersion == 1 && kept.fingerprint == v1.fingerprint,
    );

    // ---- 3. Stopped before the commit: SQLite asks before each one, "no" is what a killed app leaves.
    bool stopped = false;
    final FriendsheetDatabase killed = FriendsheetDatabase(
      NativeDatabase(file, setup: (raw) => raw.commitFilter = () => false),
    );
    try {
      await killed.customSelect('SELECT 1').get();
    } on Object {
      stopped = true;
    }
    await killed.close();
    final DataState left = await _stateOf(file);
    check(
      'zmiana przerwana przed zapisem: baza v1 w całości',
      stopped &&
          left.schemaVersion == 1 &&
          left.fingerprint == v1.fingerprint &&
          left.rowCounts.length == v1.rowCounts.length,
    );

    // ---- 4. The migration.
    final Stopwatch clock = Stopwatch()..start();
    final FriendsheetDatabase db = open = FriendsheetDatabase(
      NativeDatabase(file),
    );
    await db.customSelect('SELECT 1').get();
    clock.stop();
    Future<DataState> state({Set<String> without = const {}}) =>
        readDataState(db, mediaDir: location.mediaDir, without: without);
    final DataState v2 = await state();
    final DataState old = await state(without: _new);
    check(
      'zmiana na v${v2.schemaVersion} w ${clock.elapsedMilliseconds} ms: te same wiersze w ${old.rowCounts.length} tabelach, '
      'awatarów ${v2.rowCounts['avatars']}',
      v2.schemaVersion == 2 &&
          _same(old.rowCounts, v1.rowCounts) &&
          v2.rowCounts.length == v1.rowCounts.length + _new.length &&
          v2.rowCounts['avatars'] == 0,
    );
    check(
      'odcisk ${old.rowCounts.length} tabel sprzed zmiany: ${short(old.fingerprint)}',
      old.fingerprint == v1.fingerprint,
    );
    check('integrity_check i klucze obce', await _sound(db));
    check(
      'baza po zmianie = baza utworzona od nowa: ${short(v2.fingerprint)}',
      v2.fingerprint == fresh,
    );

    // ---- 5. The copy loaded again, by the record an app at v1 left.
    ImportReport again = await importCopyFile(db, copy, memory: memory);
    check(
      'ponowne wczytanie kopii przechodzi, odcisk ten sam',
      again.imported && await memory.fingerprintOf(db) == v2.fingerprint,
    );
    again = await importCopyFile(db, copy, memory: memory);
    check('i jeszcze raz, już z zapisem v2', again.imported);

    // ---- 6. An avatar for everybody.
    final List<int> people = [
      for (final Person p in await db.select(db.persons).get()) p.id,
    ];
    for (final int id in people) {
      await saveAvatar(db, id, _lookOf(id));
    }
    final DataState dressed = await state();
    final Map<int, AvatarLook> looks = await readAvatars(db);
    check(
      'awatar dla każdej osoby: ${looks.length} z ${people.length}, pozostałe tabele bez zmian',
      looks.length == people.length &&
          people.every((id) => looks[id] == _lookOf(id)) &&
          (await state(without: _new)).fingerprint == v1.fingerprint,
    );
    again = await importCopyFile(db, copy, memory: memory);
    check(
      'wczytanie kopii z awatarami odmawia i nic nie zmienia',
      !again.imported && (await state()).fingerprint == dressed.fingerprint,
    );

    // ---- 7. A backup, opened again.
    final OpenedBackup backup = await backupAndOpen(
      db,
      location.mediaDir,
      work,
      now: DateTime.utc(2026, 12, 30, 12),
    );
    check(
      'kopia otwarta: odcisk ${short(backup.fingerprint)} = ${short(dressed.fingerprint)}',
      backup.fingerprint == dressed.fingerprint &&
          backup.manifestFingerprint == dressed.fingerprint,
    );

    // ---- 8. A person written down nowhere goes with the avatar and comes back with it.
    int gone = 0, wrong = 0;
    for (final int id in people) {
      if (!(await readPersonLinks(db, id)).none) continue;
      final PersonSnapshot taken = await deletePerson(db, id);
      if (await readAvatar(db, id) != null) wrong++;
      await restorePerson(db, taken);
      if ((await state()).fingerprint != dressed.fingerprint) wrong++;
      gone++;
    }
    check(
      'osoby bez powiązań usunięte z awatarem i przywrócone: $gone',
      wrong == 0,
    );

    // ---- 9. Every avatar deleted: the import goes on.
    for (final int id in people) {
      if (await takeAvatarRow(db, id) == null) wrong++;
    }
    check(
      'awatary usunięte: odcisk jak przed nimi',
      wrong == 0 && (await state()).fingerprint == v2.fingerprint,
    );
    again = await importCopyFile(db, copy, memory: memory);
    check(
      'wczytanie kopii znów przechodzi',
      again.imported && await memory.fingerprintOf(db) == v2.fingerprint,
    );
    check('plik kopii nietknięty', await _sha256(copy) == sourceBefore);
  } finally {
    await open?.close();
    if (work.existsSync()) work.deleteSync(recursive: true);
  }
  check('folder roboczy usunięty', !work.existsSync());
  out.writeln(ok ? 'WYNIK: OK' : 'WYNIK: NIEZGODNE');
  return ok;
}

/// What the app at schema v1 had in [file].
void _backToV1(File file) {
  final Database raw = sqlite3.open(file.path, mode: OpenMode.readWrite);
  try {
    for (final String table in _new) {
      raw.execute('DROP TABLE $table');
    }
    raw.userVersion = 1;
  } finally {
    raw.close();
  }
}

/// A look of its own for each person; every list of choices is gone through.
AvatarLook _lookOf(int id) => AvatarLook(
  shape: Shape(
    hair: Hair.values[id % Hair.values.length],
    beard: Beard.values[id % Beard.values.length],
    glasses: Glasses.values[id % Glasses.values.length],
    hat: Hat.values[id % Hat.values.length],
    outfit: Outfit.values[id % Outfit.values.length],
    height: FigureHeight.values[id % FigureHeight.values.length],
    build: FigureBuild.values[id % FigureBuild.values.length],
  ),
  colours: Colours(
    skin: id % skins.length,
    hair: id % hairs.length,
    cloth: id % cloths.length,
    trousers: id % trousers.length,
    hat: (id + 3) % cloths.length,
  ),
);

Future<DataState> _stateOf(File file) async {
  final Database raw = sqlite3.open(file.path, mode: OpenMode.readWrite);
  final ReadOnlyDatabase db = ReadOnlyDatabase(
    NativeDatabase.opened(raw),
    raw.userVersion,
  );
  try {
    return await readDataState(
      db,
      mediaDir: Directory('${file.parent.path}/media'),
    );
  } finally {
    await db.close();
  }
}

Future<bool> _sound(FriendsheetDatabase db) async {
  final List<Map<String, Object?>> check = [
    for (final r in await db.customSelect('PRAGMA integrity_check').get())
      r.data,
  ];
  return check.length == 1 &&
      check.single.values.single == 'ok' &&
      (await db.customSelect('PRAGMA foreign_key_check').get()).isEmpty;
}

int _sum(DataState s) => s.rowCounts.values.fold(0, (a, b) => a + b);

bool _same(Map<String, int> a, Map<String, int> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

Future<String> _sha256(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();
