import 'package:flutter/material.dart';

import '../meetings/search.dart';
import '../story/story_data.dart';
import 'activity_icons.dart';
import 'choice_tile.dart';
import 'lip_button.dart';
import 'person_sheets.dart';
import 'polish.dart';
import 'suggestion_row.dart';
import 'theme.dart';

/// #W10 (ISSUE-019; vault 05_DESIGN/wspolna-historia.md): whose story — people, a pair or a group. Hands back the
/// people chosen, in the order they were added, or null when closed.
Future<List<int>?> showStoryPeopleSheet(
  BuildContext context, {
  required StoryData data,
  required List<int> chosen,
}) => showModalBottomSheet<List<int>>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _StoryPeopleSheet(data: data, chosen: chosen),
);

class _StoryPeopleSheet extends StatefulWidget {
  const _StoryPeopleSheet({required this.data, required this.chosen});

  final StoryData data;
  final List<int> chosen;

  @override
  State<_StoryPeopleSheet> createState() => _StoryPeopleSheetState();
}

class _StoryPeopleSheetState extends State<_StoryPeopleSheet> {
  late final List<int> _chosen = [...widget.chosen];
  final TextEditingController _query = TextEditingController();
  final FocusNode _queryFocus = FocusNode(debugLabel: 'czyja historia');

  StoryData get _data => widget.data;

  @override
  void dispose() {
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  void _add(List<int> people) => setState(() {
    for (final int id in people) {
      if (!_chosen.contains(id) && _data.people.containsKey(id)) {
        _chosen.add(id);
      }
    }
    _query.clear();
  });

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String q = _query.text.trim();
    final Set<int> chosen = _chosen.toSet();
    // At 360 dp and 200 % with the keyboard up there is no room for a button that stands still (as "Skład grupy").
    final bool scrollButton = MediaQuery.viewInsetsOf(context).bottom > 0;
    final int n = _chosen.length;
    final Widget show = LipButton.filled(
      label: n == 0
          ? 'Pokaż historię'
          : 'Pokaż historię ·\u00a0$n\u00a0${plural(n, 'osoba', 'osoby', 'osób')}',
      onPressed: n == 0 ? null : () => Navigator.of(context).pop(_chosen),
    );
    return SheetFrame(
      title: 'Czyja historia?',
      top: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          controller: _query,
          focusNode: _queryFocus,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Osoba, para albo grupa',
            hintMaxLines: 2,
            // One line again as soon as something is typed: the suggestions need the room at large text.
            maintainHintSize: false,
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _query.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Wyczyść pole',
                    onPressed: () {
                      setState(_query.clear);
                      _queryFocus.requestFocus();
                    },
                  ),
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
      save: scrollButton ? null : show,
      children: [
        if (q.isNotEmpty)
          ..._found(context, q, chosen)
        else ...[
          if (_chosen.isNotEmpty) ...[
            Row(
              children: [
                Expanded(child: _label(context, 'Wybrane')),
                TextButton(
                  onPressed: () => setState(_chosen.clear),
                  child: const Text(
                    'Wyczyść',
                    semanticsLabel: 'Wyczyść, nie wybierać nikogo',
                  ),
                ),
              ],
            ),
            _wrap([
              for (final int id in _chosen)
                if (_data.people[id] case final PersonOption person)
                  _personTile(person, selected: true),
            ]),
          ],
          if (_shortcuts(chosen) case final List<PeopleShortcut> shortcuts
              when shortcuts.isNotEmpty) ...[
            _label(context, 'Pary i\u00a0grupy'),
            _wrap([
              for (final PeopleShortcut s in shortcuts) _shortcutTile(p, s),
            ]),
          ],
          if (recentPersons(_data.everyone, chosen)
              case final List<PersonOption> recent when recent.isNotEmpty) ...[
            _label(context, 'Ostatnio widziani'),
            _wrap([
              for (final PersonOption person in recent)
                _personTile(person, selected: false),
            ]),
          ],
        ],
        if (scrollButton) ...[const SizedBox(height: 12), show],
      ],
    );
  }

  List<PeopleShortcut> _shortcuts(Set<int> chosen) => pairsAndGroups(
    _data.suggestions.pairs,
    [
      for (final GroupOption g in _data.suggestions.groups)
        if (g.memberIds.isNotEmpty) g,
    ],
    chosen,
    limit: 8,
  );

  /// While typing: the people, then the pairs of the people found, then the groups by name.
  List<Widget> _found(BuildContext context, String q, Set<int> chosen) {
    final List<PersonMatch> people = searchPersons(
      _data.everyone,
      q,
      chosen,
      limit: 6,
    );
    final Set<int> ids = {for (final PersonMatch m in people) m.person.id};
    final List<PairOption> pairs = [
      for (final PairOption pair in _data.suggestions.pairs)
        if (pair.personIds.any(ids.contains) &&
            !pair.personIds.every(chosen.contains))
          pair,
    ];
    final List<String> words = foldedWords(q);
    final List<GroupOption> groups = [
      for (final GroupOption g in _data.suggestions.groups)
        if (g.memberIds.isNotEmpty &&
            !g.memberIds.every(chosen.contains) &&
            words.every(foldPolish(g.name).contains))
          g,
    ];
    if (people.isEmpty && pairs.isEmpty && groups.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Semantics(
            liveRegion: true,
            child: Text(
              'Nic nie pasuje do „$q”.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: FriendsheetPalette.of(context).textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ];
    }
    final Color face = Theme.of(context).colorScheme.surface;
    return [
      for (final PersonMatch m in people)
        SuggestionRow(
          leading: InitialDisc(id: m.person.id, text: m.person.firstName),
          title: m.person.fullName,
          subtitle: m.viaNickname != null
              ? 'ksywka: ${m.viaNickname}'
              : hasNameTwin(m.person, _data.everyone)
              ? personHint(m.person)
              : null,
          onTap: () => _add([m.person.id]),
        ),
      for (final PairOption pair in pairs.take(2))
        SuggestionRow(
          leading: _pairDiscs(pair, face),
          title: _pairName(pair),
          subtitle: 'para',
          onTap: () => _add(pair.personIds),
        ),
      for (final GroupOption g in groups.take(3))
        SuggestionRow(
          leading: GroupDisc(id: g.id, icon: g.icon),
          title: g.name.trim(),
          subtitle: _size(g),
          onTap: () => _add(g.memberIds),
        ),
    ];
  }

  Widget _personTile(PersonOption person, {required bool selected}) =>
      ChoiceTile(
        leading: InitialDisc(id: person.id, text: person.firstName),
        label: _data.label(person.id),
        maxLines: 2,
        semanticsLabel: person.fullName.trim(),
        tapHint: selected ? 'zdjąć' : 'dodać',
        selected: selected,
        onTap: selected
            ? () => setState(() => _chosen.remove(person.id))
            : () => _add([person.id]),
      );

  Widget _shortcutTile(FriendsheetPalette p, PeopleShortcut shortcut) =>
      switch (shortcut) {
        PairShortcut(:final PairOption pair) => ChoiceTile(
          leading: _pairDiscs(pair, p.background),
          label: _pairName(pair),
          maxLines: 2,
          semanticsLabel: 'Para: ${_pairName(pair)}',
          tapHint: 'dodać oboje',
          onTap: () => _add(pair.personIds),
        ),
        GroupShortcut(:final GroupOption group) => ChoiceTile(
          leading: GroupDisc(id: group.id, icon: group.icon),
          label: group.name.trim(),
          maxLines: 2,
          semanticsLabel: 'Grupa: ${group.name.trim()}, ${_size(group)}',
          trailing: Text(
            '${group.memberIds.length}',
            style: TextStyle(color: p.textMuted),
          ),
          tapHint: 'dodać wszystkich',
          onTap: () => _add(group.memberIds),
        ),
      };

  Widget _pairDiscs(PairOption pair, Color ring) => OverlappingDiscs(
    ring: ring,
    discs: [
      for (final int id in pair.personIds)
        InitialDisc(id: id, text: _data.people[id]?.firstName ?? '?'),
    ],
  );

  String _pairName(PairOption pair) =>
      pair.personIds.map(_data.label).join(' i\u00a0');

  String _size(GroupOption g) =>
      '${g.memberIds.length}\u00a0${plural(g.memberIds.length, 'osoba', 'osoby', 'osób')}';

  Widget _wrap(List<Widget> tiles) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Wrap(spacing: 8, runSpacing: 4, children: tiles),
  );

  Widget _label(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 6),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: FriendsheetPalette.of(context).textMuted,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}
