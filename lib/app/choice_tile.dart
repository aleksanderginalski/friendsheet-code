import 'package:flutter/material.dart';

import '../avatar/avatar_look.dart';
import 'avatar_view.dart';
import 'theme.dart';

/// The choice tile of style D (vault 05_DESIGN/brand/style.md → Spacing and shapes, ISSUE-009): a day, a person, an
/// activity, a pair or a group. Not chosen: the background's face, the tile's frame and a 4 dp lip, pressing in like
/// the outlined [LipButton]. Chosen: the light blue face, the blue frame and lip, the dark blue label **and a ✓ on the
/// right** — never the colour alone (SC 1.4.1).
///
/// Built on Flutter's [TextButton] like [LipButton]: it keeps the semantics, keyboard, focus and the 48 dp touch target
/// (the face is 40 dp high). Focus from a physical keyboard draws a 3 dp frame **2 dp inside the edge**, in the
/// label's colour — touching the blue frame of a chosen tile it would have 2.50 / 1.98:1 (05_DESIGN/nowe-spotkanie.md →
/// measurement).
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({
    super.key,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.leading,
    this.trailing,
    this.accent = false,
    this.semanticsLabel,
    this.tapHint,
    this.selectedIcon = Icons.check_circle_rounded,
    this.compact = false,
    this.maxLines = 1,
    this.expanded = false,
    this.subtitle,
    this.picture,
  });

  /// A picture over the label — a look of the avatar's creator (awatar.md #V4, ISSUE-033). The ✓ stands in the corner,
  /// so choosing does not change the tile's size.
  final Widget? picture;

  /// A tile of a grid — a month or a day of the birthday's sheet (osoba.md #R11, ISSUE-012): it fills its cell, the
  /// label stands in the middle and the ✓ is small, so "mar ✓" fits a cell of about 51 dp.
  final bool compact;

  /// A tile across the whole width with the label from the left, wrapping without a cut — a topic of the question after
  /// a meeting (nowe-spotkanie.md #13a, ISSUE-015) and of the unlinking sheet (osoba.md #R22).
  final bool expanded;

  /// A second line under the label in a smaller size — "kiedy wrócić" of a topic (#13a).
  final String? subtitle;

  /// Lines the label may take — 2 in the sheets of a group's people and a person's groups (grupa.md #G9, osoba.md #R16;
  /// przegląd `ui` 2026-12-17: at 200 % two full names cut to one line looked the same).
  final int maxLines;

  final String label;
  final VoidCallback? onTap;
  final bool selected;

  /// A disc before the label (a person's initial, an activity's letter, a group's icon).
  final Widget? leading;

  /// Something after the label and before the ✓ (a group's size, in the muted text colour).
  final Widget? trailing;

  /// The label in the action green — "Wszyscy (N)" in an opened group.
  final bool accent;

  /// What the screen reader hears instead of [label] (the full name on a tile showing the first name).
  final String? semanticsLabel;

  /// What a double tap does, for the screen reader ("usunąć").
  final String? tapHint;

  /// The mark of a chosen tile: ✓, or ✕ on the person filter of the list, where a tap takes the filter off
  /// (lista-spotkan.md #2).
  final IconData selectedIcon;

  static const double lip = 4;
  static const double radius = 14;

  /// 44 dp (ui review 2026-12-16): 8 dp around the 28 dp disc, so the focus frame (2 dp in, 3 dp wide) misses it.
  static const double height = 44;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final bool still = MediaQuery.disableAnimationsOf(context);
    final TextStyle? style = Theme.of(context).textTheme.labelLarge?.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w700,
      height: 1.2,
    );
    final Color ink = selected
        ? p.onSelected
        : accent
        ? p.primary
        : p.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: lip),
      child: MergeSemantics(
        child: Semantics(
          selected: selected,
          onTapHint: tapHint,
          child: TextButton(
            onPressed: onTap,
            clipBehavior: Clip.none,
            style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size(48, height)),
              alignment: expanded ? Alignment.centerLeft : null,
              tapTargetSize: MaterialTapTargetSize.padded,
              padding: WidgetStatePropertyAll(
                compact
                    ? const EdgeInsets.symmetric(horizontal: 2, vertical: 8)
                    : picture != null
                    ? const EdgeInsets.all(8)
                    : EdgeInsets.fromLTRB(leading == null ? 14 : 8, 8, 12, 8),
              ),
              shape: const WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(radius)),
                ),
              ),
              textStyle: WidgetStatePropertyAll(style),
              foregroundColor: WidgetStatePropertyAll(ink),
              backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              splashFactory: NoSplash.splashFactory,
              backgroundBuilder: (context, states, child) =>
                  _face(p, states, still, ink, child),
            ),
            child: picture != null
                ? _pictured(p)
                : Row(
                    mainAxisSize: expanded
                        ? MainAxisSize.max
                        : MainAxisSize.min,
                    children: [
                      if (leading != null) ...[
                        ExcludeSemantics(child: leading!),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        fit: expanded ? FlexFit.tight : FlexFit.loose,
                        child: subtitle == null
                            ? Text(
                                label,
                                semanticsLabel: semanticsLabel,
                                overflow: expanded
                                    ? null
                                    : TextOverflow.ellipsis,
                                maxLines: expanded ? null : maxLines,
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(label, semanticsLabel: semanticsLabel),
                                  // With its own label the tile says the second line there, once.
                                  ExcludeSemantics(
                                    excluding: semanticsLabel != null,
                                    child: Text(
                                      subtitle!,
                                      style: style?.copyWith(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: selected
                                            ? p.onSelected
                                            : p.textMuted,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                      ),
                      if (trailing != null) ...[
                        const SizedBox(width: 6),
                        // With its own label (a group's size, "nowa"), the tile says it once, in the label.
                        ExcludeSemantics(
                          excluding: semanticsLabel != null,
                          child: trailing!,
                        ),
                      ],
                      if (selected) ...[
                        SizedBox(width: compact ? 2 : 6),
                        Icon(
                          selectedIcon,
                          size: compact ? 14 : 20,
                          color: p.selectedBorder,
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _pictured(FriendsheetPalette p) => Stack(
    children: [
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: picture!),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 70),
            child: Text(
              label,
              semanticsLabel: semanticsLabel,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
      if (selected)
        Positioned(
          top: 0,
          right: 0,
          child: DecoratedBox(
            // The ✓ keeps its own ground over the picture.
            decoration: BoxDecoration(
              color: p.selected,
              shape: BoxShape.circle,
            ),
            child: Icon(selectedIcon, size: 20, color: p.selectedBorder),
          ),
        ),
    ],
  );

  Widget _face(
    FriendsheetPalette p,
    Set<WidgetState> states,
    bool still,
    Color ink,
    Widget? child,
  ) {
    final bool disabled = states.contains(WidgetState.disabled);
    final bool pressed = !disabled && states.contains(WidgetState.pressed);
    final bool focused = !disabled && states.contains(WidgetState.focused);
    final bool stillPress = pressed && still;
    final Color edge = selected
        ? p.selectedBorder
        : stillPress
        ? p.outline
        : p.tileBorder;
    final Color lipColor = selected ? p.selectedBorder : p.tileLip;
    final Widget face = DecoratedBox(
      decoration: BoxDecoration(
        color: selected ? p.selected : p.background,
        borderRadius: const BorderRadius.all(Radius.circular(radius)),
        border: Border.all(color: edge, width: 2),
        boxShadow: pressed && !still
            ? null
            : [BoxShadow(color: lipColor, offset: const Offset(0, lip))],
      ),
      // The focus frame lies over the content, so the tile keeps its size. 4 dp in from the outer edge = the 2 dp frame
      // (a DecoratedBox does not pad its child for its border) + the 2 dp gap: the focus frame touches only the face.
      child: focused
          ? Stack(
              // The content keeps the constraints it has without focus — it must not move.
              fit: StackFit.passthrough,
              children: [
                ?child,
                Positioned.fill(
                  child: IgnorePointer(
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadius.all(
                            Radius.circular(radius - 4),
                          ),
                          border: Border.all(color: ink, width: 3),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            )
          : child,
    );
    return pressed && !still
        ? Transform.translate(offset: const Offset(0, lip), child: face)
        : face;
  }
}

/// A person: their avatar, when they have one (ISSUE-033; [AvatarBook] over the screens knows it), else a coloured disc
/// with a white initial — [id] picks the colour in turn ([FriendsheetPalette.discOf]). A person typed on the screen and
/// not saved yet has a negative id, so no avatar.
class InitialDisc extends StatelessWidget {
  const InitialDisc({
    super.key,
    required this.id,
    required this.text,
    this.size = 28,
  });

  final int id;
  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (AvatarBook.of(context)[id] case final AvatarLook look) {
      return AvatarDisc(look: look, size: size);
    }
    final String initial = text.trim().isEmpty
        ? '?'
        : String.fromCharCode(text.trim().runes.first).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: FriendsheetPalette.discOf(id),
        shape: BoxShape.circle,
      ),
      child: Text(
        initial,
        // Fixed size: the disc does not grow with the phone's text size, the name next to it does.
        textScaler: TextScaler.noScaling,
        // 13 on the 28 dp disc; the 40 dp disc of the people's list and the 56 dp one of a person's screen (ISSUE-012)
        // keep the proportion.
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w900,
          fontSize: size * 13 / 28,
          height: 1,
        ),
      ),
    );
  }
}

/// A disc with a white icon — a group or an activity (ISSUE-014: activity_icons.dart). The icon keeps the proportion of
/// the 28 dp disc (16 dp) on the 40 dp disc of the lists and the 56 dp one of a group's screen (ISSUE-013). [color] —
/// an activity's; without it the colour goes by [id] in turn ([FriendsheetPalette.discOf]).
class IconDisc extends StatelessWidget {
  const IconDisc({
    super.key,
    required this.id,
    required this.icon,
    this.color,
    this.size = 28,
  });

  final int id;
  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color ?? FriendsheetPalette.discOf(id),
      shape: BoxShape.circle,
    ),
    child: Icon(icon, size: size * 16 / 28, color: Colors.white),
  );
}

/// Two or three discs overlapping — a pair or the start of a group. [ring] is the colour around each next disc, the
/// face the discs stand on.
class OverlappingDiscs extends StatelessWidget {
  const OverlappingDiscs({
    super.key,
    required this.discs,
    required this.ring,
    this.size = 28,
  });

  final List<Widget> discs;
  final Color ring;

  /// The size of each of [discs].
  final double size;

  @override
  Widget build(BuildContext context) {
    // Each next disc in a 2 dp ring of the face's colour, drawn over its own edge: the ring cuts it off the one under
    // it, and the pair stands as high as a single disc (ui review 2026-12-16).
    final double step = size * 18 / 28;
    return SizedBox(
      width: size + step * (discs.length - 1),
      height: size,
      child: Stack(
        children: [
          for (int i = 0; i < discs.length; i++)
            Positioned(
              left: i * step,
              top: 0,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  // Half a dp of it stands outside: the disc's own soft edge must not show round the ring.
                  border: i == 0
                      ? null
                      : Border.all(color: ring, width: 2.5, strokeAlign: -0.6),
                ),
                child: discs[i],
              ),
            ),
        ],
      ),
    );
  }
}
