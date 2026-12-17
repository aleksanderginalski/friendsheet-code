import 'package:flutter/material.dart';

import 'theme.dart';

/// A suggestion under a field (nowe-spotkanie.md #6b, #9; grupa.md #G9): 56 dp, the light press of rows, and a keyboard focus frame 3 dp in the text's
/// colour, 2 dp inside the edge (style.md → Spacing and shapes).
class SuggestionRow extends StatefulWidget {
  const SuggestionRow({
    super.key,
    required this.leading,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.accent = false,
    this.semanticsLabel,
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool accent;
  final String? semanticsLabel;

  @override
  State<SuggestionRow> createState() => _SuggestionRowState();
}

class _SuggestionRowState extends State<SuggestionRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String? subtitle = widget.subtitle;
    return MergeSemantics(
      child: Semantics(
        button: widget.onTap != null,
        label: widget.semanticsLabel,
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (f) => setState(() => _focused = f),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: _focused ? Border.all(color: p.text, width: 3) : null,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 48,
                        child: Center(
                          child: ExcludeSemantics(child: widget.leading),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        // With its own label (a pair, a group), the row says that instead of the visible words.
                        child: ExcludeSemantics(
                          excluding: widget.semanticsLabel != null,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.title,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: widget.onTap == null
                                      ? p.textMuted
                                      : widget.accent
                                      ? p.primary
                                      : p.text,
                                ),
                              ),
                              if (subtitle != null)
                                Text(
                                  subtitle,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: p.textMuted,
                                    fontWeight: FontWeight.w600,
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
          ),
        ),
      ),
    );
  }
}
