import 'dart:async';

import 'package:flutter/material.dart';

import '../activities/activity_tree.dart';
import '../activities/activity_writer.dart';
import '../data/database.dart';
import 'activities_screen.dart';
import 'activity_icons.dart';
import 'bar_title.dart';
import 'lip_button.dart';
import 'polish.dart';
import 'theme.dart';
import 'undo_bar.dart';

/// What the merge screen hands back: the bar says "Połączono z „…”." with "Cofnij" (aktywnosci.md #A11).
class ActivityMerged {
  const ActivityMerged(this.snapshot, this.targetName);

  final MergeSnapshot snapshot;
  final String targetName;
}

/// "Połącz „…” z…" (ISSUE-014; vault 05_DESIGN/aktywnosci.md #A8): the tree without the source, with search. A row opens
/// the summary (#A9) — it is the confirmation; "Połącz" writes everything at once and goes back to the tree.
class ActivityMergeScreen extends StatefulWidget {
  const ActivityMergeScreen({
    super.key,
    required this.database,
    required this.source,
    required this.tree,
    this.clock = DateTime.now,
  });

  final FriendsheetDatabase database;
  final ActivityNode source;
  final List<ActivityNode> tree;
  final DateTime Function() clock;

  @override
  State<ActivityMergeScreen> createState() => _ActivityMergeScreenState();
}

class _ActivityMergeScreenState extends State<ActivityMergeScreen> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _queryFocus = FocusNode(debugLabel: 'szukaj celu');
  late final List<ActivityNode> _targets = [
    for (final ActivityNode node in widget.tree)
      if (node.id != widget.source.id) node,
  ];
  bool _busy = false;

  @override
  void dispose() {
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  Future<void> _choose(ActivityNode target) async {
    _queryFocus.unfocus();
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final MergePreview preview = await previewMerge(
      widget.database,
      widget.source.id,
      target.id,
    );
    if (!mounted) return;
    final bool? sure = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) =>
          _Summary(source: widget.source, target: target, preview: preview),
    );
    if (sure != true || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      final MergeSnapshot snapshot = await mergeActivity(
        widget.database,
        widget.source.id,
        target.id,
        now: widget.clock(),
      );
      if (mounted) {
        Navigator.of(context).pop(ActivityMerged(snapshot, target.name.trim()));
      }
    } on Object {
      if (!mounted) return;
      setState(() => _busy = false);
      unawaited(showInfoBar(messenger, 'Nie połączono. Spróbuj jeszcze raz.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final List<ActivityRow> rows = searchActivityTree(_targets, _query.text);
    final String query = _query.text.trim();
    return Scaffold(
      // #A8. The source's name is the headline below (ISSUE-035).
      appBar: AppBar(title: const BarTitle('Połącz z\u00a0inną')),
      body: SafeArea(
        top: false,
        // The name scrolls away and the field stays on top: a long name in large text would leave no room for the list
        // above the keyboard.
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: ActivityHeadline(
                node: widget.source,
                name: widget.source.name.trim(),
                line: 'Wybierz, gdzie trafią jej spotkania.',
              ),
            ),
            PinnedHeaderSliver(
              child: ColoredBox(
                color: p.background,
                child: Padding(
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
              ),
            ),
            if (query.isNotEmpty && resultCount(rows) == 0)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Nic nie pasuje do „$query”.',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: p.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.only(bottom: 16),
              sliver: SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) => ActivityTile(
                  row: rows[index],
                  onTap: _busy
                      ? () {}
                      : () => unawaited(_choose(rows[index].node)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// #A9: the source → the target, what changes in words, "Połącz" and "Wybierz inną".
class _Summary extends StatelessWidget {
  const _Summary({
    required this.source,
    required this.target,
    required this.preview,
  });

  final ActivityNode source;
  final ActivityNode target;
  final MergePreview preview;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String from = source.name.trim();
    final String to = target.name.trim();
    final int n = preview.meetings;
    final String main = n == 0
        ? '„$from” zniknie. Nie ma jej w żadnym spotkaniu.'
        : '„$from” zniknie. ${n == 1 ? 'Jej spotkanie dostanie' : 'Jej $n ${plural(n, 'spotkanie', 'spotkania', 'spotkań')} ${plural(n, 'dostanie', 'dostaną', 'dostanie')}'} „$to”.';
    final List<String> more = [
      if (preview.withTarget > 0)
        '${preview.withTarget} z nich już ${plural(preview.withTarget, 'ma', 'mają', 'ma')} „$to” — tam „$from” po prostu zniknie.',
      if (preview.gettingParent > 0 && target.parentName != null)
        n == 1
            ? 'Spotkanie dostanie też „${target.parentName!.trim()}”, jeśli jej nie ma.'
            : 'Spotkania dostaną też „${target.parentName!.trim()}”, jeśli jej nie mają.',
    ];
    Widget side(ActivityNode node) => SizedBox(
      width: 120,
      child: Column(
        children: [
          ActivityDisc(
            id: node.id,
            parentId: node.parentId,
            icon: node.icon,
            size: 56,
          ),
          const SizedBox(height: 6),
          Text(
            node.name.trim(),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (node.parentName != null)
            Text(
              'w: ${node.parentName!.trim()}',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: p.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: 'Połączyć?',
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text('Połączyć?', style: theme.textTheme.titleLarge),
              ),
              const SizedBox(height: 10),
              ExcludeSemantics(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    side(source),
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: 32,
                        color: p.textMuted,
                      ),
                    ),
                    side(target),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(main, style: theme.textTheme.bodyLarge),
              for (final String line in more)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    line,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: p.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              LipButton.filled(
                label: 'Połącz',
                icon: Icons.call_merge_rounded,
                onPressed: () => Navigator.of(context).pop(true),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Wybierz inną'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
