import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/friendsheet_app.dart';

// ISSUE-002 AC-2: the empty app starts and shows its name. The look comes with ISSUE-008; until then
// Flutter's light and dark themes, chosen by the phone's setting.
void main() {
  testWidgets('FriendsheetApp starts with its name on the screen', (
    tester,
  ) async {
    await tester.pumpWidget(const FriendsheetApp());

    expect(find.byType(Scaffold), findsOneWidget);
    expect(find.text('Friendsheet'), findsOneWidget);
  });

  testWidgets(
    'light and dark themes, the dark one when the phone is in dark mode',
    (tester) async {
      await tester.pumpWidget(const FriendsheetApp());
      final MaterialApp app = tester.widget(find.byType(MaterialApp));
      expect(app.theme!.brightness, Brightness.light);
      expect(app.darkTheme!.brightness, Brightness.dark);
      expect(app.themeMode, ThemeMode.system);
      expect(
        Theme.of(tester.element(find.byType(Scaffold))).brightness,
        Brightness.light,
      );

      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pumpAndSettle();

      expect(
        Theme.of(tester.element(find.byType(Scaffold))).brightness,
        Brightness.dark,
      );
    },
  );

  for (final Brightness brightness in Brightness.values) {
    testWidgets('accessibility guidelines hold in ${brightness.name} mode', (
      tester,
    ) async {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final SemanticsHandle semantics = tester.ensureSemantics();
      await tester.pumpWidget(const FriendsheetApp());
      await tester.pumpAndSettle();

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      semantics.dispose();
    });
  }
}
