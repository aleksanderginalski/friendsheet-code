import 'dart:async';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../meetings/meeting_rules.dart';
import '../meetings/search.dart';
import '../persons/pair_writer.dart';
import '../persons/person_details.dart';
import '../persons/person_rules.dart';
import '../persons/person_writer.dart';
import 'activity_icons.dart';
import 'choice_tile.dart';
import 'group_screen.dart';
import 'group_sheets.dart';
import 'pair_sheet.dart';
import 'person_sheets.dart';
import 'polish.dart';
import 'switch_reminder.dart';
import 'theme.dart';
import 'undo_bar.dart';

/// What a person's screen hands back.
sealed class PersonScreenResult {
  const PersonScreenResult();
}

/// The person was deleted (D1 = b): the screen below offers "Cofnij" (lista-osob.md #LO10).
class PersonDeleted extends PersonScreenResult {
  const PersonDeleted(this.snapshot, this.name);

  final PersonSnapshot snapshot;
  final String name;
}

/// The bar after a person was deleted, on the screen [messenger] belongs to.
void showPersonUndoBar(
  ScaffoldMessengerState messenger,
  FriendsheetDatabase database,
  PersonDeleted deleted, {
  VoidCallback? onRestored,
}) => unawaited(
  showRestoreBar(
    messenger,
    message: 'Usunięto osobę „${deleted.name}”.',
    restore: () => restorePerson(database, deleted.snapshot),
    restored: 'Przywrócono osobę.',
    failed:
        'Nie udało się przywrócić osoby. Jest w\u00a0kopii: ⋮ → Odtwórz z\u00a0kopii.',
    onRestored: onRestored,
  ),
);

/// One person (ISSUE-012; vault 05_DESIGN/osoba.md — the element numbers in comments are its #): who they are, the
/// meetings together, the birthday, nicknames, pair and groups (ISSUE-013: linked, unlinked, the groups changed). "Popraw" corrects the name, a
/// birthday or a nickname opens its sheet (person_sheets.dart), ⋮ deletes a person written down nowhere (D1 = b).
class PersonScreen extends StatefulWidget {
  const PersonScreen({
    super.key,
    required this.database,
    required this.personId,
    this.meetingsScreen,
    this.personScreen,
    this.twinsScreen,
    this.groupScreen,
    this.clock = DateTime.now,
  });

  final FriendsheetDatabase database;
  final int personId;

  /// The person's meetings (#R4): the list of meetings with their filter.
  final Widget Function(int personId)? meetingsScreen;

  /// Another person's screen — the pair (#R7), the twin (#R3).
  final Widget Function(int personId)? personScreen;

  /// The list of people with the filter "Bez ksywki" (#R3 with three or more twins).
  final WidgetBuilder? twinsScreen;

  /// A group's screen (#R8); it may hand back [GroupDeleted].
  final Widget Function(int groupId)? groupScreen;

  final DateTime Function() clock;

  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen> {
  late Future<PersonDetails?> _details = _read();
  PersonDetails? _known;
  bool _busy = false;

  String get _today => calendarDay(widget.clock());

  Future<PersonDetails?> _read() async {
    final PersonDetails? d = await readPerson(
      widget.database,
      widget.personId,
      today: _today,
    );
    if (d == null) {
      // Gone meanwhile (osoba.md → States, błąd): back.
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
    } else if (result is GroupDeleted) {
      showGroupUndoBar(messenger, widget.database, result, onRestored: _reload);
    }
  }

  /// A sheet's result: "Zapisano …" or the bar with "Cofnij".
  Future<void> _sheet(Future<PersonSheetResult?> sheet) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final PersonSheetResult? result = await sheet;
    if (!mounted || result == null) return;
    _reload();
    switch (result) {
      case PersonSheetSaved(:final String message):
        unawaited(showInfoBar(messenger, message));
      case NicknameDeleted(:final NicknameSnapshot snapshot):
        unawaited(
          showRestoreBar(
            messenger,
            message: 'Usunięto ksywkę.',
            restore: () => restoreNickname(widget.database, snapshot),
            restored: 'Przywrócono ksywkę.',
            failed:
                'Nie udało się przywrócić ksywki. Jest w\u00a0kopii: ⋮ → Odtwórz z\u00a0kopii.',
            onRestored: _reload,
          ),
        );
      case BirthdayDeleted(:final BirthdaySnapshot snapshot):
        unawaited(
          showRestoreBar(
            messenger,
            message: 'Usunięto urodziny.',
            restore: () => restoreBirthday(widget.database, snapshot),
            restored: 'Przywrócono urodziny.',
            failed:
                'Nie udało się przywrócić urodzin. Jest w\u00a0kopii: ⋮ → Odtwórz z\u00a0kopii.',
            onRestored: _reload,
          ),
        );
    }
  }

  /// ⋮ → "Usuń osobę" (D1 = b): only a person written down nowhere; anyone else — a dialog saying where they are.
  Future<void> _delete(PersonDetails d) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final PersonLinks links = await readPersonLinks(widget.database, d.id);
    if (!mounted) return;
    if (!links.none) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Tej osoby nie da się usunąć'),
          content: Text(
            'Jest ${whereWritten(links)}. Usunąć można tylko osobę, której nigdzie nie ma.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    final String also = [
      if (d.nicknames.isNotEmpty)
        d.nicknames.length == 1 ? 'ksywką' : 'ksywkami',
      if (d.hasBirthday) 'urodzinami',
    ].join(' i ');
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usunąć osobę?'),
        content: Text(
          '${d.fullName} zniknie z dziennika${also.isEmpty ? '' : ' razem z $also'}.',
        ),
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
    if (sure != true || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      final PersonSnapshot taken = await deletePerson(widget.database, d.id);
      if (mounted) Navigator.of(context).pop(PersonDeleted(taken, d.fullName));
    } on Object {
      if (!mounted) return;
      setState(() => _busy = false);
      unawaited(
        showInfoBar(messenger, 'Nie usunięto osoby. Spróbuj jeszcze raz.'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PersonDetails?>(
      future: _details,
      builder: (context, snapshot) {
        final PersonDetails? d = snapshot.data ?? _known;
        return Scaffold(
          // #R1: back, "Popraw", ⋮ → "Usuń osobę".
          appBar: AppBar(
            actions: d == null
                ? null
                : [
                    TextButton.icon(
                      onPressed: _busy
                          ? null
                          : () => unawaited(
                              _sheet(
                                showRenameSheet(
                                  context,
                                  database: widget.database,
                                  person: d,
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
                              Text('Usuń osobę'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
          ),
          body: snapshot.hasError
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Nie udało się odczytać osoby.',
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

  Widget _body(BuildContext context, PersonDetails d) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final TextStyle? muted = theme.textTheme.bodySmall?.copyWith(
      color: p.textMuted,
      fontWeight: FontWeight.w600,
    );
    final TextStyle? strong = theme.textTheme.bodyLarge?.copyWith(
      fontWeight: FontWeight.w700,
      color: p.text,
    );
    final int meetings = d.meetingCount;
    final String? seen = d.lastSeenDay;
    final Widget Function(int)? meetingsScreen = widget.meetingsScreen;
    final Widget Function(int)? personScreen = widget.personScreen;
    final Widget Function(int)? groupScreen = widget.groupScreen;
    return SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          // #R2
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: InitialDisc(id: d.id, text: d.firstName, size: 56),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      d.fullName.trim(),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: p.text,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // #R2a
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: SwitchReminder(),
          ),
          // #R3
          if (d.twins.isNotEmpty) _twinPanel(context, d),
          // #R4
          _InfoRow(
            icon: Icons.event_rounded,
            semanticsLabel: meetings == 0
                ? 'Jeszcze bez spotkań.'
                : [
                    '${_count(meetings)} razem, od ${d.firstDay!.substring(0, 4)}',
                    if (seen != null) 'ostatnio $seen',
                  ].join(', '),
            tapHint: 'pokazać spotkania',
            onTap: meetings == 0 || meetingsScreen == null || _busy
                ? null
                : () => unawaited(_push(meetingsScreen(d.id))),
            lines: meetings == 0
                ? [
                    Text(
                      'Jeszcze bez spotkań.',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: p.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ]
                : [
                    Text(
                      '${_count(meetings)} · od ${d.firstDay!.substring(0, 4)}',
                      style: strong,
                    ),
                    if (seen != null)
                      Text(
                        'ostatnio $seen · ${distanceInTime(seen, _today)}',
                        style: muted,
                      ),
                  ],
          ),
          // #R5
          _InfoRow(
            icon: Icons.cake_rounded,
            semanticsLabel: d.hasBirthday
                ? 'Urodziny: ${birthdayText(d.birthMonth!, d.birthDay!)}, ${untilText(daysUntilBirthday(d.birthMonth!, d.birthDay!, _today))}'
                : 'Urodziny: nie wpisane',
            tapHint: d.hasBirthday ? 'zmienić' : 'dodać',
            onTap: _busy
                ? null
                : () => unawaited(
                    _sheet(
                      showBirthdaySheet(
                        context,
                        database: widget.database,
                        person: d,
                      ),
                    ),
                  ),
            accent: !d.hasBirthday,
            trailing: d.hasBirthday
                ? null
                : Text(
                    'Dodaj',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                      fontSize: 15,
                    ),
                  ),
            lines: [
              Text('Urodziny', style: muted),
              if (d.hasBirthday)
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: birthdayText(d.birthMonth!, d.birthDay!),
                        style: strong,
                      ),
                      TextSpan(
                        text:
                            ' · ${untilText(daysUntilBirthday(d.birthMonth!, d.birthDay!, _today))}',
                        style: muted,
                      ),
                    ],
                  ),
                )
              else
                Text(
                  'nie wpisane',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: p.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          // #R6 (D3 = K2)
          _section(context, 'Ksywki'),
          if (d.nicknames.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(
                'Bez ksywki.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: p.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else
            for (int i = 0; i < d.nicknames.length; i++)
              _NicknameRow(
                nickname: d.nicknames[i],
                first: i == 0 && d.nicknames.length > 1,
                onTap: _busy
                    ? null
                    : () => unawaited(
                        _sheet(
                          showNicknameSheet(
                            context,
                            database: widget.database,
                            person: d,
                            position: i,
                          ),
                        ),
                      ),
              ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _busy ? null : () => unawaited(_addNickname(d)),
                icon: const Icon(Icons.add_rounded, size: 20),
                label: const Text('Dopisz ksywkę'),
              ),
            ),
          ),
          // #R7 (R-h): always, with its action.
          _section(context, 'Para'),
          if (d.partner case final partner?) ...[
            _InfoRow(
              leading: InitialDisc(id: partner.id, text: partner.firstName),
              semanticsLabel: 'Para: ${partner.fullName.trim()}',
              tapHint: 'pokazać osobę',
              onTap: personScreen == null || _busy
                  ? null
                  : () => unawaited(_push(personScreen(partner.id))),
              lines: [
                Text(
                  partner.fullName.trim(),
                  style: theme.textTheme.bodyLarge?.copyWith(color: p.text),
                ),
              ],
            ),
            _action(
              icon: Icons.link_off_rounded,
              label: 'Rozłącz parę',
              onPressed: () => unawaited(_unlink(d, partner)),
            ),
          ] else ...[
            _quietLine(context, 'Bez pary.'),
            _action(
              icon: Icons.link_rounded,
              label: 'Połącz w\u00a0parę',
              onPressed: () => unawaited(_link(d)),
            ),
          ],
          // #R8 (R-h): always; a row opens the group.
          _section(context, 'Grupy'),
          if (d.groups.isEmpty)
            _quietLine(context, 'W\u00a0żadnej grupie.')
          else
            for (final PersonGroup g in d.groups)
              _InfoRow(
                leading: GroupDisc(id: g.id, icon: g.icon),
                semanticsLabel: '${g.name.trim()}, ${membersText(g.members)}',
                tapHint: 'pokazać grupę',
                onTap: groupScreen == null || _busy
                    ? null
                    : () => unawaited(_push(groupScreen(g.id))),
                lines: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: g.name.trim()),
                        TextSpan(
                          text: ' · ${membersText(g.members)}',
                          style: muted,
                        ),
                      ],
                    ),
                    style: theme.textTheme.bodyLarge?.copyWith(color: p.text),
                  ),
                ],
              ),
          _action(
            icon: Icons.group_add_rounded,
            label: 'Zmień grupy',
            onPressed: () => unawaited(
              _groupsSheet(
                showPersonGroupsSheet(
                  context,
                  database: widget.database,
                  person: d,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// "Bez pary.", "W żadnej grupie." (#R7, #R8) — as "Bez ksywki." of #R6.
  Widget _quietLine(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: FriendsheetPalette.of(context).textMuted,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  /// A text button under a section — "Połącz w parę", "Rozłącz parę", "Zmień grupy".
  Widget _action({
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: _busy ? null : onPressed,
        icon: Icon(icon, size: 20),
        label: Text(label),
      ),
    ),
  );

  /// "Połącz w parę" (#R15): a tap of a person links; the bar offers "Cofnij" (#R14).
  Future<void> _link(PersonDetails d) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final PairLinked? linked = await showPairSheet(
      context,
      database: widget.database,
      person: d,
      clock: widget.clock,
    );
    if (!mounted || linked == null) return;
    _reload();
    unawaited(
      showRestoreBar(
        messenger,
        message: 'Połączono w\u00a0parę: ${linked.other}.',
        restore: () => undoLinkPair(widget.database, linked.pair),
        restored: 'Cofnięto połączenie.',
        failed:
            'Nie udało się cofnąć połączenia. Parę rozłączysz przyciskiem „Rozłącz parę”.',
        onRestored: _reload,
      ),
    );
  }

  /// "Rozłącz parę" (#R13): the window, then the bar with "Cofnij" (#R14). Both people and their meetings stay.
  Future<void> _unlink(PersonDetails d, PersonOption partner) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final int? pairId = d.pairId;
    if (pairId == null) return;
    final bool sure = await askSure(
      context,
      'Rozłączyć parę?',
      '${d.fullName.trim()} i ${partner.fullName.trim()} nie będą już parą. Obie osoby i ich spotkania zostają.',
      action: 'Rozłącz',
    );
    if (!sure || !mounted || _busy) return;
    setState(() => _busy = true);
    final PairSnapshot taken;
    try {
      taken = await unlinkPair(widget.database, pairId);
    } on Object {
      if (!mounted) return;
      setState(() => _busy = false);
      unawaited(showInfoBar(messenger, 'Nie rozłączono. Spróbuj jeszcze raz.'));
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _reload();
    unawaited(
      showRestoreBar(
        messenger,
        message: 'Rozłączono parę.',
        restore: () => restorePair(widget.database, taken),
        restored: 'Przywrócono parę.',
        failed:
            'Nie udało się przywrócić pary. Jest w kopii: ⋮ → Odtwórz z kopii.',
        onRestored: _reload,
      ),
    );
  }

  /// "Zapisz grupy" (#R16): the bar with "Cofnij" (#R14).
  Future<void> _groupsSheet(Future<GroupSheetResult?> sheet) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final GroupSheetResult? result = await sheet;
    if (!mounted || result is! MembersSaved) return;
    _reload();
    showMembersUndoBar(
      messenger,
      widget.database,
      result.snapshot,
      ofPerson: true,
      onRestored: _reload,
    );
  }

  Future<void> _addNickname(PersonDetails d) =>
      _sheet(showNicknameSheet(context, database: widget.database, person: d));

  /// #R3: a twin without a nickname — the panel asks for one.
  Widget _twinPanel(BuildContext context, PersonDetails d) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final int n = d.twins.length;
    final Widget Function(int)? personScreen = widget.personScreen;
    final WidgetBuilder? twinsScreen = widget.twinsScreen;
    // "Są jeszcze 2 osoby", but "Jest jeszcze 5 osób" (przegląd `ui` 2026-12-17).
    final String text = n == 1
        ? 'Jest druga osoba „${d.fullName.trim()}”, też bez ksywki. Na kafelkach „Nowego spotkania” obie wyglądają tak samo.'
        : '${plural(n, 'Jest', 'Są', 'Jest')} jeszcze $n\u00a0${plural(n, 'osoba', 'osoby', 'osób')} „${d.fullName.trim()}”, '
              'też bez ksywki. Na kafelkach „Nowego spotkania” wszystkie wyglądają tak samo.';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: DecoratedBox(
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
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: p.text,
                      ),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(left: 18, top: 6, bottom: 10),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    TextButton(
                      style: panelButton(context),
                      onPressed: _busy
                          ? null
                          : () => unawaited(_addNickname(d)),
                      child: const Text('Dopisz ksywkę'),
                    ),
                    if (n == 1 && personScreen != null)
                      TextButton(
                        style: panelButton(context),
                        onPressed: _busy
                            ? null
                            : () => unawaited(
                                _push(personScreen(d.twins.single.id)),
                              ),
                        child: const Text('Pokaż drugą'),
                      )
                    else if (n > 1 && twinsScreen != null)
                      TextButton(
                        style: panelButton(context),
                        onPressed: _busy
                            ? null
                            : () => unawaited(_push(twinsScreen(context))),
                        child: const Text('Pokaż wszystkie'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    ),
  );
}

/// A text button standing on a panel (#R3, lista-osob.md #LO3): on the background's face, radius 14. The panel is the
/// surface; under the accent's 6 % overlay of press and focus the green label had 4.26 there — on the background it has
/// the 4.56 of every text button (przegląd `ui` 2026-12-17). The face itself on the panel is decoration (1.07 · 1.14).
ButtonStyle panelButton(BuildContext context) => TextButton.styleFrom(
  backgroundColor: FriendsheetPalette.of(context).background,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
);

/// The ink of a row whose label is the action green (#R5 without a date, lista-osob.md #LO8): the overlay of a text
/// button — accent 6 % pressed and focused, 4 % under the cursor — instead of the rows' text 6 %, which left the green
/// 4.45 (with the splash 4.02) in the light mode (przegląd `ui` 2026-12-17).
({Color highlight, Color splash, Color focus, Color hover}) accentInk(
  BuildContext context,
) {
  final Color a = Theme.of(context).colorScheme.primary;
  return (
    highlight: a.withValues(alpha: 0.06),
    splash: a.withValues(alpha: 0.06),
    focus: a.withValues(alpha: 0.06),
    hover: a.withValues(alpha: 0.04),
  );
}

String _count(int meetings) =>
    '$meetings ${plural(meetings, 'spotkanie', 'spotkania', 'spotkań')}';

/// Where a person is written down, for the dialog of D1 = b: "w 34 spotkaniach, w parze i w 2 grupach".
String whereWritten(PersonLinks links) {
  final List<String> parts = [
    if (links.meetings > 0)
      links.meetings == 1 ? 'w spotkaniu' : 'w ${links.meetings} spotkaniach',
    if (links.pair) 'w parze',
    if (links.groups > 0)
      links.groups == 1 ? 'w grupie' : 'w ${links.groups} grupach',
    if (links.topics > 0)
      links.topics == 1
          ? 'w temacie do rozmowy'
          : 'w ${links.topics} tematach do rozmowy',
    if (links.photos > 0)
      links.photos == 1 ? 'na zdjęciu' : 'na ${links.photos} zdjęciach',
  ];
  if (parts.length < 2) return parts.join();
  return '${parts.take(parts.length - 1).join(', ')} i ${parts.last}';
}

/// #R4, #R5, #R7: a row with an icon or a disc, lines of text and — when it leads somewhere — ›. One target, one node
/// for the screen reader.
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.lines,
    required this.semanticsLabel,
    required this.onTap,
    this.icon,
    this.leading,
    this.trailing,
    this.tapHint,
    this.accent = false,
  });

  /// The row's label is the action green (#R5 without a date): the ink of a text button ([accentInk]).
  final bool accent;

  final IconData? icon;
  final Widget? leading;
  final List<Widget> lines;
  final Widget? trailing;
  final String semanticsLabel;
  final String? tapHint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final VoidCallback? tap = onTap;
    final ink = accent ? accentInk(context) : null;
    return Semantics(
      button: tap != null,
      label: semanticsLabel,
      onTapHint: tap == null ? null : tapHint,
      excludeSemantics: true,
      onTap: tap,
      child: InkWell(
        onTap: tap,
        highlightColor: ink?.highlight,
        splashColor: ink?.splash,
        focusColor: ink?.focus,
        hoverColor: ink?.hover,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  child: Center(
                    child: leading ?? Icon(icon, color: p.textMuted, size: 24),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: lines,
                  ),
                ),
                ?trailing,
                if (tap != null && trailing == null)
                  Icon(Icons.chevron_right_rounded, color: p.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// #R6 (K2): a nickname as a row — a tap corrects it; the first, with others after it, says it is the one on the tiles.
class _NicknameRow extends StatelessWidget {
  const _NicknameRow({
    required this.nickname,
    required this.first,
    required this.onTap,
  });

  final String nickname;
  final bool first;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return Semantics(
      button: true,
      label: first ? '$nickname, pierwsza, na kafelkach' : nickname,
      onTapHint: 'poprawić',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                // The aside goes under the nickname when the line is too short for both (200 % at 360 dp — qa).
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(
                        nickname,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: p.text,
                        ),
                      ),
                      if (first)
                        Text(
                          'pierwsza · na kafelkach',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: p.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.edit_rounded, size: 18, color: p.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
