import 'package:drift/drift.dart';

import '../data/database.dart';
import '../meetings/search.dart';
import '../meetings/suggestions.dart';
import 'person_rules.dart';

// The list of people (ISSUE-012; vault 05_DESIGN/lista-osob.md). About 160 people, read once — each with their
// nicknames, the number of their meetings and the latest one up to today — and searched in memory, as the meetings are
// (meeting_list.dart). No query per letter.

/// Everything the list of people shows, read at once.
class PersonListData {
  PersonListData({
    required Iterable<PersonOption> people,
    required this.meetingsOf,
    this.groupCount = 0,
  }) : people = alphabetical(people) {
    twins = twinsWithoutNickname(this.people);
    twinIds = {
      for (final List<PersonOption> group in twins)
        for (final PersonOption p in group) p.id,
    };
  }

  /// Every person in the list's order (LO-c).
  final List<PersonOption> people;

  /// How many groups the journal has — the row "Grupy" over the list (lista-osob.md #LO2a, ISSUE-013).
  final int groupCount;

  /// How many meetings each person was at (planned ones too).
  final Map<int, int> meetingsOf;

  /// People without a nickname who share their first and last name with another one without it (#LO3), by the name.
  late final List<List<PersonOption>> twins;

  /// The ids in [twins].
  late final Set<int> twinIds;
}

/// Reads the list. "ostatnio" counts meetings up to [today] (`YYYY-MM-DD`).
Future<PersonListData> readPersonList(
  FriendsheetDatabase db, {
  required String today,
}) async {
  final Map<int, int> meetingsOf = {
    for (final QueryRow r
        in await db
            .customSelect(
              'SELECT person_id, COUNT(*) AS n FROM meeting_persons GROUP BY person_id',
            )
            .get())
      r.read<int>('person_id'): r.read<int>('n'),
  };
  return PersonListData(
    people: await readPeople(db, today: today),
    meetingsOf: meetingsOf,
    groupCount:
        (await db
                .customSelect('SELECT COUNT(*) AS n FROM friend_groups')
                .getSingle())
            .read<int>('n'),
  );
}
