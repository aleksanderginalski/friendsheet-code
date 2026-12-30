import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/activities/activity_writer.dart';
import 'package:friendsheet/app/activities_screen.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/screen_helpers.dart';

// ISSUE-014, the screen "Aktywności" (vault 05_DESIGN/aktywnosci.md #A1–#A11): conditions 1 (the tree, its numbers, the
// search), 2 and 3 (the sheet #A7: a repeated name, the parent, the icon), 4 (merging with the summary #A9 and
// "Cofnij"), 5 (deleting with the window and "Cofnij"; off with a reason — D1 = a) and 10 (touch, contrast, dark,
// 200 %). smallJournal: Jedzenie (cannot be chosen) → Kawa, Obiad; Gry → Planszówki; Spacer; Stare. Made-up names only.

const String nb = ' ';

void main() {
  late FriendsheetDatabase db;
  late int wolna;
  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
    wolna = await createActivity(
      db,
      'Wymyślona wolna',
      icon: 'walk',
      parentId: A.gry,
      now: fixtureNow,
    );
  });
  tearDown(() => db.close());

  Future<void> open(
    WidgetTester tester, {
    ThemeData? theme,
    double textScale = 1,
    Size size = const Size(1080, 2400),
  }) async {
    phone(tester, size: size);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: MaterialApp(
          theme: theme ?? FriendsheetTheme.light,
          home: ActivitiesScreen(database: db, clock: () => fixtureNow),
        ),
      ),
    );
    await until(
      tester,
      () => textsOnScreen().any((t) => t.endsWith('aktywności')),
    );
    await tester.pumpAndSettle();
  }

  Finder node(String label) => find.bySemanticsLabel(label);
  Finder inSheet(Finder f) =>
      find.descendant(of: find.byType(BottomSheet), matching: f);
  Future<void> tapNode(WidgetTester tester, String label) async {
    await reveal(tester, node(label));
    await tester.tap(node(label));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'condition 1: the tree — two levels, numbers, "nie do wyboru", the search',
    (tester) async {
      await open(tester);
      expect(find.text('8${nb}aktywności'), findsOneWidget);
      for (final String label in [
        'Gry, 2${nb}podrzędne, 1${nb}spotkanie',
        'Planszówki, w: Gry, 1${nb}spotkanie',
        'Wymyślona wolna, w: Gry, bez spotkań',
        'Jedzenie, 2${nb}podrzędne, 3${nb}spotkania, nie do wyboru przy spotkaniu',
        'Kawa, w: Jedzenie, 2${nb}spotkania',
        'Spacer, 2${nb}spotkania',
        'Stare, 1${nb}spotkanie, nie do wyboru przy spotkaniu',
      ]) {
        await reveal(tester, node(label));
        expect(node(label), findsOneWidget, reason: label);
      }
      await tester.enterText(find.byType(TextField), 'KAW');
      await tester.pumpAndSettle();
      expect(find.text('1${nb}wynik'), findsOneWidget);
      expect(
        node('Jedzenie'),
        findsOneWidget,
        reason: 'the parent as a header',
      );
      expect(node('Kawa, w: Jedzenie, 2${nb}spotkania'), findsOneWidget);
      expect(node('Obiad, w: Jedzenie, 1${nb}spotkanie'), findsNothing);
      await tester.enterText(find.byType(TextField), 'nicniema');
      await tester.pumpAndSettle();
      expect(find.text('Nic nie pasuje do „nicniema”.'), findsOneWidget);
    },
  );

  testWidgets('the empty tree says how to add one', (tester) async {
    final FriendsheetDatabase empty = memoryDatabase();
    addTearDown(empty.close);
    phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: FriendsheetTheme.light,
        home: ActivitiesScreen(database: empty),
      ),
    );
    await until(
      tester,
      () => textsOnScreen().contains('Jeszcze nie ma aktywności.'),
    );
    expect(
      find.text('Dodasz ją przyciskiem „Nowa” albo przy spotkaniu.'),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets(
    '#A6: off actions with their reasons — a child with meetings, a parent with children',
    (tester) async {
      await open(tester);
      await tapNode(tester, 'Kawa, w: Jedzenie, 2${nb}spotkania');
      expect(
        inSheet(
          node('Usuń. Jest w${nb}2${nb}spotkaniach — połącz ją z${nb}inną.'),
        ),
        findsOneWidget,
      );
      expect(
        inSheet(node('Dodaj podrzędną')),
        findsNothing,
        reason: 'a child gets no child',
      );
      expect(inSheet(node('Połącz z${nb}inną…')), findsOneWidget);
      await expectTouchAndContrast(tester);
      await tester.tapAt(const Offset(200, 50));
      await tester.pumpAndSettle();

      await tapNode(
        tester,
        'Jedzenie, 2${nb}podrzędne, 3${nb}spotkania, nie do wyboru przy spotkaniu',
      );
      expect(
        inSheet(
          node(
            'Połącz z${nb}inną…. Najpierw połącz albo przenieś jej podrzędne.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        inSheet(node('Usuń. Jest w${nb}3${nb}spotkaniach i${nb}ma podrzędne.')),
        findsOneWidget,
      );
      expect(inSheet(node('Dodaj podrzędną')), findsOneWidget);
    },
  );

  testWidgets(
    'condition 4: "Połącz z inną…" → the target → the summary → "Połącz" → "Cofnij"',
    (tester) async {
      final String start = await fingerprintOf(db);
      await open(tester);
      await tapNode(tester, 'Kawa, w: Jedzenie, 2${nb}spotkania');
      await tester.tap(inSheet(node('Połącz z${nb}inną…')));
      await tester.pumpAndSettle();
      expect(find.text('Połącz z${nb}inną'), findsOneWidget);
      expect(
        find.text('Kawa'),
        findsOneWidget,
        reason: 'the source in the headline',
      );
      expect(
        node('Kawa, w: Jedzenie, 2${nb}spotkania'),
        findsNothing,
        reason: 'no source among targets',
      );
      await expectTouchAndContrast(tester);

      await tapNode(tester, 'Obiad, w: Jedzenie, 1${nb}spotkanie');
      expect(
        find.text('„Kawa” zniknie. Jej 2${nb}spotkania dostaną „Obiad”.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('już'),
        findsNothing,
        reason: 'no meeting holds both',
      );
      await expectTouchAndContrast(tester);
      await tester.tap(findButton('Połącz'));
      await tester.pumpAndSettle();

      expect(find.text('7${nb}aktywności'), findsOneWidget);
      await settleIo(tester);
      await tester.pumpAndSettle();
      expect(find.text('Połączono z$nb„Obiad”.'), findsOneWidget);
      // Kawa's 2 meetings went to Obiad: 1 + 2.
      expect(node('Obiad, w: Jedzenie, 3${nb}spotkania'), findsOneWidget);
      await tester.tap(find.text('Cofnij'));
      await settleIo(tester);
      await tester.pumpAndSettle();
      expect(find.text('8${nb}aktywności'), findsOneWidget);
      expect(await fingerprintOf(db), start);
    },
  );

  testWidgets(
    'the summary: "1 z nich już ma" and the target\'s parent coming along (D2 = a)',
    (tester) async {
      await open(tester);
      await tapNode(tester, 'Spacer, 2${nb}spotkania');
      await tester.tap(inSheet(node('Połącz z${nb}inną…')));
      await tester.pumpAndSettle();
      await tapNode(tester, 'Planszówki, w: Gry, 1${nb}spotkanie');
      expect(
        find.text(
          '„Spacer” zniknie. Jej 2${nb}spotkania dostaną „Planszówki”.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Spotkania dostaną też „Gry”, jeśli jej nie mają.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Wybierz inną'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tapNode(tester, 'Planszówki, w: Gry, 1${nb}spotkanie');
      await tester.tap(inSheet(node('Połącz z${nb}inną…')));
      await tester.pumpAndSettle();
      await tapNode(tester, 'Kawa, w: Jedzenie, 2${nb}spotkania');
      expect(
        find.text('„Planszówki” zniknie. Jej spotkanie dostanie „Kawa”.'),
        findsOneWidget,
      );
      expect(
        find.text(
          '1${nb}z${nb}nich już ma „Kawa” — tam „Planszówki” po prostu zniknie.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('condition 5: deleting — the window, the bar, "Cofnij"', (
    tester,
  ) async {
    final String start = await fingerprintOf(db);
    await open(tester);
    await tapNode(tester, 'Wymyślona wolna, w: Gry, bez spotkań');
    await tester.tap(inSheet(node('Usuń')));
    await tester.pumpAndSettle();
    expect(find.text('Usunąć „Wymyślona wolna”?'), findsOneWidget);
    expect(find.text('Nie ma jej w$nbżadnym spotkaniu.'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Usuń'));
    await tester.pumpAndSettle();
    await settleIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Usunięto „Wymyślona wolna”.'), findsOneWidget);
    expect(find.text('7${nb}aktywności'), findsOneWidget);
    await tester.tap(find.text('Cofnij'));
    await settleIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('8${nb}aktywności'), findsOneWidget);
    expect(await fingerprintOf(db), start);
    expect(wolna, isPositive);
  });

  testWidgets(
    'conditions 2, 3: "Nowa" — a repeated name off, then a child of Gry with an icon; a parent keeps the first level',
    (tester) async {
      // Tall enough for the whole sheet with its grid: a tile cut by the scroll edge would be measured cut.
      await open(tester, size: const Size(1080, 6400));
      await tester.tap(find.text('Nowa'));
      await tester.pumpAndSettle();
      expect(find.text('Nowa aktywność'), findsOneWidget);
      final Finder field = inSheet(find.byType(TextField));
      await tester.enterText(field, ' STARE ');
      await tester.pumpAndSettle();
      expect(find.text('Taka aktywność już jest.'), findsOneWidget);
      LipButton button() =>
          tester.widget<LipButton>(findButton('Dodaj aktywność'));
      expect(button().onPressed, isNull);
      await tester.enterText(field, 'Wymyślona nowa');
      await tester.pumpAndSettle();
      expect(button().onPressed, isNotNull);
      await reveal(tester, inSheet(node('Ikona: kawa')));
      await tester.tap(inSheet(node('Ikona: kawa')));
      await reveal(tester, inSheet(find.text('Gry')));
      await tester.tap(inSheet(find.text('Gry')));
      await tester.pumpAndSettle();
      await expectTouchAndContrast(tester);
      await tester.tap(findButton('Dodaj aktywność'));
      await tester.pumpAndSettle();
      await settleIo(tester);
      await tester.pumpAndSettle();
      expect(find.text('Dodano „Wymyślona nowa”.'), findsOneWidget);
      final Map<String, Object?> added = (await rows(
        db,
        "SELECT icon, parent_id FROM activities WHERE name = 'Wymyślona nowa'",
      )).single;
      expect(added['icon'], 'coffee');
      expect(added['parent_id'], A.gry);

      await tapNode(tester, 'Gry, 3${nb}podrzędne, 1${nb}spotkanie');
      await tester.tap(inSheet(node('Popraw')));
      await tester.pumpAndSettle();
      expect(
        find.text('Ma podrzędne, więc zostaje na pierwszym poziomie.'),
        findsOneWidget,
      );
      expect(
        tester.widget<LipButton>(findButton('Zapisz zmiany')).onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    '#A7 on a child with meetings: a new parent says the meetings stay (D3 = a)',
    (tester) async {
      await open(tester);
      await tapNode(tester, 'Kawa, w: Jedzenie, 2${nb}spotkania');
      await tester.tap(inSheet(node('Popraw')));
      await tester.pumpAndSettle();
      expect(find.text('Jej spotkania zostaną, jak są.'), findsNothing);
      await tester.tap(inSheet(find.text('Spacer')));
      await tester.pumpAndSettle();
      expect(find.text('Jej spotkania zostaną, jak są.'), findsOneWidget);
      await tester.tap(findButton('Zapisz zmiany'));
      await tester.pumpAndSettle();
      await settleIo(tester);
      await tester.pumpAndSettle();
      expect(find.text('Zapisano zmiany.'), findsOneWidget);
      expect(
        (await rows(db, 'SELECT parent_id FROM activities WHERE id = ?', [
          A.kawa,
        ])).single['parent_id'],
        A.spacer,
      );
    },
  );

  for (final (String mode, ThemeData theme) in [
    ('light', FriendsheetTheme.light),
    ('dark', FriendsheetTheme.dark),
  ]) {
    testWidgets('condition 10: touch, labels and contrast — the tree, $mode', (
      tester,
    ) async {
      await open(tester, theme: theme);
      await expectTouchAndContrast(tester);
    });
  }

  testWidgets(
    'condition 10: 200 % — the tree and the sheet with the grid, nothing overflows',
    (tester) async {
      await open(tester, textScale: 2);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Nowa'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(inSheet(node('Ikona: inna')), findsOneWidget);
    },
  );

  // The fixes after the `ui` review, 2026-12-18 (U1–U5; U6 in activity_icons_on_screens_test.dart).

  testWidgets(
    'U3: a child that cannot be chosen says so to the screen reader too',
    (tester) async {
      await db.customStatement(
        'UPDATE activities SET is_selectable = 0 WHERE id = ${A.kawa}',
      );
      await open(tester);
      await reveal(
        tester,
        node(
          'Kawa, w: Jedzenie, 2${nb}spotkania, nie do wyboru przy spotkaniu',
        ),
      );
      expect(
        node(
          'Kawa, w: Jedzenie, 2${nb}spotkania, nie do wyboru przy spotkaniu',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('U4: "Popraw aktywność" — the name field active at once', (
    tester,
  ) async {
    await open(tester);
    await tapNode(tester, 'Spacer, 2${nb}spotkania');
    await tester.tap(inSheet(node('Popraw')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditableText>(inSheet(find.byType(EditableText)))
          .focusNode
          .hasFocus,
      isTrue,
    );
  });

  testWidgets(
    'U5: one meeting — "Jej spotkanie dostanie", "Spotkanie dostanie też „Gry”, jeśli jej nie ma."',
    (tester) async {
      await open(tester);
      await tapNode(
        tester,
        'Stare, 1${nb}spotkanie, nie do wyboru przy spotkaniu',
      );
      await tester.tap(inSheet(node('Połącz z${nb}inną…')));
      await tester.pumpAndSettle();
      await tapNode(tester, 'Planszówki, w: Gry, 1${nb}spotkanie');
      expect(
        find.text('„Stare” zniknie. Jej spotkanie dostanie „Planszówki”.'),
        findsOneWidget,
      );
      expect(
        find.text('Spotkanie dostanie też „Gry”, jeśli jej nie ma.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'U1, U2: the chosen icon — a ring 3 dp, 2 dp off the 40 dp disc; keyboard focus — the same ring in the text colour',
    (tester) async {
      await open(tester, size: const Size(1080, 6400));
      await tester.tap(find.text('Nowa'));
      await tester.pumpAndSettle();
      Finder rings() => inSheet(
        find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).shape == BoxShape.circle &&
              (w.decoration as BoxDecoration).border is Border &&
              ((w.decoration as BoxDecoration).border! as Border).top.width ==
                  3,
        ),
      );
      // "inna" is chosen: one ring, 50 dp across around the 40 dp disc — 2 dp of the background between.
      expect(rings(), findsOneWidget);
      expect(tester.getSize(rings()), const Size(50, 50));
      expect(
        ((tester.widget<DecoratedBox>(rings()).decoration as BoxDecoration)
                    .border!
                as Border)
            .top
            .color,
        FriendsheetPalette.light.selectedBorder,
      );
      // Tab until a cell of the grid has the focus.
      bool framed = false;
      for (int i = 0; i < 40 && !framed; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        framed = find.byKey(const ValueKey('fokus')).evaluate().isNotEmpty;
      }
      expect(framed, isTrue, reason: 'a focused icon shows a frame');
      final BoxDecoration focus =
          tester
                  .widget<DecoratedBox>(find.byKey(const ValueKey('fokus')))
                  .decoration
              as BoxDecoration;
      expect(
        (focus.border! as Border).top.color,
        FriendsheetPalette.light.text,
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('fokus'))),
        const Size(50, 50),
      );
    },
  );
}
