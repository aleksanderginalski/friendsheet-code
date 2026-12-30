import 'dart:async';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../meetings/meeting_rules.dart';
import '../meetings/search.dart';
import '../persons/pair_writer.dart';
import '../persons/person_details.dart';
import '../persons/person_list.dart';
import '../persons/person_rules.dart';
import 'person_row.dart';
import 'person_sheets.dart';
import 'polish.dart';
import 'theme.dart';

/// "Połącz w\u00a0parę" linked [pair]; [other] is the name the bar says ("Połączono w parę: …", osoba.md #R14);
/// [copies] — the topics copied at linking (#R21, ISSUE-015), which "Cofnij" takes too.
class PairLinked {
  const PairLinked(this.pair, this.other, {this.copies = const []});

  final Pair pair;
  final String other;
  final List<Topic> copies;
}

/// osoba.md #R15: "Najczęściej razem" — up to five people without a pair the person meets most (R-i) — and the search
/// among everyone; a tap of a person links at once (no save button, "Cofnij" on the bar). A person already in a pair
/// stands in the results without an action, saying with whom (R-j).
Future<PairLinked?> showPairSheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  required PersonDetails person,
  DateTime Function() clock = DateTime.now,
}) => showModalBottomSheet<PairLinked>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _PairSheet(database: database, person: person, clock: clock),
);

/// What the sheet reads when it opens.
class _PairData {
  const _PairData({
    required this.list,
    required this.candidates,
    required this.partners,
  });

  final PersonListData list;
  final List<PairCandidate> candidates;
  final Map<int, int> partners;
}

class _PairSheet extends StatefulWidget {
  const _PairSheet({
    required this.database,
    required this.person,
    required this.clock,
  });

  final FriendsheetDatabase database;
  final PersonDetails person;
  final DateTime Function() clock;

  @override
  State<_PairSheet> createState() => _PairSheetState();
}

class _PairSheetState extends State<_PairSheet> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _queryFocus = FocusNode(debugLabel: 'szukaj pary');

  /// The field moves from under the suggestions to the top as typing starts — the key keeps it, its focus and the
  /// keyboard.
  final GlobalKey _fieldKey = GlobalKey(debugLabel: 'pole pary');
  _PairData? _data;
  bool _busy = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    final String today = calendarDay(widget.clock());
    final _PairData data = _PairData(
      list: await readPersonList(widget.database, today: today),
      candidates: await pairCandidates(
        widget.database,
        widget.person.id,
        today: today,
      ),
      partners: await readPartners(widget.database),
    );
    if (!mounted) return;
    setState(() => _data = data);
    // Nobody to suggest: the field is what is left (#R15).
    if (data.candidates.isEmpty) _queryFocus.requestFocus();
  }

  @override
  void dispose() {
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  Future<void> _link(PersonOption other) async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final LinkedPair linked;
    try {
      // #R21 (ISSUE-015, D5 = P-a): asked only when one of the two has open topics the other lacks.
      final ({int mine, int theirs}) toCopy = await topicsToCopy(
        widget.database,
        widget.person.id,
        other.id,
      );
      bool copy = false;
      if (toCopy.mine + toCopy.theirs > 0) {
        if (!mounted) return;
        final bool? answer = await _askTopics(other, toCopy);
        if (answer == null) {
          // "Wstecz" or a tap beside: back to the sheet, nothing written.
          if (mounted) setState(() => _busy = false);
          return;
        }
        copy = answer;
      }
      linked = await linkPairWithTopics(
        widget.database,
        widget.person.id,
        other.id,
        copyTopics: copy,
        now: widget.clock(),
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
      Navigator.of(context).pop(
        PairLinked(linked.pair, other.fullName.trim(), copies: linked.copies),
      );
    }
  }

  /// #R21: "Połączyć tematy?" — "Osobno" (false), "Połącz tematy" (true); dismissed — null.
  Future<bool?> _askTopics(
    PersonOption other,
    ({int mine, int theirs}) toCopy,
  ) {
    final String me = widget.person.fullName.trim();
    final String them = other.fullName.trim();
    String has(String who, int n, String whoNot) => n == 1
        ? '$who ma 1\u00a0temat, którego nie ma $whoNot'
        : '$who ma $n\u00a0${plural(n, 'temat', 'tematy', 'tematów')}, których nie ma $whoNot';
    final String first = toCopy.mine > 0
        ? has(me, toCopy.mine, them) +
              (toCopy.theirs > 0 ? ', a\u00a0$them — ${toCopy.theirs}.' : '.')
        : '${has(them, toCopy.theirs, me)}.';
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Połączyć tematy?'),
        content: Text(
          '$first\n\nPo połączeniu oboje będą mieli wszystkie, a\u00a0nowe tematy dostaną razem.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Osobno'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Połącz tematy'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final _PairData? data = _data;
    final String q = _query.text;
    final bool typing = q.trim().isNotEmpty;
    final TextStyle? muted = theme.textTheme.bodyMedium?.copyWith(
      color: p.textMuted,
      fontWeight: FontWeight.w600,
    );
    final Widget field = Padding(
      key: _fieldKey,
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: TextField(
        controller: _query,
        focusNode: _queryFocus,
        readOnly: _busy,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Imię, nazwisko, ksywka',
          hintMaxLines: 2,
          maintainHintSize: false,
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: q.isEmpty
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
    );
    if (data == null) {
      return SheetFrame(
        title: 'Połącz w\u00a0parę',
        about: widget.person.fullName.trim(),
        children: const [SizedBox(height: 48)],
      );
    }
    final Map<int, PersonOption> byId = {
      for (final PersonOption one in data.list.people) one.id: one,
    };
    final List<PersonOption> everyone = data.list.people;
    final List<Widget> rows;
    if (typing) {
      final List<PersonMatch> found = findPeople([
        for (final PersonOption other in everyone)
          if (other.id != widget.person.id) other,
      ], q);
      rows = [
        if (found.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                'Nikt nie pasuje do „${q.trim()}”. Nową osobę dodasz na liście osób.',
                style: muted,
              ),
            ),
          ),
        for (final PersonMatch m in found) _found(m, data, byId, everyone),
      ];
    } else {
      rows = [
        if (data.candidates.isNotEmpty) ...[
          Semantics(
            header: true,
            child: Text(
              'Najczęściej razem',
              style: theme.textTheme.bodySmall?.copyWith(
                color: p.textMuted,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          for (final PairCandidate c in data.candidates)
            if (byId[c.personId] case final PersonOption o)
              PersonRow(
                person: o,
                parts: [
                  if (twinNickname(o, everyone) case final String nick)
                    'ksywka: $nick',
                  '${c.together}\u00a0${plural(c.together, 'spotkanie', 'spotkania', 'spotkań')} razem',
                ],
                twin: data.list.twinIds.contains(o.id),
                onTap: _busy ? null : () => unawaited(_link(o)),
              ),
        ],
      ];
    }
    // The field under "Najczęściej razem"; while typing, the results take their place under it (#R15).
    return SheetFrame(
      title: 'Połącz w\u00a0parę',
      about: widget.person.fullName.trim(),
      failure: _failure,
      top: typing || data.candidates.isEmpty ? field : null,
      save: typing || data.candidates.isEmpty ? null : field,
      children: rows,
    );
  }

  /// A search result: like a row of the list of people, without the third line; someone in a pair without an action.
  Widget _found(
    PersonMatch m,
    _PairData data,
    Map<int, PersonOption> byId,
    List<PersonOption> everyone,
  ) {
    final PersonOption o = m.person;
    final int? partnerId = data.partners[o.id];
    if (partnerId != null) {
      final String partner = byId[partnerId]?.fullName.trim() ?? '';
      return PersonRow(
        person: o,
        parts: ['w\u00a0parze: $partner'],
        onTap: null,
        semanticsLabel: '${o.fullName.trim()}, jest już w\u00a0parze: $partner',
      );
    }
    return PersonRow(
      person: o,
      parts: personRowParts(
        o,
        meetings: data.list.meetingsOf[o.id] ?? 0,
        nickname: m.viaNickname ?? twinNickname(o, everyone),
      ),
      onTap: _busy ? null : () => unawaited(_link(o)),
    );
  }
}
