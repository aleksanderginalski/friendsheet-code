import 'dart:io';

// The day states of the backup (ISSUE-006, vault ADR-004 pkt 2): the one thing Friendsheet's backup adds to Grobing's.
// Grobing's backup overwrites one file, so a backup of broken data replaces the good one; here the phone keeps the
// database as it was at the last backup of each day, in `history/YYYY-MM-DD.db` next to the database, and every backup
// carries them all. The folder is not data: neither the fingerprint nor the data stamp counts it.

/// How many days with a backup the phone keeps (decision D1 = A): the 30 newest — which always holds every state of
/// the last 30 calendar days, and does not depend on the phone's clock.
const int backupHistoryDays = 30;

/// The folder's name next to the database (`DataLocation`), and the prefix of its files inside a backup.
const String backupHistoryDirName = 'history';

final RegExp _dayName = RegExp(r'^(\d{4}-\d{2}-\d{2})\.db$');

/// One day's state.
typedef DayState = ({String day, File file});

class BackupHistory {
  const BackupHistory(this.dir);

  /// `history/` in the app's private support directory.
  final Directory dir;

  /// The day of [time] in the phone's calendar, `YYYY-MM-DD` — the day the author lives, not UTC's.
  static String dayOf(DateTime time) {
    final DateTime local = time.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.year.toString().padLeft(4, '0')}-${two(local.month)}-${two(local.day)}';
  }

  /// Makes [snapshot] (a `VACUUM INTO` copy) the state of [day], replacing an earlier state of the same day, then keeps
  /// the [keep] newest days — and [day] itself, even when a clock moved back makes it the oldest.
  ///
  /// Written as `<day>.db.part` and renamed, so the folder never holds half a state; `.part` files a killed backup left
  /// behind go first.
  Future<void> record(
    File snapshot,
    String day, {
    int keep = backupHistoryDays,
  }) async {
    await dir.create(recursive: true);
    await _deleteLeftovers();
    final File part = File('${dir.path}/$day.db.part');
    await snapshot.copy(part.path);
    // copy() leaves the bytes to the system; open and sync before the rename makes the state count.
    final RandomAccessFile handle = await part.open(mode: FileMode.append);
    try {
      await handle.flush();
    } finally {
      await handle.close();
    }
    await part.rename('${dir.path}/$day.db');

    // The oldest go first, but never [day]: with a clock moved back it may be the oldest, and the next one goes instead
    // (qa, ISSUE-006 — before, nothing went and the folder grew past [keep]).
    final List<DayState> others = [
      for (final DayState s in states())
        if (s.day != day) s,
    ];
    final int surplus = others.length + 1 - keep;
    if (surplus <= 0) return;
    for (final DayState state in others.take(surplus)) {
      await state.file.delete();
    }
  }

  /// Every recorded state, oldest first. Files of any other name are not states and are left alone.
  List<DayState> states() {
    if (!dir.existsSync()) return const [];
    final List<DayState> found = [
      for (final File f in dir.listSync(followLinks: false).whereType<File>())
        if (_dayName.firstMatch(f.uri.pathSegments.last)
            case final RegExpMatch m)
          (day: m.group(1)!, file: f),
    ];
    found.sort((a, b) => a.day.compareTo(b.day));
    return found;
  }

  Future<void> _deleteLeftovers() async {
    await for (final FileSystemEntity e in dir.list(followLinks: false)) {
      if (e is File && e.path.endsWith('.db.part')) await e.delete();
    }
  }
}
