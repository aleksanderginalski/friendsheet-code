import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/group_screen.dart';
import 'package:friendsheet/app/person_screen.dart';
import 'package:friendsheet/app/start_screen.dart';
import 'package:friendsheet/app/story_link.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';

import '../support/backup_fakes.dart';
import '../support/database_helpers.dart';
import '../support/screen_helpers.dart';
import '../support/story_fixtures.dart';

// ISSUE-019, warunek 1: the ways into the shared story — a person (osoba.md #R4a), a pair (#R7), a group (grupa.md
// #G3a) and the start's menu (ekran-startowy.md). What the story then shows: story_screen_test.dart.
void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await storyJournal(db);
  });
  tearDown(() => db.close());

  Widget story(List<int> people) =>
      Scaffold(appBar: AppBar(), body: Text('historia ${people.join(' ')}'));

  Future<void> open(
    WidgetTester tester,
    Widget home, {
    ThemeData? theme,
    required bool Function(String text) ready,
  }) async {
    phone(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(theme: theme ?? FriendsheetTheme.light, home: home),
    );
    await until(tester, () => textsOnScreen().any(ready));
    await tester.pumpAndSettle();
  }

  Future<void> openPerson(WidgetTester tester, int id, {ThemeData? theme}) =>
      open(
        tester,
        PersonScreen(
          database: db,
          personId: id,
          clock: () => storyNow,
          storyScreen: story,
        ),
        theme: theme,
        ready: (t) => t.startsWith('Do przejścia'),
      );

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  testWidgets('a person: the row under the meetings opens their story', (
    tester,
  ) async {
    await openPerson(tester, S.figlina);
    await tap(tester, find.byType(StoryLink));
    expect(find.text('historia ${S.figlina}'), findsOneWidget);
  });

  testWidgets('a person at no meeting has no story to open', (tester) async {
    await openPerson(tester, S.bajdusz);
    expect(find.text(StoryLink.title), findsNothing);
  });

  testWidgets('a pair: the action opens the story of both', (tester) async {
    await openPerson(tester, S.testyna);
    await tap(tester, find.text(StoryLink.title).last);
    expect(find.text('historia ${S.testyna} ${S.zmyslimir}'), findsOneWidget);
  });

  testWidgets('a group: the row opens the story of its people', (tester) async {
    await open(
      tester,
      GroupScreen(
        database: db,
        groupId: storyGroup,
        clock: () => storyNow,
        personScreen: (_) => const SizedBox(),
        storyScreen: story,
      ),
      ready: (t) => t.startsWith('Do przejścia'),
    );
    await tap(tester, find.byType(StoryLink));
    expect(find.text('historia 1 2 3'), findsOneWidget);
  });

  testWidgets('the start: ⋮ → "Wspólna historia", first in the menu', (
    tester,
  ) async {
    final Directory dir = Directory.systemTemp.createTempSync(
      'friendsheet_story_links_',
    );
    addTearDown(() => dir.deleteSync(recursive: true));
    await open(
      tester,
      StartScreen(
        database: db,
        backup: backupServiceIn(
          dir,
          db,
          FakeBackupDocuments(Directory('${dir.path}/drive')),
        ),
        clock: () => storyNow,
        dataStateScreen: (_) => const SizedBox(),
        newMeetingScreen: (_) => const SizedBox(),
        storyScreen: (_) => story(const []),
      ),
      ready: (t) => t.contains('Uwaga') || t.contains('kopii'),
    );
    await tap(tester, find.byTooltip('Więcej').first);
    expect(
      tester.getTopLeft(find.text(StoryLink.title)).dy,
      lessThan(tester.getTopLeft(find.text('Stan danych').last).dy),
    );
    await tap(tester, find.text(StoryLink.title));
    expect(find.textContaining('historia'), findsOneWidget);
    await settleIo(tester);
  });

  for (final (String mode, ThemeData theme) in [
    ('light', FriendsheetTheme.light),
    ('dark', FriendsheetTheme.dark),
  ]) {
    testWidgets('$mode: the row has a target, a label and contrast', (
      tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await openPerson(tester, S.testyna, theme: theme);
      expect(
        find.bySemanticsLabel(
          RegExp('^Wspólna historia, rok po roku, z.notatkami i.zdjęciami'),
        ),
        findsOneWidget,
      );
      await expectTouchAndContrast(tester);
      handle.dispose();
    });
  }
}
