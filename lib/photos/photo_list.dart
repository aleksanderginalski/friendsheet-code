import 'package:drift/drift.dart';

import '../data/database.dart';

// What the screens show of photos (ISSUE-017, 05_DESIGN/zdjecia.md): a meeting's and a person's photos in their order,
// and — on the person's screen (D2 = Z-b) — the photos of the meetings the person was at. Read only.

/// One photo in a list: its `media` id and its file relative to the media directory.
class PhotoItem {
  const PhotoItem({required this.mediaId, required this.relativePath});

  final int mediaId;
  final String relativePath;

  @override
  bool operator ==(Object other) =>
      other is PhotoItem &&
      other.mediaId == mediaId &&
      other.relativePath == relativePath;

  @override
  int get hashCode => Object.hash(mediaId, relativePath);
}

/// A photo of a meeting, shown at a person (Z-b): with the meeting it belongs to.
class MeetingPhotoItem extends PhotoItem {
  const MeetingPhotoItem({
    required super.mediaId,
    required super.relativePath,
    required this.meetingId,
    required this.meetingName,
    required this.day,
  });

  final int meetingId;
  final String meetingName;

  /// `YYYY-MM-DD`.
  final String day;
}

/// The photos of meeting [meetingId], in their order.
Future<List<PhotoItem>> readMeetingPhotos(
  FriendsheetDatabase db,
  int meetingId,
) async {
  final List<QueryRow> rows = await db
      .customSelect(
        'SELECT m.id, m.relative_path FROM meeting_media l JOIN media m ON m.id = l.media_id '
        'WHERE l.meeting_id = ? ORDER BY l.position, l.media_id',
        variables: [Variable.withInt(meetingId)],
        readsFrom: {db.meetingMedia, db.media},
      )
      .get();
  return [for (final QueryRow r in rows) _item(r)];
}

/// The photos added to person [personId], in their order.
Future<List<PhotoItem>> readPersonPhotos(
  FriendsheetDatabase db,
  int personId,
) async {
  final List<QueryRow> rows = await db
      .customSelect(
        'SELECT m.id, m.relative_path FROM person_media l JOIN media m ON m.id = l.media_id '
        'WHERE l.person_id = ? ORDER BY l.position, l.media_id',
        variables: [Variable.withInt(personId)],
        readsFrom: {db.personMedia, db.media},
      )
      .get();
  return [for (final QueryRow r in rows) _item(r)];
}

/// The photos of the meetings person [personId] was at, newest meeting first (by day, then the newer entry), and in
/// each meeting in its order (05_DESIGN/osoba.md #R20, Z-b).
Future<List<MeetingPhotoItem>> readPersonMeetingPhotos(
  FriendsheetDatabase db,
  int personId,
) async {
  final List<QueryRow> rows = await db
      .customSelect(
        'SELECT m.id, m.relative_path, mt.id AS meeting_id, mt.name, mt.day '
        'FROM meeting_persons p '
        'JOIN meetings mt ON mt.id = p.meeting_id '
        'JOIN meeting_media l ON l.meeting_id = mt.id '
        'JOIN media m ON m.id = l.media_id '
        'WHERE p.person_id = ? '
        'ORDER BY mt.day DESC, mt.id DESC, l.position, l.media_id',
        variables: [Variable.withInt(personId)],
        readsFrom: {db.meetingPersons, db.meetings, db.meetingMedia, db.media},
      )
      .get();
  return [
    for (final QueryRow r in rows)
      MeetingPhotoItem(
        mediaId: r.read<int>('id'),
        relativePath: r.read<String>('relative_path'),
        meetingId: r.read<int>('meeting_id'),
        meetingName: r.read<String>('name'),
        day: r.read<String>('day'),
      ),
  ];
}

PhotoItem _item(QueryRow r) => PhotoItem(
  mediaId: r.read<int>('id'),
  relativePath: r.read<String>('relative_path'),
);
