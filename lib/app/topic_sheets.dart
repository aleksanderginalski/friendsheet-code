import 'dart:async';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../meetings/meeting_rules.dart';
import '../meetings/search.dart';
import '../persons/pair_writer.dart';
import '../persons/person_details.dart';
import '../persons/person_rules.dart' show monthsFull, monthsShort;
import '../topics/topic_list.dart';
import '../topics/topic_rules.dart';
import '../topics/topic_writer.dart';
import 'choice_tile.dart';
import 'lip_button.dart';
import 'note_sheet.dart' show DragToClose, SheetHandle;
import 'person_sheets.dart';
import 'polish.dart';
import 'theme.dart';

// The sheets of topics on a person's screen (ISSUE-015; vault 05_DESIGN/osoba.md #R18, #R19a, #R22): a topic added and
// corrected — with "kiedy wrócić" as month and year tiles (D4 = K-a) —, discussed, opened again and deleted; and the
// unlinking of a pair with its couple-era topics (D5 = U-a). The topic's sheet asks before typed text is dropped (T-e,
// like the note's #P15), so it closes through its own handle, never Flutter's drag (which pops past PopScope).

/// What a topic's sheet did.
sealed class TopicSheetResult {
  const TopicSheetResult();
}

/// Written: the screen shows [message] ("Zapisano temat.").
class TopicSaved extends TopicSheetResult {
  const TopicSaved(this.message);

  final String message;
}

/// Ticked as discussed (#R18 "Omówione"): the screen offers "Cofnij".
class TopicDiscussed extends TopicSheetResult {
  const TopicDiscussed(this.archived);

  final ArchivedTopics archived;
}

/// Opened again (#R19a): the screen offers "Cofnij".
class TopicReopened extends TopicSheetResult {
  const TopicReopened(this.reopened);

  final ReopenedTopics reopened;
}

/// Deleted: the screen offers "Cofnij".
class TopicDeleted extends TopicSheetResult {
  const TopicDeleted(this.deleted);

  final DeletedTopics deleted;
}

/// #R18: "Nowy temat", or — with [topic] — "Popraw temat" with "Omówione" and "Usuń temat". [partner] — the person's
/// pair, whom a new topic and a correction of a shared one concern too.
Future<TopicSheetResult?> showTopicSheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  required PersonDetails person,
  PersonOption? partner,
  TopicItem? topic,
  DateTime Function() clock = DateTime.now,
}) => showModalBottomSheet<TopicSheetResult>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  // Typed text is asked about before it goes (T-e): Flutter's drag would pop past PopScope (bottom_sheet.dart, 3.41.1).
  enableDrag: false,
  builder: (_) => _TopicSheet(
    database: database,
    person: person,
    partner: partner,
    topic: topic,
    clock: clock,
  ),
);

/// #R19a: a discussed topic — "Przywróć do otwartych" and "Usuń temat"; its text is not corrected (as the first version).
Future<TopicSheetResult?> showDiscussedTopicSheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  required PersonDetails person,
  required TopicItem topic,
  DateTime Function() clock = DateTime.now,
}) => showModalBottomSheet<TopicSheetResult>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _DiscussedSheet(
    database: database,
    person: person,
    topic: topic,
    clock: clock,
  ),
);

/// The window before a topic goes (#R13): "„…” zniknie. Osoba zostaje." — with a copy at the pair, "u obojga z pary".
Future<bool> askDeleteTopic(BuildContext context, TopicItem topic) {
  final String text = topic.content.trim();
  final String shown = text.runes.length > 60
      ? '${String.fromCharCodes(text.runes.take(60))}…'
      : text;
  return askSure(
    context,
    'Usunąć temat?',
    topic.shared
        ? '„$shown” zniknie u obojga z pary. Osoby zostają.'
        : '„$shown” zniknie. Osoba zostaje.',
  );
}

class _TopicSheet extends StatefulWidget {
  const _TopicSheet({
    required this.database,
    required this.person,
    required this.partner,
    required this.topic,
    required this.clock,
  });

  final FriendsheetDatabase database;
  final PersonDetails person;
  final PersonOption? partner;
  final TopicItem? topic;
  final DateTime Function() clock;

  @override
  State<_TopicSheet> createState() => _TopicSheetState();
}

class _TopicSheetState extends State<_TopicSheet> {
  late final TextEditingController _text = TextEditingController(
    text: widget.topic?.content ?? '',
  );
  late final When? _stored = parseWhen(widget.topic?.label);
  late int? _month = _stored?.month;
  late int? _year = _stored?.year;

  /// "Bez daty" or a new month and year: the label is what the tiles say. Untouched, the stored label stays as it is —
  /// one outside the first version's format too.
  bool _whenTouched = false;
  bool _whenOpen = false;
  bool _busy = false;
  bool _done = false;
  String? _failure;

  bool get _editing => widget.topic != null;

  String? get _label {
    if (!_whenTouched) return widget.topic?.label;
    final int? m = _month, y = _year;
    return m == null || y == null ? null : whenLabel((month: m, year: y));
  }

  bool get _whenComplete => (_month == null) == (_year == null);

  bool get _textChanged {
    final TopicItem? t = widget.topic;
    if (t == null) return _text.text.trim().isNotEmpty;
    return _text.text != t.content && _text.text.trim() != t.content;
  }

  bool get _changed => _textChanged || _label != widget.topic?.label;

  bool get _canSave =>
      _text.text.trim().isNotEmpty && _whenComplete && (!_editing || _changed);

  /// Something typed or picked that is not saved: closing asks first (T-e).
  bool get _dirty =>
      _editing ? _changed : _text.text.trim().isNotEmpty || _label != null;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<TopicSheetResult> Function() write,
    String failed,
  ) async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final TopicSheetResult result;
    try {
      result = await write();
    } on Object {
      // The text stays in the field — never lost to a failed write.
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = failed;
        });
      }
      return;
    }
    if (!mounted) return;
    _done = true;
    Navigator.of(context).pop(result);
  }

  Future<void> _save() => _run(() async {
    final TopicItem? t = widget.topic;
    if (t == null) {
      await addTopic(
        widget.database,
        widget.person.id,
        _text.text,
        label: _label,
        now: widget.clock(),
      );
    } else {
      await updateTopic(widget.database, t.id, _text.text, label: _label);
    }
    return const TopicSaved('Zapisano temat.');
  }, 'Nie zapisano. Spróbuj jeszcze raz.');

  Future<void> _discussed() => _run(
    () async => TopicDiscussed(
      await archiveTopics(widget.database, [
        widget.topic!.id,
      ], now: widget.clock()),
    ),
    'Nie zapisano. Spróbuj jeszcze raz.',
  );

  Future<void> _delete() async {
    final bool sure = await askDeleteTopic(context, widget.topic!);
    if (!sure || !mounted || _busy) return;
    await _run(
      () async =>
          TopicDeleted(await deleteTopic(widget.database, widget.topic!.id)),
      'Nie usunięto. Spróbuj jeszcze raz.',
    );
  }

  Future<void> _confirmDiscard() async {
    final bool? drop = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_editing ? 'Odrzucić zmiany?' : 'Odrzucić temat?'),
        content: const Text('To, co wpisane, nie zostanie zapisane.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Pisz dalej'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Odrzuć'),
          ),
        ],
      ),
    );
    if (drop == true && mounted) {
      _done = true;
      Navigator.of(context).pop();
    }
  }

  void _pickMonth(int m) => setState(() {
    _whenTouched = true;
    _month = m;
    _year ??= nearestYear(m, widget.clock());
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final PersonOption? partner = widget.partner;
    final TopicItem? topic = widget.topic;
    final String title = _editing ? 'Popraw temat' : 'Nowy temat';
    final String? when = whenPolish(_label);
    // A topic shared with the pair, or a new one of a person in a pair, concerns both (ADR-004).
    final String? pairLine = partner == null
        ? null
        : !_editing
        ? 'Temat dostanie też para: ${partner.fullName.trim()}.'
        : topic!.shared
        ? 'Zmiana dotyczy też pary: ${partner.fullName.trim()}.'
        : null;
    return PopScope<Object?>(
      canPop: _done || !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmDiscard());
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DragToClose(
            onClose: () => Navigator.of(context).maybePop(),
            child: const SheetHandle(),
          ),
          Flexible(
            child: SheetFrame(
              title: title,
              about: [
                widget.person.fullName.trim(),
                if (topic?.shared ?? false) 'wspólny z parą',
              ].join(' · '),
              failure: _failure,
              save: LipButton.filled(
                label: 'Zapisz temat',
                onPressed: _canSave && !_busy ? () => unawaited(_save()) : null,
              ),
              children: [
                const SizedBox(height: 6),
                TextField(
                  controller: _text,
                  autofocus: true,
                  readOnly: _busy,
                  minLines: 1,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(
                    labelText: 'O\u00a0czym porozmawiać?',
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) {
                    if (_canSave && !_busy) unawaited(_save());
                  },
                ),
                const SizedBox(height: 8),
                _whenRow(context, p, when),
                if (_whenOpen) _whenTiles(context, p),
                if (pairLine != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            Icons.link_rounded,
                            size: 18,
                            color: p.textMuted,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            pairLine,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: p.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_editing)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: _busy
                              ? null
                              : () => unawaited(_discussed()),
                          icon: const Icon(
                            Icons.check_circle_rounded,
                            size: 20,
                          ),
                          label: const Text('Omówione'),
                        ),
                        TextButton.icon(
                          onPressed: _busy ? null : () => unawaited(_delete()),
                          icon: const Icon(Icons.delete_rounded, size: 20),
                          label: const Text('Usuń temat'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// "Kiedy wrócić · można pominąć" / "Kiedy wrócić: w lipcu 2027" with ⌄ — opens the tiles.
  Widget _whenRow(BuildContext context, FriendsheetPalette p, String? when) {
    final ThemeData theme = Theme.of(context);
    final String text = when == null
        ? 'Kiedy wrócić · można pominąć'
        : 'Kiedy wrócić: $when';
    return Semantics(
      button: true,
      expanded: _whenOpen,
      label: text,
      excludeSemantics: true,
      onTap: _busy ? null : () => setState(() => _whenOpen = !_whenOpen),
      child: InkWell(
        onTap: _busy ? null : () => setState(() => _whenOpen = !_whenOpen),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  text,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: p.textMuted,
                  ),
                ),
              ),
              Icon(
                _whenOpen
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                color: theme.colorScheme.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// K-a: 12 months and the years — this one and the next three, and the stored one when it is outside them.
  Widget _whenTiles(BuildContext context, FriendsheetPalette p) {
    final ThemeData theme = Theme.of(context);
    final int now = widget.clock().year;
    final List<int> years = [
      if (_stored != null && _stored.year < now) _stored.year,
      for (int y = now; y <= now + 3; y++) y,
      if (_stored != null && _stored.year > now + 3) _stored.year,
    ];
    // Six columns, fewer as the text grows — as the birthday's sheet (osoba.md #R11).
    final double scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final int columns = scale <= 1.3
        ? 6
        : scale <= 1.7
        ? 4
        : 3;
    Widget grid(int columns, List<Widget> tiles) => LayoutBuilder(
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
    final TextStyle? label = theme.textTheme.titleSmall?.copyWith(
      color: p.textMuted,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text('Miesiąc', style: label)),
        const SizedBox(height: 6),
        grid(columns, [
          for (int m = 1; m <= 12; m++)
            ChoiceTile(
              compact: true,
              label: monthsShort[m - 1],
              semanticsLabel: monthsFull[m - 1],
              selected: m == _month,
              onTap: _busy ? null : () => _pickMonth(m),
            ),
        ]),
        const SizedBox(height: 12),
        Semantics(header: true, child: Text('Rok', style: label)),
        const SizedBox(height: 6),
        grid(columns <= 3 ? 2 : 4, [
          for (final int y in years)
            ChoiceTile(
              compact: true,
              label: '$y',
              selected: y == _year,
              onTap: _busy
                  ? null
                  : () => setState(() {
                      _whenTouched = true;
                      _year = y;
                    }),
            ),
        ]),
        if (!_whenComplete)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Semantics(
              liveRegion: true,
              child: Text(
                'Wybierz też miesiąc.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: p.text,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        // A label outside the first version's format (no tile shows it) can be cleared too (przegląd `ui`, U2).
        if (_month != null || _year != null || _label != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _whenTouched = true;
                      _month = null;
                      _year = null;
                    }),
              icon: const Icon(Icons.event_busy_rounded, size: 20),
              label: const Text('Bez daty'),
            ),
          ),
      ],
    );
  }
}

class _DiscussedSheet extends StatefulWidget {
  const _DiscussedSheet({
    required this.database,
    required this.person,
    required this.topic,
    required this.clock,
  });

  final FriendsheetDatabase database;
  final PersonDetails person;
  final TopicItem topic;
  final DateTime Function() clock;

  @override
  State<_DiscussedSheet> createState() => _DiscussedSheetState();
}

class _DiscussedSheetState extends State<_DiscussedSheet> {
  bool _busy = false;
  String? _failure;

  Future<void> _run(
    Future<TopicSheetResult> Function() write,
    String failed,
  ) async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final TopicSheetResult result;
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
    final bool sure = await askDeleteTopic(context, widget.topic);
    if (!sure || !mounted || _busy) return;
    await _run(
      () async =>
          TopicDeleted(await deleteTopic(widget.database, widget.topic.id)),
      'Nie usunięto. Spróbuj jeszcze raz.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final TopicItem t = widget.topic;
    final String day = calendarDay(t.archivedAt!.toLocal());
    final String today = calendarDay(widget.clock());
    return SheetFrame(
      title: 'Omówiony temat',
      about: widget.person.fullName.trim(),
      failure: _failure,
      children: [
        Text(
          t.content.trim(),
          style: theme.textTheme.bodyLarge?.copyWith(
            color: p.text,
            fontSize: 17,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          [
            ?whenPolish(t.label),
            'omówione $day · ${distanceInTime(day, today)}',
          ].join(' · '),
          style: theme.textTheme.bodyMedium?.copyWith(color: p.textMuted),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy
                ? null
                : () => unawaited(
                    _run(
                      () async => TopicReopened(
                        await reopenTopic(widget.database, t.id),
                      ),
                      'Nie zapisano. Spróbuj jeszcze raz.',
                    ),
                  ),
            icon: const Icon(Icons.undo_rounded, size: 20),
            label: const Text('Przywróć do otwartych'),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy ? null : () => unawaited(_delete()),
            icon: const Icon(Icons.delete_rounded, size: 20),
            label: const Text('Usuń temat'),
          ),
        ),
      ],
    );
  }
}

/// #R22 (D5 = U-a): unlinking a pair with open topics of the couple era — for each, who keeps it (this person · both ·
/// the partner · neither; both by default). The sentence about the copies made at linking when there are any. ✕ or
/// "wstecz" — the pair stays, nothing changes. The unlinking and its topics in one transaction; the snapshot for
/// "Cofnij".
Future<PairSnapshot?> showUnlinkSheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  required PersonDetails person,
  required PersonOption partner,
  required int pairId,
  required List<Topic> topics,
  required int copies,
  required String personLabel,
  required String partnerLabel,
}) => showModalBottomSheet<PairSnapshot>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _UnlinkSheet(
    database: database,
    person: person,
    partner: partner,
    pairId: pairId,
    topics: topics,
    copies: copies,
    personLabel: personLabel,
    partnerLabel: partnerLabel,
  ),
);

/// The second sentence of the unlinking window (#R13) and of #R22, when unlinking takes copies made at linking.
String linkCopiesSentence(int n) =>
    'Tematy sprzed połączenia wrócą do swoich osób, a ich kopie ($n) znikną.';

class _UnlinkSheet extends StatefulWidget {
  const _UnlinkSheet({
    required this.database,
    required this.person,
    required this.partner,
    required this.pairId,
    required this.topics,
    required this.copies,
    required this.personLabel,
    required this.partnerLabel,
  });

  final FriendsheetDatabase database;
  final PersonDetails person;
  final PersonOption partner;
  final int pairId;
  final List<Topic> topics;
  final int copies;
  final String personLabel;
  final String partnerLabel;

  @override
  State<_UnlinkSheet> createState() => _UnlinkSheetState();
}

class _UnlinkSheetState extends State<_UnlinkSheet> {
  late final Map<int, TopicShare> _shares = {
    for (final Topic t in widget.topics) t.id: TopicShare.both,
  };
  bool _busy = false;
  String? _failure;

  Future<void> _unlink() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final PairSnapshot taken;
    try {
      taken = await unlinkPair(
        widget.database,
        widget.pairId,
        personId: widget.person.id,
        shares: Map.of(_shares),
      );
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = 'Nie rozłączono. Spróbuj jeszcze raz.';
        });
      }
      return;
    }
    if (mounted) Navigator.of(context).pop(taken);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final List<(TopicShare, String)> options = [
      (TopicShare.mine, widget.personLabel),
      (TopicShare.both, 'Oboje'),
      (TopicShare.theirs, widget.partnerLabel),
      (TopicShare.delete, 'Usuń'),
    ];
    final bool narrow = MediaQuery.textScalerOf(context).scale(14) / 14 > 1.7;
    return SheetFrame(
      title: 'Rozłączyć parę?',
      about:
          '${widget.person.fullName.trim()} i ${widget.partner.fullName.trim()} nie będą już parą. '
          'Obie osoby i ich spotkania zostają.',
      failure: _failure,
      save: LipButton.filled(
        label: 'Rozłącz parę',
        onPressed: _busy ? null : () => unawaited(_unlink()),
      ),
      children: [
        Semantics(
          header: true,
          child: Text(
            'Tematy z czasu pary — komu zostają?',
            style: theme.textTheme.titleSmall?.copyWith(color: p.text),
          ),
        ),
        const SizedBox(height: 6),
        for (final Topic t in widget.topics) ...[
          Divider(height: 16, color: p.divider),
          Text(
            t.content.trim(),
            style: theme.textTheme.bodyLarge?.copyWith(
              color: p.text,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (whenPolish(t.contextLabel) case final String whenText)
            Text(
              whenText,
              style: theme.textTheme.bodySmall?.copyWith(color: p.textMuted),
            ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, box) {
              const double gap = 6;
              final double cell = narrow
                  ? box.maxWidth
                  : (box.maxWidth - gap) / 2;
              return Wrap(
                spacing: gap,
                runSpacing: 4,
                children: [
                  for (final (TopicShare share, String label) in options)
                    SizedBox(
                      width: cell,
                      child: ChoiceTile(
                        label: label,
                        selected: _shares[t.id] == share,
                        // A full name, when both have one first name, in two lines (przegląd `ui`, U4).
                        maxLines: 2,
                        semanticsLabel:
                            'Komu zostaje: ${t.content.trim()}, $label',
                        onTap: _busy
                            ? null
                            : () => setState(() => _shares[t.id] = share),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
        if (widget.copies > 0) ...[
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_rounded, size: 18, color: p.textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  linkCopiesSentence(widget.copies),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: p.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
