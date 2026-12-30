import 'dart:async';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../groups/group_list.dart';
import '../meetings/meeting_rules.dart';
import '../stats/stats_data.dart';
import '../stats/stats_rules.dart';
import 'bar_title.dart';
import 'choice_tile.dart';
import 'polish.dart';
import 'stats_activity_screen.dart';
import 'stats_race.dart';
import 'stats_row.dart';
import 'theme.dart';

/// The statistics (ISSUE-016; vault 05_DESIGN/statystyki.md — the element numbers in comments are its #): one row of
/// tiles — "Z kim" or "Co", and "Łącznie" — over the ranking, and the year with its arrows at the bottom, under the
/// thumb (round 2 of stop #2). "Z kim" — the people of the year or up to its end; "Co" — the activities as families; an
/// activity opens "Kto przy", a person their screen. The rows drive to their new places when the year, the mode or the
/// group changes (R-a). Reads only. The year, the tab, the mode and the group live while the screen is on the stack
/// (ST-f).
class StatsScreen extends StatefulWidget {
  const StatsScreen({
    super.key,
    required this.database,
    required this.personScreen,
    this.clock = DateTime.now,
  });

  final FriendsheetDatabase database;
  final Widget Function(int personId) personScreen;
  final DateTime Function() clock;

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  late Future<StatsData> _data = _read();
  StatsData? _known;
  int? _year;
  bool _what = false;
  bool _cumulative = false;
  int? _groupId;
  final ScrollController _scroll = ScrollController();

  Future<StatsData> _read() =>
      readStats(widget.database, today: calendarDay(widget.clock()));

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// After a person's or an activity's screen: read again (a name may have changed), the choices kept.
  void _reload() {
    if (!mounted) return;
    setState(() {
      _data = _read();
    });
  }

  Future<void> _push(Widget Function() screen) async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => screen()));
    _reload();
  }

  Future<void> _chooseYear(StatsData data, int year) async {
    final int? chosen = await showYearSheet(
      context,
      years: data.years,
      chosen: year,
    );
    if (chosen != null && mounted) setState(() => _year = chosen);
  }

  Future<void> _chooseGroup(StatsData data) async {
    final int? chosen = await showGroupFilterSheet(
      context,
      groups: data.groups,
      chosen: _groupId,
    );
    if (chosen != null && mounted) {
      setState(() => _groupId = chosen == allPeople ? null : chosen);
    }
  }

  /// #ST4: the other list, from its top.
  void _tab(bool what) {
    if (what == _what) return;
    setState(() => _what = what);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<StatsData>(
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.hasData) _known = snapshot.data;
        final StatsData? data = snapshot.data ?? _known;
        final StatsData? shown = data == null || data.isEmpty ? null : data;
        final int? year = shown == null
            ? null
            : _year ??= defaultYear(
                shown.years.map((y) => y.year),
                widget.clock().year,
              )!;
        return Scaffold(
          // #ST1, and #ST6 on "Z kim".
          appBar: AppBar(
            title: const BarTitle('Statystyki'),
            actions: [
              if (shown != null && !_what)
                GroupBarButton(onTap: () => unawaited(_chooseGroup(shown))),
            ],
          ),
          body: SafeArea(
            top: false,
            child: snapshot.hasError && data == null
                ? const StatsMessage(
                    'Nie udało się odczytać dziennika. Szczegóły: ⋮\u00a0→ Stan danych.',
                    error: true,
                  )
                : data == null
                ? const StatsCounting()
                : shown == null
                ? const StatsMessage(
                    'Statystyki pojawią się po pierwszym spotkaniu.',
                  )
                : _content(context, shown, year!),
          ),
          // #ST2 at the bottom, under the thumb.
          bottomNavigationBar: shown == null
              ? null
              : YearDock(
                  child: YearBar(
                    years: shown.years,
                    year: year!,
                    people: shown.peopleIn(year),
                    onYear: (y) => setState(() => _year = y),
                    onChoose: () => unawaited(_chooseYear(shown, year)),
                  ),
                ),
        );
      },
    );
  }

  Widget _content(BuildContext context, StatsData data, int year) {
    final int? groupId = _groupId;
    // #ST4, #ST5 and the chosen group (#ST6): one row, two when there is no room.
    final Widget tiles = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Wrap(
        spacing: 16,
        runSpacing: 4,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ChoiceTile(
                label: 'Z\u00a0kim',
                selected: !_what,
                onTap: () => _tab(false),
              ),
              const SizedBox(width: 8),
              ChoiceTile(label: 'Co', selected: _what, onTap: () => _tab(true)),
            ],
          ),
          if (!_what)
            ChoiceTile(
              label: 'Łącznie',
              semanticsLabel: 'Łącznie do $year',
              selected: _cumulative,
              // Off: an empty circle where the ✓ stands — a switch, and the same width in both states, so the tile does
              // not jump to the next row under the finger (ui review, round 2: 200 % at 360 dp).
              trailing: _cumulative
                  ? null
                  : Icon(
                      Icons.circle_outlined,
                      size: 20,
                      color: FriendsheetPalette.of(context).textMuted,
                    ),
              onTap: () => setState(() => _cumulative = !_cumulative),
            ),
          if (!_what && groupId != null)
            GroupChosenTile(
              name: groupName(data, groupId),
              onTap: () => setState(() => _groupId = null),
            ),
        ],
      ),
    );
    final Widget race;
    final String foot;
    String? none;
    if (_what) {
      final List<ActivityRanked> list = data.activityRows(year);
      final int max = list.fold(
        0,
        (m, r) => r.entry.value > m ? r.entry.value : m,
      );
      race = RaceColumn(
        key: const ValueKey<String>('activities'),
        round: year,
        children: [
          for (final ActivityRanked r in list)
            activityStatsRow(
              data,
              r,
              key: ValueKey<int>(r.entry.id),
              max: max,
              year: year,
              onTap: () => unawaited(
                _push(
                  () => StatsActivityScreen(
                    database: widget.database,
                    data: data,
                    activityId: r.entry.id,
                    year: year,
                    groupId: _groupId,
                    personScreen: widget.personScreen,
                  ),
                ),
              ),
            ),
        ],
      );
      if (list.isEmpty) none = 'W\u00a0$year nie zapisano aktywności.';
      foot =
          'Liczba to suma wag spotkań z\u00a0tą aktywnością. Nadrzędna liczy też spotkania zapisane z\u00a0podrzędną.';
    } else {
      final List<StatsEntry> list = data.interactions(
        year,
        cumulative: _cumulative,
        groupId: groupId,
      );
      final int max = list.isEmpty ? 0 : list.first.value;
      race = RaceColumn(
        key: const ValueKey<String>('people'),
        round: (year, _cumulative, groupId),
        children: [
          for (final StatsEntry e in list)
            personStatsRow(
              data,
              e,
              key: ValueKey<int>(e.id),
              max: max,
              year: year,
              cumulative: _cumulative,
              onTap: () => unawaited(_push(() => widget.personScreen(e.id))),
            ),
        ],
      );
      if (list.isEmpty) {
        none = _noPeople(data, year, groupId: groupId, cumulative: _cumulative);
      }
      foot =
          'Liczba to suma wag spotkań. Spotkanie liczy się w\u00a0całości każdej osobie, która na nim była.';
    }
    return SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          tiles,
          if (none case final String text) StatsMessage(text, inList: true),
          race,
          StatsFoot(foot),
        ],
      ),
    );
  }
}

/// The value [showGroupFilterSheet] hands back for "Wszystkie osoby".
const int allPeople = -1;

/// A group's name for #ST6 and the sentences; "?" for a group gone since the reading.
String groupName(StatsData data, int groupId) => data.groups
    .firstWhere(
      (g) => g.id == groupId,
      orElse: () => const GroupRow(id: 0, name: '?', members: 0),
    )
    .name
    .trim();

/// Why "Z kim" or "Kto przy" has no rows (statystyki.md → States).
String _noPeople(
  StatsData data,
  int year, {
  required int? groupId,
  required bool cumulative,
}) {
  if (groupId != null) {
    return 'Nikt z\u00a0grupy „${groupName(data, groupId)}” nie był na spotkaniu ${cumulative ? 'do końca' : 'w'}\u00a0$year.';
  }
  return cumulative
      ? 'Do końca $year nie zapisano osób na spotkaniach.'
      : 'W\u00a0$year nie zapisano osób na spotkaniach.';
}

/// #ST6 in the bar: "Grupa" with its icon, like "Nowa" on the activities; opens #ST7.
class GroupBarButton extends StatelessWidget {
  const GroupBarButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onTap,
    icon: const Icon(Icons.groups_rounded, size: 20),
    label: const Text(
      'Grupa',
      semanticsLabel: 'Grupa, pokaż w\u00a0rankingu tylko jej osoby',
    ),
  );
}

/// #ST6 with a group chosen: the chosen tile with the group's icon, its name and ✕ — a tap takes the filter off, as the
/// person filter of the meetings' list (lista-spotkan.md #2).
class GroupChosenTile extends StatelessWidget {
  const GroupChosenTile({super.key, required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return ChoiceTile(
      selected: true,
      selectedIcon: Icons.close_rounded,
      leading: Icon(Icons.groups_rounded, size: 20, color: p.onSelected),
      label: name,
      semanticsLabel: 'Tylko grupa: $name',
      tapHint: 'zdjąć filtr',
      onTap: onTap,
    );
  }
}

/// #ST7: "Wszystkie osoby" and the groups in the list's order with their sizes; hands back a group's id, [allPeople],
/// or null when closed.
Future<int?> showGroupFilterSheet(
  BuildContext context, {
  required List<GroupRow> groups,
  required int? chosen,
}) => showModalBottomSheet<int>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => PickerSheet(
    title: 'Pokaż w\u00a0rankingu',
    children: [
      PickerRow(
        label: 'Wszystkie osoby',
        selected: chosen == null,
        onTap: () => Navigator.of(context).pop(allPeople),
      ),
      for (final GroupRow g in groups)
        PickerRow(
          label: g.name.trim(),
          aside:
              '${g.members}\u00a0${plural(g.members, 'osoba', 'osoby', 'osób')}',
          selected: chosen == g.id,
          onTap: () => Navigator.of(context).pop(g.id),
        ),
    ],
  ),
);

/// A sentence instead of a list (statystyki.md → States); in the error colour for [error].
class StatsMessage extends StatelessWidget {
  const StatsMessage(
    this.text, {
    super.key,
    this.error = false,
    this.inList = false,
  });

  final String text;
  final bool error;

  /// Under the tiles of a list, not alone on the screen.
  final bool inList;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, inList ? 12 : 16, 16, 8),
      child: Text(
        text,
        style: theme.textTheme.bodyLarge?.copyWith(
          color: error ? theme.colorScheme.error : null,
        ),
      ),
    );
  }
}

/// The first reading: the indicator and what is being read (style.md → działanie w toku).
class StatsCounting extends StatelessWidget {
  const StatsCounting({super.key, this.text = 'Liczę statystyki…'});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          const SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyLarge?.copyWith(color: p.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

/// #ST10: what the number means, in the muted colour.
class StatsFoot extends StatelessWidget {
  const StatsFoot(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: p.textMuted,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Why "Kto przy" has no rows; shared with stats_activity_screen.dart.
String noPeopleAt(
  StatsData data,
  int year, {
  required int? groupId,
  required int meetings,
}) {
  if (meetings == 0) {
    return 'W\u00a0$year nie było spotkań z\u00a0tą aktywnością.';
  }
  if (groupId != null) {
    return _noPeople(data, year, groupId: groupId, cumulative: false);
  }
  return 'Na spotkaniach z\u00a0tą aktywnością w\u00a0$year nie zapisano osób.';
}
