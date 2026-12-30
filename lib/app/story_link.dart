import 'package:flutter/material.dart';

import 'show_mode.dart';
import 'theme.dart';

/// The way to the shared story from a person's and a group's screen (ISSUE-019; osoba.md #R4a, grupa.md #G3a): the
/// metrics of the rows around it, one target.
class StoryLink extends StatelessWidget {
  const StoryLink({super.key, required this.onTap});

  final VoidCallback? onTap;

  static const String title = 'Wspólna historia';
  static const String about = 'rok po roku, z\u00a0notatkami i\u00a0zdjęciami';

  /// Shown to others (ISSUE-020): without a word about notes.
  static const String aboutShown = 'rok po roku, ze zdjęciami';

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ThemeData theme = Theme.of(context);
    final String about = Showing.of(context) ? aboutShown : StoryLink.about;
    return Semantics(
      button: onTap != null,
      label: '$title, $about',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  child: Icon(Icons.auto_stories_rounded, color: p.textMuted),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: p.text,
                        ),
                      ),
                      Text(
                        about,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: p.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: p.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
