import 'package:drift/drift.dart';

import '../activities/activity_tree.dart';
import '../data/database.dart';
import '../groups/group_list.dart';
import '../meetings/search.dart';
import '../meetings/suggestions.dart';
import '../persons/person_rules.dart';
import 'stats_rules.dart';

// What the statistics show (ISSUE-016; vault 05_DESIGN/statystyki.md), read once when the screen opens: the years with
// their meetings and the sums of weights by person and year and by activity and year — three GROUP BY queries — and the
// people, the activity tree and the groups through the readers that already exist. A year, the mode and the group
// filter are then worked out in memory (about 160 people × 21 years), so changing them never waits for the database.
// "Kto przy" reads its own sums when it opens (readWhoAt). Reads only: nothing here writes (a test keeps it so).

/// A year with meetings and how many.
class YearCount {
  const YearCount(this.year, this.meetings);

  final int year;
  final int meetings;
}

/// Everything the statistics' screen works from.
class StatsData {
  StatsData({
    required this.years,
    required this.personYears,
    required this.activityYears,
    required List<PersonOption> people,
    required List<ActivityNode> activities,
    required this.groups,
    required this.members,
  }) : everyone = people,
       people = {for (final PersonOption p in people) p.id: p},
       activities = {for (final ActivityNode a in activities) a.id: a};

  /// Newest first.
  final List<YearCount> years;

  /// person → year → sum of the weights of the meetings that year with the person.
  final Map<int, Map<int, int>> personYears;

  /// activity → year → sum of the weights of the meetings that year with the activity (a parent stored with its child
  /// counts its own links).
  final Map<int, Map<int, int>> activityYears;

  final Map<int, PersonOption> people;

  /// The same people as a list, for the twin rule (person_row.dart → twinNickname).
  final List<PersonOption> everyone;
  final Map<int, ActivityNode> activities;

  /// In the order of the list of groups (lista-grup.md).
  final List<GroupRow> groups;

  /// group → its people.
  final Map<int, Set<int>> members;

  bool get isEmpty => years.isEmpty;

  int meetingsIn(int year) => years
      .firstWhere((y) => y.year == year, orElse: () => YearCount(year, 0))
      .meetings;

  /// People at a meeting in [year].
  int peopleIn(int year) =>
      personYears.values.where((y) => (y[year] ?? 0) > 0).length;

  /// The people's places in the list order, worked out once: a ranking's sort compares each of them many times, and
  /// comparePeople folds both names every time (round 2 of qa — the first frame after a change of the year).
  late final Map<int, int> _personPlace = {
    for (final (int i, PersonOption p) in alphabetical(everyone).indexed)
      p.id: i,
  };

  /// The same for the activities, by [_compareActivityNames].
  late final Map<int, int> _activityPlace = {
    for (final (int i, int id)
        in (activities.keys.toList()..sort(_compareActivityNames)).indexed)
      id: i,
  };

  /// The people's list order (comparePeople); an id without a person after the others, by id.
  int comparePersons(int a, int b) {
    final int? pa = _personPlace[a], pb = _personPlace[b];
    if (pa == null || pb == null) {
      if (pa != null) return -1;
      if (pb != null) return 1;
      return a.compareTo(b);
    }
    return pa.compareTo(pb);
  }

  /// The Polish alphabet of the activities' names, then id.
  int compareActivities(int a, int b) {
    final int? pa = _activityPlace[a], pb = _activityPlace[b];
    return pa != null && pb != null
        ? pa.compareTo(pb)
        : _compareActivityNames(a, b);
  }

  int _compareActivityNames(int a, int b) {
    final String na = activities[a]?.name.trim() ?? '',
        nb = activities[b]?.name.trim() ?? '';
    final int byName = polishSortKey(na).compareTo(polishSortKey(nb));
    return byName != 0 ? byName : a.compareTo(b);
  }

  /// "Z kim" (#ST8): the people of [year], or up to its end when [cumulative]; only a group's people with [groupId].
  List<StatsEntry> interactions(
    int year, {
    required bool cumulative,
    int? groupId,
  }) => ranking(
    personYears,
    year,
    cumulative: cumulative,
    tie: comparePersons,
    only: groupId == null ? null : (members[groupId] ?? const <int>{}),
  );

  /// "Co" (#ST9, D4 = P-a): the families of [year] with their children under them.
  List<ActivityRanked> activityRows(int year) => activityFamilies(
    ranking(
      activityYears,
      year,
      cumulative: false,
      tie: compareActivities,
      previousBreaksTies: true,
    ),
    parentOf: {
      for (final ActivityNode a in activities.values) a.id: a.parentId,
    },
    topLevel: {
      for (final ActivityNode a in activities.values)
        if (a.parentId == null) a.id,
    },
    tie: compareActivities,
  );
}

/// Reads [StatsData]. [today] (`YYYY-MM-DD`) only feeds the people's reader.
Future<StatsData> readStats(
  FriendsheetDatabase db, {
  required String today,
}) async {
  final List<YearCount> years = [
    for (final QueryRow r
        in await db
            .customSelect(
              'SELECT CAST(substr(day, 1, 4) AS INTEGER) AS y, COUNT(*) AS n '
              'FROM meetings GROUP BY substr(day, 1, 4) ORDER BY y DESC',
            )
            .get())
      YearCount(r.read<int>('y'), r.read<int>('n')),
  ];
  final Map<int, Set<int>> members = {};
  for (final QueryRow r
      in await db
          .customSelect('SELECT group_id, person_id FROM group_members')
          .get()) {
    members
        .putIfAbsent(r.read<int>('group_id'), () => {})
        .add(r.read<int>('person_id'));
  }
  return StatsData(
    years: years,
    personYears: await _sums(db, 'meeting_persons', 'person_id'),
    activityYears: await _sums(db, 'meeting_activities', 'activity_id'),
    people: await readPeople(db, today: today),
    activities: await readActivityTree(db),
    groups: await readGroupList(db),
    members: members,
  );
}

/// id → year → sum of weights, from a link table of meetings ([table], its [column]); one query.
Future<Map<int, Map<int, int>>> _sums(
  FriendsheetDatabase db,
  String table,
  String column,
) async {
  final Map<int, Map<int, int>> out = {};
  for (final QueryRow r
      in await db
          .customSelect(
            'SELECT l.$column AS id, CAST(substr(m.day, 1, 4) AS INTEGER) AS y, SUM(m.weight) AS w '
            // Grouped by the expressions, not the aliases: SQLite would take "id" for meetings.id.
            'FROM $table l JOIN meetings m ON m.id = l.meeting_id GROUP BY l.$column, substr(m.day, 1, 4)',
          )
          .get()) {
    out.putIfAbsent(r.read<int>('id'), () => {})[r.read<int>('y')] = r
        .read<int>('w');
  }
  return out;
}

/// "Kto przy" (#ST11) of one activity: who was at its meetings, by year, and how many meetings it had each year.
class WhoAt {
  const WhoAt({required this.personYears, required this.meetingsByYear});

  final Map<int, Map<int, int>> personYears;
  final Map<int, int> meetingsByYear;

  /// The people at the activity's meetings in [year], from the highest sum — no comparison (the first version had
  /// none); only a group's people with [only].
  List<StatsEntry> rows(
    int year, {
    required int Function(int a, int b) tie,
    Set<int>? only,
  }) => [
    for (final StatsEntry e in ranking(
      personYears,
      year,
      cumulative: false,
      tie: tie,
      only: only,
    ))
      if (e.value > 0) StatsEntry(e.id, e.value),
  ];
}

/// Reads [WhoAt] for [activityId]; two queries.
Future<WhoAt> readWhoAt(FriendsheetDatabase db, int activityId) async {
  final Map<int, Map<int, int>> personYears = {};
  for (final QueryRow r
      in await db
          .customSelect(
            'SELECT mp.person_id AS id, CAST(substr(m.day, 1, 4) AS INTEGER) AS y, SUM(m.weight) AS w '
            'FROM meeting_activities ma '
            'JOIN meeting_persons mp ON mp.meeting_id = ma.meeting_id '
            'JOIN meetings m ON m.id = ma.meeting_id '
            'WHERE ma.activity_id = ?1 GROUP BY mp.person_id, substr(m.day, 1, 4)',
            variables: [Variable<int>(activityId)],
          )
          .get()) {
    personYears.putIfAbsent(r.read<int>('id'), () => {})[r.read<int>('y')] = r
        .read<int>('w');
  }
  return WhoAt(
    personYears: personYears,
    meetingsByYear: {
      for (final QueryRow r
          in await db
              .customSelect(
                'SELECT CAST(substr(m.day, 1, 4) AS INTEGER) AS y, COUNT(*) AS n '
                'FROM meeting_activities ma JOIN meetings m ON m.id = ma.meeting_id '
                'WHERE ma.activity_id = ?1 GROUP BY substr(m.day, 1, 4)',
                variables: [Variable<int>(activityId)],
              )
              .get())
        r.read<int>('y'): r.read<int>('n'),
    },
  );
}
