import 'package:flutter/material.dart';

/// The warning container of "Stan danych" (#8) and "Konfiguracja kopii" (#5, #9): colour, an icon and words — never
/// the colour alone (vault 05_DESIGN). With [prefixed], the first sentence follows a bold "Uwaga:"; every further
/// sentence stands on its own line, capitalised. Moved out of `data_state_screen.dart` in ISSUE-006.
class WarningBox extends StatelessWidget {
  const WarningBox(this.sentences, {super.key, this.prefixed = true});

  final List<String> sentences;
  final bool prefixed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final TextStyle? style = Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(color: colors.onErrorContainer);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: colors.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (int i = 0; i < sentences.length; i++)
                  Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          if (i == 0 && prefixed)
                            const TextSpan(
                              text: 'Uwaga: ',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                          TextSpan(
                            text: i == 0
                                ? sentences[i]
                                : _capitalised(sentences[i]),
                          ),
                        ],
                      ),
                      style: style,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _capitalised(String text) =>
      text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}
