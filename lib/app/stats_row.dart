import 'package:flutter/material.dart';

import '../activities/activity_tree.dart';
import '../meetings/search.dart';
import '../stats/stats_data.dart';
import '../stats/stats_rules.dart';
import 'activities_screen.dart' show TreeLine;
import 'activity_icons.dart';
import 'choice_tile.dart';
import 'person_row.dart';
import 'polish.dart';
import 'stats_race.dart';
import 'theme.dart';

// The pieces of the statistics' screens (ISSUE-016; vault 05_DESIGN/statystyki.md — the element numbers in comments
// are its #): the row of a ranking with its bar (#ST8, #ST9) and the year with its arrows at the bottom (#ST2).

/// The line under the bar (#ST8): "▲ 18 % wobec 2025", "▼ 11 % wobec 2025", "bez zmian", "nowa w 2026". [year] is the
/// chosen one. Hard spaces keep the number with "%" and a one-letter word with what follows (style.md → Tone 4).
String changeText(Change c, int year) => switch (c.kind) {
  ChangeKind.up => '▲ ${groupedNumber(c.percent)}\u00a0% wobec ${year - 1}',
  ChangeKind.down => '▼ ${groupedNumber(c.percent)}\u00a0% wobec ${year - 1}',
  ChangeKind.same => 'bez zmian',
  ChangeKind.isNew => 'nowa w\u00a0$year',
};

/// The same for the screen reader — words instead of the arrows (statystyki.md → Czytnik ekranu).
String changeSpeech(Change c, int year) => switch (c.kind) {
  ChangeKind.up =>
    'więcej o ${groupedNumber(c.percent)}\u00a0% niż w\u00a0${year - 1}',
  ChangeKind.down =>
    'mniej o ${groupedNumber(c.percent)}\u00a0% niż w\u00a0${year - 1}',
  ChangeKind.same => 'tyle samo co w\u00a0${year - 1}',
  ChangeKind.isNew => 'nowa w\u00a0$year',
};

/// A twin's nickname by person, worked out once for a reading: the rule compares the name with everyone's.
final Expando<Map<int, String?>> _twins = Expando<Map<int, String?>>();

/// #ST8: a person's row of [data] — the full name (D6 = L-a), "ksywka: …" for a twin (lista-osob.md #LO6), the year
/// before unless [cumulative] (or [compare] is off — "Kto przy" has no comparison), the bar against [max].
StatsRow personStatsRow(
  StatsData data,
  StatsEntry e, {
  Key? key,
  required int max,
  required int year,
  required bool cumulative,
  required VoidCallback onTap,
  bool compare = true,
}) {
  final PersonOption? person = data.people[e.id];
  final String name = person?.fullName.trim() ?? '?';
  final String? nick = person == null
      ? null
      : (_twins[data] ??= {}).putIfAbsent(
          person.id,
          () => twinNickname(person, data.everyone),
        );
  final Change? c = cumulative || !compare ? null : change(e.value, e.previous);
  final List<String> line = [
    if (nick != null) 'ksywka: $nick',
    if (c != null) changeText(c, year),
  ];
  return StatsRow(
    key: key,
    disc: InitialDisc(id: e.id, text: person?.firstName ?? '?', size: 40),
    name: name,
    share: max == 0 ? 0 : e.value / max,
    value: e.value,
    widest: max,
    line: line.isEmpty ? null : line.join(' · '),
    speech: [
      name,
      if (nick != null) 'ksywka $nick',
      groupedNumber(e.value),
      if (c != null) changeSpeech(c, year),
    ].join(', '),
    onTap: onTap,
  );
}

/// #ST9: an activity's row of [data] — a child indented under its family, the year before, the bar against [max].
StatsRow activityStatsRow(
  StatsData data,
  ActivityRanked r, {
  Key? key,
  required int max,
  required int year,
  required VoidCallback onTap,
}) {
  final ActivityNode? node = data.activities[r.entry.id];
  final String name = node?.name.trim() ?? '?';
  final String? parent = r.child && node?.parentId != null
      ? data.activities[node!.parentId]?.name.trim()
      : null;
  final Change c = change(r.entry.value, r.entry.previous);
  return StatsRow(
    key: key,
    disc: ActivityDisc(
      id: r.entry.id,
      parentId: node?.parentId,
      icon: node?.icon,
      size: r.child ? 28 : 40,
    ),
    name: name,
    share: max == 0 ? 0 : r.entry.value / max,
    value: r.entry.value,
    widest: max,
    line: changeText(c, year),
    speech: [
      name,
      if (parent != null) 'w: $parent',
      groupedNumber(r.entry.value),
      changeSpeech(c, year),
    ].join(', '),
    onTap: onTap,
    child: r.child,
    lastChild: r.lastChild,
  );
}

/// #ST8, #ST9: a disc, the name (two lines at most), the bar, the line under it, the value on the right; a child of an
/// activity indented with the line of the tree. One target, one node for the screen reader ([speech]).
class StatsRow extends StatelessWidget {
  const StatsRow({
    super.key,
    required this.disc,
    required this.name,
    required this.share,
    required this.value,
    required this.widest,
    required this.speech,
    required this.onTap,
    this.line,
    this.child = false,
    this.lastChild = false,
  });

  final Widget disc;
  final String name;

  /// The bar's length, 0–1: the value against the first row's (ST-i).
  final double share;
  final int value;

  /// The list's biggest value: every row's number takes its width.
  final int widest;
  final String? line;
  final String speech;
  final VoidCallback onTap;
  final bool child;
  final bool lastChild;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return Semantics(
      button: true,
      label: speech,
      excludeSemantics: true,
      onTap: onTap,
      // Opaque, with its own ink: a row passing another covers it instead of mixing their words (R-a).
      child: Material(
        color: p.background,
        child: InkWell(
          onTap: onTap,
          // The line of the tree fills the row's whole height — a row grows with the phone's text (200 %).
          child: Stack(
            children: [
              if (child)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 44,
                  child: CustomPaint(
                    painter: TreeLine(last: lastChild, color: p.divider),
                  ),
                ),
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: child ? 60 : 68),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(child ? 44 : 16, 8, 16, 8),
                  child: Row(
                    children: [
                      disc,
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                fontWeight: child
                                    ? FontWeight.w600
                                    : FontWeight.w700,
                                fontSize: child ? 15 : null,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(top: 6, bottom: 2),
                              child: StatsBar(share: share),
                            ),
                            if (line case final String text)
                              Text(
                                text,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: p.textMuted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      RaceNumber(
                        value: value,
                        widest: widest,
                        style: TextStyle(
                          fontSize: child ? 16 : 18,
                          fontWeight: child ? FontWeight.w700 : FontWeight.w800,
                          color: value == 0 ? p.textMuted : p.text,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The bar of a row (#ST8, K-a): 8 dp in the outline's colour, the end rounded, square at the start; none for 0. It
/// grows and shrinks to a new length while the row drives to its place, in its own paint (R-a) — at once when the
/// phone has animations off.
class StatsBar extends StatefulWidget {
  const StatsBar({super.key, required this.share});

  final double share;

  static const double height = 8;

  @override
  State<StatsBar> createState() => _StatsBarState();
}

class _StatsBarState extends State<StatsBar> {
  final RaceTrack _track = RaceTrack();

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final RaceScope? scope = RaceScope.maybeOf(context);
    _track.follow(
      widget.share.clamp(0, 1).toDouble(),
      scope,
      still: MediaQuery.disableAnimationsOf(context),
    );
    return CustomPaint(
      size: const Size.fromHeight(StatsBar.height),
      painter: _BarPainter(
        track: _track,
        from: _track.from,
        to: _track.to,
        shown: scope?.shown,
        color: p.outline,
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.track,
    required this.from,
    required this.to,
    required this.shown,
    required this.color,
  }) : super(repaint: shown);

  final RaceTrack track;
  final double from;
  final double to;
  final Animation<double>? shown;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double share = track.at(shown).clamp(0, 1);
    if (share <= 0) return;
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTWH(0, 0, size.width * share, size.height),
        topRight: const Radius.circular(4),
        bottomRight: const Radius.circular(4),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_BarPainter oldDelegate) =>
      oldDelegate.from != from ||
      oldDelegate.to != to ||
      oldDelegate.shown != shown ||
      oldDelegate.color != color;
}

/// #ST2 at the bottom of the screen, under the thumb (round 2 of stop #2): the line above, the year bar, the room of the
/// system's bar below it.
class YearDock extends StatelessWidget {
  const YearDock({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return Material(
      color: p.background,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [const Divider(height: 1), child],
        ),
      ),
    );
  }
}

/// #ST2: ‹ the older year · the year with ⌄ and "205 spotkań · 87 osób" (a tap opens the years) · › the newer one. A
/// finger dragged across the bar changes the year at once, one for every [step] — to the right older, to the left
/// newer, stopping at the ends (ST-k; the first version showed a preview and changed on release).
class YearBar extends StatefulWidget {
  const YearBar({
    super.key,
    required this.years,
    required this.year,
    this.people = 0,
    this.caption,
    required this.onYear,
    required this.onChoose,
  });

  final List<YearCount> years;
  final int year;

  /// People at a meeting in [year] (ST-a).
  final int people;

  /// Said under the year instead of its meetings and [people] — the shared story counts only its own meetings (ISSUE-019).
  final String? caption;
  final ValueChanged<int> onYear;
  final VoidCallback onChoose;

  /// The drag for one year: a target's width (the first version: 50 px).
  static const double step = 48;

  @override
  State<YearBar> createState() => _YearBarState();
}

class _YearBarState extends State<YearBar> {
  /// The year's place in the list when the drag began; null without a drag.
  int? _from;
  double _drag = 0;

  void _dragStart(DragStartDetails _) {
    final int i = widget.years.indexWhere((y) => y.year == widget.year);
    _from = i < 0 ? null : i;
    _drag = 0;
  }

  void _dragUpdate(DragUpdateDetails details) {
    final int? from = _from;
    if (from == null) return;
    _drag += details.delta.dx;
    // Newest first: to the right is further down the list.
    final int i = (from + (_drag / YearBar.step).truncate()).clamp(
      0,
      widget.years.length - 1,
    );
    final int year = widget.years[i].year;
    if (year != widget.year) widget.onYear(year);
  }

  void _dragEnd([Object? _]) {
    _from = null;
    _drag = 0;
  }

  @override
  Widget build(BuildContext context) {
    final List<YearCount> years = widget.years;
    final int year = widget.year;
    final int people = widget.people;
    final ValueChanged<int> onYear = widget.onYear;
    final VoidCallback onChoose = widget.onChoose;
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final int i = years.indexWhere((y) => y.year == year);
    // Newest first: the older year is the next one in the list.
    final int? older = i >= 0 && i + 1 < years.length
        ? years[i + 1].year
        : null;
    final int? newer = i > 0 ? years[i - 1].year : null;
    final int meetings = i >= 0 ? years[i].meetings : 0;
    final String sum =
        widget.caption ??
        '${groupedNumber(meetings)}\u00a0${plural(meetings, 'spotkanie', 'spotkania', 'spotkań')} · '
            '${groupedNumber(people)}\u00a0${plural(people, 'osoba', 'osoby', 'osób')}';
    Widget arrow(IconData icon, int? to, String speech) => Semantics(
      button: true,
      enabled: to != null,
      label: to == null ? speech : '$speech, $to',
      excludeSemantics: true,
      onTap: to == null ? null : () => onYear(to),
      child: IconButton(
        onPressed: to == null ? null : () => onYear(to),
        icon: Icon(icon),
        color: p.primary,
        disabledColor: p.onOff,
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: _dragStart,
      onHorizontalDragUpdate: _dragUpdate,
      onHorizontalDragEnd: _dragEnd,
      onHorizontalDragCancel: _dragEnd,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          children: [
            arrow(Icons.chevron_left_rounded, older, 'Poprzedni rok'),
            Expanded(
              child: Semantics(
                button: true,
                label: 'Rok $year, ${sum.replaceAll(' · ', ', ')}, wybierz rok',
                excludeSemantics: true,
                onTap: onChoose,
                child: InkWell(
                  onTap: onChoose,
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$year',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Icon(
                              Icons.expand_more_rounded,
                              color: p.primary,
                              size: 22,
                            ),
                          ],
                        ),
                        Text(
                          sum,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: p.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            arrow(Icons.chevron_right_rounded, newer, 'Następny rok'),
          ],
        ),
      ),
    );
  }
}

/// #ST3: the years, newest first, each with its meetings; the chosen one in the "chosen" role with ✓. Hands back the
/// year tapped.
Future<int?> showYearSheet(
  BuildContext context, {
  required List<YearCount> years,
  required int chosen,
}) => showModalBottomSheet<int>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => _YearSheet(years: years, chosen: chosen),
);

class _YearSheet extends StatefulWidget {
  const _YearSheet({required this.years, required this.chosen});

  final List<YearCount> years;
  final int chosen;

  @override
  State<_YearSheet> createState() => _YearSheetState();
}

class _YearSheetState extends State<_YearSheet> {
  final GlobalKey _chosenKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // The chosen year is in view when the sheet opens (#ST3).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? target = _chosenKey.currentContext;
      if (target != null && target.mounted) {
        Scrollable.ensureVisible(target, alignment: 0.5);
      }
    });
  }

  @override
  Widget build(BuildContext context) => PickerSheet(
    title: 'Rok',
    children: [
      for (final YearCount y in widget.years)
        PickerRow(
          key: y.year == widget.chosen ? _chosenKey : null,
          label: '${y.year}',
          aside:
              '${groupedNumber(y.meetings)}\u00a0${plural(y.meetings, 'spotkanie', 'spotkania', 'spotkań')}',
          selected: y.year == widget.chosen,
          onTap: () => Navigator.of(context).pop(y.year),
        ),
    ],
  );
}

/// A sheet of rows to pick one from (#ST3, #ST7): the title with ✕, the rows scrolling under it.
class PickerSheet extends StatelessWidget {
  const PickerSheet({
    super.key,
    required this.title,
    this.about,
    required this.children,
  });

  final String title;

  /// What the rows' numbers are of, under the title; the sheet covers the year on the screen.
  final String? about;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: theme.textTheme.titleLarge),
                  ),
                ),
                IconButton(
                  tooltip: 'Zamknij',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          if (about case final String about)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                about,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: FriendsheetPalette.of(context).textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(
                bottom: 16 + MediaQuery.paddingOf(context).bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row of [PickerSheet]: the label (700), something on the right in the muted colour, and for the chosen one the
/// "chosen" role with ✓ (style.md: "niebieski to wybór").
class PickerRow extends StatelessWidget {
  const PickerRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.aside,
  });

  final String label;
  final String? aside;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final Color ink = selected ? p.onSelected : p.text;
    return Semantics(
      button: true,
      selected: selected,
      label: [label, ?aside].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? p.selected : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: ink,
                      ),
                    ),
                  ),
                  if (aside case final String text)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Text(
                        text,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: selected ? p.onSelected : p.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (selected)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Icon(Icons.check_rounded, color: p.onSelected),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
