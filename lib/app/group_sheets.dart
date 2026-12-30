import 'dart:async';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../groups/group_details.dart';
import '../groups/group_list.dart';
import '../groups/group_writer.dart';
import '../meetings/search.dart';
import '../persons/person_details.dart';
import 'choice_tile.dart';
import 'icon_grid.dart';
import 'lip_button.dart';
import 'person_sheets.dart';
import 'polish.dart';
import 'suggestion_row.dart';
import 'theme.dart';
import 'utf16_limit.dart';

// The sheets of groups (ISSUE-013; vault 05_DESIGN/grupa.md #G8, #G9 and osoba.md #R16): a group's name, the people of
// a group, the groups of a person. Like a person's sheets they come from below with a title and "Zamknij", and close
// without asking (G-d): what is chosen there is a few taps, and nothing is written before "Zapisz".

/// What a group's sheet did.
sealed class GroupSheetResult {
  const GroupSheetResult();
}

/// "Załóż grupę": the group's screen opens with "Założono grupę." (#G8, #G11).
class GroupCreated extends GroupSheetResult {
  const GroupCreated(this.id);

  final int id;
}

/// "Zapisz zmiany" of the name: "Zapisano zmiany.".
class GroupRenamed extends GroupSheetResult {
  const GroupRenamed();
}

/// "Zapisz skład" or "Zapisz grupy": the bar offers "Cofnij" (#G11, #R14).
class MembersSaved extends GroupSheetResult {
  const MembersSaved(this.snapshot);

  final MembersSnapshot snapshot;
}

Future<GroupSheetResult?> _show(BuildContext context, Widget sheet) =>
    showModalBottomSheet<GroupSheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => sheet,
    );

/// #G8: "Nowa grupa", or — with [id], [name] and [icon] — "Popraw grupę"; #G8a: its icon (ISSUE-014, D5 = a).
Future<GroupSheetResult?> showGroupNameSheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  int? id,
  String? name,
  String? icon,
  DateTime Function() clock = DateTime.now,
}) => _show(
  context,
  _NameSheet(database: database, id: id, name: name, icon: icon, clock: clock),
);

/// #G9: the people of [group] — kept, taken away, added.
Future<GroupSheetResult?> showMembersSheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  required GroupDetails group,
}) => _show(context, _MembersSheet(database: database, group: group));

/// osoba.md #R16: the groups of [person].
Future<GroupSheetResult?> showPersonGroupsSheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  required PersonDetails person,
}) => _show(context, _PersonGroupsSheet(database: database, person: person));

/// "Dołączą 2 osoby · odejdzie 1" (#G9) — only what changes; the numbers keep their nouns with a hard space.
String membersChange(int joining, int leaving) {
  final String join = plural(joining, 'Dołączy', 'Dołączą', 'Dołączy');
  final String leave = plural(leaving, 'odejdzie', 'odejdą', 'odejdzie');
  String people(int n) => '$n ${plural(n, 'osoba', 'osoby', 'osób')}';
  if (joining > 0 && leaving > 0) {
    return '$join ${people(joining)} · $leave $leaving';
  }
  if (joining > 0) return '$join ${people(joining)}';
  return '${leave[0].toUpperCase()}${leave.substring(1)} ${people(leaving)}';
}

/// "Dołączy do 1 grupy · odejdzie z 1" (osoba.md #R16).
String groupsChange(int joining, int leaving) {
  String groups(int n) => '$n ${plural(n, 'grupy', 'grup', 'grup')}';
  if (joining > 0 && leaving > 0) {
    return 'Dołączy do ${groups(joining)} · odejdzie z\u00a0$leaving';
  }
  if (joining > 0) return 'Dołączy do ${groups(joining)}';
  return 'Odejdzie z\u00a0${groups(leaving)}';
}

/// The label over tiles ("W grupie", "Miesiąc").
Widget _label(BuildContext context, String text) => Semantics(
  header: true,
  child: Text(
    text,
    style: Theme.of(context).textTheme.titleSmall?.copyWith(
      color: FriendsheetPalette.of(context).textMuted,
    ),
  ),
);

/// The sentence over the save button: what will change — said as words, never by the colour alone (SC 1.4.1).
Widget _change(BuildContext context, String? text) => text == null
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Semantics(
          liveRegion: true,
          child: Text(
            text,
            // Commas for the reader, as the rows of the list (przegląd `ui` 2026-12-17).
            semanticsLabel: text.replaceAll(' · ', ', '),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: FriendsheetPalette.of(context).textMuted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );

class _NameSheet extends StatefulWidget {
  const _NameSheet({
    required this.database,
    required this.id,
    required this.name,
    required this.icon,
    required this.clock,
  });

  final FriendsheetDatabase database;
  final int? id;
  final String? name;

  /// The stored icon key; none — the group icon.
  final String? icon;
  final DateTime Function() clock;

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  late final TextEditingController _text = TextEditingController(
    text: widget.name ?? '',
  );

  /// The chosen icon key (#G8a); null — "bez ikony", the group icon.
  late String? _icon = widget.icon;

  /// The names of the other groups, for D5 — read when the sheet opens.
  List<String> _others = const [];
  bool _busy = false;
  String? _failure;

  bool get _editing => widget.id != null;

  /// Another group's name, as typed (D5). An untouched field is no repetition: two groups of one name from the import
  /// may keep it (grupa.md → States, skrajny; przegląd `ui` 2026-12-17).
  bool get _repeats =>
      _text.text != widget.name && groupNameTaken(_others, _text.text);

  bool get _canSave {
    final String t = _text.text.trim();
    if (t.isEmpty || _repeats) return false;
    // A field left as stored stays to the letter (updateGroup), so it is no change; the icon alone is one (#G8a).
    return !_editing ||
        (_text.text != widget.name && t != widget.name) ||
        _icon != widget.icon;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_readOthers());
  }

  Future<void> _readOthers() async {
    final List<GroupRow> groups = await readGroupList(widget.database);
    if (!mounted) return;
    setState(() {
      _others = [
        for (final GroupRow g in groups)
          if (g.id != widget.id) g.name,
      ];
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final GroupSheetResult result;
    try {
      final int? id = widget.id;
      if (id == null) {
        result = GroupCreated(
          await createGroup(
            widget.database,
            _text.text,
            icon: _icon,
            now: widget.clock(),
          ),
        );
      } else {
        await updateGroup(widget.database, id, _text.text, icon: _icon);
        result = const GroupRenamed();
      }
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = 'Nie zapisano. Spróbuj jeszcze raz.';
        });
      }
      return;
    }
    if (mounted) Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final int length = _text.text.length;
    return SheetFrame(
      title: _editing ? 'Popraw grupę' : 'Nowa grupa',
      about: widget.name?.trim(),
      failure: _failure,
      save: LipButton.filled(
        label: _editing ? 'Zapisz zmiany' : 'Załóż grupę',
        onPressed: _canSave && !_busy ? () => unawaited(_save()) : null,
      ),
      children: [
        const SizedBox(height: 6),
        TextField(
          controller: _text,
          autofocus: true,
          readOnly: _busy,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          inputFormatters: const [Utf16LengthLimit(groupNameMaxLength)],
          decoration: InputDecoration(
            labelText: 'Nazwa',
            errorText: _repeats ? 'Taka grupa już jest.' : null,
            // From 40 units, as a meeting's name (nowe-spotkanie.md #10).
            counterText: length >= 40 ? '$length/$groupNameMaxLength' : null,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (_canSave && !_busy) unawaited(_save());
          },
        ),
        // #G8a — the same grid as an activity's, "bez ikony" first; the discs in the group's colour (a new group: the
        // first colour, as its id is not known yet).
        const SizedBox(height: 14),
        _label(context, 'Ikona'),
        IconGrid(
          forGroup: true,
          selected: _icon,
          color: FriendsheetPalette.discOf(widget.id ?? 0),
          onSelected: (key) {
            if (!_busy) setState(() => _icon = key);
          },
        ),
      ],
    );
  }
}

class _MembersSheet extends StatefulWidget {
  const _MembersSheet({required this.database, required this.group});

  final FriendsheetDatabase database;
  final GroupDetails group;

  @override
  State<_MembersSheet> createState() => _MembersSheetState();
}

class _MembersSheetState extends State<_MembersSheet> {
  /// The tiles in their order: the group's people, then whoever was added here.
  late final List<PersonOption> _tiles = [...widget.group.members];

  /// Who will be in the group after "Zapisz skład".
  late final Set<int> _chosen = {...widget.group.memberIds};
  late final Set<int> _had = {...widget.group.memberIds};
  final TextEditingController _query = TextEditingController();
  final FocusNode _queryFocus = FocusNode(debugLabel: 'dodaj osobę');
  final ScrollController _scroll = ScrollController();
  bool _busy = false;
  String? _failure;

  List<PersonOption> get _everyone => widget.group.list.people;

  int get _joining => _chosen.where((id) => !_had.contains(id)).length;
  int get _leaving => _had.where((id) => !_chosen.contains(id)).length;

  @override
  void dispose() {
    _query.dispose();
    _queryFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toggle(int id) => setState(() {
    if (!_chosen.remove(id)) _chosen.add(id);
  });

  /// A suggestion tapped: a tile at the end (or, for someone of the group taken away, theirs back); the field clears
  /// and stays active.
  void _add(PersonOption person) {
    setState(() {
      if (!_tiles.any((t) => t.id == person.id)) _tiles.add(person);
      _chosen.add(person.id);
      _query.clear();
    });
    _queryFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final MembersSnapshot? snapshot;
    try {
      snapshot = await setMembers(widget.database, {
        widget.group.id: [
          for (final PersonOption p in _tiles)
            if (_chosen.contains(p.id)) p.id,
        ],
      });
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = 'Nie zapisano. Spróbuj jeszcze raz.';
        });
      }
      return;
    }
    if (mounted) {
      Navigator.of(
        context,
      ).pop(snapshot == null ? null : MembersSaved(snapshot));
    }
  }

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String q = _query.text;
    final bool typing = q.trim().isNotEmpty;
    // With the keyboard up the bottom keeps no room for the sentence and "Zapisz skład" at 360 dp and 200 % (przegląd
    // `ui` 2026-12-17): they scroll at the end of the content then — while typing under the suggestions.
    final bool scrollSave =
        typing || MediaQuery.viewInsetsOf(context).bottom > 0;
    final bool changed = _joining > 0 || _leaving > 0;
    final List<PersonMatch> found = typing
        ? searchPersons(_everyone, q, _chosen, limit: 6)
        : const [];
    final Widget save = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _change(context, changed ? membersChange(_joining, _leaving) : null),
        LipButton.filled(
          label: 'Zapisz skład',
          onPressed: changed && !_busy ? () => unawaited(_save()) : null,
        ),
      ],
    );
    return SheetFrame(
      title: 'Skład grupy',
      about: widget.group.name.trim(),
      failure: _failure,
      scroll: _scroll,
      // The field stays put; the tiles scroll under it, and while typing the suggestions take their place (grupa.md
      // #G9, falsifier of ISSUE-013: at 360 dp and 200 % the field and "Zapisz skład" stay in sight). While typing the
      // sentence and "Zapisz skład" scroll under the suggestions: at 360 dp, 200 % and the keyboard up the bottom had
      // no room for both and overflowed (emulator, dev 2026-12-17).
      top: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          controller: _query,
          focusNode: _queryFocus,
          autofocus: widget.group.members.isEmpty,
          readOnly: _busy,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            hintText: 'Dodaj: imię, nazwisko albo ksywka',
            hintMaxLines: 2,
            maintainHintSize: false,
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: q.isEmpty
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
          onChanged: (_) => setState(() {}),
          // "Dalej" adds the first suggestion and keeps the field.
          onEditingComplete: () {},
          onSubmitted: (_) {
            if (found.isNotEmpty && !_busy) _add(found.first.person);
          },
        ),
      ),
      save: scrollSave ? null : save,
      children: typing
          ? [
              if (found.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      'Nikt nie pasuje do „${q.trim()}”. Nową osobę dodasz na liście osób.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: p.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              for (final PersonMatch m in found)
                SuggestionRow(
                  leading: InitialDisc(
                    id: m.person.id,
                    text: m.person.firstName,
                  ),
                  title: m.person.fullName,
                  subtitle: m.viaNickname != null
                      ? 'ksywka: ${m.viaNickname}'
                      : hasNameTwin(m.person, _everyone)
                      ? personHint(m.person)
                      : null,
                  onTap: _busy ? null : () => _add(m.person),
                ),
              const SizedBox(height: 12),
              save,
            ]
          : [
              if (_tiles.isNotEmpty) ...[
                _label(context, 'W\u00a0grupie'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final PersonOption person in _tiles)
                      ChoiceTile(
                        leading: InitialDisc(
                          id: person.id,
                          text: person.firstName,
                        ),
                        label: shortName(person, _everyone),
                        maxLines: 2,
                        semanticsLabel: _tileLabel(person),
                        selected: _chosen.contains(person.id),
                        onTap: _busy ? null : () => _toggle(person.id),
                      ),
                  ],
                ),
              ],
              if (scrollSave) ...[const SizedBox(height: 12), save],
            ],
    );
  }

  /// The full name, and for the screen reader what the tile's state will do ("odejdzie po zapisie").
  String _tileLabel(PersonOption person) {
    final bool had = _had.contains(person.id);
    final bool chosen = _chosen.contains(person.id);
    if (had && !chosen) return '${person.fullName.trim()}, odejdzie po zapisie';
    if (!had && chosen) return '${person.fullName.trim()}, dołączy po zapisie';
    return person.fullName.trim();
  }
}

class _PersonGroupsSheet extends StatefulWidget {
  const _PersonGroupsSheet({required this.database, required this.person});

  final FriendsheetDatabase database;
  final PersonDetails person;

  @override
  State<_PersonGroupsSheet> createState() => _PersonGroupsSheetState();
}

class _PersonGroupsSheetState extends State<_PersonGroupsSheet> {
  List<GroupRow>? _groups;
  late final Set<int> _had = {
    for (final PersonGroup g in widget.person.groups) g.id,
  };
  late final Set<int> _chosen = {..._had};
  bool _busy = false;
  String? _failure;

  int get _joining => _chosen.where((id) => !_had.contains(id)).length;
  int get _leaving => _had.where((id) => !_chosen.contains(id)).length;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    final List<GroupRow> groups = await readGroupList(widget.database);
    if (mounted) setState(() => _groups = groups);
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final MembersSnapshot? snapshot;
    try {
      snapshot = await setPersonGroups(
        widget.database,
        widget.person.id,
        _chosen,
      );
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = 'Nie zapisano. Spróbuj jeszcze raz.';
        });
      }
      return;
    }
    if (mounted) {
      Navigator.of(
        context,
      ).pop(snapshot == null ? null : MembersSaved(snapshot));
    }
  }

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final List<GroupRow>? groups = _groups;
    final bool changed = _joining > 0 || _leaving > 0;
    return SheetFrame(
      title: 'Grupy',
      about: widget.person.fullName.trim(),
      failure: _failure,
      save: groups == null || groups.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _change(
                  context,
                  changed ? groupsChange(_joining, _leaving) : null,
                ),
                LipButton.filled(
                  label: 'Zapisz grupy',
                  onPressed: changed && !_busy
                      ? () => unawaited(_save())
                      : null,
                ),
              ],
            ),
      children: [
        if (groups == null)
          const SizedBox(height: 48)
        else if (groups.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Jeszcze nie ma grup. Założysz je w\u00a0„Osoby” → „Grupy”.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: p.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final GroupRow g in groups)
                ChoiceTile(
                  leading: IconDisc(id: g.id, icon: Icons.groups_rounded),
                  label: g.name.trim(),
                  maxLines: 2,
                  semanticsLabel: _had.contains(g.id) && !_chosen.contains(g.id)
                      ? '${g.name.trim()}, odejdzie po zapisie'
                      : !_had.contains(g.id) && _chosen.contains(g.id)
                      ? '${g.name.trim()}, dołączy po zapisie'
                      : g.name.trim(),
                  selected: _chosen.contains(g.id),
                  onTap: _busy
                      ? null
                      : () => setState(() {
                          if (!_chosen.remove(g.id)) _chosen.add(g.id);
                        }),
                ),
            ],
          ),
      ],
    );
  }
}
