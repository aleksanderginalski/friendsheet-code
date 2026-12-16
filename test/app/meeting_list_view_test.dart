import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/choice_tile.dart';
import 'package:friendsheet/app/meeting_screen.dart';
import 'package:friendsheet/app/new_meeting_screen.dart';
import 'package:friendsheet/app/start_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/screen_helpers.dart' hide reveal;

// ISSUE-010, the list of meetings on the start screen (vault 05_DESIGN/lista-spotkan.md; D1 = E2, D2 = L1, D3 = U1):
// condition 1 (the list), 2 (search by name and by person), 5 (deletion with "Cofnij" — the bar, its time, the screen
// reader) and 8 (touch, contrast, 200 %). Only made-up people.

const String nb = ' ';

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
  });
  tearDown(() => db.close());

  Widget app({ThemeData? theme}) => MaterialApp(
    theme: theme ?? FriendsheetTheme.light,
    home: StartScreen(
      database: db,
      clock: () => fixtureNow,
      dataStateScreen: (_) => const Scaffold(body: Text('Stan danych — ekran')),
      newMeetingScreen: (_) =>
          const Scaffold(body: Text('Nowe spotkanie — ekran')),
      meetingScreen: (id) => MeetingScreen(
        database: db,
        meetingId: id,
        clock: () => fixtureNow,
        editScreen: (details) => NewMeetingScreen(
          database: db,
          editing: details,
          clock: () => fixtureNow.toLocal(),
        ),
      ),
    ),
  );

  Future<void> open(WidgetTester tester, {ThemeData? theme}) async {
    phone(tester);
    await tester.pumpWidget(app(theme: theme));
    await until(
      tester,
      () => textsOnScreen().any((t) => t.endsWith('dzienniku')),
    );
    await settleIo(tester);
  }

  /// Scrolls the list (a CustomScrollView) until [finder] is built and on screen.
  Future<void> reveal(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 50,
    );
    await tester.pumpAndSettle();
  }

  final Finder field = find.widgetWithText(
    TextField,
    'Szukaj: nazwa albo osoba',
  );
  Finder row(String name) => find.text(name);
  double top(WidgetTester tester, String name) =>
      tester.getTopLeft(find.text(name)).dy;

  group('condition 1: the list on the start screen', () {
    testWidgets(
      'every meeting from the newest, the planned one first; day, notes and people in each row',
      (tester) async {
        await open(tester);
        expect(find.text('6${nb}spotkań w${nb}dzienniku'), findsOneWidget);
        final List<String> order = [
          'Wyjazd na Zmyślony Szczyt',
          'Kawa z Testyną',
          // Shown without the space the import kept at its start (przegląd `ui`).
          'Spacer z Łżyną',
          'Obiad u Przykładka',
        ];
        for (int i = 1; i < order.length; i++) {
          expect(
            top(tester, order[i]),
            greaterThan(top(tester, order[i - 1])),
            reason: '${order[i]} below ${order[i - 1]}',
          );
        }
        expect(find.text('2026-11-03 · 1${nb}notatka'), findsOneWidget);
        expect(find.text('Testyna Z., Testyna W.'), findsOneWidget);
        expect(find.text('Kwiecień 2027 · 1'), findsOneWidget);
        expect(find.text('Grudzień 2026 · 2'), findsOneWidget);
        await reveal(tester, row('Planszówki u Testyny'));
        expect(find.text('2009-06-12 · 2${nb}notatki'), findsOneWidget);
        await reveal(tester, row('Bez osób, tak z importu'));
        expect(find.text('bez osób'), findsOneWidget);
      },
      skip: false,
    );

    testWidgets(
      'the reader gets a whole row as one button: name, day, notes, full names',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await open(tester);
        expect(
          find.bySemanticsLabel(
            'Obiad u Przykładka, 2026-11-03, 1 notatka, Przykładek Zmyślony',
          ),
          findsOneWidget,
        );
        semantics.dispose();
      },
    );
  });

  group('condition 2: search by name and by person', () {
    testWidgets(
      'letters suggest people with their meetings; a person becomes the filter and the field stays active',
      (tester) async {
        await open(tester);
        await tester.tap(field);
        await tester.pumpAndSettle();
        await tester.enterText(field, 'tes');
        await tester.pumpAndSettle();
        expect(find.text('Osoby'), findsOneWidget);
        expect(find.text('Testyna Wymyślińska'), findsOneWidget);
        expect(
          find.text('Żartomir Testowy'),
          findsNothing,
          reason: 'only people with meetings',
        );
        expect(find.textContaining('Spotkania · '), findsOneWidget);

        await tester.tap(find.text('Testyna Wymyślińska'));
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is ChoiceTile &&
                w.selected &&
                w.label == 'Testyna Wymyślińska · 3',
          ),
          findsOneWidget,
        );
        expect(find.text('3 spotkania'), findsOneWidget);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'szukaj');
        expect(row('Obiad u Przykładka'), findsNothing);

        await tester.enterText(field, 'plansz');
        await tester.pumpAndSettle();
        expect(find.text('1 spotkanie'), findsOneWidget);
        expect(row('Planszówki u Testyny'), findsOneWidget);
        expect(row('Kawa z Testyną'), findsNothing);
      },
    );

    testWidgets(
      'with people suggested, the number found stands with "Spotkania" and is announced',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await open(tester);
        await tester.enterText(field, 'tes');
        await tester.pumpAndSettle();
        final SemanticsNode node = tester.getSemantics(
          find.textContaining('Spotkania · '),
        );
        expect(node.flagsCollection.isLiveRegion, isTrue);
        expect(node.flagsCollection.isHeader, isTrue);
        semantics.dispose();
      },
    );

    testWidgets('by name alone: Polish letters folded, words in any order', (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(field, 'szczyt zmysl');
      await tester.pumpAndSettle();
      expect(row('Wyjazd na Zmyślony Szczyt'), findsOneWidget);
      expect(row('Kawa z Testyną'), findsNothing);
    });

    testWidgets('no results say what was looked for — with a person too', (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(field, 'xyz');
      await tester.pumpAndSettle();
      expect(find.text('Nic nie pasuje do „xyz”.'), findsOneWidget);
      await tester.enterText(field, 'lzy');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Łżyna Zmyślona'));
      await tester.pumpAndSettle();
      await tester.enterText(field, 'xyz');
      await tester.pumpAndSettle();
      expect(
        find.text('Nic nie pasuje do „xyz” wśród spotkań tej osoby.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'system "back" clears the text first, then the filter, then leaves',
      (tester) async {
        await open(tester);
        await tester.enterText(field, 'lzy');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Łżyna Zmyślona'));
        await tester.pumpAndSettle();
        await tester.enterText(field, 'spacer');
        await tester.pumpAndSettle();
        final NavigatorState nav = tester.state(find.byType(Navigator));
        expect(find.text('1 spotkanie'), findsOneWidget);
        await nav.maybePop();
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        expect(find.text('2 spotkania'), findsOneWidget);
        await nav.maybePop();
        await tester.pumpAndSettle();
        expect(find.byType(ChoiceTile), findsNothing);
        expect(row('Kawa z Testyną'), findsOneWidget);
      },
    );

    testWidgets(
      'a person on the meeting\'s screen leads back to the list of their meetings',
      (tester) async {
        await open(tester);
        await tester.tap(row('Kawa z Testyną'));
        await until(tester, () => textsOnScreen().contains('Co robiliście?'));
        await tester.pumpAndSettle();
        await settleIo(tester);
        await tester.tap(find.text('Testyna Wymyślińska'));
        await until(
          tester,
          () => textsOnScreen().contains('Testyna Wymyślińska · 3'),
        );
        await settleIo(tester);
        expect(row('Obiad u Przykładka'), findsNothing);
        expect(row('Wyjazd na Zmyślony Szczyt'), findsOneWidget);
      },
    );
  });

  group('condition 5: deletion with "Cofnij" (D3 = U1)', () {
    Future<void> deletePlanszowki(WidgetTester tester) async {
      await reveal(tester, row('Planszówki u Testyny'));
      await tester.tap(row('Planszówki u Testyny'));
      await until(tester, () => textsOnScreen().contains('Co robiliście?'));
      await tester.pumpAndSettle();
      await settleIo(tester);
      await tester.tap(find.byTooltip('Więcej').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usuń spotkanie'));
      await tester.pumpAndSettle();
      expect(find.text('Usunąć spotkanie?'), findsOneWidget);
      expect(
        find.text(
          '„Planszówki u Testyny” (2009-06-12) zniknie razem z${nb}2${nb}notatkami. Osoby i${nb}aktywności zostają '
          'w${nb}dzienniku.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Usuń'));
      await until(
        tester,
        () => textsOnScreen().contains('Usunięto „Planszówki u Testyny”.'),
      );
      // The meeting's screen gone and the bar fully in — its time starts now.
      await tester.pumpAndSettle();
    }

    testWidgets(
      'the window says what goes; the list loses the meeting; "Cofnij" puts it back, the same data',
      (tester) async {
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await open(tester);
        await deletePlanszowki(tester);
        expect(find.text('5${nb}spotkań w${nb}dzienniku'), findsOneWidget);
        expect(row('Planszówki u Testyny'), findsNothing);
        await tester.tap(find.text('Cofnij'));
        await until(
          tester,
          () => textsOnScreen().contains('6${nb}spotkań w${nb}dzienniku'),
        );
        await settleIo(tester);
        // The bar of "Cofnij" goes out first, then this one comes in.
        await tester.pumpAndSettle();
        expect(find.text('Przywrócono spotkanie.'), findsOneWidget);
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
      },
    );

    testWidgets('"Zostaw" deletes nothing', (tester) async {
      final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
      await open(tester);
      await tester.tap(row('Kawa z Testyną'));
      await until(tester, () => textsOnScreen().contains('Co robiliście?'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Więcej').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usuń spotkanie'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          '„Kawa z Testyną” (2026-12-14) zniknie. Osoby i${nb}aktywności zostają w${nb}dzienniku.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Zostaw'));
      await settleIo(tester);
      expect(find.text('Co robiliście?'), findsOneWidget);
      expect(await tester.runAsync(() => fingerprintOf(db)), before);
    });

    testWidgets(
      '"Cofnij" that cannot put the meeting back says where it is, and waits for "OK"',
      (tester) async {
        await open(tester);
        await deletePlanszowki(tester);
        // The same id taken meanwhile: the restore must fail and write nothing.
        await tester.runAsync(
          () => db.customStatement(
            'INSERT INTO meetings (id, name, day, weight, created_at, updated_at) VALUES '
            "(${M.planszowki}, 'Wymyślone w międzyczasie', '2026-12-16', 3, "
            "'2026-12-16T10:00:00.000000Z', '2026-12-16T10:00:00.000000Z')",
          ),
        );
        await tester.tap(find.text('Cofnij'));
        // The failed restore (real I/O), then the bar of "Cofnij" goes out and this one comes in (fake time).
        for (
          int i = 0;
          i < 20 &&
              !textsOnScreen().any(
                (t) => t.startsWith('Nie udało się przywrócić spotkania.'),
              );
          i++
        ) {
          await settleIo(tester, rounds: 5);
          await tester.pumpAndSettle();
        }
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Nie udało się przywrócić spotkania. Jest w${nb}kopii: ⋮ → Odtwórz z${nb}kopii.',
          ),
          findsOneWidget,
        );
        expect(find.text('OK'), findsOneWidget);
      },
    );

    testWidgets('the bar goes by itself after 4 s', (tester) async {
      await open(tester);
      await deletePlanszowki(tester);
      await tester.pump(const Duration(milliseconds: 3500));
      expect(find.text('Cofnij'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Cofnij'), findsNothing);
    });

    testWidgets(
      'with a screen reader the bar stays until it is touched (SC 2.2.1)',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(accessibleNavigation: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await open(tester);
        await deletePlanszowki(tester);
        await tester.pump(const Duration(seconds: 30));
        await tester.pumpAndSettle();
        expect(find.text('Cofnij'), findsOneWidget);
      },
    );

    testWidgets(
      '"Czas na działanie" longer than 4 s: the bar stays that long',
      (tester) async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('com.friendsheet.journal/accessibility'),
          (call) async => 10000,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('com.friendsheet.journal/accessibility'),
            null,
          ),
        );
        await open(tester);
        await deletePlanszowki(tester);
        await tester.pump(const Duration(seconds: 7));
        expect(find.text('Cofnij'), findsOneWidget);
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.text('Cofnij'), findsNothing);
      },
    );
  });

  group('condition 8: touch, contrast, large text', () {
    for (final (String mode, ThemeData theme) in [
      ('light', FriendsheetTheme.light),
      ('dark', FriendsheetTheme.dark),
    ]) {
      testWidgets('$mode: the list, and the list with a person filter', (
        tester,
      ) async {
        await open(tester, theme: theme);
        await expectTouchAndContrast(tester);
        await tester.enterText(field, 'lzy');
        await tester.pumpAndSettle();
        await expectTouchAndContrast(tester);
        await tester.tap(find.text('Łżyna Zmyślona'));
        await tester.pumpAndSettle();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await expectTouchAndContrast(tester);
      });
    }

    testWidgets('200 % text: nothing overflows, the rows grow', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester);
      expect(tester.takeException(), isNull);
      await tester.enterText(field, 'tes');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
