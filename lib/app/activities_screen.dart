import 'dart:async';

import 'package:flutter/material.dart';

import '../activities/activity_tree.dart';
import '../activities/activity_writer.dart';
import '../data/database.dart';
import 'activity_icons.dart';
import 'activity_merge_screen.dart';
import 'activity_sheets.dart';
import 'bar_title.dart';
import 'polish.dart';
import 'theme.dart';
import 'undo_bar.dart';

/// The tree of activities (ISSUE-014; vault 05_DESIGN/aktywnosci.md — the element numbers in comments are its #): every
/// activity in two levels with its numbers, search, "Nowa". A row opens the sheet of what can be done with it.
class ActivitiesScreen extends StatefulWidget {
  const ActivitiesScreen({
    super.key,
    required this.database,
    this.clock = DateTime.now,
  });

  final FriendsheetDatabase database;
  final DateTime Function() clock;

  @override
  State<ActivitiesScreen> createState() => _ActivitiesScreenState();
}

class _ActivitiesScreenState extends State<ActivitiesScreen> {
  late Future<List<ActivityNode>> _tree = readActivityTree(widget.database);
  List<ActivityNode>? _known;
  final TextEditingController _query = TextEditingController();
  final FocusNode _queryFocus = FocusNode(debugLabel: 'szukaj aktywności');

  @override
  void dispose() {
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _tree = readActivityTree(widget.database);
    });
  }

  /// #A1 "Nowa", or "Dodaj podrzędną" of #A6 with [parentId].
  Future<void> _add(List<ActivityNode> tree, {int? parentId}) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final ActivitySheetResult? result = await showActivitySheet(
      context,
      database: widget.database,
      tree: tree,
      parentId: parentId,
      clock: widget.clock,
    );
    _reload();
    if (result is ActivityAdded) {
      unawaited(showInfoBar(messenger, 'Dodano „${result.name}”.'));
    }
  }

  /// A row → #A6, then what was chosen there.
  Future<void> _open(ActivityNode node, List<ActivityNode> tree) async {
    final ActivityAction? action = await showActivityActions(context, node);
    if (!mounted || action == null) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    switch (action) {
      case ActivityAction.edit:
        final ActivitySheetResult? result = await showActivitySheet(
          context,
          database: widget.database,
          tree: tree,
          editing: node,
          clock: widget.clock,
        );
        _reload();
        if (result is ActivityChanged) {
          unawaited(showInfoBar(messenger, 'Zapisano zmiany.'));
        }
      case ActivityAction.addChild:
        await _add(tree, parentId: node.id);
      case ActivityAction.merge:
        final ActivityMerged? merged = await Navigator.of(context)
            .push<ActivityMerged>(
              MaterialPageRoute(
                builder: (_) => ActivityMergeScreen(
                  database: widget.database,
                  source: node,
                  tree: tree,
                  clock: widget.clock,
                ),
              ),
            );
        _reload();
        if (merged != null) {
          unawaited(
            showRestoreBar(
              messenger,
              message: 'Połączono z „${merged.targetName}”.',
              restore: () => restoreMerge(widget.database, merged.snapshot),
              restored: 'Przywrócono „${node.name.trim()}”.',
              failed:
                  'Nie udało się cofnąć połączenia. Jest w kopii: ⋮ → Odtwórz z kopii.',
              onRestored: _reload,
            ),
          );
        }
      case ActivityAction.delete:
        await _delete(node, messenger);
    }
  }

  /// #A10: the window, then the bar with "Cofnij".
  Future<void> _delete(
    ActivityNode node,
    ScaffoldMessengerState messenger,
  ) async {
    final String name = node.name.trim();
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Usunąć „$name”?'),
        content: const Text('Nie ma jej w żadnym spotkaniu.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Zostaw'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Usuń'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final ActivitySnapshot taken;
    try {
      taken = await deleteActivity(widget.database, node.id);
    } on Object {
      unawaited(
        showInfoBar(messenger, 'Nie usunięto aktywności. Spróbuj jeszcze raz.'),
      );
      return;
    }
    _reload();
    unawaited(
      showRestoreBar(
        messenger,
        message: 'Usunięto „$name”.',
        restore: () => restoreActivity(widget.database, taken),
        restored: 'Przywrócono „$name”.',
        failed:
            'Nie udało się przywrócić aktywności. Jest w kopii: ⋮ → Odtwórz z kopii.',
        onRestored: _reload,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final TextStyle? muted = theme.textTheme.bodyLarge?.copyWith(
      color: p.textMuted,
      fontWeight: FontWeight.w600,
    );
    return FutureBuilder<List<ActivityNode>>(
      future: _tree,
      builder: (context, snapshot) {
        if (snapshot.hasData) _known = snapshot.data;
        final List<ActivityNode>? tree = snapshot.data ?? _known;
        return Scaffold(
          // #A1
          appBar: AppBar(
            title: const BarTitle('Aktywności'),
            actions: [
              TextButton.icon(
                onPressed: tree == null ? null : () => unawaited(_add(tree)),
                icon: const Icon(Icons.add_rounded, size: 20),
                label: const Text('Nowa'),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: snapshot.hasError && tree == null
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'Nie udało się odczytać aktywności. Szczegóły: ⋮ → Stan danych.',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  )
                : tree == null
                ? const SizedBox.shrink()
                : _body(context, tree, muted),
          ),
        );
      },
    );
  }

  Widget _body(
    BuildContext context,
    List<ActivityNode> tree,
    TextStyle? muted,
  ) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    if (tree.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Jeszcze nie ma aktywności.', style: muted),
            const SizedBox(height: 8),
            Text(
              'Dodasz ją przyciskiem „Nowa” albo przy spotkaniu.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: p.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }
    final String query = _query.text.trim();
    final List<ActivityRow> rows = searchActivityTree(tree, query);
    final int found = resultCount(rows);
    // #A2
    final String count = query.isEmpty
        ? '${tree.length} ${plural(tree.length, 'aktywność', 'aktywności', 'aktywności')}'
        : found == 0
        ? 'Nic nie pasuje do „$query”.'
        : '$found ${plural(found, 'wynik', 'wyniki', 'wyników')}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Semantics(
            liveRegion: query.isNotEmpty,
            child: Text(count, style: muted),
          ),
        ),
        // #A3
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: _query,
            focusNode: _queryFocus,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Szukaj aktywności',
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
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _queryFocus.unfocus(),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 16),
            itemCount: rows.length,
            itemBuilder: (context, index) => ActivityTile(
              row: rows[index],
              onTap: () => unawaited(_open(rows[index].node, tree)),
            ),
          ),
        ),
      ],
    );
  }
}

/// "4 podrzędne · 312 spotkań" (#A4) — what a row says under the name; a child only its meetings.
String activityNumbers(ActivityNode node) {
  final String meetings = node.meetingCount == 0
      ? 'bez spotkań'
      : '${node.meetingCount} ${plural(node.meetingCount, 'spotkanie', 'spotkania', 'spotkań')}';
  if (node.childCount == 0) return meetings;
  return '${node.childCount} ${plural(node.childCount, 'podrzędna', 'podrzędne', 'podrzędnych')} · $meetings';
}

/// #A4, #A5: an activity — its disc, its name, the numbers, ›; a child indented with the line of the tree. One target,
/// one node for the screen reader ("Bieganie, w: Sport, 48 spotkań"). A parent shown only for a matching child is a
/// header without numbers (Search rules).
class ActivityTile extends StatelessWidget {
  const ActivityTile({super.key, required this.row, required this.onTap});

  final ActivityRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ActivityNode node = row.node;
    final bool child = node.parentId != null && node.parentName != null;
    final String name = node.name.trim();
    final String numbers = activityNumbers(node);
    final String note = node.selectable
        ? ''
        : ' · nie do wyboru przy spotkaniu';
    final String label = row.headerOnly
        ? name
        : child
        ? '$name, w: ${node.parentName!.trim()}, ${numbers.replaceAll(' · ', ', ')}${node.selectable ? '' : ', nie do wyboru przy spotkaniu'}'
        : '$name, ${numbers.replaceAll(' · ', ', ')}${node.selectable ? '' : ', nie do wyboru przy spotkaniu'}';
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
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
                  painter: TreeLine(last: row.lastChild, color: p.divider),
                ),
              ),
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: row.headerOnly ? 56 : 64),
              child: Row(
                children: [
                  SizedBox(width: child ? 44 : 16),
                  ActivityDisc(
                    id: node.id,
                    parentId: node.parentId,
                    icon: node.icon,
                    size: 40,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: row.headerOnly ? p.textMuted : null,
                            ),
                          ),
                          if (!row.headerOnly)
                            Text(
                              '$numbers$note',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: p.textMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      color: p.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The line of the tree before a child (#A5): down the children of a parent, across to the disc; the last child — "L".
/// Decoration: the tree is told by the indent and the screen reader's "w: Sport".
class TreeLine extends CustomPainter {
  const TreeLine({required this.last, required this.color});

  final bool last;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..strokeWidth = 2;
    const double x = 29;
    final double mid = size.height / 2;
    canvas
      ..drawLine(const Offset(x, 0), Offset(x, last ? mid : size.height), paint)
      ..drawLine(Offset(x, mid), Offset(size.width, mid), paint);
  }

  @override
  bool shouldRepaint(TreeLine old) => old.last != last || old.color != color;
}
