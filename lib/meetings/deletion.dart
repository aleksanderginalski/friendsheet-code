import 'dart:io';

import 'package:drift/drift.dart';

import '../data/database.dart';
import '../photos/photo_store.dart';

// Deleting a meeting with "Cofnij" (ISSUE-010, D3 = U1; vault 05_DESIGN/spotkanie.md #P7–#P8). Taken from Grobing's
// lib/data/deletion.dart (its ADR-022, mechanism H): the deletion is one transaction and returns what it took — the
// rows as they were, with their ids — and "Cofnij" puts them back, parents first, in one transaction, through drift
// (the screens and the background backup hear it). No bin, no `deleted_at`, no change of the schema. After "Cofnij"
// the data fingerprint is the one from before the deletion.
//
// The foreign keys have no cascade (data-model.md): the deletion takes the meeting's notes and its links to people,
// activities and photos itself, children before the parent. The people and activities stay. Since ISSUE-017 a photo
// left without any link goes too, in the same transaction (vault ADR-005); its file stays for the sweep
// (photo_store.dart), so "Cofnij" finds it — and refuses, having written nothing, when a sweep took it meanwhile.

/// What [deleteMeeting] took, to put back with "Cofnij".
class MeetingSnapshot {
  const MeetingSnapshot._({
    required this.meeting,
    required this.notes,
    required this.people,
    required this.activities,
    required this.media,
    required this.photos,
  });

  final Meeting meeting;
  final List<Note> notes;
  final List<MeetingPerson> people;
  final List<MeetingActivity> activities;
  final List<MeetingMediaLink> media;

  /// The `media` rows the deletion took — photos no other link pointed at (ISSUE-017).
  final List<MediaFile> photos;
}

/// There is no meeting with this id (deleted meanwhile); nothing was written.
class MeetingNotFound implements Exception {
  const MeetingNotFound();
}

/// Deletes meeting [id] with its notes, links and photos left without a link in one transaction and returns what it
/// took. Throws [MeetingNotFound] — having written nothing — when there is no such meeting. [afterStep] lets a test fail
/// the transaction half-way.
Future<MeetingSnapshot> deleteMeeting(
  FriendsheetDatabase db,
  int id, {
  Future<void> Function(String step)? afterStep,
}) => db.transaction(() async {
  final Meeting? meeting = await (db.select(
    db.meetings,
  )..where((m) => m.id.equals(id))).getSingleOrNull();
  if (meeting == null) throw const MeetingNotFound();
  final List<Note> notes = await (db.select(
    db.notes,
  )..where((n) => n.meetingId.equals(id))).get();
  final List<MeetingPerson> people = await (db.select(
    db.meetingPersons,
  )..where((l) => l.meetingId.equals(id))).get();
  final List<MeetingActivity> activities = await (db.select(
    db.meetingActivities,
  )..where((l) => l.meetingId.equals(id))).get();
  final List<MeetingMediaLink> media = await (db.select(
    db.meetingMedia,
  )..where((l) => l.meetingId.equals(id))).get();
  await (db.delete(db.notes)..where((n) => n.meetingId.equals(id))).go();
  await (db.delete(
    db.meetingPersons,
  )..where((l) => l.meetingId.equals(id))).go();
  await afterStep?.call('links');
  await (db.delete(
    db.meetingActivities,
  )..where((l) => l.meetingId.equals(id))).go();
  await (db.delete(db.meetingMedia)..where((l) => l.meetingId.equals(id))).go();
  final List<MediaFile> photos = await takeUnlinkedMedia(
    db,
    media.map((l) => l.mediaId),
  );
  await afterStep?.call('photos');
  await (db.delete(db.meetings)..where((m) => m.id.equals(id))).go();
  await afterStep?.call('meeting');
  return MeetingSnapshot._(
    meeting: meeting,
    notes: notes,
    people: people,
    activities: activities,
    media: media,
    photos: photos,
  );
});

/// "Cofnij": what [snapshot] took comes back in one transaction — the same rows with the same ids, the meeting and the
/// photos before what points at them. With [mediaDir], first checks that every photo's file is still there and throws
/// [PhotoFileMissing] when not. Fails — having written nothing — when a row is in the way (the same id taken meanwhile).
Future<void> restoreMeeting(
  FriendsheetDatabase db,
  MeetingSnapshot snapshot, {
  Directory? mediaDir,
}) async {
  if (mediaDir != null) requireMediaFiles(mediaDir, snapshot.photos);
  await db.transaction(() async {
    await db
        .into(db.meetings)
        .insert(snapshot.meeting, mode: InsertMode.insertOrAbort);
    for (final MediaFile m in snapshot.photos) {
      await db.into(db.media).insert(m, mode: InsertMode.insertOrAbort);
    }
    for (final Note n in snapshot.notes) {
      await db.into(db.notes).insert(n, mode: InsertMode.insertOrAbort);
    }
    for (final MeetingPerson l in snapshot.people) {
      await db
          .into(db.meetingPersons)
          .insert(l, mode: InsertMode.insertOrAbort);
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
}
