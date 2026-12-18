import 'package:drift/drift.dart';

import '../data/database.dart';
import '../meetings/search.dart';
import '../persons/person_rules.dart';

// Reading the tree of activities for the screen "Aktywności" (ISSUE-014; vault 05_DESIGN/aktywnosci.md #A2–#A5 and
// Search rules). Without Flutter: the PC gate (tool/activity_check.dart) reads the same tree.

/// An activity as the tree shows it.
class ActivityNode {
  const ActivityNode({
    required this.id,
    required this.name,
    required this.icon,
    this.parentId,
    this.parentName,
    required this.selectable,
    required this.meetingCount,
    required this.childCount,
  });

  final int id;
  final String name;

  /// The icon key as stored — the first version's key, or "category" for one typed on "Nowe spotkanie".
  final String icon;
  final int? parentId;
  final String? parentName;

  /// Whether it can be chosen at a meeting (`is_selectable`); an imported one may not be (#A4: "nie do wyboru").
  final bool selectable;

  /// The meetings that hold it (its stored links — a parent stored with its child counts too).
  final int meetingCount;
  final int childCount;

  bool get isTop => parentId == null;
}

/// A row of the tree: [headerOnly] — a parent shown only because a child of it matched the search (no numbers,
/// aktywnosci.md → Search rules); [lastChild] — the last child under its parent (the tree line ends there).
class ActivityRow {
  const ActivityRow(
    this.node, {
    this.headerOnly = false,
    this.lastChild = false,
  });

  final ActivityNode node;
  final bool headerOnly;
  final bool lastChild;
}

/// Every activity: the top level in Polish alphabetical order (a tie by id), each followed by its children in the same
/// order. One query with the counts.
Future<List<ActivityNode>> readActivityTree(FriendsheetDatabase db) async {
  final List<QueryRow> rows = await db
      .customSelect(
        'SELECT a.id, a.name, a.icon, a.parent_id, a.is_selectable, '
        '(SELECT COUNT(*) FROM meeting_activities ma WHERE ma.activity_id = a.id) AS meetings, '
        '(SELECT COUNT(*) FROM activities c WHERE c.parent_id = a.id) AS children '
        'FROM activities a',
      )
      .get();
  final Map<int, String> names = {
    for (final r in rows) r.read<int>('id'): r.read<String>('name'),
  };
  final List<ActivityNode> all = [
    for (final r in rows)
      ActivityNode(
        id: r.read<int>('id'),
        name: r.read<String>('name'),
        icon: r.read<String>('icon'),
        parentId: r.readNullable<int>('parent_id'),
        parentName: names[r.readNullable<int>('parent_id')],
        selectable: r.read<bool>('is_selectable'),
        meetingCount: r.read<int>('meetings'),
        childCount: r.read<int>('children'),
      ),
  ];
  all.sort(_byName);
  final Map<int, List<ActivityNode>> children = {};
  for (final ActivityNode a in all) {
    if (a.parentId != null) children.putIfAbsent(a.parentId!, () => []).add(a);
  }
  final Set<int> placed = {};
  final List<ActivityNode> out = [];
  for (final ActivityNode a in all) {
    if (a.parentId != null && names.containsKey(a.parentId)) continue;
    out.add(a);
    placed.add(a.id);
    for (final ActivityNode c in children[a.id] ?? const <ActivityNode>[]) {
      out.add(c);
      placed.add(c.id);
    }
  }
  // A child whose parent is under another child (the first version allowed a third level) — never lost, shown at the end.
  for (final ActivityNode a in all) {
    if (!placed.contains(a.id)) out.add(a);
  }
  return out;
}

int _byName(ActivityNode a, ActivityNode b) {
  final int byName = polishSortKey(
    a.name.trim(),
  ).compareTo(polishSortKey(b.name.trim()));
  return byName != 0 ? byName : a.id.compareTo(b.id);
}

/// The rows of [tree] (from [readActivityTree]) for [query]: empty — every activity; otherwise the first version's rule —
/// a matching top-level activity alone, without its children; a matching child under its parent, the parent as a header
/// without numbers. A fragment anywhere in the name, case and Polish letters aside.
List<ActivityRow> searchActivityTree(List<ActivityNode> tree, String query) {
  final String q = foldPolish(query.trim());
  final List<ActivityRow> out = [];
  final Map<int, ActivityNode> byId = {for (final a in tree) a.id: a};
  bool matches(ActivityNode a) => q.isEmpty || foldPolish(a.name).contains(q);
  // A row of its own: the top level, and — never lost — one whose parent is missing or is itself a child.
  bool standsAlone(ActivityNode a) =>
      a.parentId == null ||
      !byId.containsKey(a.parentId) ||
      byId[a.parentId]!.parentId != null;
  for (final ActivityNode top in tree.where(standsAlone)) {
    final List<ActivityNode> kids = [
      if (top.parentId == null)
        for (final ActivityNode c in tree)
          if (c.parentId == top.id) c,
    ];
    if (q.isEmpty) {
      out.add(ActivityRow(top));
      for (int i = 0; i < kids.length; i++) {
        out.add(ActivityRow(kids[i], lastChild: i == kids.length - 1));
      }
      continue;
    }
    if (matches(top)) {
      out.add(ActivityRow(top));
      continue;
    }
    final List<ActivityNode> found = [
      for (final ActivityNode c in kids)
        if (matches(c)) c,
    ];
    if (found.isEmpty) continue;
    out.add(ActivityRow(top, headerOnly: true));
    for (int i = 0; i < found.length; i++) {
      out.add(ActivityRow(found[i], lastChild: i == found.length - 1));
    }
  }
  return out;
}

/// The matching rows counted as results: headers are not results (#A2 "3 wyniki").
int resultCount(List<ActivityRow> rows) =>
    rows.where((r) => !r.headerOnly).length;

/// What a merge will do, for its summary (aktywnosci.md #A9) — counted before anything is written.
class MergePreview {
  const MergePreview({
    required this.meetings,
    required this.withTarget,
    required this.gettingParent,
  });

  /// The meetings that hold the source — all of them get the target.
  final int meetings;

  /// Of those, the ones that already hold the target: there the source just leaves.
  final int withTarget;

  /// Of those, the ones that get the target's parent too (D2 = a): the target is a child and they lack its parent.
  final int gettingParent;
}

/// Counts what merging [sourceId] into [targetId] will do (the rules of activity_writer.dart → mergeActivity).
Future<MergePreview> previewMerge(
  FriendsheetDatabase db,
  int sourceId,
  int targetId,
) async {
  final QueryRow r = await db
      .customSelect(
        'SELECT COUNT(*) AS meetings, '
        'COALESCE(SUM(EXISTS (SELECT 1 FROM meeting_activities t WHERE t.meeting_id = s.meeting_id AND t.activity_id = ?2)), 0) AS with_target, '
        'COALESCE(SUM((SELECT parent_id FROM activities WHERE id = ?2) IS NOT NULL '
        'AND NOT EXISTS (SELECT 1 FROM meeting_activities t WHERE t.meeting_id = s.meeting_id AND t.activity_id = ?2) '
        'AND NOT EXISTS (SELECT 1 FROM meeting_activities p WHERE p.meeting_id = s.meeting_id '
        'AND p.activity_id = (SELECT parent_id FROM activities WHERE id = ?2))), 0) AS getting_parent '
        'FROM meeting_activities s WHERE s.activity_id = ?1',
        variables: [Variable<int>(sourceId), Variable<int>(targetId)],
      )
      .getSingle();
  return MergePreview(
    meetings: r.read<int>('meetings'),
    withTarget: r.read<int>('with_target'),
    gettingParent: r.read<int>('getting_parent'),
  );
}
