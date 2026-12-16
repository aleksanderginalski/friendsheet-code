import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/choice_tile.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/new_meeting_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/meetings/suggestions.dart';

import '../support/database_helpers.dart';
import '../support/screen_helpers.dart';

// ISSUE-009, "Nowe spotkanie" (vault 05_DESIGN/nowe-spotkanie.md; stop #1: W2, G3): condition 2 (typing — the field
// stays active), 3 (recently seen, a pair, a group), 4 (the saved meeting follows the rules), 5 ("Zapisane!", back to
// the start with true), 6 (style D, touch, contrast, 200 %, the save bar out of the way of the suggestions). Only
// made-up people.

final DateTime now = DateTime(2026, 12, 16, 21, 4);

void main() {
  late FriendsheetDatabase db;
  late SuggestionData data;

  setUp(() async {
    db = memoryDatabase();
    final DateTime at = DateTime.utc(2026);
    for (final (String first, String? last) in [
      ('Testyna', 'Wymyślińska'), // 1
      ('Przykładek', 'Zmyślony'), // 2
      ('Łżyna', 'Zmyślona'), // 3
      ('Zmyślek', 'Testowski'), // 4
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
        .into(db.friendGroups)
        .insert(FriendGroupsCompanion.insert(name: 'Planszówkowicze'));
    for (final (int person, int position) in [(3, 0), (4, 1), (1, 2)]) {
      await db
          .into(db.groupMembers)
          .insert(
            GroupMembersCompanion.insert(
              groupId: 1,
              personId: person,
              position: position,
            ),
          );
    }
    final int food = await db
        .into(db.activities)
        .insert(
          ActivitiesCompanion.insert(
            name: 'Jedzenie',
            icon: 'restaurant',
            isSelectable: false,
            createdAt: at,
          ),
        );
    await db
        .into(db.activities)
        .insert(
          ActivitiesCompanion.insert(
            name: 'Kawa',
            icon: 'local_cafe',
            parentId: Value(food),
            isSelectable: true,
            createdAt: at,
          ),
        ); // 2
    await db
        .into(db.activities)
        .insert(
          ActivitiesCompanion.insert(
            name: 'Kino',
            icon: 'movie',
            isSelectable: true,
            createdAt: at,
          ),
        );
    final int m = await db
        .into(db.meetings)
        .insert(
          MeetingsCompanion.insert(
            name: 'Wymyślone spotkanie',
            day: '2026-12-14',
            weight: 3,
            createdAt: at,
            updatedAt: at,
          ),
        );
    for (final (int person, int position) in [(1, 0), (2, 1), (3, 2), (4, 3)]) {
      await db
          .into(db.meetingPersons)
          .insert(
            MeetingPersonsCompanion.insert(
              meetingId: m,
              personId: person,
              position: position,
            ),
          );
    }
    await db
        .into(db.meetingActivities)
        .insert(
          MeetingActivitiesCompanion.insert(
            meetingId: m,
            activityId: 2,
            position: 0,
          ),
        );
    data = await readSuggestions(db, today: '2026-12-16');
  });
  tearDown(() => db.close());

  NewMeetingScreen screen({Duration panel = const Duration(seconds: 4)}) =>
      NewMeetingScreen(
        database: db,
        clock: () => now,
        suggestions: () async => data,
        savedPanelFor: panel,
      );

  /// The screen pushed from a start, so its result can be read: 'none' until it closes.
  Object? popped = 'none';
  Future<void> openFromStart(
    WidgetTester tester, {
    Duration panel = const Duration(seconds: 4),
  }) async {
    phone(tester);
    popped = 'none';
    await tester.pumpWidget(
      MaterialApp(
        theme: FriendsheetTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                popped = await Navigator.of(context).push<Object?>(
                  MaterialPageRoute(builder: (_) => screen(panel: panel)),
                );
              },
              child: const Text('otwórz'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('otwórz'));
    await tester.pumpAndSettle();
  }

  Future<void> openAlone(
    WidgetTester tester, {
    ThemeData? theme,
    double textScale = 1,
    Size size = const Size(1080, 2400),
  }) async {
    phone(tester, size: size);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: MaterialApp(
          theme: theme ?? FriendsheetTheme.light,
          home: screen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final Finder who = find.widgetWithText(TextField, 'Wpisz imię albo ksywkę');
  final Finder what = find.widgetWithText(TextField, 'Wpisz aktywność');
  final Finder name = find.widgetWithText(
    TextField,
    'np. Planszówki u Testyny',
  );
  final Finder note = find.widgetWithText(
    TextField,
    'Kilka słów: co się działo?',
  );
  Finder chosen(String label) => find.byWidgetPredicate(
    (w) => w is ChoiceTile && w.selected && w.label == label,
    description: 'chosen "$label"',
  );
  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  testWidgets(
    'condition 2: typed letters suggest people; a choice keeps the field active and empty',
    (tester) async {
      await openAlone(tester);
      await tester.enterText(who, 'zm');
      await tester.pumpAndSettle();
      expect(find.text('Zmyślek Testowski'), findsOneWidget);
      expect(find.text('Przykładek Zmyślony'), findsOneWidget);
      await tester.tap(find.text('Przykładek Zmyślony'));
      await tester.pumpAndSettle();
      expect(chosen('Przykładek'), findsOneWidget);
      expect(focused(), 'kto');
      expect(tester.widget<TextField>(who).controller!.text, isEmpty);
      // "l" finds "Ł"; the chosen one is not suggested again.
      await tester.enterText(who, 'lzy');
      await tester.pumpAndSettle();
      expect(find.text('Łżyna Zmyślona'), findsOneWidget);
      await tester.enterText(who, 'przyk');
      await tester.pumpAndSettle();
      expect(find.text('Przykładek Zmyślony'), findsNothing);
    },
  );

  testWidgets(
    'condition 2: the keyboard action picks the first suggestion, and on an empty field goes on',
    (tester) async {
      await openAlone(tester);
      await tester.enterText(who, 'lzy');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(chosen('Łżyna'), findsOneWidget);
      expect(focused(), 'kto');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(focused(), 'co');
      await tester.enterText(what, 'ka');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(chosen('Kawa'), findsOneWidget);
      expect(
        focused(),
        'co',
        reason:
            'the activity field stays active too (it lost focus in the first version)',
      );
    },
  );

  testWidgets(
    'condition 3: a pair under its person adds both, without repeating one already chosen',
    (tester) async {
      await openAlone(tester);
      await tester.enterText(who, 'przyk');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Przykładek Zmyślony'));
      await tester.pumpAndSettle();
      await tester.enterText(who, 'testy');
      await tester.pumpAndSettle();
      expect(find.text('Testyna i Przykładek'), findsOneWidget);
      expect(find.text('para'), findsOneWidget);
      await tester.tap(find.text('Testyna i Przykładek'));
      await tester.pumpAndSettle();
      expect(chosen('Testyna'), findsOneWidget);
      expect(chosen('Przykładek'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is ChoiceTile && w.selected && w.label != 'Dziś',
        ),
        findsNWidgets(2),
        reason: 'two people, Przykładek once',
      );
    },
  );

  testWidgets(
    'condition 3 (W2, G3): shortcuts under the active empty field; a group opens into its people',
    (tester) async {
      await openAlone(tester);
      expect(
        find.text('Ostatnio widziani'),
        findsNothing,
        reason: 'W2: not before the field is touched',
      );
      await tester.tap(who);
      await tester.pumpAndSettle();
      expect(find.text('Ostatnio widziani'), findsOneWidget);
      expect(find.text('Pary i grupy'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceTile, 'Planszówkowicze'));
      await tester.pumpAndSettle();
      expect(find.text('Planszówkowicze — kto był?'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceTile, 'Zmyślek'));
      await tester.pumpAndSettle();
      expect(chosen('Zmyślek'), findsOneWidget);
      expect(find.text('Wszyscy (2)'), findsOneWidget);
      await tester.tap(find.text('Wszyscy (2)'));
      await tester.pumpAndSettle();
      for (final String n in ['Łżyna', 'Zmyślek', 'Testyna']) {
        expect(chosen(n), findsOneWidget, reason: n);
      }
      expect(find.text('Planszówkowicze — kto był?'), findsNothing);
      // The order chosen: Zmyślek first, then the rest of the group in its order.
      final List<String> order = [
        for (final w in tester.widgetList<ChoiceTile>(
          find.byWidgetPredicate((w) => w is ChoiceTile && w.selected),
        ))
          w.label,
      ].where((l) => l != 'Dziś').toList();
      expect(order, ['Zmyślek', 'Łżyna', 'Testyna']);
    },
  );

  testWidgets(
    '#12b: the save bar hides while people or activities are chosen and comes back at the name',
    (tester) async {
      await openAlone(tester);
      expect(findButton('Zapisz spotkanie'), findsOneWidget);
      expect(find.text('Brakuje: kto, co, nazwa'), findsOneWidget);
      expect(
        tester.widget<LipButton>(findButton('Zapisz spotkanie')).onPressed,
        isNull,
      );
      await tester.tap(who);
      await tester.pumpAndSettle();
      expect(findButton('Zapisz spotkanie'), findsNothing);
      await tester.tap(name);
      await tester.pumpAndSettle();
      expect(findButton('Zapisz spotkanie'), findsOneWidget);
      expect(find.text('Brakuje: kto, co, nazwa'), findsOneWidget);
    },
  );

  testWidgets(
    'the disabled "Zapisz spotkanie" tells the screen reader what is missing',
    (tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await openAlone(tester);
      expect(
        find.bySemanticsLabel('Zapisz spotkanie. Brakuje: kto, co, nazwa'),
        findsOneWidget,
      );
      semantics.dispose();
    },
  );

  testWidgets(
    'conditions 4 and 5: the saved meeting, "Zapisane!", "Dalej" returns true',
    (tester) async {
      await openFromStart(tester);
      await tester.enterText(who, 'testy');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Testyna i Przykładek'));
      await tester.pumpAndSettle();
      await tester.enterText(what, 'kawa');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kawa'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Wczoraj'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wczoraj'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Kto wczoraj był?'));
      expect(find.text('Kto wczoraj był?'), findsOneWidget);
      await tester.enterText(name, '  Planszówki u Testyny  ');
      await tester.enterText(note, 'Przykładek wygrał trzeci raz z rzędu.');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Więcej: waga 3'));
      await tester.tap(find.text('Więcej: waga 3'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Większa waga'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Większa waga'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(findButton('Zapisz spotkanie'));
      await tester.tap(findButton('Zapisz spotkanie'));
      await until(
        tester,
        () => find
            .textContaining('aktywno')
            .evaluate()
            .any((e) => (e.widget as Text).data!.contains(' · ')),
      );
      expect(find.text('2 osoby · 1 aktywność · wczoraj'), findsOneWidget);
      final List<Map<String, Object?>> meetings =
          await tester.runAsync(
            () => rows(
              db,
              "SELECT * FROM meetings WHERE name = 'Planszówki u Testyny'",
            ),
          ) ??
          const [];
      expect(meetings.single['day'], '2026-12-15');
      expect(meetings.single['weight'], 5);
      final int id = meetings.single['id']! as int;
      expect(
        await tester.runAsync(
          () => rows(
            db,
            'SELECT person_id FROM meeting_persons WHERE meeting_id = ? ORDER BY position',
            [id],
          ),
        ),
        [
          {'person_id': 1},
          {'person_id': 2},
        ],
      );
      expect(
        await tester.runAsync(
          () => rows(
            db,
            'SELECT activity_id FROM meeting_activities WHERE meeting_id = ? ORDER BY position',
            [id],
          ),
        ),
        [
          {'activity_id': 2},
          {'activity_id': 1},
        ],
        reason: 'Kawa and its parent right after it',
      );
      expect(
        await tester.runAsync(
          () =>
              rows(db, 'SELECT content FROM notes WHERE meeting_id = ?', [id]),
        ),
        [
          {'content': 'Przykładek wygrał trzeci raz z rzędu.'},
        ],
      );
      await tester.pumpAndSettle();
      await tester.tap(findButton('Dalej'));
      await tester.pumpAndSettle();
      expect(popped, isTrue);
    },
  );

  testWidgets('"Zapisane!" closes the screen by itself', (tester) async {
    await openFromStart(tester, panel: const Duration(seconds: 2));
    await tester.enterText(who, 'lzy');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.enterText(what, 'kino');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.enterText(name, 'Kino');
    await tester.pumpAndSettle();
    await tester.tap(findButton('Zapisz spotkanie'));
    await until(
      tester,
      () => find
          .textContaining('aktywno')
          .evaluate()
          .any((e) => (e.widget as Text).data!.contains(' · ')),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(popped, isTrue);
  });

  testWidgets(
    'N1: "Odrzucić spotkanie?" when something is typed; an empty screen closes at once, nothing saved',
    (tester) async {
      await openFromStart(tester);
      await tester.tap(find.byTooltip('Zamknij'));
      await tester.pumpAndSettle();
      expect(popped, isNull, reason: 'empty: no question');
      await tester.tap(find.text('otwórz'));
      await tester.pumpAndSettle();
      await tester.enterText(note, 'Zmyślona notatka');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Zamknij'));
      await tester.pumpAndSettle();
      expect(find.text('Odrzucić spotkanie?'), findsOneWidget);
      await tester.tap(find.text('Wpisuj dalej'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(note).controller!.text,
        'Zmyślona notatka',
        reason: 'the note is still there',
      );
      await tester.tap(find.byTooltip('Zamknij'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Odrzuć'));
      await tester.pumpAndSettle();
      expect(popped, isFalse);
      expect(
        await tester.runAsync(
          () => rows(db, 'SELECT COUNT(*) AS n FROM meetings'),
        ),
        [
          {'n': 1},
        ],
      );
    },
  );

  testWidgets(
    '#15: a new person with the name of another — "Wybierz ją", or a nickname',
    (tester) async {
      await openAlone(tester);
      await tester.enterText(who, 'lzyna zmyslona');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dodaj „lzyna zmyslona” jako nową osobę'));
      await tester.pumpAndSettle();
      expect(
        find.text('Taka osoba już jest: Łżyna Zmyślona (ostatnio 2026-12-14).'),
        findsOneWidget,
      );
      expect(
        tester.widget<LipButton>(findButton('Dodaj')).onPressed,
        isNull,
        reason: 'no nickname yet',
      );
      await tester.tap(find.text('Wybierz ją'));
      await tester.pumpAndSettle();
      expect(chosen('Łżyna'), findsOneWidget);
      expect(focused(), 'kto');
    },
  );

  testWidgets(
    '#15 and #9: a new person and a new activity — "· nowa", written only with the meeting',
    (tester) async {
      await openAlone(tester);
      await tester.enterText(who, 'wymyslek testowicz');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dodaj „wymyslek testowicz” jako nową osobę'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Wymyslek'))
            .controller!
            .text,
        'Wymyslek',
      );
      expect(find.widgetWithText(TextField, 'Testowicz'), findsOneWidget);
      await tester.tap(findButton('Dodaj'));
      await tester.pumpAndSettle();
      expect(chosen('Wymyslek'), findsOneWidget);
      await tester.enterText(what, 'kawa');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('jako nową aktywność'),
        findsNothing,
        reason: 'the exact name exists',
      );
      await tester.enterText(what, 'kregle testowe');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dodaj „kregle testowe” jako nową aktywność'));
      await tester.pumpAndSettle();
      expect(chosen('Kregle testowe'), findsOneWidget);
      expect(find.text('· nowa'), findsNWidgets(2));
      expect(
        await tester.runAsync(
          () => rows(db, 'SELECT COUNT(*) AS n FROM persons'),
        ),
        [
          {'n': 4},
        ],
        reason: 'not before the save',
      );
    },
  );

  testWidgets(
    '#10: at most 50 units, the counter from 40, the error after leaving the field empty',
    (tester) async {
      await openAlone(tester);
      await tester.tap(name);
      await tester.pumpAndSettle();
      await tester.tap(note);
      await tester.pumpAndSettle();
      expect(find.text('Wpisz nazwę spotkania.'), findsOneWidget);
      await tester.enterText(name, 'x' * 45);
      await tester.pumpAndSettle();
      expect(find.text('Wpisz nazwę spotkania.'), findsNothing);
      expect(find.text('45/50'), findsOneWidget);
      await tester.enterText(name, 'y' * 60);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(name).controller!.text.length,
        lessThanOrEqualTo(50),
      );
    },
  );

  testWidgets(
    '#3: "Wczoraj" asks "Kto wczoraj był?"; the title follows the day',
    (tester) async {
      await openAlone(tester);
      expect(find.text('Kto dziś był?'), findsOneWidget);
      await tester.tap(find.text('Wczoraj'));
      await tester.pumpAndSettle();
      expect(find.text('Kto wczoraj był?'), findsOneWidget);
      expect(chosen('Wczoraj'), findsOneWidget);
    },
  );

  for (final (String mode, ThemeData theme) in [
    ('light', FriendsheetTheme.light),
    ('dark', FriendsheetTheme.dark),
  ]) {
    testWidgets(
      'condition 6: touch targets ≥ 48 dp, labels, contrast and tap actions in $mode mode — filled, with suggestions',
      (tester) async {
        // A tall screen: nothing scrolls, so no tile is half under the top edge (a clipped tile measures small).
        await openAlone(tester, theme: theme, size: const Size(1080, 4800));
        await tester.enterText(who, 'testy');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Testyna Wymyślińska'));
        await tester.pumpAndSettle();
        await tester.enterText(who, 'z');
        await tester.pumpAndSettle();
        await expectTouchAndContrast(tester);
        await tester.enterText(who, '');
        await tester.pumpAndSettle();
        await expectTouchAndContrast(tester);
      },
    );
  }

  testWidgets(
    'condition 6: text at 200 % — nothing overflows, the hint wraps',
    (tester) async {
      await openAlone(tester, textScale: 2);
      await tester.enterText(who, 'z');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zmyślek Testowski'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.widget<TextField>(who).decoration!.hintMaxLines, 2);
    },
  );

  testWidgets(
    'a group row is a button for the screen reader, its label said once',
    (tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await openAlone(tester);
      await tester.enterText(who, 'plansz');
      await tester.pumpAndSettle();
      final SemanticsNode node = tester.getSemantics(
        find.text('Planszówkowicze'),
      );
      final SemanticsData d = node.getSemanticsData();
      expect(d.label, 'Grupa Planszówkowicze, 3 osoby, pokaż osoby');
      expect(d.hasAction(SemanticsAction.tap), isTrue);
      semantics.dispose();
    },
  );
}
