import 'dart:async';

import 'package:flutter/material.dart';

import '../activities/activity_tree.dart';
import '../data/database.dart';
import '../stats/stats_data.dart';
import '../stats/stats_rules.dart';
import 'polish.dart';
import 'stats_race.dart';
import 'stats_row.dart';
import 'stats_screen.dart';
import 'theme.dart';

/// "Kto przy: …" (ISSUE-016, statystyki.md #ST11; D2 = U-a — opened from an activity's row instead of the first
/// version's chooser): who was at the activity's meetings in a year, from the highest sum, without a comparison. The
/// year changes here as on the statistics, at the bottom, the activity stays; the rows drive to their new places (R-a).
/// Reads only.
class StatsActivityScreen extends StatefulWidget {
  const StatsActivityScreen({
    super.key,
    required this.database,
    required this.data,
    required this.activityId,
    required this.year,
    required this.personScreen,
    this.groupId,
  });

  final FriendsheetDatabase database;

  /// The statistics' reading: the years, the people, the activities, the groups.
  final StatsData data;
  final int activityId;
  final int year;
  final int? groupId;
  final Widget Function(int personId) personScreen;

  @override
  State<StatsActivityScreen> createState() => _StatsActivityScreenState();
}

class _StatsActivityScreenState extends State<StatsActivityScreen> {
  late Future<WhoAt> _who = readWhoAt(widget.database, widget.activityId);
  WhoAt? _known;
  late int _year = widget.year;
  late int? _groupId = widget.groupId;

  Future<void> _openPerson(int id) async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => widget.personScreen(id)));
    if (!mounted) return;
    setState(() {
      _who = readWhoAt(widget.database, widget.activityId);
    });
  }

  Future<void> _chooseYear() async {
    final int? chosen = await showYearSheet(
      context,
      years: widget.data.years,
      chosen: _year,
    );
    if (chosen != null && mounted) setState(() => _year = chosen);
  }

  Future<void> _chooseGroup() async {
    final int? chosen = await showGroupFilterSheet(
      context,
      groups: widget.data.groups,
      chosen: _groupId,
    );
    if (chosen != null && mounted) {
      setState(() => _groupId = chosen == allPeople ? null : chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final StatsData data = widget.data;
    final ActivityNode? node = data.activities[widget.activityId];
    final String name = node?.name.trim() ?? '?';
    return FutureBuilder<WhoAt>(
      future: _who,
      builder: (context, snapshot) {
        if (snapshot.hasData) _known = snapshot.data;
        final WhoAt? who = snapshot.data ?? _known;
        return Scaffold(
          // #ST1: the activity's name, two lines at most; #ST6.
          appBar: AppBar(
            title: Text(
              'Kto przy: $name',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              if (who != null)
                GroupBarButton(onTap: () => unawaited(_chooseGroup())),
            ],
          ),
          body: SafeArea(
            top: false,
            child: snapshot.hasError && who == null
                ? const StatsMessage(
                    'Nie udało się odczytać dziennika. Szczegóły: ⋮\u00a0→ Stan danych.',
                    error: true,
                  )
                : who == null
                ? const StatsCounting()
                : _content(context, data, node, who),
          ),
          // #ST2 at the bottom, under the thumb.
          bottomNavigationBar: who == null
              ? null
              : YearDock(
                  child: YearBar(
                    years: data.years,
                    year: _year,
                    people: data.peopleIn(_year),
                    onYear: (y) => setState(() => _year = y),
                    onChoose: () => unawaited(_chooseYear()),
                  ),
                ),
        );
      },
    );
  }

  Widget _content(
    BuildContext context,
    StatsData data,
    ActivityNode? node,
    WhoAt who,
  ) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final int year = _year;
    final int? groupId = _groupId;
    final int meetings = who.meetingsByYear[year] ?? 0;
    final String? parent = node?.parentId == null
        ? null
        : data.activities[node!.parentId]?.name.trim();
    final List<StatsEntry> list = who.rows(
      year,
      tie: data.comparePersons,
      only: groupId == null ? null : (data.members[groupId] ?? const <int>{}),
    );
    final int max = list.isEmpty ? 0 : list.first.value;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              [
                if (parent != null) 'w: $parent',
                '${groupedNumber(meetings)}\u00a0${plural(meetings, 'spotkanie', 'spotkania', 'spotkań')} w\u00a0$year',
              ].join(' · '),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: p.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (groupId != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: GroupChosenTile(
                  name: groupName(data, groupId),
                  onTap: () => setState(() => _groupId = null),
                ),
              ),
            ),
          if (list.isEmpty)
            StatsMessage(
              noPeopleAt(data, year, groupId: groupId, meetings: meetings),
              inList: true,
            ),
          RaceColumn(
            round: (year, groupId),
            children: [
              for (final StatsEntry e in list)
                personStatsRow(
                  data,
                  e,
                  key: ValueKey<int>(e.id),
                  max: max,
                  year: year,
                  cumulative: false,
                  compare: false,
                  onTap: () => unawaited(_openPerson(e.id)),
                ),
            ],
          ),
          const StatsFoot(
            'Suma wag spotkań z\u00a0tą aktywnością, na których ta osoba była.',
          ),
        ],
      ),
    );
  }
}
