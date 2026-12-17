import 'dart:ui' show Tristate;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/group_screen.dart';
import 'package:friendsheet/app/groups_screen.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/groups/group_writer.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';
import '../support/screen_helpers.dart';

// ISSUE-013, the list of groups and a group with its sheets (vault 05_DESIGN/lista-grup.md #GL1–#GL3, grupa.md
// #G1–#G11; D2 = GR-a, D3 = S-a, D4, D5): conditions 3 (founded, renamed, D5), 4 (the people: a tile untoggled stays,
// the sentence, "Zapisz skład", "Cofnij"), 5 (deleted with the window and "Cofnij"), 6 (a group's people lead to the
// person) and 9 (touch, contrast, dark, 200 %). In personsJournal "Zmyślona paczka" holds Testyna and Łżyna. Only
// made-up people.

const String nb = '\u00a0';

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  Widget groupScreen(int id) => GroupScreen(
    database: db,
    groupId: id,
    clock: () => fixtureNow,
    personScreen: (p) => Scaffold(appBar: AppBar(), body: Text('osoba $p')),
  );

  Future<void> open(
    WidgetTester tester,
    Widget home, {
    ThemeData? theme,
    required bool Function() ready,
  }) async {
    phone(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(theme: theme ?? FriendsheetTheme.light, home: home),
    );
    await until(tester, ready);
    await tester.pumpAndSettle();
  }

  Future<void> openList(WidgetTester tester, {ThemeData? theme}) => open(
    tester,
    GroupsScreen(
      database: db,
      groupScreen: groupScreen,
      clock: () => fixtureNow,
    ),
    theme: theme,
    ready: () => textsOnScreen().any(
      (t) => t.endsWith('grup') || t.endsWith('grupy') || t.endsWith('grupa'),
    ),
  );

  Future<void> openGroup(WidgetTester tester, int id, {ThemeData? theme}) =>
      open(
        tester,
        groupScreen(id),
        theme: theme,
        ready: () => textsOnScreen().any((t) => t.startsWith('Do przejścia')),
      );

  Finder node(String label) => find.bySemanticsLabel(label);
  Finder inSheet(Finder f) =>
      find.descendant(of: find.byType(BottomSheet), matching: f);
  LipButton lip(WidgetTester tester, String label) =>
      tester.widget<LipButton>(findButton(label));
  Future<void> tapAndSettle(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<List<(int, int)>> places(WidgetTester tester, int g) async => [
    for (final r in (await tester.runAsync(
      () => rows(
        db,
        'SELECT person_id, position FROM group_members WHERE group_id = ? ORDER BY position',
        [g],
      ),
    ))!)
      (r['person_id']! as int, r['position']! as int),
  ];

  group('the list of groups (#GL1–#GL3, D2 = GR-a)', () {
    testWidgets(
      'the count, the Polish alphabet, "12 osób"; a row opens the group; back — read again',
      (tester) async {
        await tester.runAsync(() async {
          final int g = await createGroup(
            db,
            'Wymyślona drużyna',
            now: fixtureNow,
          );
          await setMembers(db, {
            g: [P.zartomir, P.testynaZ, Q.twinA],
          });
          await createGroup(db, 'Łąkowi zmyśleni', now: fixtureNow);
        });
        await openList(tester);
        expect(find.text('3${nb}grupy'), findsOneWidget);
        final List<double> ys = [
          for (final String l in [
            'Łąkowi zmyśleni, jeszcze nikogo',
            'Wymyślona drużyna, 3${nb}osoby',
            'Zmyślona paczka, 2${nb}osoby',
          ])
            tester.getTopLeft(node(l)).dy,
        ];
        expect(ys, [...ys]..sort());
        await tapAndSettle(tester, node('Zmyślona paczka, 2${nb}osoby'));
        await until(
          tester,
          () => textsOnScreen().any((t) => t.startsWith('Do przejścia')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Zmyślona paczka'), findsOneWidget);
        await tester.runAsync(() => renameGroup(db, paczkaId, 'Ąbel zmyślony'));
        await tester.pageBack();
        await until(tester, () => textsOnScreen().contains('Ąbel zmyślony'));
      },
    );

    testWidgets('no group: "Jeszcze nie ma grup." and how to found one', (
      tester,
    ) async {
      await tester.runAsync(() => deleteGroup(db, paczkaId));
      await openList(tester);
      expect(find.text('Jeszcze nie ma grup.'), findsOneWidget);
      expect(
        find.text('Grupę założysz przyciskiem „Nowa grupa”.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'condition 3, "Nowa grupa" (#G8): D5 says "Taka grupa już jest." and keeps the button off; the counter from 40; '
      'a new name → the empty group (#G6) with "Założono grupę."',
      (tester) async {
        await openList(tester);
        await tapAndSettle(tester, find.text('Nowa grupa'));
        expect(inSheet(find.text('Nowa grupa')), findsOneWidget);
        expect(lip(tester, 'Załóż grupę').onPressed, isNull);
        await tester.enterText(
          inSheet(find.byType(TextField)),
          ' zmyslona PACZKA ',
        );
        await settleIo(tester);
        expect(find.text('Taka grupa już jest.'), findsOneWidget);
        expect(lip(tester, 'Załóż grupę').onPressed, isNull);
        await tester.enterText(inSheet(find.byType(TextField)), 'x' * 39);
        await tester.pump();
        expect(find.textContaining('/50'), findsNothing);
        await tester.enterText(inSheet(find.byType(TextField)), 'x' * 40);
        await tester.pump();
        expect(find.text('40/50'), findsOneWidget);
        await tester.enterText(inSheet(find.byType(TextField)), 'y' * 60);
        await tester.pump();
        expect(
          tester
              .widget<TextField>(inSheet(find.byType(TextField)))
              .controller!
              .text,
          'x' * 40,
          reason: 'the 51st unit is not taken (as a meeting\'s name)',
        );
        await tester.enterText(
          inSheet(find.byType(TextField)),
          'Wymyślona trójka',
        );
        await tester.pump();
        expect(lip(tester, 'Załóż grupę').onPressed, isNotNull);
        await tester.tap(findButton('Załóż grupę'));
        await until(
          tester,
          () => textsOnScreen().contains('Jeszcze nikogo tu nie ma.'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Wymyślona trójka'), findsOneWidget);
        expect(find.text('jeszcze nikogo'), findsOneWidget);
        expect(find.text('Zmień skład'), findsNothing);
        expect(findButton('Dodaj osoby'), findsOneWidget);
        expect(find.text('Założono grupę.'), findsOneWidget);
        final List<Map<String, Object?>> row = (await tester.runAsync(
          () => rows(
            db,
            "SELECT * FROM friend_groups WHERE name = 'Wymyślona trójka'",
          ),
        ))!;
        expect(row.single['legacy_id'], isNull);
        expect(row.single['icon'], isNull);
      },
    );
  });

  group('a group (#G1–#G11)', () {
    testWidgets(
      'condition 6: the header, the reminder, the people in the group\'s order; a row → the person',
      (tester) async {
        await openGroup(tester, paczkaId);
        expect(find.text('Zmyślona paczka'), findsOneWidget);
        expect(find.text('2${nb}osoby'), findsOneWidget);
        final double testyna = tester
            .getTopLeft(
              node('Testyna Wymyślińska, 3${nb}spotkania, ostatnio 2026-12-14'),
            )
            .dy;
        final Finder lzyna = find.bySemanticsLabel(
          RegExp(r'^Łżyna Zmyślona, '),
        );
        expect(tester.getTopLeft(lzyna).dy, greaterThan(testyna));
        await tapAndSettle(tester, lzyna);
        expect(find.text('osoba ${P.lzyna}'), findsOneWidget);
      },
    );

    testWidgets(
      'condition 4, "Zmień skład" (#G9): an untoggled tile stays without ✓, the sentence, "Zapisz" off without a change; '
      'a suggestion joins at the end; "Zapisano skład grupy." → "Cofnij" → the fingerprint of before',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await openGroup(tester, paczkaId);
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await tapAndSettle(tester, find.text('Zmień skład'));
        expect(inSheet(find.text('Skład grupy')), findsOneWidget);
        expect(inSheet(find.text('W${nb}grupie')), findsOneWidget);
        expect(lip(tester, 'Zapisz skład').onPressed, isNull);
        await tapAndSettle(tester, inSheet(find.text('Łżyna')));
        final SemanticsData tile = tester
            .getSemantics(node('Łżyna Zmyślona, odejdzie po zapisie'))
            .getSemanticsData();
        expect(tile.flagsCollection.isSelected, Tristate.isFalse);
        expect(inSheet(find.text('Łżyna')), findsOneWidget, reason: 'it stays');
        expect(find.text('Odejdzie 1${nb}osoba'), findsOneWidget);
        expect(lip(tester, 'Zapisz skład').onPressed, isNotNull);
        // Toggled back: no change, no sentence.
        await tapAndSettle(tester, inSheet(find.text('Łżyna')));
        expect(find.textContaining('dejdzie'), findsNothing);
        expect(lip(tester, 'Zapisz skład').onPressed, isNull);
        await tapAndSettle(tester, inSheet(find.text('Łżyna')));
        // The search: nobody already chosen, the made-up person found without Polish letters.
        await tester.enterText(inSheet(find.byType(TextField)), 'zart');
        await tester.pumpAndSettle();
        expect(inSheet(find.text('Żartomir Testowy')), findsOneWidget);
        await tester.enterText(inSheet(find.byType(TextField)), 'testyna wym');
        await tester.pumpAndSettle();
        expect(inSheet(find.text('Testyna Wymyślińska')), findsNothing);
        await tester.enterText(inSheet(find.byType(TextField)), 'xyz');
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Nikt nie pasuje do „xyz”. Nową osobę dodasz na liście osób.',
          ),
          findsOneWidget,
        );
        await tester.enterText(inSheet(find.byType(TextField)), 'zart');
        await tester.pumpAndSettle();
        await tapAndSettle(tester, inSheet(find.text('Żartomir Testowy')));
        expect(
          tester
              .widget<TextField>(inSheet(find.byType(TextField)))
              .controller!
              .text,
          isEmpty,
        );
        expect(node('Żartomir Testowy, dołączy po zapisie'), findsOneWidget);
        expect(find.text('Dołączy 1${nb}osoba · odejdzie 1'), findsOneWidget);
        expect(
          node('Dołączy 1${nb}osoba, odejdzie 1'),
          findsOneWidget,
          reason: 'commas for the reader',
        );
        await tester.tap(findButton('Zapisz skład'));
        await until(
          tester,
          () => textsOnScreen().contains('Zapisano skład grupy.'),
        );
        await tester.pumpAndSettle();
        expect(await places(tester, paczkaId), [
          (P.testyna, 0),
          (P.zartomir, 1),
        ]);
        expect(
          find.bySemanticsLabel(RegExp(r'^Łżyna Zmyślona, ')),
          findsNothing,
        );
        await tester.tap(find.text('Cofnij'));
        await until(
          tester,
          () => find
              .bySemanticsLabel(RegExp(r'^Łżyna Zmyślona, '))
              .evaluate()
              .isNotEmpty,
        );
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
        semantics.dispose();
      },
    );

    testWidgets('#G6: "Dodaj osoby" opens the sheet with the field active', (
      tester,
    ) async {
      final int g = (await tester.runAsync(
        () => createGroup(db, 'Pusta zmyślona', now: fixtureNow),
      ))!;
      await openGroup(tester, g);
      expect(find.text('Jeszcze nikogo tu nie ma.'), findsOneWidget);
      await tapAndSettle(tester, findButton('Dodaj osoby'));
      final EditableText field = tester.widget<EditableText>(
        inSheet(find.byType(EditableText)),
      );
      expect(field.focusNode.hasFocus, isTrue);
      expect(inSheet(find.text('W${nb}grupie')), findsNothing);
    });

    testWidgets(
      '#G8 with two imported groups of one name: the untouched field is no repetition; another group\'s name typed is',
      (tester) async {
        await tester.runAsync(
          () => db
              .into(db.friendGroups)
              .insert(
                FriendGroupsCompanion.insert(
                  id: const Value(2),
                  legacyId: const Value('ZmyslonaGrupa2'),
                  name: 'Zmyślona paczka',
                ),
              ),
        );
        await openGroup(tester, paczkaId);
        await tapAndSettle(tester, find.text('Popraw'));
        expect(find.text('Taka grupa już jest.'), findsNothing);
        await tester.enterText(
          inSheet(find.byType(TextField)),
          'Zmyślona paczka ',
        );
        await tester.pump();
        expect(find.text('Taka grupa już jest.'), findsOneWidget);
        expect(lip(tester, 'Zapisz zmiany').onPressed, isNull);
      },
    );

    testWidgets(
      'condition 3, "Popraw" (#G8): unchanged keeps "Zapisz zmiany" off; a new name → "Zapisano zmiany."',
      (tester) async {
        await openGroup(tester, paczkaId);
        await tapAndSettle(tester, find.text('Popraw'));
        expect(inSheet(find.text('Popraw grupę')), findsOneWidget);
        expect(lip(tester, 'Zapisz zmiany').onPressed, isNull);
        await tester.enterText(
          inSheet(find.byType(TextField)),
          ' Zmyślona paczka ',
        );
        await tester.pump();
        expect(
          lip(tester, 'Zapisz zmiany').onPressed,
          isNull,
          reason: 'trimmed: as stored',
        );
        await tester.enterText(
          inSheet(find.byType(TextField)),
          'Testowa paczka',
        );
        await tester.pump();
        await tester.tap(findButton('Zapisz zmiany'));
        await until(tester, () => textsOnScreen().contains('Zapisano zmiany.'));
        await tester.pumpAndSettle();
        expect(find.text('Testowa paczka'), findsOneWidget);
      },
    );

    testWidgets(
      'condition 5, ⋮ → "Usuń grupę" (#G10): the window says the people stay; the list with "Usunięto grupę „…”." → '
      '"Cofnij" → the fingerprint of before',
      (tester) async {
        await openList(tester);
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await tapAndSettle(tester, node('Zmyślona paczka, 2${nb}osoby'));
        await until(
          tester,
          () => textsOnScreen().any((t) => t.startsWith('Do przejścia')),
        );
        await tester.pumpAndSettle();
        await tapAndSettle(tester, find.byTooltip('Więcej'));
        await tapAndSettle(tester, find.text('Usuń grupę'));
        expect(find.text('Usunąć grupę „Zmyślona paczka”?'), findsOneWidget);
        expect(
          find.text(
            'Grupa zniknie z${nb}dziennika. 2${nb}osoby i${nb}ich spotkania zostają.',
          ),
          findsOneWidget,
        );
        await tapAndSettle(tester, find.text('Zostaw'));
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
        await tapAndSettle(tester, find.byTooltip('Więcej'));
        await tapAndSettle(tester, find.text('Usuń grupę'));
        await tester.tap(find.text('Usuń'));
        await until(
          tester,
          () => textsOnScreen().contains('Usunięto grupę „Zmyślona paczka”.'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Jeszcze nie ma grup.'), findsOneWidget);
        await tester.tap(find.text('Cofnij'));
        await until(
          tester,
          () => find
              .bySemanticsLabel('Zmyślona paczka, 2${nb}osoby')
              .evaluate()
              .isNotEmpty,
        );
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
      },
    );

    testWidgets('an empty group\'s window says only that it goes', (
      tester,
    ) async {
      final int g = (await tester.runAsync(
        () => createGroup(db, 'Pusta zmyślona', now: fixtureNow),
      ))!;
      await openGroup(tester, g);
      await tapAndSettle(tester, find.byTooltip('Więcej'));
      await tapAndSettle(tester, find.text('Usuń grupę'));
      expect(find.text('Grupa zniknie z${nb}dziennika.'), findsOneWidget);
    });
  });

  group('condition 9: touch, contrast, dark, 200 %', () {
    for (final (String name, ThemeData theme) in [
      ('light', FriendsheetTheme.light),
      ('dark', FriendsheetTheme.dark),
    ]) {
      testWidgets(
        '$name: the list, the group, the sheets of the name and of the people — targets, labels, contrast, taps',
        (tester) async {
          final SemanticsHandle semantics = tester.ensureSemantics();
          await openList(tester, theme: theme);
          await expectTouchAndContrast(tester);
          await openGroup(tester, paczkaId, theme: theme);
          await expectTouchAndContrast(tester);
          await tapAndSettle(tester, find.text('Zmień skład'));
          await tapAndSettle(tester, inSheet(find.text('Łżyna')));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await tester.enterText(inSheet(find.byType(TextField)), 'zart');
          await tester.pumpAndSettle();
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await openGroup(tester, paczkaId, theme: theme);
          await tapAndSettle(tester, find.text('Popraw'));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          semantics.dispose();
        },
      );
    }

    testWidgets(
      '200 % at 360 dp, a group of 25: no overflow; in "Skład grupy" the field and "Zapisz skład" stay on screen '
      'while the tiles scroll; typing puts the button under the suggestions',
      (tester) async {
        await tester.runAsync(() async {
          final List<int> people = [];
          for (int i = 0; i < 25; i++) {
            people.add(
              await db
                  .into(db.persons)
                  .insert(
                    PersonsCompanion.insert(
                      firstName: 'Wymyślon$i',
                      lastName: const Value('Testowy-Przykładowski'),
                      createdAt: DateTime.utc(2026),
                    ),
                  ),
            );
          }
          await setMembers(db, {paczkaId: people});
        });
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await openGroup(tester, paczkaId);
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tapAndSettle(tester, find.text('Zmień skład'));
        expect(tester.takeException(), isNull);
        final Rect field = tester.getRect(inSheet(find.byType(TextField)));
        final Rect save = tester.getRect(findButton('Zapisz skład'));
        expect(field.top, greaterThan(0));
        expect(save.bottom, lessThanOrEqualTo(800));
        expect(save.top, greaterThan(field.bottom));
        // Two lines a tile (przegląd `ui`): a long name is not cut to one.
        expect(
          tester.widget<Text>(inSheet(find.text('Wymyślon1'))).maxLines,
          2,
        );
        await tester.enterText(inSheet(find.byType(TextField)), 'wymyslon1');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // The keyboard up (367 dp) after a tile was toggled: no overflow; the sentence and "Zapisz skład" scroll
        // at the end of the tiles (przegląd `ui` 2026-12-17, point 6). The test font's square glyphs wrap the title to two
        // lines, which a phone does not; the worst real case — 433 dp of Gboard with its strip — was checked on the
        // emulator (qa 2026-12-17).
        await tester.enterText(inSheet(find.byType(TextField)), '');
        await tester.pumpAndSettle();
        await tapAndSettle(tester, inSheet(find.text('Wymyślon2')));
        tester.view.viewInsets = const FakeViewPadding(bottom: 1100);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Odejdzie 1${nb}osoba'), findsOneWidget);
      },
    );
  });
}
