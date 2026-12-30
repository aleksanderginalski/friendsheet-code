import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../data/database.dart';
import '../meetings/meeting_list.dart';
import '../meetings/search.dart';
import 'choice_tile.dart';
import 'meeting_screen.dart';
import 'note_sheet.dart';
import 'polish.dart';
import 'show_mode.dart';
import 'theme.dart';
import 'undo_bar.dart';

/// The list of meetings (ISSUE-010; vault 05_DESIGN/lista-spotkan.md — the element numbers in comments are its #). On
/// the start screen (D1 = E2) under its [header], which scrolls away while the search field stays pinned at the top.
/// One timeline from the newest meeting, month headers pinned under the field, and a fast scroller with the year
/// while scrolling (D2 = L1). The search finds by name and by person; a person found becomes a filter, and a word
/// narrows it further. A meeting without a note from the last days offers "Dopisz" in its row (ISSUE-011, D1 = B2), which
/// opens the note's sheet right over the list.
class MeetingList extends StatefulWidget {
  const MeetingList({
    super.key,
    required this.database,
    required this.data,
    required this.header,
    required this.openMeeting,
    required this.onChanged,
    this.onSearchFocus,
    this.today,
    this.clock = DateTime.now,
    this.initialPersonId,
  });

  /// The person filter (#2) from the start — the person's meetings opened from their screen (osoba.md #R4, ISSUE-012).
  /// There "back" clears only the typed text and then goes back to the person.
  final int? initialPersonId;

  final FriendsheetDatabase database;

  /// Null while the first read runs, or when it failed — then only [header] shows (it carries the error).
  final MeetingListData? data;

  /// The start screen above the list: the name, the count, the backup warning and the reminder.
  final List<Widget> header;

  /// Opens a meeting's screen and returns what it hands back.
  final Future<MeetingScreenResult?> Function(int meetingId) openMeeting;

  /// The data changed (a deletion, its "Cofnij", a correction) — read the list again.
  final VoidCallback onChanged;

  /// The search field gained or lost focus: the start screen hides "Nowe spotkanie" over the keyboard.
  final ValueChanged<bool>? onSearchFocus;

  /// `YYYY-MM-DD` — the day "Dopisz" counts from (#6a, [needsNote]); without it no row offers "Dopisz".
  final String? today;

  /// The moment a note is written (tests).
  final DateTime Function() clock;

  @override
  State<MeetingList> createState() => _MeetingListState();
}

class _MeetingListState extends State<MeetingList> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _queryFocus = FocusNode(debugLabel: 'szukaj');
  final ScrollController _scroll = ScrollController();
  final GlobalKey _headerKey = GlobalKey();

  /// The person filter (#2); one person at a time.
  int? _person;

  @override
  void initState() {
    super.initState();
    _person = widget.initialPersonId;
    _queryFocus.addListener(() {
      widget.onSearchFocus?.call(_queryFocus.hasFocus);
      // The field to the top, so the results have room above the keyboard (as nowe-spotkanie.md #5).
      if (_queryFocus.hasFocus) _fieldToTop();
    });
  }

  @override
  void dispose() {
    _topMonth.dispose();
    _query.dispose();
    _queryFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _searching => _query.text.trim().isNotEmpty || _person != null;

  /// Results start right under the pinned field: a list scrolled deep comes up to the field, not past it.
  void _toResults() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final RenderObject? header = _headerKey.currentContext
          ?.findRenderObject();
      final double top = header is RenderBox ? header.size.height : 0;
      if (_scroll.offset > top) _scroll.jumpTo(top);
    });
  }

  /// Scrolls so the pinned field stands at the top — the start's header goes up.
  void _fieldToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final RenderObject? header = _headerKey.currentContext
          ?.findRenderObject();
      final double top = header is RenderBox ? header.size.height : 0;
      if (_scroll.offset < top) {
        unawaited(
          _scroll.animateTo(
            top,
            duration: MediaQuery.disableAnimationsOf(context)
                ? const Duration(milliseconds: 1)
                : const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          ),
        );
      }
    });
  }

  /// The person filter (#2). Picked from the suggestions while typing ([typing]), the field stays active for a word
  /// from the name — person and word in one go (lista-spotkan.md → Taps: 3 · 2).
  void _setPerson(int? id, {bool typing = false}) {
    setState(() {
      _person = id;
      _query.clear();
    });
    if (typing) {
      _queryFocus.requestFocus();
    } else {
      _queryFocus.unfocus();
    }
    _toResults();
  }

  Future<void> _open(int meetingId) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    // Without this the field gets its focus back on return and the keyboard opens over the list and the bar with
    // "Cofnij" (found on the emulator, ISSUE-010).
    _queryFocus.unfocus();
    final MeetingScreenResult? result = await widget.openMeeting(meetingId);
    if (!mounted) return;
    widget.onChanged();
    switch (result) {
      case MeetingDeleted(:final snapshot, :final mediaDir):
        unawaited(
          showUndoBar(
            messenger,
            database: widget.database,
            mediaDir: mediaDir,
            message: 'Usunięto „${snapshot.meeting.name.trim()}”.',
            snapshot: snapshot,
            onRestored: widget.onChanged,
          ),
        );
      case ShowPersonMeetings(:final int personId):
        _setPerson(personId);
      case null:
        break;
    }
  }

  /// #6a: the note's sheet over the list, for a meeting without a note (ISSUE-011, D2 = W1). After a save the list is
  /// read again — the row loses "Dopisz" and gains "· 1 notatka" — and the bar says "Zapisano notatkę.".
  Future<void> _addNote(MeetingSummary meeting, MeetingListData data) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    _queryFocus.unfocus();
    final NoteSheetResult? result = await showNoteSheet(
      context,
      database: widget.database,
      meetingId: meeting.id,
      meetingName: meeting.name,
      about:
          '${distanceInTime(meeting.day, widget.today!)} · ${_who(meeting, data)}',
      clock: widget.clock,
    );
    if (!mounted || result == null) return;
    widget.onChanged();
    unawaited(showInfoBar(messenger, 'Zapisano notatkę.'));
  }

  // #5 (D2 = L1): one flat list with the month headers in it, and the month of the first row under the field pinned
  // with the field. Step 0 of ISSUE-010 measured the other way — a sliver group per month (~240), each with its own
  // pinned header: the UI thread took ~3× the flat list's time per frame while scrolling. So one list, and the pinned
  // header reads which month is at the top after each frame.
  final ValueNotifier<String?> _topMonth = ValueNotifier(null);
  final GlobalKey _listKey = GlobalKey();

  /// The list's items: a `YYYY-MM` month header or a [MeetingSummary].
  List<Object> _items = const [];
  bool _frameAsked = false;

  void _scrolledList() {
    if (_frameAsked) return;
    _frameAsked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _frameAsked = false;
      _findTopMonth();
    });
  }

  /// The month of the first item not hidden under the pinned box.
  void _findTopMonth() {
    if (!mounted || _items.isEmpty) return;
    final RenderObject? list = _listKey.currentContext?.findRenderObject();
    // Not laid out yet (the start under another screen, the first frame): nothing to read.
    if (list is! RenderSliverMultiBoxAdaptor || list.geometry == null) return;
    final double top = list.constraints.scrollOffset + list.constraints.overlap;
    RenderBox? child = list.firstChild;
    while (child != null) {
      final double start = list.childScrollOffset(child) ?? 0;
      if (start + child.size.height > top) break;
      child = list.childAfter(child);
    }
    if (child == null) return;
    int index = list.indexOf(child);
    if (index < 0 || index >= _items.length) return;
    // A month header of the list still showing its words under the field: the pinned one keeps the month before, so
    // the same words never stand twice one under the other (przegląd `ui` 2026-12-16). Its bottom inner 6 dp may show.
    if (_items[index] is String &&
        index > 0 &&
        (list.childScrollOffset(child) ?? 0) + child.size.height - top > 6) {
      index--;
    }
    final Object item = _items[index];
    _topMonth.value = item is MeetingSummary ? item.month : item as String;
  }

  @override
  Widget build(BuildContext context) {
    final MeetingListData? data = widget.data;
    final bool hasMeetings = data != null && data.meetings.isNotEmpty;
    final String q = _query.text.trim();
    final List<PersonMatch> people =
        hasMeetings && q.isNotEmpty && _person == null
        ? searchPeopleWithMeetings(data, q)
        : const [];
    final List<MeetingSummary> found = hasMeetings
        ? filterMeetings(data.meetings, q, personId: _person)
        : const [];
    // While people are suggested above the meetings, every month keeps its header in the list and nothing is pinned.
    final bool pinnedMonth = people.isEmpty && found.isNotEmpty;
    final Map<String, int> perMonth = {};
    final List<Object> items = [];
    for (final MeetingSummary m in found) {
      if (!perMonth.containsKey(m.month)) {
        perMonth[m.month] = 0;
        if (!pinnedMonth || items.isNotEmpty) items.add(m.month);
      }
      perMonth[m.month] = perMonth[m.month]! + 1;
      items.add(m);
    }
    _items = items;
    _scrolledList();
    // Shown to others (ISSUE-020): nothing invites to write — the notes' numbers are gone with the notes.
    final bool showing = Showing.of(context);
    return PopScope<Object?>(
      // System "back" first clears the search, then the filter (lista-spotkan.md → Navigation); with the filter given
      // from the start, only the search — then back to the person (osoba.md → Navigation).
      canPop: widget.initialPersonId == null
          ? !_searching
          : _query.text.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_query.text.isNotEmpty) {
          setState(_query.clear);
        } else {
          setState(() => _person = null);
        }
      },
      child: Stack(
        children: [
          NotificationListener<ScrollUpdateNotification>(
            onNotification: (_) {
              _scrolledList();
              return false;
            },
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    key: _headerKey,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: widget.header,
                    ),
                  ),
                ),
                if (data != null && !hasMeetings && !showing)
                  SliverToBoxAdapter(
                    child: _quiet(
                      context,
                      'Pierwsze spotkanie dodasz przyciskiem na dole.',
                    ),
                  ),
                if (hasMeetings) ...[
                  PinnedHeaderSliver(
                    child: _pinned(
                      context,
                      data,
                      // With people suggested, the number stands with "Spotkania" below them.
                      found: people.isEmpty ? found.length : 0,
                      perMonth: pinnedMonth ? perMonth : null,
                      firstMonth: found.isEmpty ? null : found.first.month,
                    ),
                  ),
                  if (people.isNotEmpty) ...[
                    SliverToBoxAdapter(child: _group(context, 'Osoby')),
                    SliverList.list(
                      children: [
                        for (final PersonMatch m in people)
                          _FoundPerson(
                            match: m,
                            meetings: data.meetingsOf[m.person.id] ?? 0,
                            onTap: () => _setPerson(m.person.id, typing: true),
                          ),
                      ],
                    ),
                    if (found.isNotEmpty)
                      SliverToBoxAdapter(
                        child: _group(
                          context,
                          'Spotkania · ${found.length}',
                          live: true,
                        ),
                      ),
                  ],
                  if (_searching && found.isEmpty)
                    SliverToBoxAdapter(
                      child: _quiet(
                        context,
                        q.isEmpty
                            ? 'Ta osoba nie ma jeszcze spotkań.'
                            : _person == null
                            ? 'Nic nie pasuje do „$q”.'
                            : 'Nic nie pasuje do „$q” wśród spotkań tej osoby.',
                        live: true,
                      ),
                    ),
                  SliverList.builder(
                    key: _listKey,
                    itemCount: items.length,
                    itemBuilder: (context, i) => switch (items[i]) {
                      final MeetingSummary m => _MeetingRow(
                        meeting: m,
                        data: data,
                        onTap: () => unawaited(_open(m.id)),
                        onAddNote:
                            !showing &&
                                widget.today != null &&
                                needsNote(m, widget.today!)
                            ? () => unawaited(_addNote(m, data))
                            : null,
                      ),
                      final Object month => _MonthHeader(
                        title:
                            '${monthTitle(month as String)} · ${perMonth[month]}',
                      ),
                    },
                  ),
                ],
                // While searching, room below short results, so the field can still go to the top.
                SliverPadding(
                  padding: EdgeInsets.only(
                    bottom: _searching || _queryFocus.hasFocus
                        ? MediaQuery.sizeOf(context).height * 0.6
                        : 16,
                  ),
                ),
              ],
            ),
          ),
          if (hasMeetings && !_searching && data.meetings.length > 40)
            FastScroller(
              controller: _scroll,
              labelAt: (fraction) {
                final int i = (fraction * (data.meetings.length - 1)).round();
                return data.meetings[i].day.substring(0, 4);
              },
            ),
        ],
      ),
    );
  }

  /// #1, #2, #4 and #5, pinned at the top: the field, the person filter, the number found while searching, and the
  /// month of the first row in view ([perMonth] null — no pinned month).
  Widget _pinned(
    BuildContext context,
    MeetingListData data, {
    required int found,
    required Map<String, int>? perMonth,
    required String? firstMonth,
  }) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final PersonOption? person = _person == null ? null : data.person(_person!);
    final int count = person == null ? 0 : data.meetingsOf[person.id] ?? 0;
    return ColoredBox(
      color: p.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: TextField(
              controller: _query,
              focusNode: _queryFocus,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Szukaj: nazwa albo osoba',
                hintMaxLines: 2,
                maintainHintSize: false,
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        tooltip: 'Wyczyść',
                        onPressed: () {
                          setState(_query.clear);
                          _queryFocus.requestFocus();
                        },
                      ),
              ),
              onChanged: (_) {
                setState(() {});
                _toResults();
              },
              onSubmitted: (_) => _queryFocus.unfocus(),
            ),
          ),
          if (person != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ChoiceTile(
                  selected: true,
                  selectedIcon: Icons.close_rounded,
                  leading: InitialDisc(id: person.id, text: person.firstName),
                  label: '${person.fullName} · $count',
                  semanticsLabel:
                      'Tylko spotkania: ${person.fullName}, $count ${plural(count, 'spotkanie', 'spotkania', 'spotkań')}',
                  tapHint: 'zdjąć filtr',
                  onTap: () => _setPerson(null),
                ),
              ),
            ),
          if (_searching && found > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              // #4: announced when it changes.
              child: Semantics(
                liveRegion: true,
                child: Text(
                  '$found ${plural(found, 'spotkanie', 'spotkania', 'spotkań')}',
                  style: _mutedStyle(context),
                ),
              ),
            ),
          if (perMonth != null)
            ValueListenableBuilder<String?>(
              valueListenable: _topMonth,
              builder: (context, month, _) {
                // Until the first frame tells, and when the month in view is not among the rows found any more: the first.
                final String? shown =
                    month != null && perMonth.containsKey(month)
                    ? month
                    : firstMonth;
                return shown == null
                    ? const SizedBox(height: 8)
                    : _MonthHeader(
                        title: '${monthTitle(shown)} · ${perMonth[shown]}',
                      );
              },
            )
          else
            const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// A group title; [live] — it carries the number found, announced when it changes (lista-spotkan.md #4).
  Widget _group(BuildContext context, String title, {bool live = false}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
        child: Semantics(
          header: true,
          liveRegion: live,
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
      );

  Widget _quiet(BuildContext context, String text, {bool live = false}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Semantics(
          liveRegion: live,
          child: Text(text, style: _mutedStyle(context)),
        ),
      );
}

/// Who was at [meeting], in one line: the labels of the journal (lista-spotkan.md #6).
String _who(MeetingSummary meeting, MeetingListData data) => whoLine([
  for (final int id in meeting.personIds)
    if (data.person(id) case final PersonOption person)
      data.labels[person.id] ?? person.firstName,
]);

TextStyle? _mutedStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: FriendsheetPalette.of(context).textMuted,
      fontWeight: FontWeight.w600,
    );

/// #5: "Grudzień 2026 · 7", pinned under the search field.
class _MonthHeader extends StatelessWidget {
  const _MonthHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return ColoredBox(
      color: p.background,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
        child: Semantics(
          header: true,
          child: Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(color: p.textMuted),
          ),
        ),
      ),
    );
  }
}

/// #3: a person found by the search — a tap makes them the filter.
class _FoundPerson extends StatelessWidget {
  const _FoundPerson({
    required this.match,
    required this.meetings,
    required this.onTap,
  });

  final PersonMatch match;
  final int meetings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final PersonOption person = match.person;
    // As the rows of the list of people: no number in the showing mode (person_row.dart).
    final String aside = [
      if (!Showing.of(context)) ...[
        '$meetings ${plural(meetings, 'spotkanie', 'spotkania', 'spotkań')}',
        if (person.lastSeenDay != null) 'ostatnio ${person.lastSeenDay}',
      ],
      if (match.viaNickname != null) 'ksywka: ${match.viaNickname}',
    ].join(' · ');
    return MergeSemantics(
      child: Semantics(
        button: true,
        onTapHint: 'pokazać spotkania',
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: InitialDisc(id: person.id, text: person.firstName),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          person.fullName,
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        if (aside.isNotEmpty)
                          Text(
                            aside,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: FriendsheetPalette.of(
                                    context,
                                  ).textMuted,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                      ],
                    ),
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

/// #6: a meeting — up to three discs of its people, the name, the day with the number of notes, who was there. #6a:
/// without a note from the last days, "Dopisz" at the right — a target of its own, apart from the row; at large text
/// it goes under the row's lines.
class _MeetingRow extends StatelessWidget {
  const _MeetingRow({
    required this.meeting,
    required this.data,
    required this.onTap,
    this.onAddNote,
  });

  final MeetingSummary meeting;
  final MeetingListData data;
  final VoidCallback onTap;
  final VoidCallback? onAddNote;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final List<PersonOption> people = [
      for (final int id in meeting.personIds) ?data.person(id),
    ];
    final int n = meeting.noteCount;
    final String notes = n == 0
        ? ''
        : ' · $n ${plural(n, 'notatka', 'notatki', 'notatek')}';
    final String who = _who(meeting, data);
    final TextStyle? small = theme.textTheme.bodySmall?.copyWith(
      color: p.textMuted,
      fontWeight: FontWeight.w600,
    );
    final bool large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final Widget row = Semantics(
      button: true,
      label: [
        meeting.name,
        meeting.day,
        if (n > 0) '$n ${plural(n, 'notatka', 'notatki', 'notatek')}',
        if (people.isEmpty)
          'bez osób'
        else
          people.map((person) => person.fullName).join(', '),
      ].join(', '),
      excludeSemantics: true,
      // The tap for the screen reader: excludeSemantics takes the InkWell's own (found on the emulator, ISSUE-010).
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 80),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 64,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: people.isEmpty
                        ? Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: p.off,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.person_rounded,
                              size: 17,
                              color: p.onOff,
                            ),
                          )
                        : OverlappingDiscs(
                            ring: p.background,
                            discs: [
                              for (final PersonOption person in people.take(3))
                                InitialDisc(
                                  id: person.id,
                                  text: person.firstName,
                                ),
                            ],
                          ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        // Shown without the spaces at its ends the first version kept; stored as it is (przegląd `ui`).
                        meeting.name.trim(),
                        // At large text three lines, so a 50-letter name is not cut by a third (lista-spotkan.md → States).
                        maxLines:
                            MediaQuery.textScalerOf(context).scale(10) > 13
                            ? 3
                            : 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${meeting.day}$notes',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small,
                      ),
                      Text(
                        who,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final VoidCallback? addNote = onAddNote;
    if (addNote == null) return row;
    final Widget button = Semantics(
      button: true,
      label: 'Dopisz notatkę do „${meeting.name.trim()}”',
      excludeSemantics: true,
      onTap: addNote,
      child: TextButton.icon(
        onPressed: addNote,
        icon: const Icon(Icons.edit_note_rounded, size: 20),
        label: const Text('Dopisz'),
      ),
    );
    return large
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row,
              Padding(
                padding: const EdgeInsets.only(left: 84, bottom: 4),
                child: Align(alignment: Alignment.centerLeft, child: button),
              ),
            ],
          )
        : Row(
            children: [
              Expanded(child: row),
              Padding(padding: const EdgeInsets.only(right: 4), child: button),
            ],
          );
  }
}

/// #7 (D2 = L1): a thumb at the right edge while scrolling; dragging it shows the year in a bubble — on the list of
/// people the letter (lista-osob.md #LO7, ISSUE-012). Decoration for the screen reader, which scrolls and searches
/// instead (lista-spotkan.md L-a).
class FastScroller extends StatefulWidget {
  const FastScroller({
    super.key,
    required this.controller,
    required this.labelAt,
  });

  final ScrollController controller;

  /// What the bubble says at [fraction] of the list: the year of the meeting there, the letter of the person there.
  final String Function(double fraction) labelAt;

  @override
  State<FastScroller> createState() => _FastScrollerState();
}

class _FastScrollerState extends State<FastScroller> {
  static const double _thumb = 48;
  bool _shown = false;
  bool _dragging = false;
  double _dragFraction = 0;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scrolled);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scrolled);
    _hide?.cancel();
    super.dispose();
  }

  void _scrolled() {
    if (!_shown) setState(() => _shown = true);
    _hide?.cancel();
    _hide = Timer(const Duration(milliseconds: 1500), () {
      if (mounted && !_dragging) setState(() => _shown = false);
    });
  }

  double get _fraction {
    final ScrollPosition pos = widget.controller.position;
    return pos.maxScrollExtent <= 0
        ? 0
        : (pos.pixels / pos.maxScrollExtent).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final bool still = MediaQuery.disableAnimationsOf(context);
    return Positioned.fill(
      child: ExcludeSemantics(
        child: IgnorePointer(
          ignoring: !_shown,
          child: AnimatedOpacity(
            opacity: _shown ? 1 : 0,
            duration: still ? Duration.zero : const Duration(milliseconds: 300),
            child: LayoutBuilder(
              builder: (context, box) {
                final double track = box.maxHeight - _thumb;
                return AnimatedBuilder(
                  animation: widget.controller,
                  builder: (context, _) {
                    final double f = _dragging
                        ? _dragFraction
                        : (widget.controller.hasClients ? _fraction : 0);
                    final double top = f * track;
                    return Stack(
                      children: [
                        Positioned(
                          right: 0,
                          top: top,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onVerticalDragStart: (_) => setState(() {
                              _dragging = true;
                              _dragFraction = f;
                            }),
                            onVerticalDragUpdate: (d) {
                              setState(() {
                                _dragFraction =
                                    (_dragFraction + d.delta.dy / track).clamp(
                                      0.0,
                                      1.0,
                                    );
                              });
                              final ScrollPosition pos =
                                  widget.controller.position;
                              widget.controller.jumpTo(
                                _dragFraction * pos.maxScrollExtent,
                              );
                            },
                            onVerticalDragEnd: (_) {
                              setState(() => _dragging = false);
                              _scrolled();
                            },
                            child: SizedBox(
                              width: 48,
                              height: _thumb,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Container(
                                  width: 8,
                                  height: _thumb,
                                  margin: const EdgeInsets.only(right: 4),
                                  decoration: BoxDecoration(
                                    color: p.textMuted,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_dragging)
                          Positioned(
                            right: 52,
                            top: top + 4,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: p.primary,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                child: Text(
                                  widget.labelAt(f),
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        color: p.onPrimary,
                                        fontWeight: FontWeight.w900,
                                      ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
