import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/group_screen.dart';
import 'package:friendsheet/app/groups_screen.dart';
import 'package:friendsheet/app/meeting_screen.dart';
import 'package:friendsheet/app/new_meeting_screen.dart';
import 'package:friendsheet/app/person_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/meetings/suggestions.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';
import '../support/screen_helpers.dart';

// ISSUE-014, condition 6 on the screens that already were: an activity's icon instead of its first letter
// (nowe-spotkanie.md #7, #9; spotkanie.md #P5), a group's imported icon (grupa.md #G2, lista-grup.md #GL3, osoba.md #R8),
// the icon chosen in "Popraw grupę" (#G8a, D5 = a), and the one name rule on "Nowe spotkanie" (#9). personsJournal is
// smallJournal with more people and "Zmyślona paczka" (Testyna, Łżyna). Made-up names only.

const String nb = ' ';

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
    await db.customStatement(
      "UPDATE activities SET icon = 'coffee' WHERE id = ${A.kawa}",
    );
    await db.customStatement(
      "UPDATE friend_groups SET icon = 'party' WHERE id = $paczkaId",
    );
  });
  tearDown(() => db.close());

  Future<void> pump(WidgetTester tester, Widget home) async {
    phone(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(theme: FriendsheetTheme.light, home: home),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    '"Nowe spotkanie": the frequent tiles and the suggestions show icons; a name of one that cannot be chosen is no new one',
    (tester) async {
      final SuggestionData data = await readSuggestions(
        db,
        today: fixtureToday,
      );
      await pump(
        tester,
        NewMeetingScreen(
          database: db,
          clock: () => fixtureNow,
          suggestions: () async => data,
        ),
      );
      final Finder what = find.widgetWithText(TextField, 'Wpisz aktywność');
      await reveal(tester, what);
      await tester.tap(what);
      await tester.pumpAndSettle();
      expect(
        find.byIcon(Icons.local_cafe_rounded),
        findsWidgets,
        reason: 'Kawa among "Częste"',
      );
      // Spacer, from the first version with the key "star": unknown → "inna".
      expect(find.byIcon(Icons.category_rounded), findsWidgets);

      await tester.enterText(what, 'kaw');
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.local_cafe_rounded), findsWidgets);

      // Typed without its case; the row says the stored name (przegląd `ui` U6).
      await tester.enterText(what, 'JEDZENIE');
      await tester.pumpAndSettle();
      expect(
        find.text('„Jedzenie” jest już w${nb}drzewie, ale nie do wyboru'),
        findsOneWidget,
      );
      expect(find.textContaining('jako nową aktywność'), findsNothing);

      await tester.enterText(what, 'Zmyślona nowa');
      await tester.pumpAndSettle();
      expect(
        find.text('Dodaj „Zmyślona nowa” jako nową aktywność'),
        findsOneWidget,
      );
      expect(find.textContaining('w${nb}drzewie'), findsNothing);
    },
  );

  testWidgets('a meeting\'s details: "Co robiliście?" with the icon (#P5)', (
    tester,
  ) async {
    await pump(
      tester,
      MeetingScreen(
        database: db,
        meetingId: M.kawa,
        clock: () => fixtureNow,
        editScreen: (_) => const Scaffold(body: Text('poprawka')),
      ),
    );
    await until(tester, () => textsOnScreen().contains('Co robiliście?'));
    expect(find.byIcon(Icons.local_cafe_rounded), findsOneWidget);
  });

  testWidgets(
    'groups: the imported icon on the list, the group and the person; "Popraw grupę" changes it (#G8a)',
    (tester) async {
      Widget groupScreen(int id) => GroupScreen(
        database: db,
        groupId: id,
        clock: () => fixtureNow,
        personScreen: (p) => Scaffold(appBar: AppBar(), body: Text('osoba $p')),
      );
      await pump(tester, GroupsScreen(database: db, groupScreen: groupScreen));
      await until(
        tester,
        () => textsOnScreen().any((t) => t.endsWith('grupa')),
      );
      expect(find.byIcon(Icons.celebration_rounded), findsOneWidget);

      await pump(tester, groupScreen(paczkaId));
      await until(
        tester,
        () => textsOnScreen().any((t) => t.startsWith('Do przejścia')),
      );
      expect(find.byIcon(Icons.celebration_rounded), findsOneWidget);
      await tester.tap(find.text('Popraw'));
      await tester.pumpAndSettle();
      final Finder sheet = find.byType(BottomSheet);
      expect(
        find.descendant(of: sheet, matching: find.text('Ikona')),
        findsOneWidget,
      );
      final Finder bez = find.descendant(
        of: sheet,
        matching: find.bySemanticsLabel('Ikona: bez ikony'),
      );
      expect(bez, findsOneWidget);
      final Finder gra = find.descendant(
        of: sheet,
        matching: find.bySemanticsLabel('Ikona: gra'),
      );
      await reveal(tester, gra);
      await tester.tap(gra);
      await tester.pumpAndSettle();
      await tester.tap(findButton('Zapisz zmiany'));
      await tester.pumpAndSettle();
      expect(
        (await rows(db, 'SELECT icon FROM friend_groups WHERE id = ?', [
          paczkaId,
        ])).single['icon'],
        'game',
      );
      await until(
        tester,
        () => find.byIcon(Icons.casino_rounded).evaluate().isNotEmpty,
      );

      await pump(
        tester,
        PersonScreen(
          database: db,
          personId: P.testyna,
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
      );
      await until(
        tester,
        () => textsOnScreen().any((t) => t.startsWith('Do przejścia')),
      );
      await reveal(tester, find.byIcon(Icons.casino_rounded));
      expect(find.byIcon(Icons.casino_rounded), findsOneWidget, reason: '#R8');
    },
  );

  testWidgets('a group without a key keeps the group icon', (tester) async {
    await db.customStatement('UPDATE friend_groups SET icon = NULL');
    await pump(
      tester,
      GroupsScreen(
        database: db,
        groupScreen: (_) => const Scaffold(body: Text('grupa')),
      ),
    );
    await until(tester, () => textsOnScreen().any((t) => t.endsWith('grupa')));
    expect(find.byIcon(Icons.groups_rounded), findsOneWidget);
  });
}
