import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/theme.dart';

// ISSUE-008 condition 4: style D in light and dark — contrast computed from the theme itself (the pairs of vault
// 05_DESIGN/brand/style.md → Measurement, 2026-12-16), the roles screens read from ColorScheme, and the typeface.

/// WCAG 2.2 contrast ratio (relative luminance, SC 1.4.3 / 1.4.11).
double contrast(Color a, Color b) {
  final double la = a.computeLuminance(), lb = b.computeLuminance();
  final double hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

const double text = 4.5, element = 3;

void main() {
  for (final (String mode, FriendsheetPalette p, ThemeData theme) in [
    ('light', FriendsheetPalette.light, FriendsheetTheme.light),
    ('dark', FriendsheetPalette.dark, FriendsheetTheme.dark),
  ]) {
    group('$mode:', () {
      test('every pair of style.md → Measurement meets its threshold', () {
        // The face of a filled button pressed with animations off (lip_button.dart).
        final Color stillFace = Color.alphaBlend(
          p.text.withValues(alpha: 0.12),
          p.primary,
        );
        final List<(String, Color, Color, double)> pairs = [
          ('text / background', p.text, p.background, text),
          ('text / surface', p.text, p.surface, text),
          ('muted text / background', p.textMuted, p.background, text),
          ('muted text / surface', p.textMuted, p.surface, text),
          ('label on the filled button', p.onPrimary, p.primary, text),
          ('green text / background', p.primary, p.background, text),
          ('focused field label / field fill', p.primary, p.surface, text),
          ('field frame / background', p.outline, p.background, element),
          ('field frame / its own fill', p.outline, p.surface, element),
          ('error / background', p.error, p.background, text),
          ('error / surface', p.error, p.surface, text),
          (
            'warning box text and icon',
            p.onErrorContainer,
            p.errorContainer,
            text,
          ),
          ('progress, ⌄ / background', p.primary, p.background, element),
          ('filled, pressed without motion', p.onPrimary, stillFace, text),
          ('focus frame, filled / face', p.onPrimary, p.primary, element),
          ('focus frame, filled / lip', p.onPrimary, p.primaryLip, element),
          ('focus frame, outlined / face', p.text, p.background, element),
          ('focus frame, outlined / lip', p.text, p.tileLip, element),
          (
            'pressed outlined frame / background',
            p.outline,
            p.background,
            element,
          ),
          // ISSUE-009 (vault 05_DESIGN/nowe-spotkanie.md → measurement): the choice tile, the saved panel, the discs.
          ('chosen tile label / its face', p.onSelected, p.selected, text),
          (
            'chosen tile frame / background (its state)',
            p.selectedBorder,
            p.background,
            element,
          ),
          (
            'focus frame on a chosen tile (2 dp in) / face',
            p.onSelected,
            p.selected,
            element,
          ),
          ('"Zapisane!" text / panel', p.onSavedPanel, p.savedPanel, text),
          (
            '✓ on a chosen tile / its face (ui review)',
            p.selectedBorder,
            p.selected,
            element,
          ),
          for (final Color disc in FriendsheetPalette.discs)
            ('white initial / disc $disc', Colors.white, disc, text),
        ];
        for (final (String name, Color a, Color b, double min) in pairs) {
          expect(
            contrast(a, b),
            greaterThanOrEqualTo(min),
            reason: '$name: ${contrast(a, b).toStringAsFixed(2)} < $min',
          );
        }
      });

      test(
        'ui review: the chosen day in the calendar is a choice — blue face, label and frame',
        () {
          final DatePickerThemeData d = theme.datePickerTheme;
          const Set<WidgetState> chosen = {WidgetState.selected};
          expect(d.dayBackgroundColor!.resolve(chosen), p.selected);
          expect(d.dayForegroundColor!.resolve(chosen), p.onSelected);
          expect(
            (d.dayShape!.resolve(chosen)! as CircleBorder).side.color,
            p.selectedBorder,
          );
          expect(d.yearBackgroundColor!.resolve(chosen), p.selected);
          expect(
            d.dayBackgroundColor!.resolve(const {}),
            isNull,
            reason: "other days keep Material's own",
          );
        },
      );

      test('screens read the palette through ColorScheme roles', () {
        final ColorScheme c = theme.colorScheme;
        expect(
          theme.brightness,
          mode == 'light' ? Brightness.light : Brightness.dark,
        );
        expect(theme.extension<FriendsheetPalette>(), same(p));
        expect(c.surface, p.background);
        expect(theme.scaffoldBackgroundColor, p.background);
        expect(c.onSurface, p.text);
        expect(c.onSurfaceVariant, p.textMuted);
        expect(c.primary, p.primary);
        expect(c.onPrimary, p.onPrimary);
        expect(c.outline, p.outline);
        expect(c.outlineVariant, p.divider);
        expect(c.error, p.error);
        expect(c.errorContainer, p.errorContainer);
        expect(c.onErrorContainer, p.onErrorContainer);
        expect(c.surfaceContainer, p.surface);
        expect(theme.appBarTheme.backgroundColor, p.background);
      });

      test(
        'a disabled field keeps the style\'s shape (ui review #1): radius 14, a 2 dp frame',
        () {
          final InputDecorationThemeData fields = theme.inputDecorationTheme;
          for (final InputBorder? b in [
            fields.border,
            fields.enabledBorder,
            fields.focusedBorder,
            fields.disabledBorder,
            fields.errorBorder,
          ]) {
            final OutlineInputBorder o = b! as OutlineInputBorder;
            expect(o.borderRadius, BorderRadius.circular(14));
            expect(o.borderSide.width, 2);
          }
          expect(fields.disabledBorder!.borderSide.color, p.off);
        },
      );

      test(
        'pressed and focused overlays keep text at 4.5:1 (ui review #2): text buttons, rows, menu items',
        () {
          final Color? textButtonPress = theme
              .textButtonTheme
              .style
              ?.overlayColor
              ?.resolve({WidgetState.pressed});
          final Color? textButtonFocus = theme
              .textButtonTheme
              .style
              ?.overlayColor
              ?.resolve({WidgetState.focused});
          for (final Color? overlay in [textButtonPress, textButtonFocus]) {
            final Color under = Color.alphaBlend(overlay!, p.background);
            expect(contrast(p.primary, under), greaterThanOrEqualTo(text));
          }
          for (final Color overlay in [
            theme.highlightColor,
            theme.splashColor,
            theme.focusColor,
            theme.hoverColor,
          ]) {
            final Color under = Color.alphaBlend(overlay, p.background);
            expect(contrast(p.textMuted, under), greaterThanOrEqualTo(text));
            expect(contrast(p.text, under), greaterThanOrEqualTo(text));
          }
        },
      );

      test('Nunito everywhere, only in the weights that ship (no 500)', () {
        final Set<FontWeight> shipped = {
          FontWeight.w400,
          FontWeight.w600,
          FontWeight.w700,
          FontWeight.w800,
          FontWeight.w900,
        };
        final TextTheme t = theme.textTheme;
        for (final TextStyle? s in [
          t.displayLarge,
          t.displayMedium,
          t.displaySmall,
          t.headlineLarge,
          t.headlineMedium,
          t.headlineSmall,
          t.titleLarge,
          t.titleMedium,
          t.titleSmall,
          t.bodyLarge,
          t.bodyMedium,
          t.bodySmall,
          t.labelLarge,
          t.labelMedium,
          t.labelSmall,
        ]) {
          expect(s?.fontFamily, FriendsheetTheme.font);
          expect(shipped, contains(s?.fontWeight ?? FontWeight.w400));
        }
        // A value shown bolder (data_rows.dart, w600) still stands out from body text.
        expect(t.bodyMedium?.fontWeight ?? FontWeight.w400, FontWeight.w400);
      });
    });
  }

  test(
    'the five weights are bundled with their licence — nothing is fetched',
    () {
      final String pubspec = File(
        'pubspec.yaml',
      ).readAsStringSync().replaceAll('\r\n', '\n');
      for (final (String file, int weight) in [
        ('Nunito-Regular', 400),
        ('Nunito-SemiBold', 600),
        ('Nunito-Bold', 700),
        ('Nunito-ExtraBold', 800),
        ('Nunito-Black', 900),
      ]) {
        expect(
          pubspec,
          contains(
            '- asset: assets/fonts/$file.ttf\n          weight: $weight',
          ),
        );
        expect(File('assets/fonts/$file.ttf').existsSync(), isTrue);
      }
      expect(pubspec, contains('- assets/fonts/OFL-Nunito.txt'));
      expect(
        File('assets/fonts/OFL-Nunito.txt').readAsStringSync(),
        contains('SIL Open Font License'),
      );
      expect(pubspec, isNot(contains('google_fonts')));
      expect(
        File('lib/main.dart').readAsStringSync(),
        contains("'assets/fonts/OFL-Nunito.txt'"),
      );
    },
  );

  // ISSUE-010 (style.md v1.7 → pasek komunikatu; spotkanie.md → Style rules applied): the bar after a deletion and
  // "Zapisano zmiany." — the text colour as the bar, the background as its words, the action: light — the "Zapisane!"
  // text of the dark mode; dark — the lip of the light mode (its "Zapisane!" text gave 4.39 when pressed).
  // SnackBarAction overlays the action with its own colour (10 % pressed) and the splash adds as much.
  for (final (String mode, ThemeData theme, FriendsheetPalette p, Color action)
      in [
        (
          'light',
          FriendsheetTheme.light,
          FriendsheetPalette.light,
          FriendsheetPalette.dark.onSavedPanel,
        ),
        (
          'dark',
          FriendsheetTheme.dark,
          FriendsheetPalette.dark,
          FriendsheetPalette.light.primaryLip,
        ),
      ]) {
    test(
      '$mode: the message bar from the palette, its words and its action ≥ 4.5:1',
      () {
        final ColorScheme c = theme.colorScheme;
        expect(c.inverseSurface, p.text);
        expect(c.onInverseSurface, p.background);
        expect(c.inversePrimary, action);
        expect(theme.snackBarTheme.backgroundColor, p.text);
        expect(theme.snackBarTheme.actionTextColor, action);
        expect(theme.snackBarTheme.behavior, SnackBarBehavior.floating);
        expect(
          theme.snackBarTheme.elevation,
          0,
          reason: 'depth only from the lip — no blurred shadow (style.md)',
        );
        final Color bar = c.inverseSurface;
        expect(contrast(c.onInverseSurface, bar), greaterThanOrEqualTo(text));
        expect(contrast(action, bar), greaterThanOrEqualTo(text));
        for (final double alpha in [0.10, 0.20]) {
          final Color pressed = Color.alphaBlend(
            action.withValues(alpha: alpha),
            bar,
          );
          expect(
            contrast(action, pressed),
            greaterThanOrEqualTo(text),
            reason: 'action over its own overlay at ${(alpha * 100).round()} %',
          );
        }
        expect(contrast(bar, p.background), greaterThanOrEqualTo(element));
      },
    );
  }
}
