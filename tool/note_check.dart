// The "Dotyka danych" gate of ISSUE-011 on a PC, with the app's own code:
//
//   dart run tool/note_check.dart <path to firebase-konto.json>
//
// Imports the copy into a database in memory (no file with the data is ever written), then: every note deleted and put
// back with "Cofnij" — each time the fingerprint of before, and after the deletion the meeting's notes keep their
// places without a gap while nothing else changes but that meeting's `updated_at`; a correction of a sample of notes
// and an added note on a sample of meetings change only their own rows; the import refuses after an added, a corrected
// and a deleted note and goes on after "Cofnij". The copy lives outside every repo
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
import 'package:friendsheet/meetings/notes.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/note_check.dart <copy.json>');
    exitCode = 64;
    return;
  }
  exitCode = await runNoteCheck(File(args.single), stdout) ? 0 : 1;
}

/// A fixed moment for every change, so a run is the same each time.
final DateTime _at = DateTime.utc(2026, 12, 17, 12);

/// A made-up text for the added and corrected notes — never a word of the copy.
const String _testText = 'Dopisana notatka testowa';

/// Runs the whole check on [file], writing the report to [out]; whether everything agrees.
Future<bool> runNoteCheck(File file, StringSink out) async {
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
    out.writeln(
      'Spotkania: ${startCounts['spotkania']} · spotkania z notatką: ${startCounts['spotkania z notatką']} · '
      'notatki: ${startCounts['notatki']}',
    );
    check(
      'kolejność notatek po imporcie: 0, 1, 2… bez dziur w każdym spotkaniu',
      await _gaps(db) == 0,
    );

    // ---- 1. Every note deleted and put back.
    final List<({int id, int meeting})> notes = [
      for (final r
          in await db
              .customSelect(
                'SELECT id, meeting_id FROM notes ORDER BY meeting_id, position',
              )
              .get())
        (id: r.read<int>('id'), meeting: r.read<int>('meeting_id')),
    ];
    int wrongTake = 0, wrongOthers = 0, wrongBack = 0, middle = 0;
    final Stopwatch clock = Stopwatch()..start();
    for (final n in notes) {
      final int count = await _notesOf(db, n.meeting);
      final String others = await _othersDigest(db, n.meeting);
      final String meetingRest = await _meetingRest(db, n.meeting);
      final int place = await _place(db, n.id);
      if (place > 0 && place < count - 1) middle++;
      final NoteSnapshot taken = await deleteNote(db, n.id, now: _at);
      final bool gone =
          await _count(db, 'SELECT COUNT(*) FROM notes WHERE id = ?', [n.id]) ==
          0;
      if (!gone ||
          await _notesOf(db, n.meeting) != count - 1 ||
          await _gaps(db, meeting: n.meeting) != 0) {
        wrongTake++;
      }
      if (await _othersDigest(db, n.meeting) != others ||
          await _meetingRest(db, n.meeting) != meetingRest) {
        wrongOthers++;
      }
      await restoreNote(db, taken);
      if (await memory.fingerprintOf(db) != start) wrongBack++;
    }
    out.writeln(
      'Usunięte i przywrócone: ${notes.length} notatek ($middle ze środka listy), '
      '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
    );
    check(
      'usunięcie zabiera jedną notatkę, reszta spotkania bez dziur: ${notes.length - wrongTake} z ${notes.length}',
      wrongTake == 0,
    );
    check(
      'usunięcie nie zmienia niczego poza notatkami i updated_at tego spotkania: '
      '${notes.length - wrongOthers} z ${notes.length}',
      wrongOthers == 0,
    );
    check(
      '„Cofnij” → ten sam odcisk co przed usunięciem: ${notes.length - wrongBack} z ${notes.length}',
      wrongBack == 0,
    );

    // ---- 2. The import guard after a deletion, and after its "Cofnij".
    if (notes.isNotEmpty) {
      final NoteSnapshot taken = await deleteNote(db, notes.first.id, now: _at);
      final String afterDelete = await memory.fingerprintOf(db);
      final ImportReport refused = await importCopyFile(
        db,
        file,
        memory: memory,
      );
      check(
        'import po usunięciu notatki odmawia (zmiany w aplikacji) i nic nie zmienia',
        !refused.imported &&
            refused.problems.any((p) => p.message == changedHereMessage) &&
            await memory.fingerprintOf(db) == afterDelete,
      );
      await restoreNote(db, taken);
      final ImportReport afterUndo = await importCopyFile(
        db,
        file,
        memory: memory,
      );
      check(
        'import po usunięciu i „Cofnij” przechodzi, odcisk jak po pierwszym imporcie',
        afterUndo.imported && await memory.fingerprintOf(db) == start,
      );
    }

    // ---- 3. Added notes on a sample of meetings: at the end, nothing else changes.
    final List<int> sample = await _sampleMeetings(db);
    int wrongAdd = 0;
    bool firstAdd = true;
    for (final int meeting in sample) {
      final int count = await _notesOf(db, meeting);
      final String others = await _othersDigest(db, meeting);
      final String ownNotes = await _digest(
        db,
        'SELECT * FROM notes WHERE meeting_id = $meeting',
      );
      final String meetingRest = await _meetingRest(db, meeting);
      final int id = await addNote(db, meeting, '  $_testText  ', now: _at);
      final bool atEnd = await _place(db, id) == count;
      final bool trimmed =
          (await db
                  .customSelect(
                    'SELECT content FROM notes WHERE id = ?',
                    variables: [Variable<int>(id)],
                  )
                  .getSingle())
              .read<String>('content') ==
          _testText;
      final bool ownKept =
          await _digest(
            db,
            'SELECT * FROM notes WHERE meeting_id = $meeting AND id != $id',
          ) ==
          ownNotes;
      if (!atEnd ||
          !trimmed ||
          !ownKept ||
          await _othersDigest(db, meeting) != others ||
          await _meetingRest(db, meeting) != meetingRest ||
          !await _touched(db, meeting)) {
        wrongAdd++;
      }
      if (firstAdd) {
        firstAdd = false;
        final String afterAdd = await memory.fingerprintOf(db);
        final ImportReport refused = await importCopyFile(
          db,
          file,
          memory: memory,
        );
        check(
          'import po dopisaniu notatki odmawia i nic nie zmienia',
          !refused.imported && await memory.fingerprintOf(db) == afterAdd,
        );
      }
    }
    out.writeln(
      'Dopisane: ${sample.length} notatek (próbka spotkań z notatkami i bez)',
    );
    check(
      'dopisanie: na końcu, obcięte, reszta bez zmian poza updated_at spotkania: ${sample.length - wrongAdd} z ${sample.length}',
      wrongAdd == 0,
    );

    // ---- 4. Corrections on a sample of the imported notes.
    final List<int> toCorrect = [for (final n in notes.take(20)) n.id];
    int wrongNoop = 0, wrongEdit = 0;
    for (final int id in toCorrect) {
      final ({int meeting, String content}) stored = await _note(db, id);
      final String noopBefore = await memory.fingerprintOf(db);
      if (await updateNote(db, id, stored.content, now: _at) ||
          await memory.fingerprintOf(db) != noopBefore) {
        wrongNoop++;
      }
      final String others = await _othersDigest(db, stored.meeting);
      final String meetingRest = await _meetingRest(db, stored.meeting);
      final String siblings = await _digest(
        db,
        'SELECT * FROM notes WHERE meeting_id = ${stored.meeting} AND id != $id',
      );
      final int place = await _place(db, id);
      final bool wrote = await updateNote(db, id, _testText, now: _at);
      if (!wrote ||
          (await _note(db, id)).content != _testText ||
          await _place(db, id) != place ||
          await _othersDigest(db, stored.meeting) != others ||
          await _meetingRest(db, stored.meeting) != meetingRest ||
          await _digest(
                db,
                'SELECT * FROM notes WHERE meeting_id = ${stored.meeting} AND id != $id',
              ) !=
              siblings ||
          !await _touched(db, stored.meeting)) {
        wrongEdit++;
      }
    }
    check(
      'poprawka bez zmian niczego nie zapisuje: ${toCorrect.length - wrongNoop} z ${toCorrect.length}',
      wrongNoop == 0,
    );
    check(
      'poprawka zmienia tylko treść tej notatki i updated_at spotkania: ${toCorrect.length - wrongEdit} z ${toCorrect.length}',
      wrongEdit == 0,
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
    check('kolejność notatek na koniec: bez dziur', await _gaps(db) == 0);
  } finally {
    await db.close();
  }

  final String sourceAfter = await _sha256(file);
  check('plik kopii nietknięty', sourceBefore == sourceAfter);
  return ok;
}

/// Up to 10 meetings with notes and 10 without, the oldest ids first.
Future<List<int>> _sampleMeetings(FriendsheetDatabase db) async => [
  for (final String sql in [
    'SELECT DISTINCT meeting_id AS id FROM notes ORDER BY meeting_id LIMIT 10',
    'SELECT m.id FROM meetings m WHERE NOT EXISTS (SELECT 1 FROM notes n WHERE n.meeting_id = m.id) '
        'ORDER BY m.id LIMIT 10',
  ])
    for (final r in await db.customSelect(sql).get()) r.read<int>('id'),
];

/// Meetings whose notes do not stand at 0, 1, 2… — all of them, or only [meeting].
Future<int> _gaps(FriendsheetDatabase db, {int? meeting}) async {
  final List<QueryRow> rows = await db
      .customSelect(
        'SELECT meeting_id, COUNT(*) AS n, MIN(position) AS lo, MAX(position) AS hi FROM notes '
        '${meeting == null ? '' : 'WHERE meeting_id = $meeting '}GROUP BY meeting_id',
      )
      .get();
  return rows
      .where(
        (r) =>
            r.read<int>('lo') != 0 || r.read<int>('hi') != r.read<int>('n') - 1,
      )
      .length;
}

Future<int> _notesOf(FriendsheetDatabase db, int meeting) =>
    _count(db, 'SELECT COUNT(*) FROM notes WHERE meeting_id = ?', [meeting]);

Future<int> _place(FriendsheetDatabase db, int note) =>
    _count(db, 'SELECT position FROM notes WHERE id = ?', [note]);

Future<({int meeting, String content})> _note(
  FriendsheetDatabase db,
  int id,
) async {
  final QueryRow r = await db
      .customSelect(
        'SELECT meeting_id, content FROM notes WHERE id = ?',
        variables: [Variable<int>(id)],
      )
      .getSingle();
  return (
    meeting: r.read<int>('meeting_id'),
    content: r.read<String>('content'),
  );
}

/// Whether meeting [id]'s `updated_at` is the moment of the change.
Future<bool> _touched(FriendsheetDatabase db, int id) async {
  final Meeting m = await (db.select(
    db.meetings,
  )..where((r) => r.id.equals(id))).getSingle();
  return m.updatedAt == _at;
}

/// Meeting [id] without its `updated_at`.
Future<String> _meetingRest(FriendsheetDatabase db, int id) => _digest(
  db,
  'SELECT id, legacy_id, name, day, weight, created_at FROM meetings WHERE id = $id',
);

/// A digest of everything that is not meeting [id]'s row or one of its notes — every other table whole.
Future<String> _othersDigest(FriendsheetDatabase db, int id) async {
  final List<String> parts = [];
  for (final String table in await _tables(db)) {
    parts.add(
      await _digest(db, switch (table) {
        'meetings' => 'SELECT * FROM meetings WHERE id != $id',
        'notes' => 'SELECT * FROM notes WHERE meeting_id != $id',
        _ => 'SELECT * FROM $table',
      }),
    );
  }
  return parts.join('|');
}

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

Future<String> _sha256(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();
