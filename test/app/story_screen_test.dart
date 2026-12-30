import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/photo_section.dart';
import 'package:friendsheet/app/photo_viewer_screen.dart';
import 'package:friendsheet/app/stats_row.dart';
import 'package:friendsheet/app/story_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';

import '../support/database_helpers.dart';
import '../support/screen_helpers.dart';
import '../support/story_fixtures.dart';

// ISSUE-019: the shared story's screen (vault 05_DESIGN/wspolna-historia.md, #W1–#W10) on the made-up journal of
// test/support/story_fixtures.dart — the numbers there are worked out by hand.
void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await storyJournal(db);
  });
  tearDown(() => db.close());

  const String nb = '\u00a0';
  const List<int> pair = [S.testyna, S.zmyslimir];
  const List<int> paczka = [S.testyna, S.zmyslimir, S.figlina];

  /// Pumps the story over a page of its own, so "back" has somewhere to go.
  Future<void> open(
    WidgetTester tester,
    List<int> people, {
    ThemeData? theme,
    double scale = 1,
    Size size = const Size(1080, 2400),
    Directory? mediaDir,
    DateTime? now,
  }) async {
    phone(tester, size: size);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? FriendsheetTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => StoryScreen(
                    database: db,
                    people: people,
                    mediaDir: mediaDir,
                    clock: () => now ?? storyNow,
                    meetingScreen: (id) => Scaffold(
                      appBar: AppBar(),
                      body: Text('spotkanie $id — ekran'),
                    ),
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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await until(
      tester,
      () => textsOnScreen().any(
        (t) =>
            t.contains('spotka') ||
            t.contains('komplecie') ||
            t == 'Czyja historia?' ||
            t.contains('Nie udało'),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
    await settleIo(tester, rounds: 5);
    await tester.pumpAndSettle();
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  /// The year bar's line under the year.
  Finder bar(String text) =>
      find.descendant(of: find.byType(YearDock), matching: find.text(text));

  testWidgets(
    'warunek 2: a pair — only meetings with both; this year first, the whole history counted above',
    (tester) async {
      await open(tester, pair);
      expect(find.text('Testyna i${nb}Zmyślimir'), findsOneWidget);
      expect(find.text('Razem'), findsOneWidget);
      expect(find.text('6${nb}wspólnych spotkań od${nb}2024'), findsOneWidget);
      expect(bar('2026'), findsOneWidget);
      expect(bar('4${nb}spotkania'), findsOneWidget);
      // "Kawa" of one of them and "Wieczorem" of the other are not theirs.
      expect(find.text('Kawa'), findsNothing);
      expect(find.text('Wieczorem'), findsNothing);
    },
  );

  testWidgets(
    'warunek 4: the evenings with a number are one entry with the notes of all of them; it unfolds into days',
    (tester) async {
      await open(tester, pair);
      expect(
        find.text('Planszówki u Testyny ·${nb}3${nb}razy'),
        findsOneWidget,
      );
      expect(find.text('od${nb}2026-01-10 do${nb}2026-11-07'), findsOneWidget);
      // Two notes of one day under one date.
      expect(find.text('2026-01-10\nZmyślona notatka a'), findsOneWidget);
      expect(find.text('Zmyślona notatka b'), findsOneWidget);
      expect(find.text('2026-03-05\nZmyślona notatka c'), findsOneWidget);
      expect(find.text('Planszówki u Testyny 4'), findsNothing);

      await tap(tester, find.text('Planszówki u Testyny ·${nb}3${nb}razy'));
      expect(find.text('Planszówki u Testyny 4'), findsOneWidget);
      expect(find.text('planszowki  u testyny 2'), findsOneWidget);
      expect(find.text('także: Żartomir'), findsOneWidget);
      // Every day with its own notes under it, without the date again.
      expect(find.text('2026-01-10\nZmyślona notatka a'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Zmyślona notatka c')).dy,
        lessThan(tester.getTopLeft(find.text('planszowki  u testyny 2')).dy),
      );

      await tap(tester, find.text('Planszówki u Testyny 3'));
      expect(find.text('spotkanie ${SM.gry3} — ekran'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await settleIo(tester);
      // Back where it was, still unfolded.
      expect(find.text('Planszówki u Testyny 4'), findsOneWidget);

      await tap(tester, find.text('Planszówki u Testyny ·${nb}3${nb}razy'));
      expect(find.text('Planszówki u Testyny 4'), findsNothing);
    },
  );

  testWidgets(
    'warunek 3: five notes stand, the rest behind a button with their number; an entry opens its meeting',
    (tester) async {
      await open(tester, pair);
      await scrollTo(tester, find.text('Pokaż wszystkie notatki ·${nb}7'));
      expect(find.text('Notatka 5'), findsOneWidget);
      expect(find.text('Notatka 6'), findsNothing);
      await tap(tester, find.text('Pokaż wszystkie notatki ·${nb}7'));
      expect(find.text('Notatka 7'), findsOneWidget);
      await tap(tester, find.text('Zwiń notatki'));
      expect(find.text('Notatka 7'), findsNothing);
      await tap(tester, find.text('Wyjazd'));
      expect(find.text('spotkanie ${SM.wyjazd} — ekran'), findsOneWidget);
    },
  );

  testWidgets(
    'warunek 3: the years — arrows only through those with meetings, the list, a planned one ahead, all at once',
    (tester) async {
      await open(tester, pair);
      await tap(tester, find.bySemanticsLabel('Poprzedni rok, 2024'));
      expect(bar('2024'), findsOneWidget);
      expect(bar('1${nb}spotkanie'), findsOneWidget);
      expect(find.text('Planszówki u Testyny 1'), findsOneWidget);
      await tap(tester, find.bySemanticsLabel(RegExp('^Rok 2024, .*wybierz')));
      await tap(tester, find.text('2027').last);
      expect(find.text('Kulig'), findsOneWidget);
      expect(find.text('2027-01-20 ·${nb}zaplanowane'), findsOneWidget);
      expect(find.text('także: Figlina'), findsOneWidget);

      await tap(tester, find.text('Wszystkie lata'));
      expect(find.byType(YearDock), findsNothing);
      expect(find.text('2027 · 1'), findsOneWidget);
      expect(find.text('2026 · 4'), findsOneWidget);
      await scrollTo(tester, find.text('2024 · 1'));
      expect(find.text('Planszówki u Testyny 1'), findsOneWidget);
    },
  );

  testWidgets(
    'warunek 2: a group — its name, "at least N of M" with the meetings of each, who was missing',
    (tester) async {
      await open(tester, paczka);
      expect(find.text('Zmyślona paczka'), findsOneWidget);
      expect(find.text('3${nb}osoby'), findsOneWidget);
      expect(bar('2${nb}spotkania'), findsOneWidget);

      await tap(tester, find.text('Wszyscy'));
      for (final String label in [
        'Wszyscy (3)',
        'Co najmniej 2${nb}z${nb}3',
        'Co najmniej 1${nb}z${nb}3',
        '2${nb}spotkania',
        '5${nb}spotkań',
        '6${nb}spotkań',
      ]) {
        expect(find.text(label), findsAtLeast(1), reason: label);
      }
      await tap(tester, find.text('Co najmniej 2${nb}z${nb}3'));
      expect(bar('5${nb}spotkań'), findsOneWidget);
      expect(find.text('8${nb}wspólnych spotkań od${nb}2024'), findsOneWidget);
      await scrollTo(tester, find.text('Wieczorem'));
      expect(find.text('nieobecni: Testyna'), findsOneWidget);

      // Other people: "everyone" again.
      await tap(tester, find.bySemanticsLabel('Zmień osoby'));
      await tap(tester, find.text('Figlina'));
      await tap(tester, findButton('Pokaż historię ·${nb}2${nb}osoby'));
      expect(find.text('Razem'), findsOneWidget);
      expect(bar('4${nb}spotkania'), findsOneWidget);
    },
  );

  testWidgets(
    'warunek 2: never complete — says so and proposes the largest N that gives anything',
    (tester) async {
      await open(tester, [S.figlina, S.zartomir, S.bajdusz]);
      expect(find.text('Testowa drużyna'), findsOneWidget);
      expect(find.text('Jeszcze nigdy w${nb}komplecie.'), findsOneWidget);
      // No year has them all, so there is no year to choose either.
      expect(find.byType(YearDock), findsNothing);
      await tap(
        tester,
        findButton(
          'Co najmniej 1${nb}z${nb}3 ·${nb}4${nb}spotkania w${nb}2026',
        ),
      );
      expect(bar('4${nb}spotkania'), findsOneWidget);
      expect(find.text('Co najmniej 1${nb}z${nb}3'), findsOneWidget);
    },
  );

  testWidgets(
    'empty: a person at no meeting; a pair without a meeting in the year',
    (tester) async {
      await open(tester, [S.bajdusz]);
      expect(find.text('Bajdusz Wymyślny'), findsOneWidget);
      expect(find.text('Jeszcze bez spotkań.'), findsOneWidget);
      expect(find.byType(YearDock), findsNothing);
      expect(find.text('Wszystkie lata'), findsNothing);

      await open(tester, [S.testyna, S.zartomir]);
      await tap(tester, find.text('Wszystkie lata'));
      expect(find.text('Planszówki u Testyny 3'), findsOneWidget);
      expect(find.text('także: Zmyślimir'), findsOneWidget);

      await open(tester, [S.zmyslimir, S.bajdusz]);
      expect(find.text('Jeszcze bez wspólnych spotkań.'), findsOneWidget);
      expect(find.byType(YearDock), findsNothing);
      expect(
        findButton('Co najmniej 1${nb}z${nb}2 ·${nb}5${nb}spotkań w${nb}2026'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'never together and nothing in the year either — proposes from the whole history and shows it; with "at least 1" '
    'nothing is called shared',
    (tester) async {
      await open(tester, [
        S.zartomir,
        S.bajdusz,
      ], now: DateTime(2025, 12, 16, 20));
      expect(find.text('Jeszcze bez wspólnych spotkań.'), findsOneWidget);
      await tap(
        tester,
        findButton('Co najmniej 1${nb}z${nb}2 ·${nb}2${nb}spotkania'),
      );
      expect(find.text('2${nb}spotkania od${nb}2022'), findsOneWidget);
      expect(find.text('2022 · 1'), findsOneWidget);
      expect(find.byType(YearDock), findsNothing);
    },
  );

  testWidgets(
    'warunek 2: complete in another year only — the year says so and proposes an N, the arrows go there',
    (tester) async {
      await open(tester, paczka, now: DateTime(2025, 12, 16, 20));
      expect(find.text('W${nb}2025 ani razu w${nb}komplecie.'), findsOneWidget);
      expect(bar('0${nb}spotkań'), findsOneWidget);
      expect(
        findButton('Co najmniej 2${nb}z${nb}3 ·${nb}1${nb}spotkanie'),
        findsOneWidget,
      );
      await tap(tester, find.bySemanticsLabel('Następny rok, 2026'));
      expect(bar('2${nb}spotkania'), findsOneWidget);
      expect(find.text('Wyjazd'), findsOneWidget);
    },
  );

  testWidgets(
    'only discussed topics — said so; the list of N says which year its numbers are of',
    (tester) async {
      await tester.runAsync(
        () => db.customStatement(
          'UPDATE topics SET archived_at = created_at WHERE archived_at IS NULL',
        ),
      );
      await open(tester, paczka);
      expect(find.text('Omówione tematy ·${nb}3'), findsOneWidget);
      await tap(tester, find.text('Wszyscy'));
      expect(find.text('W${nb}2026'), findsOneWidget);
      await tap(tester, find.byTooltip('Zamknij'));
      await tap(tester, find.text('Wszystkie lata'));
      await tap(tester, find.text('Wszyscy'));
      expect(find.text('Wszystkie lata'), findsNWidgets(2));
    },
  );

  testWidgets(
    'one person: full name, meetings since, the most frequent activities; no choice of N',
    (tester) async {
      await open(tester, [S.testyna]);
      expect(find.text('Testyna Wymyślińska'), findsOneWidget);
      expect(find.text('8${nb}spotkań od${nb}2024'), findsOneWidget);
      expect(find.text('Wszyscy'), findsNothing);
      expect(find.text('Najczęściej w${nb}2026'), findsOneWidget);
      expect(find.text('Planszówki${nb}3'), findsOneWidget);
      // Once is not often.
      expect(find.text('Kawa${nb}1'), findsNothing);
    },
  );

  testWidgets(
    'warunek 5: the topics fold open — a pair\'s once with both, then those discussed in the year in view',
    (tester) async {
      await open(tester, pair);
      expect(find.text('Zmyślony wspólny temat'), findsNothing);
      await tap(tester, find.text('Tematy do rozmowy ·${nb}1'));
      expect(find.text('Zmyślony wspólny temat'), findsOneWidget);
      expect(
        find.text('Testyna i${nb}Zmyślimir · w${nb}lipcu 2027'),
        findsOneWidget,
      );
      expect(find.text('Omówione w${nb}2026'), findsOneWidget);
      expect(find.text('Omówiony w tym roku'), findsOneWidget);
      expect(find.text('Omówiony rok temu'), findsNothing);
      await tap(tester, find.text('Wszystkie lata'));
      expect(find.text('Omówiony rok temu'), findsOneWidget);
      expect(find.text('Tematy do rozmowy ·${nb}1'), findsOneWidget);
    },
  );

  testWidgets(
    'warunek 1: without people the sheet asks first; person, pair, group and typing; closing it goes back',
    (tester) async {
      await open(tester, const []);
      expect(find.text('Czyja historia?'), findsOneWidget);
      expect(find.text('Wybrane'), findsNothing);
      await tap(tester, find.text('Zmyślona paczka'));
      expect(find.text('Wybrane'), findsOneWidget);
      expect(findButton('Pokaż historię ·${nb}3${nb}osoby'), findsOneWidget);
      await tap(tester, find.text('Wyczyść'));
      expect(findButton('Pokaż historię'), findsOneWidget);

      // A nickname finds the person and the pair; Polish letters and case aside.
      await tester.enterText(find.byType(TextField), 'tyska');
      await tester.pumpAndSettle();
      expect(find.text('ksywka: Tyśka'), findsOneWidget);
      expect(find.text('para'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'druzyna');
      await tester.pumpAndSettle();
      expect(find.text('Testowa drużyna'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'qq');
      await tester.pumpAndSettle();
      expect(find.text('Nic nie pasuje do „qq”.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'tyska');
      await tester.pumpAndSettle();
      await tap(tester, find.text('para'));
      await tap(tester, findButton('Pokaż historię ·${nb}2${nb}osoby'));
      expect(find.text('6${nb}wspólnych spotkań od${nb}2024'), findsOneWidget);

      await open(tester, const []);
      await tap(tester, find.byTooltip('Zamknij'));
      expect(find.text('otwórz'), findsOneWidget);
      expect(find.byType(StoryScreen), findsNothing);
    },
  );

  testWidgets('photos: four in the row, "+2" on the last; a tap opens them all', (
    tester,
  ) async {
    final Directory dir = Directory.systemTemp.createTempSync('friendsheet_');
    addTearDown(() => dir.deleteSync(recursive: true));
    await open(tester, pair, mediaDir: dir);
    await settleIo(tester);
    await scrollTo(tester, find.text('+2'));
    // The files are not there: a frame that says so stands instead, and the row still counts them.
    expect(find.byType(PhotoThumbnail), findsAtLeast(4));
    await tap(tester, find.byType(PhotoThumbnail).last);
    expect(find.byType(PhotoViewerScreen), findsOneWidget);
    expect(find.text('4 z${nb}6'), findsOneWidget);
    await settleIo(tester);
  });

  testWidgets(
    'somebody deleted meanwhile leaves the choice; nobody left — back',
    (tester) async {
      // 77 is nobody: the story of the one who is left.
      await open(tester, [S.testyna, 77]);
      expect(find.text('Testyna Wymyślińska'), findsOneWidget);
      expect(find.text('8${nb}spotkań od${nb}2024'), findsOneWidget);
      // Nobody at all: the screen closes itself.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          theme: FriendsheetTheme.light,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => StoryScreen(
                    database: db,
                    people: const [77],
                    clock: () => storyNow,
                    meetingScreen: (_) => const SizedBox(),
                  ),
                ),
              ),
              child: const Text('otwórz'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('otwórz'));
      await tester.pump();
      expect(find.byType(StoryScreen, skipOffstage: false), findsOneWidget);
      await settleIo(tester);
      await tester.pumpAndSettle();
      expect(find.byType(StoryScreen, skipOffstage: false), findsNothing);
    },
  );

  testWidgets('warunek 7: a walk through all of it changes nothing', (
    tester,
  ) async {
    final String before = (await tester.runAsync(() => fingerprintOf(db)))!;
    await open(tester, paczka);
    await tap(tester, find.text('Tematy do rozmowy ·${nb}2'));
    await tap(tester, find.text('Wszystkie lata'));
    await tap(tester, find.text('Wszyscy'));
    await tap(tester, find.text('Co najmniej 1${nb}z${nb}3'));
    await tap(tester, find.bySemanticsLabel('Zmień osoby'));
    await tap(tester, find.text('Wyczyść'));
    await tap(tester, find.text('Testowa drużyna'));
    await tap(tester, findButton('Pokaż historię ·${nb}3${nb}osoby'));
    expect(await tester.runAsync(() => fingerprintOf(db)), before);
  });

  for (final (String mode, ThemeData theme) in [
    ('light', FriendsheetTheme.light),
    ('dark', FriendsheetTheme.dark),
  ]) {
    testWidgets(
      '$mode: targets, labels and contrast — the story and its sheets',
      (tester) async {
        final SemanticsHandle handle = tester.ensureSemantics();
        await open(tester, paczka, theme: theme);
        await expectTouchAndContrast(tester);
        await tap(tester, find.text('Tematy do rozmowy ·${nb}2'));
        await expectTouchAndContrast(tester);
        await tap(tester, find.text('Wszyscy'));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await tap(tester, find.text('Co najmniej 2${nb}z${nb}3'));
        await tap(tester, find.bySemanticsLabel('Zmień osoby'));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        handle.dispose();
      },
    );
  }

  testWidgets('200 % at 360 dp: nothing overflows, the title keeps its size', (
    tester,
  ) async {
    await loadNunito();
    // 945 px at 2,625 = 360 dp.
    await open(tester, paczka, scale: 2, size: const Size(945, 2100));
    expect(tester.takeException(), isNull);
    // The word next to the pencil gives way to the title.
    expect(find.text('Zmień'), findsNothing);
    expect(find.byTooltip('Zmień osoby'), findsOneWidget);
    final double shown = tester.getRect(find.text('Wspólna historia')).height;
    expect(shown, greaterThan(24));
    await tap(tester, find.text('Wszyscy'));
    expect(tester.takeException(), isNull);
    await tap(tester, find.text('Co najmniej 1${nb}z${nb}3'));
    await scrollTo(tester, find.text('Kawa'));
    expect(tester.takeException(), isNull);
    await tap(tester, find.byTooltip('Zmień osoby'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the reader: an entry is one button of its own, a note says its day, a folded one says it is folded',
    (tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await open(tester, pair);
      expect(
        tester.getSemantics(
          find.bySemanticsLabel(RegExp('^Planszówki u Testyny, 3${nb}razy')),
        ),
        matchesSemantics(
          label:
              'Planszówki u Testyny, 3${nb}razy, od${nb}2026-01-10 do${nb}2026-11-07',
          isButton: true,
          hasTapAction: true,
          hasExpandedState: true,
          onTapHint: 'pokazać dni',
        ),
      );
      expect(
        find.bySemanticsLabel('Notatka z${nb}2026-01-10: Zmyślona notatka b'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          '6${nb}wspólnych spotkań od${nb}2024, w${nb}2026: 4',
        ),
        findsOneWidget,
      );
      handle.dispose();
    },
  );
}
