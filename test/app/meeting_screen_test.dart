import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/choice_tile.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/meeting_screen.dart';
import 'package:friendsheet/app/new_meeting_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/meetings/meeting_details.dart';
import 'package:friendsheet/meetings/suggestions.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/screen_helpers.dart';

// ISSUE-010: the meeting's screen (vault 05_DESIGN/spotkanie.md) — condition 3 (what was stored, without errors when
// there are no people), 4 ("Popraw" → "Popraw spotkanie", nowe-spotkanie.md → Edit mode E1–E11, then "Zapisano
// zmiany."), 5 (the window before a deletion, D3 = U1) and 8 (touch, contrast). Only made-up people.

const String nb = ' ';

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
  });
  tearDown(() => db.close());

  Object? popped = 'none';

  Widget edit(MeetingDetails details) => NewMeetingScreen(
    database: db,
    editing: details,
    clock: () => DateTime(2026, 12, 16, 21),
    suggestions: () => readSuggestions(db, today: fixtureToday),
  );

  Future<void> open(WidgetTester tester, int id, {ThemeData? theme}) async {
    phone(tester);
    popped = 'none';
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? FriendsheetTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                popped = await Navigator.of(context).push<Object?>(
                  MaterialPageRoute(
                    builder: (_) => MeetingScreen(
                      database: db,
                      meetingId: id,
                      clock: () => fixtureNow,
                      editScreen: edit,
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
    await until(tester, () => textsOnScreen().contains('Co robiliście?'));
    await tester.pumpAndSettle();
  }

  group('condition 3: what was stored', () {
    testWidgets(
      'name, day with its weekday and distance, weight; people in order; activities without the hidden parent; notes',
      (tester) async {
        await open(tester, M.planszowki);
        expect(find.text('Planszówki u Testyny'), findsOneWidget);
        expect(
          find.text(
            '2009-06-12 ·${nb}piątek ·${nb}17${nb}lat temu ·${nb}waga${nb}5',
          ),
          findsOneWidget,
        );
        final List<String> people = [
          'Testyna Wymyślińska',
          'Przykładek Zmyślony',
          'Łżyna Zmyślona',
        ];
        for (int i = 1; i < people.length; i++) {
          expect(
            tester.getTopLeft(find.text(people[i])).dy,
            greaterThan(tester.getTopLeft(find.text(people[i - 1])).dy),
          );
        }
        expect(find.text('Planszówki · Gry'), findsOneWidget);
        expect(find.text('Kawa · Jedzenie'), findsOneWidget);
        expect(find.text('Gry'), findsNothing);
        expect(
          find.text('Wymyślona notatka: wygrała trzy razy.'),
          findsOneWidget,
        );
        expect(find.text('Druga notatka 🎲 ż'), findsOneWidget);
      },
    );

    testWidgets(
      'no people, no notes, an activity that cannot be chosen: shown without an error',
      (tester) async {
        await open(tester, M.bezOsob);
        expect(find.text('Nikt nie jest wpisany.'), findsOneWidget);
        // ISSUE-011 (spotkanie.md #P6): without notes only "Dopisz notatkę" — it says what "Bez notatki." did.
        expect(find.text('Bez notatki.'), findsNothing);
        expect(find.text('Dopisz notatkę'), findsOneWidget);
        expect(find.text('Stare'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a planned meeting: "za 4 miesiące"', (tester) async {
      await open(tester, M.wyjazd);
      expect(
        find.text(
          '2027-04-17 ·${nb}sobota ·${nb}za${nb}4${nb}miesiące ·${nb}waga${nb}8',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a person hands the list their meetings (P-d)', (tester) async {
      await open(tester, M.planszowki);
      await tester.tap(find.text('Łżyna Zmyślona'));
      await tester.pumpAndSettle();
      expect(popped, isA<ShowPersonMeetings>());
      expect((popped! as ShowPersonMeetings).personId, P.lzyna);
    });
  });

  group('condition 4: "Popraw"', () {
    Finder save() => find.byWidgetPredicate(
      (w) => w is LipButton && w.label == 'Zapisz zmiany',
    );
    bool saveEnabled(WidgetTester tester) =>
        tester.widget<LipButton>(save()).onPressed != null;
    final Finder name = find.byWidgetPredicate(
      (w) => w is TextField && w.controller?.text != null && w.maxLines == 2,
    );

    testWidgets(
      'E1–E8: "Popraw spotkanie" filled with the meeting, no note field, "Bez zmian." and save off',
      (tester) async {
        await open(tester, M.planszowki);
        await tester.tap(find.text('Popraw'));
        await until(
          tester,
          () => find
              .byWidgetPredicate(
                (w) => w is ChoiceTile && w.label == 'Planszówki',
              )
              .evaluate()
              .isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(find.text('Popraw spotkanie'), findsOneWidget);
        expect(find.text('Kto dziś był?'), findsNothing);
        expect(find.text('Kilka słów: co się działo?'), findsNothing);
        expect(
          find.byWidgetPredicate(
            (w) => w is ChoiceTile && w.selected && w.label == '2009-06-12',
          ),
          findsOneWidget,
        );
        for (final String label in [
          'Testyna W.',
          'Przykładek',
          'Łżyna',
          'Planszówki',
          'Kawa',
        ]) {
          expect(
            find.byWidgetPredicate(
              (w) => w is ChoiceTile && w.selected && w.label == label,
            ),
            findsOneWidget,
            reason: label,
          );
        }
        expect(
          find.byWidgetPredicate((w) => w is ChoiceTile && w.label == 'Gry'),
          findsNothing,
          reason: 'a parent stored with its child is not a tile',
        );
        expect(find.text('Bez zmian.'), findsOneWidget);
        expect(saveEnabled(tester), isFalse);
      },
    );

    testWidgets(
      'E10: a change, "Zapisz zmiany", back on the meeting with the new name and "Zapisano zmiany."',
      (tester) async {
        await open(tester, M.planszowki);
        await tester.tap(find.text('Popraw'));
        await until(tester, () => textsOnScreen().contains('Popraw spotkanie'));
        await tester.pumpAndSettle();
        await tester.enterText(name, 'Planszówki u Testyny i Łżyny');
        await tester.pumpAndSettle();
        expect(saveEnabled(tester), isTrue);
        await tester.ensureVisible(save());
        await tester.tap(save());
        await until(
          tester,
          () =>
              textsOnScreen().contains('Planszówki u Testyny i Łżyny') &&
              textsOnScreen().contains('Co robiliście?'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Zapisano zmiany.'), findsOneWidget);
        expect(find.text('Zapisane!'), findsNothing);
        final List<Map<String, Object?>> stored = (await tester.runAsync(
          () => rows(db, 'SELECT name FROM meetings WHERE id = ?', [
            M.planszowki,
          ]),
        ))!;
        expect(stored.single['name'], 'Planszówki u Testyny i Łżyny');
      },
    );

    testWidgets('a name with a space at its start, untouched: "Bez zmian."', (
      tester,
    ) async {
      await open(tester, M.spacer);
      await tester.tap(find.text('Popraw'));
      await until(tester, () => textsOnScreen().contains('Popraw spotkanie'));
      await tester.pumpAndSettle();
      expect(find.text('Bez zmian.'), findsOneWidget);
    });

    testWidgets(
      'E-b: a meeting without people may stay without; its only activity, taken off, is missing',
      (tester) async {
        await open(tester, M.bezOsob);
        await tester.tap(find.text('Popraw'));
        await until(tester, () => textsOnScreen().contains('Popraw spotkanie'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byWidgetPredicate((w) => w is ChoiceTile && w.label == 'Stare'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Brakuje: co'), findsOneWidget);
      },
    );

    testWidgets('E11: leaving with a change asks "Odrzucić zmiany?"', (
      tester,
    ) async {
      await open(tester, M.planszowki);
      await tester.tap(find.text('Popraw'));
      await until(tester, () => textsOnScreen().contains('Popraw spotkanie'));
      await tester.pumpAndSettle();
      await tester.enterText(name, 'Inna wymyślona nazwa');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Zamknij'));
      await tester.pumpAndSettle();
      expect(find.text('Odrzucić zmiany?'), findsOneWidget);
      expect(find.text('Zmiany nie zostaną zapisane.'), findsOneWidget);
      expect(find.text('Poprawiaj dalej'), findsOneWidget);
      await tester.tap(find.text('Odrzuć'));
      await until(tester, () => textsOnScreen().contains('Co robiliście?'));
      await tester.pumpAndSettle();
      expect(find.text('Planszówki u Testyny'), findsOneWidget);
    });
  });

  group('condition 5: the window before a deletion', () {
    for (final (int id, String sentence) in [
      (
        M.planszowki,
        '„Planszówki u Testyny” (2009-06-12) zniknie razem z${nb}2${nb}notatkami.',
      ),
      (
        M.obiad,
        '„Obiad u Przykładka” (2026-11-03) zniknie razem z${nb}notatką.',
      ),
      (M.kawa, '„Kawa z Testyną” (2026-12-14) zniknie.'),
    ]) {
      testWidgets('meeting $id: "$sentence"', (tester) async {
        await open(tester, id);
        await tester.tap(find.byTooltip('Więcej'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Usuń spotkanie'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            '$sentence Osoby i${nb}aktywności zostają w${nb}dzienniku.',
          ),
          findsOneWidget,
        );
      });
    }

    testWidgets('"Usuń" hands the list what was taken', (tester) async {
      await open(tester, M.obiad);
      await tester.tap(find.byTooltip('Więcej'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usuń spotkanie'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usuń'));
      await until(tester, () => popped != 'none');
      expect(popped, isA<MeetingDeleted>());
      expect((popped! as MeetingDeleted).snapshot.meeting.id, M.obiad);
      expect((popped! as MeetingDeleted).snapshot.notes.length, 1);
    });
  });

  group('condition 8: touch and contrast', () {
    for (final (String mode, ThemeData theme) in [
      ('light', FriendsheetTheme.light),
      ('dark', FriendsheetTheme.dark),
    ]) {
      testWidgets('$mode: the meeting and "Popraw spotkanie"', (tester) async {
        await open(tester, M.planszowki, theme: theme);
        await expectTouchAndContrast(tester);
        await tester.tap(find.text('Popraw'));
        await until(tester, () => textsOnScreen().contains('Popraw spotkanie'));
        await tester.pumpAndSettle();
        await expectTouchAndContrast(tester);
      });
    }

    testWidgets('200 % text: nothing overflows', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, M.planszowki);
      expect(tester.takeException(), isNull);
    });
  });
}
