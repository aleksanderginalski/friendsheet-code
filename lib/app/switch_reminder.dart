import 'package:flutter/material.dart';

/// Until the switch (ISSUE-023) the first version is where everything is written and corrected: a change made here stops
/// the next import (D4 = a, ISSUE-010). ISSUE-012, D5: "wszystko" — meetings, notes and now people. Gone with "Wczytaj
/// kopię" in ISSUE-023.
const String switchReminderText =
    'Do przejścia wpisuj i poprawiaj wszystko w starej aplikacji. Zmiana zrobiona tutaj zatrzyma następne '
    'wczytanie kopii.';

/// The reminder as the start screen (ekran-startowy.md S5) and a person's screen (osoba.md R2a) show it: the info icon
/// and the sentence in the muted text.
class SwitchReminder extends StatelessWidget {
  const SwitchReminder({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            Icons.info_rounded,
            size: 18,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            switchReminderText,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
