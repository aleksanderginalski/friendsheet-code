import 'package:drift/drift.dart';

import '../data/database.dart';
import '../persons/person_rules.dart';

// The groups (ISSUE-013; vault 05_DESIGN/lista-grup.md): about ten, read at once with the number of their people.
// No Flutter — the gate's script reads them too (tool/pair_group_check.dart).

/// A group as its list and the sheet of a person's groups (osoba.md #R16) show it.
class GroupRow {
  const GroupRow({
    required this.id,
    required this.name,
    required this.members,
    this.icon,
  });

  final int id;
  final String name;
  final int members;

  /// The group's icon key (ISSUE-014); none — the group icon.
  final String? icon;
}

/// Every group, in the Polish alphabet of its name (GL-a); two of the same name by id, so the order never jumps.
Future<List<GroupRow>> readGroupList(FriendsheetDatabase db) async => [
  for (final QueryRow r
      in await db
          .customSelect(
            'SELECT g.id, g.name, g.icon, '
            '(SELECT COUNT(*) FROM group_members m WHERE m.group_id = g.id) AS members '
            'FROM friend_groups g',
          )
          .get())
    GroupRow(
      id: r.read<int>('id'),
      name: r.read<String>('name'),
      members: r.read<int>('members'),
      icon: r.readNullable<String>('icon'),
    ),
]..sort(compareGroups);

/// The order of [readGroupList].
int compareGroups(GroupRow a, GroupRow b) {
  final int byName = polishSortKey(
    a.name.trim(),
  ).compareTo(polishSortKey(b.name.trim()));
  return byName != 0 ? byName : a.id.compareTo(b.id);
}
