// The rules of the shared story (ISSUE-019; vault 05_DESIGN/wspolna-historia.md) — pure functions, without Flutter and
// without the database, so the PC gate (tool/story_check.dart) uses them too, and the read-only server later (ISSUE-028).
//
// From PROJECT_BRIEF §3c (what the prototype of 2026-12-14 taught): a pair's and a group's meetings are those with
// everyone chosen, unless "at least N of M" is picked; meetings that repeat fold into one entry.

import '../meetings/search.dart';
import '../topics/topic_rules.dart';

/// A meeting as the story shows it.
class StoryMeeting {
  const StoryMeeting({
    required this.id,
    required this.name,
    required this.day,
    required this.personIds,
    this.activityIds = const [],
    this.notes = const [],
  });

  final int id;
  final String name;

  /// `YYYY-MM-DD` (ADR-002).
  final String day;

  /// In the stored order.
  final List<int> personIds;

  /// What the screens show of the meeting's activities: without a parent stored together with its child (spotkanie.md
  /// #P5).
  final List<int> activityIds;

  /// The notes' texts, in the stored order.
  final List<String> notes;

  int get year => int.parse(day.substring(0, 4));

  /// How many of [people] were at it.
  int countOf(Set<int> people) => personIds.where(people.contains).length;
}

/// The meetings with at least [atLeast] of [people], in the order given. Nobody chosen — none.
List<StoryMeeting> storyMeetings(
  List<StoryMeeting> meetings,
  Set<int> people, {
  required int atLeast,
}) => people.isEmpty
    ? const []
    : [
        for (final StoryMeeting m in meetings)
          if (m.countOf(people) >= atLeast) m,
      ];

/// One choice of "at least N of M" and the meetings it gives.
class Attendance {
  const Attendance(this.atLeast, this.meetings);

  final int atLeast;
  final int meetings;

  @override
  bool operator ==(Object other) =>
      other is Attendance &&
      other.atLeast == atLeast &&
      other.meetings == meetings;

  @override
  int get hashCode => Object.hash(atLeast, meetings);

  @override
  String toString() => '≥$atLeast: $meetings';
}

/// The choices worth offering (#W9): everyone first — also with no meetings — then every smaller N that gives more
/// meetings than the one before it. "At least 29 of 47" with the same meetings as "at least 30" says nothing new.
List<Attendance> attendanceChoices(
  List<StoryMeeting> meetings,
  Set<int> people,
) {
  if (people.isEmpty) return const [];
  final List<int> exactly = List<int>.filled(people.length + 1, 0);
  for (final StoryMeeting m in meetings) {
    exactly[m.countOf(people)]++;
  }
  final List<Attendance> out = [];
  int sum = 0;
  for (int n = people.length; n >= 1; n--) {
    sum += exactly[n];
    if (out.isEmpty || sum > out.last.meetings) out.add(Attendance(n, sum));
  }
  return out;
}

/// The years of [meetings] with how many each has, newest first.
Map<int, int> storyYears(List<StoryMeeting> meetings) {
  final Map<int, int> counts = {};
  for (final StoryMeeting m in meetings) {
    counts[m.year] = (counts[m.year] ?? 0) + 1;
  }
  return {
    for (final int y in counts.keys.toList()..sort((a, b) => b.compareTo(a)))
      y: counts[y]!,
  };
}

/// The year the story opens on: this one when any of its meetings has at least two of the chosen (or the one chosen),
/// otherwise the newest such year before it, otherwise the nearest one ahead (a planned meeting only); null — never.
int? storyOpeningYear(
  List<StoryMeeting> meetings,
  Set<int> people, {
  required int thisYear,
}) {
  final Iterable<int> years = storyYears(
    storyMeetings(meetings, people, atLeast: people.length < 2 ? 1 : 2),
  ).keys;
  int? past, ahead;
  for (final int y in years) {
    if (y <= thisYear) {
      past ??= y;
    } else {
      ahead = y;
    }
  }
  return past ?? ahead;
}

final RegExp _spaces = RegExp(r'\s+');

/// A number at the end of a name with what joins it: " 12", " #3", " nr 4.", " (2)".
final RegExp _tailNumber = RegExp(
  r'(?:\s+(?:nr|cz|vol)\.?)?[\s#.,:;\-–(]*\d+[.)]?$',
);

/// What two names must share to be one entry: case, Polish letters and spaces aside, without the number at the end.
/// A name that is only a number, or a letter or two with one, keeps it.
String seriesKey(String name) {
  final String whole = foldPolish(name.trim()).replaceAll(_spaces, ' ');
  final String short = whole.replaceFirst(_tailNumber, '').trim();
  return short.length < 3 ? whole : short;
}

/// The name an entry of several meetings stands under: the newest one's, without the number at its end.
String seriesTitle(String name) {
  final String whole = name.trim().replaceAll(_spaces, ' ');
  final String short = whole
      .replaceFirst(RegExp(_tailNumber.pattern, caseSensitive: false), '')
      .trim();
  return short.length < 3 ? whole : short;
}

/// One entry of the story: a meeting, or several of one year with the same name, newest first.
class StoryEntry {
  const StoryEntry(this.meetings);

  final List<StoryMeeting> meetings;

  StoryMeeting get newest => meetings.first;
  StoryMeeting get oldest => meetings.last;
  bool get isSeries => meetings.length > 1;
  int get year => newest.year;

  /// The name on the screen.
  String get title =>
      isSeries && meetings.any((m) => m.name.trim() != newest.name.trim())
      ? seriesTitle(newest.name)
      : newest.name.trim();

  /// The activity whose disc stands at the entry: the one most of its meetings start with, a tie by the newest.
  int? get activityId {
    final Map<int, int> counts = {};
    for (final StoryMeeting m in meetings) {
      if (m.activityIds.isEmpty) continue;
      counts[m.activityIds.first] = (counts[m.activityIds.first] ?? 0) + 1;
    }
    int? best;
    counts.forEach((id, n) {
      if (best == null || n > counts[best]!) best = id;
    });
    return best;
  }
}

/// [meetings] (newest first) as entries: meetings of one year with the same [seriesKey] in one, at the place of the
/// newest. No meeting is lost or counted twice.
List<StoryEntry> foldStory(List<StoryMeeting> meetings) {
  final Map<(int, String), List<StoryMeeting>> series = {};
  for (final StoryMeeting m in meetings) {
    series.putIfAbsent((m.year, seriesKey(m.name)), () => []).add(m);
  }
  // Insertion order is the order of the newest of each.
  return [for (final List<StoryMeeting> s in series.values) StoryEntry(s)];
}

/// How many meetings each activity was at, the most frequent first, a tie by [tie]; at most [limit].
List<({int id, int meetings})> frequentIn(
  List<StoryMeeting> meetings, {
  required int Function(int a, int b) tie,
  int limit = 4,
}) {
  final Map<int, int> counts = {};
  for (final StoryMeeting m in meetings) {
    for (final int a in m.activityIds.toSet()) {
      counts[a] = (counts[a] ?? 0) + 1;
    }
  }
  final List<int> ids = counts.keys.toList()
    ..sort((a, b) {
      final int byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0 ? byCount : tie(a, b);
    });
  return [
    for (final int id in ids.take(limit)) (id: id, meetings: counts[id]!),
  ];
}

/// A topic of one person, as stored.
class StoryTopic {
  const StoryTopic({
    required this.personId,
    required this.content,
    required this.createdAt,
    this.label,
    this.archivedAt,
  });

  final int personId;
  final String content;
  final DateTime createdAt;

  /// "Kiedy wrócić" as stored ("July 2026").
  final String? label;
  final DateTime? archivedAt;
}

/// A topic of the story: once, with everyone chosen who has it (the two copies of a pair's topic — ADR-004).
class SharedTopic {
  const SharedTopic({
    required this.content,
    required this.personIds,
    required this.at,
    this.label,
  });

  final String content;
  final List<int> personIds;
  final String? label;

  /// When it was written down (open) or discussed.
  final DateTime at;
}

/// The topics of [people]: open ones, and those discussed in [year] (every year when null), each newest first. Topics
/// with the same text — [topicKey] — and the same state are one.
({List<SharedTopic> open, List<SharedTopic> discussed}) storyTopics(
  List<StoryTopic> topics,
  List<int> people, {
  int? year,
}) {
  List<SharedTopic> merged(Iterable<StoryTopic> from) {
    final Map<String, List<StoryTopic>> same = {};
    for (final StoryTopic t in from) {
      same.putIfAbsent(topicKey(t.content), () => []).add(t);
    }
    DateTime at(StoryTopic t) => t.archivedAt ?? t.createdAt;
    final List<SharedTopic> out = [
      for (final List<StoryTopic> copies in same.values)
        SharedTopic(
          content: copies.first.content.trim(),
          personIds: [
            for (final int p in people)
              if (copies.any((t) => t.personId == p)) p,
          ],
          label: copies.map((t) => t.label).nonNulls.firstOrNull,
          at: copies.map(at).reduce((a, b) => a.isAfter(b) ? a : b),
        ),
    ];
    // Stable for the same moment: the text decides.
    out.sort((a, b) {
      final int byTime = b.at.compareTo(a.at);
      return byTime != 0 ? byTime : a.content.compareTo(b.content);
    });
    return out;
  }

  final Set<int> chosen = people.toSet();
  final Iterable<StoryTopic> mine = topics.where(
    (t) => chosen.contains(t.personId),
  );
  return (
    open: merged(mine.where((t) => t.archivedAt == null)),
    discussed: merged(
      mine.where(
        (t) =>
            t.archivedAt != null &&
            (year == null || t.archivedAt!.toLocal().year == year),
      ),
    ),
  );
}
