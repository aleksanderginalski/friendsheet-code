import 'package:drift/drift.dart';

import '../activities/activity_keys.dart';
import '../data/database.dart';
import '../meetings/search.dart';
import '../persons/person_writer.dart' show AfterStep;

// Writing groups (ISSUE-013; vault 05_DESIGN/grupa.md, lista-grup.md, osoba.md #R16): a group founded and renamed, its
// people changed — from the group (#G9) and from a person (#R16), one path — and a group deleted. Each is one
// transaction: an interruption leaves all of it or nothing. A meeting's `updated_at` never changes (the first version
// did not touch meetings when a group changed).
//
// Order (data-model.md → Rules that are not tables): the people of a group have places 0, 1, 2… without gaps, in the
// group's order — the row of the group on "Nowe spotkanie" follows it. The key of `group_members` is the group and the
// person, with no UNIQUE on the place, so the places can be written again in any order without a collision.
//
// "Cofnij" — the pattern of deletion.dart, notes.dart and person_writer.dart (Grobing's ADR-022): a change returns what
// it took and "Cofnij" puts it back through drift in one transaction. Afterwards the data fingerprint is the one from
// before (the fingerprint leaves out `sqlite_%`, so the AUTOINCREMENT counter does not count).

/// The longest group name — as a meeting's (`meetingNameMaxLength`) and the first version's 50, in UTF-16 code units.
const int groupNameMaxLength = 50;

/// Nothing was written: the input breaks a rule, or the group or a person is gone. [reason] never carries a name.
class GroupRejected implements Exception {
  const GroupRejected(this.reason);

  final String reason;

  @override
  String toString() => 'GroupRejected: $reason';
}

/// What [setMembers] or [setPersonGroups] changed: the rows of each group it touched, as they were.
class MembersSnapshot {
  const MembersSnapshot._(this.before);

  /// Group id → its rows by place, before the change. Only the groups that changed.
  final Map<int, List<GroupMember>> before;
}

/// What [deleteGroup] took: the group's row — with `legacy_id`, the icon and `created_at` — and its people.
class GroupSnapshot {
  const GroupSnapshot._({required this.group, required this.members});

  final FriendGroup group;
  final List<GroupMember> members;
}

/// Whether [name] repeats one of [names] — case and Polish letters aside, spaces at the ends cut (D5, as a nickname).
bool groupNameTaken(Iterable<String> names, String name) {
  final String key = foldPolish(name.trim());
  return names.any((n) => foldPolish(n.trim()) == key);
}

/// Founds a group named [name] (grupa.md #G8) and returns its id. Trimmed; empty, longer than [groupNameMaxLength] or
/// the name of another group (D5) — [GroupRejected], nothing written. [icon] — a known key (#G8a, ISSUE-014) or none
/// (the group icon). No people yet.
Future<int> createGroup(
  FriendsheetDatabase db,
  String name, {
  String? icon,
  DateTime? now,
  AfterStep? afterStep,
}) async {
  final String text = _checked(name);
  if (icon != null && !isKnownIconKey(icon)) {
    throw const GroupRejected('nieznana ikona');
  }
  final DateTime at = (now ?? DateTime.now()).toUtc();
  return db.transaction(() async {
    if (groupNameTaken(await _names(db), text)) {
      throw const GroupRejected('taka grupa już jest');
    }
    final int id = await db
        .into(db.friendGroups)
        .insert(
          FriendGroupsCompanion.insert(
            name: text,
            icon: Value(icon),
            createdAt: Value(at),
          ),
        );
    await afterStep?.call('group');
    return id;
  });
}

/// Writes [text] as the name of group [id] and returns whether anything was written; the icon stays. [updateGroup] with
/// the stored icon.
Future<bool> renameGroup(
  FriendsheetDatabase db,
  int id,
  String text, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final FriendGroup stored = await _group(db, id);
  return updateGroup(db, id, text, icon: stored.icon, afterStep: afterStep);
});

/// Writes the name [text] and the [icon] of group [id] ("Popraw grupę", grupa.md #G8, #G8a) and returns whether
/// anything was written. A name equal to the stored one to the letter is no change (an imported name keeps its spaces
/// while the field is untouched); a changed one is trimmed and checked as in [createGroup], this group aside. A changed
/// icon must be a known key or none (the group icon); an imported unknown key may stay. `created_at`, `legacy_id` and
/// the people stay.
Future<bool> updateGroup(
  FriendsheetDatabase db,
  int id,
  String text, {
  required String? icon,
  AfterStep? afterStep,
}) => db.transaction(() async {
  final FriendGroup stored = await _group(db, id);
  String? name;
  if (text != stored.name) {
    final String trimmed = _checked(text);
    if (trimmed != stored.name) {
      if (groupNameTaken(await _names(db, except: id), trimmed)) {
        throw const GroupRejected('taka grupa już jest');
      }
      name = trimmed;
    }
  }
  final bool iconChanged = icon != stored.icon;
  if (iconChanged && icon != null && !isKnownIconKey(icon)) {
    throw const GroupRejected('nieznana ikona');
  }
  if (name == null && !iconChanged) return false;
  await (db.update(db.friendGroups)..where((g) => g.id.equals(id))).write(
    FriendGroupsCompanion(
      name: name == null ? const Value.absent() : Value(name),
      icon: iconChanged ? Value(icon) : const Value.absent(),
    ),
  );
  await afterStep?.call('group');
  return true;
});

/// Sets the people of each group in [members] (group id → the people it should have) — "Zapisz skład" (#G9) for one
/// group. Whoever is not in the list leaves; whoever stays keeps their order among those staying; whoever is new comes
/// at the end, in the list's order. Places 0, 1, 2… without gaps. A group whose people do not change is not written;
/// nothing changing at all → null. A group or a person gone → [GroupRejected], nothing written.
Future<MembersSnapshot?> setMembers(
  FriendsheetDatabase db,
  Map<int, List<int>> members, {
  AfterStep? afterStep,
}) => db.transaction(() => _setMembers(db, members, afterStep));

/// "Zapisz grupy" on a person's screen (osoba.md #R16): person [personId] in exactly [groupIds] — leaving the others,
/// coming at the end of each new one. The same path as [setMembers], read in the same transaction.
Future<MembersSnapshot?> setPersonGroups(
  FriendsheetDatabase db,
  int personId,
  Set<int> groupIds, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  if (await (db.select(
        db.persons,
      )..where((p) => p.id.equals(personId))).getSingleOrNull() ==
      null) {
    throw const GroupRejected('nie ma osoby');
  }
  final Set<int> now = {
    for (final GroupMember m in await (db.select(
      db.groupMembers,
    )..where((m) => m.personId.equals(personId))).get())
      m.groupId,
  };
  final Map<int, List<int>> members = {};
  for (final int g in {...now, ...groupIds}) {
    if (now.contains(g) == groupIds.contains(g)) continue;
    final List<int> stored = [
      for (final GroupMember m in await _members(db, g)) m.personId,
    ];
    members[g] = groupIds.contains(g)
        ? [...stored, personId]
        : [
            for (final int p in stored)
              if (p != personId) p,
          ];
  }
  return _setMembers(db, members, afterStep);
});

Future<MembersSnapshot?> _setMembers(
  FriendsheetDatabase db,
  Map<int, List<int>> members,
  AfterStep? afterStep,
) async {
  final Map<int, List<GroupMember>> before = {};
  for (final MapEntry<int, List<int>> e in members.entries) {
    final int groupId = e.key;
    await _group(db, groupId);
    final List<GroupMember> stored = await _members(db, groupId);
    final Set<int> wanted = e.value.toSet();
    final Set<int> had = {for (final GroupMember m in stored) m.personId};
    final List<int> order = [
      for (final GroupMember m in stored)
        if (wanted.contains(m.personId)) m.personId,
      for (final int p in {...e.value})
        if (!had.contains(p)) p,
    ];
    if (_unchanged(stored, order)) continue;
    for (final int p in order) {
      if (!had.contains(p) &&
          await (db.select(
                db.persons,
              )..where((r) => r.id.equals(p))).getSingleOrNull() ==
              null) {
        throw const GroupRejected('nie ma osoby');
      }
    }
    before[groupId] = stored;
    await (db.delete(db.groupMembers)..where(
          (m) => order.isEmpty
              ? m.groupId.equals(groupId)
              : m.groupId.equals(groupId) & m.personId.isNotIn(order),
        ))
        .go();
    await afterStep?.call('left');
    for (int i = 0; i < order.length; i++) {
      if (had.contains(order[i])) {
        await (db.update(db.groupMembers)..where(
              (m) => m.groupId.equals(groupId) & m.personId.equals(order[i]),
            ))
            .write(GroupMembersCompanion(position: Value(i)));
      } else {
        await db
            .into(db.groupMembers)
            .insert(
              GroupMembersCompanion.insert(
                groupId: groupId,
                personId: order[i],
                position: i,
              ),
            );
      }
    }
    await afterStep?.call('placed');
  }
  return before.isEmpty ? null : MembersSnapshot._(before);
}

/// "Cofnij" of [setMembers] and [setPersonGroups]: each group it touched gets back its rows as they were, with their
/// places. Fails — having written nothing — when a group or a person is gone meanwhile.
Future<void> restoreMembers(
  FriendsheetDatabase db,
  MembersSnapshot snapshot, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  for (final MapEntry<int, List<GroupMember>> e in snapshot.before.entries) {
    await _group(db, e.key);
    await (db.delete(
      db.groupMembers,
    )..where((m) => m.groupId.equals(e.key))).go();
    await afterStep?.call('cleared');
    for (final GroupMember m in e.value) {
      await db.into(db.groupMembers).insert(m, mode: InsertMode.insertOrAbort);
    }
  }
});

/// Deletes group [id] with its membership rows and returns what it took (grupa.md #G10). The people and their meetings
/// stay. The foreign keys have no cascade, so the rows of the people go first.
Future<GroupSnapshot> deleteGroup(
  FriendsheetDatabase db,
  int id, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final FriendGroup group = await _group(db, id);
  final List<GroupMember> members = await _members(db, id);
  await (db.delete(db.groupMembers)..where((m) => m.groupId.equals(id))).go();
  await afterStep?.call('members');
  await (db.delete(db.friendGroups)..where((g) => g.id.equals(id))).go();
  await afterStep?.call('group');
  return GroupSnapshot._(group: group, members: members);
});

/// "Cofnij" of [deleteGroup]: the group with the same id, `legacy_id`, icon and `created_at`, then its people in their
/// places. Fails — having written nothing — when the id was taken or a person is gone meanwhile.
Future<void> restoreGroup(
  FriendsheetDatabase db,
  GroupSnapshot snapshot, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  await db
      .into(db.friendGroups)
      .insert(snapshot.group, mode: InsertMode.insertOrAbort);
  await afterStep?.call('group');
  for (final GroupMember m in snapshot.members) {
    await db.into(db.groupMembers).insert(m, mode: InsertMode.insertOrAbort);
  }
});

/// [name] trimmed, or [GroupRejected] when it is empty or too long.
String _checked(String name) {
  final String text = name.trim();
  if (text.isEmpty) throw const GroupRejected('pusta nazwa');
  if (text.length > groupNameMaxLength) {
    throw const GroupRejected('za długa nazwa');
  }
  return text;
}

Future<FriendGroup> _group(FriendsheetDatabase db, int id) async {
  final FriendGroup? g = await (db.select(
    db.friendGroups,
  )..where((r) => r.id.equals(id))).getSingleOrNull();
  if (g == null) throw const GroupRejected('nie ma grupy');
  return g;
}

/// The rows of group [groupId] by place.
Future<List<GroupMember>> _members(FriendsheetDatabase db, int groupId) =>
    (db.select(db.groupMembers)
          ..where((m) => m.groupId.equals(groupId))
          ..orderBy([
            (m) => OrderingTerm.asc(m.position),
            (m) => OrderingTerm.asc(m.personId),
          ]))
        .get();

/// Whether [order] is the people of [stored] in their order, already at places 0, 1, 2… — then nothing is written.
bool _unchanged(List<GroupMember> stored, List<int> order) {
  if (order.length != stored.length) return false;
  for (int i = 0; i < order.length; i++) {
    if (stored[i].personId != order[i] || stored[i].position != i) return false;
  }
  return true;
}

/// The names of every group, [except] one.
Future<List<String>> _names(FriendsheetDatabase db, {int? except}) async => [
  for (final FriendGroup g in await db.select(db.friendGroups).get())
    if (g.id != except) g.name,
];
