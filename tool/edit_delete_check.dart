// The "Dotyka danych" gate of ISSUE-010 on a PC, with the app's own code:
//
//   dart run tool/edit_delete_check.dart <path to firebase-konto.json>
//
// Imports the copy into a database in memory (no file with the data is ever written), then: every meeting deleted and
// put back with "Cofnij" — each time the fingerprint of before; a deletion takes exactly the meeting, its notes and its
// links; a correction on a sample of meetings changes only that meeting and its links; the import refuses after a
// correction or a deletion and goes on after "Cofnij". The copy lives outside every repo
// (friendsheet-agents/.claude/rules/personal-data.md) — run this on this computer only. It prints numbers, "OK" or
// "NIEZGODNE" and short fingerprints — never a name or a note — because its output may enter a Claude session and goes
// into the task's Verification. Exit code 0 only when everything agrees.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/meetings/deletion.dart';
import 'package:friendsheet/meetings/meeting_details.dart';
import 'package:friendsheet/meetings/meeting_rules.dart';
import 'package:friendsheet/meetings/meeting_writer.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/edit_delete_check.dart <copy.json>');
    exitCode = 64;
    return;
  }
  exitCode = await runEditDeleteCheck(File(args.single), stdout) ? 0 : 1;
}

/// The tables a meeting's deletion may touch, and the column that ties a row to the meeting.
const Map<String, String> _meetingTables = {
  'meetings': 'id',
  'notes': 'meeting_id',
  'meeting_persons': 'meeting_id',
  'meeting_activities': 'meeting_id',
  'meeting_media': 'meeting_id',
};

/// Runs the whole check on [file], writing the report to [out]; whether everything agrees.
Future<bool> runEditDeleteCheck(File file, StringSink out) async {
  bool ok = true;
  bool check(String what, bool passed) {
    out.writeln('${passed ? 'OK      ' : 'NIEZGODNE'} $what');
    ok &= passed;
    return passed;
  }

  final String sourceBefore = await _sha256(file);
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  final InMemoryImportMemory memory = InMemoryImportMemory();
  try {
    final ImportReport report = await importCopyFile(db, file, memory: memory);
    if (!check('import do bazy w pamięci', report.imported)) {
      for (final ImportProblem p in report.problems) {
        out.writeln('  $p');
      }
      return false;
    }
    final String start = await memory.fingerprintOf(db);
    final Map<String, int> startCounts = await countsInDatabase(db);
    out.writeln('Odcisk po imporcie: ${start.substring(0, 16)}');
    out.writeln('Spotkania: ${startCounts['spotkania']}');

    // ---- 1. Every meeting deleted and put back.
    final List<int> ids = [
      for (final r
          in await db.customSelect('SELECT id FROM meetings ORDER BY id').get())
        r.read<int>('id'),
    ];
    int wrongTake = 0, wrongBack = 0, withNotes = 0, withoutPeople = 0;
    final Stopwatch clock = Stopwatch()..start();
    for (final int id in ids) {
      final Map<String, int> own = await _ownRows(db, id);
      final Map<String, int> before = await _tableRows(db);
      final MeetingSnapshot taken = await deleteMeeting(db, id);
      final Map<String, int> after = await _tableRows(db);
      bool exact = true;
      for (final String table in before.keys) {
        final int expected = before[table]! - (own[table] ?? 0);
        if (after[table] != expected) exact = false;
      }
      if ((await _ownRows(db, id)).values.any((n) => n > 0)) exact = false;
      if (!exact) wrongTake++;
      if ((own['notes'] ?? 0) > 0) withNotes++;
      if ((own['meeting_persons'] ?? 0) == 0) withoutPeople++;
      await restoreMeeting(db, taken);
      if (await memory.fingerprintOf(db) != start) wrongBack++;
    }
    out.writeln(
      'Usunięte i przywrócone: ${ids.length} spotkań ($withNotes z notatkami, $withoutPeople bez osób), '
      '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
    );
    check(
      'usunięcie zabiera dokładnie spotkanie, jego notatki i łącza: ${ids.length - wrongTake} z ${ids.length}',
      wrongTake == 0,
    );
    check(
      '„Cofnij” → ten sam odcisk co przed usunięciem: ${ids.length - wrongBack} z ${ids.length}',
      wrongBack == 0,
    );
    check(
      'po wszystkich usunięciach i „Cofnij”: liczby jak po imporcie',
      _same(await countsInDatabase(db), startCounts),
    );

    // ---- 2. The import guard after a deletion, and after its "Cofnij".
    final int first = ids.first;
    final MeetingSnapshot taken = await deleteMeeting(db, first);
    final String afterDelete = await memory.fingerprintOf(db);
    final ImportReport refused = await importCopyFile(db, file, memory: memory);
    check(
      'import po usunięciu odmawia (zmiany w aplikacji) i nic nie zmienia',
      !refused.imported &&
          refused.problems.any((p) => p.message == changedHereMessage) &&
          await memory.fingerprintOf(db) == afterDelete,
    );
    await restoreMeeting(db, taken);
    final ImportReport afterUndo = await importCopyFile(
      db,
      file,
      memory: memory,
    );
    check(
      'import po usunięciu i „Cofnij” przechodzi, odcisk jak po pierwszym imporcie',
      afterUndo.imported && await memory.fingerprintOf(db) == start,
    );

    // ---- 3. Corrections on a sample: only that meeting and its links change.
    final List<int> sample = await _sample(db, ids);
    int wrongOthers = 0, wrongKept = 0, wrongNoop = 0, corrected = 0;
    for (int i = 0; i < sample.length; i++) {
      final int id = sample[i];
      final MeetingDetails stored = (await readMeeting(db, id))!;
      final String noopBefore = await memory.fingerprintOf(db);
      final bool wroteNoop = await updateMeeting(db, id, _sameAs(stored));
      if (wroteNoop || await memory.fingerprintOf(db) != noopBefore) {
        wrongNoop++;
      }

      final bool changeActivities =
          i.isOdd && stored.shownActivities.length > 1;
      final String othersBefore = await _othersDigest(db, id);
      final String keptBefore = await _keptDigest(
        db,
        id,
        withActivities: !changeActivities,
      );
      final bool wrote = await updateMeeting(
        db,
        id,
        MeetingEdit(
          day: _nextDay(stored.day),
          name: 'Poprawka $i',
          weight:
              meetingWeights[(meetingWeights.indexOf(stored.weight) + 1) %
                  meetingWeights.length],
          people: [
            for (final p in stored.people.reversed) ExistingPerson(p.id),
          ],
          activities: [
            for (final a
                in changeActivities
                    ? stored.shownActivities.sublist(
                        0,
                        stored.shownActivities.length - 1,
                      )
                    : stored.shownActivities)
              ExistingActivity(a.id),
          ],
        ),
      );
      if (wrote) corrected++;
      if (await _othersDigest(db, id) != othersBefore) wrongOthers++;
      // created_at, legacy_id and the notes always; the activity links too when the activities stayed.
      if (await _keptDigest(db, id, withActivities: !changeActivities) !=
          keptBefore) {
        wrongKept++;
      }
    }
    out.writeln('Poprawione: $corrected z ${sample.length} spotkań próbki');
    check(
      'poprawka bez zmian niczego nie zapisuje: ${sample.length - wrongNoop} z ${sample.length}',
      wrongNoop == 0,
    );
    check(
      'poprawka zmienia tylko to spotkanie i jego łącza: ${sample.length - wrongOthers} z ${sample.length}',
      wrongOthers == 0,
    );
    check(
      'poprawka zostawia created_at, legacy_id, notatki (i nietknięte aktywności): '
      '${sample.length - wrongKept} z ${sample.length}',
      wrongKept == 0,
    );
    final String afterEdits = await memory.fingerprintOf(db);
    final ImportReport refusedAfterEdit = await importCopyFile(
      db,
      file,
      memory: memory,
    );
    check(
      'import po poprawkach odmawia i nic nie zmienia',
      !refusedAfterEdit.imported &&
          await memory.fingerprintOf(db) == afterEdits,
    );
  } finally {
    await db.close();
  }

  final String sourceAfter = await _sha256(file);
  check('plik kopii nietknięty', sourceBefore == sourceAfter);
  return ok;
}

/// The sample of corrections: the first 20 meetings, every one without people, up to 10 with notes and up to 10 holding
/// an activity that cannot be chosen at a meeting without its child.
Future<List<int>> _sample(FriendsheetDatabase db, List<int> ids) async {
  final Set<int> out = {...ids.take(20)};
  Future<void> add(String sql, [int? limit]) async {
    final List<QueryRow> rows = await db.customSelect(sql).get();
    for (final r in rows.take(limit ?? rows.length)) {
      out.add(r.read<int>('id'));
    }
  }

  await add(
    'SELECT m.id FROM meetings m WHERE NOT EXISTS '
    '(SELECT 1 FROM meeting_persons mp WHERE mp.meeting_id = m.id) ORDER BY m.id',
  );
  await add(
    'SELECT DISTINCT meeting_id AS id FROM notes ORDER BY meeting_id',
    10,
  );
  await add(
    'SELECT DISTINCT ma.meeting_id AS id FROM meeting_activities ma JOIN activities a ON a.id = ma.activity_id '
    'WHERE a.is_selectable = 0 AND NOT EXISTS (SELECT 1 FROM meeting_activities c JOIN activities ca ON ca.id = '
    'c.activity_id WHERE c.meeting_id = ma.meeting_id AND ca.parent_id = a.id) ORDER BY ma.meeting_id',
    10,
  );
  return out.toList()..sort();
}

/// The same meeting as stored — a correction that changes nothing.
MeetingEdit _sameAs(MeetingDetails m) => MeetingEdit(
  day: m.day,
  name: m.name,
  weight: m.weight,
  people: [for (final p in m.people) ExistingPerson(p.id)],
  activities: [for (final a in m.shownActivities) ExistingActivity(a.id)],
);

String _nextDay(String day) {
  final List<int> p = day.split('-').map(int.parse).toList();
  final DateTime d = DateTime.utc(
    p[0],
    p[1],
    p[2],
  ).add(const Duration(days: 1));
  return calendarDay(d);
}

/// Rows of each table that belong to meeting [id].
Future<Map<String, int>> _ownRows(FriendsheetDatabase db, int id) async => {
  for (final MapEntry<String, String> t in _meetingTables.entries)
    t.key: await _count(
      db,
      'SELECT COUNT(*) FROM ${t.key} WHERE ${t.value} = ?',
      [id],
    ),
};

/// Rows of every table.
Future<Map<String, int>> _tableRows(FriendsheetDatabase db) async => {
  for (final String table in await _tables(db))
    table: await _count(db, 'SELECT COUNT(*) FROM $table', const []),
};

/// A digest of everything that is not meeting [id] or one of its rows — people, activities, groups and topics included.
Future<String> _othersDigest(FriendsheetDatabase db, int id) async {
  final List<String> parts = [];
  for (final String table in await _tables(db)) {
    final String? column = _meetingTables[table];
    parts.add(
      await _digest(
        db,
        column == null
            ? 'SELECT * FROM $table'
            : 'SELECT * FROM $table WHERE $column != $id',
      ),
    );
  }
  return parts.join('|');
}

/// What a correction keeps of meeting [id]: its created_at and legacy_id, its notes and — [withActivities] — its
/// activity links.
Future<String> _keptDigest(
  FriendsheetDatabase db,
  int id, {
  bool withActivities = true,
}) async => [
  await _digest(
    db,
    'SELECT created_at, legacy_id FROM meetings WHERE id = $id',
  ),
  await _digest(db, 'SELECT * FROM notes WHERE meeting_id = $id'),
  if (withActivities)
    await _digest(
      db,
      'SELECT * FROM meeting_activities WHERE meeting_id = $id',
    ),
].join('|');

Future<List<String>> _tables(FriendsheetDatabase db) async => [
  for (final r
      in await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
          )
          .get())
    r.read<String>('name'),
];

/// SHA-256 of the rows [sql] returns, in a fixed order — never printed whole, never with a value.
Future<String> _digest(FriendsheetDatabase db, String sql) async {
  final List<QueryRow> rows = await db.customSelect(sql).get();
  final List<String> lines = [
    for (final r in rows) jsonEncode(r.data.map((k, v) => MapEntry(k, '$v'))),
  ]..sort();
  return sha256.convert(utf8.encode(lines.join('\n'))).toString();
}

Future<int> _count(
  FriendsheetDatabase db,
  String sql,
  List<Object> args,
) async =>
    (await db
                .customSelect(
                  sql,
                  variables: [for (final a in args) Variable(a)],
                )
                .getSingle())
            .data
            .values
            .single!
        as int;

bool _same(Map<String, int> a, Map<String, int> b) =>
    a.length == b.length && a.keys.every((k) => a[k] == b[k]);

Future<String> _sha256(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();
