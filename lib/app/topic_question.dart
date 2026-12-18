import 'dart:async';

import 'package:flutter/material.dart';

import '../topics/topic_list.dart';
import '../topics/topic_rules.dart';
import '../topics/topic_writer.dart';
import 'choice_tile.dart';
import 'lip_button.dart';
import 'polish.dart';
import 'theme.dart';

// The question after a meeting (ISSUE-015; vault 05_DESIGN/nowe-spotkanie.md #13a, D2 = Q-a): the panel "Zapisane!"
// grows into "Omówiliście któryś temat?" with the open topics of the meeting's people. The meeting is saved before the
// question; the panel does not close by itself — it waits for an answer (WCAG 2.2 SC 2.2.1).

/// What the screen "Nowe spotkanie" gives back after "Odhacz omówione": what was discussed, for "Cofnij" on the start
/// screen, and how many tiles were ticked — the copies of a pair are one topic for the author.
class TopicsDiscussed {
  const TopicsDiscussed(this.archived, this.topics);

  final ArchivedTopics archived;
  final int topics;
}

/// "Odhaczono 2 tematy." — the bar on the start screen (ekran-startowy.md, ISSUE-015).
String discussedMessage(int n) => n == 1
    ? 'Odhaczono temat.'
    : 'Odhaczono $n\u00a0${plural(n, 'temat', 'tematy', 'tematów')}.';

/// After "Cofnij" of [discussedMessage].
String reopenedMessage(int n) =>
    n == 1 ? 'Temat wrócił do otwartych.' : 'Tematy wróciły do otwartych.';

/// A person under a heading of the question: the label on the tiles' heading and the full name for the reader.
typedef QuestionPerson = ({String label, String fullName, String firstName});

/// #13a: the sheet over the saved meeting. [summary] is the panel's "3 osoby · 2 aktywności · dziś"; [onLeave] —
/// "Dalej"; [onTick] marks the ticked topics discussed and leaves (it throws when the write failed — the sheet stays and
/// says so).
class TopicQuestion extends StatefulWidget {
  const TopicQuestion({
    super.key,
    required this.groups,
    required this.people,
    required this.summary,
    required this.onLeave,
    required this.onTick,
  });

  final List<QuestionGroup> groups;
  final Map<int, QuestionPerson> people;
  final String summary;
  final VoidCallback onLeave;
  final Future<void> Function(List<QuestionTopic> ticked) onTick;

  @override
  State<TopicQuestion> createState() => _TopicQuestionState();
}

class _TopicQuestionState extends State<TopicQuestion> {
  final Set<QuestionTopic> _ticked = {};
  bool _saving = false;
  String? _error;

  int get _count => [for (final g in widget.groups) ...g.topics].length;

  Future<void> _tick() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // The order of the screen, not of the taps.
      await widget.onTick([
        for (final g in widget.groups)
          for (final t in g.topics)
            if (_ticked.contains(t)) t,
      ]);
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Nie zapisano. Spróbuj jeszcze raz.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ThemeData theme = Theme.of(context);
    final MediaQueryData media = MediaQuery.of(context);
    final int n = _ticked.length;
    return Stack(
      children: [
        // The scrim: the saved meeting under it does not take touches any more.
        Positioned.fill(
          // The scrim of every sheet of the app (Material 3's default for a modal bottom sheet).
          child: ModalBarrier(
            dismissible: false,
            color:
                Theme.of(context).bottomSheetTheme.modalBarrierColor ??
                Colors.black54,
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: media.size.height * 0.85),
            child: Material(
              color: p.background,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _savedStrip(context, p),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            'Omówiliście któryś temat?',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontSize: 21,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Odhaczone znikną z otwartych tematów.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: p.textMuted,
                          ),
                        ),
                        for (final QuestionGroup g in widget.groups)
                          ..._group(context, p, g),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      4,
                      16,
                      12 + media.viewPadding.bottom,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (n > 0)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Odhaczysz $n\u00a0${plural(n, 'temat', 'tematy', 'tematów')}',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: p.textMuted,
                              ),
                            ),
                          ),
                        LipButton.filled(
                          label: 'Odhacz omówione',
                          onPressed: n == 0 || _saving
                              ? null
                              : () => unawaited(_tick()),
                        ),
                        if (_error != null)
                          Semantics(
                            liveRegion: true,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                _error!,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: p.error,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The green strip on top: the panel "Zapisane!" (#13) with "Dalej".
  Widget _savedStrip(BuildContext context, FriendsheetPalette p) {
    final ThemeData theme = Theme.of(context);
    final int count = _count;
    return Container(
      color: p.savedPanel,
      padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              label:
                  'Zapisane. ${widget.summary}. Omówiliście któryś temat? '
                  '$count ${plural(count, 'otwarty temat', 'otwarte tematy', 'otwartych tematów')}.',
              child: ExcludeSemantics(
                child: Row(
                  children: [
                    Icon(
                      Icons.check_circle_rounded,
                      size: 36,
                      color: p.onSavedPanel,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Zapisane!',
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: p.onSavedPanel,
                              fontSize: 21,
                            ),
                          ),
                          Text(
                            widget.summary,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: p.onSavedPanel,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          TextButton(
            onPressed: _saving ? null : widget.onLeave,
            // The overlay of every text button (style.md → Spacing and shapes): 6 % pressed and focused, 4 % under the
            // cursor — Flutter's 10 % took "Dalej" to 4.32 with the splash (przegląd `ui` 2026-12-18, U1).
            style:
                TextButton.styleFrom(
                  foregroundColor: p.onSavedPanel,
                  minimumSize: const Size(48, 48),
                ).copyWith(
                  overlayColor: WidgetStateProperty.resolveWith(
                    (s) =>
                        s.contains(WidgetState.pressed) ||
                            s.contains(WidgetState.focused)
                        ? p.onSavedPanel.withValues(alpha: 0.06)
                        : s.contains(WidgetState.hovered)
                        ? p.onSavedPanel.withValues(alpha: 0.04)
                        : null,
                  ),
                ),
            child: const Text('Dalej'),
          ),
        ],
      ),
    );
  }

  /// One heading — a person, or a pair present whole — and its topics as tiles across the width.
  List<Widget> _group(
    BuildContext context,
    FriendsheetPalette p,
    QuestionGroup g,
  ) {
    final List<QuestionPerson> who = [
      for (final int id in g.personIds)
        widget.people[id] ?? (label: '?', fullName: '?', firstName: '?'),
    ];
    final String heading = who.map((w) => w.label).join(' i\u00a0');
    final String owners = who.map((w) => w.fullName).join(' i ');
    final List<Widget> discs = [
      for (int i = 0; i < g.personIds.length; i++)
        InitialDisc(id: g.personIds[i], text: who[i].firstName),
    ];
    return [
      Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 6),
        child: ExcludeSemantics(
          child: Row(
            children: [
              if (discs.length == 1)
                discs.single
              else
                OverlappingDiscs(discs: discs, ring: p.background),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  heading,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
        ),
      ),
      for (final QuestionTopic t in g.topics)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: ChoiceTile(
            expanded: true,
            selected: _ticked.contains(t),
            label: t.content,
            subtitle: whenPolish(t.label),
            semanticsLabel: [
              t.content,
              owners,
              ?whenPolish(t.label),
            ].join(', '),
            onTap: _saving
                ? null
                : () => setState(() {
                    if (!_ticked.remove(t)) _ticked.add(t);
                  }),
          ),
        ),
    ];
  }
}
