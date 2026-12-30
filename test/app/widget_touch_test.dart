import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/friendsheet_app.dart';
import 'package:friendsheet/app/new_meeting_screen.dart';
import 'package:friendsheet/app/person_screen.dart';
import 'package:friendsheet/app/persons_screen.dart';
import 'package:friendsheet/app/show_mode.dart';
import 'package:friendsheet/app/start_screen.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/data/show_database.dart';
import 'package:friendsheet/persons/person_writer.dart';
import 'package:friendsheet/widget/birthday_widget.dart';

import '../support/backup_fakes.dart';
import '../support/fake_documents.dart';
import '../support/fake_home_widget.dart';
import '../support/screen_helpers.dart';
import '../support/story_fixtures.dart';

// ISSUE-021: a person touched on the birthdays' widget (vault 05_DESIGN/widget-urodzin.md → Navigation), in the whole
// app. Only made-up people.

void main() {
  late Directory dir;
  late DataLocation location;
  late FriendsheetDatabase db;
  late FakeHomeWidget home;
  final List<FriendsheetDatabase> shown = [];
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('friendsheet_touch_');
    location = DataLocation.inDirectory(dir);
    db = FriendsheetDatabase(NativeDatabase(location.databaseFile));
    await storyJournal(db);
    home = FakeHomeWidget();
  });
  tearDown(() async {
    for (final FriendsheetDatabase s in shown) {
      await s.close();
    }
    shown.clear();
    await db.close();
    await dir.delete(recursive: true);
  });

  bool journalRead() =>
      textsOnScreen().any((t) => t.contains('w\u00a0dzienniku'));

  Future<void> start(WidgetTester tester, {int? touched}) async {
    phone(tester);
    await tester.pumpWidget(
      FriendsheetApp(
        database: db,
        location: location,
        documents: FakeCopyDocuments(),
        cacheDirectory: () async => dir,
        backup: backupServiceIn(
          dir,
          db,
          FakeBackupDocuments(Directory('${dir.path}/drive')),
        ),
        openForShowing: (file) {
          final FriendsheetDatabase s = FriendsheetDatabase(
            NativeDatabase(file, setup: hidePrivateTables),
          );
          shown.add(s);
          return s;
        },
        birthdays: BirthdayWidget(file: birthdayWidgetFile(dir), home: home),
        touchedPerson: touched,
      ),
    );
    await settleIo(tester);
    await tester.pumpAndSettle();
  }

  Future<void> touch(WidgetTester tester, int person) async {
    home.touch(person);
    await settleIo(tester, rounds: 6);
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settleIo(tester, rounds: 6);
    await tester.pumpAndSettle();
  }

  /// Whose screens are open, from the one at the bottom.
  List<int> people() => [
    for (final Element e
        in find.byType(PersonScreen, skipOffstage: false).evaluate())
      (e.widget as PersonScreen).personId,
  ];

  testWidgets(
    'the app started by a touch: the person, and "back" is the start',
    (tester) async {
      await start(tester, touched: S.figlina);
      expect(find.byType(PersonScreen), findsOneWidget);
      expect(find.text('Figlina Testowska'), findsWidgets);
      await back(tester);
      expect(find.byType(PersonScreen), findsNothing);
      expect(journalRead(), isTrue);
    },
  );

  testWidgets(
    'without a touch the app opens on its start and writes the file',
    (tester) async {
      await start(tester);
      expect(people(), isEmpty);
      await until(tester, () => home.drawn > 0);
      expect(birthdayWidgetFile(dir).existsSync(), isTrue);
    },
  );

  testWidgets('a touch in a running app: over the start, not over the screens '
      'open before; the same person twice is one screen', (tester) async {
    await start(tester);
    await tester.tap(find.text('Osoby'));
    await settleIo(tester, rounds: 6);
    await tester.pumpAndSettle();
    expect(find.byType(PersonsScreen), findsOneWidget);

    await touch(tester, S.testyna);
    expect(people(), [S.testyna]);
    expect(find.byType(PersonsScreen, skipOffstage: false), findsNothing);
    await touch(tester, S.testyna);
    expect(people(), [S.testyna]);
    await touch(tester, S.bajdusz);
    expect(people(), [S.bajdusz]);
    await back(tester);
    expect(people(), isEmpty);
    expect(find.byType(StartScreen), findsOneWidget);
  });

  testWidgets('a half-written meeting waits under the person', (tester) async {
    await start(tester);
    await tester.tap(findButton('Nowe spotkanie'));
    await settleIo(tester, rounds: 6);
    await tester.pumpAndSettle();
    // Another day chosen is enough for the form to ask before it closes.
    await tester.tap(find.text('Wczoraj'));
    await tester.pumpAndSettle();
    await touch(tester, S.testyna);
    expect(people(), [S.testyna]);
    await back(tester);
    expect(find.byType(NewMeetingScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('an open sheet waits too, with what is typed in it', (
    tester,
  ) async {
    await start(tester, touched: S.figlina);
    await tester.tap(find.text('Popraw'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Figlinka');
    await tester.pumpAndSettle();
    await touch(tester, S.testyna);
    expect(people(), [S.figlina, S.testyna]);
    await back(tester);
    expect(find.text('Figlinka'), findsOneWidget);
  });

  testWidgets('a person who is gone opens nothing', (tester) async {
    await start(tester);
    await touch(tester, 999);
    expect(people(), isEmpty);
    expect(journalRead(), isTrue);
  });

  testWidgets('in the showing mode the person opens in it, without the private '
      'words', (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip('Więcej'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pokaż innym'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pokaż'));
    await until(tester, () => find.byType(ShowFrame).evaluate().isNotEmpty);
    await settleIo(tester);
    await touch(tester, S.testyna);
    expect(people(), [S.testyna]);
    expect(find.byType(ShowFrame), findsOneWidget);
    expect(find.text('Testyna Wymyślińska'), findsWidgets);
    expect(textsOnScreen().where((t) => t.contains('Tyśka')), isEmpty);
    expect(find.text('Popraw'), findsNothing);
  });

  testWidgets('a person deleted on that screen can be brought back, and the '
      'start reads again', (tester) async {
    late int id;
    await tester.runAsync(() async {
      id = await addPerson(db, firstName: 'Lipomir', lastName: 'Zmyślony');
    });
    await start(tester, touched: id);
    await tester.tap(find.byTooltip('Więcej'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usuń osobę'));
    await settleIo(tester, rounds: 6);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usuń').last);
    await settleIo(tester, rounds: 6);
    await tester.pump(const Duration(seconds: 1));
    expect(people(), isEmpty);
    expect(find.textContaining('Usunięto osobę'), findsOneWidget);
    await tester.tap(find.text('Cofnij'));
    await settleIo(tester, rounds: 6);
    expect(
      await tester.runAsync(
        () => (db.select(db.persons)..where((p) => p.id.equals(id))).get(),
      ),
      hasLength(1),
    );
  });

  testWidgets('a meeting changed from that screen shows on the start', (
    tester,
  ) async {
    await start(tester, touched: S.testyna);
    await tester.runAsync(
      () => db.customUpdate(
        "UPDATE meetings SET name = 'Zmyślona zmiana' WHERE day = (SELECT MAX(day) FROM meetings)",
        updates: {db.meetings},
      ),
    );
    await back(tester);
    expect(find.text('Zmyślona zmiana'), findsOneWidget);
  });

  testWidgets('the app that is gone listens no more', (tester) async {
    await start(tester);
    expect(home.listened, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(home.listened, isFalse);
  });
}
