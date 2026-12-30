import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/friendsheet_app.dart';
import 'package:friendsheet/backup/data_stamp.dart';
import 'package:friendsheet/backup/restore_swap.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/data/pre_update_snapshot.dart';
import 'package:friendsheet/main.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/restore_fakes.dart';

// ISSUE-007, condition 4 (vault data-model.md → Schema changes): before the schema changes, a snapshot of the old
// database is kept; the three newest stay. Today the app is at v1, so the change is played with a "current version" of
// 2 and more. Also the start's order (main.dart): a restore committed before an interruption is finished, then the
// snapshot, then the database opens.

void setVersion(File db, int version) {
  final Database raw = sqlite3.open(db.path);
  try {
    raw.userVersion = version;
  } finally {
    raw.close();
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late File db;
  late Directory snapshots;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('friendsheet_snapshot_');
    db = await asV1(await madeUpDatabase(File('${dir.path}/friendsheet.db')));
    snapshots = preUpdateSnapshotDir(dir);
  });
  tearDown(() => dir.delete(recursive: true));

  List<String> left() => snapshots.existsSync()
      ? ([
          for (final FileSystemEntity e in snapshots.listSync())
            e.uri.pathSegments.last,
        ]..sort())
      : const [];

  test(
    'v1 → v2: the snapshot is the old database at v1, its data whole',
    () async {
      final DataState before = await stateOfFile(db);
      final File? snapshot = takePreUpdateSnapshot(
        database: db,
        dir: snapshots,
        currentVersion: 2,
      );
      expect(snapshot!.uri.pathSegments.last, 'friendsheet-v1.db');
      final DataState kept = await stateOfFile(
        snapshot,
        mediaDir: Directory('${dir.path}/media'),
      );
      expect(kept.schemaVersion, 1);
      expect(kept.fingerprint, before.fingerprint);
      expect(left(), ['friendsheet-v1.db']);
    },
  );

  test('four updates in a row: the three newest snapshots stay', () {
    for (final int v in [1, 2, 3, 4]) {
      setVersion(db, v);
      expect(
        takePreUpdateSnapshot(
          database: db,
          dir: snapshots,
          currentVersion: v + 1,
        ),
        isNotNull,
      );
    }
    expect(left(), [
      'friendsheet-v2.db',
      'friendsheet-v3.db',
      'friendsheet-v4.db',
    ]);
  });

  test(
    'an interrupted snapshot never stays under the real name, and its leftover goes',
    () {
      snapshots.createSync(recursive: true);
      File(
        '${snapshots.path}/friendsheet-v1.db.partial',
      ).writeAsStringSync('pół');
      takePreUpdateSnapshot(database: db, dir: snapshots, currentVersion: 2);
      expect(left(), ['friendsheet-v1.db']);
    },
  );

  test(
    'nothing to keep: no database, a database not yet created (0), or one already current',
    () {
      final File none = File('${dir.path}/brak.db');
      expect(
        takePreUpdateSnapshot(
          database: none,
          dir: snapshots,
          currentVersion: 2,
        ),
        isNull,
      );
      expect(none.existsSync(), isFalse);
      setVersion(db, 0);
      expect(
        takePreUpdateSnapshot(database: db, dir: snapshots, currentVersion: 2),
        isNull,
      );
      setVersion(db, FriendsheetDatabase.currentSchemaVersion);
      expect(takePreUpdateSnapshot(database: db, dir: snapshots), isNull);
      expect(left(), isEmpty);
    },
  );

  test(
    'the snapshots are not data: neither the fingerprint nor the data stamp counts them',
    () async {
      final DataLocation location = DataLocation.inDirectory(dir);
      final String stamp = await dataStamp(location);
      final DataState before = await stateOfFile(db);
      takePreUpdateSnapshot(database: db, dir: snapshots, currentVersion: 2);
      expect(await dataStamp(location), stamp);
      expect((await stateOfFile(db)).fingerprint, before.fingerprint);
    },
  );

  test(
    'the start (main.dart) finishes a restore committed before an interruption, then opens the database on the new data',
    () async {
      // A restore prepared and committed — the marker written — when the phone died.
      final File incomingDb = await madeUpDatabase(
        File('${restoreIncomingDir(dir).path}/friendsheet.db'),
        withoutMeetings: 9,
      );
      final String fresh = (await stateOfFile(incomingDb)).fingerprint;
      File(
        '${dir.path}/$restoreMarkerName',
      ).writeAsStringSync('{"items":["friendsheet.db","media"]}');
      Directory('${restoreIncomingDir(dir).path}/media').createSync();

      final AppData data = await openAppData(
        DataLocation.inDirectory(dir),
        Directory('${dir.path}/cache'),
      );
      try {
        expect(
          (await readDataState(
            data.database,
            mediaDir: Directory('${dir.path}/media'),
          )).fingerprint,
          fresh,
        );
      } finally {
        await data.database.close();
      }
      expect(File('${dir.path}/$restoreMarkerName').existsSync(), isFalse);
      expect(restoreStagingDir(dir).existsSync(), isFalse);
    },
  );
}
