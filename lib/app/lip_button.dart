import 'package:flutter/material.dart';

import 'theme.dart';

/// The button of style D (vault 05_DESIGN/brand/style.md): a darker lip under it that disappears as the button presses
/// in. Flutter's themes cannot draw a thicker bottom edge, so the lip is drawn here — on top of Flutter's own
/// [TextButton], which keeps the semantics, focus, keyboard, disabled state and the 48 dp touch target.
///
/// [filled] is the main action of a screen (green); [outlined] a secondary one (the background's colour with a grey
/// frame and a green label). Disabled: grey, without a lip. The label shows in capitals, the screen reader gets it as
/// written — capitals are sometimes read letter by letter. With animations off on the phone the button does not move
/// while pressed: the filled one darkens, the outlined one's frame darkens.
class LipButton extends StatelessWidget {
  const LipButton.filled({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.semanticsLabel,
  }) : filled = true;

  const LipButton.outlined({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.semanticsLabel,
  }) : filled = false;

  final String label;
  final VoidCallback? onPressed;
  final bool filled;

  /// An icon before the label ("Nowe spotkanie" on the start screen, ISSUE-009).
  final IconData? icon;

  /// What the screen reader hears instead of [label] — e.g. why a disabled "Zapisz spotkanie" waits ("Brakuje: nazwa").
  final String? semanticsLabel;

  /// Height of the lip and of the press, in dp.
  static const double lip = 4;
  static const double radius = 16;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final bool still = MediaQuery.disableAnimationsOf(context);
    final TextStyle? labelStyle = Theme.of(context).textTheme.labelLarge
        ?.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w900,
          letterSpacing: 1,
          height: 1.2,
        );
    return Padding(
      // Room for the lip, so it never touches what stands below.
      padding: const EdgeInsets.only(bottom: lip),
      child: TextButton(
        onPressed: onPressed,
        // A button with a background builder clips to its shape by default — and the lip lies outside it. The face
        // draws its own rounded corners, and the overlays are transparent, so nothing needs the clip.
        clipBehavior: Clip.none,
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          ),
          shape: const WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(radius)),
            ),
          ),
          textStyle: WidgetStatePropertyAll(labelStyle),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? p.onOff
                : filled
                ? p.onPrimary
                : p.primary,
          ),
          backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          splashFactory: NoSplash.splashFactory,
          backgroundBuilder: (context, states, child) =>
              _face(p, states, still, child),
        ),
        child: _label(),
      ),
    );
  }

  Widget _label() {
    final Widget text = Text(
      label.toUpperCase(),
      semanticsLabel: semanticsLabel ?? label,
      textAlign: TextAlign.center,
    );
    final IconData? glyph = icon;
    if (glyph == null) return text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(glyph, size: 22),
        const SizedBox(width: 8),
        Flexible(child: text),
      ],
    );
  }

  Widget _face(
    FriendsheetPalette p,
    Set<WidgetState> states,
    bool still,
    Widget? child,
  ) {
    final bool disabled = states.contains(WidgetState.disabled);
    final bool pressed = !disabled && states.contains(WidgetState.pressed);
    final bool focused = !disabled && states.contains(WidgetState.focused);
    final Color face = disabled
        ? p.off
        : filled
        ? p.primary
        : p.background;
    final Color edge = filled ? p.primaryLip : p.tileLip;
    // Still and pressed: no movement. The filled face darkens (its label keeps 4.5:1); the outlined one keeps its face —
    // darkening it would push the green label under 4.5:1 — and its frame turns to the field outline instead (the
    // numbers: style.md → Measurement).
    final bool stillPress = pressed && still;
    // Focus from a physical keyboard has no overlay here, so it gets a frame (WCAG 2.2 SC 2.4.7): in the label's colour on
    // the green face, in the text colour on the outlined one (style.md → Measurement).
    final Color? frame = focused
        ? filled
              ? p.onPrimary
              : p.text
        : disabled
        ? null
        : filled
        ? null
        : stillPress
        ? p.outline
        : p.tileBorder;
    final Widget box = DecoratedBox(
      decoration: BoxDecoration(
        color: stillPress && filled
            ? Color.alphaBlend(p.text.withValues(alpha: 0.12), face)
            : face,
        borderRadius: const BorderRadius.all(Radius.circular(radius)),
        border: frame == null
            ? null
            : Border.all(color: frame, width: focused ? 3 : 2),
        boxShadow: disabled || (pressed && !still)
            ? null
            : [BoxShadow(color: edge, offset: const Offset(0, lip))],
      ),
      child: child,
    );
    return pressed && !still
        ? Transform.translate(offset: const Offset(0, lip), child: box)
        : box;
  }
}
