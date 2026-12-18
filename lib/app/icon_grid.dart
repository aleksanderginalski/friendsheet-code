import 'package:flutter/material.dart';

import '../activities/activity_keys.dart';
import 'activity_icons.dart';
import 'choice_tile.dart';
import 'theme.dart';

/// The grid of icons (ISSUE-014; vault 05_DESIGN/aktywnosci.md #A7, grupa.md #G8a): every key as a disc in [color], in
/// groups under headers ("Jedzenie i picie", "Ruch"…), six in a row — four when the phone's text is large, so the
/// headers keep their room. The chosen one has the chosen frame 3 dp, 2 dp off the disc, and a ✓ — never the colour
/// alone (SC 1.4.1). [forGroup]: the first item is "bez ikony" (null — the group icon) instead of "inna".
class IconGrid extends StatelessWidget {
  const IconGrid({
    super.key,
    required this.selected,
    required this.onSelected,
    required this.color,
    this.forGroup = false,
  });

  final String? selected;
  final ValueChanged<String?> onSelected;
  final Color color;
  final bool forGroup;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final int columns = MediaQuery.textScalerOf(context).scale(10) >= 15
        ? 4
        : 6;
    return LayoutBuilder(
      builder: (context, constraints) {
        final double cell = constraints.maxWidth / columns;
        Widget rows(List<(String?, IconData, String)> items) => Wrap(
          children: [
            for (final (String? key, IconData icon, String label) in items)
              SizedBox(
                width: cell,
                height: 56,
                child: Center(
                  child: _IconCell(
                    icon: icon,
                    label: label,
                    color: color,
                    chosen: key == selected,
                    onTap: () => onSelected(key),
                  ),
                ),
              ),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final IconKeyGroup g in iconKeyGroups) ...[
              if (g.title != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 2),
                  child: Semantics(
                    header: true,
                    child: Text(
                      g.title!,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: p.textMuted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              rows([
                for (final IconKey k in g.keys)
                  if (forGroup && k.key == otherIconKey)
                    (null, Icons.groups_rounded, 'bez ikony')
                  else
                    (k.key, activityIcon(k.key), k.label),
              ]),
            ],
          ],
        );
      },
    );
  }
}

class _IconCell extends StatefulWidget {
  const _IconCell({
    required this.icon,
    required this.label,
    required this.color,
    required this.chosen,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final bool chosen;
  final VoidCallback onTap;

  @override
  State<_IconCell> createState() => _IconCellState();
}

class _IconCellState extends State<_IconCell> {
  /// Focus from a physical keyboard: the frame of style.md → Spacing (3 dp, 2 dp off, in the colour of the text it
  /// lies on) — the ink overlay alone lay under the disc at 1.11:1 (przegląd `ui` 2026-12-18, U2).
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final bool chosen = widget.chosen;
    // The frame 2 dp off the 40 dp disc: 50 dp across, so it stands 1 dp outside the 48 dp cell (przegląd U1).
    final Color? frame = _focused
        ? p.text
        : chosen
        ? p.selectedBorder
        : null;
    return Semantics(
      button: true,
      selected: chosen,
      label: 'Ikona: ${widget.label}',
      excludeSemantics: true,
      onTap: widget.onTap,
      child: InkResponse(
        onTap: widget.onTap,
        onFocusChange: (focused) => setState(() => _focused = focused),
        focusColor: Colors.transparent,
        radius: 26,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              if (frame != null)
                Positioned(
                  left: -1,
                  top: -1,
                  right: -1,
                  bottom: -1,
                  child: DecoratedBox(
                    key: _focused ? const ValueKey('fokus') : null,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: frame, width: 3),
                    ),
                  ),
                ),
              IconDisc(id: 0, icon: widget.icon, color: widget.color, size: 40),
              if (chosen)
                Positioned(
                  right: -3,
                  top: -3,
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: p.selectedBorder,
                      shape: BoxShape.circle,
                    ),
                    // The background's colour: white on the light blue of the dark mode would fall under 3:1.
                    child: Icon(
                      Icons.check_rounded,
                      size: 14,
                      color: p.background,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
