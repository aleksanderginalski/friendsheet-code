import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/activities/activity_tree.dart';
import 'package:friendsheet/app/activities_screen.dart';
import 'package:friendsheet/app/activity_icons.dart';
import 'package:friendsheet/app/activity_merge_screen.dart';
import 'package:friendsheet/app/bar_title.dart';
import 'package:friendsheet/app/groups_screen.dart';
import 'package:friendsheet/app/persons_screen.dart';
import 'package:friendsheet/app/stats_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';

import '../support/database_helpers.dart';
import '../support/screen_helpers.dart';
import '../support/stats_fixtures.dart';

// ISSUE-035: the title in the top bar is Material 3's title large (22 sp), grows with the phone's text and is never cut.
// Since ISSUE-008 it had been 14 sp on every screen: the theme's own text styles have no size yet.
void main() {
  late FriendsheetDatabase db;
  setUpAll(loadNunito);
  setUp(() async {
    db = memoryDatabase();
    await statsJournal(db);
  });
  tearDown(() => db.close());

  Widget nowhere(int _) => const SizedBox();
  final Map<String, Widget Function()> screens = {
    'Osoby': () => PersonsScreen(
      database: db,
      personScreen: nowhere,
      groupsScreen: (_) => const SizedBox(),
    ),
    'Grupy': () => GroupsScreen(database: db, groupScreen: nowhere),
    'Aktywności': () => ActivitiesScreen(database: db),
    'Statystyki': () =>
        StatsScreen(database: db, personScreen: nowhere, clock: () => statsNow),
  };

  Future<void> open(
    WidgetTester tester,
    Widget screen, {
    required ThemeData theme,
    double scale = 1,
    Size size = const Size(1080, 2400),
  }) async {
    phone(tester, size: size);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(
          tester.view,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: MaterialApp(theme: theme, home: screen),
      ),
    );
    await settleIo(tester);
    await tester.pumpAndSettle();
  }

  /// The size the letters have on the screen: the style's, times the phone's text, times the fitting.
  double shownSize(WidgetTester tester, Finder title) {
    final RenderParagraph text = tester.renderObject<RenderParagraph>(title);
    final double fitted =
        tester.getRect(title).height / text.size.height; // 1 when it fits
    return text.textScaler.scale(text.text.style!.fontSize!) * fitted;
  }

  Finder title(String text) =>
      find.descendant(of: find.byType(BarTitle), matching: find.text(text));

  for (final (String mode, ThemeData theme) in [
    ('light', FriendsheetTheme.light),
    ('dark', FriendsheetTheme.dark),
  ]) {
    test(
      '$mode: the bar title has the size and line of title large, in 800',
      () {
        final TextStyle s = theme.appBarTheme.titleTextStyle!;
        final TextStyle scale =
            Typography.material2021().englishLike.titleLarge!;
        expect(scale.fontSize, 22);
        expect(s.fontSize, scale.fontSize);
        expect(s.height, scale.height);
        expect(s.fontWeight, FontWeight.w800);
        expect(s.fontFamily, FriendsheetTheme.font);
        expect(s.color, theme.colorScheme.onSurface);
      },
    );

    testWidgets('$mode: 22 sp on every screen with a title', (tester) async {
      for (final MapEntry<String, Widget Function()> e in screens.entries) {
        await open(tester, e.value(), theme: theme);
        expect(title(e.key), findsOneWidget, reason: e.key);
        expect(shownSize(tester, title(e.key)), closeTo(22, 0.01));
      }
    });
  }

  testWidgets(
    'text 200 % on a 360 dp phone: the title grows, whole, beside the bar\'s buttons — never smaller than at 100 % '
    'by more than its neighbour forces, never under the buttons',
    (tester) async {
      for (final MapEntry<String, Widget Function()> e in screens.entries) {
        await open(
          tester,
          e.value(),
          theme: FriendsheetTheme.light,
          scale: 2,
          size: const Size(945, 2100),
        );
        expect(tester.takeException(), isNull, reason: e.key);
        final Finder t = title(e.key);
        expect(
          tester.renderObject<RenderParagraph>(t).didExceedMaxLines,
          isFalse,
        );
        final Rect shown = tester.getRect(t);
        final Rect bar = tester.getRect(find.byType(AppBar));
        expect(shown.top, greaterThanOrEqualTo(bar.top), reason: e.key);
        expect(shown.bottom, lessThanOrEqualTo(bar.bottom), reason: e.key);
        for (final Element b in find.byType(TextButton).evaluate()) {
          final Rect button = tester.getRect(find.byWidget(b.widget));
          if (!bar.overlaps(button)) continue;
          expect(shown.right, lessThanOrEqualTo(button.left), reason: e.key);
        }
        printOnFailure('${e.key}: ${shownSize(tester, t)}');
        expect(shownSize(tester, t), greaterThanOrEqualTo(16), reason: e.key);
      }
    },
  );

  testWidgets('the longest fixed titles fit a 360 dp phone at 200 %, whole', (
    tester,
  ) async {
    for (final String t in ['Konfiguracja kopii', 'Odtwórz z kopii']) {
      await open(
        tester,
        Scaffold(
          appBar: AppBar(
            leading: const IconButton(onPressed: null, icon: BackButtonIcon()),
            title: BarTitle(t),
          ),
        ),
        theme: FriendsheetTheme.light,
        scale: 2,
        size: const Size(945, 2100),
      );
      expect(tester.getRect(title(t)).right, lessThanOrEqualTo(360 - 16));
      printOnFailure('$t: ${shownSize(tester, title(t))}');
      expect(shownSize(tester, title(t)), greaterThanOrEqualTo(22));
    }
  });

  testWidgets(
    'a name of 50 characters stands whole under the bar at 200 % — "Kto przy"',
    (tester) async {
      const String long = 'Wymyślona aktywność o bardzo długiej nazwie, a jak';
      expect(long.length, 50);
      await db.customStatement('UPDATE activities SET name = ? WHERE id = ?', [
        long,
        SA.spacer,
      ]);
      await open(
        tester,
        screens['Statystyki']!(),
        theme: FriendsheetTheme.light,
        scale: 2,
        size: const Size(945, 2100),
      );
      await tester.tap(find.text('Co'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(long));
      await tester.pumpAndSettle();
      await tester.tap(find.text(long));
      await tester.pumpAndSettle();
      await settleIo(tester);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(title('Kto przy'), findsOneWidget);
      final RenderParagraph name = tester.renderObject<RenderParagraph>(
        find.text(long),
      );
      expect(name.maxLines, isNull);
      expect(name.didExceedMaxLines, isFalse);
      expect(tester.getRect(find.text(long)).right, lessThanOrEqualTo(360));
      expect(
        tester.getSemantics(find.text(long)).flagsCollection.isHeader,
        isTrue,
      );
    },
  );

  testWidgets(
    '"Połącz z inną" with a name of 50 characters at 200 % and the keyboard open: the name scrolls away, the field '
    'stays on top and the list has room',
    (tester) async {
      const String long = 'Wymyślona aktywność o bardzo długiej nazwie, a jak';
      ActivityNode node(int id, String name) => ActivityNode(
        id: id,
        name: name,
        icon: 'category',
        selectable: true,
        meetingCount: 3,
        childCount: 0,
      );
      final ActivityNode source = node(1, long);
      tester.view.viewInsets = const FakeViewPadding(bottom: 735); // 280 dp
      addTearDown(tester.view.resetViewInsets);
      await open(
        tester,
        ActivityMergeScreen(
          database: db,
          source: source,
          tree: [source, for (int i = 2; i < 30; i++) node(i, 'Wymyślona $i')],
        ),
        theme: FriendsheetTheme.light,
        scale: 2,
        size: const Size(945, 2100),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(ActivityHeadline), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pumpAndSettle();
      final Rect bar = tester.getRect(find.byType(AppBar));
      final Rect field = tester.getRect(find.byType(TextField));
      expect(field.top, closeTo(bar.bottom, 1));
      const double keyboard = (2100 - 735) / 2.625;
      expect(keyboard - field.bottom, greaterThan(200));
    },
  );

  testWidgets(
    'the bar grows also when Android scales large text less than small',
    (tester) async {
      late double bar;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: _AndroidLikeScaler()),
          child: Builder(
            builder: (context) {
              bar = twoLineBarHeight(context);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(bar, closeTo(75.04, 0.01));
    },
  );

  testWidgets('a bar with two lines grows with the text and holds both', (
    tester,
  ) async {
    for (final (double scale, double height) in [
      (1, 56),
      (1.2, 67.2),
      (2, 75.04),
    ]) {
      late double bar, lines;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Builder(
            builder: (context) {
              bar = twoLineBarHeight(context);
              return const SizedBox();
            },
          ),
        ),
      );
      final TextTheme t = Typography.material2021().englishLike;
      lines =
          (t.titleLarge!.fontSize! * t.titleLarge!.height! +
              t.bodySmall!.fontSize! * t.bodySmall!.height!) *
          scale.clamp(1, 1.34);
      expect(bar, closeTo(height, 0.01));
      expect(bar, greaterThan(lines));
    }
  });

  test(
    'a bar title is always a BarTitle — a plain Text would be cut with "…"',
    () {
      for (final FileSystemEntity f in Directory('lib/app').listSync()) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        final String source = f.readAsStringSync();
        expect(
          RegExp(r'AppBar\(\s*title:\s*(const\s+)?Text\(').hasMatch(source),
          isFalse,
          reason: f.path,
        );
      }
    },
  );
}

/// Android 14's scaling at 200 %: small text doubles, large text grows less and 100 sp not at all.
class _AndroidLikeScaler extends TextScaler {
  const _AndroidLikeScaler();

  @override
  double scale(double fontSize) => switch (fontSize) {
    <= 12 => fontSize * 2,
    < 100 => fontSize * (2 - (fontSize - 12) / 88),
    _ => fontSize,
  };

  @override
  double get textScaleFactor => 2;
}
