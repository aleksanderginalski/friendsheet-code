import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/meeting_list_view.dart';
import 'package:friendsheet/app/person_screen.dart';
import 'package:friendsheet/app/persons_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/persons/person_writer.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';
import '../support/screen_helpers.dart';

// ISSUE-012, the list of people (vault 05_DESIGN/lista-osob.md #LO1–#LO10; D1 = b, D2 = E-b): condition 1 (everyone
// in the Polish order with letters, the search), 3 (a person added, the twin rule, "Otwórz ją"), 7 (the panel of twins
// without a nickname and its filter), 8 (the bar after a person was deleted) and 11 (touch, contrast, dark, 200 %).
// Only made-up people.

const String nb = ' ';

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  /// A stand-in for the person's screen: shows the id; "usuń" deletes a person written down nowhere (D1 = b) and hands
  /// back what the real screen hands back.
  Widget personStandIn(int id) => Builder(
    builder: (context) => Scaffold(
      appBar: AppBar(),
      body: Column(
        children: [
          Text('osoba $id'),
          TextButton(
            onPressed: () async {
              final PersonSnapshot taken = await deletePerson(db, id);
              if (context.mounted) {
                Navigator.of(
                  context,
                ).pop(PersonDeleted(taken, 'Żartomir Testowy'));
              }
            },
            child: const Text('usuń'),
          ),
        ],
      ),
    ),
  );

  Future<void> openList(
    WidgetTester tester, {
    ThemeData? theme,
    bool twinsOnly = false,
    FriendsheetDatabase? database,
  }) async {
    phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? FriendsheetTheme.light,
        home: PersonsScreen(
          database: database ?? db,
          personScreen: personStandIn,
          groupsScreen: (_) =>
              Scaffold(appBar: AppBar(), body: const Text('lista grup')),
          twinsOnly: twinsOnly,
          clock: () => fixtureNow,
        ),
      ),
    );
    await until(
      tester,
      () => textsOnScreen().any(
        (t) => t.endsWith('dzienniku') || t == 'Jeszcze nie ma osób.',
      ),
    );
    await settleIo(tester);
  }

  Finder row(String label) => find.bySemanticsLabel(label);

  /// Taps a row, scrolling the lazy list until it is built and on screen.
  Future<void> tapRow(WidgetTester tester, String label) async {
    if (row(label).evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        row(label),
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(row(label));
    await tester.pumpAndSettle();
    await tester.tap(row(label));
    await tester.pumpAndSettle();
  }

  final Finder field = find.byType(TextField);
  const String panel =
      'testowina Wymyslinska jest w${nb}dzienniku dwa razy, bez ksywki. Na kafelkach „Nowego spotkania” obie '
      'wyglądają tak samo.';

  group('condition 1: everyone, alphabetical, with letters (#LO2, #LO5, #LO6)', () {
    testWidgets(
      'the count, the letters in the Polish order, the rows with their meetings',
      (tester) async {
        await openList(tester);
        expect(find.text('8${nb}osób w${nb}dzienniku'), findsOneWidget);
        // The letters are headers for the reader; the discs' initials are not (the row is one node).
        final List<double> letters = [
          for (final String l in ['Ł', 'P', 'T'])
            tester.getTopLeft(find.bySemanticsLabel(l)).dy,
        ];
        expect(letters, [...letters]..sort(), reason: 'Ł before P before T');
        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, -3000),
        );
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Ż'), findsOneWidget, reason: 'Ż last');
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 3000));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          row('Testyna Wymyślińska, 3${nb}spotkania, ostatnio 2026-12-14'),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.scrollUntilVisible(
          row('Testowina Wymyślińska, ksywka: Zmyślinka, jeszcze bez spotkań'),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.scrollUntilVisible(
          row(
            'Testowina Wymyślińska, 1${nb}spotkanie, ostatnio 2026-11-03, bez ksywki — jest druga taka osoba',
          ),
          100,
          scrollable: find.byType(Scrollable).first,
        );
      },
    );

    testWidgets('a row opens the person; back — the list read again', (
      tester,
    ) async {
      await openList(tester);
      await tapRow(
        tester,
        'Testyna Wymyślińska, 3${nb}spotkania, ostatnio 2026-12-14',
      );
      expect(find.text('osoba ${P.testyna}'), findsOneWidget);
    });

    testWidgets(
      'the fast scroller with more than 40 people, not while searching (#LO7)',
      (tester) async {
        for (int i = 0; i < 40; i++) {
          await tester.runAsync(
            () => db
                .into(db.persons)
                .insert(
                  PersonsCompanion.insert(
                    firstName: 'Wymyślon$i',
                    lastName: const Value('Testowy'),
                    createdAt: fixtureNow,
                  ),
                ),
          );
        }
        await openList(tester);
        expect(find.byType(FastScroller), findsOneWidget);
        await tester.enterText(field, 'wym');
        await tester.pump();
        expect(find.byType(FastScroller), findsNothing);
      },
    );
  });

  group('condition 1: the search (#LO4, #LO8)', () {
    testWidgets(
      'first name, last name, nickname, without Polish letters — alphabetical, no letters, the count',
      (tester) async {
        await openList(tester);
        await tester.enterText(field, 'zmy');
        await tester.pump();
        expect(find.text('5${nb}osób'), findsOneWidget);
        expect(find.bySemanticsLabel('Ł'), findsNothing);
        final List<double> tops = [
          for (final String l in [
            'Łżyna Zmyślona, 2${nb}spotkania, ostatnio 2026-12-14',
            'Przykładek Zmyślony, 2${nb}spotkania, ostatnio 2026-11-03',
            'Testowina Wymyślińska, ksywka: Zmyślinka, jeszcze bez spotkań',
            'Testyna Wymyślińska, ksywka: Zmyślka, 3${nb}spotkania, ostatnio 2026-12-14',
            'Testyna Zmyślska, 1${nb}spotkanie',
          ])
            tester.getTopLeft(row(l)).dy,
        ];
        expect(tops, [...tops]..sort());
        expect(row('Dodaj „zmy” jako nową osobę'), findsOneWidget);
      },
    );

    testWidgets(
      'nobody: the sentence and still "Dodaj „…”"; no word ("-") does not break the list',
      (tester) async {
        await openList(tester);
        await tester.enterText(field, 'xyz');
        await tester.pump();
        expect(find.text('Nikt nie pasuje do „xyz”.'), findsOneWidget);
        expect(row('Dodaj „xyz” jako nową osobę'), findsOneWidget);
        await tester.enterText(field, ' - ');
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Nikt nie pasuje do „-”.'), findsOneWidget);
      },
    );

    testWidgets('system back clears the search first, then leaves', (
      tester,
    ) async {
      await openList(tester);
      await tester.enterText(field, 'zmy');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('8${nb}osób w${nb}dzienniku'), findsOneWidget);
      expect(find.text('zmy'), findsNothing);
    });
  });

  group('condition 7: twins without a nickname (#LO3, #LO4a)', () {
    testWidgets(
      'the panel with "Pokaż" → the filter with the two; ✕ or back takes it off',
      (tester) async {
        await openList(tester);
        expect(find.text(panel), findsOneWidget);
        await tester.tap(find.text('Pokaż'));
        await tester.pumpAndSettle();
        expect(
          find.bySemanticsLabel(
            'Tylko osoby bez ksywki o${nb}tym samym imieniu i${nb}nazwisku: 2',
          ),
          findsOneWidget,
        );
        expect(find.text('2${nb}osoby'), findsOneWidget);
        expect(find.text(panel), findsNothing);
        expect(
          row('Testyna Wymyślińska, 3${nb}spotkania, ostatnio 2026-12-14'),
          findsNothing,
        );
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text(panel), findsOneWidget);
        await tester.tap(find.text('Pokaż'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bez ksywki · 2'));
        await tester.pumpAndSettle();
        expect(find.text(panel), findsOneWidget);
      },
    );

    testWidgets(
      'opened with the filter (from a person with three twins); no twins — no panel',
      (tester) async {
        await openList(tester, twinsOnly: true);
        expect(find.text('Bez ksywki · 2'), findsOneWidget);
        await tester.runAsync(
          () => addNickname(db, Q.twinB, 'Zmyślinka druga'),
        );
        await tester.pumpWidget(const SizedBox());
        await openList(tester);
        expect(find.text('Pokaż'), findsNothing);
        expect(find.textContaining('bez ksywki'), findsNothing);
      },
    );

    testWidgets('several names: the count of names and people', (tester) async {
      await tester.runAsync(() async {
        for (int i = 0; i < 2; i++) {
          await db
              .into(db.persons)
              .insert(
                PersonsCompanion.insert(
                  firstName: 'Przykładek',
                  lastName: const Value('Zmyślony'),
                  createdAt: fixtureNow,
                ),
              );
        }
      });
      await openList(tester);
      expect(
        find.text(
          '2${nb}imiona i${nb}nazwiska powtarzają się bez ksywki (5${nb}osób). Na kafelkach „Nowego spotkania” te '
          'osoby wyglądają tak samo.',
        ),
        findsOneWidget,
      );
    });
  });

  group('condition 3: a person added (#LO1, #LO8, #LO9)', () {
    testWidgets(
      '"Dodaj" → the sheet; a twin needs a nickname; added → the person\'s screen with "Dodano osobę."',
      (tester) async {
        await openList(tester);
        await tester.tap(find.text('Dodaj'));
        await tester.pumpAndSettle();
        expect(find.text('Nowa osoba'), findsOneWidget);
        expect(
          tester.testTextInput.isVisible,
          isTrue,
          reason: 'first name active',
        );
        final Finder fields = find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(TextField),
        );
        await tester.enterText(fields.at(0), 'Testyna');
        await tester.enterText(fields.at(1), 'Wymyslinska');
        await tester.pump();
        expect(
          find.text(
            'Taka osoba już jest: Testyna Wymyślińska (ksywka: Zmyślka).',
          ),
          findsOneWidget,
        );
        expect(find.text('Otwórz ją'), findsOneWidget);
        expect(tester.widget<LipButton>(findButton('Dodaj')).onPressed, isNull);
        await tester.enterText(
          find
              .descendant(
                of: find.byType(BottomSheet),
                matching: find.byType(TextField),
              )
              .at(2),
          'Zmyślanka',
        );
        await tester.pump();
        await tester.tap(findButton('Dodaj'));
        await until(
          tester,
          () => textsOnScreen().any((t) => t.startsWith('osoba ')),
        );
        await tester.pumpAndSettle();
        await until(tester, () => textsOnScreen().contains('Dodano osobę.'));
        final rows_ = await tester.runAsync(
          () => rows(
            db,
            'SELECT p.id, p.last_name, n.content FROM persons p JOIN nicknames n ON n.person_id = p.id '
            'WHERE n.content = ?',
            ['Zmyślanka'],
          ),
        );
        expect(rows_!.single['last_name'], 'Wymyslinska');
      },
    );

    testWidgets('"Otwórz ją" opens the one already there; nothing written', (
      tester,
    ) async {
      await openList(tester);
      final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
      await tester.enterText(field, 'Testyna Wymyslinska');
      await tester.pump();
      await tapRow(tester, 'Dodaj „Testyna Wymyslinska” jako nową osobę');
      await tester.pumpAndSettle();
      final Finder fields = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(fields.at(0)).controller!.text,
        'Testyna',
      );
      expect(
        tester.widget<TextField>(fields.at(1)).controller!.text,
        'Wymyslinska',
      );
      await tester.tap(find.text('Otwórz ją'));
      await tester.pumpAndSettle();
      expect(find.text('osoba ${P.testyna}'), findsOneWidget);
      expect(await tester.runAsync(() => fingerprintOf(db)), before);
    });
  });

  group('condition 8 (D1 = b): back from a deleted person', () {
    testWidgets(
      'the bar "Usunięto osobę „…”." with "Cofnij" → the person is back',
      (tester) async {
        await openList(tester);
        await tapRow(tester, 'Żartomir Testowy, jeszcze bez spotkań');
        await tester.pumpAndSettle();
        await tester.tap(find.text('usuń'));
        await until(
          tester,
          () => textsOnScreen().contains('7${nb}osób w${nb}dzienniku'),
        );
        await tester.pumpAndSettle();
        await until(
          tester,
          () => textsOnScreen().contains('Usunięto osobę „Żartomir Testowy”.'),
        );
        await tester.tap(find.text('Cofnij'));
        await until(
          tester,
          () => textsOnScreen().contains('8${nb}osób w${nb}dzienniku'),
        );
        expect(
          await tester.runAsync(
            () => rows(db, 'SELECT id FROM persons WHERE id = ?', [P.zartomir]),
          ),
          hasLength(1),
        );
      },
    );
  });

  group('przegląd `ui` 2026-12-17: the fixes', () {
    testWidgets(
      '"Pokaż" on the panel stands on the background\'s face (green 4.56 under its overlay, not 4.26)',
      (tester) async {
        await openList(tester);
        final ButtonStyle style = tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Pokaż'))
            .style!;
        expect(
          style.backgroundColor!.resolve(<WidgetState>{}),
          FriendsheetPalette.light.background,
        );
      },
    );

    testWidgets(
      '"Dodaj „…”" has the ink of a text button: accent 6 %, not the rows\' text 6 %',
      (tester) async {
        await openList(tester);
        await tester.enterText(field, 'zmy');
        await tester.pump();
        final InkWell ink = tester.widget<InkWell>(
          find.ancestor(
            of: find.text('Dodaj „zmy” jako nową osobę'),
            matching: find.byType(InkWell),
          ),
        );
        final Color accent = FriendsheetTheme.light.colorScheme.primary;
        expect(ink.highlightColor, accent.withValues(alpha: 0.06));
        expect(ink.focusColor, accent.withValues(alpha: 0.06));
      },
    );

    testWidgets(
      '"Nowa osoba" has "Zamknij" in its title row; it closes without writing',
      (tester) async {
        await openList(tester);
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await tester.tap(find.text('Dodaj'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byTooltip('Zamknij'),
          ),
          findsWidgets,
        );
        await tester.tap(
          find.descendant(
            of: find.byType(IconButton),
            matching: find.byIcon(Icons.close_rounded),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Nowa osoba'), findsNothing);
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
      },
    );
  });

  group('empty journal', () {
    testWidgets('"Jeszcze nie ma osób." and how to add; no field', (
      tester,
    ) async {
      final FriendsheetDatabase empty = memoryDatabase();
      addTearDown(empty.close);
      await openList(tester, database: empty);
      expect(find.text('Jeszcze nie ma osób.'), findsOneWidget);
      expect(
        find.text('Dodasz je przy spotkaniu albo przyciskiem „Dodaj”.'),
        findsOneWidget,
      );
      expect(field, findsNothing);
      // ISSUE-013: the row of groups says there are none yet.
      expect(row('Grupy, jeszcze nie ma'), findsOneWidget);
    });
  });

  group(
    'ISSUE-013, condition 6: the row "Grupy" (#LO2a, D2 = GR-a, D6: the list stays flat)',
    () {
      testWidgets(
        'under the count, one target "Grupy, 1 grupa"; it leads to the list of groups; gone while searching and filtering',
        (tester) async {
          await openList(tester);
          final Finder groups = row('Grupy, 1${nb}grupa');
          expect(groups, findsOneWidget);
          expect(
            tester.getTopLeft(groups).dy,
            greaterThan(
              tester.getTopLeft(find.text('8${nb}osób w${nb}dzienniku')).dy,
            ),
          );
          expect(
            tester.getTopLeft(groups).dy,
            lessThan(tester.getTopLeft(field).dy),
          );
          // D6: no group sections in the list — each person once.
          expect(find.text('Zmyślona paczka'), findsNothing);
          await tester.enterText(field, 'zmy');
          await tester.pumpAndSettle();
          expect(groups, findsNothing);
          await tester.enterText(field, '');
          await tester.pumpAndSettle();
          expect(groups, findsOneWidget);
          await tester.tap(find.text('Pokaż'));
          await tester.pumpAndSettle();
          expect(groups, findsNothing, reason: 'the filter "Bez ksywki"');
          await tester.tap(
            find.bySemanticsLabel(RegExp('^Tylko osoby bez ksywki')),
          );
          await tester.pumpAndSettle();
          await tester.tap(groups);
          await tester.pumpAndSettle();
          expect(find.text('lista grup'), findsOneWidget);
        },
      );
    },
  );

  group('condition 11: touch, contrast, dark, 200 %', () {
    for (final (String name, ThemeData theme) in [
      ('light', FriendsheetTheme.light),
      ('dark', FriendsheetTheme.dark),
    ]) {
      testWidgets(
        '$name: targets ≥ 48 dp, labels, contrast; every button has a tap',
        (tester) async {
          final SemanticsHandle semantics = tester.ensureSemantics();
          await openList(tester, theme: theme);
          await expectTouchAndContrast(tester);
          await tester.tap(find.text('Pokaż'));
          await tester.pumpAndSettle();
          await expectTouchAndContrast(tester);
          semantics.dispose();
        },
      );
    }

    testWidgets(
      '200 % at 360 dp: nothing overflows; the search and the panel too',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await openList(tester);
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
        await tester.pumpAndSettle();
        await tester.enterText(field, 'zmy');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });
}
