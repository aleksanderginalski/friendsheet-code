import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/meeting_screen.dart';
import 'package:friendsheet/app/new_meeting_screen.dart';
import 'package:friendsheet/app/person_meetings_screen.dart';
import 'package:friendsheet/app/person_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/persons/person_details.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';
import '../support/screen_helpers.dart';

// ISSUE-012, a person's screen and its sheets (vault 05_DESIGN/osoba.md #R1–#R14; D1 = b, D2: #P4 → osoba, D3 = K2,
// D4 = G1, D5 = "wszystko"): conditions 2 (the person in full), 4 (the name corrected, R-c), 5 (nicknames, K2),
// 6 (birthday, R-e, R-f), 7 (the twin's panel), 8 (D1 = b) and 11 (touch, contrast, dark, 200 %). Only made-up people.

const String nb = ' ';

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  Future<void> openPerson(
    WidgetTester tester,
    int id, {
    ThemeData? theme,
  }) async {
    phone(tester);
    // A fresh screen each time: the same widget type in the same place would keep the last person's state.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? FriendsheetTheme.light,
        home: PersonScreen(
          database: db,
          personId: id,
          clock: () => fixtureNow,
          meetingsScreen: (p) =>
              Scaffold(appBar: AppBar(), body: Text('spotkania $p')),
          personScreen: (p) =>
              Scaffold(appBar: AppBar(), body: Text('osoba $p')),
          twinsScreen: (_) =>
              Scaffold(appBar: AppBar(), body: const Text('bliźniacy')),
          groupScreen: (g) =>
              Scaffold(appBar: AppBar(), body: Text('grupa $g')),
        ),
      ),
    );
    await until(
      tester,
      () => textsOnScreen().any((t) => t.startsWith('Do przejścia')),
    );
    await tester.pumpAndSettle();
  }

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

  Future<Map<String, Object?>> person(WidgetTester tester, int id) async =>
      (await tester.runAsync(
        () => rows(db, 'SELECT * FROM persons WHERE id = ?', [id]),
      ))!.single;
  Future<List<String>> nicknames(WidgetTester tester, int id) async => [
    for (final r in (await tester.runAsync(
      () => rows(
        db,
        'SELECT content FROM nicknames WHERE person_id = ? ORDER BY position',
        [id],
      ),
    ))!)
      r['content']! as String,
  ];

  group('condition 2: the person in full (#R2–#R8)', () {
    testWidgets(
      'Testyna W.: name, reminder, meetings, birthday, nicknames (K2), pair and group (G1) — in that order',
      (tester) async {
        await openPerson(tester, P.testyna);
        expect(find.text('Testyna Wymyślińska'), findsOneWidget);
        expect(
          find.text(
            'Do przejścia wpisuj i${nb}poprawiaj wszystko w${nb}starej aplikacji. Zmiana zrobiona tutaj zatrzyma '
            'następne wczytanie kopii.',
          ),
          findsOneWidget,
        );
        expect(find.text('3${nb}spotkania · od 2009'), findsOneWidget);
        expect(
          find.text('ostatnio 2026-12-14 ·${nb}2${nb}dni temu'),
          findsOneWidget,
        );
        expect(
          node('Urodziny: 14${nb}marca, za${nb}88${nb}dni'),
          findsOneWidget,
        );
        expect(node('Zmyślka, pierwsza, na kafelkach'), findsOneWidget);
        expect(node('Testowa'), findsOneWidget);
        expect(node('Para: Przykładek Zmyślony'), findsOneWidget);
        expect(find.text('Zmyślona paczka ·${nb}2${nb}osoby'), findsOneWidget);
        final List<double> tops = [
          for (final String t in [
            'Testyna Wymyślińska',
            'Ksywki',
            'Para',
            'Grupy',
          ])
            tester.getTopLeft(find.text(t)).dy,
        ];
        expect(tops, [...tops]..sort());
        expect(
          tester.getTopLeft(find.text('3${nb}spotkania · od 2009')).dy,
          lessThan(tester.getTopLeft(find.text('Urodziny')).dy),
        );
      },
    );

    testWidgets(
      'a person written down nowhere: the quiet states — from ISSUE-013 (R-h) "Bez pary." and "W żadnej grupie." '
      'with their actions',
      (tester) async {
        await openPerson(tester, P.zartomir);
        expect(find.text('Jeszcze bez spotkań.'), findsOneWidget);
        expect(node('Urodziny: nie wpisane'), findsOneWidget);
        expect(find.text('Dodaj'), findsOneWidget);
        expect(find.text('Bez ksywki.'), findsOneWidget);
        expect(find.text('Para'), findsOneWidget);
        expect(find.text('Bez pary.'), findsOneWidget);
        expect(find.text('Połącz w${nb}parę'), findsOneWidget);
        expect(find.text('Rozłącz parę'), findsNothing);
        expect(find.text('Grupy'), findsOneWidget);
        expect(find.text('W$nbżadnej grupie.'), findsOneWidget);
        expect(find.text('Zmień grupy'), findsOneWidget);
        final SemanticsData row = tester
            .getSemantics(node('Jeszcze bez spotkań.'))
            .getSemanticsData();
        expect(
          row.hasAction(SemanticsAction.tap),
          isFalse,
          reason: 'nothing to show',
        );
      },
    );

    testWidgets(
      'the meetings lead to the person\'s meetings, the pair to the other person; back — read again',
      (tester) async {
        await openPerson(tester, P.testyna);
        await tapAndSettle(
          tester,
          node('3${nb}spotkania razem, od 2009, ostatnio 2026-12-14'),
        );
        expect(find.text('spotkania ${P.testyna}'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tapAndSettle(tester, node('Para: Przykładek Zmyślony'));
        expect(find.text('osoba ${P.przykladek}'), findsOneWidget);
      },
    );
  });

  group('condition 7: the twin\'s panel (#R3)', () {
    testWidgets(
      'one twin: "Jest druga osoba…", "Pokaż drugą" → that person; "Dopisz ksywkę" → saved, the panel gone',
      (tester) async {
        await openPerson(tester, Q.twinA);
        expect(
          find.text(
            'Jest druga osoba „Testowina Wymyślińska”, też bez ksywki. Na kafelkach „Nowego spotkania” obie wyglądają '
            'tak samo.',
          ),
          findsOneWidget,
        );
        await tapAndSettle(tester, find.text('Pokaż drugą'));
        expect(find.text('osoba ${Q.twinB}'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tapAndSettle(tester, find.text('Dopisz ksywkę').first);
        expect(find.text('Dopisz ksywkę'), findsWidgets);
        await tester.enterText(
          inSheet(find.byType(TextField)),
          'Zmyślinka druga',
        );
        await tester.pump();
        await tester.tap(findButton('Zapisz ksywkę'));
        await until(tester, () => textsOnScreen().contains('Zapisano ksywkę.'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Jest druga osoba'), findsNothing);
        expect(await nicknames(tester, Q.twinA), ['Zmyślinka druga']);
      },
    );

    testWidgets(
      'two and more: "Są jeszcze N osoby…" and "Pokaż wszystkie" → the list with the filter',
      (tester) async {
        await tester.runAsync(
          () => db
              .into(db.persons)
              .insert(
                PersonsCompanion.insert(
                  firstName: 'Testowina',
                  lastName: const Value('Wymyślińska'),
                  createdAt: fixtureNow,
                ),
              ),
        );
        await openPerson(tester, Q.twinA);
        expect(
          find.text(
            'Są jeszcze 2${nb}osoby „Testowina Wymyślińska”, też bez ksywki. Na kafelkach „Nowego spotkania” wszystkie '
            'wyglądają tak samo.',
          ),
          findsOneWidget,
        );
        await tapAndSettle(tester, find.text('Pokaż wszystkie'));
        expect(find.text('bliźniacy'), findsOneWidget);
      },
    );
  });

  group('condition 6: the birthday (#R5, #R11, #R13, #R14)', () {
    testWidgets(
      'the date chosen, saving waits for a change; 31 → April: the day off with a sentence; 30 April saved',
      (tester) async {
        await openPerson(tester, P.testyna);
        await tapAndSettle(
          tester,
          node('Urodziny: 14${nb}marca, za${nb}88${nb}dni'),
        );
        expect(inSheet(find.text('Urodziny')), findsOneWidget);
        expect(lip(tester, 'Zapisz urodziny').onPressed, isNull);
        await tapAndSettle(tester, inSheet(find.text('31')));
        expect(lip(tester, 'Zapisz urodziny').onPressed, isNotNull);
        await tapAndSettle(tester, inSheet(find.text('kwi')));
        expect(
          find.text('Ten miesiąc nie ma 31. dnia — wybierz dzień.'),
          findsOneWidget,
        );
        expect(inSheet(find.text('31')), findsNothing);
        expect(lip(tester, 'Zapisz urodziny').onPressed, isNull);
        await tapAndSettle(tester, inSheet(find.text('30')));
        await tester.tap(findButton('Zapisz urodziny'));
        await until(
          tester,
          () => textsOnScreen().contains('Zapisano urodziny.'),
        );
        final Map<String, Object?> row = await person(tester, P.testyna);
        expect((row['birth_month'], row['birth_day']), (4, 30));
      },
    );

    testWidgets(
      'February has 29 days; a person without a date: no "Usuń datę"',
      (tester) async {
        await openPerson(tester, P.zartomir);
        await tapAndSettle(tester, node('Urodziny: nie wpisane'));
        expect(find.text('Usuń datę'), findsNothing);
        await tapAndSettle(tester, inSheet(find.text('lut')));
        expect(inSheet(find.text('29')), findsOneWidget);
        expect(inSheet(find.text('30')), findsNothing);
        await tapAndSettle(tester, inSheet(find.text('29')));
        await tester.tap(findButton('Zapisz urodziny'));
        await until(
          tester,
          () => textsOnScreen().contains('Zapisano urodziny.'),
        );
        final Map<String, Object?> row = await person(tester, P.zartomir);
        expect((row['birth_month'], row['birth_day']), (2, 29));
      },
    );

    testWidgets(
      '"Usuń datę" → the window → "Usunięto urodziny." with "Cofnij" → the fingerprint of before',
      (tester) async {
        await openPerson(tester, P.testyna);
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await tapAndSettle(
          tester,
          node('Urodziny: 14${nb}marca, za${nb}88${nb}dni'),
        );
        await tapAndSettle(tester, find.text('Usuń datę'));
        expect(find.text('Usunąć urodziny?'), findsOneWidget);
        expect(
          find.text('Data 14${nb}marca zniknie. Osoba zostaje.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Usuń'));
        await until(
          tester,
          () => textsOnScreen().contains('Usunięto urodziny.'),
        );
        await tester.pumpAndSettle();
        expect(node('Urodziny: nie wpisane'), findsOneWidget);
        await tester.tap(find.text('Cofnij'));
        await until(
          tester,
          () => find
              .bySemanticsLabel('Urodziny: 14${nb}marca, za${nb}88${nb}dni')
              .evaluate()
              .isNotEmpty,
        );
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
      },
    );
  });

  group('condition 5: nicknames (#R6, #R10, K2)', () {
    testWidgets('added at the end; empty and repeated cannot be saved', (
      tester,
    ) async {
      await openPerson(tester, P.testyna);
      await tapAndSettle(tester, find.text('Dopisz ksywkę'));
      expect(lip(tester, 'Zapisz ksywkę').onPressed, isNull);
      await tester.enterText(inSheet(find.byType(TextField)), ' zmyslka ');
      await tester.pump();
      expect(find.text('Ta ksywka już jest.'), findsOneWidget);
      expect(lip(tester, 'Zapisz ksywkę').onPressed, isNull);
      await tester.enterText(inSheet(find.byType(TextField)), 'Testowiec');
      await tester.pump();
      await tester.tap(findButton('Zapisz ksywkę'));
      await until(tester, () => textsOnScreen().contains('Zapisano ksywkę.'));
      expect(await nicknames(tester, P.testyna), [
        'Zmyślka',
        'Testowa',
        'Testowiec',
      ]);
    });

    testWidgets(
      'corrected in its place; "Ustaw jako pierwszą" — not for the first one',
      (tester) async {
        await openPerson(tester, P.testyna);
        await tapAndSettle(tester, node('Zmyślka, pierwsza, na kafelkach'));
        expect(find.text('Popraw ksywkę'), findsOneWidget);
        expect(find.text('Ustaw jako pierwszą'), findsNothing);
        await tester.tap(find.byTooltip('Zamknij').last);
        await tester.pumpAndSettle();
        await tapAndSettle(tester, node('Testowa'));
        expect(
          tester
              .widget<TextField>(inSheet(find.byType(TextField)))
              .controller!
              .text,
          'Testowa',
        );
        expect(
          lip(tester, 'Zapisz ksywkę').onPressed,
          isNull,
          reason: 'unchanged',
        );
        await tester.tap(find.text('Ustaw jako pierwszą'));
        await until(
          tester,
          () => textsOnScreen().contains('Ksywka jest teraz pierwsza.'),
        );
        expect(await nicknames(tester, P.testyna), ['Testowa', 'Zmyślka']);
        await tester.pumpAndSettle();
        await tapAndSettle(tester, node('Zmyślka'));
        await tester.enterText(
          inSheet(find.byType(TextField)),
          'Zmyślka poprawiona',
        );
        await tester.pump();
        await tester.tap(findButton('Zapisz ksywkę'));
        // The bar "Ksywka jest teraz pierwsza." goes first: let the next one take its place.
        await settleIo(tester);
        await tester.pumpAndSettle();
        expect(find.text('Zapisano ksywkę.'), findsOneWidget);
        expect(await nicknames(tester, P.testyna), [
          'Testowa',
          'Zmyślka poprawiona',
        ]);
      },
    );

    testWidgets(
      'deleted with the window and "Cofnij": back in its place, the fingerprint of before',
      (tester) async {
        await openPerson(tester, P.testyna);
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await tapAndSettle(tester, node('Zmyślka, pierwsza, na kafelkach'));
        await tapAndSettle(tester, find.text('Usuń ksywkę'));
        expect(find.text('Usunąć ksywkę „Zmyślka”?'), findsOneWidget);
        expect(find.text('Osoba zostaje.'), findsOneWidget);
        await tester.tap(find.text('Usuń'));
        await until(tester, () => textsOnScreen().contains('Usunięto ksywkę.'));
        expect(await nicknames(tester, P.testyna), ['Testowa']);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cofnij'));
        await until(
          tester,
          () => find
              .bySemanticsLabel('Zmyślka, pierwsza, na kafelkach')
              .evaluate()
              .isNotEmpty,
        );
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
      },
    );

    testWidgets(
      'the last nickname of a name twin: the window says the tiles will look the same',
      (tester) async {
        await openPerson(tester, Q.twinNick);
        await tapAndSettle(tester, node('Zmyślinka'));
        await tapAndSettle(tester, find.text('Usuń ksywkę'));
        expect(
          find.text(
            'Bez niej „Testowina Wymyślińska” będzie wyglądać tak samo jak druga osoba o${nb}tym imieniu.',
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('condition 4: the first and last name (#R12, R-c)', () {
    testWidgets(
      'unchanged — saving waits; corrected → "Zapisano zmiany." and the new name',
      (tester) async {
        await openPerson(tester, P.zartomir);
        await tapAndSettle(tester, find.text('Popraw'));
        expect(find.text('Popraw osobę'), findsOneWidget);
        expect(lip(tester, 'Zapisz zmiany').onPressed, isNull);
        await tester.enterText(
          inSheet(find.byType(TextField)).at(0),
          'Żartomirek',
        );
        await tester.pump();
        await tester.tap(findButton('Zapisz zmiany'));
        await until(tester, () => textsOnScreen().contains('Zapisano zmiany.'));
        await tester.pumpAndSettle();
        expect(find.text('Żartomirek Testowy'), findsOneWidget);
      },
    );

    testWidgets('a new twin needs a nickname, written with the name', (
      tester,
    ) async {
      await openPerson(tester, P.zartomir);
      await tapAndSettle(tester, find.text('Popraw'));
      await until(
        tester,
        () => true,
        rounds: 20,
      ); // the others are read for the twin rule
      await tester.enterText(inSheet(find.byType(TextField)).at(0), 'Testyna');
      await tester.enterText(
        inSheet(find.byType(TextField)).at(1),
        'Wymyslinska',
      );
      await tester.pump();
      expect(
        find.text(
          'Taka osoba już jest: Testyna Wymyślińska (ksywka: Zmyślka).',
        ),
        findsOneWidget,
      );
      expect(lip(tester, 'Zapisz zmiany').onPressed, isNull);
      await tester.enterText(inSheet(find.byType(TextField)).at(2), 'Zmyślak');
      await tester.pump();
      await tester.tap(findButton('Zapisz zmiany'));
      await until(tester, () => textsOnScreen().contains('Zapisano zmiany.'));
      expect(await nicknames(tester, P.zartomir), ['Zmyślak']);
    });
  });

  group('condition 8 (D1 = b): ⋮ → "Usuń osobę"', () {
    testWidgets(
      'written down somewhere: the window says where, nothing deleted',
      (tester) async {
        await openPerson(tester, P.testyna);
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await tapAndSettle(tester, find.byTooltip('Więcej'));
        await tapAndSettle(tester, find.text('Usuń osobę'));
        await until(
          tester,
          () => textsOnScreen().contains('Tej osoby nie da się usunąć'),
        );
        expect(
          find.text(
            'Jest w${nb}3${nb}spotkaniach, w${nb}parze i${nb}w${nb}grupie. Usunąć można tylko osobę, której nigdzie nie ma.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
      },
    );

    testWidgets(
      'written down nowhere: the window, then back with what was taken',
      (tester) async {
        phone(tester);
        Object? popped;
        await tester.pumpWidget(
          MaterialApp(
            theme: FriendsheetTheme.light,
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    popped = await Navigator.of(context).push<Object?>(
                      MaterialPageRoute(
                        builder: (_) => PersonScreen(
                          database: db,
                          personId: P.zartomir,
                          clock: () => fixtureNow,
                        ),
                      ),
                    );
                  },
                  child: const Text('otwórz'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('otwórz'));
        await until(tester, () => find.text('Ksywki').evaluate().isNotEmpty);
        await tester.pumpAndSettle();
        await tapAndSettle(tester, find.byTooltip('Więcej'));
        await tapAndSettle(tester, find.text('Usuń osobę'));
        await until(tester, () => textsOnScreen().contains('Usunąć osobę?'));
        expect(
          find.text('Żartomir Testowy zniknie z${nb}dziennika.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Usuń'));
        await until(tester, () => popped != null);
        expect(popped, isA<PersonDeleted>());
        expect((popped! as PersonDeleted).name, 'Żartomir Testowy');
        expect(
          await tester.runAsync(
            () => rows(db, 'SELECT id FROM persons WHERE id = ?', [P.zartomir]),
          ),
          isEmpty,
        );
      },
    );

    test('where a person is written down, in Polish', () {
      expect(
        whereWritten(
          const PersonLinks(
            meetings: 1,
            groups: 2,
            pair: false,
            topics: 1,
            photos: 5,
          ),
        ),
        'w${nb}spotkaniu, w${nb}2${nb}grupach, w${nb}temacie do rozmowy i${nb}na 5${nb}zdjęciach',
      );
      expect(
        whereWritten(
          const PersonLinks(
            meetings: 0,
            groups: 0,
            pair: true,
            topics: 0,
            photos: 0,
          ),
        ),
        'w${nb}parze',
      );
    });
  });

  group('przegląd `ui` 2026-12-17: the fixes', () {
    testWidgets(
      'five other twins: "Jest jeszcze 5 osób…" (not "Są"); the panel\'s buttons on the background\'s face',
      (tester) async {
        await tester.runAsync(() async {
          for (int i = 0; i < 4; i++) {
            await db
                .into(db.persons)
                .insert(
                  PersonsCompanion.insert(
                    firstName: 'Testowina',
                    lastName: const Value('Wymyślińska'),
                    createdAt: fixtureNow,
                  ),
                );
          }
        });
        await openPerson(tester, Q.twinA);
        expect(
          find.text(
            'Jest jeszcze 5${nb}osób „Testowina Wymyślińska”, też bez ksywki. Na kafelkach „Nowego spotkania” '
            'wszystkie wyglądają tak samo.',
          ),
          findsOneWidget,
        );
        for (final String label in ['Dopisz ksywkę', 'Pokaż wszystkie']) {
          final ButtonStyle? style = tester
              .widget<TextButton>(find.widgetWithText(TextButton, label).first)
              .style;
          expect(
            style?.backgroundColor?.resolve(<WidgetState>{}),
            FriendsheetPalette.light.background,
            reason: label,
          );
        }
      },
    );

    testWidgets('one nickname: "… razem z ksywką."', (tester) async {
      await tester.runAsync(
        () => db
            .into(db.nicknames)
            .insert(
              NicknamesCompanion.insert(
                personId: P.zartomir,
                position: 0,
                content: 'Zmyślak',
              ),
            ),
      );
      await openPerson(tester, P.zartomir);
      await tapAndSettle(tester, find.byTooltip('Więcej'));
      await tapAndSettle(tester, find.text('Usuń osobę'));
      await until(tester, () => textsOnScreen().contains('Usunąć osobę?'));
      expect(
        find.text(
          'Żartomir Testowy zniknie z${nb}dziennika razem z${nb}ksywką.',
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'the birthday row without a date has the ink of a text button (its "Dodaj" is green)',
      (tester) async {
        await openPerson(tester, P.zartomir);
        final InkWell ink = tester.widget<InkWell>(
          find.ancestor(
            of: find.text('nie wpisane'),
            matching: find.byType(InkWell),
          ),
        );
        final Color accent = FriendsheetTheme.light.colorScheme.primary;
        expect(ink.highlightColor, accent.withValues(alpha: 0.06));
        expect(ink.splashColor, accent.withValues(alpha: 0.06));
        final InkWell dated = tester.widget<InkWell>(
          find.ancestor(
            of: find.text('Jeszcze bez spotkań.'),
            matching: find.byType(InkWell),
          ),
        );
        expect(dated.highlightColor, isNot(accent.withValues(alpha: 0.06)));
      },
    );

    testWidgets(
      'the group\'s name lines up with the pair\'s (one column of text)',
      (tester) async {
        await openPerson(tester, P.testyna);
        await tester.ensureVisible(
          find.text('Zmyślona paczka ·${nb}2${nb}osoby'),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.text('Zmyślona paczka ·${nb}2${nb}osoby')).dx,
          tester.getTopLeft(find.text('Przykładek Zmyślony')).dx,
        );
      },
    );
  });

  group('D2: a person on the meeting\'s screen (#P4) opens their screen', () {
    testWidgets('the row → the person; back — the meeting', (tester) async {
      phone(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: FriendsheetTheme.light,
          home: MeetingScreen(
            database: db,
            meetingId: M.planszowki,
            clock: () => fixtureNow,
            editScreen: (d) => NewMeetingScreen(database: db, editing: d),
            personScreen: (p) =>
                Scaffold(appBar: AppBar(), body: Text('osoba $p')),
          ),
        ),
      );
      await until(tester, () => textsOnScreen().contains('Co robiliście?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Łżyna Zmyślona'));
      await tester.pumpAndSettle();
      expect(find.text('osoba ${P.lzyna}'), findsOneWidget);
      await tester.pageBack();
      await until(tester, () => textsOnScreen().contains('Co robiliście?'));
    });
  });

  group('the person\'s meetings (#R4 → lista-spotkan.md with the filter)', () {
    testWidgets(
      'only theirs, the filter shown; back clears the typed text, then leaves',
      (tester) async {
        phone(tester);
        await tester.pumpWidget(
          MaterialApp(
            theme: FriendsheetTheme.light,
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => PersonMeetingsScreen(
                        database: db,
                        personId: P.testyna,
                        clock: () => fixtureNow,
                        meetingScreen: (m) =>
                            Scaffold(body: Text('spotkanie $m')),
                      ),
                    ),
                  ),
                  child: const Text('otwórz'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('otwórz'));
        await until(
          tester,
          () => textsOnScreen().any(
            (t) => t.startsWith('Testyna Wymyślińska · '),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Testyna Wymyślińska · 3'), findsOneWidget);
        expect(find.textContaining('Obiad u Przykładka'), findsNothing);
        await tester.enterText(find.byType(TextField), 'kawa');
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(
          find.text('Testyna Wymyślińska · 3'),
          findsOneWidget,
          reason: 'only the text cleared',
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('otwórz'), findsOneWidget);
      },
    );
  });

  group('ISSUE-013: the pair (#R7, #R13–#R15) and the groups (#R8, #R16)', () {
    /// A made-up meeting up to today with [people] — "Najczęściej razem" counts it.
    Future<void> together(WidgetTester tester, int id, List<int> people) =>
        tester.runAsync(() async {
          await db
              .into(db.meetings)
              .insert(
                MeetingsCompanion.insert(
                  id: Value(id),
                  name: 'Wymyślone $id',
                  day: '2026-12-01',
                  weight: 3,
                  createdAt: DateTime.utc(2026),
                  updatedAt: DateTime.utc(2026),
                ),
              );
          for (int i = 0; i < people.length; i++) {
            await db
                .into(db.meetingPersons)
                .insert(
                  MeetingPersonsCompanion.insert(
                    meetingId: id,
                    personId: people[i],
                    position: i,
                  ),
                );
          }
        });

    testWidgets(
      'condition 1, "Połącz w parę" (#R15): "Najczęściej razem" with the meetings together; a tap links — '
      '"Połączono w parę: …" → "Cofnij" → the fingerprint of before',
      (tester) async {
        await together(tester, 101, [P.zartomir, P.lzyna, P.testyna]);
        await together(tester, 102, [P.zartomir, P.lzyna]);
        await together(tester, 103, [P.zartomir, P.testynaZ]);
        await openPerson(tester, P.zartomir);
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await tapAndSettle(tester, find.text('Połącz w${nb}parę'));
        await until(
          tester,
          () => textsOnScreen().contains('Najczęściej razem'),
        );
        await tester.pumpAndSettle();
        // Testyna is in a pair: not a candidate.
        final Finder lzyna = node('Łżyna Zmyślona, 2${nb}spotkania razem');
        final Finder zmyslska = node('Testyna Zmyślska, 1${nb}spotkanie razem');
        expect(lzyna, findsOneWidget);
        expect(zmyslska, findsOneWidget);
        expect(
          tester.getTopLeft(lzyna).dy,
          lessThan(tester.getTopLeft(zmyslska).dy),
        );
        expect(
          inSheet(find.textContaining('Testyna Wymyślińska')),
          findsNothing,
        );
        await tester.tap(lzyna);
        await until(
          tester,
          () =>
              textsOnScreen().contains('Połączono w${nb}parę: Łżyna Zmyślona.'),
        );
        await tester.pumpAndSettle();
        expect(node('Para: Łżyna Zmyślona'), findsOneWidget);
        expect(find.text('Rozłącz parę'), findsOneWidget);
        final Map<String, Object?> pair = (await tester.runAsync(
          () => rows(db, 'SELECT * FROM pairs WHERE person_b_id = ?', [
            P.zartomir,
          ]),
        ))!.single;
        expect(pair['person_a_id'], P.lzyna);
        await tester.tap(find.text('Cofnij'));
        await until(tester, () => textsOnScreen().contains('Bez pary.'));
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
      },
    );

    testWidgets(
      '#R15 without anyone to suggest: the field is active; the search is alphabetical and a person in a pair stands '
      'without an action, saying with whom (R-j)',
      (tester) async {
        await openPerson(tester, P.zartomir);
        await tapAndSettle(tester, find.text('Połącz w${nb}parę'));
        await settleIo(tester);
        await tester.pumpAndSettle();
        expect(find.text('Najczęściej razem'), findsNothing);
        expect(
          tester
              .widget<EditableText>(inSheet(find.byType(EditableText)))
              .focusNode
              .hasFocus,
          isTrue,
        );
        await tester.enterText(inSheet(find.byType(TextField)), 'testyna');
        await tester.pumpAndSettle();
        final Finder paired = node(
          'Testyna Wymyślińska, jest już w${nb}parze: Przykładek Zmyślony',
        );
        final Finder free = find.bySemanticsLabel(
          RegExp(r'^Testyna Zmyślska, '),
        );
        expect(paired, findsOneWidget);
        expect(free, findsOneWidget);
        expect(
          tester
              .getSemantics(paired)
              .getSemanticsData()
              .hasAction(SemanticsAction.tap),
          isFalse,
        );
        expect(
          tester
              .getSemantics(free)
              .getSemanticsData()
              .hasAction(SemanticsAction.tap),
          isTrue,
        );
        expect(
          tester.getTopLeft(paired).dy,
          lessThan(tester.getTopLeft(free).dy),
          reason: 'Wymyślińska before Zmyślska',
        );
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await tester.tap(paired);
        await tester.pumpAndSettle();
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
        await tester.enterText(inSheet(find.byType(TextField)), 'xyz');
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Nikt nie pasuje do „xyz”. Nową osobę dodasz na liście osób.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'condition 2, "Rozłącz parę" (#R13): "Zostaw" keeps it; "Rozłącz" → "Rozłączono parę." → "Cofnij" → the same '
      'id, linked_at and fingerprint',
      (tester) async {
        await openPerson(tester, P.testyna);
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        await tapAndSettle(tester, find.text('Rozłącz parę'));
        expect(find.text('Rozłączyć parę?'), findsOneWidget);
        expect(
          find.text(
            'Testyna Wymyślińska i${nb}Przykładek Zmyślony nie będą już parą. Obie osoby i${nb}ich spotkania zostają.',
          ),
          findsOneWidget,
        );
        await tapAndSettle(tester, find.text('Zostaw'));
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
        await tapAndSettle(tester, find.text('Rozłącz parę'));
        await tester.tap(find.text('Rozłącz'));
        await until(tester, () => textsOnScreen().contains('Rozłączono parę.'));
        await tester.pumpAndSettle();
        expect(find.text('Bez pary.'), findsOneWidget);
        expect(
          await tester.runAsync(() => rows(db, 'SELECT * FROM pairs')),
          isEmpty,
        );
        await tester.tap(find.text('Cofnij'));
        await until(
          tester,
          () => find
              .bySemanticsLabel('Para: Przykładek Zmyślony')
              .evaluate()
              .isNotEmpty,
        );
        expect(await tester.runAsync(() => fingerprintOf(db)), before);
      },
    );

    testWidgets(
      'condition 6, #R8: a group row leads to the group; condition 4, "Zmień grupy" (#R16): tiles alphabetically, the '
      'sentence, "Zapisano grupy." → "Cofnij" → the fingerprint of before',
      (tester) async {
        await tester.runAsync(() async {
          await db
              .into(db.friendGroups)
              .insert(
                FriendGroupsCompanion.insert(
                  id: const Value(2),
                  name: 'Ąbel zmyślony',
                ),
              );
          await db
              .into(db.groupMembers)
              .insert(
                GroupMembersCompanion.insert(
                  groupId: 2,
                  personId: P.lzyna,
                  position: 0,
                ),
              );
        });
        await openPerson(tester, P.testyna);
        final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
        final Finder paczka = node('Zmyślona paczka, 2${nb}osoby');
        await tapAndSettle(tester, paczka);
        expect(find.text('grupa $paczkaId'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tapAndSettle(tester, find.text('Zmień grupy'));
        expect(inSheet(find.text('Grupy')), findsOneWidget);
        expect(lip(tester, 'Zapisz grupy').onPressed, isNull);
        // The reading order of the wrapped tiles: the row first, then the place in it.
        double order(String text) {
          final Offset o = tester.getTopLeft(inSheet(find.text(text)));
          return o.dy * 10000 + o.dx;
        }

        expect(
          order('Ąbel zmyślony'),
          lessThan(order('Zmyślona paczka')),
          reason: 'alphabetical, Ą after A — before Z',
        );
        await tapAndSettle(tester, inSheet(find.text('Ąbel zmyślony')));
        await tapAndSettle(tester, inSheet(find.text('Zmyślona paczka')));
        expect(node('Ąbel zmyślony, dołączy po zapisie'), findsOneWidget);
        expect(node('Zmyślona paczka, odejdzie po zapisie'), findsOneWidget);
        expect(
          find.text('Dołączy do 1${nb}grupy · odejdzie z${nb}1'),
          findsOneWidget,
        );
        await tester.tap(findButton('Zapisz grupy'));
        await until(tester, () => textsOnScreen().contains('Zapisano grupy.'));
        await tester.pumpAndSettle();
        expect(node('Ąbel zmyślony, 2${nb}osoby'), findsOneWidget);
        final List<Map<String, Object?>> abel = (await tester.runAsync(
          () => rows(
            db,
            'SELECT person_id, position FROM group_members WHERE group_id = 2 ORDER BY position',
          ),
        ))!;
        expect(
          [for (final r in abel) (r['person_id'], r['position'])],
          [(P.lzyna, 0), (P.testyna, 1)],
        );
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

    testWidgets('#R16 with no group in the journal: the sentence, no button', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await db.delete(db.groupMembers).go();
        await db.delete(db.friendGroups).go();
      });
      await openPerson(tester, P.zartomir);
      await tapAndSettle(tester, find.text('Zmień grupy'));
      await settleIo(tester);
      await tester.pumpAndSettle();
      expect(
        find.text('Jeszcze nie ma grup. Założysz je w$nb„Osoby” → „Grupy”.'),
        findsOneWidget,
      );
      expect(findButton('Zapisz grupy'), findsNothing);
    });

    for (final (String name, ThemeData theme) in [
      ('light', FriendsheetTheme.light),
      ('dark', FriendsheetTheme.dark),
    ]) {
      testWidgets(
        'condition 9, $name: the sheets "Połącz w parę" and "Grupy" — targets, labels, contrast',
        (tester) async {
          final SemanticsHandle semantics = tester.ensureSemantics();
          await together(tester, 101, [P.zartomir, P.lzyna]);
          await openPerson(tester, P.zartomir, theme: theme);
          await tapAndSettle(tester, find.text('Połącz w${nb}parę'));
          await until(
            tester,
            () => textsOnScreen().contains('Najczęściej razem'),
          );
          await tester.pumpAndSettle();
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await tester.enterText(inSheet(find.byType(TextField)), 'testyna');
          await tester.pumpAndSettle();
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await openPerson(tester, P.testyna, theme: theme);
          // ISSUE-015: the topics stand above the nicknames — the list builds "Zmień grupy" only once scrolled to.
          await reveal(tester, find.text('Zmień grupy'));
          await tapAndSettle(tester, find.text('Zmień grupy'));
          await settleIo(tester);
          await tester.pumpAndSettle();
          await tapAndSettle(tester, inSheet(find.text('Zmyślona paczka')));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          semantics.dispose();
        },
      );
    }
  });

  group('condition 11: touch, contrast, dark, 200 %', () {
    for (final (String name, ThemeData theme) in [
      ('light', FriendsheetTheme.light),
      ('dark', FriendsheetTheme.dark),
    ]) {
      testWidgets(
        '$name: the screen and the birthday sheet — targets, labels, contrast, taps',
        (tester) async {
          final SemanticsHandle semantics = tester.ensureSemantics();
          await openPerson(tester, P.testyna, theme: theme);
          await expectTouchAndContrast(tester);
          await openPerson(tester, Q.twinA, theme: theme);
          await expectTouchAndContrast(tester);
          await tapAndSettle(tester, node('Urodziny: nie wpisane'));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          semantics.dispose();
        },
      );
    }

    testWidgets(
      '200 % at 360 dp: no overflow; the birthday sheet in 3 columns with "Zapisz urodziny" on screen',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await openPerson(tester, P.testyna);
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // By its text: a row scrolled out of view is not in the semantics tree.
        await tester.scrollUntilVisible(
          find.text('Urodziny'),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tapAndSettle(tester, find.text('Urodziny'));
        expect(tester.takeException(), isNull);
        final double sty = tester.getTopLeft(inSheet(find.text('sty'))).dy;
        expect(tester.getTopLeft(inSheet(find.text('mar'))).dy, sty);
        expect(
          tester.getTopLeft(inSheet(find.text('kwi'))).dy,
          greaterThan(sty),
          reason: '3 columns',
        );
        final Rect save = tester.getRect(findButton('Zapisz urodziny'));
        expect(save.bottom, lessThanOrEqualTo(800));
      },
    );
  });
}
