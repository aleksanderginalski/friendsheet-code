// The rules of the statistics (ISSUE-016; vault 05_DESIGN/statystyki.md) — pure functions, without Flutter, so the PC
// tool uses them too (tool/stats_check.dart).
//
// From the first version (its statistics_repository.dart and the widgets of its three cards): a value is the sum of
// the weights of meetings (1, 2, 3, 5, 8, 13, 21) — a meeting with several people counts whole for each of them, an
// activity once per meeting; the yearly figures are compared with the year before as a rounded percentage of the year
// before, "new" when the year before had nothing; the cumulative figure sums every meeting up to the end of the chosen
// year and has no comparison. New here: ties of people in the people's list order (comparePeople) instead of the first
// version's code-unit order, and the activities as families with their children under them (D4 = P-a).

/// What the comparison with the year before says (statystyki.md #ST8).
enum ChangeKind { up, down, same, isNew }

/// The comparison of one row with the year before; [percent] for [ChangeKind.up] and [ChangeKind.down].
class Change {
  const Change(this.kind, [this.percent = 0]);

  final ChangeKind kind;
  final int percent;

  @override
  bool operator ==(Object other) =>
      other is Change && other.kind == kind && other.percent == percent;

  @override
  int get hashCode => Object.hash(kind, percent);

  @override
  String toString() => '$kind $percent';
}

/// The first version's rule: `(current − previous) / previous × 100`, rounded half away from zero, without its sign;
/// nothing the year before — new; equal — the same.
Change change(int current, int previous) {
  if (previous == 0) {
    return current == 0
        ? const Change(ChangeKind.same)
        : const Change(ChangeKind.isNew);
  }
  if (current == previous) return const Change(ChangeKind.same);
  final int percent = ((current - previous) / previous * 100).round().abs();
  return Change(current > previous ? ChangeKind.up : ChangeKind.down, percent);
}

/// The year the screen opens on: [thisYear] when it has meetings, otherwise the newest one; null without meetings.
int? defaultYear(Iterable<int> years, int thisYear) {
  if (years.isEmpty) return null;
  if (years.contains(thisYear)) return thisYear;
  return years.reduce((a, b) => a > b ? a : b);
}

/// One row of a ranking: a person or an activity ([id]), its sum of weights in the chosen year — or up to its end when
/// cumulative — and in the year before (0 when cumulative).
class StatsEntry {
  const StatsEntry(this.id, this.value, [this.previous = 0]);

  final int id;
  final int value;
  final int previous;

  @override
  bool operator ==(Object other) =>
      other is StatsEntry &&
      other.id == id &&
      other.value == value &&
      other.previous == previous;

  @override
  int get hashCode => Object.hash(id, value, previous);

  @override
  String toString() => '$id:$value/$previous';
}

/// Sums by id and year → the ranking of [year] (ISSUE-016, rozkład interakcji and podział aktywności):
/// - yearly: every id with a weight in [year] or the year before, the year before as [StatsEntry.previous];
/// - [cumulative]: every id with a weight up to the end of [year], without the year before.
///
/// Only the ids in [only] when given (the group filter, D3 = F-a). Order: the value from the highest, then — yearly —
/// the year before from the highest when [previousBreaksTies] (the first version's rule for activities), then [tie].
List<StatsEntry> ranking(
  Map<int, Map<int, int>> byIdAndYear,
  int year, {
  required bool cumulative,
  required int Function(int a, int b) tie,
  Set<int>? only,
  bool previousBreaksTies = false,
}) {
  final List<StatsEntry> out = [];
  byIdAndYear.forEach((id, years) {
    if (only != null && !only.contains(id)) return;
    if (cumulative) {
      int sum = 0;
      years.forEach((y, w) {
        if (y <= year) sum += w;
      });
      if (sum > 0) out.add(StatsEntry(id, sum));
    } else {
      final int current = years[year] ?? 0, previous = years[year - 1] ?? 0;
      if (current > 0 || previous > 0) {
        out.add(StatsEntry(id, current, previous));
      }
    }
  });
  out.sort((a, b) {
    if (a.value != b.value) return b.value.compareTo(a.value);
    if (previousBreaksTies && a.previous != b.previous) {
      return b.previous.compareTo(a.previous);
    }
    return tie(a.id, b.id);
  });
  return out;
}

/// A row of the activities' list (D4 = P-a): a family — a top-level activity, or one standing alone — or a child under
/// it ([child]); [lastChild] ends the tree line.
class ActivityRanked {
  const ActivityRanked(
    this.entry, {
    this.child = false,
    this.lastChild = false,
  });

  final StatsEntry entry;
  final bool child;
  final bool lastChild;
}

/// [entries] (yearly, from [ranking], in its order) grouped as families: a family stands where its own entry ranks and
/// its children follow it in their own order. A family without a sum of its own in either year whose child has one
/// (a child moved under it after its meetings were saved — D3 = a of ISSUE-014) comes as a 0 row after every other
/// family, by [tie]. [parentOf] gives the family of a child; an activity whose parent is not in [topLevel] stands as a
/// family of its own.
List<ActivityRanked> activityFamilies(
  List<StatsEntry> entries, {
  required Map<int, int?> parentOf,
  required Set<int> topLevel,
  required int Function(int a, int b) tie,
}) {
  int? familyOf(int id) {
    final int? parent = parentOf[id];
    return parent != null && topLevel.contains(parent) ? parent : null;
  }

  final Map<int, StatsEntry> own = {};
  final Map<int, List<StatsEntry>> children = {};
  for (final StatsEntry e in entries) {
    final int? family = familyOf(e.id);
    if (family == null) {
      own[e.id] = e;
    } else {
      children.putIfAbsent(family, () => []).add(e);
    }
  }
  // A family with children in the list but no sum of its own: a 0 row, so its children still have a place.
  final List<StatsEntry> families = [
    ...entries.where((e) => familyOf(e.id) == null),
    ...[
      for (final int family in children.keys)
        if (!own.containsKey(family)) StatsEntry(family, 0),
    ]..sort((a, b) => tie(a.id, b.id)),
  ];
  return [
    for (final StatsEntry f in families) ...[
      ActivityRanked(f),
      for (final (int i, StatsEntry c)
          in (children[f.id] ?? const <StatsEntry>[]).indexed)
        ActivityRanked(
          c,
          child: true,
          lastChild: i == children[f.id]!.length - 1,
        ),
    ],
  ];
}
