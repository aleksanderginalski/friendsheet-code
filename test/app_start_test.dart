import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/data_state_screen.dart';
import 'package:friendsheet/app/friendsheet_app.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';

import 'support/database_helpers.dart';
import 'support/fake_documents.dart';

// ISSUE-002 AC-2: the app starts and shows its name; the look comes with ISSUE-008, until then Flutter's light and
// dark themes, chosen by the phone's setting. ISSUE-005: the database comes from main.dart, and the ⋮ menu of the start
// screen leads to "Stan danych" (decision D1 = A).
void main() {
  late FriendsheetDatabase db;
  late Directory dir;
  setUp(() async {
    db = memoryDatabase();
    dir = await Directory.systemTemp.createTemp('friendsheet_start_');
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Widget app() => FriendsheetApp(
    database: db,
    location: DataLocation.inDirectory(dir),
    documents: FakeCopyDocuments(),
    cacheDirectory: () async => dir,
  );

  testWidgets('FriendsheetApp starts with its name on the screen', (
    tester,
  ) async {
    await tester.pumpWidget(app());

    expect(find.byType(Scaffold), findsOneWidget);
    expect(find.text('Friendsheet'), findsOneWidget);
  });

  testWidgets(
    'light and dark themes, the dark one when the phone is in dark mode',
    (tester) async {
      await tester.pumpWidget(app());
      final MaterialApp materialApp = tester.widget(find.byType(MaterialApp));
      expect(materialApp.theme!.brightness, Brightness.light);
      expect(materialApp.darkTheme!.brightness, Brightness.dark);
      expect(materialApp.themeMode, ThemeMode.system);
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

  testWidgets('⋮ → "Stan danych" opens the screen (D1 = A)', (tester) async {
    await tester.pumpWidget(app());
    expect(find.byTooltip('Więcej'), findsOneWidget);

    await tester.tap(find.byTooltip('Więcej'));
    await tester.pumpAndSettle();
    expect(find.text('Stan danych'), findsOneWidget);

    await tester.tap(find.text('Stan danych'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(DataStateScreen), findsOneWidget);
    expect(find.text('Dane w aplikacji'), findsOneWidget);
  });

  for (final Brightness brightness in Brightness.values) {
    testWidgets('accessibility guidelines hold in ${brightness.name} mode', (
      tester,
    ) async {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final SemanticsHandle semantics = tester.ensureSemantics();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));

      // The open menu too.
      await tester.tap(find.byTooltip('Więcej'));
      await tester.pumpAndSettle();
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      semantics.dispose();
    });
  }
}
