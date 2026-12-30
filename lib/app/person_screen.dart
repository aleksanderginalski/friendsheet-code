import 'dart:async';

import 'package:flutter/material.dart';

import '../avatar/avatar_look.dart';
import '../avatar/avatar_store.dart';
import '../data/database.dart';
import '../meetings/meeting_rules.dart';
import '../meetings/search.dart';
import '../persons/pair_writer.dart';
import '../persons/person_details.dart';
import '../persons/person_rules.dart';
import '../persons/person_writer.dart';
import '../topics/topic_list.dart';
import '../topics/topic_rules.dart';
import '../topics/topic_writer.dart';
import 'activity_icons.dart';
import 'avatar_screen.dart';
import 'avatar_view.dart';
import 'choice_tile.dart';
import 'group_screen.dart';
import 'group_sheets.dart';
import 'pair_sheet.dart';
import 'person_photos.dart';
import 'person_sheets.dart';
import 'photo_section.dart';
import 'polish.dart';
import 'show_mode.dart';
import 'story_link.dart';
import 'switch_reminder.dart';
import 'theme.dart';
import 'topic_question.dart' show discussedMessage, reopenedMessage;
import 'topic_sheets.dart';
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
/// meetings together, the birthday, the topics to talk about (ISSUE-015), nicknames, pair and groups (ISSUE-013:
/// linked, unlinked, the groups changed). "Popraw" corrects the name, a birthday, a topic or a nickname opens its sheet
/// (person_sheets.dart, topic_sheets.dart), ⋮ deletes a person written down nowhere (D1 = b).
class PersonScreen extends StatefulWidget {
  const PersonScreen({
    super.key,
    required this.database,
    required this.personId,
    this.meetingsScreen,
    this.personScreen,
    this.twinsScreen,
    this.groupScreen,
    this.storyScreen,
    this.photos,
    this.meetingScreen,
    this.clock = DateTime.now,
  });

  /// The person's photos (#R20, ISSUE-017); without it the screen has none (tests of other parts).
  final PhotoServices? photos;

  /// A meeting's screen — "Pokaż spotkanie" under a photo of the person's meetings (#R20, Z-b).
  final Widget Function(int meetingId)? meetingScreen;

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

  /// The shared story of the people given (#R4a, #R7; ISSUE-019).
  final Widget Function(List<int> people)? storyScreen;

  final DateTime Function() clock;

  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen> {
  late Future<PersonDetails?> _details = _read();
  PersonDetails? _known;
  bool _busy = false;

  /// #R17, #R19 (ISSUE-015): the person's topics, read with the details.
  PersonTopics? _topics;

  /// "Omówione · N" opened (#R17) — shut on every entry to the screen.
  bool _discussedOpen = false;

  String get _today => calendarDay(widget.clock());

  Future<PersonDetails?> _read() async {
    final PersonDetails? d = await readPerson(
      widget.database,
      widget.personId,
      today: _today,
    );
    _topics = d == null
        ? null
        : await readPersonTopics(widget.database, widget.personId);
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

  /// A topic's sheet's result (#R14, ISSUE-015): "Zapisano temat." or the bar with "Cofnij".
  Future<void> _topicSheet(Future<TopicSheetResult?> sheet) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final TopicSheetResult? result = await sheet;
    if (!mounted || result == null) return;
    _reload();
    const String failed =
        'Nie udało się przywrócić tematu. Jest w\u00a0kopii: ⋮ → Odtwórz z\u00a0kopii.';
    switch (result) {
      case TopicSaved(:final String message):
        unawaited(showInfoBar(messenger, message));
      case TopicDiscussed(:final ArchivedTopics archived):
        unawaited(
          showRestoreBar(
            messenger,
            message: discussedMessage(1),
            restore: () => undoArchive(widget.database, archived),
            restored: reopenedMessage(1),
            failed: failed,
            onRestored: _reload,
          ),
        );
      case TopicReopened(:final ReopenedTopics reopened):
        unawaited(
          showRestoreBar(
            messenger,
            message: 'Temat wrócił do otwartych.',
            restore: () => undoReopen(widget.database, reopened),
            restored: 'Temat jest znowu omówiony.',
            failed: failed,
            onRestored: _reload,
          ),
        );
      case TopicDeleted(:final DeletedTopics deleted):
        unawaited(
          showRestoreBar(
            messenger,
            message: 'Usunięto temat.',
            restore: () => restoreTopics(widget.database, deleted),
            restored: 'Przywrócono temat.',
            failed: failed,
            onRestored: _reload,
          ),
        );
    }
  }

  /// #R2b, ⋮ → "Zrób awatar" / "Zmień awatar" (ISSUE-033): the creator, then "Zapisano awatar." or the bar with "Cofnij".
  Future<void> _avatar(PersonDetails d) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState navigator = Navigator.of(context);
    final AvatarLook? stored;
    try {
      stored = await readAvatar(widget.database, d.id);
    } on Object {
      unawaited(showInfoBar(messenger, 'Nie udało się odczytać awatara.'));
      return;
    }
    if (!mounted) return;
    final Object? result = await navigator.push<Object?>(
      MaterialPageRoute(
        builder: (_) => AvatarScreen(
          database: widget.database,
          personId: d.id,
          fullName: d.fullName,
          stored: stored,
        ),
      ),
    );
    _reload();
    if (result is AvatarSaved) {
      unawaited(showInfoBar(messenger, 'Zapisano awatar.'));
    } else if (result is AvatarDeleted) {
      unawaited(
        showRestoreBar(
          messenger,
          message: 'Usunięto awatar.',
          restore: () => restoreAvatarRow(widget.database, result.row),
          restored: 'Przywrócono awatar.',
          failed:
              'Nie udało się przywrócić awatara. Jest w\u00a0kopii: ⋮ → Odtwórz z\u00a0kopii.',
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
    final List<String> also = [
      if (d.nicknames.isNotEmpty)
        d.nicknames.length == 1 ? 'ksywką' : 'ksywkami',
      if (d.hasBirthday) 'urodzinami',
      if (AvatarBook.of(context).containsKey(d.id)) 'awatarem',
    ];
    final String together = also.length < 2
        ? also.join()
        : '${also.take(also.length - 1).join(', ')} i\u00a0${also.last}';
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usunąć osobę?'),
        content: Text(
          '${d.fullName} zniknie z dziennika${together.isEmpty ? '' : ' razem z\u00a0$together'}.',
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
        final bool showing = Showing.of(context);
        return Scaffold(
          // #R1: back, "Popraw", ⋮ → "Usuń osobę".
          appBar: AppBar(
            actions: d == null || showing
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
                      onSelected: (item) =>
                          unawaited(item == 0 ? _avatar(d) : _delete(d)),
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 0,
                          child: Row(
                            children: [
                              const Icon(Icons.face_rounded),
                              const SizedBox(width: 12),
                              Text(
                                AvatarBook.of(context).containsKey(d.id)
                                    ? 'Zmień awatar'
                                    : 'Zrób awatar',
                              ),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: 1,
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

  /// #R2b (awatar.md #V1): the disc opens the avatar's creator; the badge says so — a plus without an avatar, a pencil
  /// with one. Shown to others it is only a picture.
  Widget _face(BuildContext context, PersonDetails d, bool showing) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final Widget disc = InitialDisc(id: d.id, text: d.firstName, size: 56);
    if (showing) return ExcludeSemantics(child: disc);
    final bool has = AvatarBook.of(context).containsKey(d.id);
    return Semantics(
      // Its own button, not joined with the name beside it.
      container: true,
      button: true,
      enabled: !_busy,
      label: has ? 'Awatar' : 'Bez awatara',
      onTapHint: has ? 'zmienić' : 'zrobić',
      excludeSemantics: true,
      onTap: _busy ? null : () => unawaited(_avatar(d)),
      child: InkResponse(
        onTap: _busy ? null : () => unawaited(_avatar(d)),
        radius: 34,
        child: SizedBox(
          width: 60,
          height: 60,
          child: Stack(
            children: [
              disc,
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: p.primary,
                    shape: BoxShape.circle,
                    border: Border.all(color: p.background, width: 2),
                  ),
                  child: Icon(
                    has ? Icons.edit_rounded : Icons.add_rounded,
                    size: has ? 13 : 16,
                    color: p.onPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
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
    // Shown to others (ISSUE-020): who they are and what is together with them — no topics, no nicknames, nothing to
    // change, no section that is empty.
    final bool showing = Showing.of(context);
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
                _face(context, d, showing),
                SizedBox(width: showing ? 14 : 10),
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
          if (!showing)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: SwitchReminder(),
            ),
          // #R3
          if (d.twins.isNotEmpty && !showing) _twinPanel(context, d),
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
                        'ostatnio $seen ·\u00a0${distanceInTime(seen, _today)}',
                        style: muted,
                      ),
                  ],
          ),
          // #R4a (ISSUE-019)
          if (widget.storyScreen case final story? when meetings > 0)
            StoryLink(
              onTap: _busy ? null : () => unawaited(_push(story([d.id]))),
            ),
          // #R20 (ISSUE-017, D2 = Z-b): under "Spotkania razem", over the birthday — the person's photos and the photos
          // of their meetings.
          if (widget.photos case final PhotoServices photos)
            PersonPhotoSection(
              services: photos,
              personId: d.id,
              fullName: d.fullName,
              enabled: !_busy,
              meetingScreen: widget.meetingScreen,
            ),
          // #R5
          if (d.hasBirthday || !showing)
            _InfoRow(
              icon: Icons.cake_rounded,
              semanticsLabel: d.hasBirthday
                  ? 'Urodziny: ${birthdayText(d.birthMonth!, d.birthDay!)}, ${untilText(daysUntilBirthday(d.birthMonth!, d.birthDay!, _today))}'
                  : 'Urodziny: nie wpisane',
              tapHint: d.hasBirthday ? 'zmienić' : 'dodać',
              onTap: _busy || showing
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
                              ' ·\u00a0${untilText(daysUntilBirthday(d.birthMonth!, d.birthDay!, _today))}',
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
          // #R17 (ISSUE-015, D3 = T-1): open topics, "Dopisz temat", "Omówione · N" (#R19).
          if (!showing) ...[
            ..._topicSection(context, d),
            // #R6 (D3 = K2)
            _section(context, 'Ksywki'),
            if (d.nicknames.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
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
          ],
          // #R7 (R-h): always, with its action.
          if (d.partner != null || !showing) _section(context, 'Para'),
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
            if (widget.storyScreen case final story?)
              _action(
                icon: Icons.auto_stories_rounded,
                label: StoryLink.title,
                onPressed: () => unawaited(_push(story([d.id, partner.id]))),
              ),
            if (!showing)
              _action(
                icon: Icons.link_off_rounded,
                label: 'Rozłącz parę',
                onPressed: () => unawaited(_unlink(d, partner)),
              ),
          ] else if (!showing) ...[
            _quietLine(context, 'Bez pary.'),
            _action(
              icon: Icons.link_rounded,
              label: 'Połącz w\u00a0parę',
              onPressed: () => unawaited(_link(d)),
            ),
          ],
          // #R8 (R-h): always; a row opens the group.
          if (d.groups.isNotEmpty || !showing) _section(context, 'Grupy'),
          if (d.groups.isEmpty)
            if (showing)
              const SizedBox.shrink()
            else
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
                          text: ' ·\u00a0${membersText(g.members)}',
                          style: muted,
                        ),
                      ],
                    ),
                    style: theme.textTheme.bodyLarge?.copyWith(color: p.text),
                  ),
                ],
              ),
          if (!showing)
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
        restore: () =>
            undoLinkPair(widget.database, linked.pair, copies: linked.copies),
        restored: 'Cofnięto połączenie.',
        failed:
            'Nie udało się cofnąć połączenia. Parę rozłączysz przyciskiem „Rozłącz parę”.',
        onRestored: _reload,
      ),
    );
  }

  /// "Rozłącz parę" (#R13): the window, then the bar with "Cofnij" (#R14). Both people and their meetings stay. With open
  /// topics of the couple era — the sheet #R22 instead of the window (ISSUE-015, D5 = U-a, T-g); the copies made at
  /// linking go by themselves, and the window says so.
  Future<void> _unlink(PersonDetails d, PersonOption partner) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final int? pairId = d.pairId;
    if (pairId == null) return;
    final List<Topic> era;
    final int copies;
    try {
      era = await coupleEraTopics(widget.database, pairId, d.id);
      copies = await linkCopiesOf(widget.database, pairId);
    } on Object {
      if (mounted) {
        unawaited(
          showInfoBar(messenger, 'Nie rozłączono. Spróbuj jeszcze raz.'),
        );
      }
      return;
    }
    if (!mounted) return;
    PairSnapshot? taken;
    if (era.isNotEmpty) {
      // The labels of the tiles: first names; the same first name twice — the full names.
      final bool same = d.firstName.trim() == partner.firstName.trim();
      taken = await showUnlinkSheet(
        context,
        database: widget.database,
        person: d,
        partner: partner,
        pairId: pairId,
        topics: era,
        copies: copies,
        personLabel: same ? d.fullName.trim() : d.firstName.trim(),
        partnerLabel: same ? partner.fullName.trim() : partner.firstName.trim(),
      );
      if (taken == null || !mounted) return;
    } else {
      final bool sure = await askSure(
        context,
        'Rozłączyć parę?',
        [
          '${d.fullName.trim()} i ${partner.fullName.trim()} nie będą już parą. Obie osoby i ich spotkania zostają.',
          if (copies > 0) linkCopiesSentence(copies),
        ].join('\n\n'),
        action: 'Rozłącz',
      );
      if (!sure || !mounted || _busy) return;
    }
    setState(() => _busy = true);
    try {
      taken ??= await unlinkPair(widget.database, pairId, personId: d.id);
    } on Object {
      if (!mounted) return;
      setState(() => _busy = false);
      unawaited(showInfoBar(messenger, 'Nie rozłączono. Spróbuj jeszcze raz.'));
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _reload();
    final PairSnapshot back = taken;
    unawaited(
      showRestoreBar(
        messenger,
        message: 'Rozłączono parę.',
        restore: () => restorePair(widget.database, back),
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

  /// #R17 and #R19 (ISSUE-015): the open topics newest first, "+ Dopisz temat", and — when there are any — "Omówione · N"
  /// opening the discussed ones in place.
  List<Widget> _topicSection(BuildContext context, PersonDetails d) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final PersonTopics? topics = _topics;
    final List<TopicItem> open = topics?.open ?? const [];
    final List<TopicItem> discussed = topics?.discussed ?? const [];
    final PersonOption? partner = d.partner;
    return [
      _section(context, 'Tematy do rozmowy'),
      if (open.isEmpty)
        _quietLine(
          context,
          discussed.isEmpty ? 'Bez tematów.' : 'Bez otwartych tematów.',
        )
      else
        for (final TopicItem t in open)
          _TopicRow(
            topic: t,
            onTap: _busy
                ? null
                : () => unawaited(
                    _topicSheet(
                      showTopicSheet(
                        context,
                        database: widget.database,
                        person: d,
                        partner: partner,
                        topic: t,
                        clock: widget.clock,
                      ),
                    ),
                  ),
          ),
      _action(
        icon: Icons.add_rounded,
        label: 'Dopisz temat',
        onPressed: () => unawaited(
          _topicSheet(
            showTopicSheet(
              context,
              database: widget.database,
              person: d,
              partner: partner,
              clock: widget.clock,
            ),
          ),
        ),
      ),
      if (discussed.isNotEmpty) ...[
        Semantics(
          button: true,
          expanded: _discussedOpen,
          label: 'Omówione, ${discussed.length}',
          excludeSemantics: true,
          onTap: () => setState(() => _discussedOpen = !_discussedOpen),
          child: InkWell(
            onTap: () => setState(() => _discussedOpen = !_discussedOpen),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Omówione · ${discussed.length}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: p.textMuted,
                        ),
                      ),
                    ),
                    Icon(
                      _discussedOpen
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      color: theme.colorScheme.primary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_discussedOpen)
          for (final TopicItem t in discussed)
            _TopicRow(
              topic: t,
              discussedDay: calendarDay(t.archivedAt!.toLocal()),
              onTap: _busy
                  ? null
                  : () => unawaited(
                      _topicSheet(
                        showDiscussedTopicSheet(
                          context,
                          database: widget.database,
                          person: d,
                          topic: t,
                          clock: widget.clock,
                        ),
                      ),
                    ),
            ),
      ],
    ];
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

/// #R17, #R19 (ISSUE-015): a topic as a row — its text, under it "kiedy" in Polish and "wspólny z parą" (open) or the day
/// of discussing (discussed); ✎ on an open one (a tap corrects or ticks it), › on a discussed one.
class _TopicRow extends StatelessWidget {
  const _TopicRow({
    required this.topic,
    required this.onTap,
    this.discussedDay,
  });

  final TopicItem topic;
  final VoidCallback? onTap;

  /// The day it was discussed — a row of #R19.
  final String? discussedDay;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String? when = whenPolish(topic.label);
    final bool open = discussedDay == null;
    final List<String> aside = [
      ?when,
      if (open && topic.shared) 'wspólny z\u00a0parą',
      if (!open) 'omówione $discussedDay',
    ];
    final TextStyle? muted = theme.textTheme.bodySmall?.copyWith(
      color: p.textMuted,
      fontWeight: FontWeight.w600,
    );
    return Semantics(
      button: true,
      label: [topic.content.trim(), ...aside].join(', '),
      onTapHint: open ? 'poprawić albo odhaczyć' : 'przywrócić albo usunąć',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        topic.content.trim(),
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: p.text,
                        ),
                      ),
                      if (aside.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text.rich(
                            TextSpan(
                              children: [
                                if (when != null)
                                  TextSpan(
                                    text:
                                        '$when${aside.length > 1 ? ' · ' : ''}',
                                  ),
                                if (open && topic.shared) ...[
                                  WidgetSpan(
                                    alignment: PlaceholderAlignment.middle,
                                    child: Padding(
                                      padding: const EdgeInsets.only(right: 2),
                                      child: Icon(
                                        Icons.link_rounded,
                                        size: 14,
                                        color: p.textMuted,
                                      ),
                                    ),
                                  ),
                                  const TextSpan(text: 'wspólny z\u00a0parą'),
                                ],
                                if (!open)
                                  TextSpan(text: 'omówione $discussedDay'),
                              ],
                            ),
                            style: muted,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    open ? Icons.edit_rounded : Icons.chevron_right_rounded,
                    size: open ? 18 : 24,
                    color: p.textMuted,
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
