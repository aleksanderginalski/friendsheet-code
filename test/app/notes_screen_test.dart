import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/meeting_screen.dart';
import 'package:friendsheet/app/new_meeting_screen.dart';
import 'package:friendsheet/app/start_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/screen_helpers.dart';

// ISSUE-011, notes written later (vault 05_DESIGN/spotkanie.md #P6–#P16, #P8n; lista-spotkan.md #6a; D1 = B2,
// D2 = W1, D3 = a, D4 = 7 days): condition 1 ("Dopisz" on the start screen, 2 taps and 1 typing to a saved note),
// 2 (added later), 3 (corrected), 4 (deleted with the window and "Cofnij") and 8 (touch, contrast, 200 %). Only
// made-up people and notes.

const String nb = ' ';

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
  });
  tearDown(() => db.close());

  Future<List<String>> storedNotes(WidgetTester tester, int meeting) async => [
    for (final r in (await tester.runAsync(
      () => rows(
        db,
        'SELECT content FROM notes WHERE meeting_id = ? ORDER BY position',
        [meeting],
      ),
    ))!)
      r['content']! as String,
  ];

  Widget meetingScreen(int id) => MeetingScreen(
    database: db,
    meetingId: id,
    clock: () => fixtureNow,
    editScreen: (details) => NewMeetingScreen(
      database: db,
      editing: details,
      clock: () => fixtureNow.toLocal(),
    ),
  );

  Future<void> openMeeting(
    WidgetTester tester,
    int id, {
    ThemeData? theme,
  }) async {
    phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? FriendsheetTheme.light,
        home: meetingScreen(id),
      ),
    );
    await until(tester, () => textsOnScreen().contains('Co robiliście?'));
    await tester.pumpAndSettle();
  }

  Future<void> openStart(WidgetTester tester, {ThemeData? theme}) async {
    phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? FriendsheetTheme.light,
        home: StartScreen(
          database: db,
          clock: () => fixtureNow,
          dataStateScreen: (_) => const Scaffold(body: Text('Stan danych')),
          newMeetingScreen: (_) => const Scaffold(body: Text('Nowe')),
          meetingScreen: meetingScreen,
        ),
      ),
    );
    await until(
      tester,
      () => textsOnScreen().any((t) => t.endsWith('dzienniku')),
    );
    await settleIo(tester);
  }

  Finder note(String label) => find.bySemanticsLabel(label);
  final Finder sheetField = find.descendant(
    of: find.byType(BottomSheet),
    matching: find.byType(TextField),
  );
  LipButton save(WidgetTester tester) =>
      tester.widget<LipButton>(findButton('Zapisz notatkę'));

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  group('the meeting\'s screen: notes as panels (#P6, #P6a)', () {
    testWidgets(
      'each note a button "Notatka N z M: …"; "Dopisz notatkę" under them',
      (tester) async {
        await openMeeting(tester, M.planszowki);
        expect(
          note('Notatka 1 z${nb}2: Wymyślona notatka: wygrała trzy razy.'),
          findsOneWidget,
        );
        expect(note('Notatka 2 z${nb}2: Druga notatka 🎲 ż'), findsOneWidget);
        expect(find.text('Dopisz notatkę'), findsOneWidget);
        expect(
          find.byIcon(Icons.edit_rounded),
          findsNWidgets(3),
        ); // "Popraw" and two notes
        expect(
          tester.getTopLeft(find.text('Dopisz notatkę')).dy,
          greaterThan(tester.getTopLeft(find.text('Druga notatka 🎲 ż')).dy),
        );
      },
    );
  });

  group('condition 2: a note added later on the meeting\'s screen', () {
    testWidgets(
      '"Dopisz notatkę" → the sheet with what and who, the field active → saved at the end',
      (tester) async {
        await openMeeting(tester, M.planszowki);
        await tapAndSettle(tester, find.text('Dopisz notatkę'));
        expect(
          find.text('Dopisz notatkę'),
          findsNWidgets(2),
        ); // the button and the sheet's title
        expect(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text('Planszówki u Testyny'),
          ),
          findsOneWidget,
        );
        expect(
          find.text('17${nb}lat temu · Testyna, Przykładek, Łżyna'),
          findsOneWidget,
        );
        expect(tester.testTextInput.isVisible, isTrue);
        expect(save(tester).onPressed, isNull);
        await tester.enterText(sheetField, '   ');
        await tester.pump();
        expect(save(tester).onPressed, isNull, reason: 'spaces only');
        await tester.enterText(sheetField, ' Wymyślona trzecia notatka ');
        await tester.pump();
        await tester.tap(findButton('Zapisz notatkę'));
        await until(
          tester,
          () => textsOnScreen().contains('Zapisano notatkę.'),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
        expect(
          note('Notatka 3 z${nb}3: Wymyślona trzecia notatka'),
          findsOneWidget,
        );
        expect(await storedNotes(tester, M.planszowki), [
          'Wymyślona notatka: wygrała trzy razy.',
          'Druga notatka 🎲 ż',
          'Wymyślona trzecia notatka',
        ]);
      },
    );

    testWidgets(
      'a meeting without notes: no "Bez notatki.", only "Dopisz notatkę"',
      (tester) async {
        await openMeeting(tester, M.bezOsob);
        expect(find.text('Bez notatki.'), findsNothing);
        expect(find.text('Dopisz notatkę'), findsOneWidget);
        await tapAndSettle(tester, find.text('Dopisz notatkę'));
        // Nobody at the meeting: the sheet says so.
        expect(find.text('15${nb}lat temu · bez osób'), findsOneWidget);
      },
    );
  });

  group('#P15: something typed is asked about before it is lost', () {
    testWidgets(
      '"Zamknij" with text → "Odrzucić notatkę?"; "Pisz dalej" keeps it, "Odrzuć" writes nothing',
      (tester) async {
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await openMeeting(tester, M.planszowki);
        await tapAndSettle(tester, find.text('Dopisz notatkę'));
        await tester.enterText(sheetField, 'Zmyślony szkic');
        await tester.pump();
        await tapAndSettle(tester, find.byTooltip('Zamknij'));
        expect(find.text('Odrzucić notatkę?'), findsOneWidget);
        expect(
          find.text('To, co wpisane, nie zostanie zapisane.'),
          findsOneWidget,
        );
        await tapAndSettle(tester, find.text('Pisz dalej'));
        expect(find.text('Zmyślony szkic'), findsOneWidget);
        // System "back" asks the same.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Odrzucić notatkę?'), findsOneWidget);
        await tapAndSettle(tester, find.text('Odrzuć'));
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.text('Co robiliście?'), findsOneWidget);
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
      },
    );

    testWidgets('nothing typed: closes at once, no question', (tester) async {
      await openMeeting(tester, M.planszowki);
      await tapAndSettle(tester, find.text('Dopisz notatkę'));
      await tapAndSettle(tester, find.byTooltip('Zamknij'));
      expect(find.text('Odrzucić notatkę?'), findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets(
      'the handle dragged down closes like "back": with text it asks',
      (tester) async {
        await openMeeting(tester, M.planszowki);
        await tapAndSettle(tester, find.text('Dopisz notatkę'));
        await tester.enterText(sheetField, 'Zmyślony szkic');
        await tester.pump();
        final Offset handle =
            tester.getTopLeft(find.byType(BottomSheet)) + const Offset(205, 14);
        await tester.dragFrom(handle, const Offset(0, 200));
        await tester.pumpAndSettle();
        expect(find.text('Odrzucić notatkę?'), findsOneWidget);
      },
    );

    testWidgets(
      'the drag zone is the handle and the title row (≥ 48 dp); "Zamknij" still taps (przegląd `ui`)',
      (tester) async {
        await openMeeting(tester, M.planszowki);
        await tapAndSettle(tester, find.text('Dopisz notatkę'));
        // From the title: nothing typed, the sheet closes without a question.
        await tester.drag(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.text('Dopisz notatkę'),
          ),
          const Offset(0, 200),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.text('Odrzucić notatkę?'), findsNothing);
        // The zone measured: from the sheet's top to the bottom of the title row.
        await tapAndSettle(tester, find.text('Dopisz notatkę'));
        final double zone =
            tester.getBottomLeft(find.byTooltip('Zamknij')).dy -
            tester.getTopLeft(find.byType(BottomSheet)).dy;
        expect(zone, greaterThanOrEqualTo(48));
        await tapAndSettle(tester, find.byTooltip('Zamknij'));
        expect(find.byType(BottomSheet), findsNothing);
      },
    );
  });

  group('condition 3: a note corrected', () {
    testWidgets(
      'a tap on the note → "Popraw notatkę" with its text; saved only after a change',
      (tester) async {
        await openMeeting(tester, M.planszowki);
        await tapAndSettle(
          tester,
          note('Notatka 1 z${nb}2: Wymyślona notatka: wygrała trzy razy.'),
        );
        expect(find.text('Popraw notatkę'), findsOneWidget);
        expect(find.text('Usuń notatkę'), findsOneWidget);
        expect(
          tester.widget<TextField>(sheetField).controller!.text,
          'Wymyślona notatka: wygrała trzy razy.',
        );
        expect(save(tester).onPressed, isNull, reason: 'nothing changed');
        await tester.enterText(sheetField, '');
        await tester.pump();
        expect(
          find.text(
            'Pusta notatka się nie zapisze. Żeby ją usunąć: „Usuń notatkę”.',
          ),
          findsOneWidget,
        );
        expect(save(tester).onPressed, isNull, reason: 'empty');
        await tester.enterText(sheetField, 'Wymyślona poprawka');
        await tester.pump();
        await tester.tap(findButton('Zapisz notatkę'));
        await until(
          tester,
          () => textsOnScreen().contains('Zapisano notatkę.'),
        );
        await tester.pumpAndSettle();
        expect(note('Notatka 1 z${nb}2: Wymyślona poprawka'), findsOneWidget);
        expect(await storedNotes(tester, M.planszowki), [
          'Wymyślona poprawka',
          'Druga notatka 🎲 ż',
        ]);
      },
    );
  });

  group('condition 4: a note deleted (D3 = a: the window, then "Cofnij" for 4 s)', () {
    Future<void> openDelete(WidgetTester tester) async {
      await openMeeting(tester, M.planszowki);
      await tapAndSettle(tester, note('Notatka 2 z${nb}2: Druga notatka 🎲 ż'));
      await tapAndSettle(tester, find.text('Usuń notatkę'));
      expect(find.text('Usunąć notatkę?'), findsOneWidget);
      expect(
        find.text(
          'Notatka zniknie z$nb„Planszówki u Testyny”. Spotkanie zostaje.',
        ),
        findsOneWidget,
      );
    }

    testWidgets(
      '"Usuń" → the bar; "Cofnij" → the note in its place, the same data',
      (tester) async {
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await openDelete(tester);
        await tester.tap(find.text('Usuń'));
        await until(
          tester,
          () => textsOnScreen().contains('Usunięto notatkę.'),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
        expect(
          note('Notatka 1 z${nb}1: Wymyślona notatka: wygrała trzy razy.'),
          findsOneWidget,
        );
        expect(await storedNotes(tester, M.planszowki), [
          'Wymyślona notatka: wygrała trzy razy.',
        ]);
        await tester.tap(find.text('Cofnij'));
        await until(
          tester,
          () => find
              .bySemanticsLabel('Notatka 2 z${nb}2: Druga notatka 🎲 ż')
              .evaluate()
              .isNotEmpty,
        );
        await settleIo(tester);
        await tester.pumpAndSettle();
        expect(find.text('Przywrócono notatkę.'), findsOneWidget);
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
      },
    );

    testWidgets(
      '"Cofnij" pressed on the list after the meeting closed: the row shows the note again, without "Dopisz" (przegląd `ui`)',
      (tester) async {
        // With a screen reader the bar waits — so this is the usual way, not a rare one.
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(accessibleNavigation: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await tester.runAsync(
          () => db.customStatement(
            "INSERT INTO notes (meeting_id, position, content) VALUES (${M.spacer}, 0, 'Zmyślona notatka')",
          ),
        );
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await openStart(tester);
        final Finder dopisz = find.bySemanticsLabel(
          'Dopisz notatkę do „Spacer z Łżyną”',
        );
        expect(dopisz, findsNothing);
        await tester.tap(find.text('Spacer z Łżyną'));
        await until(tester, () => textsOnScreen().contains('Co robiliście?'));
        await tester.pumpAndSettle();
        await tapAndSettle(tester, note('Notatka 1 z${nb}1: Zmyślona notatka'));
        await tapAndSettle(tester, find.text('Usuń notatkę'));
        await tester.tap(find.text('Usuń'));
        await until(
          tester,
          () => textsOnScreen().contains('Usunięto notatkę.'),
        );
        await tester.pumpAndSettle();
        await tester.pageBack();
        // The route's way out runs on fake time; until() does not move it (emulator-environment lessons).
        await tester.pumpAndSettle();
        await until(tester, () => dopisz.evaluate().isNotEmpty);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cofnij'));
        await until(tester, () => dopisz.evaluate().isEmpty);
        await settleIo(tester);
        await tester.pumpAndSettle();
        expect(find.text('2026-12-14 · 1${nb}notatka'), findsOneWidget);
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
      },
    );

    testWidgets('"Zostaw" deletes nothing; the sheet stays', (tester) async {
      final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
      await openDelete(tester);
      await tapAndSettle(tester, find.text('Zostaw'));
      expect(find.text('Popraw notatkę'), findsOneWidget);
      expect(await tester.runAsync(() => fingerprintOf(db)), before);
    });

    testWidgets(
      'the bar goes after 4 s; with a screen reader it stays (SC 2.2.1)',
      (tester) async {
        await openDelete(tester);
        await tester.tap(find.text('Usuń'));
        await until(
          tester,
          () => textsOnScreen().contains('Usunięto notatkę.'),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 3500));
        expect(find.text('Cofnij'), findsOneWidget);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.text('Cofnij'), findsNothing);
      },
    );

    testWidgets('with a screen reader the bar waits to be touched', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await openDelete(tester);
      await tester.tap(find.text('Usuń'));
      await until(tester, () => textsOnScreen().contains('Usunięto notatkę.'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.text('Cofnij'), findsOneWidget);
    });
  });

  group('condition 1: "Dopisz" on the start screen (D1 = B2, D4 = 7 days)', () {
    testWidgets(
      'only meetings without a note from the last 7 days; a target apart from the row',
      (tester) async {
        await openStart(tester);
        // fixtureToday 2026-12-16: the two meetings of 2026-12-14 have no note; the planned one and those with notes not.
        expect(
          find.bySemanticsLabel('Dopisz notatkę do „Spacer z Łżyną”'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('Dopisz notatkę do „Kawa z Testyną”'),
          findsOneWidget,
        );
        expect(find.text('Dopisz'), findsNWidgets(2));
      },
    );

    testWidgets(
      '2 taps and 1 typing to a saved note; the row loses "Dopisz", gains "1 notatka"',
      (tester) async {
        await openStart(tester);
        int taps = 0;
        await tester.tap(
          find.bySemanticsLabel('Dopisz notatkę do „Spacer z Łżyną”'),
        );
        taps++;
        await tester.pumpAndSettle();
        expect(find.text('Dopisz notatkę'), findsOneWidget);
        expect(find.text('2${nb}dni temu · Łżyna'), findsOneWidget);
        expect(
          tester.testTextInput.isVisible,
          isTrue,
          reason: 'the field is active at once',
        );
        await tester.enterText(sheetField, 'Wymyślona notatka ze spaceru');
        await tester.pump();
        await tester.tap(findButton('Zapisz notatkę'));
        taps++;
        await until(
          tester,
          () => textsOnScreen().contains('Zapisano notatkę.'),
        );
        await settleIo(tester);
        await tester.pumpAndSettle();
        expect(taps, 2);
        expect(
          find.bySemanticsLabel('Dopisz notatkę do „Spacer z Łżyną”'),
          findsNothing,
        );
        expect(
          find.bySemanticsLabel('Dopisz notatkę do „Kawa z Testyną”'),
          findsOneWidget,
        );
        expect(find.text('2026-12-14 · 1${nb}notatka'), findsOneWidget);
        expect(await storedNotes(tester, M.spacer), [
          'Wymyślona notatka ze spaceru',
        ]);
      },
    );

    testWidgets(
      '200 % text: "Dopisz" goes under the row\'s lines; nothing overflows',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await openStart(tester);
        final Finder dopisz = find.bySemanticsLabel(
          'Dopisz notatkę do „Kawa z Testyną”',
        );
        await tester.scrollUntilVisible(
          dopisz,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(dopisz).dy,
          greaterThan(tester.getBottomLeft(find.text('Kawa z Testyną')).dy),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('condition 8: touch, contrast, large text', () {
    for (final (String mode, ThemeData theme) in [
      ('light', FriendsheetTheme.light),
      ('dark', FriendsheetTheme.dark),
    ]) {
      testWidgets('$mode: the meeting with notes; the start with "Dopisz"', (
        tester,
      ) async {
        await openMeeting(tester, M.planszowki, theme: theme);
        await expectTouchAndContrast(tester);
        await openStart(tester, theme: theme);
        await expectTouchAndContrast(tester);
      });

      testWidgets('$mode: the sheet — targets and labels', (tester) async {
        await openMeeting(tester, M.planszowki, theme: theme);
        await tapAndSettle(
          tester,
          note('Notatka 1 z${nb}2: Wymyślona notatka: wygrała trzy razy.'),
        );
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      });
    }

    testWidgets('200 % text: the sheet does not overflow', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openMeeting(tester, M.planszowki);
      await tester.scrollUntilVisible(
        find.text('Dopisz notatkę'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tapAndSettle(tester, find.text('Dopisz notatkę'));
      await tester.enterText(
        sheetField,
        'Wymyślona\nnotatka\nw\nwielu\nliniach\nna\npróbę\nrozmiaru\ni\njeszcze',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(findButton('Zapisz notatkę'), findsOneWidget);
    });
  });
}
