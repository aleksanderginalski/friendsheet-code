import 'package:drift/drift.dart';

import '../data/database.dart';
import 'meeting_rules.dart';
import 'search.dart';
import 'suggestions.dart';

// The list of meetings (ISSUE-010; vault 05_DESIGN/lista-spotkan.md). The journal holds about a thousand meetings, so
// the list is read once — each meeting with its people in order and its number of notes — and searched in memory,
// never a query per letter (as the people of "Nowe spotkanie", ISSUE-009).
//
// From the first version (its meetings_list_provider.dart): the newest first, grouped by month; the search matched a
// fragment of the meeting's name, case aside, from 3 letters. New here: by name and by person (the task's "gotowe,
// gdy"), Polish letters folded, every word anywhere in the name, from the first letter (lista-spotkan.md L-e).

/// One row of the list.
class MeetingSummary {
  const MeetingSummary({
    required this.id,
    required this.name,
    required this.day,
    required this.personIds,
    required this.noteCount,
  });

  final int id;
  final String name;

  /// `YYYY-MM-DD` (ADR-002).
  final String day;

  /// In the order they were stored.
  final List<int> personIds;
  final int noteCount;

  /// `YYYY-MM` — the month header the row stands under.
  String get month => day.substring(0, 7);
}

/// How many days a meeting without a note offers "Dopisz" on the start screen, today included (ISSUE-011, D4 = 7 —
/// the author at stop #1, 2026-12-17).
const int noteNudgeDays = 7;

/// Whether [meeting] offers "Dopisz" on [today] (`YYYY-MM-DD`, lista-spotkan.md #6a, L-g): it has no note, and its day
/// is from today − 6 to today. A planned meeting has not happened yet; an older one is written to from its screen —
/// there is no list of the overdue.
bool needsNote(MeetingSummary meeting, String today) {
  if (meeting.noteCount > 0) return false;
  final DateTime t = DateTime.utc(
    int.parse(today.substring(0, 4)),
    int.parse(today.substring(5, 7)),
    int.parse(today.substring(8, 10)),
  );
  final String from = calendarDay(
    t.subtract(const Duration(days: noteNudgeDays - 1)),
  );
  // `YYYY-MM-DD` compares as text in calendar order.
  return meeting.day.compareTo(from) >= 0 && meeting.day.compareTo(today) <= 0;
}

/// Everything the list shows, read at once.
class MeetingListData {
  MeetingListData({
    required this.meetings,
    required this.people,
    required this.meetingsOf,
  }) : _byId = {for (final PersonOption p in people) p.id: p},
       labels = {
         for (final PersonOption p in people) p.id: shortName(p, people),
       };

  /// The newest day first; on one day the latest entered first (lista-spotkan.md → Search rules 4). A planned meeting
  /// stands at the top.
  final List<MeetingSummary> meetings;

  /// Every person — for the labels in the rows and the people found by the search.
  final List<PersonOption> people;

  /// How many meetings each person was at.
  final Map<int, int> meetingsOf;

  /// Each person's label in the rows ([shortName]) — worked out once: done per row while scrolling, it compared every
  /// person with the whole journal and cost the scroll its frames (ISSUE-010, step 0).
  final Map<int, String> labels;

  final Map<int, PersonOption> _byId;

  PersonOption? person(int id) => _byId[id];
}

/// Reads the list. "Seen" in a person's hint counts meetings up to [today] (`YYYY-MM-DD`).
Future<MeetingListData> readMeetingList(
  FriendsheetDatabase db, {
  required String today,
}) async {
  final Map<int, List<int>> peopleOf = {};
  final Map<int, int> meetingsOf = {};
  for (final QueryRow r
      in await db
          .customSelect(
            'SELECT meeting_id, person_id FROM meeting_persons ORDER BY meeting_id, position',
          )
          .get()) {
    final int person = r.read<int>('person_id');
    peopleOf.putIfAbsent(r.read<int>('meeting_id'), () => []).add(person);
    meetingsOf[person] = (meetingsOf[person] ?? 0) + 1;
  }
  final List<MeetingSummary> meetings = [
    for (final QueryRow r
        in await db
            .customSelect(
              'SELECT m.id, m.name, m.day, '
              '(SELECT COUNT(*) FROM notes n WHERE n.meeting_id = m.id) AS notes '
              'FROM meetings m ORDER BY m.day DESC, m.created_at DESC, m.id DESC',
            )
            .get())
      MeetingSummary(
        id: r.read<int>('id'),
        name: r.read<String>('name'),
        day: r.read<String>('day'),
        personIds: peopleOf[r.read<int>('id')] ?? const [],
        noteCount: r.read<int>('notes'),
      ),
  ];
  final List<PersonOption> people = await readPeople(db, today: today);
  return MeetingListData(
    meetings: meetings,
    people: people,
    meetingsOf: meetingsOf,
  );
}

/// The meetings matching [query] by name — every folded word anywhere in the folded name — and, with [personId], only
/// that person's. In the list's order.
List<MeetingSummary> filterMeetings(
  List<MeetingSummary> meetings,
  String query, {
  int? personId,
}) {
  final List<String> words = foldedWords(query);
  return [
    for (final MeetingSummary m in meetings)
      if ((personId == null || m.personIds.contains(personId)) &&
          (words.isEmpty || _nameHas(m.name, words)))
        m,
  ];
}

bool _nameHas(String name, List<String> words) {
  final String folded = foldPolish(name);
  return words.every(folded.contains);
}

/// The people found by [query] (lista-spotkan.md #3): the rules of "Nowe spotkanie" (search.dart → [searchPersons]),
/// only those with meetings, at most [limit].
List<PersonMatch> searchPeopleWithMeetings(
  MeetingListData data,
  String query, {
  int limit = 3,
}) => searchPersons(
  [
    for (final PersonOption p in data.people)
      if ((data.meetingsOf[p.id] ?? 0) > 0) p,
  ],
  query,
  const {},
  limit: limit,
);
