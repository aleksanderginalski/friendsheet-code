import 'package:drift/drift.dart';

import '../data/database.dart';
import '../meetings/search.dart';
import '../persons/person_writer.dart' show AfterStep;
import 'activity_keys.dart';

// Writing activities (ISSUE-014; vault 05_DESIGN/aktywnosci.md): an activity added and corrected, one merged into
// another, one deleted. Each is one transaction: an interruption leaves all of it or nothing.
//
// The tree has two levels: a parent has no parent, and an activity with children gets none (the first version checked
// only the parent's parent, so an activity with children could go under another — a third level).
//
// Merging (D2 = a, stop #1 2026-12-18): in each meeting that holds the source, the target takes the source's place — or,
// when the meeting already holds the target, the source just leaves — and a target of the second level brings its
// parent right after it when the meeting lacks it (the rule of the write path, meeting_writer.dart → _withParents: a
// child is stored with its parent, so history and new entries count the same). The source's parent stays: whether the
// author chose it too cannot be told. Places 0, 1, 2… without gaps. A merge is a change of the meeting: `updated_at` =
// now (the first version did the same). Then the source is deleted.
//
// Deleting (D1 = a): only an activity no meeting holds and with no children — one with meetings is merged instead, so
// no meeting quietly loses what was done. Changing the parent (D3 = a) leaves the meetings as they are.
//
// "Cofnij" — the pattern of deletion.dart, notes.dart and group_writer.dart (Grobing's ADR-022): a change returns what
// it took and "Cofnij" puts it back in one transaction; afterwards the data fingerprint is the one from before.

/// The longest activity name — as a meeting's and a group's, and the first version's 50, in UTF-16 code units.
const int activityNameMaxLength = 50;

/// Nothing was written: the input breaks a rule, or an activity or a meeting is gone. [reason] never carries a name.
class ActivityRejected implements Exception {
  const ActivityRejected(this.reason);

  final String reason;

  @override
  String toString() => 'ActivityRejected: $reason';
}

/// What [mergeActivity] changed, to put back with "Cofnij".
class MergeSnapshot {
  const MergeSnapshot._({
    required this.source,
    required this.links,
    required this.updatedBefore,
    required this.updatedByMerge,
  });

  /// The source's row — with `legacy_id`, the icon, the parent, `is_selectable` and `created_at`.
  final Activity source;

  /// Meeting id → its links to activities by place, before the merge. Only the meetings that held the source.
  final Map<int, List<MeetingActivity>> links;

  /// Meeting id → its `updated_at` before the merge.
  final Map<int, DateTime> updatedBefore;

  /// The `updated_at` the merge wrote. A meeting with another one by the time of "Cofnij" was changed since — its
  /// `updated_at` stays.
  final DateTime updatedByMerge;

  /// How many meetings the merge rewrote.
  int get meetingCount => links.length;
}

/// What [deleteActivity] took: the activity's row.
class ActivitySnapshot {
  const ActivitySnapshot._(this.activity);

  final Activity activity;
}

/// Whether [name] repeats one of [names] — case and Polish letters aside, spaces at the ends cut. One rule for the tree
/// and "Nowe spotkanie" (aktywnosci.md #A7, nowe-spotkanie.md #9).
bool activityNameTaken(Iterable<String> names, String name) =>
    activityNameMatch(names, name) != null;

/// The one of [names] that [name] repeats (the stored spelling), or null.
String? activityNameMatch(Iterable<String> names, String name) {
  final String key = foldPolish(name.trim());
  for (final String n in names) {
    if (foldPolish(n.trim()) == key) return n;
  }
  return null;
}

/// Adds an activity (aktywnosci.md #A7 "Dodaj aktywność") and returns its id. The name trimmed; empty, longer than
/// [activityNameMaxLength] or the name of any activity — [ActivityRejected], nothing written. [parentId] — none, or an
/// activity of the first level. [icon] — one of the known keys. It can be chosen at a meeting; no `legacy_id`.
Future<int> createActivity(
  FriendsheetDatabase db,
  String name, {
  String icon = otherIconKey,
  int? parentId,
  DateTime? now,
  AfterStep? afterStep,
}) async {
  final String text = _checked(name);
  if (!isKnownIconKey(icon)) throw const ActivityRejected('nieznana ikona');
  final DateTime at = (now ?? DateTime.now()).toUtc();
  return db.transaction(() async {
    if (activityNameTaken(await _names(db), text)) {
      throw const ActivityRejected('taka aktywność już jest');
    }
    if (parentId != null) await _checkParent(db, parentId, self: null);
    final int id = await db
        .into(db.activities)
        .insert(
          ActivitiesCompanion.insert(
            name: text,
            icon: icon,
            parentId: Value(parentId),
            isSelectable: true,
            createdAt: at,
          ),
        );
    await afterStep?.call('activity');
    return id;
  });
}

/// Writes the name, icon and parent of activity [id] and returns whether anything was written. A name equal to the
/// stored one to the letter is no change (an imported name keeps its spaces while the field is untouched); a changed one
/// is trimmed and checked as in [createActivity], this activity aside. A changed icon must be a known key (an imported
/// unknown one may stay). The parent: none, or another activity of the first level; an activity with children gets
/// none. `created_at`, `legacy_id`, `is_selectable` and the meetings stay (D3 = a).
Future<bool> updateActivity(
  FriendsheetDatabase db,
  int id, {
  required String name,
  required String icon,
  required int? parentId,
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Activity stored = await _activity(db, id);
  String? newName;
  if (name != stored.name) {
    final String text = _checked(name);
    if (text != stored.name) {
      if (activityNameTaken(await _names(db, except: id), text)) {
        throw const ActivityRejected('taka aktywność już jest');
      }
      newName = text;
    }
  }
  final bool iconChanged = icon != stored.icon;
  if (iconChanged && !isKnownIconKey(icon)) {
    throw const ActivityRejected('nieznana ikona');
  }
  final bool parentChanged = parentId != stored.parentId;
  if (parentChanged && parentId != null) {
    if (await _childCount(db, id) > 0) {
      throw const ActivityRejected('ma podrzędne');
    }
    await _checkParent(db, parentId, self: id);
  }
  if (newName == null && !iconChanged && !parentChanged) return false;
  await (db.update(db.activities)..where((a) => a.id.equals(id))).write(
    ActivitiesCompanion(
      name: newName == null ? const Value.absent() : Value(newName),
      icon: iconChanged ? Value(icon) : const Value.absent(),
      parentId: parentChanged ? Value(parentId) : const Value.absent(),
    ),
  );
  await afterStep?.call('activity');
  return true;
});

/// Merges activity [sourceId] into [targetId] (aktywnosci.md #A8, #A9; the rules at the top of this file) and returns
/// what it changed. The source must have no children; the two must differ and exist — otherwise [ActivityRejected],
/// nothing written.
Future<MergeSnapshot> mergeActivity(
  FriendsheetDatabase db,
  int sourceId,
  int targetId, {
  DateTime? now,
  AfterStep? afterStep,
}) {
  final DateTime at = (now ?? DateTime.now()).toUtc();
  return db.transaction(() async {
    if (sourceId == targetId) throw const ActivityRejected('ta sama aktywność');
    final Activity source = await _activity(db, sourceId);
    final Activity target = await _activity(db, targetId);
    if (await _childCount(db, sourceId) > 0) {
      throw const ActivityRejected('ma podrzędne');
    }
    final int? targetParent = target.parentId;
    final List<int> meetingIds = [
      for (final r
          in await db
              .customSelect(
                'SELECT DISTINCT meeting_id FROM meeting_activities WHERE activity_id = ?1 ORDER BY meeting_id',
                variables: [Variable<int>(sourceId)],
              )
              .get())
        r.read<int>('meeting_id'),
    ];
    final Map<int, List<MeetingActivity>> links = {};
    final Map<int, DateTime> updatedBefore = {};
    for (final int meetingId in meetingIds) {
      final List<MeetingActivity> stored = await _links(db, meetingId);
      final List<int> had = [for (final l in stored) l.activityId];
      final List<int> order = [];
      for (final int a in had) {
        if (a == sourceId) {
          if (!had.contains(targetId) && !order.contains(targetId)) {
            order.add(targetId);
            if (targetParent != null &&
                !had.contains(targetParent) &&
                !order.contains(targetParent)) {
              order.add(targetParent);
            }
          }
        } else if (!order.contains(a)) {
          order.add(a);
        }
      }
      links[meetingId] = stored;
      updatedBefore[meetingId] = (await _meeting(db, meetingId)).updatedAt;
      await (db.delete(
        db.meetingActivities,
      )..where((l) => l.meetingId.equals(meetingId))).go();
      for (int i = 0; i < order.length; i++) {
        await db
            .into(db.meetingActivities)
            .insert(
              MeetingActivitiesCompanion.insert(
                meetingId: meetingId,
                activityId: order[i],
                position: i,
              ),
            );
      }
      await (db.update(db.meetings)..where((m) => m.id.equals(meetingId)))
          .write(MeetingsCompanion(updatedAt: Value(at)));
      await afterStep?.call('meeting');
    }
    await (db.delete(db.activities)..where((a) => a.id.equals(sourceId))).go();
    await afterStep?.call('source');
    return MergeSnapshot._(
      source: source,
      links: links,
      updatedBefore: updatedBefore,
      updatedByMerge: at,
    );
  });
}

/// "Cofnij" of [mergeActivity]: the source comes back with its id, each meeting gets back its links as they were, and
/// its `updated_at` — unless something changed the meeting after the merge. Fails — having written nothing — when the
/// id was taken, or a meeting or an activity of the old links is gone meanwhile.
Future<void> restoreMerge(
  FriendsheetDatabase db,
  MergeSnapshot snapshot, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  await db
      .into(db.activities)
      .insert(snapshot.source, mode: InsertMode.insertOrAbort);
  await afterStep?.call('source');
  final Set<int> known = {
    for (final r in await db.customSelect('SELECT id FROM activities').get())
      r.read<int>('id'),
  };
  for (final MapEntry<int, List<MeetingActivity>> e in snapshot.links.entries) {
    final Meeting meeting = await _meeting(db, e.key);
    if (e.value.any((l) => !known.contains(l.activityId))) {
      throw const ActivityRejected('nie ma aktywności');
    }
    await (db.delete(
      db.meetingActivities,
    )..where((l) => l.meetingId.equals(e.key))).go();
    for (final MeetingActivity l in e.value) {
      await db
          .into(db.meetingActivities)
          .insert(l, mode: InsertMode.insertOrAbort);
    }
    if (meeting.updatedAt == snapshot.updatedByMerge) {
      await (db.update(db.meetings)..where((m) => m.id.equals(e.key))).write(
        MeetingsCompanion(updatedAt: Value(snapshot.updatedBefore[e.key]!)),
      );
    }
    await afterStep?.call('meeting');
  }
});

/// Deletes activity [id] (aktywnosci.md #A10) and returns what it took. Only one no meeting holds and with no children
/// (D1 = a) — otherwise [ActivityRejected], nothing written.
Future<ActivitySnapshot> deleteActivity(
  FriendsheetDatabase db,
  int id, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Activity activity = await _activity(db, id);
  if (await _childCount(db, id) > 0) {
    throw const ActivityRejected('ma podrzędne');
  }
  final int meetings =
      (await db
              .customSelect(
                'SELECT COUNT(*) AS n FROM meeting_activities WHERE activity_id = ?1',
                variables: [Variable<int>(id)],
              )
              .getSingle())
          .read<int>('n');
  if (meetings > 0) throw const ActivityRejected('jest w spotkaniach');
  await (db.delete(db.activities)..where((a) => a.id.equals(id))).go();
  await afterStep?.call('activity');
  return ActivitySnapshot._(activity);
});

/// "Cofnij" of [deleteActivity]: the activity with the same id, `legacy_id`, icon, parent and `created_at`. Fails —
/// having written nothing — when the id was taken or the parent is gone meanwhile.
Future<void> restoreActivity(
  FriendsheetDatabase db,
  ActivitySnapshot snapshot, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final int? parent = snapshot.activity.parentId;
  if (parent != null &&
      await (db.select(
            db.activities,
          )..where((a) => a.id.equals(parent))).getSingleOrNull() ==
          null) {
    throw const ActivityRejected('nie ma nadrzędnej');
  }
  await db
      .into(db.activities)
      .insert(snapshot.activity, mode: InsertMode.insertOrAbort);
  await afterStep?.call('activity');
});

/// [name] trimmed, or [ActivityRejected] when it is empty or too long.
String _checked(String name) {
  final String text = name.trim();
  if (text.isEmpty) throw const ActivityRejected('pusta nazwa');
  if (text.length > activityNameMaxLength) {
    throw const ActivityRejected('za długa nazwa');
  }
  return text;
}

/// [parentId] must exist, be of the first level and not be [self].
Future<void> _checkParent(
  FriendsheetDatabase db,
  int parentId, {
  required int? self,
}) async {
  if (parentId == self) throw const ActivityRejected('sama dla siebie');
  final Activity? parent = await (db.select(
    db.activities,
  )..where((a) => a.id.equals(parentId))).getSingleOrNull();
  if (parent == null) throw const ActivityRejected('nie ma nadrzędnej');
  if (parent.parentId != null) {
    throw const ActivityRejected('nadrzędna jest podrzędną');
  }
}

Future<Activity> _activity(FriendsheetDatabase db, int id) async {
  final Activity? a = await (db.select(
    db.activities,
  )..where((r) => r.id.equals(id))).getSingleOrNull();
  if (a == null) throw const ActivityRejected('nie ma aktywności');
  return a;
}

Future<Meeting> _meeting(FriendsheetDatabase db, int id) async {
  final Meeting? m = await (db.select(
    db.meetings,
  )..where((r) => r.id.equals(id))).getSingleOrNull();
  if (m == null) throw const ActivityRejected('nie ma spotkania');
  return m;
}

Future<int> _childCount(FriendsheetDatabase db, int id) async =>
    (await db
            .customSelect(
              'SELECT COUNT(*) AS n FROM activities WHERE parent_id = ?1',
              variables: [Variable<int>(id)],
            )
            .getSingle())
        .read<int>('n');

/// The links of meeting [meetingId] by place.
Future<List<MeetingActivity>> _links(FriendsheetDatabase db, int meetingId) =>
    (db.select(db.meetingActivities)
          ..where((l) => l.meetingId.equals(meetingId))
          ..orderBy([
            (l) => OrderingTerm.asc(l.position),
            (l) => OrderingTerm.asc(l.activityId),
          ]))
        .get();

/// The names of every activity, [except] one.
Future<List<String>> _names(FriendsheetDatabase db, {int? except}) async => [
  for (final r
      in await db.customSelect('SELECT id, name FROM activities').get())
    if (r.read<int>('id') != except) r.read<String>('name'),
];
