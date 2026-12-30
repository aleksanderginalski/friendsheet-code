import 'dart:async';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../meetings/meeting_rules.dart';
import '../meetings/search.dart';
import '../meetings/suggestions.dart';
import '../persons/person_details.dart';
import '../persons/person_rules.dart';
import '../persons/person_writer.dart';
import 'choice_tile.dart';
import 'lip_button.dart';
import 'sheet_title.dart';
import 'theme.dart';

// The sheets of a person's screen (ISSUE-012; vault 05_DESIGN/osoba.md #R10–#R13): a nickname, the birthday, the first
// and last name. Like the note's sheet they come from below with a title and "Zamknij"; unlike it they close without
// asking (R-d — a few letters or two taps inside), so Flutter's own drag handle closes them.

/// What a sheet of a person's screen did.
sealed class PersonSheetResult {
  const PersonSheetResult();
}

/// Written: the screen shows [message] ("Zapisano ksywkę.").
class PersonSheetSaved extends PersonSheetResult {
  const PersonSheetSaved(this.message);

  final String message;
}

/// A nickname was deleted: the screen offers "Cofnij".
class NicknameDeleted extends PersonSheetResult {
  const NicknameDeleted(this.snapshot);

  final NicknameSnapshot snapshot;
}

/// The birthday was deleted: the screen offers "Cofnij".
class BirthdayDeleted extends PersonSheetResult {
  const BirthdayDeleted(this.snapshot);

  final BirthdaySnapshot snapshot;
}

Future<PersonSheetResult?> _show(BuildContext context, Widget sheet) =>
    showModalBottomSheet<PersonSheetResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => sheet,
    );

/// #R10: "Dopisz ksywkę", or — with [position] — "Popraw ksywkę" with "Ustaw jako pierwszą" (not for the first) and
/// "Usuń ksywkę".
Future<PersonSheetResult?> showNicknameSheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  required PersonDetails person,
  int? position,
}) => _show(
  context,
  _NicknameSheet(database: database, person: person, position: position),
);

/// #R11: the birthday — a month and a day as tiles, "Usuń datę" when one is set.
Future<PersonSheetResult?> showBirthdaySheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  required PersonDetails person,
}) => _show(context, _BirthdaySheet(database: database, person: person));

/// #R12: the first and last name; a name that makes a new twin asks for a nickname (R-c).
Future<PersonSheetResult?> showRenameSheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  required PersonDetails person,
  DateTime Function() clock = DateTime.now,
}) => _show(
  context,
  _RenameSheet(database: database, person: person, clock: clock),
);

/// The frame of the sheets of a person and a group (ISSUE-012, ISSUE-013): the title with "Zamknij", what it is about,
/// [top] standing still, the content scrolling inside, and the save button with the error under it — kept above the
/// keyboard.
class SheetFrame extends StatelessWidget {
  const SheetFrame({
    super.key,
    required this.title,
    required this.children,
    this.about,
    this.top,
    this.save,
    this.failure,
    this.scroll,
  });

  final String title;
  final String? about;

  /// What stays put above the scrolling content — the field of "Skład grupy" (grupa.md #G9) and "Połącz w parę" (#R15).
  final Widget? top;
  final List<Widget> children;

  /// The button at the bottom; a sheet that writes on a tap of a row (#R15) has none.
  final Widget? save;
  final String? failure;

  /// The scrolling content's controller — the tiles of "Skład grupy" scroll to a person just added.
  final ScrollController? scroll;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: title,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetTitle(title),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (about case final String about)
                          Text(
                            about,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: p.textMuted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        const SizedBox(height: 10),
                        ?top,
                        Flexible(
                          child: SingleChildScrollView(
                            controller: scroll,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: children,
                            ),
                          ),
                        ),
                        if (save case final Widget save) ...[
                          const SizedBox(height: 12),
                          save,
                        ],
                        if (failure != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                failure!,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.error,
                                ),
                              ),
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

/// The question before a deletion (R-f, P-i): "Zostaw" · "Usuń" — or [action] ("Rozłącz", osoba.md #R13).
Future<bool> askSure(
  BuildContext context,
  String title,
  String text, {
  String action = 'Usuń',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Zostaw'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    ) ==
    true;

class _NicknameSheet extends StatefulWidget {
  const _NicknameSheet({
    required this.database,
    required this.person,
    required this.position,
  });

  final FriendsheetDatabase database;
  final PersonDetails person;
  final int? position;

  @override
  State<_NicknameSheet> createState() => _NicknameSheetState();
}

class _NicknameSheetState extends State<_NicknameSheet> {
  late final String? _stored = widget.position == null
      ? null
      : widget.person.nicknames[widget.position!];
  late final TextEditingController _text = TextEditingController(
    text: _stored ?? '',
  );
  bool _busy = false;
  String? _failure;

  bool get _editing => _stored != null;

  /// Another of the person's nicknames, as typed (case and Polish letters aside).
  bool get _repeats => nicknameTaken([
    for (int i = 0; i < widget.person.nicknames.length; i++)
      if (i != widget.position) widget.person.nicknames[i],
  ], _text.text);

  bool get _canSave {
    final String t = _text.text.trim();
    if (t.isEmpty || _repeats) return false;
    return !_editing || (_text.text != _stored && t != _stored);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<PersonSheetResult> Function() write,
    String failed,
  ) async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final PersonSheetResult result;
    try {
      result = await write();
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = failed;
        });
      }
      return;
    }
    if (mounted) Navigator.of(context).pop(result);
  }

  Future<void> _save() => _run(() async {
    final int? position = widget.position;
    if (position == null) {
      await addNickname(widget.database, widget.person.id, _text.text);
    } else {
      await updateNickname(
        widget.database,
        widget.person.id,
        position,
        _text.text,
      );
    }
    return const PersonSheetSaved('Zapisano ksywkę.');
  }, 'Nie zapisano. Spróbuj jeszcze raz.');

  Future<void> _first() => _run(() async {
    await moveNicknameFirst(
      widget.database,
      widget.person.id,
      widget.position!,
    );
    return const PersonSheetSaved('Ksywka jest teraz pierwsza.');
  }, 'Nie zapisano. Spróbuj jeszcze raz.');

  Future<void> _delete() async {
    final PersonDetails person = widget.person;
    final bool last = person.nicknames.length == 1 && person.sameNameCount > 0;
    final bool sure = await askSure(
      context,
      'Usunąć ksywkę „${_stored!.trim()}”?',
      last
          ? 'Bez niej „${person.fullName}” będzie wyglądać tak samo jak druga osoba o tym imieniu.'
          : 'Osoba zostaje.',
    );
    if (!sure || !mounted || _busy) return;
    await _run(
      () async => NicknameDeleted(
        await deleteNickname(widget.database, person.id, widget.position!),
      ),
      'Nie usunięto. Spróbuj jeszcze raz.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final int? position = widget.position;
    return SheetFrame(
      title: _editing ? 'Popraw ksywkę' : 'Dopisz ksywkę',
      about: widget.person.fullName,
      failure: _failure,
      save: LipButton.filled(
        label: 'Zapisz ksywkę',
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
          decoration: InputDecoration(
            labelText: 'Ksywka',
            errorText: _repeats ? 'Ta ksywka już jest.' : null,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (_canSave && !_busy) unawaited(_save());
          },
        ),
        if (_editing)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(
              spacing: 8,
              children: [
                if (position != null && position > 0)
                  TextButton.icon(
                    onPressed: _busy ? null : () => unawaited(_first()),
                    icon: const Icon(
                      Icons.vertical_align_top_rounded,
                      size: 20,
                    ),
                    label: const Text('Ustaw jako pierwszą'),
                  ),
                TextButton.icon(
                  onPressed: _busy ? null : () => unawaited(_delete()),
                  icon: const Icon(Icons.delete_rounded, size: 20),
                  label: const Text('Usuń ksywkę'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _BirthdaySheet extends StatefulWidget {
  const _BirthdaySheet({required this.database, required this.person});

  final FriendsheetDatabase database;
  final PersonDetails person;

  @override
  State<_BirthdaySheet> createState() => _BirthdaySheetState();
}

class _BirthdaySheetState extends State<_BirthdaySheet> {
  late int? _month = widget.person.birthMonth;
  late int? _day = widget.person.birthDay;

  /// The day that went with a month too short for it (R-e): said, never moved quietly.
  int? _lost;
  bool _busy = false;
  String? _failure;

  bool get _canSave =>
      _month != null &&
      _day != null &&
      (_month != widget.person.birthMonth || _day != widget.person.birthDay);

  void _pickMonth(int month) => setState(() {
    _month = month;
    final int? day = _day;
    if (day != null && day > birthdayDaysIn(month)) {
      _lost = day;
      _day = null;
    }
  });

  Future<void> _run(
    Future<PersonSheetResult> Function() write,
    String failed,
  ) async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final PersonSheetResult result;
    try {
      result = await write();
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = failed;
        });
      }
      return;
    }
    if (mounted) Navigator.of(context).pop(result);
  }

  Future<void> _delete() async {
    final PersonDetails person = widget.person;
    final bool sure = await askSure(
      context,
      'Usunąć urodziny?',
      'Data ${birthdayText(person.birthMonth!, person.birthDay!)} zniknie. Osoba zostaje.',
    );
    if (!sure || !mounted || _busy) return;
    await _run(
      () async =>
          BirthdayDeleted(await deleteBirthday(widget.database, person.id)),
      'Nie usunięto. Spróbuj jeszcze raz.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    // Six columns (≈ 51 dp at 360 dp), fewer as the text grows, so "paź ✓" never gets cut (osoba.md → States).
    final double scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final int columns = scale <= 1.3
        ? 6
        : scale <= 1.7
        ? 4
        : 3;
    final int? month = _month;
    final int days = month == null ? 31 : birthdayDaysIn(month);
    final TextStyle? label = theme.textTheme.titleSmall?.copyWith(
      color: p.textMuted,
    );
    Widget grid(List<Widget> tiles) => LayoutBuilder(
      builder: (context, box) {
        const double gap = 4;
        final double cell = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: 4,
          children: [
            for (final Widget t in tiles) SizedBox(width: cell, child: t),
          ],
        );
      },
    );
    return SheetFrame(
      title: 'Urodziny',
      about: widget.person.fullName,
      failure: _failure,
      save: LipButton.filled(
        label: 'Zapisz urodziny',
        onPressed: _canSave && !_busy
            ? () => unawaited(
                _run(() async {
                  await setBirthday(
                    widget.database,
                    widget.person.id,
                    _month!,
                    _day!,
                  );
                  return const PersonSheetSaved('Zapisano urodziny.');
                }, 'Nie zapisano. Spróbuj jeszcze raz.'),
              )
            : null,
      ),
      children: [
        Semantics(header: true, child: Text('Miesiąc', style: label)),
        const SizedBox(height: 6),
        grid([
          for (int m = 1; m <= 12; m++)
            ChoiceTile(
              compact: true,
              label: monthsShort[m - 1],
              semanticsLabel: monthsFull[m - 1],
              selected: m == month,
              onTap: _busy ? null : () => _pickMonth(m),
            ),
        ]),
        const SizedBox(height: 12),
        Semantics(header: true, child: Text('Dzień', style: label)),
        const SizedBox(height: 6),
        grid([
          for (int d = 1; d <= days; d++)
            ChoiceTile(
              compact: true,
              label: '$d',
              selected: d == _day,
              onTap: _busy
                  ? null
                  : () => setState(() {
                      _day = d;
                      _lost = null;
                    }),
            ),
        ]),
        if (_lost != null && _day == null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Semantics(
              liveRegion: true,
              child: Text(
                'Ten miesiąc nie ma $_lost. dnia — wybierz dzień.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: p.text,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        if (widget.person.hasBirthday)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : () => unawaited(_delete()),
              icon: const Icon(Icons.delete_rounded, size: 20),
              label: const Text('Usuń datę'),
            ),
          ),
      ],
    );
  }
}

class _RenameSheet extends StatefulWidget {
  const _RenameSheet({
    required this.database,
    required this.person,
    required this.clock,
  });

  final FriendsheetDatabase database;
  final PersonDetails person;
  final DateTime Function() clock;

  @override
  State<_RenameSheet> createState() => _RenameSheetState();
}

class _RenameSheetState extends State<_RenameSheet> {
  late final TextEditingController _first = TextEditingController(
    text: widget.person.firstName,
  );
  late final TextEditingController _last = TextEditingController(
    text: widget.person.lastName ?? '',
  );
  final TextEditingController _nick = TextEditingController();

  /// Everyone else, for the twin rule — read when the sheet opens.
  List<PersonOption> _others = const [];
  bool _busy = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    unawaited(_readOthers());
  }

  Future<void> _readOthers() async {
    final List<PersonOption> people = await readPeople(
      widget.database,
      today: calendarDay(widget.clock()),
    );
    if (!mounted) return;
    setState(() {
      _others = [
        for (final PersonOption p in people)
          if (p.id != widget.person.id) p,
      ];
    });
  }

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _nick.dispose();
    super.dispose();
  }

  /// The other person this name would twin with — only a new name, and only while this person has no nickname (R-c).
  PersonOption? get _twin {
    final PersonDetails person = widget.person;
    if (person.nicknames.isNotEmpty) return null;
    if (personNameKey(_first.text, _last.text) ==
        personNameKey(person.firstName, person.lastName)) {
      return null;
    }
    return personNamed(_others, _first.text, _last.text);
  }

  /// What would be written — a field left as stored stays to the letter (renamePerson) — differs from the stored.
  bool get _changed {
    final PersonDetails person = widget.person;
    final String first = untouchedName(_first.text, person.firstName)
        ? person.firstName
        : _first.text.trim();
    final String typedLast = _last.text.trim();
    final String? last = untouchedName(_last.text, person.lastName)
        ? person.lastName
        : (typedLast.isEmpty ? null : typedLast);
    return first != person.firstName || last != person.lastName;
  }

  bool get _canSave =>
      _first.text.trim().isNotEmpty &&
      _changed &&
      (_twin == null || _nick.text.trim().isNotEmpty);

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await renamePerson(
        widget.database,
        widget.person.id,
        firstName: _first.text,
        lastName: _last.text,
        nickname: _twin == null ? null : _nick.text,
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
      Navigator.of(context).pop(const PersonSheetSaved('Zapisano zmiany.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final PersonOption? twin = _twin;
    return SheetFrame(
      title: 'Popraw osobę',
      about: widget.person.fullName,
      failure: _failure,
      save: LipButton.filled(
        label: 'Zapisz zmiany',
        onPressed: _canSave && !_busy ? () => unawaited(_save()) : null,
      ),
      children: [
        const SizedBox(height: 6),
        TextField(
          controller: _first,
          autofocus: true,
          readOnly: _busy,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: 'Imię'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _last,
          readOnly: _busy,
          textCapitalization: TextCapitalization.words,
          textInputAction: twin == null
              ? TextInputAction.done
              : TextInputAction.next,
          decoration: const InputDecoration(
            labelText: 'Nazwisko · można zostawić puste',
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (_canSave && !_busy) unawaited(_save());
          },
        ),
        if (twin != null) ...[
          const SizedBox(height: 12),
          Text(
            'Taka osoba już jest: ${twin.fullName} (${personHint(twin)}).',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: p.text,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _nick,
            readOnly: _busy,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Ksywka — żeby ich odróżnić',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (_canSave && !_busy) unawaited(_save());
            },
          ),
        ],
      ],
    );
  }
}
