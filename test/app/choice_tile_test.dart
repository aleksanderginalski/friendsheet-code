import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/choice_tile.dart';
import 'package:friendsheet/app/theme.dart';

// ISSUE-009 condition 6: the choice tile of style D (vault 05_DESIGN/brand/style.md → Spacing and shapes;
// 05_DESIGN/nowe-spotkanie.md → Style rules applied): the lip that presses in, still with animations off, the chosen
// state with a ✓ (never the colour alone), the keyboard focus frame 2 dp inside the edge, 48 dp to touch.

void main() {
  Widget host(Widget tile, {bool still = false, ThemeData? theme}) =>
      MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: MaterialApp(
          theme: theme ?? FriendsheetTheme.light,
          home: Scaffold(body: Center(child: tile)),
        ),
      );

  Iterable<BoxDecoration> faces(WidgetTester tester) => tester
      .widgetList<DecoratedBox>(
        find.descendant(
          of: find.byType(ChoiceTile),
          matching: find.byType(DecoratedBox),
        ),
      )
      .map((d) => d.decoration)
      .whereType<BoxDecoration>();

  BoxDecoration face(WidgetTester tester) => faces(tester).firstWhere(
    (d) =>
        d.borderRadius ==
        const BorderRadius.all(Radius.circular(ChoiceTile.radius)),
  );

  Finder moved() => find.descendant(
    of: find.byType(ChoiceTile),
    matching: find.byWidgetPredicate(
      (w) => w is Transform && w.transform.getTranslation().y == ChoiceTile.lip,
    ),
  );

  testWidgets(
    'not chosen: the background face, the tile frame and a 4 dp lip; no ✓',
    (tester) async {
      await tester.pumpWidget(host(ChoiceTile(label: 'Wczoraj', onTap: () {})));
      const FriendsheetPalette p = FriendsheetPalette.light;
      final BoxDecoration d = face(tester);
      expect(d.color, p.background);
      expect((d.border! as Border).top.color, p.tileBorder);
      expect(d.boxShadow!.single.offset, const Offset(0, ChoiceTile.lip));
      expect(d.boxShadow!.single.color, p.tileLip);
      expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
    },
  );

  testWidgets(
    'chosen: the blue face, frame and lip, and a ✓ on the right — the colour is never alone',
    (tester) async {
      await tester.pumpWidget(
        host(ChoiceTile(label: 'Dziś', selected: true, onTap: () {})),
      );
      const FriendsheetPalette p = FriendsheetPalette.light;
      final BoxDecoration d = face(tester);
      expect(d.color, p.selected);
      expect((d.border! as Border).top.color, p.selectedBorder);
      expect(d.boxShadow!.single.color, p.selectedBorder);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      expect(
        tester.getCenter(find.byIcon(Icons.check_circle_rounded)).dx,
        greaterThan(tester.getCenter(find.text('Dziś')).dx),
        reason:
            '✓ after the label (the avatar or initial keeps its place before it)',
      );
    },
  );

  testWidgets(
    'pressed: moves down by the lip and the lip is gone; with animations off it does not move',
    (tester) async {
      await tester.pumpWidget(host(ChoiceTile(label: 'Kawa', onTap: () {})));
      TestGesture g = await tester.startGesture(
        tester.getCenter(find.text('Kawa')),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(moved(), findsOneWidget);
      expect(face(tester).boxShadow, isNull);
      await g.up();
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        host(ChoiceTile(label: 'Kawa', onTap: () {}), still: true),
      );
      g = await tester.startGesture(tester.getCenter(find.text('Kawa')));
      await tester.pump(const Duration(milliseconds: 50));
      expect(moved(), findsNothing);
      expect(
        (face(tester).border! as Border).top.color,
        FriendsheetPalette.light.outline,
        reason: 'the frame darkens instead',
      );
      await g.up();
    },
  );

  for (final bool selected in [false, true]) {
    testWidgets(
      'keyboard focus (${selected ? 'chosen' : 'not chosen'}): a 3 dp frame in the label colour, 2 dp inside the edge',
      (tester) async {
        await tester.pumpWidget(
          host(ChoiceTile(label: 'Kino', selected: selected, onTap: () {})),
        );
        expect(
          faces(tester).where((d) => (d.border as Border?)?.top.width == 3),
          isEmpty,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        final BoxDecoration ring = faces(
          tester,
        ).singleWhere((d) => (d.border as Border?)?.top.width == 3);
        const FriendsheetPalette p = FriendsheetPalette.light;
        expect(
          (ring.border! as Border).top.color,
          selected ? p.onSelected : p.text,
        );
        final Rect outer = tester.getRect(
          find.descendant(
            of: find.byType(ChoiceTile),
            matching: find.byWidgetPredicate(
              (w) => w is DecoratedBox && w.decoration == face(tester),
            ),
          ),
        );
        final Rect inner = tester.getRect(
          find.descendant(
            of: find.byType(ChoiceTile),
            matching: find.byWidgetPredicate(
              (w) => w is DecoratedBox && w.decoration == ring,
            ),
          ),
        );
        expect(inner.left - outer.left, 4, reason: '2 dp frame + 2 dp gap');
        expect(outer.bottom - inner.bottom, 4);
      },
    );
  }

  testWidgets(
    'the screen reader: the label given, "selected", a button with a tap and the hint',
    (tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        host(
          ChoiceTile(
            label: 'Testyna W.',
            semanticsLabel: 'Testyna Wymyślińska',
            selected: true,
            tapHint: 'usunąć',
            leading: const InitialDisc(id: 1, text: 'Testyna'),
            trailing: const Text('· nowa'),
            onTap: () {},
          ),
        ),
      );
      final SemanticsData d = tester
          .getSemantics(
            find.descendant(
              of: find.byType(ChoiceTile),
              matching: find.byType(MergeSemantics),
            ),
          )
          .getSemanticsData();
      expect(
        d.label,
        'Testyna Wymyślińska',
        reason: 'not the initial, not "· nowa", not the short name',
      );
      expect(d.flagsCollection.isSelected, Tristate.isTrue);
      expect(d.flagsCollection.isButton, isTrue);
      expect(d.hasAction(SemanticsAction.tap), isTrue);
      expect(
        tester.getSemantics(
          find.descendant(
            of: find.byType(ChoiceTile),
            matching: find.byType(MergeSemantics),
          ),
        ),
        matchesSemantics(
          onTapHint: 'usunąć',
          isSelected: true,
          hasSelectedState: true,
          isButton: true,
          hasTapAction: true,
          hasFocusAction: true,
          isFocusable: true,
          hasEnabledState: true,
          isEnabled: true,
          label: 'Testyna Wymyślińska',
        ),
      );
      semantics.dispose();
    },
  );

  for (final (String mode, ThemeData theme) in [
    ('light', FriendsheetTheme.light),
    ('dark', FriendsheetTheme.dark),
  ]) {
    testWidgets('48 dp to touch, labelled, contrast — $mode', (tester) async {
      await tester.pumpWidget(
        host(
          Wrap(
            children: [
              ChoiceTile(label: 'Dziś', selected: true, onTap: () {}),
              ChoiceTile(label: 'Wczoraj', onTap: () {}),
              ChoiceTile(label: 'Wszyscy (3)', accent: true, onTap: () {}),
            ],
          ),
          theme: theme,
        ),
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    });
  }

  testWidgets(
    'the initial disc: white letter of the name, the colour in turn by id, also for a new (negative) id',
    (tester) async {
      await tester.pumpWidget(
        host(
          const Row(
            children: [
              InitialDisc(id: 9, text: 'łżyna'),
              InitialDisc(id: -1, text: 'Wymyślek'),
            ],
          ),
        ),
      );
      expect(find.text('Ł'), findsOneWidget);
      expect(find.text('W'), findsOneWidget);
      expect(FriendsheetPalette.discOf(9), FriendsheetPalette.discs[1]);
      expect(FriendsheetPalette.discOf(-1), FriendsheetPalette.discs[1]);
    },
  );
}
