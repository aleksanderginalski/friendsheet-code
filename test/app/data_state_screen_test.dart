import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/data_rows.dart';
import 'package:friendsheet/app/data_state_screen.dart';
import 'package:friendsheet/backup/backup_settings.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/importer.dart';

import '../support/backup_fakes.dart';
import '../support/database_helpers.dart';
import '../support/fake_copy.dart';
import '../support/fake_documents.dart';

// ISSUE-005: the "Stan danych" screen (vault 05_DESIGN/stan-danych.md) — every acceptance criterion, its states and the
// rules for touch, contrast and large text. Made-up copies only.

/// 1080 × 2400 at 420 dpi, the emulator the screen is checked on: 411 × 914 logical pixels.
void _phone(WidgetTester tester, {Size size = const Size(1080, 2400)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

/// Lets real I/O (files, the database) run between frames until [done].
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (int i = 0; i < 400; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
    if (done()) return;
  }
  final List<String> shown = [
    for (final Element e in find.byType(Text).evaluate())
      (e.widget as Text).data ?? (e.widget as Text).textSpan!.toPlainText(),
  ];
  fail('the screen never reached the expected state; it shows: $shown');
}

/// Scrolls the screen's list until [finder] is built and on screen: the list builds its children lazily.
Future<void> _reveal(WidgetTester tester, Finder finder) async {
  final Finder list = find
      .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
      .first;
  if (finder.evaluate().isEmpty) {
    // From the top down: the list may stand below what is sought, e.g. at the import's result.
    await tester.drag(list, const Offset(0, 20000));
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: list,
      maxScrolls: 100,
    );
  }
  await tester.ensureVisible(finder);
  // Until the list stops: a tap on a list still gliding after a drag only stops it, as on a phone.
  for (int i = 0; i < 5; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

/// The value shown on the row of [label] (spec: label on the left, value on the right).
String _valueOf(WidgetTester tester, String label) {
  // The screen's own row widget: label and value side by side, or the value under the label (review U1). ISSUE-007
  // moved it to data_rows.dart as `LabelValueRow`, unchanged.
  final Finder row = find
      .ancestor(of: find.text(label), matching: find.byType(LabelValueRow))
      .first;
  return tester
      .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
      .map((t) => t.data!)
      .singleWhere((t) => t != label);
}

/// The rows of the result's table, cell texts.
List<List<String>> _tableRows(WidgetTester tester) => [
  for (final TableRow row in tester.widget<Table>(find.byType(Table)).children)
    [
      for (final Widget cell in row.children)
        ((cell as Padding).child! as Text).data!,
    ],
];

void main() {
  late FriendsheetDatabase db;
  late Directory dir;
  late DataLocation location;
  late Directory cache;
  late FakeBackupDocuments drive;

  setUp(() async {
    db = memoryDatabase();
    dir = await Directory.systemTemp.createTemp('friendsheet_state_');
    location = DataLocation.inDirectory(dir);
    cache = await Directory('${dir.path}/cache').create();
    drive = FakeBackupDocuments(Directory('${dir.path}/drive'));
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  final DateTime now = DateTime.utc(2026, 12, 15, 12);

  /// The backup's state as the app keeps it: `backup.json` next to the database of [backupServiceIn].
  Future<void> backupState(WidgetTester tester, BackupSettings settings) =>
      tester.runAsync(
        () => BackupSettingsStore(
          File('${dir.path}/data/backup.json'),
        ).write(settings),
      );

  Widget app({
    FriendsheetDatabase? database,
    FakeCopyDocuments? documents,
    ThemeMode mode = ThemeMode.light,
    double textScale = 1,
  }) => MaterialApp(
    theme: ThemeData(brightness: Brightness.light),
    darkTheme: ThemeData(brightness: Brightness.dark),
    themeMode: mode,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: DataStateScreen(
      database: database ?? db,
      location: location,
      documents: documents ?? FakeCopyDocuments(),
      cacheDirectory: () async => cache,
      backup: backupServiceIn(dir, database ?? db, drive, clock: () => now),
      now: () => now,
    ),
  );

  Future<void> open(WidgetTester tester, Widget widget) async {
    await tester.pumpWidget(widget);
    await _until(tester, () => find.text('Wersja bazy').evaluate().isNotEmpty);
    // ISSUE-006: the backup section is part of the first state too — `backup.json` read from disk — once the list
    // builds it (at large text it lies below what the list builds).
    await _until(
      tester,
      () =>
          find.text('Kopia zapasowa', skipOffstage: false).evaluate().isEmpty ||
          find
              .text('Ostatnia udana kopia', skipOffstage: false)
              .evaluate()
              .isNotEmpty,
    );
  }

  Future<void> importWith(
    WidgetTester tester,
    FakeCopyDocuments documents,
  ) async {
    await _reveal(tester, find.text('Wczytaj kopię'));
    await _reveal(tester, find.text('Wczytaj kopię'));
    await tester.tap(find.text('Wczytaj kopię'));
    // Offstage too: the result may be built below the screen until the screen scrolls to it.
    bool shown(String text) =>
        find.textContaining(text, skipOffstage: false).evaluate().isNotEmpty;
    await _until(
      tester,
      () =>
          shown('Kopia wczytana') ||
          shown('Nie wczytano') ||
          shown('przerwane błędem') ||
          documents.content == null,
    );
    // The 300 ms scroll to the result, and the second reading of the data.
    for (int i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> scrollToTop(WidgetTester tester) async {
    await tester.drag(find.byType(ListView), const Offset(0, 5000));
    await tester.pump(const Duration(milliseconds: 500));
  }

  group('AC-1: the eight numbers', () {
    testWidgets('an empty app: eight zeros, in the order of the criterion', (
      tester,
    ) async {
      _phone(tester);
      await open(tester, app());
      final List<String> labels = [
        for (final (String label, String _) in dataStateMainCounts) label,
      ];
      expect(labels, [
        'Spotkania',
        'Notatki',
        'Osoby',
        'Pary',
        'Aktywności',
        'Tematy',
        'Grupy',
        'Zdjęcia',
      ]);
      double previous = -1;
      for (final String label in labels) {
        expect(_valueOf(tester, label), '0', reason: label);
        final double y = tester.getTopLeft(find.text(label)).dy;
        expect(y, greaterThan(previous), reason: '$label in its place');
        previous = y;
      }
      expect(_valueOf(tester, 'Wersja bazy'), '1');
    });

    testWidgets('after an import: each number is the rows of its table', (
      tester,
    ) async {
      _phone(tester);
      await tester.runAsync(() => importCopy(db, fakeCopy()));
      await open(tester, app());
      for (final (String label, String table) in dataStateMainCounts) {
        final int rowsInTable =
            (await tester.runAsync(
                  () => rows(db, 'SELECT COUNT(*) AS n FROM $table'),
                ))!.single['n']!
                as int;
        expect(_valueOf(tester, label), '$rowsInTable', reason: label);
      }
      expect(_valueOf(tester, 'Spotkania'), '6');
      expect(_valueOf(tester, 'Notatki'), '4');
      expect(_valueOf(tester, 'Zdjęcia'), '0');
    });

    testWidgets('"Wszystkie tabele": every table and the photo files', (
      tester,
    ) async {
      _phone(tester);
      await tester.runAsync(() => importCopy(db, fakeCopy()));
      await open(tester, app());
      await tester.tap(find.text('Wszystkie tabele'));
      await tester.pump(const Duration(milliseconds: 500));
      final DataState state = (await tester.runAsync(
        () => readDataState(db, mediaDir: location.mediaDir),
      ))!;
      expect(state.rowCounts.keys.toSet(), dataStateTableLabels.keys.toSet());
      for (final MapEntry<String, String> e in dataStateTableLabels.entries) {
        await _reveal(tester, find.text(e.value).last);
        expect(
          tester
              .widgetList<Text>(
                find.descendant(
                  of: find
                      .ancestor(
                        of: find.text(e.value).last,
                        matching: find.byType(Row),
                      )
                      .first,
                  matching: find.byType(Text),
                ),
              )
              .last
              .data,
          '${state.rowCounts[e.key]}',
          reason: e.value,
        );
      }
      await _reveal(tester, find.text('Pliki zdjęć'));
      expect(_valueOf(tester, 'Pliki zdjęć'), '0');
    });
  });

  testWidgets(
    'AC-2: the same fingerprint on two openings, another after one note changes',
    (tester) async {
      _phone(tester);
      await tester.runAsync(() => importCopy(db, fakeCopy()));
      final String expected = (await tester.runAsync(
        () => readDataState(db, mediaDir: location.mediaDir),
      ))!.shortFingerprint;

      await open(tester, app());
      final String first = _valueOf(tester, 'Odcisk danych');
      expect(first, expected);
      expect(first, hasLength(16));

      await tester.pumpWidget(const SizedBox());
      await open(tester, app());
      expect(_valueOf(tester, 'Odcisk danych'), first);

      await tester.runAsync(
        () => db.customStatement(
          "UPDATE notes SET content = content || 'x' WHERE id = 1",
        ),
      );
      await tester.pumpWidget(const SizedBox());
      await open(tester, app());
      expect(_valueOf(tester, 'Odcisk danych'), isNot(first));
    },
  );

  group('AC-3: "w pliku" next to "w aplikacji" after the import', () {
    testWidgets(
      'the 17 control numbers, the file, the time — and the numbers above change',
      (tester) async {
        // A wide window, so the three columns fit even in the test font (every glyph one em wide).
        _phone(tester, size: const Size(2400, 2400));
        final FakeCopyDocuments documents = FakeCopyDocuments(
          content: jsonEncode(fakeCopy()),
        );
        await open(tester, app(documents: documents));
        await importWith(tester, documents);

        expect(
          find.text('Kopia wczytana — 17 z 17 liczb zgodnych'),
          findsOneWidget,
        );
        expect(find.textContaining('kopia-wymyslona.json · '), findsOneWidget);
        expect(find.textContaining('trwało '), findsOneWidget);
        // The screen scrolled to the result.
        expect(
          tester.getRect(find.textContaining('Kopia wczytana')).bottom,
          lessThan(914),
        );
        final List<List<String>> table = _tableRows(tester);
        expect(table.first, ['', 'w pliku', 'w aplikacji']);
        expect([for (final r in table.skip(1)) r.first], controlCountLabels);
        for (final List<String> r in table.skip(1)) {
          expect(r[1], '${fakeCopyCounts[r.first]}', reason: r.first);
          expect(r[2], '${fakeCopyCounts[r.first]}', reason: r.first);
        }

        await scrollToTop(tester);
        expect(_valueOf(tester, 'Spotkania'), '6');
      },
    );

    testWidgets(
      'a copy the import refuses: its problem, no numbers, the data above unchanged',
      (tester) async {
        _phone(tester);
        await tester.runAsync(() => importCopy(db, fakeCopy()));
        final Map<String, Object?> broken = fakeCopy();
        data(broken, 'meetings', meetingId(1))['testowePole'] = 'x';
        final FakeCopyDocuments documents = FakeCopyDocuments(
          content: jsonEncode(broken),
          name: 'kopia-z-bledem.json',
        );
        await open(tester, app(documents: documents));
        final String before = _valueOf(tester, 'Odcisk danych');
        await importWith(tester, documents);

        expect(
          find.text('Nie wczytano — dane w aplikacji bez zmian'),
          findsOneWidget,
        );
        expect(
          find.text('• spotkanie: nieznane pole data.testowePole'),
          findsOneWidget,
        );
        // One sentence; the guarantee about values is ISSUE-004's, not the author's business (review U5).
        expect(
          find.text(
            'Plik nie przeszedł sprawdzenia, więc liczb z pliku nie ma.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('nigdy treść'), findsNothing);
        expect(find.byType(Table), findsNothing);
        await scrollToTop(tester);
        expect(_valueOf(tester, 'Odcisk danych'), before);
      },
    );

    testWidgets(
      'the guard refuses: the problem with its count, and the table marks what differs with ≠',
      (tester) async {
        // A wide window, so the three columns fit even in the test font (every glyph one em wide).
        _phone(tester, size: const Size(2400, 2400));
        await tester.runAsync(() async {
          await db.customStatement(
            'INSERT INTO persons (first_name, created_at) VALUES '
            "('Testowa', '2026-12-01T10:00:00.000000Z'), "
            "('Wymyślona', '2026-12-01T10:00:00.000000Z')",
          );
        });
        final FakeCopyDocuments documents = FakeCopyDocuments(
          content: jsonEncode(fakeCopy()),
        );
        await open(tester, app(documents: documents));
        await importWith(tester, documents);

        expect(
          find.text('Nie wczytano — dane w aplikacji bez zmian'),
          findsOneWidget,
        );
        expect(
          find.text(
            '• w aplikacji są wpisy, których nie ma w żadnej kopii — import by je skasował — 2 razy',
          ),
          findsOneWidget,
        );
        final List<List<String>> table = _tableRows(tester);
        expect(table.first, ['', 'w pliku', 'w aplikacji\n(bez zmian)']);
        final List<String> osoby = table.singleWhere((r) => r.first == 'osoby');
        expect(osoby, ['osoby', '5', '≠ 2']);
        final List<String> spotkania = table.singleWhere(
          (r) => r.first == 'spotkania',
        );
        expect(spotkania, ['spotkania', '6', '≠ 0']);
        // The table speaks in the panel's colour, like the rest of the refusal (review U3).
        final Color onError = Theme.of(
          tester.element(find.byType(Table)),
        ).colorScheme.onErrorContainer;
        for (final Text cell in tester.widgetList<Text>(
          find.descendant(of: find.byType(Table), matching: find.byType(Text)),
        )) {
          expect(cell.style!.color, onError, reason: cell.data);
        }
      },
    );

    testWidgets(
      'a second tap while the system window opens does nothing — no "window already open" (review U4)',
      (tester) async {
        _phone(tester);
        final Completer<void> window = Completer<void>();
        final FakeCopyDocuments documents = FakeCopyDocuments(
          content: jsonEncode(fakeCopy()),
          openGate: window,
        );
        await open(tester, app(documents: documents));
        await _reveal(tester, find.text('Wczytaj kopię'));
        await tester.tap(find.text('Wczytaj kopię'));
        await _until(tester, () => documents.opened == 1);
        await tester.tap(find.text('Wczytaj kopię'));
        await tester.pump();
        await tester.tap(find.text('Wczytaj kopię'));
        for (int i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(documents.opened, 1);
        expect(find.textContaining('Nie wczytano'), findsNothing);

        // The author closes the window: nothing to see, and the button works again.
        documents.content = null;
        window.complete();
        for (int i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(find.textContaining('Nie wczytano'), findsNothing);
        documents.openGate = null;
        await tester.tap(find.text('Wczytaj kopię'));
        await _until(tester, () => documents.opened == 2);
      },
    );

    testWidgets('a file that cannot be read: its reason, no table', (
      tester,
    ) async {
      _phone(tester);
      final FakeCopyDocuments documents = FakeCopyDocuments(
        content: jsonEncode(fakeCopy()),
        readError: 'too_large',
      );
      await open(tester, app(documents: documents));
      await importWith(tester, documents);
      expect(
        find.text('Nie wczytano — dane w aplikacji bez zmian'),
        findsOneWidget,
      );
      expect(
        find.text(
          '• plik jest większy niż 50 MB — to nie jest kopia pierwszej wersji',
        ),
        findsOneWidget,
      );
      expect(find.byType(Table), findsNothing);
    });

    testWidgets(
      'an error in the middle of writing: shown, with its type only, and the data above unchanged',
      (tester) async {
        _phone(tester);
        await tester.runAsync(() async {
          await importCopy(db, fakeCopy());
          await db.customStatement(
            'CREATE TRIGGER testowy_blad BEFORE INSERT ON notes '
            "BEGIN SELECT RAISE(ABORT, 'Testowy błąd zapisu'); END",
          );
        });
        final FakeCopyDocuments documents = FakeCopyDocuments(
          content: jsonEncode(fakeCopy()),
        );
        await open(tester, app(documents: documents));
        final String before = _valueOf(tester, 'Odcisk danych');
        await importWith(tester, documents);
        expect(find.text('Wczytywanie przerwane błędem'), findsOneWidget);
        expect(find.textContaining('Błąd: SqliteException.'), findsOneWidget);
        expect(find.textContaining('Testowy błąd zapisu'), findsNothing);
        await scrollToTop(tester);
        expect(_valueOf(tester, 'Odcisk danych'), before);
      },
    );

    testWidgets('the window closed: no message, an earlier result stays', (
      tester,
    ) async {
      _phone(tester);
      final FakeCopyDocuments documents = FakeCopyDocuments(
        content: jsonEncode(fakeCopy()),
      );
      await open(tester, app(documents: documents));
      await importWith(tester, documents);
      expect(find.textContaining('Kopia wczytana'), findsOneWidget);

      documents.content = null;
      await _reveal(tester, find.text('Wczytaj kopię'));
      await tester.tap(find.text('Wczytaj kopię'));
      await _until(tester, () => documents.opened == 2);
      await tester.pump();
      expect(documents.opened, 2);
      expect(find.textContaining('Kopia wczytana'), findsOneWidget);
      expect(find.textContaining('Nie wczytano'), findsNothing);
    });
  });

  testWidgets(
    'while the import runs: progress instead of the button, the last result gone, no way back (D7)',
    (tester) async {
      _phone(tester);
      final Completer<void> gate = Completer<void>();
      final FakeCopyDocuments documents = FakeCopyDocuments(
        content: jsonEncode(fakeCopy()),
      );
      // A route below, so "back" would leave the screen.
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        (app(documents: documents) as MaterialApp).home!,
                  ),
                ),
                child: const Text('Testowe wejście'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Testowe wejście'));
      await _until(
        tester,
        () => find.text('Wersja bazy').evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 500));

      await importWith(tester, documents);
      expect(find.textContaining('Kopia wczytana'), findsOneWidget);

      documents.readGate = gate;
      await _reveal(tester, find.text('Wczytaj kopię'));
      await tester.tap(find.text('Wczytaj kopię'));
      await _until(
        tester,
        () => find.text('Wczytuję kopię…').evaluate().isNotEmpty,
      );
      expect(find.text('Wczytaj kopię'), findsNothing);
      expect(find.textContaining('Kopia wczytana'), findsNothing);
      final IconButton back = tester.widget(
        find.ancestor(
          of: find.byType(BackButtonIcon),
          matching: find.byType(IconButton),
        ),
      );
      expect(back.onPressed, isNull);

      await tester.binding.handlePopRoute();
      // Long enough for a route's way out to end, so a screen that did leave is gone from the tree.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.byType(DataStateScreen),
        findsOneWidget,
        reason: 'still there',
      );
      expect(find.text('Testowe wejście'), findsNothing);

      gate.complete();
      await _until(
        tester,
        () => find.textContaining('Kopia wczytana').evaluate().isNotEmpty,
      );
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text('Stan danych'),
        findsNothing,
        reason: 'back works again',
      );
    },
  );

  testWidgets(
    'a database that cannot be read: the message, and no import into it',
    (tester) async {
      _phone(tester);
      // A database newer than the app: opening it fails, as it does on the phone (database.dart → migration).
      final FriendsheetDatabase newer = FriendsheetDatabase(
        NativeDatabase.memory(
          setup: (raw) => raw.execute('PRAGMA user_version = 99'),
        ),
      );
      addTearDown(() => tester.runAsync(newer.close));
      await tester.pumpWidget(app(database: newer));
      await _until(
        tester,
        () => find
            .textContaining('Nie udało się odczytać danych')
            .evaluate()
            .isNotEmpty,
      );
      await _reveal(tester, find.text('Wczytaj kopię'));
      final FilledButton button = tester.widget(
        find.ancestor(
          of: find.text('Wczytaj kopię'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(button.onPressed, isNull);
    },
  );

  group('AC-4: the last backup and the warning', () {
    test('backupWarning: none yet, exactly 7 × 24 h, a minute more', () {
      expect(
        backupWarning(null, now),
        'kopii jeszcze nie było. Dane w aplikacji nie mają kopii poza telefonem.',
      );
      expect(backupWarning(now.subtract(const Duration(days: 7)), now), isNull);
      expect(
        backupWarning(now.subtract(const Duration(days: 7, minutes: 1)), now),
        'ostatnia kopia ma 7 dni. Zmiany z tego czasu nie mają kopii poza telefonem.',
      );
      expect(
        backupWarning(now.subtract(const Duration(days: 12, hours: 3)), now),
        startsWith('ostatnia kopia ma 12 dni.'),
      );
      expect(
        backupWarning(now.subtract(const Duration(hours: 1)), now),
        isNull,
      );
    });

    test(
      'a change of summer time inside the week does not move the threshold',
      () {
        // Poland moves to CEST on 2026-03-29 at 01:00 UTC: 12:00 local is 11:00 UTC before and 10:00 UTC after.
        final DateTime last = DateTime.utc(2026, 3, 24, 11); // 12:00 CET
        expect(
          backupWarning(last, last.add(const Duration(days: 7))),
          isNull,
          reason: '7 × 24 h exactly, though 13:00 CEST on the wall clock',
        );
        expect(
          backupWarning(last, DateTime.utc(2026, 3, 31, 10, 1)),
          isNull,
          reason: '12:01 CEST is still less than 7 × 24 h',
        );
        expect(
          backupWarning(last, DateTime.utc(2026, 3, 31, 11, 1)),
          isNotNull,
        );
      },
    );

    for (final ThemeMode mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets(
        'no backup yet: "jeszcze nie było" and a warning of colour, icon and word (${mode.name})',
        (tester) async {
          _phone(tester);
          await open(tester, app(mode: mode));
          await _reveal(tester, find.textContaining('Uwaga'));
          expect(_valueOf(tester, 'Ostatnia udana kopia'), 'jeszcze nie było');
          final Finder warning = find.ancestor(
            of: find.byIcon(Icons.warning_amber_rounded),
            matching: find.byType(Container),
          );
          final BoxDecoration box =
              tester.widget<Container>(warning.first).decoration!
                  as BoxDecoration;
          final ColorScheme colors = Theme.of(
            tester.element(find.text('Kopia zapasowa')),
          ).colorScheme;
          expect(box.color, colors.errorContainer);
          final Text text = tester.widget(
            find.descendant(
              of: warning.first,
              matching: find.byWidgetPredicate(
                (w) => w is Text && w.textSpan != null,
              ),
            ),
          );
          expect(
            text.textSpan!.toPlainText(),
            'Uwaga: kopii jeszcze nie było. Dane w aplikacji nie mają kopii poza telefonem.',
          );
        },
      );
    }

    testWidgets('a backup 3 days old: its date and "3 dni temu", no warning', (
      tester,
    ) async {
      _phone(tester);
      final DateTime last = now.subtract(const Duration(days: 3));
      await backupState(
        tester,
        BackupSettings(
          recipient: 'age1test',
          documentUri: 'content://fake/kopia',
          lastSuccessAt: last,
        ),
      );
      await open(tester, app());
      await _until(tester, () => find.text('3 dni temu').evaluate().isNotEmpty);
      await _reveal(tester, find.text('Ostatnia udana kopia'));
      final DateTime local = last.toLocal();
      String two(int v) => v.toString().padLeft(2, '0');
      expect(
        _valueOf(tester, 'Ostatnia udana kopia'),
        '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}',
      );
      expect(find.text('3 dni temu'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    });

    testWidgets('a backup 12 days old: the warning with the days', (
      tester,
    ) async {
      _phone(tester);
      await backupState(
        tester,
        BackupSettings(
          recipient: 'age1test',
          documentUri: 'content://fake/kopia',
          lastSuccessAt: now.subtract(const Duration(days: 12)),
        ),
      );
      await open(tester, app());
      await _until(
        tester,
        () => find
            .textContaining('ostatnia kopia ma 12 dni.')
            .evaluate()
            .isNotEmpty,
      );
      await _reveal(tester, find.byIcon(Icons.warning_amber_rounded));
      expect(find.textContaining('ostatnia kopia ma 12 dni.'), findsOneWidget);
    });
  });

  group('large text', () {
    testWidgets(
      'at 200 %: no word of a label breaks — each row puts its numbers under its label',
      (tester) async {
        _phone(tester);
        final FakeCopyDocuments documents = FakeCopyDocuments(
          content: jsonEncode(fakeCopy()),
        );
        await open(tester, app(documents: documents, textScale: 2));
        await importWith(tester, documents);
        expect(find.byType(Table), findsNothing);
        // spotkania and uczestnictwa: 6 each in the fake copy.
        expect(
          find.text(
            'w\u00A0pliku\u00A06 · w\u00A0aplikacji\u00A06',
            skipOffstage: false,
          ),
          findsNWidgets(2),
        );
        expect(find.text('spotkania'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'at 200 %: the fingerprint stands under its label instead of breaking beside it (review U1)',
      (tester) async {
        _phone(tester);
        await open(tester, app(textScale: 2));
        await _reveal(tester, find.text('Odcisk danych'));
        final String fingerprint = _valueOf(tester, 'Odcisk danych');
        expect(
          tester.getTopLeft(find.text(fingerprint)).dy,
          greaterThanOrEqualTo(
            tester.getBottomLeft(find.text('Odcisk danych')).dy,
          ),
        );
        // At 100 % on a wide window it stays beside it.
        await tester.pumpWidget(const SizedBox());
        _phone(tester, size: const Size(2400, 2400));
        await open(tester, app());
        expect(
          tester.getTopLeft(find.text(fingerprint)).dy,
          lessThan(tester.getBottomLeft(find.text('Odcisk danych')).dy),
        );
      },
    );

    testWidgets('where the words fit: the table', (tester) async {
      _phone(tester, size: const Size(2400, 2400));
      final FakeCopyDocuments documents = FakeCopyDocuments(
        content: jsonEncode(fakeCopy()),
      );
      await open(tester, app(documents: documents));
      await importWith(tester, documents);
      expect(find.byType(Table), findsOneWidget);
      expect(find.textContaining('pliku\u00A06'), findsNothing);
    });

    testWidgets('the whole screen at 200 % without an overflow', (
      tester,
    ) async {
      _phone(tester);
      await tester.runAsync(() => importCopy(db, fakeCopy()));
      await open(tester, app(textScale: 2));
      await _reveal(tester, find.text('Wszystkie tabele'));
      await tester.tap(find.text('Wszystkie tabele'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.drag(find.byType(ListView), const Offset(0, -5000));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
    });
  });

  for (final ThemeMode mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'touch targets, labels, contrast, and every button acts (${mode.name})',
      (tester) async {
        _phone(tester);
        final SemanticsHandle semantics = tester.ensureSemantics();
        final FakeCopyDocuments documents = FakeCopyDocuments(
          content: jsonEncode(fakeCopy()),
        );
        await open(tester, app(documents: documents, mode: mode));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        await importWith(tester, documents);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        int buttons = 0;
        void visit(SemanticsNode node) {
          final SemanticsData data = node.getSemanticsData();
          if (data.flagsCollection.isButton &&
              data.flagsCollection.isEnabled == Tristate.isTrue) {
            buttons++;
            expect(
              data.hasAction(SemanticsAction.tap),
              isTrue,
              reason: 'a button without a tap action: ${data.label}',
            );
          }
          node.visitChildren((child) {
            visit(child);
            return true;
          });
        }

        visit(tester.getSemantics(find.byType(Scaffold)));
        expect(buttons, greaterThan(0));
        semantics.dispose();
      },
    );
  }
}
