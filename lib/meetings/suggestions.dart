import 'package:drift/drift.dart';

import '../data/database.dart';
import 'search.dart';

/// What the "Nowe spotkanie" screen suggests from, read once when it opens (vault 05_DESIGN/nowe-spotkanie.md).
class SuggestionData {
  const SuggestionData({
    required this.people,
    required this.pairs,
    required this.groups,
    required this.activities,
    this.otherActivityNames = const [],
  });

  static const SuggestionData empty = SuggestionData(
    people: [],
    pairs: [],
    groups: [],
    activities: [],
  );

  /// The names of the activities that cannot be chosen — only so a new activity does not repeat one (ISSUE-014,
  /// nowe-spotkanie.md #9); never suggested.
  final List<String> otherActivityNames;

  final List<PersonOption> people;
  final List<PairOption> pairs;
  final List<GroupOption> groups;

  /// Only the activities that can be chosen at a meeting (`is_selectable`), each with its parent's name.
  final List<ActivityOption> activities;
}

/// Reads the suggestions. "Seen" counts meetings up to [today] (`YYYY-MM-DD`): a planned meeting in the future does not
/// make anyone "recently seen". "Frequent" counts the 365 days up to [today].
Future<SuggestionData> readSuggestions(
  FriendsheetDatabase db, {
  required String today,
}) async {
  final String yearAgo = _daysBefore(today, 365);
  final List<PersonOption> people = await readPeople(db, today: today);

  final List<PairOption> pairs = [
    for (final QueryRow r
        in await db
            .customSelect(
              'SELECT p.id, p.person_a_id, p.person_b_id, '
              '(SELECT MAX(m.day) FROM meeting_persons a '
              'JOIN meeting_persons b ON b.meeting_id = a.meeting_id AND b.person_id = p.person_b_id '
              'JOIN meetings m ON m.id = a.meeting_id '
              'WHERE a.person_id = p.person_a_id AND m.day <= ?1) AS together '
              'FROM pairs p ORDER BY p.id',
              variables: [Variable<String>(today)],
            )
            .get())
      PairOption(
        id: r.read<int>('id'),
        personAId: r.read<int>('person_a_id'),
        personBId: r.read<int>('person_b_id'),
        lastTogetherDay: r.readNullable<String>('together'),
      ),
  ];

  final Map<int, List<int>> members = {};
  for (final QueryRow r
      in await db
          .customSelect(
            'SELECT group_id, person_id FROM group_members ORDER BY group_id, position',
          )
          .get()) {
    members
        .putIfAbsent(r.read<int>('group_id'), () => [])
        .add(r.read<int>('person_id'));
  }
  // The latest day at least two people of a group were at one meeting.
  final Map<int, String> groupDays = {};
  for (final QueryRow r
      in await db
          .customSelect(
            'SELECT g.group_id, MAX(day) AS day FROM ('
            'SELECT gm.group_id, m.day FROM group_members gm '
            'JOIN meeting_persons mp ON mp.person_id = gm.person_id '
            'JOIN meetings m ON m.id = mp.meeting_id '
            'WHERE m.day <= ?1 '
            'GROUP BY gm.group_id, mp.meeting_id HAVING COUNT(*) >= 2) g GROUP BY g.group_id',
            variables: [Variable<String>(today)],
          )
          .get()) {
    groupDays[r.read<int>('group_id')] = r.read<String>('day');
  }
  final List<GroupOption> groups = [
    for (final QueryRow r
        in await db
            .customSelect(
              'SELECT id, name, icon FROM friend_groups ORDER BY id',
            )
            .get())
      GroupOption(
        id: r.read<int>('id'),
        name: r.read<String>('name'),
        memberIds: members[r.read<int>('id')] ?? const [],
        lastSeenDay: groupDays[r.read<int>('id')],
        icon: r.readNullable<String>('icon'),
      ),
  ];

  final List<QueryRow> activityRows = await db
      .customSelect(
        'SELECT a.id, a.name, a.icon, a.parent_id, a.is_selectable, '
        '(SELECT COUNT(*) FROM meeting_activities ma JOIN meetings m ON m.id = ma.meeting_id '
        'WHERE ma.activity_id = a.id AND m.day > ?1 AND m.day <= ?2) AS recent '
        'FROM activities a ORDER BY a.id',
        variables: [Variable<String>(yearAgo), Variable<String>(today)],
      )
      .get();
  final Map<int, String> activityNames = {
    for (final r in activityRows) r.read<int>('id'): r.read<String>('name'),
  };
  final List<ActivityOption> activities = [
    for (final QueryRow r in activityRows)
      if (r.read<bool>('is_selectable'))
        ActivityOption(
          id: r.read<int>('id'),
          name: r.read<String>('name'),
          parentId: r.readNullable<int>('parent_id'),
          parentName: activityNames[r.readNullable<int>('parent_id')],
          icon: r.read<String>('icon'),
          recentCount: r.read<int>('recent'),
        ),
  ];

  return SuggestionData(
    people: people,
    pairs: pairs,
    groups: groups,
    activities: activities,
    otherActivityNames: [
      for (final QueryRow r in activityRows)
        if (!r.read<bool>('is_selectable')) r.read<String>('name'),
    ],
  );
}

/// Every person with their nicknames in order and the day of their latest meeting up to [today] — for the suggestions
/// of "Nowe spotkanie" and the people found on the list of meetings (ISSUE-010).
Future<List<PersonOption>> readPeople(
  FriendsheetDatabase db, {
  required String today,
}) async {
  final Map<int, List<String>> nicknames = {};
  for (final QueryRow r
      in await db
          .customSelect(
            'SELECT person_id, content FROM nicknames ORDER BY person_id, position',
          )
          .get()) {
    nicknames
        .putIfAbsent(r.read<int>('person_id'), () => [])
        .add(r.read<String>('content'));
  }
  return [
    for (final QueryRow r
        in await db
            .customSelect(
              'SELECT p.id, p.first_name, p.last_name, '
              '(SELECT MAX(m.day) FROM meeting_persons mp JOIN meetings m ON m.id = mp.meeting_id '
              'WHERE mp.person_id = p.id AND m.day <= ?1) AS last_seen '
              'FROM persons p ORDER BY p.id',
              variables: [Variable<String>(today)],
            )
            .get())
      PersonOption(
        id: r.read<int>('id'),
        firstName: r.read<String>('first_name'),
        lastName: r.readNullable<String>('last_name'),
        nicknames: nicknames[r.read<int>('id')] ?? const [],
        lastSeenDay: r.readNullable<String>('last_seen'),
      ),
  ];
}

String _daysBefore(String day, int days) {
  final List<int> p = day.split('-').map(int.parse).toList();
  final DateTime t = DateTime.utc(
    p[0],
    p[1],
    p[2],
  ).subtract(Duration(days: days));
  return '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}
