import 'dart:async';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../meetings/meeting_rules.dart';
import '../meetings/meeting_writer.dart';
import '../meetings/search.dart';
import '../persons/person_list.dart';
import '../persons/person_rules.dart';
import '../persons/person_writer.dart';
import 'bar_title.dart';
import 'choice_tile.dart';
import 'meeting_list_view.dart';
import 'new_person_sheet.dart';
import 'person_row.dart';
import 'person_screen.dart';
import 'polish.dart';
import 'show_mode.dart';
import 'theme.dart';
import 'undo_bar.dart';

/// The list of people (ISSUE-012; vault 05_DESIGN/lista-osob.md — the element numbers in comments are its #): everyone
/// in alphabetical order with letters and a fast scroller, the search by first name, last name and nickname, the panel
/// of twins without a nickname with its filter, "Dodaj" and "Dodaj „…” jako nową osobę". A row opens the person.
class PersonsScreen extends StatefulWidget {
  const PersonsScreen({
    super.key,
    required this.database,
    required this.personScreen,
    this.groupsScreen,
    this.twinsOnly = false,
    this.clock = DateTime.now,
  });

  final FriendsheetDatabase database;

  /// A person's screen; it may hand back [PersonDeleted].
  final Widget Function(int personId) personScreen;

  /// The list of groups (#LO2a, ISSUE-013); without it the row is not there.
  final WidgetBuilder? groupsScreen;

  /// Opened with the filter "Bez ksywki" (#LO4a) — from a person's panel with three or more twins (osoba.md R3).
  final bool twinsOnly;

  final DateTime Function() clock;

  @override
  State<PersonsScreen> createState() => _PersonsScreenState();
}

class _PersonsScreenState extends State<PersonsScreen> {
  late Future<PersonListData> _data = _read();
  PersonListData? _known;
  final TextEditingController _query = TextEditingController();
  final FocusNode _queryFocus = FocusNode(debugLabel: 'szukaj osoby');
  final ScrollController _scroll = ScrollController();
  final GlobalKey _headerKey = GlobalKey();
  late bool _twins = widget.twinsOnly;

  Future<PersonListData> _read() async {
    final PersonListData d = await readPersonList(
      widget.database,
      today: calendarDay(widget.clock()),
    );
    _known = d;
    return d;
  }

  @override
  void initState() {
    super.initState();
    _queryFocus.addListener(() {
      if (_queryFocus.hasFocus) _fieldToTop();
    });
  }

  @override
  void dispose() {
    _query.dispose();
    _queryFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _searching => _query.text.trim().isNotEmpty || _twins;

  void _reload() {
    if (!mounted) return;
    setState(() {
      _data = _read();
    });
  }

  /// Scrolls so the pinned field stands at the top — the header goes up (as lista-spotkan.md #1).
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

  void _toResults() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final RenderObject? header = _headerKey.currentContext
          ?.findRenderObject();
      final double top = header is RenderBox ? header.size.height : 0;
      if (_scroll.offset > top) _scroll.jumpTo(top);
    });
  }

  Future<void> _open(int personId, {String? said}) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    _queryFocus.unfocus();
    final Future<Object?> pushed = Navigator.of(context).push<Object?>(
      MaterialPageRoute(builder: (_) => widget.personScreen(personId)),
    );
    if (said != null) unawaited(showInfoBar(messenger, said));
    final Object? result = await pushed;
    _reload();
    if (result is PersonDeleted) {
      showPersonUndoBar(
        messenger,
        widget.database,
        result,
        onRestored: _reload,
      );
    }
  }

  /// #LO2a → the list of groups; back here read again (a group founded or deleted changes the count).
  Future<void> _groups(WidgetBuilder groups) async {
    _queryFocus.unfocus();
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: groups));
    _reload();
  }

  /// #LO9: "Nowa osoba" — written by the sheet; then the new person's screen with "Dodano osobę.".
  Future<void> _add(PersonListData data, {String typed = ''}) async {
    _queryFocus.unfocus();
    final List<String> words = typed
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final NewPersonResult? result = await showModalBottomSheet<NewPersonResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => NewPersonSheet(
        firstName: words.isEmpty ? '' : _capitalised(words.first),
        lastName: words.skip(1).map(_capitalised).join(' '),
        everyone: data.people,
        existingLabel: 'Otwórz ją',
        autofocus: true,
        create: (NewPerson p) => addPerson(
          widget.database,
          firstName: p.firstName,
          lastName: p.lastName,
          nickname: p.nickname,
          now: widget.clock(),
        ),
      ),
    );
    if (!mounted) return;
    switch (result) {
      case null || CreateNew():
        break;
      case PickExisting(:final int id):
        await _open(id);
      case CreatedPerson(:final int id):
        setState(_query.clear);
        await _open(id, said: 'Dodano osobę.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PersonListData>(
      future: _data,
      builder: (context, snapshot) {
        final PersonListData? data = snapshot.data ?? _known;
        final bool showing = Showing.of(context);
        return Scaffold(
          // #LO1
          appBar: AppBar(
            title: const BarTitle('Osoby'),
            actions: [
              if (data != null && !showing)
                TextButton.icon(
                  onPressed: () => unawaited(_add(data)),
                  icon: const Icon(Icons.person_add_rounded, size: 20),
                  label: const Text('Dodaj'),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: snapshot.hasError && data == null
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      showing
                          ? 'Nie udało się odczytać osób.'
                          : 'Nie udało się odczytać osób. Szczegóły: ⋮ → Stan danych.',
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  )
                : data == null
                ? const SizedBox.shrink()
                : _list(context, data),
          ),
        );
      },
    );
  }

  Widget _list(BuildContext context, PersonListData data) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String q = _query.text.trim();
    final bool any = data.people.isNotEmpty;
    // Shown to others (ISSUE-020): nobody is added, and twins without a nickname are the author's own worry.
    final bool showing = Showing.of(context);
    // The filter drops itself once nobody is left in it (#LO4a).
    if (_twins && data.twinIds.isEmpty) _twins = false;
    final List<PersonOption> pool = _twins
        ? [
            for (final PersonOption p in data.people)
              if (data.twinIds.contains(p.id)) p,
          ]
        : data.people;
    final List<PersonMatch> found = q.isEmpty
        ? [for (final PersonOption p in pool) PersonMatch(p)]
        : findPeople(pool, q);
    // Letters only without the search and the filter (LO-c).
    final List<Object> items = [];
    String? letter;
    for (final PersonMatch m in found) {
      if (!_searching) {
        final String l = letterOf(m.person);
        if (l != letter) items.add(l);
        letter = l;
      }
      items.add(m);
    }
    final int n = data.people.length;
    return PopScope<Object?>(
      // System "back" first clears the search, then the filter (lista-osob.md → Navigation).
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        setState(() {
          if (_query.text.isNotEmpty) {
            _query.clear();
          } else {
            _twins = false;
          }
        });
      },
      child: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  key: _headerKey,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // #LO2
                      Text(
                        any
                            ? '${groupedNumber(n)} ${plural(n, 'osoba', 'osoby', 'osób')} w dzienniku'
                            : 'Jeszcze nie ma osób.',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: p.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      // #LO2a — not while searching or filtering, as the header (LO-f).
                      if (widget.groupsScreen case final groups?
                          when !_searching)
                        _GroupsRow(
                          count: data.groupCount,
                          onTap: () => unawaited(_groups(groups)),
                        ),
                      // #LO3
                      if (!showing && data.twins.isNotEmpty && !_twins) ...[
                        const SizedBox(height: 10),
                        _TwinsPanel(
                          twins: data.twins,
                          onShow: () {
                            setState(() {
                              _twins = true;
                              _query.clear();
                            });
                            _toResults();
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (!any)
                SliverToBoxAdapter(
                  child: showing
                      ? const SizedBox.shrink()
                      : _quiet(
                          context,
                          'Dodasz je przy spotkaniu albo przyciskiem „Dodaj”.',
                        ),
                )
              else ...[
                PinnedHeaderSliver(child: _pinned(context, data, found.length)),
                if (_searching && found.isEmpty && q.isNotEmpty)
                  SliverToBoxAdapter(
                    child: _quiet(
                      context,
                      'Nikt nie pasuje do „$q”.',
                      live: true,
                    ),
                  ),
                SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (context, i) => switch (items[i]) {
                    final PersonMatch m => PersonRow(
                      person: m.person,
                      parts: showing
                          ? const []
                          : personRowParts(
                              m.person,
                              meetings: data.meetingsOf[m.person.id] ?? 0,
                              // The nickname tells twins apart even where it did not match (lista-osob.md #LO6).
                              nickname:
                                  m.viaNickname ??
                                  twinNickname(m.person, data.people),
                            ),
                      twin: !showing && data.twinIds.contains(m.person.id),
                      onTap: () => unawaited(_open(m.person.id)),
                    ),
                    final Object l => _Letter(l as String),
                  },
                ),
                // #LO8
                if (q.isNotEmpty && !showing)
                  SliverToBoxAdapter(
                    child: _AddTyped(
                      typed: q,
                      onTap: () => unawaited(_add(data, typed: q)),
                    ),
                  ),
              ],
              SliverPadding(
                padding: EdgeInsets.only(
                  bottom: _searching || _queryFocus.hasFocus
                      ? MediaQuery.sizeOf(context).height * 0.6
                      : 16,
                ),
              ),
            ],
          ),
          // #LO7
          if (!_searching && found.length > 40)
            FastScroller(
              controller: _scroll,
              labelAt: (fraction) => letterOf(
                found[(fraction * (found.length - 1)).round()].person,
              ),
            ),
        ],
      ),
    );
  }

  /// #LO4 and #LO4a, pinned: the field, the filter "Bez ksywki", the number found.
  Widget _pinned(BuildContext context, PersonListData data, int found) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final int twins = data.twinIds.length;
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
                hintText: Showing.of(context)
                    ? 'Imię albo nazwisko'
                    : 'Imię, nazwisko, ksywka',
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
          if (_twins)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ChoiceTile(
                  selected: true,
                  selectedIcon: Icons.close_rounded,
                  label: 'Bez ksywki · $twins',
                  semanticsLabel:
                      'Tylko osoby bez ksywki o tym samym imieniu i nazwisku: $twins',
                  tapHint: 'zdjąć filtr',
                  onTap: () => setState(() => _twins = false),
                ),
              ),
            ),
          if (_searching && found > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  '$found ${plural(found, 'osoba', 'osoby', 'osób')}',
                  style: _muted(context),
                ),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _quiet(BuildContext context, String text, {bool live = false}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Semantics(
          liveRegion: live,
          child: Text(text, style: _muted(context)),
        ),
      );
}

String _capitalised(String word) =>
    word.isEmpty ? word : word[0].toUpperCase() + word.substring(1);

TextStyle? _muted(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: FriendsheetPalette.of(context).textMuted,
      fontWeight: FontWeight.w600,
    );

/// #LO3: twins without a nickname — the sentence and "Pokaż" (LO-b: the surface, not a warning).
class _TwinsPanel extends StatelessWidget {
  const _TwinsPanel({required this.twins, required this.onShow});

  final List<List<PersonOption>> twins;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String text;
    if (twins.length == 1) {
      final List<PersonOption> g = twins.single;
      final int n = g.length;
      final String times = switch (n) {
        2 => 'dwa razy',
        3 => 'trzy razy',
        4 => 'cztery razy',
        _ => '$n razy',
      };
      text =
          '${g.first.fullName.trim()} jest w dzienniku $times, bez ksywki. Na kafelkach „Nowego spotkania” '
          '${n == 2 ? 'obie' : 'wszystkie'} wyglądają tak samo.';
    } else {
      final int k = twins.length;
      final int people = twins.fold(0, (sum, g) => sum + g.length);
      final bool few = plural(k, '', 'few', '') == 'few';
      text =
          '$k ${plural(k, 'imię i nazwisko', 'imiona i nazwiska', 'imion i nazwisk')} '
          '${few ? 'powtarzają' : 'powtarza'} się bez ksywki ($people ${plural(people, 'osoba', 'osoby', 'osób')}). '
          'Na kafelkach „Nowego spotkania” te osoby wyglądają tak samo.';
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(Icons.info_rounded, size: 20, color: p.text),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(color: p.text),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 18, top: 6, bottom: 10),
              child: TextButton(
                style: panelButton(context),
                onPressed: onShow,
                child: const Text('Pokaż'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// #LO5: "A", "Ł", "#" — not pinned (LO-c).
class _Letter extends StatelessWidget {
  const _Letter(this.letter);

  final String letter;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
    child: Semantics(
      header: true,
      child: Text(
        letter,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: FriendsheetPalette.of(context).textMuted,
        ),
      ),
    ),
  );
}

/// #LO2a: "Grupy · 10 grup ›" — the way to the list of groups (GR-a). In the 40 dp column of the people's discs; one
/// target, one node for the screen reader.
class _GroupsRow extends StatelessWidget {
  const _GroupsRow({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String aside = count == 0
        ? 'jeszcze nie ma'
        : '$count ${plural(count, 'grupa', 'grupy', 'grup')}';
    return Semantics(
      button: true,
      label: 'Grupy, $aside',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            // The header's own 16 dp stand around it already.
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  child: Icon(Icons.groups_rounded, color: p.textMuted),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        const TextSpan(text: 'Grupy'),
                        TextSpan(
                          text: '  $aside',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: p.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: p.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// #LO8: "Dodaj „…” jako nową osobę" — always the last row of the search.
class _AddTyped extends StatelessWidget {
  const _AddTyped({required this.typed, required this.onTap});

  final String typed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ink = accentInk(context);
    return Semantics(
      button: true,
      label: 'Dodaj „$typed” jako nową osobę',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        highlightColor: ink.highlight,
        splashColor: ink.splash,
        focusColor: ink.focus,
        hoverColor: ink.hover,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  child: Icon(
                    Icons.person_add_rounded,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    'Dodaj „$typed” jako nową osobę',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
