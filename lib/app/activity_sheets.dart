import 'dart:async';

import 'package:flutter/material.dart';

import '../activities/activity_keys.dart';
import '../activities/activity_tree.dart';
import '../activities/activity_writer.dart';
import '../data/database.dart';
import 'activities_screen.dart';
import 'activity_icons.dart';
import 'choice_tile.dart';
import 'icon_grid.dart';
import 'lip_button.dart';
import 'person_sheets.dart';
import 'theme.dart';
import 'utf16_limit.dart';

// The sheets of an activity (ISSUE-014; vault 05_DESIGN/aktywnosci.md #A6, #A7): what can be done with it, and its name,
// parent and icon. Like the other sheets they come from below with a title and "Zamknij", and close without asking:
// nothing is written before the button.

/// What #A6 offers.
enum ActivityAction { edit, addChild, merge, delete }

/// What the sheet of #A7 did.
sealed class ActivitySheetResult {
  const ActivitySheetResult();
}

/// "Dodaj aktywność": the bar says "Dodano „…”.".
class ActivityAdded extends ActivitySheetResult {
  const ActivityAdded(this.name);

  final String name;
}

/// "Zapisz zmiany": the bar says "Zapisano zmiany.".
class ActivityChanged extends ActivitySheetResult {
  const ActivityChanged();
}

/// #A6: the activity — its disc, name, where it is and its numbers — and what can be done; what cannot is off, with the
/// reason under it (D1 = a: only one without meetings and children is deleted; a parent with children is not merged).
Future<ActivityAction?> showActivityActions(
  BuildContext context,
  ActivityNode node,
) => showModalBottomSheet<ActivityAction>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => _ActionsSheet(node: node),
);

/// #A7: "Nowa aktywność" (under [parentId], or of the first level), or — with [editing] — "Popraw aktywność".
Future<ActivitySheetResult?> showActivitySheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  required List<ActivityNode> tree,
  ActivityNode? editing,
  int? parentId,
  DateTime Function() clock = DateTime.now,
}) => showModalBottomSheet<ActivitySheetResult>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _EditSheet(
    database: database,
    tree: tree,
    editing: editing,
    parentId: parentId,
    clock: clock,
  ),
);

class _ActionsSheet extends StatelessWidget {
  const _ActionsSheet({required this.node});

  final ActivityNode node;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String name = node.name.trim();
    final String where = node.parentName == null
        ? 'pierwszy poziom'
        : 'w: ${node.parentName!.trim()}';
    final String? noMerge = node.childCount > 0
        ? 'Najpierw połącz albo przenieś jej podrzędne.'
        : null;
    final String? noDelete = node.meetingCount > 0 && node.childCount > 0
        ? 'Jest w ${_inMeetings(node.meetingCount)} i ma podrzędne.'
        : node.meetingCount > 0
        ? 'Jest w ${_inMeetings(node.meetingCount)} — połącz ją z inną.'
        : node.childCount > 0
        ? 'Ma podrzędne.'
        : null;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: name,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Row(
                  children: [
                    ActivityDisc(
                      id: node.id,
                      parentId: node.parentId,
                      icon: node.icon,
                      size: 56,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              name,
                              style: theme.textTheme.titleLarge,
                            ),
                          ),
                          for (final String line in [
                            where,
                            activityNumbers(node),
                          ])
                            Text(
                              line,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: p.textMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              _Action(
                icon: Icons.edit_rounded,
                label: 'Popraw',
                onTap: () => Navigator.of(context).pop(ActivityAction.edit),
              ),
              if (node.parentId == null)
                _Action(
                  icon: Icons.add_rounded,
                  label: 'Dodaj podrzędną',
                  onTap: () =>
                      Navigator.of(context).pop(ActivityAction.addChild),
                ),
              _Action(
                icon: Icons.call_merge_rounded,
                label: 'Połącz z inną…',
                why: noMerge,
                onTap: () => Navigator.of(context).pop(ActivityAction.merge),
              ),
              _Action(
                icon: Icons.delete_rounded,
                label: 'Usuń',
                why: noDelete,
                danger: true,
                onTap: () => Navigator.of(context).pop(ActivityAction.delete),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "12 spotkaniach" — the locative after "Jest w".
String _inMeetings(int n) => n == 1 ? '1 spotkaniu' : '$n spotkaniach';

/// A row of #A6: 56 dp, the icon in the action green (in the error colour for "Usuń"). With [why] it is off and the
/// reason stands under it; the screen reader hears both.
class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.onTap,
    this.why,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? why;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final bool off = why != null;
    final Color color = off
        ? p.onOff
        : danger
        ? theme.colorScheme.error
        : p.primary;
    return Semantics(
      button: true,
      enabled: !off,
      label: off ? '$label. $why' : label,
      excludeSemantics: true,
      onTap: off ? null : onTap,
      child: InkWell(
        onTap: off ? null : onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Icon(icon, color: color),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: off
                                ? p.onOff
                                : danger
                                ? theme.colorScheme.error
                                : p.text,
                          ),
                        ),
                        if (off)
                          Text(
                            why!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: p.textMuted,
                              fontWeight: FontWeight.w600,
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
      ),
    );
  }
}

class _EditSheet extends StatefulWidget {
  const _EditSheet({
    required this.database,
    required this.tree,
    required this.editing,
    required this.parentId,
    required this.clock,
  });

  final FriendsheetDatabase database;
  final List<ActivityNode> tree;
  final ActivityNode? editing;
  final int? parentId;
  final DateTime Function() clock;

  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  late final TextEditingController _text = TextEditingController(
    text: widget.editing?.name ?? '',
  );
  late int? _parent = widget.editing?.parentId ?? widget.parentId;
  late String _icon = widget.editing?.icon ?? otherIconKey;
  bool _busy = false;
  String? _failure;

  ActivityNode? get _stored => widget.editing;

  /// The names of the other activities — every one, also one that cannot be chosen (#A7).
  late final List<String> _others = [
    for (final ActivityNode node in widget.tree)
      if (node.id != _stored?.id) node.name,
  ];

  /// The activities of the first level it may go under: never itself.
  late final List<ActivityNode> _parents = [
    for (final ActivityNode node in widget.tree)
      if (node.parentId == null && node.id != _stored?.id) node,
  ];

  /// An activity with children stays on the first level.
  bool get _hasChildren => (_stored?.childCount ?? 0) > 0;

  /// The id the colour of the preview goes by: the activity's own, or — for a new one — the next the base will give.
  late final int _previewId =
      _stored?.id ??
      (widget.tree.isEmpty
          ? 1
          : widget.tree.map((a) => a.id).reduce((x, y) => x > y ? x : y) + 1);

  bool get _nameChanged =>
      _stored == null ||
      (_text.text != _stored!.name && _text.text.trim() != _stored!.name);

  /// Another activity's name, as typed. An untouched field is no repetition (two of one name from the import keep it).
  bool get _repeats =>
      _text.text != _stored?.name && activityNameTaken(_others, _text.text);

  bool get _canSave {
    if (_text.text.trim().isEmpty || _repeats) return false;
    final ActivityNode? stored = _stored;
    if (stored == null) return true;
    return _nameChanged || _icon != stored.icon || _parent != stored.parentId;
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
    final ActivitySheetResult result;
    try {
      final ActivityNode? stored = _stored;
      if (stored == null) {
        await createActivity(
          widget.database,
          _text.text,
          icon: _icon,
          parentId: _parent,
          now: widget.clock(),
        );
        result = ActivityAdded(_text.text.trim());
      } else {
        await updateActivity(
          widget.database,
          stored.id,
          name: _text.text,
          icon: _icon,
          parentId: _parent,
        );
        result = const ActivityChanged();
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
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ActivityNode? stored = _stored;
    final int length = _text.text.length;
    final Color color = FriendsheetPalette.activityDiscOf(_previewId, _parent);
    final TextStyle? label = theme.textTheme.titleSmall?.copyWith(
      color: p.textMuted,
    );
    final TextStyle? sentence = theme.textTheme.bodyMedium?.copyWith(
      color: p.textMuted,
      fontWeight: FontWeight.w600,
    );
    return SheetFrame(
      title: stored == null ? 'Nowa aktywność' : 'Popraw aktywność',
      failure: _failure,
      save: LipButton.filled(
        label: stored == null ? 'Dodaj aktywność' : 'Zapisz zmiany',
        onPressed: _canSave && !_busy ? () => unawaited(_save()) : null,
      ),
      children: [
        // The preview: how it will look (#A7).
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 10),
            child: Row(
              children: [
                IconDisc(
                  id: _previewId,
                  icon: activityIcon(_icon),
                  color: color,
                  size: 56,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    _text.text.trim().isEmpty ? ' ' : _text.text.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ],
            ),
          ),
        ),
        TextField(
          controller: _text,
          autofocus: true,
          readOnly: _busy,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          inputFormatters: const [Utf16LengthLimit(activityNameMaxLength)],
          decoration: InputDecoration(
            labelText: 'Nazwa',
            errorText: _repeats ? 'Taka aktywność już jest.' : null,
            counterText: length >= 40 ? '$length/$activityNameMaxLength' : null,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
        ),
        const SizedBox(height: 14),
        Semantics(header: true, child: Text('Należy do', style: label)),
        const SizedBox(height: 6),
        if (_hasChildren)
          Text(
            'Ma podrzędne, więc zostaje na pierwszym poziomie.',
            style: sentence,
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceTile(
                label: 'Nic — pierwszy poziom',
                selected: _parent == null,
                onTap: _busy ? null : () => setState(() => _parent = null),
              ),
              for (final ActivityNode top in _parents)
                ChoiceTile(
                  label: top.name.trim(),
                  selected: _parent == top.id,
                  leading: ActivityDisc(id: top.id, icon: top.icon),
                  onTap: _busy ? null : () => setState(() => _parent = top.id),
                ),
            ],
          ),
        // D3 = a: moving it leaves its meetings as they are.
        if (stored != null &&
            _parent != stored.parentId &&
            stored.meetingCount > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Jej spotkania zostaną, jak są.', style: sentence),
          ),
        const SizedBox(height: 14),
        Semantics(header: true, child: Text('Ikona', style: label)),
        IconGrid(
          selected: _icon,
          color: color,
          onSelected: (key) {
            if (_busy || key == null) return;
            setState(() => _icon = key);
          },
        ),
      ],
    );
  }
}
