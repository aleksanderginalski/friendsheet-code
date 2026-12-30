import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/lip_button.dart';

// ISSUE-006: screen helpers shared by the backup's widget tests (the same as in data_state_screen_test.dart).

/// 1080 × 2400 at 420 dpi, the emulator the screens are checked on: 411 × 914 logical pixels.
void phone(WidgetTester tester, {Size size = const Size(1080, 2400)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

/// Lets real I/O (files, the database, isolates) run between frames until [done].
Future<void> until(
  WidgetTester tester,
  bool Function() done, {
  int rounds = 2000,
}) async {
  for (int i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
    if (done()) return;
  }
  final List<String> shown = [
    for (final Element e in find.byType(Text).evaluate())
      (e.widget as Text).data ?? (e.widget as Text).textSpan!.toPlainText(),
  ];
  fail('the screen never reached the expected state; it shows: $shown');
}

/// A few frames of real time, for I/O that should not change what is checked.
Future<void> settleIo(WidgetTester tester, {int rounds = 20}) async {
  for (int i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}

/// Scrolls the first list until [finder] is built and on screen.
Future<void> reveal(WidgetTester tester, Finder finder) async {
  final Finder list = find
      .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
      .first;
  if (finder.evaluate().isEmpty) {
    await tester.drag(list, const Offset(0, 20000));
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: list,
      maxScrolls: 100,
    );
  }
  await tester.ensureVisible(finder);
  for (int i = 0; i < 5; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

/// A style D button by its label as written in the code (ISSUE-008, `lib/app/lip_button.dart`): the screen shows the
/// label in capitals, the screen reader gets it as written. [startsWith] for labels that end in a day.
Finder findButton(String label, {bool startsWith = false}) =>
    find.byWidgetPredicate(
      (w) =>
          w is LipButton &&
          (startsWith ? w.label.startsWith(label) : w.label == label),
      description: 'LipButton "$label"',
    );

/// A text field by its hint, also once something is typed: the hint then leaves the screen (ISSUE-033).
Finder findField(String hint) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == hint,
  description: 'TextField with the hint "$hint"',
);

/// Every text on screen, rich texts as plain text.
List<String> textsOnScreen() => [
  for (final Element e in find.byType(Text, skipOffstage: false).evaluate())
    (e.widget as Text).data ?? (e.widget as Text).textSpan!.toPlainText(),
];

/// Touch targets ≥ 48 dp, labels, text contrast, and every enabled button has a tap action.
Future<void> expectTouchAndContrast(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  await expectLater(tester, meetsGuideline(textContrastGuideline));
  int buttons = 0;
  void visit(SemanticsNode node) {
    final SemanticsData data = node.getSemanticsData();
    if (data.flagsCollection.isButton &&
        data.flagsCollection.isEnabled == Tristate.isTrue) {
      buttons++;
      expect(
        data.hasAction(SemanticsAction.tap),
        isTrue,
        reason: 'a button without a tap action: ${data.label}',
      );
    }
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(tester.getSemantics(find.byType(Scaffold).first));
  expect(buttons, greaterThan(0));
}

/// The app's typeface in a widget test. Without it every glyph is a square of the font size, so nothing about a width —
/// what fits, what is cut — says anything about the phone.
Future<void> loadNunito() async {
  final FontLoader loader = FontLoader('Nunito');
  for (final String file in [
    'Regular',
    'SemiBold',
    'Bold',
    'ExtraBold',
    'Black',
  ]) {
    loader.addFont(rootBundle.load('assets/fonts/Nunito-$file.ttf'));
  }
  await loader.load();
}
