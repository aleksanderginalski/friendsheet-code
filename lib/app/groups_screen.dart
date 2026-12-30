import 'dart:async';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../groups/group_list.dart';
import 'activity_icons.dart';
import 'bar_title.dart';
import 'group_screen.dart';
import 'group_sheets.dart';
import 'polish.dart';
import 'show_mode.dart';
import 'theme.dart';
import 'undo_bar.dart';

/// The list of groups (ISSUE-013; vault 05_DESIGN/lista-grup.md — the element numbers in comments are its #): every
/// group in the Polish alphabet with the number of its people, and "Nowa grupa". A row opens the group.
class GroupsScreen extends StatefulWidget {
  const GroupsScreen({
    super.key,
    required this.database,
    required this.groupScreen,
    this.clock = DateTime.now,
  });

  final FriendsheetDatabase database;

  /// A group's screen; it may hand back [GroupDeleted].
  final Widget Function(int groupId) groupScreen;

  final DateTime Function() clock;

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen> {
  late Future<List<GroupRow>> _groups = readGroupList(widget.database);
  List<GroupRow>? _known;

  void _reload() {
    if (!mounted) return;
    setState(() {
      _groups = readGroupList(widget.database);
    });
  }

  Future<void> _open(int groupId, {String? said}) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final Future<Object?> pushed = Navigator.of(context).push<Object?>(
      MaterialPageRoute(builder: (_) => widget.groupScreen(groupId)),
    );
    if (said != null) unawaited(showInfoBar(messenger, said));
    final Object? result = await pushed;
    _reload();
    if (result is GroupDeleted) {
      showGroupUndoBar(messenger, widget.database, result, onRestored: _reload);
    }
  }

  /// #GL1 → #G8 "Nowa grupa"; after "Załóż grupę" the new group's screen with "Założono grupę." (#G6, #G11).
  Future<void> _add() async {
    final GroupSheetResult? result = await showGroupNameSheet(
      context,
      database: widget.database,
      clock: widget.clock,
    );
    if (!mounted) return;
    if (result is GroupCreated) {
      await _open(result.id, said: 'Założono grupę.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final TextStyle? muted = theme.textTheme.bodyLarge?.copyWith(
      color: p.textMuted,
      fontWeight: FontWeight.w600,
    );
    return FutureBuilder<List<GroupRow>>(
      future: _groups,
      builder: (context, snapshot) {
        if (snapshot.hasData) _known = snapshot.data;
        final List<GroupRow>? groups = snapshot.data ?? _known;
        final bool showing = Showing.of(context);
        return Scaffold(
          // #GL1
          appBar: AppBar(
            title: const BarTitle('Grupy'),
            actions: [
              if (!showing)
                TextButton.icon(
                  onPressed: () => unawaited(_add()),
                  icon: const Icon(Icons.group_add_rounded, size: 20),
                  label: const Text('Nowa grupa'),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: snapshot.hasError && groups == null
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      showing
                          ? 'Nie udało się odczytać grup.'
                          : 'Nie udało się odczytać grup. Szczegóły: ⋮ → Stan danych.',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  )
                : groups == null
                ? const SizedBox.shrink()
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: groups.length + 1,
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        // #GL2, or the empty state.
                        final int n = groups.length;
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                n == 0
                                    ? 'Jeszcze nie ma grup.'
                                    : '$n ${plural(n, 'grupa', 'grupy', 'grup')}',
                                style: muted,
                              ),
                              if (n == 0 && !showing)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    'Grupę założysz przyciskiem „Nowa grupa”.',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: p.textMuted,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      }
                      final GroupRow g = groups[i - 1];
                      return _GroupRow(
                        group: g,
                        onTap: () => unawaited(_open(g.id)),
                      );
                    },
                  ),
          ),
        );
      },
    );
  }
}

/// #GL3: a group — the disc with the white icon, the name, "12 osób", ›. One target, one node for the screen reader.
class _GroupRow extends StatelessWidget {
  const _GroupRow({required this.group, required this.onTap});

  final GroupRow group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String count = membersText(group.members);
    return Semantics(
      button: true,
      label: '${group.name.trim()}, $count',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                GroupDisc(id: group.id, icon: group.icon, size: 40),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        group.name.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        count,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: p.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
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
