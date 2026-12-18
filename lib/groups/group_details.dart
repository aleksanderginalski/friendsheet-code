import 'package:drift/drift.dart';

import '../data/database.dart';
import '../meetings/search.dart';
import '../persons/person_list.dart';

// One group (ISSUE-013; vault 05_DESIGN/grupa.md): its name and its people in the group's order (G-a), as the same
// rows as the list of people — the number of meetings, "ostatnio", nicknames and twins come from one read of the list
// (person_list.dart), never a query per person.

/// Everything a group's screen shows.
class GroupDetails {
  const GroupDetails({
    required this.id,
    required this.name,
    required this.members,
    required this.list,
    this.icon,
  });

  final int id;
  final String name;

  /// The group's icon key (ISSUE-014); none — the group icon.
  final String? icon;

  /// The group's people by place (dołączeni na końcu).
  final List<PersonOption> members;

  /// Everyone, for the rows: meetings per person, twins, and who else has the same name.
  final PersonListData list;

  List<int> get memberIds => [for (final PersonOption p in members) p.id];
}

/// Reads group [id]; null when there is none (deleted meanwhile). "ostatnio" counts up to [today] (`YYYY-MM-DD`).
Future<GroupDetails?> readGroup(
  FriendsheetDatabase db,
  int id, {
  required String today,
}) async {
  final FriendGroup? group = await (db.select(
    db.friendGroups,
  )..where((g) => g.id.equals(id))).getSingleOrNull();
  if (group == null) return null;
  final List<int> ids = [
    for (final GroupMember m
        in await (db.select(db.groupMembers)
              ..where((m) => m.groupId.equals(id))
              ..orderBy([
                (m) => OrderingTerm.asc(m.position),
                (m) => OrderingTerm.asc(m.personId),
              ]))
            .get())
      m.personId,
  ];
  final PersonListData list = await readPersonList(db, today: today);
  final Map<int, PersonOption> byId = {
    for (final PersonOption p in list.people) p.id: p,
  };
  return GroupDetails(
    id: group.id,
    name: group.name,
    icon: group.icon,
    members: [
      for (final int p in ids)
        if (byId[p] case final PersonOption person) person,
    ],
    list: list,
  );
}
