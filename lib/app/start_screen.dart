import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/material.dart';

import '../backup/backup_service.dart';
import '../backup/backup_settings.dart';
import '../data/database.dart';
import '../meetings/meeting_list.dart';
import '../meetings/meeting_rules.dart';
import '../topics/topic_writer.dart' show undoArchive;
import 'backup_warning.dart';
import 'lip_button.dart';
import 'meeting_list_view.dart';
import 'meeting_screen.dart';
import 'polish.dart';
import 'show_mode.dart';
import 'story_link.dart';
import 'switch_reminder.dart';
import 'topic_question.dart';
import 'undo_bar.dart';
import 'warning_box.dart';

/// The start screen (vault 05_DESIGN/ekran-startowy.md, ISSUE-009): the name, how many meetings the journal holds, the
/// backup warning when something is wrong with the backup (D16 = yes — the same sentences as "Stan danych" #8), the
/// reminder to keep writing in the first version until the switch (ISSUE-023 removes it with "Wczytaj kopię"), and
/// "Nowe spotkanie" within the thumb's reach. The ⋮ menu keeps the rarely used screens — "Stan danych" (ISSUE-005, D1 =
/// A; Material 3: the top app bar's menu holds secondary actions) and "Odtwórz z kopii" (ISSUE-007, odtworzenie.md O2).
/// Below it the list of meetings with its search (ISSUE-010, D1 = E2 — meeting_list_view.dart): the start's header
/// scrolls away, the search field stays pinned.
class StartScreen extends StatefulWidget {
  const StartScreen({
    super.key,
    required this.dataStateScreen,
    this.restoreScreen,
    this.database,
    this.backup,
    this.newMeetingScreen,
    this.meetingScreen,
    this.personsScreen,
    this.activitiesScreen,
    this.statsScreen,
    this.storyScreen,
    this.onShow,
    this.changedOver,
    this.clock = DateTime.now,
  });

  /// Builds the statistics (ISSUE-016, D1 = E-a — "Statystyki" in the bar, left of "Osoby"); without it no button.
  final WidgetBuilder? statsScreen;

  /// The shared story, asking first whose (⋮, ISSUE-019).
  final WidgetBuilder? storyScreen;

  /// Builds the tree of activities (ISSUE-014, D6 = W-a — the first item of ⋮); without it the menu has no such item.
  final WidgetBuilder? activitiesScreen;

  /// Builds the list of people (ISSUE-012, D2 = E-b — "Osoby" in the bar); without it there is no button.
  final WidgetBuilder? personsScreen;

  /// Builds the "Stan danych" screen when the author opens it.
  final WidgetBuilder dataStateScreen;

  /// Builds the "Odtwórz z kopii" screen; without it (tests of other screens) the menu has no such item.
  final WidgetBuilder? restoreScreen;

  /// The journal, for the count of meetings; without it (tests of other screens) the count is not shown.
  final FriendsheetDatabase? database;

  /// The backup, for the warning; without it the warning is not shown.
  final BackupService? backup;

  /// Builds "Nowe spotkanie"; it returns true when a meeting was saved. Without it there is no button.
  final WidgetBuilder? newMeetingScreen;

  /// Builds a meeting's screen for the list (ISSUE-010); without it a row opens nothing.
  final Widget Function(int meetingId)? meetingScreen;

  /// ⋮ → "Pokaż innym" (ISSUE-020); without it the menu has no such item.
  final Future<void> Function(BuildContext context)? onShow;

  /// Rings when a screen opened over the start from outside it — a person from the widget (ISSUE-021) — closed.
  final Listenable? changedOver;

  final DateTime Function() clock;

  @override
  State<StartScreen> createState() => _StartScreenState();
}

/// What the start screen read: the list of meetings (null = could not be read) and the backup settings.
typedef _StartState = ({
  MeetingListData? list,
  BackupSettings? backup,
  bool countFailed,
});

class _StartScreenState extends State<StartScreen> with WidgetsBindingObserver {
  late Future<_StartState> _state = _read();

  /// The last state read, shown while the next read runs — nothing below jumps.
  _StartState? _known;

  /// The search field has focus: "Nowe spotkanie" gives the keyboard its room (lista-spotkan.md #8).
  bool _searching = false;

  /// Notes changed anywhere — "Cofnij" of a note pressed on the list after its meeting's screen closed (przegląd `ui`
  /// ISSUE-011): the rows' "Dopisz" and "· 1 notatka" follow at once.
  StreamSubscription<Object?>? _notesChanged;

  @override
  void initState() {
    super.initState();
    final FriendsheetDatabase? db = widget.database;
    if (db != null) {
      _notesChanged = db
          .tableUpdates(TableUpdateQuery.onAllTables([db.notes]))
          .listen((_) => _reload());
    }
    widget.changedOver?.addListener(_reload);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    unawaited(_notesChanged?.cancel());
    widget.changedOver?.removeListener(_reload);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the background: a background backup may have run meanwhile.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  void _reload() {
    if (!mounted) return;
    // A block, not an arrow: setState must not get the Future back.
    setState(() {
      _state = _read();
    });
  }

  Future<_StartState> _read() async {
    MeetingListData? list;
    bool countFailed = false;
    final FriendsheetDatabase? db = widget.database;
    if (db != null) {
      try {
        list = await readMeetingList(db, today: calendarDay(widget.clock()));
      } on Object {
        countFailed = true;
      }
    }
    BackupSettings? backup;
    try {
      backup = await widget.backup?.readSettings();
    } on Object {
      // An unreadable backup.json is "Stan danych"'s to tell (its #8c repairs it); the start screen stays quiet.
      backup = null;
    }
    final _StartState read = (
      list: list,
      backup: backup,
      countFailed: countFailed,
    );
    _known = read;
    return read;
  }

  Future<void> _open(WidgetBuilder builder) async {
    final Object? result = await Navigator.of(
      context,
    ).push<Object?>(MaterialPageRoute(builder: builder));
    _reload();
    // After the question of "Nowe spotkanie" (#13a, ISSUE-015): "Odhaczono 2 tematy." with "Cofnij".
    final FriendsheetDatabase? db = widget.database;
    if (result is TopicsDiscussed &&
        result.archived.ids.isNotEmpty &&
        db != null &&
        mounted) {
      unawaited(
        showRestoreBar(
          ScaffoldMessenger.of(context),
          message: discussedMessage(result.topics),
          restore: () => undoArchive(db, result.archived),
          restored: reopenedMessage(result.topics),
          failed:
              'Nie udało się przywrócić tematów. Są w kopii: ⋮ → Odtwórz z kopii.',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final WidgetBuilder? restore = widget.restoreScreen;
    final WidgetBuilder? newMeeting = widget.newMeetingScreen;
    final bool showing = Showing.of(context);
    // Sideways the button at the bottom would leave the list one row: the story stands in the bar.
    final bool storyInBar = showing && isWide(context);
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        // #S1: the bar has no title, so its buttons stand in the title's place — there they know the width they have
        // and drop their icons when both do not fit (ISSUE-016, ekran-startowy.md S1; qa: at 200 % on 360 dp they did
        // not).
        titleSpacing: 0,
        title: _BarButtons(
          // The phone's text size, read above the bar: the bar caps its title at 134 % (Flutter 3.41.1,
          // _kMaxTitleTextScaleFactor), and "Osoby" next to ⋮ never was a title (ui review 2026-12-19).
          textScaler: MediaQuery.textScalerOf(context),
          buttons: [
            if (widget.storyScreen case final WidgetBuilder story
                when storyInBar)
              (
                StoryLink.title,
                Icons.auto_stories_rounded,
                () => unawaited(_open(story)),
              ),
            // ISSUE-016 D1 = E-a: the statistics one tap away, left of "Osoby" (ekran-startowy.md → Navigation).
            if (widget.statsScreen case final WidgetBuilder stats)
              (
                'Statystyki',
                Icons.bar_chart_rounded,
                () => unawaited(_open(stats)),
              ),
            // ISSUE-012 D2 = E-b: the people one tap away, next to ⋮ (lista-osob.md → Navigation).
            if (widget.personsScreen case final WidgetBuilder persons)
              ('Osoby', Icons.group_rounded, () => unawaited(_open(persons))),
          ],
        ),
        actions: [
          // In the showing mode everything behind ⋮ is the author's own (pokazywanie.md #T3).
          if (showing)
            // The buttons' own margin shrinks with large text.
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(10) > 13 ? 8 : 0,
            )
          else
            PopupMenuButton<_Menu>(
              tooltip: 'Więcej',
              onSelected: (item) => unawaited(switch (item) {
                _Menu.story => _open(widget.storyScreen!),
                _Menu.show => widget.onShow!(context),
                _Menu.activities => _open(widget.activitiesScreen!),
                _Menu.dataState => _open(widget.dataStateScreen),
                _Menu.restore => _open(restore!),
              }),
              itemBuilder: (context) => [
                // ISSUE-019: the story of anyone, a pair or a group — until ISSUE-025 brings the tabs at the bottom.
                if (widget.storyScreen != null)
                  const PopupMenuItem(
                    value: _Menu.story,
                    child: Text(StoryLink.title),
                  ),
                // ISSUE-020: the journal for others, without the private words.
                if (widget.onShow != null)
                  const PopupMenuItem(
                    value: _Menu.show,
                    child: Text('Pokaż innym'),
                  ),
                // ISSUE-014, D6 = W-a: tidying the tree is rare, so it waits in ⋮, above the technical items
                // (ekran-startowy.md → Navigation).
                if (widget.activitiesScreen != null)
                  const PopupMenuItem(
                    value: _Menu.activities,
                    child: Text('Aktywności'),
                  ),
                const PopupMenuItem(
                  value: _Menu.dataState,
                  child: Text('Stan danych'),
                ),
                if (restore != null)
                  const PopupMenuItem(
                    value: _Menu.restore,
                    child: Text('Odtwórz z\u00a0kopii'),
                  ),
              ],
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: FutureBuilder<_StartState>(
                future: _state,
                builder: (context, snapshot) {
                  final _StartState? s = snapshot.data ?? _known;
                  final FriendsheetDatabase? db = widget.database;
                  final Widget Function(int)? meeting = widget.meetingScreen;
                  final List<Widget> header = [
                    Semantics(
                      header: true,
                      child: Text(
                        'Friendsheet',
                        style: theme.textTheme.headlineMedium?.copyWith(
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                    if (s != null) ..._summary(context, s),
                    if (!showing) _reminder(context),
                  ];
                  if (db == null) {
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      children: header,
                    );
                  }
                  return MeetingList(
                    database: db,
                    data: s?.list,
                    header: header,
                    onChanged: _reload,
                    today: calendarDay(widget.clock()),
                    clock: widget.clock,
                    onSearchFocus: (focused) =>
                        setState(() => _searching = focused),
                    openMeeting: (id) async => meeting == null
                        ? null
                        : await Navigator.of(context).push<MeetingScreenResult>(
                            MaterialPageRoute(builder: (_) => meeting(id)),
                          ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      // In the bottom bar, not the body: the floating bar with "Cofnij" stands above it, not over it (lista-spotkan.md
      // #9; found at step 0 of ISSUE-010).
      // In the showing mode the shared story stands in its place, once there is anything to show.
      bottomNavigationBar: storyInBar
          ? null
          : showing
          ? _storyButton()
          : newMeeting == null || _searching
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: LipButton.filled(
                  label: 'Nowe spotkanie',
                  icon: Icons.add_rounded,
                  onPressed: () => unawaited(_open(newMeeting)),
                ),
              ),
            ),
    );
  }

  Widget? _storyButton() {
    final WidgetBuilder? story = widget.storyScreen;
    if (story == null || _searching) return null;
    return FutureBuilder<_StartState>(
      future: _state,
      builder: (context, snapshot) {
        final _StartState? s = snapshot.data ?? _known;
        return s?.list == null || s!.list!.meetings.isEmpty
            ? const SizedBox.shrink()
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: LipButton.filled(
                    label: StoryLink.title,
                    icon: Icons.auto_stories_rounded,
                    onPressed: () => unawaited(_open(story)),
                  ),
                ),
              );
      },
    );
  }

  /// #S5: until the switch the first version is where everything is written and corrected (D4 = a — a change here
  /// stops the next import; ISSUE-012 D5 = "wszystko"). Gone with "Wczytaj kopię" in ISSUE-023.
  Widget _reminder(BuildContext context) =>
      const Padding(padding: EdgeInsets.only(top: 10), child: SwitchReminder());

  List<Widget> _summary(BuildContext context, _StartState s) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final int? n = s.list?.meetings.length;
    final List<String> warning = widget.backup == null
        ? const []
        : backupWarningSentences(s.backup, widget.clock());
    return [
      if (s.countFailed)
        Text(
          Showing.of(context)
              ? 'Nie udało się odczytać dziennika.'
              : 'Nie udało się odczytać dziennika. Szczegóły: ⋮ → Stan danych.',
          style: theme.textTheme.bodyLarge?.copyWith(color: colors.error),
        )
      else if (n != null)
        Text(
          n == 0
              ? 'Jeszcze nie ma spotkań.'
              : '${groupedNumber(n)} ${plural(n, 'spotkanie', 'spotkania', 'spotkań')} w dzienniku',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: colors.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      if (warning.isNotEmpty) ...[
        const SizedBox(height: 10),
        WarningBox(warning),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => unawaited(_open(widget.dataStateScreen)),
            child: const Text('Stan danych'),
          ),
        ),
      ],
    ];
  }
}

enum _Menu { story, show, activities, dataState, restore }

/// #S1's text buttons, right-aligned in the space left of ⋮: with their icons while all of them fit, without when not
/// — the words stay always (ekran-startowy.md S1, the rule of "Dodaj" in lista-osob.md); if even the words do not fit,
/// the row shrinks rather than overflow.
class _BarButtons extends StatelessWidget {
  const _BarButtons({required this.buttons, required this.textScaler});

  final List<(String, IconData, VoidCallback)> buttons;

  /// The screen's text size, not the bar title's capped one.
  final TextScaler textScaler;

  /// Material 3 text button with an icon: 12 dp before, 8 between the 20 dp icon and the label, 16 after.
  static const double _withIcon = 12 + 20 + 8 + 16;

  @override
  Widget build(BuildContext context) {
    if (buttons.isEmpty) return const SizedBox.shrink();
    final TextStyle? style = TextButtonTheme.of(
      context,
    ).style?.textStyle?.resolve(const {});
    final TextScaler scaler = textScaler;
    double width(String label) {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final double w = painter.width;
      painter.dispose();
      return w;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final double words = buttons.fold(0, (sum, b) => sum + width(b.$1));
        final bool icons =
            words + buttons.length * _withIcon <= constraints.maxWidth;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: scaler),
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (String label, IconData icon, VoidCallback onTap)
                      in buttons)
                    icons
                        ? TextButton.icon(
                            onPressed: onTap,
                            icon: Icon(icon, size: 20),
                            label: Text(label),
                          )
                        : TextButton(onPressed: onTap, child: Text(label)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
