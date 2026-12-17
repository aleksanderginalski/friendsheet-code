import 'package:drift/drift.dart';

import '../data/database.dart';
import '../meetings/search.dart';
import 'person_rules.dart';

// One person (ISSUE-012; vault 05_DESIGN/osoba.md): who they are, how much the journal holds of them, their birthday,
// nicknames, pair and groups (D4 = G1: shown, not changed — ISSUE-013 changes them).

/// A group the person is in, as their screen lists it (osoba.md R8).
class PersonGroup {
  const PersonGroup({
    required this.id,
    required this.name,
    required this.members,
  });

  final int id;
  final String name;
  final int members;
}

/// Where else the person is written down. Only a person written down nowhere may be deleted (D1 = b, osoba.md → Open).
class PersonLinks {
  const PersonLinks({
    required this.meetings,
    required this.groups,
    required this.pair,
    required this.topics,
    required this.photos,
  });

  final int meetings;
  final int groups;
  final bool pair;
  final int topics;
  final int photos;

  bool get none =>
      meetings == 0 && groups == 0 && !pair && topics == 0 && photos == 0;
}

/// Everything the person's screen shows.
class PersonDetails {
  const PersonDetails({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.nicknames,
    required this.birthMonth,
    required this.birthDay,
    required this.firstDay,
    required this.lastSeenDay,
    required this.partner,
    required this.groups,
    required this.twins,
    required this.links,
    this.sameNameCount = 0,
  });

  /// How many others have the same first and last name, with a nickname or without — deleting the last nickname warns
  /// then (osoba.md #R13).
  final int sameNameCount;

  final int id;
  final String firstName;
  final String? lastName;

  /// In their order; the first is the one the tiles show (shortName).
  final List<String> nicknames;
  final int? birthMonth;
  final int? birthDay;

  /// `YYYY-MM-DD` of the first meeting with the person (a planned one too); null without meetings.
  final String? firstDay;

  /// `YYYY-MM-DD` of the latest meeting up to today; null when never seen (or only planned).
  final String? lastSeenDay;

  /// The other person of their pair.
  final PersonOption? partner;
  final List<PersonGroup> groups;

  /// Others with the same first and last name, without a nickname — only when this person has none either (osoba.md
  /// R3). In the list's order.
  final List<PersonOption> twins;
  final PersonLinks links;

  int get meetingCount => links.meetings;

  bool get hasBirthday => birthMonth != null && birthDay != null;

  String get fullName {
    final String? last = lastName;
    return last == null || last.isEmpty ? firstName : '$firstName $last';
  }

  PersonOption get asOption => PersonOption(
    id: id,
    firstName: firstName,
    lastName: lastName,
    nicknames: nicknames,
    lastSeenDay: lastSeenDay,
  );
}

/// Reads person [id]; null when there is none (deleted meanwhile). "ostatnio" counts up to [today] (`YYYY-MM-DD`).
Future<PersonDetails?> readPerson(
  FriendsheetDatabase db,
  int id, {
  required String today,
}) async {
  final Person? person = await (db.select(
    db.persons,
  )..where((p) => p.id.equals(id))).getSingleOrNull();
  if (person == null) return null;
  final List<String> nicknames = [
    for (final Nickname n
        in await (db.select(db.nicknames)
              ..where((n) => n.personId.equals(id))
              ..orderBy([(n) => OrderingTerm.asc(n.position)]))
            .get())
      n.content,
  ];
  final QueryRow meetings = await db
      .customSelect(
        'SELECT COUNT(*) AS n, MIN(m.day) AS first_day, '
        'MAX(CASE WHEN m.day <= ?2 THEN m.day END) AS last_seen '
        'FROM meeting_persons mp JOIN meetings m ON m.id = mp.meeting_id WHERE mp.person_id = ?1',
        variables: [Variable<int>(id), Variable<String>(today)],
      )
      .getSingle();

  PersonOption? partner;
  final Pair? pair =
      await (db.select(db.pairs)
            ..where((p) => p.personAId.equals(id) | p.personBId.equals(id)))
          .getSingleOrNull();
  if (pair != null) {
    final int other = pair.personAId == id ? pair.personBId : pair.personAId;
    final Person? o = await (db.select(
      db.persons,
    )..where((p) => p.id.equals(other))).getSingleOrNull();
    if (o != null) {
      partner = PersonOption(
        id: o.id,
        firstName: o.firstName,
        lastName: o.lastName,
      );
    }
  }

  final List<PersonGroup> groups = [
    for (final QueryRow r
        in await db
            .customSelect(
              'SELECT g.id, g.name, (SELECT COUNT(*) FROM group_members x WHERE x.group_id = g.id) AS members '
              'FROM friend_groups g JOIN group_members gm ON gm.group_id = g.id WHERE gm.person_id = ?1',
              variables: [Variable<int>(id)],
            )
            .get())
      PersonGroup(
        id: r.read<int>('id'),
        name: r.read<String>('name'),
        members: r.read<int>('members'),
      ),
  ]..sort((a, b) => polishSortKey(a.name).compareTo(polishSortKey(b.name)));

  // Everyone else with the same first and last name (case and Polish letters aside); a twin without a nickname too.
  final String key = personNameKey(person.firstName, person.lastName);
  final List<(PersonOption, bool)> sameName = [
    for (final QueryRow r
        in await db
            .customSelect(
              'SELECT p.id, p.first_name, p.last_name, '
              'EXISTS (SELECT 1 FROM nicknames n WHERE n.person_id = p.id) AS nicked '
              'FROM persons p WHERE p.id <> ?1',
              variables: [Variable<int>(id)],
            )
            .get())
      if (personNameKey(
            r.read<String>('first_name'),
            r.readNullable<String>('last_name'),
          ) ==
          key)
        (
          PersonOption(
            id: r.read<int>('id'),
            firstName: r.read<String>('first_name'),
            lastName: r.readNullable<String>('last_name'),
          ),
          r.read<bool>('nicked'),
        ),
  ];
  final List<PersonOption> twins = nicknames.isNotEmpty
      ? const []
      : alphabetical([
          for (final (PersonOption p, bool nicked) in sameName)
            if (!nicked) p,
        ]);

  return PersonDetails(
    id: id,
    firstName: person.firstName,
    lastName: person.lastName,
    nicknames: nicknames,
    birthMonth: person.birthMonth,
    birthDay: person.birthDay,
    firstDay: meetings.readNullable<String>('first_day'),
    lastSeenDay: meetings.readNullable<String>('last_seen'),
    partner: partner,
    groups: groups,
    twins: twins,
    sameNameCount: sameName.length,
    links: await readPersonLinks(db, id),
  );
}

/// Where person [id] is written down besides their own rows (their nicknames).
Future<PersonLinks> readPersonLinks(FriendsheetDatabase db, int id) async {
  final QueryRow r = await db
      .customSelect(
        'SELECT '
        '(SELECT COUNT(*) FROM meeting_persons WHERE person_id = ?1) AS meetings, '
        '(SELECT COUNT(*) FROM group_members WHERE person_id = ?1) AS groups_in, '
        '(SELECT COUNT(*) FROM pairs WHERE person_a_id = ?1 OR person_b_id = ?1) AS pairs_in, '
        '(SELECT COUNT(*) FROM topic_persons WHERE person_id = ?1) AS topics, '
        '(SELECT COUNT(*) FROM person_media WHERE person_id = ?1) AS photos',
        variables: [Variable<int>(id)],
      )
      .getSingle();
  return PersonLinks(
    meetings: r.read<int>('meetings'),
    groups: r.read<int>('groups_in'),
    pair: r.read<int>('pairs_in') > 0,
    topics: r.read<int>('topics'),
    photos: r.read<int>('photos'),
  );
}
