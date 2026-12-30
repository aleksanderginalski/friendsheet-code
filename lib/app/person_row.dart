import 'package:flutter/material.dart';

import '../meetings/search.dart';
import 'choice_tile.dart';
import 'polish.dart';
import 'theme.dart';

/// The line under a person's name on the list of people (lista-osob.md #LO6) — "ksywka: Zmyślka · 34 spotkania ·
/// ostatnio 2026-11-03" — split into its parts; the screen reader hears them with commas. In the showing mode the rows
/// stand without it: row under row the numbers are the ranking the mode hides (ISSUE-020).
List<String> personRowParts(
  PersonOption person, {
  required int meetings,
  String? nickname,
}) => [
  if (nickname != null) 'ksywka: $nickname',
  if (meetings == 0)
    'jeszcze bez spotkań'
  else
    '$meetings\u00a0${plural(meetings, 'spotkanie', 'spotkania', 'spotkań')}',
  if (person.lastSeenDay != null) 'ostatnio ${person.lastSeenDay}',
];

/// The nickname that tells [person] apart from someone in [everyone] with the same first and last name — shown first in
/// the line even where the search did not match it (#LO6); null without such a twin or a nickname.
String? twinNickname(PersonOption person, List<PersonOption> everyone) =>
    person.nicknames.isNotEmpty && hasNameTwin(person, everyone)
    ? person.nicknames.first
    : null;

/// The third line of a twin without a nickname (#LO6).
const String twinLine = 'bez ksywki — jest druga taka osoba';

/// #LO6: a person — the disc, the name, the line of [parts], and for a twin without a nickname a third line. One target,
/// one node for the screen reader. The same row stands on a group (grupa.md #G5, G-a) and in "Połącz w parę" (osoba.md
/// #R15); there a person who cannot be chosen has no [onTap] — no ink, no button, [semanticsLabel] says why.
class PersonRow extends StatelessWidget {
  const PersonRow({
    super.key,
    required this.person,
    required this.parts,
    required this.onTap,
    this.twin = false,
    this.semanticsLabel,
  });

  final PersonOption person;
  final List<String> parts;
  final bool twin;
  final VoidCallback? onTap;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String aside = parts.join(' · ');
    final TextStyle? small = theme.textTheme.bodySmall?.copyWith(
      color: p.textMuted,
      fontWeight: FontWeight.w600,
    );
    final bool large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final VoidCallback? tap = onTap;
    final Widget row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            InitialDisc(id: person.id, text: person.firstName, size: 40),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    person.fullName.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (aside.isNotEmpty)
                    Text(
                      aside,
                      maxLines: large ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: small,
                    ),
                  if (twin)
                    Row(
                      children: [
                        Icon(Icons.info_rounded, size: 16, color: p.textMuted),
                        const SizedBox(width: 4),
                        Expanded(child: Text(twinLine, style: small)),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      button: tap != null,
      // Commas for the reader, as the meeting's row on the list (lista-osob.md #LO6).
      label:
          semanticsLabel ??
          [person.fullName.trim(), ...parts, if (twin) twinLine].join(', '),
      excludeSemantics: true,
      onTap: tap,
      child: tap == null ? row : InkWell(onTap: tap, child: row),
    );
  }
}
