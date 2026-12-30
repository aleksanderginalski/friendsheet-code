import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/choice_tile.dart';
import 'package:friendsheet/app/stats_race.dart';
import 'package:friendsheet/app/stats_row.dart';
import 'package:friendsheet/app/stats_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';

import '../support/database_helpers.dart';
import '../support/screen_helpers.dart';
import '../support/stats_fixtures.dart';

// ISSUE-016: the statistics' screens (vault 05_DESIGN/statystyki.md, #ST1–#ST11) on the made-up journal of
// test/support/stats_fixtures.dart — the sums there are worked out by hand.
void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await statsJournal(db);
  });
  tearDown(() => db.close());

  const String nb = ' ';

  Future<void> open(
    WidgetTester tester, {
    ThemeData? theme,
    double scale = 1,
    bool still = false,
    DateTime? now,
    FriendsheetDatabase? database,
    Size size = const Size(1080, 2400),
  }) async {
    phone(tester, size: size);
    // A fresh State each time: the same screen pumped in the same place would keep the year of the test before.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: still,
        ),
        child: MaterialApp(
          theme: theme ?? FriendsheetTheme.light,
          home: StatsScreen(
            database: database ?? db,
            clock: () => now ?? statsNow,
            personScreen: (id) =>
                Scaffold(appBar: AppBar(), body: Text('Osoba $id — ekran')),
          ),
        ),
      ),
    );
    await until(
      tester,
      () => textsOnScreen().any(
        (t) =>
            t.contains('spotka') ||
            t.contains('pojawią się') ||
            t.contains('Nie udało'),
      ),
    );
    await settleIo(tester);
  }

  Finder row(String label) => find.bySemanticsLabel(label);

  Future<void> tapLabel(WidgetTester tester, String label) async {
    await tester.tap(find.bySemanticsLabel(label));
    await tester.pumpAndSettle();
    await settleIo(tester);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'warunki 2–3: opens on this year with its meetings and people; "Z kim" yearly — sums, the year before in words, '
    'a twin with the nickname, someone seen only the year before with 0',
    (tester) async {
      await open(tester);
      expect(find.text('2026'), findsOneWidget);
      expect(find.text('4${nb}spotkania · 5${nb}osób'), findsOneWidget);
      for (final String label in [
        'Testyna Wymyślińska, 11, więcej o 38$nb% niż w${nb}2025',
        'Przykładek Zmyślony, 10, więcej o 233$nb% niż w${nb}2025',
        'Łżyna Zmyślona, 8, więcej o 300$nb% niż w${nb}2025',
        'Zmyślak Testowy, 2, nowa w${nb}2026',
        'Zmyślak Testowy, ksywka Testek, 2, nowa w${nb}2026',
        'Żartomir Testowy, 0, mniej o 100$nb% niż w${nb}2025',
      ]) {
        expect(row(label), findsOneWidget, reason: label);
      }
      expect(find.text('▲ 38$nb% wobec 2025'), findsOneWidget);
      expect(find.text('ksywka: Testek · nowa w${nb}2026'), findsOneWidget);
      expect(find.text('▼ 100$nb% wobec 2025'), findsOneWidget);
      // The order of the rows: from the highest, 0 last.
      final List<double> tops = [
        for (final String name in [
          'Testyna Wymyślińska',
          'Przykładek Zmyślony',
          'Łżyna Zmyślona',
          'Żartomir Testowy',
        ])
          tester.getTopLeft(find.text(name)).dy,
      ];
      expect(tops, orderedEquals([...tops]..sort()));
    },
  );

  testWidgets(
    'warunek 4: "Łącznie do 2026" — sums up to the end of the year, no line of the year before; the year stays',
    (tester) async {
      await open(tester);
      SemanticsData mode() =>
          tester.getSemantics(row('Łącznie do 2026')).getSemanticsData();
      expect(mode().flagsCollection.isSelected, Tristate.isFalse);
      await tester.tap(find.text('Łącznie'));
      await tester.pumpAndSettle();
      expect(mode().flagsCollection.isSelected, Tristate.isTrue);
      expect(row('Testyna Wymyślińska, 19'), findsOneWidget);
      expect(row('Łżyna Zmyślona, 15'), findsOneWidget);
      expect(row('Zmyślak Testowy, ksywka Testek, 2'), findsOneWidget);
      expect(find.textContaining('wobec'), findsNothing);
      expect(find.text('2026'), findsOneWidget);
      // Off again: the year.
      await tester.tap(find.text('Łącznie'));
      await tester.pumpAndSettle();
      expect(
        row('Testyna Wymyślińska, 11, więcej o 38$nb% niż w${nb}2025'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'warunek 2: ‹ and › move by a year among the years with meetings, disabled at the ends; the default is the '
    'newest when this year has none',
    (tester) async {
      await open(tester, now: DateTime(2030, 3, 1));
      expect(find.text('2027'), findsOneWidget);
      expect(row('Następny rok'), findsOneWidget);
      final IconButton next = tester.widget(
        find.widgetWithIcon(IconButton, Icons.chevron_right_rounded),
      );
      expect(next.onPressed, isNull);
      await tapLabel(tester, 'Poprzedni rok, 2026');
      await tapLabel(tester, 'Poprzedni rok, 2025');
      await tapLabel(tester, 'Poprzedni rok, 2024');
      expect(find.text('2024'), findsOneWidget);
      expect(row('Łżyna Zmyślona, 5, nowa w${nb}2024'), findsOneWidget);
      final IconButton previous = tester.widget(
        find.widgetWithIcon(IconButton, Icons.chevron_left_rounded),
      );
      expect(previous.onPressed, isNull);
    },
  );

  testWidgets('#ST3: a tap on the year opens the years; one tap goes there', (
    tester,
  ) async {
    await open(tester);
    await tapLabel(
      tester,
      'Rok 2026, 4${nb}spotkania, 5${nb}osób, wybierz rok',
    );
    expect(find.text('Rok'), findsOneWidget);
    expect(find.text('1${nb}spotkanie'), findsNWidgets(2));
    await tester.tap(find.text('2024'));
    await tester.pumpAndSettle();
    expect(find.text('Rok'), findsNothing);
    expect(row('Łżyna Zmyślona, 5, nowa w${nb}2024'), findsOneWidget);
  });

  testWidgets(
    'warunek 8 (D3 = F-a): a group narrows the ranking to its people; a group of nobody that year says so; '
    '"Wszystkie osoby" brings everyone back',
    (tester) async {
      await open(tester);
      // #ST6 (ST-l): "Grupa" in the bar; no group — no tile.
      expect(find.textContaining('Tylko grupa'), findsNothing);
      await tapLabel(tester, 'Grupa, pokaż w${nb}rankingu tylko jej osoby');
      expect(find.text('Pokaż w${nb}rankingu'), findsOneWidget);
      await tester.tap(find.text('Wymyślone bliźnięta'));
      await tester.pumpAndSettle();
      expect(row('Zmyślak Testowy, 2, nowa w${nb}2026'), findsOneWidget);
      expect(find.text('Testyna Wymyślińska'), findsNothing);
      // The chosen group as a chosen tile with ✕, in the row of the tiles.
      expect(row('Tylko grupa: Wymyślone bliźnięta'), findsOneWidget);
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      await tapLabel(tester, 'Grupa, pokaż w${nb}rankingu tylko jej osoby');
      await tester.tap(find.text('Zmyślona cisza'));
      await tester.pumpAndSettle();
      await tapLabel(tester, 'Następny rok, 2027');
      expect(
        find.text(
          'Nikt z${nb}grupy „Zmyślona cisza” nie był na spotkaniu w${nb}2027.',
        ),
        findsOneWidget,
      );
      // ✕ takes the filter off.
      await tapLabel(tester, 'Tylko grupa: Zmyślona cisza');
      expect(find.textContaining('Tylko grupa'), findsNothing);
      expect(row('Ąda Przykładowa, 1, nowa w${nb}2027'), findsOneWidget);
      // "Wszystkie osoby" in the sheet does the same.
      await tapLabel(tester, 'Grupa, pokaż w${nb}rankingu tylko jej osoby');
      await tester.tap(find.text('Wymyślone bliźnięta'));
      await tester.pumpAndSettle();
      await tapLabel(tester, 'Grupa, pokaż w${nb}rankingu tylko jej osoby');
      await tester.tap(find.text('Wszystkie osoby').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('Tylko grupa'), findsNothing);
      expect(row('Ąda Przykładowa, 1, nowa w${nb}2027'), findsOneWidget);
      // "Co" has no group: neither the button nor the tile.
      await tester.tap(find.text('Co'));
      await tester.pumpAndSettle();
      expect(find.text('Grupa'), findsNothing);
    },
  );

  testWidgets(
    'warunek 5 (D4 = P-a): "Co" — families with their children under them, the year before, the family never '
    'stored itself as 0',
    (tester) async {
      await open(tester);
      await tester.tap(find.text('Co'));
      await tester.pumpAndSettle();
      for (final String label in [
        'Spacer, 13, więcej o 117$nb% niż w${nb}2025',
        'Gry, 13, więcej o 333$nb% niż w${nb}2025',
        'Planszówki, w: Gry, 11, więcej o 267$nb% niż w${nb}2025',
        'Karcianki, w: Gry, 2, nowa w${nb}2026',
        'Jedzenie, 0, tyle samo co w${nb}2025',
        'Kawa, w: Jedzenie, 0, mniej o 100$nb% niż w${nb}2025',
      ]) {
        expect(row(label), findsOneWidget, reason: label);
      }
      expect(
        tester.getTopLeft(find.text('Spacer')).dy,
        lessThan(tester.getTopLeft(find.text('Gry')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Planszówki')).dx,
        greaterThan(tester.getTopLeft(find.text('Gry')).dx),
      );
    },
  );

  testWidgets(
    'warunek 6 (#ST11): an activity opens "Kto przy" with the same year; the year changes, the activity stays; '
    'no meetings that year and meetings without people say so; a person opens their screen and back keeps the year',
    (tester) async {
      await open(tester);
      await tester.tap(find.text('Co'));
      await tester.pumpAndSettle();
      await tapLabel(
        tester,
        'Planszówki, w: Gry, 11, więcej o 267$nb% niż w${nb}2025',
      );
      expect(find.text('Kto przy'), findsOneWidget);
      expect(find.text('Planszówki'), findsOneWidget);
      expect(find.text('w: Gry · 2${nb}spotkania w${nb}2026'), findsOneWidget);
      expect(row('Testyna Wymyślińska, 11'), findsOneWidget);
      expect(row('Łżyna Zmyślona, 8'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Łżyna Zmyślona')).dy,
        lessThan(tester.getTopLeft(find.text('Przykładek Zmyślony')).dy),
      );
      expect(find.textContaining('wobec'), findsNothing);

      await tapLabel(tester, 'Poprzedni rok, 2025');
      expect(row('Testyna Wymyślińska, 3'), findsOneWidget);
      await tapLabel(tester, 'Testyna Wymyślińska, 3');
      expect(find.text('Osoba 1 — ekran'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await settleIo(tester);
      await tester.pumpAndSettle();
      expect(find.text('2025'), findsOneWidget);
      expect(find.text('Kto przy'), findsOneWidget);
      expect(find.text('Planszówki'), findsOneWidget);

      await tapLabel(tester, 'Poprzedni rok, 2024');
      expect(
        find.text('W${nb}2024 nie było spotkań z${nb}tą aktywnością.'),
        findsOneWidget,
      );

      await tester.pageBack();
      await tester.pumpAndSettle();
      await settleIo(tester);
      await tester.pumpAndSettle();
      await tapLabel(tester, 'Spacer, 13, więcej o 117$nb% niż w${nb}2025');
      expect(find.text('1${nb}spotkanie w${nb}2026'), findsOneWidget);
      expect(
        find.text(
          'Na spotkaniach z${nb}tą aktywnością w${nb}2026 nie zapisano osób.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('a person\'s row opens their screen', (tester) async {
    await open(tester);
    await tapLabel(
      tester,
      'Łżyna Zmyślona, 8, więcej o 300$nb% niż w${nb}2025',
    );
    expect(find.text('Osoba 3 — ekran'), findsOneWidget);
  });

  testWidgets('pusta baza: one sentence, no year and no tiles', (tester) async {
    final FriendsheetDatabase empty = memoryDatabase();
    addTearDown(empty.close);
    await open(tester, database: empty);
    expect(
      find.text('Statystyki pojawią się po pierwszym spotkaniu.'),
      findsOneWidget,
    );
    expect(find.text('Z${nb}kim'), findsNothing);
    expect(find.byType(YearBar), findsNothing);
  });

  testWidgets(
    'błąd odczytu: the sentence of the start screen in the error colour',
    (tester) async {
      // A closed database in memory opens again empty; a missing table makes the reading itself fail.
      final FriendsheetDatabase broken = memoryDatabase();
      addTearDown(broken.close);
      await statsJournal(broken);
      await broken.customStatement('DROP TABLE meeting_persons');
      await open(tester, database: broken);
      final Finder message = find.text(
        'Nie udało się odczytać dziennika. Szczegóły: ⋮$nb→ Stan danych.',
      );
      expect(message, findsOneWidget);
      expect(
        tester.widget<Text>(message).style?.color,
        FriendsheetTheme.light.colorScheme.error,
      );
    },
  );

  for (final (String mode, ThemeData theme) in [
    ('jasny', FriendsheetTheme.light),
    ('ciemny', FriendsheetTheme.dark),
  ]) {
    testWidgets(
      'warunek 11, $mode: touch targets, labels, contrast, a tap on every button — "Z kim", "Co", "Kto przy", '
      'the sheets',
      (tester) async {
        await open(tester, theme: theme);
        await expectTouchAndContrast(tester);
        await tester.tap(find.text('Co'));
        await tester.pumpAndSettle();
        await expectTouchAndContrast(tester);
        await tapLabel(tester, 'Gry, 13, więcej o 333$nb% niż w${nb}2025');
        await expectTouchAndContrast(tester);
        await tapLabel(
          tester,
          'Rok 2026, 4${nb}spotkania, 5${nb}osób, wybierz rok',
        );
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await tester.tap(find.byTooltip('Zamknij').last);
        await tester.pumpAndSettle();
        await tapLabel(tester, 'Grupa, pokaż w${nb}rankingu tylko jej osoby');
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await tester.tap(find.text('Wymyślone bliźnięta'));
        await tester.pumpAndSettle();
        // "Kto przy" with the group's tile.
        await expectTouchAndContrast(tester);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await settleIo(tester);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Z${nb}kim'));
        await tester.pumpAndSettle();
        // "Z kim" with "Łącznie" on and the group's tile.
        await tester.tap(find.text('Łącznie'));
        await tester.pumpAndSettle();
        await expectTouchAndContrast(tester);
      },
    );
  }

  testWidgets(
    'round 2 (ST-h): the year stays at the bottom, under the rows, also at 200 %; "Łącznie" keeps its place when '
    'switched; the tiles stand in one row; nothing overflows',
    (tester) async {
      for (final double scale in [1.0, 2.0]) {
        await open(tester, scale: scale, size: const Size(945, 2100));
        expect(tester.takeException(), isNull);
        final Finder bar = find.descendant(
          of: find.byType(YearDock),
          matching: find.byType(YearBar),
        );
        expect(bar, findsOneWidget);
        // Pinned to the bottom: not in the scrolling list, its bottom on the screen's.
        expect(
          find.descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(YearBar),
          ),
          findsNothing,
        );
        expect(tester.getBottomLeft(find.byType(YearDock)).dy, 800);
        expect(
          tester.getTopLeft(bar).dy,
          greaterThan(tester.getTopLeft(find.text('Testyna Wymyślińska')).dy),
        );
        // #ST5 (ui review, round 2): switching "Łącznie" on and off leaves the tile where it is, the same width.
        final Finder mode = find.ancestor(
          of: find.text('Łącznie'),
          matching: find.byType(ChoiceTile),
        );
        final Rect off = tester.getRect(mode);
        await tester.tap(mode);
        await tester.pumpAndSettle();
        expect(tester.getRect(mode), off);
        await tester.tap(mode);
        await tester.pumpAndSettle();
        expect(tester.getRect(mode), off);
        await tester.tap(find.text('Co'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      // #ST4 + #ST5: one row (411 dp — the test font draws every letter 1 em wide; 360 dp with the app's font is
      // checked on the emulator).
      await open(tester);
      final double y = tester.getTopLeft(find.text('Z${nb}kim')).dy;
      expect(tester.getTopLeft(find.text('Co')).dy, y);
      expect(tester.getTopLeft(find.text('Łącznie')).dy, y);
    },
  );

  testWidgets(
    'ST-k: a finger dragged across the year bar changes the year at once, one for every 48 dp, stopping at the ends',
    (tester) async {
      await open(tester);
      final Finder bar = find.byType(YearBar);
      final TestGesture drag = await tester.startGesture(tester.getCenter(bar));
      // To the right: older. Past the slop and one step — 2025, before the finger is up.
      await drag.moveBy(const Offset(20, 0));
      await drag.moveBy(const Offset(50, 0));
      await tester.pump();
      expect(find.text('2025'), findsOneWidget);
      await drag.moveBy(const Offset(48, 0));
      await tester.pump();
      expect(find.text('2024'), findsOneWidget);
      // Far past the oldest year: it stays there.
      await drag.moveBy(const Offset(400, 0));
      await tester.pump();
      expect(find.text('2024'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      // To the left: newer, up to the newest.
      await tester.drag(bar, const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('2027'), findsOneWidget);
    },
  );

  // The bar's painted length (#ST8) and the number as painted now, of a person's row.
  Finder rowOf(String name) =>
      find.ancestor(of: find.text(name), matching: find.byType(StatsRow));

  double bar(WidgetTester tester, String name) {
    final RenderBox box = tester.renderObject(
      find.descendant(of: rowOf(name), matching: find.byType(CustomPaint)),
    );
    double width = 0;
    expect(
      box,
      paints..something((method, arguments) {
        if (method != #drawRRect) return false;
        width = (arguments[0] as RRect).width;
        return true;
      }),
    );
    return width / box.size.width;
  }

  String number(WidgetTester tester, String name) {
    final RenderObject box = tester.renderObject(
      find.descendant(of: rowOf(name), matching: find.byType(RaceNumber)),
    );
    return box
        .toDiagnosticsNode()
        .getProperties()
        .firstWhere((p) => p.name == 'shown')
        .value!
        .toString();
  }

  double top(WidgetTester tester, String name) =>
      tester.getTopLeft(rowOf(name)).dy;

  testWidgets(
    'round 2 (R-a): with a new year the rows drive to their new places and pass each other, the numbers count and '
    'the bars grow in 1 s; a row new to the list comes up from under its end; a change during the drive goes on from '
    'where the rows are; with animations off at once',
    (tester) async {
      // 2026: Testyna 11, Przykładek 10, Łżyna 8, the twins 2, Żartomir 0 · 2025: Testyna 8, Przykładek 3, Łżyna 2,
      // Żartomir 1 — the twins are not there.
      await open(tester);
      const String zartomir = 'Żartomir Testowy';
      Finder twin() => find.ancestor(
        of: find.text('ksywka: Testek · nowa w${nb}2026'),
        matching: find.byType(StatsRow),
      );
      final double zartomir26 = top(tester, zartomir);
      final double twin26 = tester.getTopLeft(twin()).dy;
      expect(twin26, lessThan(zartomir26));
      expect(number(tester, 'Łżyna Zmyślona'), '8');
      expect(bar(tester, 'Łżyna Zmyślona'), closeTo(8 / 11, 1e-6));

      await tester.tap(find.bySemanticsLabel('Poprzedni rok, 2025'));
      await tester.pump();
      await tester.pumpAndSettle();
      final double zartomir25 = top(tester, zartomir);
      expect(zartomir25, lessThan(zartomir26));
      expect(number(tester, 'Łżyna Zmyślona'), '2');
      expect(bar(tester, 'Łżyna Zmyślona'), closeTo(2 / 8, 1e-6));

      // Back to 2026. At the start the twin comes up from under Żartomir, at the end it stands above him.
      await tester.tap(find.bySemanticsLabel('Następny rok, 2026'));
      await tester.pump();
      expect(top(tester, zartomir), closeTo(zartomir25, 0.5));
      expect(tester.getTopLeft(twin()).dy, greaterThan(zartomir25));
      await tester.pump(const Duration(milliseconds: 500));
      // Halfway: Żartomir between his places, the number and the bar between theirs.
      expect(top(tester, zartomir), inExclusiveRange(zartomir25, zartomir26));
      expect(
        int.parse(number(tester, 'Łżyna Zmyślona')),
        inExclusiveRange(2, 8),
      );
      expect(bar(tester, 'Łżyna Zmyślona'), inExclusiveRange(2 / 8, 8 / 11));
      // Another year in the middle of the drive: off from where the row is, no jump.
      final double before = top(tester, zartomir);
      await tester.tap(find.bySemanticsLabel('Poprzedni rok, 2025'));
      await tester.pump();
      expect(top(tester, zartomir), closeTo(before, 0.5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(top(tester, zartomir), inExclusiveRange(zartomir25, before));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(top(tester, zartomir), zartomir25);
      await tester.tap(find.bySemanticsLabel('Następny rok, 2026'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(top(tester, zartomir), zartomir26);
      expect(tester.getTopLeft(twin()).dy, twin26);

      await open(tester, still: true);
      await tester.tap(find.bySemanticsLabel('Poprzedni rok, 2025'));
      await tester.pump();
      await tester.pump();
      expect(number(tester, 'Łżyna Zmyślona'), '2');
      expect(bar(tester, 'Łżyna Zmyślona'), closeTo(2 / 8, 1e-6));
      expect(top(tester, zartomir), zartomir25);
    },
  );

  testWidgets(
    'round 2: the screen reader goes down the ranking in its order after a drive — the rows carry their places',
    (tester) async {
      await open(tester);
      await tester.tap(find.bySemanticsLabel('Poprzedni rok, 2025'));
      await tester.pump();
      await tester.pumpAndSettle();
      final List<double> places = [
        for (final String n in [
          'Testyna Wymyślińska',
          'Przykładek Zmyślony',
          'Łżyna Zmyślona',
          'Żartomir Testowy',
        ])
          (tester.getSemantics(find.bySemanticsLabel(RegExp('^$n, '))).sortKey!
                  as OrdinalSortKey)
              .order,
      ];
      expect(places, orderedEquals([...places]..sort()));
      expect(places.toSet(), hasLength(4));
    },
  );
}
