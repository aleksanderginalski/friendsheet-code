import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/backup/backup_history.dart';

// ISSUE-006 AC-2 (decision D1 = A): the day states on the phone — one per day with a backup, the later state of a day
// replacing the earlier, the 30 newest days kept, never half a state.
void main() {
  late Directory tmp;
  late BackupHistory history;
  late File snapshot;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('friendsheet_history_');
    history = BackupHistory(Directory('${tmp.path}/history'));
    snapshot = File('${tmp.path}/migawka.db');
  });
  tearDown(() => tmp.delete(recursive: true));

  Future<void> record(String day, String content, {int? keep}) async {
    await snapshot.writeAsString(content);
    if (keep == null) {
      await history.record(snapshot, day);
    } else {
      await history.record(snapshot, day, keep: keep);
    }
  }

  test('30 days by default', () {
    expect(backupHistoryDays, 30);
  });

  test(
    'three days → three states, oldest first, each with its own content',
    () async {
      await record('2026-12-03', 'stan pierwszy');
      await record('2026-12-05', 'stan drugi');
      await record('2026-12-04', 'stan środkowy');
      final List<DayState> states = history.states();
      expect(states.map((s) => s.day), [
        '2026-12-03',
        '2026-12-04',
        '2026-12-05',
      ]);
      expect(states.map((s) => s.file.readAsStringSync()), [
        'stan pierwszy',
        'stan środkowy',
        'stan drugi',
      ]);
    },
  );

  test('two backups of one day → one state, the later one', () async {
    await record('2026-12-15', 'rano');
    await record('2026-12-15', 'wieczorem');
    final List<DayState> states = history.states();
    expect(states, hasLength(1));
    expect(states.single.file.readAsStringSync(), 'wieczorem');
  });

  test('35 days with a backup → the 30 newest stay', () async {
    for (int i = 1; i <= 35; i++) {
      final DateTime day = DateTime.utc(2026, 11, 1).add(Duration(days: i - 1));
      await record(
        BackupHistory.dayOf(DateTime(day.year, day.month, day.day, 12)),
        'dzień $i',
      );
    }
    final List<DayState> states = history.states();
    expect(states, hasLength(30));
    expect(states.first.file.readAsStringSync(), 'dzień 6');
    expect(states.last.file.readAsStringSync(), 'dzień 35');
  });

  test(
    'sparse changes keep older states: every state of the last 30 calendar days and more (D1 = A)',
    () async {
      await record('2026-01-10', 'styczeń');
      await record('2026-06-10', 'czerwiec');
      await record('2026-12-10', 'grudzień');
      expect(history.states().map((s) => s.day), [
        '2026-01-10',
        '2026-06-10',
        '2026-12-10',
      ]);
    },
  );

  test(
    'a clock moved back makes the new day the oldest: it stays anyway, the oldest other one goes',
    () async {
      for (final String day in ['2026-12-10', '2026-12-11', '2026-12-12']) {
        await record(day, day, keep: 3);
      }
      await record('2025-01-01', 'zegar cofnięty', keep: 3);
      expect(history.states().map((s) => s.day), [
        '2025-01-01',
        '2026-12-11',
        '2026-12-12',
      ]);
      expect(history.states(), hasLength(3), reason: 'never more than keep');
    },
  );

  test(
    'a .part left by a killed backup is never a state and goes at the next record',
    () async {
      await Directory('${tmp.path}/history').create(recursive: true);
      final File leftover = File('${tmp.path}/history/2026-12-14.db.part')
        ..writeAsStringSync('pół stanu');
      expect(history.states(), isEmpty);
      await record('2026-12-15', 'cały stan');
      expect(leftover.existsSync(), isFalse);
      expect(history.states().map((s) => s.day), ['2026-12-15']);
    },
  );

  test('files of other names are not states and are left alone', () async {
    await Directory('${tmp.path}/history').create(recursive: true);
    final File other = File('${tmp.path}/history/notatka.txt')
      ..writeAsStringSync('nie stan');
    await record('2026-12-15', 'stan');
    expect(history.states().map((s) => s.day), ['2026-12-15']);
    expect(other.existsSync(), isTrue);
  });

  test('the day is the phone\'s calendar day, not UTC\'s', () {
    final DateTime lateEvening = DateTime(2026, 12, 15, 23, 30);
    expect(BackupHistory.dayOf(lateEvening), '2026-12-15');
    expect(BackupHistory.dayOf(lateEvening.toUtc()), '2026-12-15');
  });

  test('no folder yet → no states', () {
    expect(history.states(), isEmpty);
  });
}
