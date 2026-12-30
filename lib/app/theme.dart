import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Style D "Pianka" — towards Duolingo (vault 05_DESIGN/brand/kierunki.md → Choice, the author's choice of 2026-12-16):
/// white and flat colours, a thick round typeface, buttons with a lip that press in. The one home of the colour values;
/// roles, rules and contrast measurements live in 05_DESIGN/brand/style.md (→ Measurement — measure again after any
/// change here). Values shown on the mockup are recorded in kierunki.md → Proposed values; two light ones are a step
/// darker here (style.md → History).
@immutable
class FriendsheetPalette extends ThemeExtension<FriendsheetPalette> {
  const FriendsheetPalette({
    required this.background,
    required this.surface,
    required this.text,
    required this.textMuted,
    required this.primary,
    required this.onPrimary,
    required this.primaryLip,
    required this.outline,
    required this.divider,
    required this.tileBorder,
    required this.tileLip,
    required this.off,
    required this.onOff,
    required this.error,
    required this.errorContainer,
    required this.onErrorContainer,
    required this.selected,
    required this.onSelected,
    required this.selectedBorder,
    required this.savedPanel,
    required this.onSavedPanel,
    required this.avatarBackground,
  });

  /// Screen background. Mirrored in android/app/src/main/res/values(-night)/colors.xml (`window_background`), so the
  /// window behind the first Flutter frame has the same colour and a dark start does not flash.
  final Color background;

  /// Fields, menus and the second level of surfaces.
  final Color surface;
  final Color text;
  final Color textMuted;

  /// Action: the filled button, progress, links. Text on it is [onPrimary].
  final Color primary;
  final Color onPrimary;

  /// The lip under a filled button — its darker bottom edge, gone while pressed.
  final Color primaryLip;

  /// Field frames — the only edge between a field and the background (≥ 3:1, WCAG 2.2 SC 1.4.11).
  final Color outline;

  /// Dividers between rows. Decoration: rows are told apart by their text, not by the line.
  final Color divider;

  /// Frame and lip of an outlined button (and later of a choice tile, ISSUE-009). Decoration: the button is told by
  /// its text (SC 1.4.11 does not require a boundary for a button with a text label).
  final Color tileBorder;
  final Color tileLip;

  /// A disabled button and its text — no lip. Inactive controls are outside SC 1.4.3.
  final Color off;
  final Color onOff;

  /// Error text; [errorContainer] with [onErrorContainer] is the warning box (always with an icon, SC 1.4.1).
  final Color error;
  final Color errorContainer;
  final Color onErrorContainer;

  /// A chosen tile (ISSUE-009 — day, person, activity): light blue face, dark blue label, blue frame **and a ✓** — never
  /// the colour alone (SC 1.4.1). Blue is choice, green is action (style.md → Roles described now). Not Material's
  /// `secondaryContainer`: here that equals the action green.
  final Color selected;
  final Color onSelected;

  /// The frame and lip of a chosen tile — its state against the background (≥ 3:1, SC 1.4.11).
  final Color selectedBorder;

  /// The green "Zapisane!" panel after a meeting is saved, and its text.
  final Color savedPanel;
  final Color onSavedPanel;

  /// The disc and the panel behind a friend's pixel figure (ISSUE-033) — the figure has no outline, so it never stands
  /// on the bare background. Decoration: the name is always next to it.
  final Color avatarBackground;

  /// The discs of people and activities (white initial, ≥ 4.5:1 with white), taken in turn by id. The same in both
  /// modes: the name always stands next to the disc, so the disc carries nothing alone. The full palette of the 43
  /// activities comes with their icons (ISSUE-014).
  static const List<Color> discs = [
    Color(0xFFB05E14),
    Color(0xFF1A871D),
    Color(0xFF7B45C2),
    Color(0xFFC93A32),
    Color(0xFF1A73B8),
    Color(0xFFB85A0B),
    Color(0xFF0F7C74),
    Color(0xFFA23C8C),
  ];

  /// The disc colour of the person or group [id] (a negative id — typed on the screen, not saved yet — too).
  static Color discOf(int id) => discs[id.abs() % discs.length];

  /// The discs of activities (ISSUE-014): twelve colours, each ≥ 4.5:1 with the white icon, the same in both modes;
  /// the closest pair ΔE 16.6 (vault 05_DESIGN/aktywnosci.md → Style rules applied, measured 2026-12-18). Without
  /// #B85A0B of [discs], which is nearly #B05E14 (ΔE 6.2).
  static const List<Color> activityDiscs = [
    Color(0xFFC93A32),
    Color(0xFFB05E14),
    Color(0xFF8A6B00),
    Color(0xFF1A871D),
    Color(0xFF0F7C74),
    Color(0xFF0A6E99),
    Color(0xFF1A73B8),
    Color(0xFF4B55C8),
    Color(0xFF7B45C2),
    Color(0xFFA23C8C),
    Color(0xFFB8325E),
    Color(0xFF5E6B2E),
  ];

  /// The disc colour of activity [id] — a child in its parent's colour (D4 = K-b, stop #1 2026-12-18): the family has
  /// one colour, the icon tells what is in it. The first level takes the colours in turn by its own id, so a new one
  /// moves no other.
  static Color activityDiscOf(int id, int? parentId) =>
      activityDiscs[(parentId ?? id).abs() % activityDiscs.length];

  static const FriendsheetPalette light = FriendsheetPalette(
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFF6F7F6),
    text: Color(0xFF2F3A33),
    textMuted: Color(0xFF5F6A64),
    // One step darker than the #1A871D shown on the mockup: green text on the field fill (a focused label) needs 4.5:1
    // (style.md → Measurement, 2026-12-16).
    primary: Color(0xFF19821C),
    onPrimary: Color(0xFFFFFFFF),
    primaryLip: Color(0xFF0F5C14),
    // Darker than the mockup's #8C958F: ≥ 3:1 against the field's own fill too, not only the background.
    outline: Color(0xFF868F89),
    divider: Color(0xFFE0E4E1),
    tileBorder: Color(0xFFE0E4E1),
    tileLip: Color(0xFFCDD3CF),
    off: Color(0xFFE5E8E6),
    onOff: Color(0xFF8A938D),
    error: Color(0xFFC62828),
    errorContainer: Color(0xFFFDECEA),
    onErrorContainer: Color(0xFF8C1D18),
    selected: Color(0xFFDDF1FF),
    onSelected: Color(0xFF0D4E73),
    selectedBorder: Color(0xFF1C8FD0),
    savedPanel: Color(0xFFDDF5D4),
    onSavedPanel: Color(0xFF1A6B1D),
    avatarBackground: Color(0xFFCFE8F7),
  );

  static const FriendsheetPalette dark = FriendsheetPalette(
    background: Color(0xFF131C1A),
    surface: Color(0xFF1C2825),
    text: Color(0xFFECF3EF),
    textMuted: Color(0xFFA9B9B2),
    primary: Color(0xFF58C452),
    onPrimary: Color(0xFF0A2A0C),
    primaryLip: Color(0xFF3C8F37),
    outline: Color(0xFF71837B),
    divider: Color(0xFF33443F),
    tileBorder: Color(0xFF33443F),
    tileLip: Color(0xFF26332F),
    off: Color(0xFF26332F),
    onOff: Color(0xFF71837B),
    error: Color(0xFFFF8A80),
    errorContainer: Color(0xFF3B1A18),
    onErrorContainer: Color(0xFFFFDAD6),
    selected: Color(0xFF0F3047),
    onSelected: Color(0xFFD3EEFF),
    selectedBorder: Color(0xFF3DB2F0),
    savedPanel: Color(0xFF1E3A1E),
    onSavedPanel: Color(0xFF9BE68F),
    avatarBackground: Color(0xFF2B4A5C),
  );

  /// The palette of the current theme; screens built without [FriendsheetTheme] (tests of a single widget) get the
  /// light one.
  static FriendsheetPalette of(BuildContext context) =>
      Theme.of(context).extension<FriendsheetPalette>() ?? light;

  @override
  FriendsheetPalette copyWith() => this;

  @override
  FriendsheetPalette lerp(FriendsheetPalette? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

/// The status bar's icons for [brightness], as an `AppBar` gives them — for a screen whose top edge has none: the wide
/// layouts and the bar of the showing mode (ISSUE-020). Without it the icons of the screen before stay, white after the
/// dark photo viewer.
SystemUiOverlayStyle statusBarFor(Brightness brightness) =>
    SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarBrightness: brightness,
      statusBarIconBrightness: brightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark,
    );

abstract final class FriendsheetTheme {
  /// The typeface of style D, bundled in assets/fonts/ as static weights 400, 600, 700, 800 and 900 (pubspec.yaml) —
  /// never downloaded.
  static const String font = 'Nunito';

  static final ThemeData light = _build(
    Brightness.light,
    FriendsheetPalette.light,
  );
  static final ThemeData dark = _build(
    Brightness.dark,
    FriendsheetPalette.dark,
  );

  static ThemeData _build(Brightness brightness, FriendsheetPalette p) {
    final ColorScheme colors = ColorScheme(
      brightness: brightness,
      primary: p.primary,
      onPrimary: p.onPrimary,
      secondary: p.primary,
      onSecondary: p.onPrimary,
      error: p.error,
      onError: p.background,
      errorContainer: p.errorContainer,
      onErrorContainer: p.onErrorContainer,
      surface: p.background,
      onSurface: p.text,
      onSurfaceVariant: p.textMuted,
      surfaceContainerLowest: p.background,
      surfaceContainerLow: p.background,
      surfaceContainer: p.surface,
      surfaceContainerHigh: brightness == Brightness.light
          ? p.background
          : p.surface,
      surfaceContainerHighest: p.surface,
      surfaceTint: Colors.transparent,
      outline: p.outline,
      outlineVariant: p.divider,
      // The message bar ("Cofnij" after a deletion, ISSUE-010; style.md v1.7): the text colour as the bar, the background
      // as its words, and the action — no new values. Light: the "Zapisane!" text of the dark mode. Dark: the lip of the
      // light mode, not its "Zapisane!" text — that one fell to 4.39:1 under SnackBarAction's own press overlay (its
      // colour at 10 % plus the splash; theme_test, qa of ISSUE-010). Unset, Material 3 would paint the bar in its own
      // colours, outside style D.
      inverseSurface: p.text,
      onInverseSurface: p.background,
      inversePrimary: brightness == Brightness.light
          ? FriendsheetPalette.dark.onSavedPanel
          : FriendsheetPalette.light.primaryLip,
    );
    final ThemeData base = ThemeData(
      brightness: brightness,
      colorScheme: colors,
      fontFamily: font,
    );
    // Only the weights that ship (no 500): titles 800, labels 700, body 400 — a value shown bolder (w600) still stands
    // out from body text (data_rows.dart).
    final TextTheme text = base.textTheme.copyWith(
      displayLarge: base.textTheme.displayLarge?.copyWith(
        fontWeight: FontWeight.w800,
      ),
      displayMedium: base.textTheme.displayMedium?.copyWith(
        fontWeight: FontWeight.w800,
      ),
      displaySmall: base.textTheme.displaySmall?.copyWith(
        fontWeight: FontWeight.w800,
      ),
      headlineLarge: base.textTheme.headlineLarge?.copyWith(
        fontWeight: FontWeight.w800,
      ),
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w800,
      ),
      headlineSmall: base.textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w800,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w800,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      titleSmall: base.textTheme.titleSmall?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      labelLarge: base.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      labelMedium: base.textTheme.labelMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      labelSmall: base.textTheme.labelSmall?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    );
    // Rows and menu items (InkWell): a light press, so the text on them keeps 4.5:1 (ui review, 2026-12-16).
    final Color press = p.text.withValues(alpha: 0.06);
    return base.copyWith(
      scaffoldBackgroundColor: p.background,
      highlightColor: press,
      splashColor: press,
      // Keyboard focus and hover on rows and menu items: the same light overlay (Flutter's default focus is black at 12 %).
      focusColor: press,
      hoverColor: press,
      textTheme: text,
      extensions: <ThemeExtension<dynamic>>[p],
      appBarTheme: AppBarTheme(
        backgroundColor: p.background,
        foregroundColor: p.text,
        surfaceTintColor: Colors.transparent,
        // With its size: [base] has no sizes yet — Flutter adds the scale only when a screen reads the theme
        // (ThemeData.localize) — and the bar takes this style as it is, so without them every title was 14 sp instead
        // of 22 (ISSUE-035).
        titleTextStyle: Typography.material2021().englishLike.titleLarge
            ?.merge(text.titleLarge)
            .copyWith(color: p.text),
      ),
      dividerTheme: DividerThemeData(color: p.divider, thickness: 1),
      // The message bar (style.md → pasek komunikatu): floating, the panel's radius, words in the body weight 600, the
      // action as every text button (15 sp, weight 700), ordinary case (capitals only on the lip button).
      // Material 3's widest window: on a phone held sideways a line would else run across the whole screen (ui review of
      // ISSUE-020).
      dialogTheme: const DialogThemeData(
        constraints: BoxConstraints(minWidth: 280, maxWidth: 560),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        // Depth only from the lip (style.md → Spacing and shapes): no blurred shadow — Material 3 gives 6 (przegląd `ui`).
        elevation: 0,
        backgroundColor: colors.inverseSurface,
        actionTextColor: colors.inversePrimary,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: colors.onInverseSurface,
          fontWeight: FontWeight.w600,
        ),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      ),
      // "Inny dzień…" (ISSUE-009): the chosen day and year are a choice — blue, with the chosen frame — not Material's
      // green accent (ui review 2026-12-16; style.md: blue is choice, green is action).
      datePickerTheme: DatePickerThemeData(
        dayBackgroundColor: _whenSelected(p.selected),
        dayForegroundColor: _whenSelected(p.onSelected),
        dayShape: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? CircleBorder(
                  side: BorderSide(color: p.selectedBorder, width: 2),
                )
              : null,
        ),
        yearBackgroundColor: _whenSelected(p.selected),
        yearForegroundColor: _whenSelected(p.onSelected),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surface,
        border: _frame(p.outline),
        enabledBorder: _frame(p.outline),
        focusedBorder: _frame(p.primary),
        errorBorder: _frame(p.error),
        focusedErrorBorder: _frame(p.error),
        // Disabled while a step runs (scrypt: up to a minute): the same shape, a grey frame — not Material's default.
        disabledBorder: _frame(p.off),
      ),
      textButtonTheme: TextButtonThemeData(
        style:
            TextButton.styleFrom(
              textStyle: text.labelLarge?.copyWith(fontSize: 15),
            ).copyWith(
              overlayColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.pressed) ||
                        states.contains(WidgetState.focused)
                    ? p.primary.withValues(alpha: 0.06)
                    : states.contains(WidgetState.hovered)
                    ? p.primary.withValues(alpha: 0.04)
                    : null,
              ),
            ),
      ),
    );
  }

  /// [color] for the selected state, Material's own value otherwise.
  static WidgetStateProperty<Color?> _whenSelected(Color color) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? color : null,
      );

  static OutlineInputBorder _frame(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: color, width: 2),
  );
}
