import 'package:drift/drift.dart';

import '../activities/activity_tree.dart';
import '../data/database.dart';
import '../meetings/search.dart';
import '../meetings/suggestions.dart';
import '../persons/person_rules.dart';
import '../photos/photo_list.dart';
import 'story_rules.dart';

// What the shared story works from (ISSUE-019; vault 05_DESIGN/wspolna-historia.md), read once when the screen opens:
// every meeting with its people, activities, notes and photos, the topics, and who there is to choose. The people, the
// year and "at least N of M" are then worked out in memory (about a thousand meetings), so changing them never waits
// for the database. Reads only.

/// Everything the story's screen shows.
class StoryData {
  StoryData({
    required this.meetings,
    required this.photos,
    required this.topics,
    required this.suggestions,
    required List<ActivityNode> activities,
  }) : people = {for (final PersonOption p in suggestions.people) p.id: p},
       activities = {for (final ActivityNode a in activities) a.id: a};

  /// The newest day first; on one day the latest entered first (as the list of meetings).
  final List<StoryMeeting> meetings;

  /// meeting → its photos in their order; a meeting without any is absent.
  final Map<int, List<PhotoItem>> photos;

  final List<StoryTopic> topics;

  /// The people, pairs and groups to choose from — the readers of "Nowe spotkanie".
  final SuggestionData suggestions;

  final Map<int, PersonOption> people;
  final Map<int, ActivityNode> activities;

  List<PersonOption> get everyone => suggestions.people;

  /// Each person's label in the rows, worked out once per person ([shortName] compares with everyone).
  final Map<int, String> _labels = {};

  String label(int personId) => _labels.putIfAbsent(personId, () {
    final PersonOption? p = people[personId];
    return p == null ? '?' : shortName(p, everyone);
  });

  /// The Polish alphabet of the activities' names, then id.
  int compareActivities(int a, int b) {
    final int byName = polishSortKey(
      activities[a]?.name.trim() ?? '',
    ).compareTo(polishSortKey(activities[b]?.name.trim() ?? ''));
    return byName != 0 ? byName : a.compareTo(b);
  }

  /// The group whose people are exactly [chosen], or null (#W2: its name stands in the header).
  GroupOption? groupOf(Set<int> chosen) {
    if (chosen.isEmpty) return null;
    for (final GroupOption g in suggestions.groups) {
      if (g.memberIds.length == chosen.length &&
          g.memberIds.every(chosen.contains)) {
        return g;
      }
    }
    return null;
  }

  /// The photos of [entry]'s meetings, newest meeting first, each with its meeting.
  List<MeetingPhotoItem> photosOf(StoryEntry entry) => [
    for (final StoryMeeting m in entry.meetings)
      for (final PhotoItem photo in photos[m.id] ?? const <PhotoItem>[])
        MeetingPhotoItem(
          mediaId: photo.mediaId,
          relativePath: photo.relativePath,
          meetingId: m.id,
          meetingName: m.name,
          day: m.day,
        ),
  ];
}

/// Reads [StoryData]. "Seen" in the choice of people counts meetings up to [today] (`YYYY-MM-DD`).
Future<StoryData> readStory(
  FriendsheetDatabase db, {
  required String today,
}) async {
  Future<Map<int, List<T>>> byMeeting<T>(
    String sql,
    T Function(QueryRow row) read,
  ) async {
    final Map<int, List<T>> out = {};
    for (final QueryRow r in await db.customSelect(sql).get()) {
      out.putIfAbsent(r.read<int>('meeting_id'), () => []).add(read(r));
    }
    return out;
  }

  final Map<int, List<int>> people = await byMeeting(
    'SELECT meeting_id, person_id FROM meeting_persons ORDER BY meeting_id, position',
    (r) => r.read<int>('person_id'),
  );
  final Map<int, List<int>> activities = await byMeeting(
    // A parent stored together with its own child is not shown (spotkanie.md #P5).
    'SELECT ma.meeting_id, ma.activity_id FROM meeting_activities ma '
    'WHERE NOT EXISTS (SELECT 1 FROM meeting_activities mc JOIN activities c ON c.id = mc.activity_id '
    'WHERE mc.meeting_id = ma.meeting_id AND c.parent_id = ma.activity_id) '
    'ORDER BY ma.meeting_id, ma.position',
    (r) => r.read<int>('activity_id'),
  );
  final Map<int, List<String>> notes = await byMeeting(
    'SELECT meeting_id, content FROM notes ORDER BY meeting_id, position',
    (r) => r.read<String>('content'),
  );
  final Map<int, List<PhotoItem>> photos = await byMeeting(
    'SELECT l.meeting_id, m.id, m.relative_path FROM meeting_media l JOIN media m ON m.id = l.media_id '
    'ORDER BY l.meeting_id, l.position, l.media_id',
    (r) => PhotoItem(
      mediaId: r.read<int>('id'),
      relativePath: r.read<String>('relative_path'),
    ),
  );
  return StoryData(
    meetings: [
      for (final QueryRow r
          in await db
              .customSelect(
                'SELECT id, name, day FROM meetings ORDER BY day DESC, created_at DESC, id DESC',
              )
              .get())
        StoryMeeting(
          id: r.read<int>('id'),
          name: r.read<String>('name'),
          day: r.read<String>('day'),
          personIds: people[r.read<int>('id')] ?? const [],
          activityIds: activities[r.read<int>('id')] ?? const [],
          notes: notes[r.read<int>('id')] ?? const [],
        ),
    ],
    photos: photos,
    topics: [
      for (final TypedResult r in await db.select(db.topics).join([
        innerJoin(
          db.topicPersons,
          db.topicPersons.topicId.equalsExp(db.topics.id),
        ),
      ]).get())
        StoryTopic(
          personId: r.readTable(db.topicPersons).personId,
          content: r.readTable(db.topics).content,
          createdAt: r.readTable(db.topics).createdAt,
          label: r.readTable(db.topics).contextLabel,
          archivedAt: r.readTable(db.topics).archivedAt,
        ),
    ],
    suggestions: await readSuggestions(db, today: today),
    activities: await readActivityTree(db),
  );
}
