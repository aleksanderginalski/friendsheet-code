import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/theme.dart';

// ISSUE-008: the style D button (lib/app/lip_button.dart) — the lip, the press, the still press with animations off,
// the disabled look, the keyboard focus, the label for the screen reader and the touch target.

const String label = 'Utwórz klucz i pierwszą kopię';

Future<void> pumpButton(
  WidgetTester tester, {
  required bool filled,
  ThemeData? theme,
  bool still = false,
  VoidCallback? onPressed,
  bool enabled = true,
}) async {
  final VoidCallback? action = enabled ? (onPressed ?? () {}) : null;
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? FriendsheetTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: child!,
      ),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 320,
            child: filled
                ? LipButton.filled(label: label, onPressed: action)
                : LipButton.outlined(label: label, onPressed: action),
          ),
        ),
      ),
    ),
  );
}

/// The face the button draws: the DecoratedBox inside the LipButton.
BoxDecoration face(WidgetTester tester) =>
    tester
            .widget<DecoratedBox>(
              find.descendant(
                of: find.byType(LipButton),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is DecoratedBox &&
                      w.decoration is BoxDecoration &&
                      (w.decoration as BoxDecoration).borderRadius != null,
                ),
              ),
            )
            .decoration
        as BoxDecoration;

/// How far the face is moved down (0 without a Transform).
double shift(WidgetTester tester) {
  final Finder t = find.descendant(
    of: find.byType(LipButton),
    matching: find.byType(Transform),
  );
  if (t.evaluate().isEmpty) return 0;
  return tester.widget<Transform>(t.first).transform.getTranslation().y;
}

void main() {
  for (final (String mode, ThemeData theme, FriendsheetPalette p) in [
    ('light', FriendsheetTheme.light, FriendsheetPalette.light),
    ('dark', FriendsheetTheme.dark, FriendsheetPalette.dark),
  ]) {
    group('$mode:', () {
      testWidgets(
        'filled: green face, a 4 dp lip in the lip colour, label in capitals',
        (tester) async {
          await pumpButton(tester, filled: true, theme: theme);
          final BoxDecoration d = face(tester);
          expect(d.color, p.primary);
          expect(d.border, isNull);
          expect(d.boxShadow, hasLength(1));
          expect(d.boxShadow!.single.color, p.primaryLip);
          expect(d.boxShadow!.single.offset, const Offset(0, LipButton.lip));
          expect(d.boxShadow!.single.blurRadius, 0);
          expect(find.text(label.toUpperCase()), findsOneWidget);
          expect(shift(tester), 0);
        },
      );

      testWidgets(
        'outlined: background face, tile frame and tile lip, green label',
        (tester) async {
          await pumpButton(tester, filled: false, theme: theme);
          final BoxDecoration d = face(tester);
          expect(d.color, p.background);
          expect((d.border! as Border).bottom.color, p.tileBorder);
          expect(d.boxShadow!.single.color, p.tileLip);
          final TextStyle style = tester
              .widget<RichText>(
                find.descendant(
                  of: find.byType(LipButton),
                  matching: find.byType(RichText),
                ),
              )
              .text
              .style!;
          expect(style.color, p.primary);
        },
      );

      testWidgets(
        'pressed: the face goes down by the lip and the lip is gone',
        (tester) async {
          await pumpButton(tester, filled: true, theme: theme);
          final TestGesture g = await tester.startGesture(
            tester.getCenter(find.byType(LipButton)),
          );
          await tester.pump(const Duration(milliseconds: 150));
          expect(shift(tester), LipButton.lip);
          expect(face(tester).boxShadow, isNull);
          await g.up();
          await tester.pump();
          expect(shift(tester), 0);
          expect(face(tester).boxShadow, hasLength(1));
        },
      );

      testWidgets(
        'animations off: no movement — filled darkens, outlined frame turns to the outline',
        (tester) async {
          await pumpButton(tester, filled: true, theme: theme, still: true);
          TestGesture g = await tester.startGesture(
            tester.getCenter(find.byType(LipButton)),
          );
          await tester.pump(const Duration(milliseconds: 150));
          expect(shift(tester), 0);
          expect(
            face(tester).color,
            Color.alphaBlend(p.text.withValues(alpha: 0.12), p.primary),
          );
          expect(face(tester).boxShadow, hasLength(1));
          await g.up();

          await pumpButton(tester, filled: false, theme: theme, still: true);
          g = await tester.startGesture(
            tester.getCenter(find.byType(LipButton)),
          );
          await tester.pump(const Duration(milliseconds: 150));
          expect(shift(tester), 0);
          expect(face(tester).color, p.background);
          expect((face(tester).border! as Border).bottom.color, p.outline);
          await g.up();
        },
      );

      testWidgets('disabled: grey face, no lip, grey label, no action', (
        tester,
      ) async {
        for (final bool filled in [true, false]) {
          await pumpButton(
            tester,
            filled: filled,
            theme: theme,
            enabled: false,
          );
          final BoxDecoration d = face(tester);
          expect(d.color, p.off);
          expect(d.boxShadow, isNull);
          expect(d.border, isNull);
          await tester.tap(find.byType(LipButton), warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 150));
          expect(shift(tester), 0);
        }
      });

      testWidgets(
        'keyboard focus draws a 3 dp frame: on-green on the filled, text colour on the outlined',
        (tester) async {
          for (final bool filled in [true, false]) {
            await pumpButton(tester, filled: filled, theme: theme);
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
            final Border b = face(tester).border! as Border;
            expect(b.bottom.color, filled ? p.onPrimary : p.text);
            expect(b.bottom.width, 3);
          }
        },
      );
    });
  }

  testWidgets('the screen reader gets the label as written, not in capitals', (
    tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await pumpButton(tester, filled: true);
    expect(find.bySemanticsLabel(label), findsOneWidget);
    expect(find.bySemanticsLabel(label.toUpperCase()), findsNothing);
    handle.dispose();
  });

  testWidgets(
    'a tap calls onPressed once; the touch target is ≥ 48 dp and labelled',
    (tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      int taps = 0;
      await pumpButton(tester, filled: true, onPressed: () => taps++);
      await tester.tap(find.byType(LipButton));
      await tester.pump();
      expect(taps, 1);
      expect(
        tester.getSize(find.byType(TextButton)).height,
        greaterThanOrEqualTo(48),
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    },
  );

  testWidgets(
    'the lip is not clipped away (step 0: a button with a background builder clips by default)',
    (tester) async {
      await pumpButton(tester, filled: true);
      expect(
        tester
            .widget<TextButton>(
              find.descendant(
                of: find.byType(LipButton),
                matching: find.byType(TextButton),
              ),
            )
            .clipBehavior,
        Clip.none,
      );
      // Room for the lip below the button, so it never touches what follows.
      expect(
        tester.getSize(find.byType(LipButton)).height -
            tester.getSize(find.byType(TextButton)).height,
        LipButton.lip,
      );
    },
  );
}
