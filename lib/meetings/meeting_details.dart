import 'package:drift/drift.dart';

import '../data/database.dart';
import 'notes.dart';
import 'search.dart';

// One meeting as its screen shows it (ISSUE-010; vault 05_DESIGN/spotkanie.md) and as the edit mode of "Nowe
// spotkanie" starts from (nowe-spotkanie.md → Edit mode).

/// An activity stored at a meeting.
class StoredActivity {
  const StoredActivity({
    required this.id,
    required this.name,
    this.parentId,
    this.parentName,
    required this.selectable,
    this.icon,
  });

  final int id;
  final String name;
  final int? parentId;
  final String? parentName;

  /// The icon key (ISSUE-014, activity_keys.dart).
  final String? icon;

  /// Whether it can be chosen at a meeting (`is_selectable`) — the edit mode may keep one that cannot, never add it.
  final bool selectable;
}

/// A meeting with everything stored at it.
class MeetingDetails {
  const MeetingDetails({
    required this.id,
    required this.name,
    required this.day,
    required this.weight,
    required this.people,
    required this.activities,
    required this.storedNotes,
  });

  final int id;
  final String name;

  /// `YYYY-MM-DD` (ADR-002).
  final String day;
  final int weight;

  /// In the stored order.
  final List<PersonOption> people;

  /// In the stored order, parents included.
  final List<StoredActivity> activities;

  /// In the stored order, with their ids (a correction and a deletion go by them — ISSUE-011).
  final List<StoredNote> storedNotes;

  /// The notes' texts, in the stored order.
  List<String> get notes => [for (final StoredNote n in storedNotes) n.content];

  /// What the screen shows of [activities]: a parent stored together with its own child is hidden — the first version
  /// stored it with each child and showed only the leaves (spotkanie.md #P5; nowe-spotkanie.md E4).
  List<StoredActivity> get shownActivities => [
    for (final StoredActivity a in activities)
      if (!activities.any((c) => c.parentId == a.id)) a,
  ];
}

/// Reads meeting [id]; null when there is no such meeting (deleted meanwhile).
Future<MeetingDetails?> readMeeting(FriendsheetDatabase db, int id) async {
  final QueryRow? m = await db
      .customSelect(
        'SELECT id, name, day, weight FROM meetings WHERE id = ?1',
        variables: [Variable<int>(id)],
      )
      .getSingleOrNull();
  if (m == null) return null;
  final Map<int, List<String>> nicknames = {};
  for (final QueryRow r
      in await db
          .customSelect(
            'SELECT n.person_id, n.content FROM nicknames n '
            'JOIN meeting_persons mp ON mp.person_id = n.person_id AND mp.meeting_id = ?1 '
            'ORDER BY n.person_id, n.position',
            variables: [Variable<int>(id)],
          )
          .get()) {
    nicknames
        .putIfAbsent(r.read<int>('person_id'), () => [])
        .add(r.read<String>('content'));
  }
  return MeetingDetails(
    id: m.read<int>('id'),
    name: m.read<String>('name'),
    day: m.read<String>('day'),
    weight: m.read<int>('weight'),
    people: [
      for (final QueryRow r
          in await db
              .customSelect(
                'SELECT p.id, p.first_name, p.last_name FROM meeting_persons mp '
                'JOIN persons p ON p.id = mp.person_id WHERE mp.meeting_id = ?1 ORDER BY mp.position',
                variables: [Variable<int>(id)],
              )
              .get())
        PersonOption(
          id: r.read<int>('id'),
          firstName: r.read<String>('first_name'),
          lastName: r.readNullable<String>('last_name'),
          nicknames: nicknames[r.read<int>('id')] ?? const [],
        ),
    ],
    activities: [
      for (final QueryRow r
          in await db
              .customSelect(
                'SELECT a.id, a.name, a.icon, a.parent_id, a.is_selectable, p.name AS parent_name '
                'FROM meeting_activities ma JOIN activities a ON a.id = ma.activity_id '
                'LEFT JOIN activities p ON p.id = a.parent_id '
                'WHERE ma.meeting_id = ?1 ORDER BY ma.position',
                variables: [Variable<int>(id)],
              )
              .get())
        StoredActivity(
          id: r.read<int>('id'),
          name: r.read<String>('name'),
          parentId: r.readNullable<int>('parent_id'),
          parentName: r.readNullable<String>('parent_name'),
          selectable: r.read<bool>('is_selectable'),
          icon: r.read<String>('icon'),
        ),
    ],
    storedNotes: [
      for (final QueryRow r
          in await db
              .customSelect(
                'SELECT id, content FROM notes WHERE meeting_id = ?1 ORDER BY position',
                variables: [Variable<int>(id)],
              )
              .get())
        StoredNote(id: r.read<int>('id'), content: r.read<String>('content')),
    ],
  );
}
