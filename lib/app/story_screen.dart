import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/database.dart';
import '../meetings/meeting_rules.dart';
import '../meetings/search.dart';
import '../stats/stats_data.dart' show YearCount;
import '../story/story_data.dart';
import '../story/story_rules.dart';
import '../topics/topic_rules.dart';
import 'activity_icons.dart';
import 'bar_title.dart';
import 'choice_tile.dart';
import 'lip_button.dart';
import 'meeting_screen.dart';
import 'polish.dart';
import 'show_mode.dart';
import 'stats_row.dart';
import 'stats_screen.dart' show StatsCounting, StatsMessage;
import 'story_entry.dart';
import 'story_link.dart';
import 'story_people_sheet.dart';
import 'theme.dart';
import 'undo_bar.dart';

/// What a story shows — handed over when the showing mode starts from it (ISSUE-020), so the people looking on see what
/// the author had in front of them. [atLeast] null — everyone, [year] null — the opening one.
typedef StoryView = ({
  List<int> people,
  int? atLeast,
  int? year,
  bool allYears,
});

/// The shared story (ISSUE-019; vault 05_DESIGN/wspolna-historia.md — the element numbers in comments are its #): what
/// the author did with a person, a pair or a group, year by year — the meetings with their notes and photos, the
/// repeating ones folded into one, and the topics. Reads only.
class StoryScreen extends StatefulWidget {
  const StoryScreen({
    super.key,
    required this.database,
    required this.people,
    required this.meetingScreen,
    this.mediaDir,
    this.view,
    this.onShow,
    this.clock = DateTime.now,
  });

  final FriendsheetDatabase database;

  /// The N and the year to open with; null — the defaults.
  final StoryView? view;

  /// "Pokaż innym" (#W1a, ISSUE-020) with what stands here; without it — in the showing mode itself — no such button.
  final Future<void> Function(BuildContext context, StoryView view)? onShow;

  /// Whose story; empty — the sheet #W10 opens first, and closing it goes back.
  final List<int> people;
  final Widget Function(int meetingId) meetingScreen;
  final Directory? mediaDir;
  final DateTime Function() clock;

  @override
  State<StoryScreen> createState() => _StoryScreenState();
}

class _StoryScreenState extends State<StoryScreen> {
  late Future<StoryData> _data = _read();
  StoryData? _known;
  late List<int> _chosen = [...widget.people];

  /// "At least N of M"; null — everyone (the default of PROJECT_BRIEF §3c).
  late int? _atLeast = widget.view?.atLeast;
  late int? _year = widget.view?.year;
  late bool _allYears = widget.view?.allYears ?? false;
  bool _topicsOpen = false;

  /// Folded entries opened to their days and entries with all their notes, by the newest meeting.
  final Set<int> _unfolded = {};
  final Set<int> _allNotes = {};
  final ScrollController _scroll = ScrollController();

  String get _today => calendarDay(widget.clock());

  @override
  void initState() {
    super.initState();
    if (widget.people.isEmpty) unawaited(_askFirst());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<StoryData> _read() async {
    final StoryData data = await readStory(widget.database, today: _today);
    _known = data;
    // Someone deleted meanwhile leaves the choice; nobody left — back.
    final bool had = _chosen.isNotEmpty;
    _chosen = [
      for (final int id in _chosen)
        if (data.people.containsKey(id)) id,
    ];
    if (had && _chosen.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    }
    return data;
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _data = _read();
    });
  }

  /// From the start's menu: first whose story.
  Future<void> _askFirst() async {
    final StoryData data;
    try {
      data = await _data;
    } on Object {
      return; // The screen says it could not read.
    }
    if (!mounted) return;
    final List<int>? people = await showStoryPeopleSheet(
      context,
      data: data,
      chosen: const [],
    );
    if (!mounted) return;
    if (people == null) {
      Navigator.of(context).pop();
    } else {
      _choose(people);
    }
  }

  Future<void> _changePeople(StoryData data) async {
    final List<int>? people = await showStoryPeopleSheet(
      context,
      data: data,
      chosen: _chosen,
    );
    if (people != null && mounted) _choose(people);
  }

  void _choose(List<int> people) {
    setState(() {
      _chosen = people;
      _atLeast = null;
      _year = null;
      _topicsOpen = false;
    });
    _toTop();
  }

  void _toTop() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _chooseAttendance(
    List<Attendance> choices,
    int now, {
    required int year,
  }) async {
    final int? picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => PickerSheet(
        title: 'Ilu z\u00a0nich razem?',
        about: _allYears ? 'Wszystkie lata' : 'W\u00a0$year',
        children: [
          for (final Attendance choice in choices)
            PickerRow(
              label: choice.atLeast == _chosen.length && _chosen.length > 2
                  ? 'Wszyscy (${_chosen.length})'
                  : attendanceText(choice.atLeast, _chosen.length),
              aside: meetingsText(choice.meetings),
              selected: choice.atLeast == now,
              onTap: () => Navigator.of(context).pop(choice.atLeast),
            ),
        ],
      ),
    );
    if (picked != null && mounted) _setAtLeast(picked);
  }

  void _setAtLeast(int n) {
    setState(() => _atLeast = n == _chosen.length ? null : n);
    _toTop();
  }

  void _setYear(int year) {
    if (year == _year) return;
    setState(() => _year = year);
    _toTop();
  }

  Future<void> _open(int meetingId) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final MeetingScreenResult? result = await Navigator.of(context)
        .push<MeetingScreenResult>(
          MaterialPageRoute(builder: (_) => widget.meetingScreen(meetingId)),
        );
    if (!mounted) return;
    _reload();
    if (result case MeetingDeleted(:final snapshot, :final mediaDir)) {
      unawaited(
        showUndoBar(
          messenger,
          database: widget.database,
          mediaDir: mediaDir,
          message: 'Usunięto „${snapshot.meeting.name.trim()}”.',
          snapshot: snapshot,
          onRestored: _reload,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<StoryData>(
    future: _data,
    builder: (context, snapshot) {
      final StoryData? data = snapshot.data ?? _known;
      final _Shown? shown = data == null || _chosen.isEmpty
          ? null
          : _work(data);
      final bool wide = hasTwoColumns(context);
      final AppBar bar = _bar(context, data, shown, wide: wide);
      final Widget? years = shown == null || _allYears || shown.all.isEmpty
          ? null
          : _years(context, shown);
      if (wide && data != null && shown != null) {
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: statusBarFor(Theme.of(context).brightness),
          child: Scaffold(
            body: SafeArea(child: _columns(context, data, shown, bar, years)),
          ),
        );
      }
      return Scaffold(
        appBar: bar,
        body: SafeArea(
          top: false,
          child: snapshot.hasError && data == null
              ? const StatsMessage(
                  'Nie udało się odczytać historii.',
                  error: true,
                )
              : data == null
              ? const StatsCounting(text: 'Czytam historię…')
              : shown == null
              ? const SizedBox.shrink()
              : CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    SliverToBoxAdapter(child: _header(context, data, shown)),
                    ..._entries(context, data, shown),
                  ],
                ),
        ),
        // #W8 — the bar of the statistics, under the thumb.
        bottomNavigationBar: years,
      );
    },
  );

  /// #W1: the title, "Pokaż innym" and "Zmień". With large text, or in the narrow column of a wide screen, the word
  /// would leave the title a third of the bar (BarTitle makes it smaller), so only its icon stays. In the showing mode
  /// "Kto?" in its place: a pencil means correcting, and nothing is corrected there (ui review of ISSUE-020).
  AppBar _bar(
    BuildContext context,
    StoryData? data,
    _Shown? shown, {
    required bool wide,
  }) {
    final Color accent = Theme.of(context).colorScheme.primary;
    final Future<void> Function(BuildContext, StoryView)? onShow =
        widget.onShow;
    final bool showing = Showing.of(context);
    final bool large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final IconData icon = showing ? Icons.group_rounded : Icons.edit_rounded;
    final String about = showing ? 'Wybierz inne osoby' : 'Zmień osoby';
    return AppBar(
      title: const BarTitle(StoryLink.title),
      actions: data == null || shown == null
          ? null
          : [
              // #W1a
              if (onShow != null)
                IconButton(
                  onPressed: () => unawaited(
                    onShow(context, (
                      people: [..._chosen],
                      atLeast: _atLeast,
                      year: _year,
                      allYears: _allYears,
                    )),
                  ),
                  icon: const Icon(Icons.co_present_rounded),
                  color: accent,
                  tooltip: 'Pokaż innym',
                ),
              if (large || wide && !showing)
                IconButton(
                  onPressed: () => unawaited(_changePeople(data)),
                  icon: Icon(icon),
                  color: accent,
                  tooltip: about,
                )
              else
                TextButton.icon(
                  onPressed: () => unawaited(_changePeople(data)),
                  // Short enough for the narrow column, but not with its icon.
                  icon: wide ? null : Icon(icon, size: 20),
                  label: Text(
                    showing ? 'Kto?' : 'Zmień',
                    semanticsLabel: about,
                  ),
                ),
            ],
    );
  }

  /// #W8
  Widget _years(BuildContext context, _Shown shown) => YearDock(
    child: YearBar(
      years: shown.years,
      year: shown.year,
      caption: meetingsText(shown.inView.length),
      onYear: _setYear,
      onChoose: () async {
        final int? year = await showYearSheet(
          context,
          years: shown.years,
          chosen: shown.year,
        );
        if (year != null && mounted) _setYear(year);
      },
    ),
  );

  /// The wide layout (pokazywanie.md → Wide layout): a phone held sideways has width to spare and no height, so
  /// everything about the choice stands at the left and the entries get the whole height.
  Widget _columns(
    BuildContext context,
    StoryData data,
    _Shown shown,
    AppBar bar,
    Widget? years,
  ) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(
        width: (MediaQuery.sizeOf(context).width * 0.36).clamp(300, 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The safe area stands around both columns already.
            MediaQuery.removePadding(
              context: context,
              removeTop: true,
              removeLeft: true,
              removeRight: true,
              child: bar,
            ),
            Expanded(
              child: SingleChildScrollView(
                primary: false,
                child: _header(context, data, shown),
              ),
            ),
            if (years != null)
              MediaQuery.removePadding(
                context: context,
                removeBottom: true,
                child: years,
              ),
          ],
        ),
      ),
      const VerticalDivider(width: 1),
      Expanded(
        child: CustomScrollView(
          controller: _scroll,
          slivers: [
            const SliverPadding(padding: EdgeInsets.only(top: 8)),
            ..._entries(context, data, shown),
          ],
        ),
      ),
    ],
  );

  /// Everything the screen shows for the choice of the moment.
  _Shown _work(StoryData data) {
    final Set<int> people = _chosen.toSet();
    final int atLeast = _atLeast ?? people.length;
    final int thisYear = widget.clock().year;
    final int year = _year ??=
        storyOpeningYear(data.meetings, people, thisYear: thisYear) ?? thisYear;
    final List<StoryMeeting> all = storyMeetings(
      data.meetings,
      people,
      atLeast: atLeast,
    );
    final Map<int, int> years = storyYears(all);
    return _Shown(
      people: people,
      atLeast: atLeast,
      year: year,
      all: all,
      inView: _allYears
          ? all
          : [
              for (final StoryMeeting m in all)
                if (m.year == year) m,
            ],
      // The year in view stays in the list also with no meetings, so the arrows know where they stand.
      years: [
        for (final int y in {
          ...years.keys,
          year,
        }.toList()..sort((a, b) => b.compareTo(a)))
          YearCount(y, years[y] ?? 0),
      ],
      choices: attendanceChoices(
        _allYears
            ? data.meetings
            : [
                for (final StoryMeeting m in data.meetings)
                  if (m.year == year) m,
              ],
        people,
      ),
      ever: data.meetings.any((m) => m.countOf(people) > 0),
      proposal: all.isEmpty ? _proposal(data, people) : null,
    );
  }

  /// For people who never met complete: the largest N of the whole history that gives anything.
  Attendance? _proposal(StoryData data, Set<int> people) => attendanceChoices(
    data.meetings,
    people,
  ).where((c) => c.meetings > 0).firstOrNull;

  /// #W7: the entries, or why there are none.
  List<Widget> _entries(BuildContext context, StoryData data, _Shown s) {
    final List<StoryEntry> entries = foldStory(s.inView);
    final Map<int, int> perYear = storyYears(s.inView);
    // #W7b: years as headers when all of them are shown.
    final List<Object> items = [];
    int? year;
    for (final StoryEntry e in entries) {
      if (_allYears && e.year != year) items.add(year = e.year);
      items.add(e);
    }
    final String today = _today;
    return [
      if (s.inView.isEmpty)
        SliverToBoxAdapter(child: _nothing(context, s))
      else
        SliverList.builder(
          itemCount: items.length,
          itemBuilder: (context, i) => switch (items[i]) {
            final StoryEntry e => StoryEntryTile(
              data: data,
              entry: e,
              chosen: _chosen,
              today: today,
              unfolded: _unfolded.contains(e.newest.id),
              allNotes: _allNotes.contains(e.newest.id),
              onUnfold: () => _toggle(_unfolded, e.newest.id),
              onAllNotes: () => _toggle(_allNotes, e.newest.id),
              openMeeting: (id) => unawaited(_open(id)),
              mediaDir: widget.mediaDir,
              meetingScreen: widget.meetingScreen,
              onPhotosClosed: _reload,
            ),
            final Object y => _yearHeader(context, y as int, perYear[y]!),
          },
        ),
      const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
    ];
  }

  void _toggle(Set<int> set, int id) => setState(() {
    if (!set.remove(id)) set.add(id);
  });

  Widget _yearHeader(BuildContext context, int year, int meetings) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
    child: Semantics(
      header: true,
      label: '$year, ${meetingsText(meetings)}',
      excludeSemantics: true,
      child: Text(
        '$year · $meetings',
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    ),
  );

  Widget _header(BuildContext context, StoryData data, _Shown s) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ThemeData theme = Theme.of(context);
    final int m = _chosen.length;
    final GroupOption? group = m > 2 ? data.groupOf(s.people) : null;
    final List<PersonOption> people = [
      for (final int id in _chosen) ?data.people[id],
    ];
    final TextStyle? muted = theme.textTheme.bodyMedium?.copyWith(
      color: p.textMuted,
      fontWeight: FontWeight.w600,
    );
    final int total = s.all.length;
    final int now = s.choices.lastWhere((c) => c.atLeast >= s.atLeast).atLeast;
    final List<({int id, int meetings})> often = s.inView.length < 3
        ? const []
        : [
            // Once is not often.
            for (final ({int id, int meetings}) one in frequentIn(
              s.inView,
              tie: data.compareActivities,
            ))
              if (one.meetings > 1) one,
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // #W2
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            children: [
              ExcludeSemantics(
                child: group != null
                    ? GroupDisc(id: group.id, icon: group.icon, size: 56)
                    : m == 1
                    ? InitialDisc(
                        id: people.first.id,
                        text: people.first.firstName,
                        size: 56,
                      )
                    : OverlappingDiscs(
                        ring: p.background,
                        size: 40,
                        discs: [
                          for (final PersonOption person in people.take(3))
                            InitialDisc(
                              id: person.id,
                              text: person.firstName,
                              size: 40,
                            ),
                        ],
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    screenHeadline(context, storyTitle(data, _chosen, group)),
                    if (group != null)
                      Text(
                        '$m\u00a0${plural(m, 'osoba', 'osoby', 'osób')}',
                        style: muted,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (!s.ever)
          const SizedBox.shrink()
        else ...[
          // #W3
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (m > 1)
                  ChoiceTile(
                    label: attendanceText(s.atLeast, m),
                    selected: s.atLeast < m,
                    selectedIcon: Icons.expand_more_rounded,
                    trailing: s.atLeast < m
                        ? null
                        : Icon(
                            Icons.expand_more_rounded,
                            size: 20,
                            color: theme.colorScheme.primary,
                          ),
                    tapHint: 'wybrać, ilu z\u00a0nich razem',
                    onTap: () => unawaited(
                      _chooseAttendance(s.choices, now, year: s.year),
                    ),
                  ),
                ChoiceTile(
                  label: 'Wszystkie lata',
                  selected: _allYears,
                  trailing: _allYears
                      ? null
                      : Icon(
                          Icons.circle_outlined,
                          size: 20,
                          color: p.textMuted,
                        ),
                  onTap: () {
                    setState(() => _allYears = !_allYears);
                    _toTop();
                  },
                ),
              ],
            ),
          ),
          // #W4: the whole story of this choice; for the reader also the year in view, announced when it changes.
          if (total > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Semantics(
                liveRegion: true,
                label: [
                  _totalText(total, s),
                  if (!_allYears) 'w\u00a0${s.year}: ${s.inView.length}',
                ].join(', '),
                excludeSemantics: true,
                child: Text(_totalText(total, s), style: muted),
              ),
            ),
          // #W5
          if (often.isNotEmpty) ...[
            // Of what is in view — not of the whole history counted just above.
            _label(
              context,
              _allYears ? 'Najczęściej' : 'Najczęściej w\u00a0${s.year}',
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: Wrap(
                spacing: 16,
                runSpacing: 8,
                children: [
                  for (final ({int id, int meetings}) one in often)
                    _Often(data: data, id: one.id, meetings: one.meetings),
                ],
              ),
            ),
          ],
          // #W6
          _topics(context, data, s),
          const SizedBox(height: 4),
        ],
      ],
    );
  }

  /// With "at least 1" also meetings with one of them alone count, so nothing is "shared".
  String _totalText(int total, _Shown s) => s.atLeast == 1
      ? '${meetingsText(total)} od\u00a0${s.all.last.year}'
      : '${groupedNumber(total)}\u00a0${plural(total, 'wspólne spotkanie', 'wspólne spotkania', 'wspólnych spotkań')} od\u00a0${s.all.last.year}';

  Widget _label(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    ),
  );

  /// #W6: the topics of the chosen in one row; opened — the open ones, then those discussed in the year in view.
  Widget _topics(BuildContext context, StoryData data, _Shown s) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ThemeData theme = Theme.of(context);
    final ({List<SharedTopic> open, List<SharedTopic> discussed}) topics =
        storyTopics(data.topics, _chosen, year: _allYears ? null : s.year);
    if (topics.open.isEmpty && topics.discussed.isEmpty) {
      return const SizedBox.shrink();
    }
    // The number promises something to talk about, so it counts the open ones.
    final (String title, int n) = topics.open.isEmpty
        ? ('Omówione tematy', topics.discussed.length)
        : ('Tematy do rozmowy', topics.open.length);
    void toggle() => setState(() => _topicsOpen = !_topicsOpen);
    Widget row(SharedTopic t) {
      final String line = [
        if (_chosen.length > 1) t.personIds.map(data.label).join(' i\u00a0'),
        ?whenPolish(t.label),
      ].join(' · ');
      return Padding(
        padding: const EdgeInsets.fromLTRB(StoryEntryTile.indent, 6, 16, 6),
        child: MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.content, style: theme.textTheme.bodyLarge),
              if (line.isNotEmpty) Text(line, style: smallMuted(context)),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _topicsOpen,
          label: '$title, $n',
          excludeSemantics: true,
          onTap: toggle,
          child: InkWell(
            onTap: toggle,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    SizedBox(
                      width: 40,
                      child: Icon(Icons.forum_rounded, color: p.textMuted),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '$title ·\u00a0$n',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Icon(
                      _topicsOpen
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      color: theme.colorScheme.primary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_topicsOpen) ...[
          for (final SharedTopic t in topics.open) row(t),
          if (topics.discussed.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                StoryEntryTile.indent,
                8,
                16,
                2,
              ),
              child: Semantics(
                header: true,
                child: Text(
                  _allYears ? 'Omówione' : 'Omówione w\u00a0${s.year}',
                  style: smallMuted(
                    context,
                  )?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          for (final SharedTopic t in topics.discussed) row(t),
        ],
      ],
    );
  }

  /// No meetings in view (→ States): why, and the largest N that gives any — in the year in view, and for people who
  /// never met complete and have nothing in that year either, in the whole history.
  Widget _nothing(BuildContext context, _Shown s) {
    final int m = _chosen.length;
    final String when = _allYears ? '' : 'W\u00a0${s.year} ';
    final String text = !s.ever
        ? (m == 1 ? 'Jeszcze bez spotkań.' : 'Jeszcze bez wspólnych spotkań.')
        : s.all.isEmpty
        ? (m == 2
              ? 'Jeszcze bez wspólnych spotkań.'
              : 'Jeszcze nigdy w\u00a0komplecie.')
        : m == 1
        ? '${when}nie było spotkań.'
        : m == 2 || s.choices.last.meetings == 0
        ? _sentence('${when}nie było wspólnych spotkań.')
        : s.atLeast == m
        ? _sentence('${when}ani razu w\u00a0komplecie.')
        : _sentence('${when}nie było tylu osób naraz.');
    final Attendance? best = s.choices
        .where((c) => c.meetings > 0 && c.atLeast < s.atLeast)
        .firstOrNull;
    final Attendance? ever = best == null ? s.proposal : null;
    // The sentence about "never" does not say the year the number is of.
    final String of = s.all.isEmpty && !_allYears ? ' w\u00a0${s.year}' : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StatsMessage(text, inList: true),
        if (best != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: LipButton.outlined(
              label:
                  '${attendanceText(best.atLeast, m)} ·\u00a0${meetingsText(best.meetings)}$of',
              onPressed: () => _setAtLeast(best.atLeast),
            ),
          )
        else if (ever != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: LipButton.outlined(
              label:
                  '${attendanceText(ever.atLeast, m)} ·\u00a0${meetingsText(ever.meetings)}',
              onPressed: () {
                _allYears = true;
                _setAtLeast(ever.atLeast);
              },
            ),
          ),
      ],
    );
  }

  String _sentence(String text) => text[0].toUpperCase() + text.substring(1);
}

/// What [_StoryScreenState._work] worked out.
class _Shown {
  const _Shown({
    required this.people,
    required this.atLeast,
    required this.year,
    required this.all,
    required this.inView,
    required this.years,
    required this.choices,
    required this.ever,
    required this.proposal,
  });

  final Set<int> people;
  final int atLeast;
  final int year;

  /// Every meeting of the choice, and those of the year in view (all of them with "Wszystkie lata").
  final List<StoryMeeting> all;
  final List<StoryMeeting> inView;
  final List<YearCount> years;
  final List<Attendance> choices;

  /// Any of the chosen was at any meeting.
  final bool ever;

  /// Only for people who never met complete ([all] is empty).
  final Attendance? proposal;
}

/// "12 spotkań".
String meetingsText(int n) =>
    '${groupedNumber(n)}\u00a0${plural(n, 'spotkanie', 'spotkania', 'spotkań')}';

/// "Wszyscy", for two "Razem", otherwise "Co najmniej 3 z 5" (#W3, #W9).
String attendanceText(int atLeast, int of) => atLeast == of
    ? (of == 2 ? 'Razem' : 'Wszyscy')
    : 'Co najmniej $atLeast\u00a0z\u00a0$of';

/// #W2: the full name of one, the group's name, "Testowa i Zmyślony", "Testowa, Zmyślony, Wymyślona +2".
String storyTitle(StoryData data, List<int> chosen, GroupOption? group) {
  if (group != null) return group.name.trim();
  if (chosen.length == 1) return data.people[chosen.first]!.fullName.trim();
  final List<String> labels = [for (final int id in chosen) data.label(id)];
  return labels.length == 2 ? labels.join(' i\u00a0') : whoLine(labels);
}

/// #W5: an activity and how many of the meetings in view had it.
class _Often extends StatelessWidget {
  const _Often({required this.data, required this.id, required this.meetings});

  final StoryData data;
  final int id;
  final int meetings;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String name = data.activities[id]?.name.trim() ?? '?';
    return Semantics(
      label: '$name, ${meetingsText(meetings)}',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ActivityDisc(
            id: id,
            parentId: data.activities[id]?.parentId,
            icon: data.activities[id]?.icon,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text.rich(
              TextSpan(
                text: name,
                children: [
                  TextSpan(
                    text: '\u00a0$meetings',
                    style: TextStyle(color: p.textMuted),
                  ),
                ],
              ),
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
