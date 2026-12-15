import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/backup/restore_swap.dart';

import '../support/restore_fakes.dart';

// ISSUE-007, condition 2: an interruption while the data is being replaced leaves, at the next start, the old data or
// the new data — never neither. Every step of the swap is interrupted in turn (a throw from the test hook stands in for
// the process dying there), then the start-up recovery runs. Taken from Grobing's restore_swap_test.dart (its ISSUE-009,
// AC-4) with Friendsheet's items: the database, the photos, the day states and the backup's settings.

class _Crash implements Exception {}

/// Every place the swap can stop, in order, as `commitRestore` reports them.
const List<String> _steps = [
  'marker',
  'aside:backup.json',
  'in:backup.json',
  'aside:friendsheet.db',
  'in:friendsheet.db',
  'aside:history',
  'in:history',
  'aside:media',
  'in:media',
  'committed',
];

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory tmp;
  late Directory phone;
  late String oldFingerprint;
  late String newFingerprint;

  Future<String> fingerprintOf(Directory dir) async =>
      (await stateOfFile(File('${dir.path}/friendsheet.db'))).fingerprint;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('friendsheet_restore_swap_');
    phone = Directory('${tmp.path}/phone')..createSync();
    // Old data: the made-up copy less 3 meetings, a photo, a day state, a backup setting and a hot journal of the old
    // database.
    await madeUpDatabase(
      File('${phone.path}/friendsheet.db'),
      withoutMeetings: 3,
    );
    File('${phone.path}/media/stare.jpg')
      ..createSync(recursive: true)
      ..writeAsStringSync('stare zdjęcie');
    oldFingerprint = await fingerprintOf(phone);
    File('${phone.path}/history/2026-12-01.db')
      ..createSync(recursive: true)
      ..writeAsStringSync('stary stan');
    File('${phone.path}/backup.json').writeAsStringSync('{"old": true}');
    File('${phone.path}/friendsheet.db-journal').writeAsStringSync('old');
    File('${phone.path}/friendsheet.db-wal').writeAsStringSync('old wal');
    // A snapshot before an update is never an item of the swap.
    File('${phone.path}/pre-update/friendsheet-v1.db')
      ..createSync(recursive: true)
      ..writeAsStringSync('migawka');

    // New data, prepared as the restore leaves it: the whole made-up copy, its day states and the setting D3 writes.
    final Directory incoming = restoreIncomingDir(phone)
      ..createSync(recursive: true);
    await madeUpDatabase(File('${incoming.path}/friendsheet.db'));
    Directory('${incoming.path}/media').createSync();
    newFingerprint = await fingerprintOf(incoming);
    File('${incoming.path}/history/2026-12-14.db')
      ..createSync(recursive: true)
      ..writeAsStringSync('nowy stan');
    File('${incoming.path}/backup.json').writeAsStringSync('{"new": true}');
    expect(newFingerprint, isNot(oldFingerprint));
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  /// What the next start finds, after recovery: 'old' or 'new' — and no leftovers.
  Future<String> afterRestart() async {
    await completePendingRestore(phone);
    final String fingerprint = await fingerprintOf(phone);
    final String which = fingerprint == newFingerprint
        ? 'new'
        : fingerprint == oldFingerprint
        ? 'old'
        : 'neither';
    // The setting and the day states always travel with their data.
    expect(
      File('${phone.path}/backup.json').readAsStringSync(),
      which == 'new' ? '{"new": true}' : '{"old": true}',
    );
    expect(
      Directory(
        '${phone.path}/history',
      ).listSync().map((e) => e.uri.pathSegments.last).toList(),
      which == 'new' ? ['2026-12-14.db'] : ['2026-12-01.db'],
    );
    // The old database's journal never stays next to the new database.
    if (which == 'new') {
      expect(
        File('${phone.path}/friendsheet.db-journal').existsSync(),
        isFalse,
      );
      expect(File('${phone.path}/friendsheet.db-wal').existsSync(), isFalse);
      expect(File('${phone.path}/media/stare.jpg').existsSync(), isFalse);
    }
    expect(
      File('${phone.path}/pre-update/friendsheet-v1.db').readAsStringSync(),
      'migawka',
    );
    expect(File('${phone.path}/$restoreMarkerName').existsSync(), isFalse);
    expect(restoreStagingDir(phone).existsSync(), isFalse);
    expect(Directory('${phone.path}/$restoreOldName').existsSync(), isFalse);
    return which;
  }

  test('the swap reports exactly these steps', () async {
    final List<String> seen = [];
    await commitRestore(phone, onStep: seen.add);
    expect(seen, _steps);
    expect(await afterRestart(), 'new');
  });

  test(
    'interrupted before the commit point (marker half-written) → old data',
    () async {
      File('${phone.path}/$restoreMarkerName.tmp').writeAsStringSync('{"ite');
      expect(await afterRestart(), 'old');
      expect(
        File('${phone.path}/$restoreMarkerName.tmp').existsSync(),
        isFalse,
      );
    },
  );

  for (final String step in _steps) {
    test(
      'interrupted right after "$step" → new data at the next start',
      () async {
        await expectLater(
          commitRestore(
            phone,
            onStep: (s) {
              if (s == step) throw _Crash();
            },
          ),
          throwsA(isA<_Crash>()),
        );
        // While the marker waits, the background backup leaves the data alone.
        expect(restorePending(phone), step != 'committed');
        expect(await afterRestart(), 'new');
      },
    );
  }

  test(
    'the recovery itself interrupted at every step, then run again → new data',
    () async {
      await expectLater(
        commitRestore(
          phone,
          onStep: (s) {
            if (s == 'marker') throw _Crash();
          },
        ),
        throwsA(isA<_Crash>()),
      );
      for (final String step in _steps.skip(1)) {
        try {
          await completePendingRestore(
            phone,
            onStep: (s) {
              if (s == step) throw _Crash();
            },
          );
        } on _Crash {
          // The phone died during recovery; the next start recovers again.
        }
      }
      expect(await afterRestart(), 'new');
    },
  );

  test(
    'without a marker — killed in step 1, between the steps or before the commit — the staging is cleared and the live '
    'data is untouched',
    () async {
      Directory(
        '${restoreStagingDir(phone).path}/opened/history',
      ).createSync(recursive: true);
      Directory(
        '${phone.path}/$restoreOldName/media',
      ).createSync(recursive: true);
      expect(restorePending(phone), isFalse);
      expect(await completePendingRestore(phone), isFalse);
      expect(await afterRestart(), 'old');
    },
  );

  test('a restore without photos still replaces the photo directory', () async {
    Directory(
      '${restoreIncomingDir(phone).path}/media',
    ).deleteSync(recursive: true);
    await commitRestore(phone);
    expect(Directory('${phone.path}/media').listSync(), isEmpty);
  });

  test(
    'a restore without backup.json (a phone that keeps its own) leaves the phone\'s setting',
    () async {
      File('${restoreIncomingDir(phone).path}/backup.json').deleteSync();
      await commitRestore(phone);
      expect(await fingerprintOf(phone), newFingerprint);
      expect(
        File('${phone.path}/backup.json').readAsStringSync(),
        '{"old": true}',
      );
    },
  );

  test(
    'committing with nothing prepared is refused, nothing changes',
    () async {
      restoreIncomingDir(phone).deleteSync(recursive: true);
      await expectLater(commitRestore(phone), throwsStateError);
      expect(await afterRestart(), 'old');
    },
  );
}
