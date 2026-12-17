import 'package:drift/drift.dart';

import '../data/database.dart';

// Notes written later (ISSUE-011; vault 05_DESIGN/spotkanie.md #P6–#P16): added at the end of a meeting's notes,
// corrected, deleted with "Cofnij". Each is one transaction — the note, the order of the meeting's notes and the
// meeting's `updated_at` (the first version refreshed `updatedAt` whenever the notes were saved) — so an interruption
// leaves all of it or nothing. Only the notes of one meeting and that meeting's `updated_at` are touched.
//
// Order (data-model.md → Rules that are not tables): every `position` is 0, 1, 2… without gaps, and `notes` keeps
// `UNIQUE (meeting_id, position)`. A deletion moves the later notes up **one row at a time, lowest first**, and "Cofnij"
// moves them back **highest first** — a single `UPDATE … SET position = position ± 1` may visit the rows in any order
// and hit the unique key half-way.
//
// "Cofnij" — the pattern of deletion.dart (ISSUE-010, from Grobing's ADR-022): the deletion returns what it took, with
// the ids, and "Cofnij" puts it back through drift in one transaction. Afterwards the data fingerprint is the one from
// before the deletion: the same row, the same places, and the meeting's `updated_at` as it was.

/// A note of a meeting as its screen shows it — with the id a correction and a deletion go by.
class StoredNote {
  const StoredNote({required this.id, required this.content});

  final int id;
  final String content;
}

/// The note was not written: its text is empty, or its meeting or the note itself is gone. Nothing was written.
class NoteRejected implements Exception {
  const NoteRejected(this.reason);

  /// Why, for a log or a test — never shown with the note's text.
  final String reason;

  @override
  String toString() => 'NoteRejected: $reason';
}

/// What [deleteNote] took, to put back with "Cofnij".
class NoteSnapshot {
  const NoteSnapshot._({
    required this.note,
    required this.meetingUpdatedBefore,
    required this.meetingUpdatedByDeletion,
  });

  /// The row as it was, with its id and place.
  final Note note;

  /// The meeting's `updated_at` before the deletion — "Cofnij" puts it back.
  final DateTime meetingUpdatedBefore;

  /// The `updated_at` the deletion wrote. When the meeting has another one by the time of "Cofnij", something else
  /// changed it meanwhile, and that stays.
  final DateTime meetingUpdatedByDeletion;
}

/// Adds [text] as the last note of meeting [meetingId] and returns the new note's id. The text is trimmed at its ends;
/// empty — [NoteRejected] before anything is written. [now] is the moment of the change (tests); [afterStep] lets a
/// test fail the transaction half-way.
Future<int> addNote(
  FriendsheetDatabase db,
  int meetingId,
  String text, {
  DateTime? now,
  Future<void> Function(String step)? afterStep,
}) async {
  final String content = text.trim();
  if (content.isEmpty) throw const NoteRejected('pusta notatka');
  final DateTime at = (now ?? DateTime.now()).toUtc();
  return db.transaction(() async {
    await _meeting(db, meetingId);
    // After the last one: with places 0, 1, 2… (the rule) that is their number; a gap left by older data would make
    // the count collide with a taken place, the highest place plus one does not.
    final int position = await _nextPlace(db, meetingId);
    final int id = await db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            meetingId: meetingId,
            position: position,
            content: content,
          ),
        );
    await afterStep?.call('note');
    await _touch(db, meetingId, at);
    await afterStep?.call('meeting');
    return id;
  });
}

/// Writes [text] over note [noteId] and returns whether anything was written. The text as stored — nothing is written
/// and the meeting's `updated_at` stays (as a correction of a meeting without changes, nowe-spotkanie.md E-c). A
/// changed text is trimmed; empty — [NoteRejected], nothing written (deleting is [deleteNote]). The note keeps its id
/// and place.
Future<bool> updateNote(
  FriendsheetDatabase db,
  int noteId,
  String text, {
  DateTime? now,
  Future<void> Function(String step)? afterStep,
}) async {
  final DateTime at = (now ?? DateTime.now()).toUtc();
  return db.transaction(() async {
    final Note stored = await _note(db, noteId);
    if (text == stored.content) return false;
    final String content = text.trim();
    if (content.isEmpty) throw const NoteRejected('pusta notatka');
    if (content == stored.content) return false;
    await (db.update(db.notes)..where((n) => n.id.equals(noteId))).write(
      NotesCompanion(content: Value(content)),
    );
    await afterStep?.call('note');
    await _touch(db, stored.meetingId, at);
    await afterStep?.call('meeting');
    return true;
  });
}

/// Deletes note [noteId] in one transaction and returns what it took: the later notes of its meeting move up a place,
/// the meeting's `updated_at` is now. [NoteRejected] — having written nothing — when there is no such note.
Future<NoteSnapshot> deleteNote(
  FriendsheetDatabase db,
  int noteId, {
  DateTime? now,
  Future<void> Function(String step)? afterStep,
}) async {
  final DateTime at = (now ?? DateTime.now()).toUtc();
  return db.transaction(() async {
    final Note note = await _note(db, noteId);
    final Meeting meeting = await _meeting(db, note.meetingId);
    await (db.delete(db.notes)..where((n) => n.id.equals(noteId))).go();
    final List<Note> later =
        await (db.select(db.notes)
              ..where(
                (n) =>
                    n.meetingId.equals(note.meetingId) &
                    n.position.isBiggerThanValue(note.position),
              )
              ..orderBy([(n) => OrderingTerm.asc(n.position)]))
            .get();
    for (final Note n in later) {
      await (db.update(db.notes)..where((r) => r.id.equals(n.id))).write(
        NotesCompanion(position: Value(n.position - 1)),
      );
    }
    await afterStep?.call('notes');
    await _touch(db, note.meetingId, at);
    await afterStep?.call('meeting');
    return NoteSnapshot._(
      note: note,
      meetingUpdatedBefore: meeting.updatedAt,
      meetingUpdatedByDeletion: at,
    );
  });
}

/// "Cofnij": the note [snapshot] took comes back in its place with its id — the notes from that place on move down a
/// place first, highest first — and the meeting's `updated_at` goes back to what it was, unless something changed it
/// after the deletion. Fails — having written nothing — when the meeting is gone or the id was taken meanwhile.
Future<void> restoreNote(
  FriendsheetDatabase db,
  NoteSnapshot snapshot, {
  Future<void> Function(String step)? afterStep,
}) => db.transaction(() async {
  final Note note = snapshot.note;
  final Meeting meeting = await _meeting(db, note.meetingId);
  final List<Note> from =
      await (db.select(db.notes)
            ..where(
              (n) =>
                  n.meetingId.equals(note.meetingId) &
                  n.position.isBiggerOrEqualValue(note.position),
            )
            ..orderBy([(n) => OrderingTerm.desc(n.position)]))
          .get();
  for (final Note n in from) {
    await (db.update(db.notes)..where((r) => r.id.equals(n.id))).write(
      NotesCompanion(position: Value(n.position + 1)),
    );
  }
  await afterStep?.call('notes');
  // With fewer notes than before (one deleted meanwhile), the place is past the end: the note goes last, no gap.
  final int last = await _nextPlace(db, note.meetingId);
  await db
      .into(db.notes)
      .insert(
        note.copyWith(position: note.position > last ? last : note.position),
        mode: InsertMode.insertOrAbort,
      );
  if (meeting.updatedAt == snapshot.meetingUpdatedByDeletion) {
    await (db.update(
      db.meetings,
    )..where((m) => m.id.equals(note.meetingId))).write(
      MeetingsCompanion(updatedAt: Value(snapshot.meetingUpdatedBefore)),
    );
  }
});

Future<Meeting> _meeting(FriendsheetDatabase db, int id) async {
  final Meeting? m = await (db.select(
    db.meetings,
  )..where((r) => r.id.equals(id))).getSingleOrNull();
  if (m == null) throw const NoteRejected('nie ma spotkania');
  return m;
}

Future<Note> _note(FriendsheetDatabase db, int id) async {
  final Note? n = await (db.select(
    db.notes,
  )..where((r) => r.id.equals(id))).getSingleOrNull();
  if (n == null) throw const NoteRejected('nie ma notatki');
  return n;
}

/// The place after the meeting's last note; 0 without notes.
Future<int> _nextPlace(FriendsheetDatabase db, int meetingId) async {
  final Expression<int> highest = db.notes.position.max();
  final int? top =
      await (db.selectOnly(db.notes)
            ..addColumns([highest])
            ..where(db.notes.meetingId.equals(meetingId)))
          .map((r) => r.read(highest))
          .getSingle();
  return top == null ? 0 : top + 1;
}

/// A change of a note is a change of its meeting: `updated_at` = [at] (the first version's rule).
Future<void> _touch(FriendsheetDatabase db, int meetingId, DateTime at) =>
    (db.update(db.meetings)..where((m) => m.id.equals(meetingId))).write(
      MeetingsCompanion(updatedAt: Value(at)),
    );
