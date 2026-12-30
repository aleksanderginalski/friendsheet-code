import 'dart:async';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../groups/group_details.dart';
import '../groups/group_writer.dart';
import '../meetings/meeting_rules.dart';
import '../meetings/search.dart';
import 'activity_icons.dart';
import 'group_sheets.dart';
import 'lip_button.dart';
import 'person_row.dart';
import 'person_screen.dart';
import 'person_sheets.dart';
import 'polish.dart';
import 'show_mode.dart';
import 'story_link.dart';
import 'switch_reminder.dart';
import 'theme.dart';
import 'undo_bar.dart';

/// The group was deleted: the screen below offers "Cofnij" (grupa.md #G11).
class GroupDeleted {
  const GroupDeleted(this.snapshot, this.name);

  final GroupSnapshot snapshot;
  final String name;
}

/// The bar after a group was deleted, on the screen [messenger] belongs to.
void showGroupUndoBar(
  ScaffoldMessengerState messenger,
  FriendsheetDatabase database,
  GroupDeleted deleted, {
  VoidCallback? onRestored,
}) => unawaited(
  showRestoreBar(
    messenger,
    message: 'Usunięto grupę „${deleted.name.trim()}”.',
    restore: () => restoreGroup(database, deleted.snapshot),
    restored: 'Przywrócono grupę.',
    failed:
        'Nie udało się przywrócić grupy. Jest w kopii: ⋮ → Odtwórz z kopii.',
    onRestored: onRestored,
  ),
);

/// The bar after the people of a group — or the groups of a person — were saved (grupa.md #G11, osoba.md #R14).
void showMembersUndoBar(
  ScaffoldMessengerState messenger,
  FriendsheetDatabase database,
  MembersSnapshot snapshot, {
  required bool ofPerson,
  VoidCallback? onRestored,
}) => unawaited(
  showRestoreBar(
    messenger,
    message: ofPerson ? 'Zapisano grupy.' : 'Zapisano skład grupy.',
    restore: () => restoreMembers(database, snapshot),
    restored: ofPerson ? 'Przywrócono grupy.' : 'Przywrócono skład grupy.',
    failed: ofPerson
        ? 'Nie udało się przywrócić grup. Jest w kopii: ⋮ → Odtwórz z kopii.'
        : 'Nie udało się przywrócić składu grupy. Jest w kopii: ⋮ → Odtwórz z kopii.',
    onRestored: onRestored,
  ),
);

/// "12 osób", "jeszcze nikogo" (grupa.md #G2, lista-grup.md #GL3).
String membersText(int n) =>
    n == 0 ? 'jeszcze nikogo' : '$n ${plural(n, 'osoba', 'osoby', 'osób')}';

/// One group (ISSUE-013; vault 05_DESIGN/grupa.md — the element numbers in comments are its #): its name, its people in
/// the group's order, "Zmień skład", "Popraw" the name and ⋮ → "Usuń grupę".
class GroupScreen extends StatefulWidget {
  const GroupScreen({
    super.key,
    required this.database,
    required this.groupId,
    this.personScreen,
    this.storyScreen,
    this.clock = DateTime.now,
  });

  final FriendsheetDatabase database;
  final int groupId;

  /// A person's screen (#G5).
  final Widget Function(int personId)? personScreen;

  /// The shared story of the group's people (#G3a, ISSUE-019).
  final Widget Function(List<int> people)? storyScreen;

  final DateTime Function() clock;

  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  late Future<GroupDetails?> _details = _read();
  GroupDetails? _known;
  bool _busy = false;

  Future<GroupDetails?> _read() async {
    final GroupDetails? d = await readGroup(
      widget.database,
      widget.groupId,
      today: calendarDay(widget.clock()),
    );
    if (d == null) {
      // Gone meanwhile (grupa.md → States, błąd): back.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    }
    _known = d;
    return d;
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _details = _read();
    });
  }

  Future<void> _push(Widget screen) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final Object? result = await Navigator.of(
      context,
    ).push<Object?>(MaterialPageRoute(builder: (_) => screen));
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

  Future<void> _sheet(Future<GroupSheetResult?> sheet) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final GroupSheetResult? result = await sheet;
    if (!mounted || result == null) return;
    _reload();
    switch (result) {
      case GroupCreated() || GroupRenamed():
        unawaited(showInfoBar(messenger, 'Zapisano zmiany.'));
      case MembersSaved(:final MembersSnapshot snapshot):
        showMembersUndoBar(
          messenger,
          widget.database,
          snapshot,
          ofPerson: false,
          onRestored: _reload,
        );
    }
  }

  void _members(GroupDetails d) => unawaited(
    _sheet(showMembersSheet(context, database: widget.database, group: d)),
  );

  /// ⋮ → "Usuń grupę" (#G10): the window, then the list of groups with "Cofnij".
  Future<void> _delete(GroupDetails d) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final int n = d.members.length;
    final bool sure = await askSure(
      context,
      'Usunąć grupę „${d.name.trim()}”?',
      n == 0
          ? 'Grupa zniknie z\u00a0dziennika.'
          : 'Grupa zniknie z\u00a0dziennika. ${membersText(n)} i ich spotkania zostają.',
    );
    if (!sure || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      final GroupSnapshot taken = await deleteGroup(widget.database, d.id);
      if (mounted) Navigator.of(context).pop(GroupDeleted(taken, d.name));
    } on Object {
      if (!mounted) return;
      setState(() => _busy = false);
      unawaited(showInfoBar(messenger, 'Nie usunięto. Spróbuj jeszcze raz.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<GroupDetails?>(
      future: _details,
      builder: (context, snapshot) {
        final GroupDetails? d = snapshot.data ?? _known;
        final bool showing = Showing.of(context);
        return Scaffold(
          // #G1: back, "Popraw", ⋮ → "Usuń grupę".
          appBar: AppBar(
            actions: d == null || showing
                ? null
                : [
                    TextButton.icon(
                      onPressed: _busy
                          ? null
                          : () => unawaited(
                              _sheet(
                                showGroupNameSheet(
                                  context,
                                  database: widget.database,
                                  id: d.id,
                                  name: d.name,
                                  icon: d.icon,
                                  clock: widget.clock,
                                ),
                              ),
                            ),
                      icon: const Icon(Icons.edit_rounded, size: 20),
                      label: const Text('Popraw'),
                    ),
                    PopupMenuButton<int>(
                      tooltip: 'Więcej',
                      enabled: !_busy,
                      onSelected: (_) => unawaited(_delete(d)),
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 0,
                          child: Row(
                            children: [
                              Icon(Icons.delete_rounded),
                              SizedBox(width: 12),
                              Text('Usuń grupę'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
          ),
          body: snapshot.hasError && d == null
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Nie udało się odczytać grupy.',
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                )
              : d == null
              ? const SizedBox.shrink()
              : _body(context, d),
        );
      },
    );
  }

  Widget _body(BuildContext context, GroupDetails d) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final Widget Function(int)? personScreen = widget.personScreen;
    final List<PersonOption> everyone = d.list.people;
    // Shown to others (ISSUE-020): the group as it is, nothing to change.
    final bool showing = Showing.of(context);
    final List<Widget> head = [
      // #G2
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: Row(
          children: [
            ExcludeSemantics(
              child: GroupDisc(id: d.id, icon: d.icon, size: 56),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      d.name.trim(),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: p.text,
                      ),
                    ),
                  ),
                  Text(
                    membersText(d.members.length),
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
      // #G3
      if (!showing)
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: SwitchReminder(),
        ),
      // #G3a (ISSUE-019)
      if (widget.storyScreen case final story? when d.members.isNotEmpty)
        StoryLink(
          onTap: _busy ? null : () => unawaited(_push(story(d.memberIds))),
        ),
      // #G4: the action in the section's row (G-b); at 200 % it goes under the title.
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Semantics(
                header: true,
                child: Text(
                  'Osoby',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            ),
            if (d.members.isNotEmpty && !showing)
              TextButton.icon(
                onPressed: _busy ? null : () => _members(d),
                icon: const Icon(Icons.person_add_rounded, size: 20),
                label: const Text('Zmień skład'),
              ),
          ],
        ),
      ),
    ];
    if (d.members.isEmpty) {
      // #G6
      return ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          ...head,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Text(
              'Jeszcze nikogo tu nie ma.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: p.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (!showing)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: LipButton.filled(
                label: 'Dodaj osoby',
                icon: Icons.person_add_rounded,
                onPressed: _busy ? null : () => _members(d),
              ),
            ),
        ],
      );
    }
    // #G5: built as it scrolls — a group may have 80 people. The last row ends above the system's bar.
    return ListView.builder(
      padding: EdgeInsets.only(
        bottom: 24 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: head.length + d.members.length,
      itemBuilder: (context, i) {
        if (i < head.length) return head[i];
        final PersonOption person = d.members[i - head.length];
        return PersonRow(
          person: person,
          parts: showing
              ? const []
              : personRowParts(
                  person,
                  meetings: d.list.meetingsOf[person.id] ?? 0,
                  nickname: twinNickname(person, everyone),
                ),
          twin: !showing && d.list.twinIds.contains(person.id),
          onTap: personScreen == null || _busy
              ? null
              : () => unawaited(_push(personScreen(person.id))),
        );
      },
    );
  }
}
