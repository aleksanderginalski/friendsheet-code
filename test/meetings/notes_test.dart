import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/meetings/meeting_details.dart';
import 'package:friendsheet/meetings/meeting_list.dart';
import 'package:friendsheet/meetings/notes.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';
import '../support/meeting_fixtures.dart';

// ISSUE-011 (vault backlog/issues/ISSUE-011-notes.md): notes written later — condition 1 (which meetings offer
// "Dopisz", D4 = 7 days), 2 (added at the end), 3 (corrected), 4 (deleted with "Cofnij": the fingerprint of before),
// 6 (the import refuses after any change of a note) — each one transaction, an interruption leaves nothing. Made-up
// people and notes only.

/// Every table but `meetings` and `notes`, and the meetings other than [meeting]: what a note's change must not touch.
Future<String> othersOf(FriendsheetDatabase db, int meeting) async {
  final List<String> parts = [];
  for (final r in await rows(
    db,
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
  )) {
    final String t = r['name']! as String;
    final String sql = switch (t) {
      'meetings' => 'SELECT * FROM meetings WHERE id != $meeting ORDER BY id',
      'notes' => 'SELECT * FROM notes WHERE meeting_id != $meeting ORDER BY id',
      _ => 'SELECT * FROM $t',
    };
    parts.add('$t: ${await rows(db, sql)}');
  }
  return parts.join('\n');
}

/// Meeting [id] without its `updated_at`.
Future<List<Map<String, Object?>>> meetingRest(
  FriendsheetDatabase db,
  int id,
) => rows(
  db,
  'SELECT id, legacy_id, name, day, weight, created_at FROM meetings WHERE id = ?',
  [id],
);

Future<List<(int, int, String)>> notesOf(
  FriendsheetDatabase db,
  int id,
) async => [
  for (final r in await rows(
    db,
    'SELECT id, position, content FROM notes WHERE meeting_id = ? ORDER BY position',
    [id],
  ))
    (r['id']! as int, r['position']! as int, r['content']! as String),
];

Future<DateTime> updatedAt(FriendsheetDatabase db, int id) async =>
    (await (db.select(
      db.meetings,
    )..where((m) => m.id.equals(id))).getSingle()).updatedAt;

void main() {
  late FriendsheetDatabase db;
  final DateTime later = DateTime.utc(2026, 12, 17, 9, 30, 0, 0, 123);
  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
  });
  tearDown(() => db.close());

  group('condition 2: a note added later', () {
    test(
      'goes last, trimmed; the meeting is corrected now; nothing else changes',
      () async {
        final String others = await othersOf(db, M.planszowki);
        final List<Map<String, Object?>> rest = await meetingRest(
          db,
          M.planszowki,
        );
        final int id = await addNote(
          db,
          M.planszowki,
          '  Wymyślona trzecia notatka 🎲\nw dwóch liniach  ',
          now: later,
        );
        final List<(int, int, String)> notes = await notesOf(db, M.planszowki);
        expect([for (final n in notes) n.$2], [0, 1, 2]);
        expect(notes.last, (
          id,
          2,
          'Wymyślona trzecia notatka 🎲\nw dwóch liniach',
        ));
        expect(await updatedAt(db, M.planszowki), later);
        expect(await meetingRest(db, M.planszowki), rest);
        expect(await othersOf(db, M.planszowki), others);
      },
    );

    test('the first note of a meeting without notes stands at 0', () async {
      await addNote(db, M.spacer, 'Pierwsza zmyślona', now: later);
      expect([for (final n in await notesOf(db, M.spacer)) n.$2], [0]);
    });

    test('an empty note is refused before anything is written', () async {
      final String before = await fingerprintOf(db);
      for (final String text in ['', '   ', '\n\t ']) {
        await expectLater(
          addNote(db, M.spacer, text, now: later),
          throwsA(isA<NoteRejected>()),
        );
      }
      expect(await fingerprintOf(db), before);
    });

    test('a meeting that is gone: refused, nothing written', () async {
      final String before = await fingerprintOf(db);
      await expectLater(
        addNote(db, 999, 'Zmyślona', now: later),
        throwsA(isA<NoteRejected>()),
      );
      expect(await fingerprintOf(db), before);
    });

    for (final String step in ['note', 'meeting']) {
      test('interrupted after "$step": nothing written', () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          addNote(
            db,
            M.planszowki,
            'Zmyślona',
            now: later,
            afterStep: (s) async {
              if (s == step) throw StateError('przerwane');
            },
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
      });
    }
  });

  group('condition 3: a note corrected', () {
    late int first;
    setUp(() async => first = (await notesOf(db, M.planszowki)).first.$1);

    test(
      'only its text and the meeting\'s updated_at change; its place and id stay',
      () async {
        final String others = await othersOf(db, M.planszowki);
        final List<Map<String, Object?>> rest = await meetingRest(
          db,
          M.planszowki,
        );
        final (int, int, String) second = (await notesOf(db, M.planszowki))[1];
        expect(
          await updateNote(db, first, ' Wymyślona poprawka ', now: later),
          isTrue,
        );
        final List<(int, int, String)> notes = await notesOf(db, M.planszowki);
        expect(notes, [(first, 0, 'Wymyślona poprawka'), second]);
        expect(await updatedAt(db, M.planszowki), later);
        expect(await meetingRest(db, M.planszowki), rest);
        expect(await othersOf(db, M.planszowki), others);
      },
    );

    test('the text as stored — nothing written, updated_at stays', () async {
      final String before = await fingerprintOf(db);
      expect(
        await updateNote(
          db,
          first,
          'Wymyślona notatka: wygrała trzy razy.',
          now: later,
        ),
        isFalse,
      );
      // Spaces added at the ends only: trimmed, it is the stored text.
      expect(
        await updateNote(
          db,
          first,
          '  Wymyślona notatka: wygrała trzy razy.  ',
          now: later,
        ),
        isFalse,
      );
      expect(await fingerprintOf(db), before);
    });

    test('empty: refused, nothing written (deleting is deleteNote)', () async {
      final String before = await fingerprintOf(db);
      await expectLater(
        updateNote(db, first, '  ', now: later),
        throwsA(isA<NoteRejected>()),
      );
      expect(await fingerprintOf(db), before);
    });

    test('a note that is gone: refused', () async {
      await expectLater(
        updateNote(db, 999, 'Zmyślona', now: later),
        throwsA(isA<NoteRejected>()),
      );
    });

    for (final String step in ['note', 'meeting']) {
      test('interrupted after "$step": nothing written', () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          updateNote(
            db,
            first,
            'Zmyślona',
            now: later,
            afterStep: (s) async {
              if (s == step) throw StateError('przerwane');
            },
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
      });
    }
  });

  group('condition 4: a note deleted, with "Cofnij"', () {
    late List<int> ids;
    setUp(() async {
      // Five notes on one meeting: deletions at the start, in the middle and at the end.
      for (int i = 0; i < 3; i++) {
        await addNote(db, M.planszowki, 'Zmyślona $i', now: fixtureNow);
      }
      ids = [for (final n in await notesOf(db, M.planszowki)) n.$1];
      expect(ids, hasLength(5));
    });

    for (final int which in [0, 2, 4]) {
      test(
        'note ${which + 1} of 5: one goes, the rest close up, "Cofnij" gives the fingerprint of before',
        () async {
          final String before = await fingerprintOf(db);
          final String others = await othersOf(db, M.planszowki);
          final List<Map<String, Object?>> rest = await meetingRest(
            db,
            M.planszowki,
          );
          final NoteSnapshot taken = await deleteNote(
            db,
            ids[which],
            now: later,
          );
          final List<(int, int, String)> after = await notesOf(
            db,
            M.planszowki,
          );
          expect(
            [for (final n in after) n.$1],
            [
              for (final id in ids)
                if (id != ids[which]) id,
            ],
          );
          expect([for (final n in after) n.$2], [0, 1, 2, 3]);
          expect(await updatedAt(db, M.planszowki), later);
          expect(await meetingRest(db, M.planszowki), rest);
          expect(await othersOf(db, M.planszowki), others);

          await restoreNote(db, taken);
          expect(await fingerprintOf(db), before);
          expect([for (final n in await notesOf(db, M.planszowki)) n.$1], ids);
        },
      );
    }

    test(
      'the only note of a meeting: the meeting stays without notes',
      () async {
        final int only = (await notesOf(db, M.obiad)).single.$1;
        final String before = await fingerprintOf(db);
        final NoteSnapshot taken = await deleteNote(db, only, now: later);
        expect(await notesOf(db, M.obiad), isEmpty);
        expect(
          await rows(db, 'SELECT id FROM meetings WHERE id = ?', [M.obiad]),
          hasLength(1),
        );
        await restoreNote(db, taken);
        expect(await fingerprintOf(db), before);
      },
    );

    for (final String step in ['notes', 'meeting']) {
      test('interrupted after "$step": nothing deleted', () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          deleteNote(
            db,
            ids[1],
            now: later,
            afterStep: (s) async {
              if (s == step) throw StateError('przerwane');
            },
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
      });
    }

    test(
      '"Cofnij" interrupted half-way: still deleted, nothing else changed',
      () async {
        final NoteSnapshot taken = await deleteNote(db, ids[1], now: later);
        final String deleted = await fingerprintOf(db);
        await expectLater(
          restoreNote(
            db,
            taken,
            afterStep: (s) async {
              if (s == 'notes') throw StateError('przerwane');
            },
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), deleted);
      },
    );

    test('a note that is gone: refused, nothing written', () async {
      final String before = await fingerprintOf(db);
      await expectLater(
        deleteNote(db, 999, now: later),
        throwsA(isA<NoteRejected>()),
      );
      expect(await fingerprintOf(db), before);
    });

    test(
      '"Cofnij" when the id was taken meanwhile: fails, writes nothing',
      () async {
        final NoteSnapshot taken = await deleteNote(db, ids[1], now: later);
        await db.customStatement(
          'INSERT INTO notes (id, meeting_id, position, content) VALUES (${ids[1]}, ${M.obiad}, 1, \'Zmyślona\')',
        );
        final String before = await fingerprintOf(db);
        await expectLater(restoreNote(db, taken), throwsA(anything));
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      '"Cofnij" after another change of the meeting: the note back, the newer updated_at kept',
      () async {
        final NoteSnapshot taken = await deleteNote(db, ids[1], now: later);
        final DateTime newer = later.add(const Duration(minutes: 1));
        await addNote(db, M.planszowki, 'Zmyślona później', now: newer);
        await restoreNote(db, taken);
        final List<(int, int, String)> notes = await notesOf(db, M.planszowki);
        expect(notes[1].$1, ids[1]);
        expect([for (final n in notes) n.$2], [0, 1, 2, 3, 4, 5]);
        expect(notes.last.$3, 'Zmyślona później');
        expect(await updatedAt(db, M.planszowki), newer);
      },
    );
  });

  group(
    'condition 1: which meetings offer "Dopisz" (D4 = 7 days, today included)',
    () {
      MeetingSummary meeting(String day, {int notes = 0}) => MeetingSummary(
        id: 1,
        name: 'Zmyślone',
        day: day,
        personIds: const [],
        noteCount: notes,
      );

      test('today and the 6 days before, without a note', () {
        expect(needsNote(meeting('2026-12-17'), '2026-12-17'), isTrue);
        expect(needsNote(meeting('2026-12-16'), '2026-12-17'), isTrue);
        expect(needsNote(meeting('2026-12-11'), '2026-12-17'), isTrue);
      });

      test('not the 7th day back, not a planned meeting, not with a note', () {
        expect(needsNote(meeting('2026-12-10'), '2026-12-17'), isFalse);
        expect(needsNote(meeting('2026-12-18'), '2026-12-17'), isFalse);
        expect(needsNote(meeting('2027-04-17'), '2026-12-17'), isFalse);
        expect(
          needsNote(meeting('2026-12-16', notes: 1), '2026-12-17'),
          isFalse,
        );
      });

      test('across a month and a year', () {
        expect(needsNote(meeting('2026-12-27'), '2027-01-02'), isTrue);
        expect(needsNote(meeting('2026-12-26'), '2027-01-02'), isFalse);
        expect(needsNote(meeting('2027-02-23'), '2027-03-01'), isTrue);
        expect(needsNote(meeting('2027-02-22'), '2027-03-01'), isFalse);
      });

      test(
        'in the read list: the imported and this app\'s meetings alike',
        () async {
          final MeetingListData data = await readMeetingList(
            db,
            today: fixtureToday,
          );
          expect(
            [
              for (final m in data.meetings)
                if (needsNote(m, fixtureToday)) m.id,
            ],
            // 2026-12-14 twice without notes; the planned one and those with notes not.
            [M.kawa, M.spacer],
          );
        },
      );
    },
  );

  group('the meeting\'s details carry the notes with their ids', () {
    test('in their order', () async {
      final MeetingDetails d = (await readMeeting(db, M.planszowki))!;
      expect([for (final n in d.storedNotes) n.content], d.notes);
      expect(d.notes, [
        'Wymyślona notatka: wygrała trzy razy.',
        'Druga notatka 🎲 ż',
      ]);
      expect(
        [for (final n in d.storedNotes) n.id],
        [for (final n in await notesOf(db, M.planszowki)) n.$1],
      );
    });
  });

  group(
    'condition 6: the next import refuses after any change of a note (D4 = a)',
    () {
      late Directory dir;
      late FileImportMemory memory;
      late FriendsheetDatabase imported;
      late int meeting;
      late int note;
      setUp(() async {
        dir = await Directory.systemTemp.createTemp('friendsheet_import011_');
        memory = FileImportMemory(DataLocation.inDirectory(dir));
        imported = memoryDatabase();
        expect(
          (await importCopy(imported, fakeCopy(), memory: memory)).imported,
          isTrue,
        );
        final r = (await rows(
          imported,
          'SELECT id, meeting_id FROM notes ORDER BY id LIMIT 1',
        )).single;
        note = r['id']! as int;
        meeting = r['meeting_id']! as int;
      });
      tearDown(() async {
        await imported.close();
        await dir.delete(recursive: true);
      });

      Future<void> refuses() async {
        final String before = await fingerprintOf(imported);
        final ImportReport report = await importCopy(
          imported,
          fakeCopy(),
          memory: memory,
        );
        expect(report.imported, isFalse);
        expect(
          report.problems.map((p) => p.message),
          contains(changedHereMessage),
        );
        expect(await fingerprintOf(imported), before);
      }

      test('after an added note', () async {
        await addNote(imported, meeting, 'Zmyślona', now: later);
        await refuses();
      });

      test('after a corrected note', () async {
        await updateNote(imported, note, 'Zmyślona poprawka', now: later);
        await refuses();
      });

      test(
        'after a deleted note; after its "Cofnij" the import goes on',
        () async {
          final NoteSnapshot taken = await deleteNote(
            imported,
            note,
            now: later,
          );
          await refuses();
          await restoreNote(imported, taken);
          expect(
            (await importCopy(imported, fakeCopy(), memory: memory)).imported,
            isTrue,
          );
        },
      );
    },
  );
}
