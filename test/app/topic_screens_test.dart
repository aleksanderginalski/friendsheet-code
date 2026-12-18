import 'dart:ui' show Tristate;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/new_meeting_screen.dart';
import 'package:friendsheet/app/person_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/app/topic_question.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/meetings/suggestions.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';
import '../support/screen_helpers.dart';
import '../support/topic_fixtures.dart';

// ISSUE-015, the screens of topics (vault 05_DESIGN/osoba.md #R13, #R14, #R17–#R22; nowe-spotkanie.md #13, #13a; stop #1:
// D2 = Q-a, D3 = T-1, D4 = K-a, D5 = P-a + U-a): conditions 1 (the section), 2 (added and corrected, "kiedy"), 3
// (discussed, opened again), 4 (deleted), 5 (the question after a meeting), 6 (a pair's topic), 7 (#R21), 8 (#R22) and 11
// (touch, contrast, dark, 200 %). Only made-up people and texts.

const String nb = ' ';

void main() {
  group('a person\'s screen', () {
    late FriendsheetDatabase db;
    late int shared, own, pre;
    // Testyna (1) and Przykładek (2) are a pair since 2015-05-05.
    setUp(() async {
      db = memoryDatabase();
      await personsJournal(db);
      final DateTime linked = DateTime.utc(2015, 5, 5);
      shared = await addTestTopic(
        db,
        P.testyna,
        'Wymyślony wspólny temat',
        created: DateTime.utc(2020),
        label: 'July 2027',
      );
      await addTestTopic(
        db,
        P.przykladek,
        'Wymyślony wspólny temat',
        created: DateTime.utc(2020),
        label: 'July 2027',
      );
      own = await addTestTopic(
        db,
        P.testyna,
        'Testowy temat własny',
        created: DateTime.utc(2021),
      );
      pre = await addTestTopic(
        db,
        P.testyna,
        'Zmyślony temat sprzed',
        created: DateTime.utc(2014),
      );
      await addTestTopic(
        db,
        P.przykladek,
        'Zmyślony temat sprzed',
        created: linked.add(const Duration(seconds: 2)),
      );
      await addTestTopic(
        db,
        P.testyna,
        'Przykładowy omówiony',
        created: DateTime.utc(2019),
        archived: DateTime.utc(2021),
      );
      await addTestTopic(
        db,
        P.przykladek,
        'Przykładowy omówiony',
        created: DateTime.utc(2019),
        archived: DateTime.utc(2021),
      );
      await addTestTopic(
        db,
        P.testynaZ,
        'Przykładowy tylko omówiony',
        created: DateTime.utc(2019),
        archived: DateTime.utc(2022),
      );
    });
    tearDown(() => db.close());

    Future<void> openPerson(
      WidgetTester tester,
      int id, {
      ThemeData? theme,
      double scale = 1,
      Size? size,
      double? ratio,
    }) async {
      phone(tester, size: size ?? const Size(1080, 2400));
      if (ratio != null) tester.view.devicePixelRatio = ratio;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(
            tester.view,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: MaterialApp(
            theme: theme ?? FriendsheetTheme.light,
            home: PersonScreen(
              database: db,
              personId: id,
              clock: () => fixtureNow,
              personScreen: (p) =>
                  Scaffold(appBar: AppBar(), body: Text('osoba $p')),
            ),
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
    Future<void> tapAndSettle(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> settle(WidgetTester tester) async {
      await settleIo(tester);
      await tester.pumpAndSettle();
    }

    Future<List<Map<String, Object?>>> q(
      WidgetTester tester,
      String sql,
    ) async => (await tester.runAsync(() => rows(db, sql)))!;
    Future<String> fingerprint(WidgetTester tester) async =>
        (await tester.runAsync(() => fingerprintOf(db)))!;

    testWidgets(
      'condition 1: #R17 under the birthday, open newest first with "kiedy" and "wspólny z parą"; "Omówione · 1" opens',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await openPerson(tester, P.testyna);
        expect(find.text('Tematy do rozmowy'), findsOneWidget);
        final double section = tester
            .getTopLeft(find.text('Tematy do rozmowy'))
            .dy;
        expect(
          section,
          greaterThan(tester.getTopLeft(find.text('Urodziny')).dy),
        );
        await tester.ensureVisible(find.text('Ksywki'));
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.text('Ksywki')).dy,
          greaterThan(tester.getTopLeft(find.text('Tematy do rozmowy')).dy),
        );
        final List<String> order = [
          'Testowy temat własny',
          'Wymyślony wspólny temat',
          'Zmyślony temat sprzed',
        ];
        final List<double> tops = [
          for (final t in order) tester.getTopLeft(find.text(t)).dy,
        ];
        expect(tops, [...tops]..sort());
        expect(
          node('Wymyślony wspólny temat, w${nb}lipcu 2027, wspólny z${nb}parą'),
          findsOneWidget,
        );
        expect(
          node('Zmyślony temat sprzed, wspólny z${nb}parą'),
          findsOneWidget,
        );
        expect(node('Testowy temat własny'), findsOneWidget);
        expect(find.text('Przykładowy omówiony'), findsNothing);
        await tapAndSettle(tester, node('Omówione, 1'));
        expect(
          node('Przykładowy omówiony, omówione 2021-01-01'),
          findsOneWidget,
        );
        await tapAndSettle(tester, node('Omówione, 1'));
        expect(find.text('Przykładowy omówiony'), findsNothing);
        semantics.dispose();
      },
    );

    testWidgets(
      'condition 1: no topics — "Bez tematów."; only discussed — "Bez otwartych tematów." and "Omówione · 1"',
      (tester) async {
        await openPerson(tester, P.lzyna);
        expect(find.text('Bez tematów.'), findsOneWidget);
        expect(find.text('Dopisz temat'), findsOneWidget);
        await openPerson(tester, P.testynaZ);
        expect(find.text('Bez otwartych tematów.'), findsOneWidget);
        expect(find.text('Omówione · 1'), findsOneWidget);
      },
    );

    testWidgets(
      'condition 2: "Nowy temat" — the pair\'s sentence, "kiedy" with the nearest year, saved for both',
      (tester) async {
        await openPerson(tester, P.testyna);
        await tapAndSettle(tester, find.text('Dopisz temat'));
        expect(inSheet(find.text('Nowy temat')), findsOneWidget);
        expect(
          find.text('Temat dostanie też para: Przykładek Zmyślony.'),
          findsOneWidget,
        );
        expect(
          tester.widget<LipButton>(findButton('Zapisz temat')).onPressed,
          isNull,
        );
        await tester.enterText(
          inSheet(find.byType(TextField)),
          '  Wymyślony nowy temat ',
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<LipButton>(findButton('Zapisz temat')).onPressed,
          isNotNull,
        );
        await tapAndSettle(
          tester,
          inSheet(find.text('Kiedy wrócić · można pominąć')),
        );
        await tapAndSettle(tester, inSheet(find.text('lip')));
        // fixtureNow is 2026-12-16: July has passed this year.
        expect(
          inSheet(find.text('Kiedy wrócić: w${nb}lipcu 2027')),
          findsOneWidget,
        );
        await tapAndSettle(tester, inSheet(find.text('2028')));
        expect(
          inSheet(find.text('Kiedy wrócić: w${nb}lipcu 2028')),
          findsOneWidget,
        );
        await tapAndSettle(tester, findButton('Zapisz temat'));
        await settle(tester);
        expect(find.text('Zapisano temat.'), findsOneWidget);
        expect(
          await q(
            tester,
            'SELECT tp.person_id, t.context_label FROM topics t JOIN topic_persons tp ON tp.topic_id = t.id '
            "WHERE t.content = 'Wymyślony nowy temat' ORDER BY tp.person_id",
          ),
          [
            {'person_id': P.testyna, 'context_label': 'July 2028'},
            {'person_id': P.przykladek, 'context_label': 'July 2028'},
          ],
        );
      },
    );

    testWidgets(
      'condition 2: a month without a year is not saved without one; "Bez daty" clears both',
      (tester) async {
        await openPerson(tester, P.lzyna);
        await tapAndSettle(tester, find.text('Dopisz temat'));
        await tester.enterText(inSheet(find.byType(TextField)), 'Wymyślony');
        await tapAndSettle(
          tester,
          inSheet(find.text('Kiedy wrócić · można pominąć')),
        );
        await tapAndSettle(tester, inSheet(find.text('2027')));
        expect(find.text('Wybierz też miesiąc.'), findsOneWidget);
        expect(
          tester.widget<LipButton>(findButton('Zapisz temat')).onPressed,
          isNull,
        );
        await tapAndSettle(tester, inSheet(find.text('Bez daty')));
        expect(find.text('Wybierz też miesiąc.'), findsNothing);
        expect(
          tester.widget<LipButton>(findButton('Zapisz temat')).onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'U2: a label outside the old format shows as stored and "Bez daty" clears it',
      (tester) async {
        final int id = (await tester.runAsync(
          () => addTestTopic(
            db,
            P.lzyna,
            'Wymyślony temat z etykietą',
            created: DateTime.utc(2022),
            label: 'Wymyślone po wakacjach',
          ),
        ))!;
        await openPerson(tester, P.lzyna);
        await tapAndSettle(
          tester,
          node('Wymyślony temat z etykietą, Wymyślone po wakacjach'),
        );
        await tapAndSettle(
          tester,
          inSheet(find.text('Kiedy wrócić: Wymyślone po wakacjach')),
        );
        await tapAndSettle(tester, inSheet(find.text('Bez daty')));
        expect(
          inSheet(find.text('Kiedy wrócić · można pominąć')),
          findsOneWidget,
        );
        await tapAndSettle(tester, findButton('Zapisz temat'));
        await settle(tester);
        expect(
          await q(tester, 'SELECT context_label FROM topics WHERE id = $id'),
          [
            {'context_label': null},
          ],
        );
      },
    );

    testWidgets(
      'T-e: typed text asks before it goes — "Pisz dalej" keeps it, "Odrzuć" writes nothing',
      (tester) async {
        await openPerson(tester, P.lzyna);
        final String before = await fingerprint(tester);
        await tapAndSettle(tester, find.text('Dopisz temat'));
        await tester.enterText(
          inSheet(find.byType(TextField)),
          'Wymyślony szkic',
        );
        await tester.pumpAndSettle();
        await tapAndSettle(tester, inSheet(find.byTooltip('Zamknij')));
        expect(find.text('Odrzucić temat?'), findsOneWidget);
        await tapAndSettle(tester, find.text('Pisz dalej'));
        expect(inSheet(find.text('Wymyślony szkic')), findsOneWidget);
        await tapAndSettle(tester, inSheet(find.byTooltip('Zamknij')));
        await tapAndSettle(tester, find.text('Odrzuć'));
        expect(find.byType(BottomSheet), findsNothing);
        expect(await fingerprint(tester), before);
      },
    );

    testWidgets(
      'conditions 2, 3: "Popraw temat" — save off without a change; "Omówione" → the bar, "Cofnij" → the same fingerprint',
      (tester) async {
        await openPerson(tester, P.testyna);
        final String before = await fingerprint(tester);
        await tapAndSettle(tester, node('Testowy temat własny'));
        expect(inSheet(find.text('Popraw temat')), findsOneWidget);
        expect(
          tester.widget<LipButton>(findButton('Zapisz temat')).onPressed,
          isNull,
        );
        await tapAndSettle(tester, inSheet(find.text('Omówione')));
        await settle(tester);
        expect(find.text('Odhaczono temat.'), findsOneWidget);
        expect(
          (await q(
            tester,
            'SELECT archived_at FROM topics WHERE id = $own',
          )).single['archived_at'],
          isNotNull,
        );
        await tapAndSettle(tester, find.text('Cofnij'));
        await settle(tester);
        expect(await fingerprint(tester), before);
      },
    );

    testWidgets(
      'condition 2: a correction of the pair\'s topic says it concerns both and changes both',
      (tester) async {
        await openPerson(tester, P.testyna);
        await tapAndSettle(
          tester,
          node('Wymyślony wspólny temat, w${nb}lipcu 2027, wspólny z${nb}parą'),
        );
        expect(
          find.text('Zmiana dotyczy też pary: Przykładek Zmyślony.'),
          findsOneWidget,
        );
        expect(
          find.text('Testyna Wymyślińska · wspólny z${nb}parą'),
          findsOneWidget,
        );
        await tester.enterText(
          inSheet(find.byType(TextField)),
          'Wymyślony temat po poprawce',
        );
        await tester.pumpAndSettle();
        await tapAndSettle(tester, findButton('Zapisz temat'));
        await settle(tester);
        expect(
          await q(
            tester,
            "SELECT COUNT(*) AS n FROM topics WHERE content = 'Wymyślony temat po poprawce'",
          ),
          [
            {'n': 2},
          ],
        );
      },
    );

    testWidgets(
      'condition 4: "Usuń temat" — the window says both of the pair, the bar "Cofnij" → the same fingerprint',
      (tester) async {
        await openPerson(tester, P.testyna);
        final String before = await fingerprint(tester);
        await tapAndSettle(
          tester,
          node('Wymyślony wspólny temat, w${nb}lipcu 2027, wspólny z${nb}parą'),
        );
        await tapAndSettle(tester, inSheet(find.text('Usuń temat')));
        expect(find.text('Usunąć temat?'), findsOneWidget);
        expect(
          find.text(
            '„Wymyślony wspólny temat” zniknie u${nb}obojga z${nb}pary. Osoby zostają.',
          ),
          findsOneWidget,
        );
        await tapAndSettle(tester, find.text('Zostaw'));
        expect(await fingerprint(tester), before);
        await tapAndSettle(tester, inSheet(find.text('Usuń temat')));
        await tapAndSettle(tester, find.text('Usuń'));
        await settle(tester);
        expect(find.text('Usunięto temat.'), findsOneWidget);
        expect(
          await q(tester, 'SELECT id FROM topics WHERE id = $shared'),
          isEmpty,
        );
        await tapAndSettle(tester, find.text('Cofnij'));
        await settle(tester);
        expect(await fingerprint(tester), before);
      },
    );

    testWidgets(
      'condition 3: #R19a "Przywróć do otwartych" — both copies open; "Cofnij" → the same fingerprint',
      (tester) async {
        await openPerson(tester, P.testyna);
        final String before = await fingerprint(tester);
        await tapAndSettle(tester, node('Omówione, 1'));
        await tapAndSettle(
          tester,
          node('Przykładowy omówiony, omówione 2021-01-01'),
        );
        expect(inSheet(find.text('Omówiony temat')), findsOneWidget);
        expect(
          find.text('omówione 2021-01-01 · 5${nb}lat temu'),
          findsOneWidget,
        );
        await tapAndSettle(tester, inSheet(find.text('Przywróć do otwartych')));
        await settle(tester);
        expect(find.text('Temat wrócił do otwartych.'), findsOneWidget);
        expect(
          await q(
            tester,
            "SELECT COUNT(*) AS n FROM topics WHERE content = 'Przykładowy omówiony' AND archived_at IS NULL",
          ),
          [
            {'n': 2},
          ],
        );
        await tapAndSettle(tester, find.text('Cofnij'));
        await settle(tester);
        expect(await fingerprint(tester), before);
      },
    );

    testWidgets(
      'condition 8: #R22 instead of the window; ✕ changes nothing; a split, the bar, "Cofnij" → the same fingerprint',
      (tester) async {
        await openPerson(tester, P.testyna);
        final String before = await fingerprint(tester);
        await reveal(tester, find.text('Rozłącz parę'));
        await tapAndSettle(tester, find.text('Rozłącz parę'));
        await settle(tester);
        expect(inSheet(find.text('Rozłączyć parę?')), findsOneWidget);
        expect(
          find.text('Tematy z${nb}czasu pary — komu zostają?'),
          findsOneWidget,
        );
        expect(
          find.text(
            'Tematy sprzed połączenia wrócą do swoich osób, a${nb}ich kopie (1) znikną.',
          ),
          findsOneWidget,
        );
        // Two couple-era topics, "Oboje" chosen by default.
        expect(
          node('Komu zostaje: Testowy temat własny, Oboje'),
          findsOneWidget,
        );
        expect(
          tester
              .getSemantics(node('Komu zostaje: Testowy temat własny, Oboje'))
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );
        expect(
          node('Komu zostaje: Wymyślony wspólny temat, Przykładek'),
          findsOneWidget,
        );
        await tapAndSettle(tester, inSheet(find.byTooltip('Zamknij')).last);
        expect(await fingerprint(tester), before);
        await reveal(tester, find.text('Rozłącz parę'));
        await tapAndSettle(tester, find.text('Rozłącz parę'));
        await settle(tester);
        await tapAndSettle(
          tester,
          node('Komu zostaje: Testowy temat własny, Usuń'),
        );
        await tapAndSettle(tester, findButton('Rozłącz parę'));
        await settle(tester);
        expect(find.text('Rozłączono parę.'), findsOneWidget);
        expect(await q(tester, 'SELECT * FROM pairs'), isEmpty);
        expect(
          await q(tester, 'SELECT id FROM topics WHERE id = $own'),
          isEmpty,
        );
        // The copy made at linking went; the topic from before stays with Testyna.
        expect(
          await q(
            tester,
            "SELECT COUNT(*) AS n FROM topics WHERE content = 'Zmyślony temat sprzed'",
          ),
          [
            {'n': 1},
          ],
        );
        expect(
          await q(tester, 'SELECT id FROM topics WHERE id = $pre'),
          hasLength(1),
        );
        await tapAndSettle(tester, find.text('Cofnij'));
        await settle(tester);
        expect(await fingerprint(tester), before);
      },
    );

    testWidgets(
      'condition 8: no couple-era topics — the window #R13, with the sentence about the copies',
      (tester) async {
        await tester.runAsync(() async {
          await db.customStatement(
            'DELETE FROM topic_persons WHERE topic_id IN ($shared, $own)',
          );
          await db.customStatement(
            'DELETE FROM topics WHERE id IN ($shared, $own)',
          );
          await db.customStatement(
            "DELETE FROM topic_persons WHERE topic_id IN (SELECT id FROM topics WHERE content = 'Wymyślony wspólny temat')",
          );
          await db.customStatement(
            "DELETE FROM topics WHERE content = 'Wymyślony wspólny temat'",
          );
        });
        await openPerson(tester, P.testyna);
        await reveal(tester, find.text('Rozłącz parę'));
        await tapAndSettle(tester, find.text('Rozłącz parę'));
        await settle(tester);
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          find.textContaining('a${nb}ich kopie (1) znikną.'),
          findsOneWidget,
        );
        await tapAndSettle(tester, find.text('Zostaw'));
      },
    );

    testWidgets(
      'condition 7: #R21 only when there is something to copy; dismissed — nothing; "Połącz tematy" copies, "Cofnij" takes them',
      (tester) async {
        await tester.runAsync(
          () => addTestTopic(
            db,
            P.lzyna,
            'Zmyślony temat Łżyny',
            created: DateTime.utc(2022),
          ),
        );
        await openPerson(tester, P.lzyna);
        final String before = await fingerprint(tester);
        await reveal(tester, find.text('Połącz w${nb}parę'));
        await tapAndSettle(tester, find.text('Połącz w${nb}parę'));
        await settle(tester);
        await tester.enterText(inSheet(find.byType(TextField)), 'zarto');
        await tester.pumpAndSettle();
        await tapAndSettle(
          tester,
          inSheet(find.textContaining('Żartomir')).first,
        );
        await settle(tester);
        expect(find.text('Połączyć tematy?'), findsOneWidget);
        expect(
          find.textContaining('ma 1${nb}temat, którego nie ma'),
          findsOneWidget,
        );
        // A tap beside the window: back to the sheet, nothing written.
        await tester.tapAt(const Offset(8, 8));
        await tester.pumpAndSettle();
        expect(find.text('Połączyć tematy?'), findsNothing);
        expect(await fingerprint(tester), before);
        await tapAndSettle(
          tester,
          inSheet(find.textContaining('Żartomir')).first,
        );
        await settle(tester);
        await tapAndSettle(tester, find.text('Połącz tematy'));
        await settle(tester);
        expect(find.textContaining('Połączono w${nb}parę'), findsOneWidget);
        expect(
          await q(
            tester,
            "SELECT COUNT(*) AS n FROM topics WHERE content = 'Zmyślony temat Łżyny'",
          ),
          [
            {'n': 2},
          ],
        );
        await tapAndSettle(tester, find.text('Cofnij'));
        await settle(tester);
        expect(await fingerprint(tester), before);
      },
    );

    for (final (String name, ThemeData theme) in [
      ('light', FriendsheetTheme.light),
      ('dark', FriendsheetTheme.dark),
    ]) {
      testWidgets(
        'condition 11, $name: #R17 with #R19 open, #R18 with "kiedy", #R22 — targets, labels, contrast',
        (tester) async {
          final SemanticsHandle semantics = tester.ensureSemantics();
          await openPerson(tester, P.testyna, theme: theme);
          await tapAndSettle(tester, node('Omówione, 1'));
          await expectTouchAndContrast(tester);
          await tapAndSettle(tester, node('Testowy temat własny'));
          await tapAndSettle(
            tester,
            inSheet(find.text('Kiedy wrócić · można pominąć')),
          );
          await tapAndSettle(tester, inSheet(find.text('mar')));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await tapAndSettle(tester, inSheet(find.byTooltip('Zamknij')).last);
          await tapAndSettle(tester, find.text('Odrzuć'));
          await reveal(tester, find.text('Rozłącz parę'));
          await tapAndSettle(tester, find.text('Rozłącz parę'));
          await settle(tester);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          semantics.dispose();
        },
      );
    }

    testWidgets(
      'condition 11: 360 dp and 200 % — the section and #R22 without an overflow',
      (tester) async {
        await openPerson(
          tester,
          P.testyna,
          scale: 2,
          size: const Size(1080, 2400 * 360 / 411),
          ratio: 3,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await reveal(tester, find.text('Rozłącz parę'));
        await tapAndSettle(tester, find.text('Rozłącz parę'));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(findButton('Rozłącz parę'), findsOneWidget);
      },
    );
  });

  group('the question after a meeting (#13a)', () {
    late FriendsheetDatabase db;
    late SuggestionData data;
    final DateTime now = DateTime(2026, 12, 16, 21, 4);
    late int sharedT, sharedP, ownP;
    setUp(() async {
      db = memoryDatabase();
      final DateTime at = DateTime.utc(2026);
      for (final (String first, String last) in [
        ('Testyna', 'Wymyślińska'),
        ('Przykładek', 'Zmyślony'),
        ('Łżyna', 'Zmyślona'),
        ('Żartomir', 'Testowy'),
      ]) {
        await db
            .into(db.persons)
            .insert(
              PersonsCompanion.insert(
                firstName: first,
                lastName: Value(last),
                createdAt: at,
              ),
            );
      }
      await db
          .into(db.pairs)
          .insert(
            PairsCompanion.insert(personAId: 1, personBId: 2, linkedAt: at),
          );
      await db
          .into(db.activities)
          .insert(
            ActivitiesCompanion.insert(
              name: 'Spacer',
              icon: 'walk',
              isSelectable: true,
              createdAt: at,
            ),
          );
      sharedT = await addTestTopic(
        db,
        1,
        'Wymyślony wspólny',
        created: DateTime.utc(2026, 2),
        label: 'July 2027',
      );
      sharedP = await addTestTopic(
        db,
        2,
        'Wymyślony wspólny',
        created: DateTime.utc(2026, 2),
        label: 'July 2027',
      );
      ownP = await addTestTopic(
        db,
        2,
        'Testowy jego',
        created: DateTime.utc(2026, 3),
      );
      await addTestTopic(
        db,
        3,
        'Zmyślony Łżyny',
        created: DateTime.utc(2026, 1),
      );
      data = await readSuggestions(db, today: '2026-12-16');
    });
    tearDown(() => db.close());

    Object? popped = 'none';
    Future<void> open(
      WidgetTester tester, {
      ThemeData? theme,
      double scale = 1,
      Size? size,
      double? ratio,
    }) async {
      phone(tester, size: size ?? const Size(1080, 2400));
      if (ratio != null) tester.view.devicePixelRatio = ratio;
      popped = 'none';
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(
            tester.view,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: MaterialApp(
            theme: theme ?? FriendsheetTheme.light,
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    popped = await Navigator.of(context).push<Object?>(
                      MaterialPageRoute(
                        builder: (_) => NewMeetingScreen(
                          database: db,
                          clock: () => now,
                          suggestions: () async => data,
                          savedPanelFor: const Duration(seconds: 2),
                        ),
                      ),
                    );
                  },
                  child: const Text('otwórz'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('otwórz'));
      await tester.pumpAndSettle();
    }

    final Finder who = find.widgetWithText(TextField, 'Wpisz imię albo ksywkę');
    final Finder what = find.widgetWithText(TextField, 'Wpisz aktywność');
    final Finder name = find.widgetWithText(
      TextField,
      'np. Planszówki u\u00a0Testyny',
    );

    Future<void> save(WidgetTester tester, List<String> people) async {
      for (final String p in people) {
        await tester.enterText(who, p);
        await tester.pumpAndSettle();
        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pumpAndSettle();
      }
      await tester.enterText(what, 'spac');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.enterText(name, 'Wymyślony spacer');
      await tester.pumpAndSettle();
      await tester.ensureVisible(findButton('Zapisz spotkanie'));
      await tester.tap(findButton('Zapisz spotkanie'));
      // The panel's texts stand in the tree before the save (kept invisible); the summary with " · " comes with it.
      await until(
        tester,
        () => find
            .textContaining('aktywno')
            .evaluate()
            .any((e) => (e.widget as Text).data!.contains(' · ')),
      );
      await tester.pumpAndSettle();
    }

    Future<List<Map<String, Object?>>> q(
      WidgetTester tester,
      String sql,
    ) async => (await tester.runAsync(() => rows(db, sql)))!;

    testWidgets(
      'the pair present whole: its topic once, then each one\'s own; the meeting is saved before the question',
      (tester) async {
        await open(tester);
        await save(tester, ['testy', 'przyk', 'lzy']);
        expect(find.text('Omówiliście któryś temat?'), findsOneWidget);
        expect(
          await q(
            tester,
            "SELECT id FROM meetings WHERE name = 'Wymyślony spacer'",
          ),
          hasLength(1),
        );
        expect(
          find.text('Testyna i${nb}Przykładek').evaluate().isNotEmpty ||
              find.text('Testyna i Przykładek').evaluate().isNotEmpty,
          isTrue,
        );
        expect(find.text('Wymyślony wspólny'), findsOneWidget);
        expect(find.text('w${nb}lipcu 2027'), findsOneWidget);
        expect(find.text('Testowy jego'), findsOneWidget);
        expect(find.text('Zmyślony Łżyny'), findsOneWidget);
        final double pairTile = tester
            .getTopLeft(find.text('Wymyślony wspólny'))
            .dy;
        expect(
          tester.getTopLeft(find.text('Testowy jego')).dy,
          greaterThan(pairTile),
        );
        expect(
          tester.widget<LipButton>(findButton('Odhacz omówione')).onPressed,
          isNull,
        );
        // It waits: no time closes it.
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
        expect(popped, 'none');
        await tester.tap(find.text('Wymyślony wspólny'));
        await tester.pumpAndSettle();
        expect(find.text('Odhaczysz 1${nb}temat'), findsOneWidget);
        await tester.tap(findButton('Odhacz omówione'));
        await until(tester, () => popped != 'none');
        expect(popped, isA<TopicsDiscussed>());
        final TopicsDiscussed d = popped! as TopicsDiscussed;
        expect(d.topics, 1);
        expect(d.archived.ids, [sharedT, sharedP]);
        expect(
          await q(
            tester,
            'SELECT id FROM topics WHERE archived_at IS NOT NULL ORDER BY id',
          ),
          [
            {'id': sharedT},
            {'id': sharedP},
          ],
        );
        expect(
          await q(tester, 'SELECT archived_at FROM topics WHERE id = $ownP'),
          [
            {'archived_at': null},
          ],
        );
      },
    );

    testWidgets('"Dalej" and "wstecz": back to the start, nothing discussed', (
      tester,
    ) async {
      await open(tester);
      await save(tester, ['przyk']);
      expect(find.text('Omówiliście któryś temat?'), findsOneWidget);
      await tester.tap(find.text('Dalej'));
      await tester.pumpAndSettle();
      expect(popped, isTrue);
      await tester.tap(find.text('otwórz'));
      await tester.pumpAndSettle();
      await save(tester, ['lzy']);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(popped, isNull);
      expect(
        await q(tester, 'SELECT id FROM topics WHERE archived_at IS NOT NULL'),
        isEmpty,
      );
    });

    testWidgets(
      'nobody with open topics: the panel #13 as before — "Dalej" as a button, it closes by itself',
      (tester) async {
        await open(tester);
        await save(tester, ['zarto']);
        expect(find.text('Omówiliście któryś temat?'), findsNothing);
        expect(findButton('Dalej'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(popped, isTrue);
      },
    );

    for (final (String themeName, ThemeData theme) in [
      ('light', FriendsheetTheme.light),
      ('dark', FriendsheetTheme.dark),
    ]) {
      testWidgets(
        'condition 11, $themeName: the question — targets, labels, contrast; the reader hears the count',
        (tester) async {
          final SemanticsHandle semantics = tester.ensureSemantics();
          await open(tester, theme: theme);
          await save(tester, ['testy', 'przyk', 'lzy']);
          expect(
            find.bySemanticsLabel(
              RegExp(
                '^Zapisane\\. 3${nb}osoby · 1${nb}aktywność · dziś\\. Omówiliście któryś temat\\? 3 otwarte tematy\\.\$',
              ),
            ),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(
              'Wymyślony wspólny, Testyna Wymyślińska i Przykładek Zmyślony, w${nb}lipcu 2027',
            ),
            findsOneWidget,
          );
          await tester.tap(find.text('Testowy jego'));
          await tester.pumpAndSettle();
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          semantics.dispose();
        },
      );
    }

    testWidgets(
      'condition 11: 360 dp and 200 % — "Dalej" and "Odhacz omówione" on screen, no overflow',
      (tester) async {
        await open(
          tester,
          scale: 2,
          size: const Size(1080, 2400 * 360 / 411),
          ratio: 3,
        );
        await tester.pumpAndSettle();
        await save(tester, ['testy', 'przyk', 'lzy']);
        expect(tester.takeException(), isNull);
        final Size screen =
            tester.view.physicalSize / tester.view.devicePixelRatio;
        for (final Finder f in [
          find.text('Dalej'),
          findButton('Odhacz omówione'),
        ]) {
          final Rect r = tester.getRect(f);
          expect(r.bottom, lessThanOrEqualTo(screen.height), reason: '$f');
          expect(r.top, greaterThanOrEqualTo(0), reason: '$f');
        }
      },
    );
  });
}
