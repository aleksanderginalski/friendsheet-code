import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/note_sheet.dart';
import 'package:friendsheet/app/person_screen.dart';
import 'package:friendsheet/app/persons_screen.dart';
import 'package:friendsheet/app/sheet_title.dart';
import 'package:friendsheet/app/stats_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';
import '../support/screen_helpers.dart';

// ISSUE-033, condition 8: the cross stands in one place in every sheet, and a field whose hint takes two lines at large
// text is one line high again once something is typed.
void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  Future<void> open(WidgetTester tester, Widget screen, String wait) async {
    phone(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(theme: FriendsheetTheme.light, home: screen),
    );
    await until(tester, () => textsOnScreen().any((t) => t.contains(wait)));
    await tester.pumpAndSettle();
  }

  /// The distance of the open sheet's cross from the sheet's right edge and top, then the sheet closed with it.
  Future<Offset> cross(WidgetTester tester) async {
    await tester.pumpAndSettle();
    expect(find.byType(SheetTitle), findsOneWidget);
    final Finder icon = find.descendant(
      of: find.byType(SheetTitle),
      matching: find.byIcon(Icons.close_rounded),
    );
    final Rect sheet = tester.getRect(find.byType(BottomSheet));
    final Offset at = tester.getTopRight(icon);
    expect(
      tester.getSize(
        find.descendant(
          of: find.byType(SheetTitle),
          matching: find.byType(IconButton),
        ),
      ),
      const Size(48, 48),
    );
    await tester.tap(icon);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    return Offset(sheet.right - at.dx, at.dy - sheet.top);
  }

  testWidgets('one place of the cross in all the sheets', (tester) async {
    final Map<String, Offset> places = {};
    await open(
      tester,
      PersonScreen(
        database: db,
        personId: P.testyna,
        clock: () => fixtureNow,
        meetingsScreen: (_) => const Scaffold(),
        personScreen: (_) => const Scaffold(),
        twinsScreen: (_) => const Scaffold(),
        groupScreen: (_) => const Scaffold(),
      ),
      'Do przejścia',
    );
    for (final String button in ['Dopisz temat', 'Dopisz ksywkę']) {
      await tester.tap(find.text(button));
      places[button] = await cross(tester);
    }
    await tester.tap(find.text('Urodziny'));
    places['Urodziny'] = await cross(tester);

    await open(
      tester,
      StatsScreen(
        database: db,
        clock: () => fixtureNow,
        personScreen: (_) => const Scaffold(),
      ),
      '2026',
    );
    await tester.tap(find.text('2026').first);
    places['rok'] = await cross(tester);

    expect(places, hasLength(4));
    expect(places.values.toSet(), hasLength(1), reason: '$places');
    expect(places.values.first.dx, 16, reason: 'over the content\'s edge');
  });

  testWidgets('the note\'s sheet too', (tester) async {
    phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: FriendsheetTheme.light,
        home: const Scaffold(
          body: Column(children: [SheetHandle(), SheetTitle('Notatka')]),
        ),
      ),
    );
    final Rect cross = tester.getRect(find.byIcon(Icons.close_rounded));
    expect(1080 / 2.625 - cross.right, closeTo(16, 0.01));
    expect(cross.top, 60, reason: 'as under the system\'s handle');
  });

  testWidgets('a two-line hint does not leave a two-line field', (
    tester,
  ) async {
    phone(tester, size: const Size(945, 2100));
    await tester.pumpWidget(
      MaterialApp(
        theme: FriendsheetTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: PersonsScreen(
          database: db,
          clock: () => fixtureNow,
          personScreen: (_) => const Scaffold(),
        ),
      ),
    );
    await until(
      tester,
      () => textsOnScreen().any((t) => t.contains('w\u00a0dzienniku')),
    );
    final Finder field = findField('Imię, nazwisko, ksywka');
    await tester.scrollUntilVisible(
      field,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final double hinted = tester.getSize(field).height;
    await tester.enterText(field, 'a');
    await tester.pumpAndSettle();
    expect(tester.getSize(field).height, lessThan(hinted - 20));
  });
}
