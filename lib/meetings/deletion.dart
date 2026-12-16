import 'package:drift/drift.dart';

import '../data/database.dart';

// Deleting a meeting with "Cofnij" (ISSUE-010, D3 = U1; vault 05_DESIGN/spotkanie.md #P7–#P8). Taken from Grobing's
// lib/data/deletion.dart (its ADR-022, mechanism H): the deletion is one transaction and returns what it took — the
// rows as they were, with their ids — and "Cofnij" puts them back, parents first, in one transaction, through drift
// (the screens and the background backup hear it). No bin, no `deleted_at`, no change of the schema. After "Cofnij"
// the data fingerprint is the one from before the deletion.
//
// The foreign keys have no cascade (data-model.md): the deletion takes the meeting's notes and its links to people,
// activities and photos itself, children before the parent. The people, activities and photos stay. A photo file is
// never touched here (photos come with ISSUE-017).

/// What [deleteMeeting] took, to put back with "Cofnij".
class MeetingSnapshot {
  const MeetingSnapshot._({
    required this.meeting,
    required this.notes,
    required this.people,
    required this.activities,
    required this.media,
  });

  final Meeting meeting;
  final List<Note> notes;
  final List<MeetingPerson> people;
  final List<MeetingActivity> activities;
  final List<MeetingMediaLink> media;
}

/// There is no meeting with this id (deleted meanwhile); nothing was written.
class MeetingNotFound implements Exception {
  const MeetingNotFound();
}

/// Deletes meeting [id] with its notes and links in one transaction and returns what it took. Throws
/// [MeetingNotFound] — having written nothing — when there is no such meeting. [afterStep] lets a test fail the
/// transaction half-way.
Future<MeetingSnapshot> deleteMeeting(
  FriendsheetDatabase db,
  int id, {
  Future<void> Function(String step)? afterStep,
}) => db.transaction(() async {
  final Meeting? meeting = await (db.select(
    db.meetings,
  )..where((m) => m.id.equals(id))).getSingleOrNull();
  if (meeting == null) throw const MeetingNotFound();
  final MeetingSnapshot taken = MeetingSnapshot._(
    meeting: meeting,
    notes: await (db.select(
      db.notes,
    )..where((n) => n.meetingId.equals(id))).get(),
    people: await (db.select(
      db.meetingPersons,
    )..where((l) => l.meetingId.equals(id))).get(),
    activities: await (db.select(
      db.meetingActivities,
    )..where((l) => l.meetingId.equals(id))).get(),
    media: await (db.select(
      db.meetingMedia,
    )..where((l) => l.meetingId.equals(id))).get(),
  );
  await (db.delete(db.notes)..where((n) => n.meetingId.equals(id))).go();
  await (db.delete(
    db.meetingPersons,
  )..where((l) => l.meetingId.equals(id))).go();
  await afterStep?.call('links');
  await (db.delete(
    db.meetingActivities,
  )..where((l) => l.meetingId.equals(id))).go();
  await (db.delete(db.meetingMedia)..where((l) => l.meetingId.equals(id))).go();
  await (db.delete(db.meetings)..where((m) => m.id.equals(id))).go();
  await afterStep?.call('meeting');
  return taken;
});

/// "Cofnij": what [snapshot] took comes back in one transaction — the same rows with the same ids, the meeting before
/// what points at it. Fails — having written nothing — when a row is in the way (the same id taken meanwhile).
Future<void> restoreMeeting(
  FriendsheetDatabase db,
  MeetingSnapshot snapshot,
) => db.transaction(() async {
  await db
      .into(db.meetings)
      .insert(snapshot.meeting, mode: InsertMode.insertOrAbort);
  for (final Note n in snapshot.notes) {
    await db.into(db.notes).insert(n, mode: InsertMode.insertOrAbort);
  }
  for (final MeetingPerson l in snapshot.people) {
    await db.into(db.meetingPersons).insert(l, mode: InsertMode.insertOrAbort);
  }
  for (final MeetingActivity l in snapshot.activities) {
    await db
        .into(db.meetingActivities)
        .insert(l, mode: InsertMode.insertOrAbort);
  }
  for (final MeetingMediaLink l in snapshot.media) {
    await db.into(db.meetingMedia).insert(l, mode: InsertMode.insertOrAbort);
  }
});
