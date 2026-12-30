import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show MigrationStrategy, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/data_state_screen.dart';
import 'package:friendsheet/app/friendsheet_app.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/person_screen.dart';
import 'package:friendsheet/app/restore_notice.dart';
import 'package:friendsheet/app/restore_screen.dart';
import 'package:friendsheet/backup/backup_service.dart';
import 'package:friendsheet/backup/backup_settings.dart';
import 'package:friendsheet/backup/restore_service.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/persons/person_writer.dart';
import 'package:friendsheet/widget/birthday_widget.dart';

import '../support/backup_fakes.dart';
import '../support/fake_documents.dart';
import '../support/fake_home_widget.dart';
import '../support/restore_fakes.dart';
import '../support/screen_helpers.dart';

// ISSUE-007, the screen "Odtwórz z kopii" (vault 05_DESIGN/odtworzenie.md) inside the whole app: ⋮ → the screen, step 1
// (files, passphrase, "Otwórz kopię"), step 2 (what the backup holds, the sheet of days O3 = B, the warning and the
// dialog O6), the app reopened on "Stan danych" with the notice #1a, refusals, "back" blocked during a step (O11), touch
// targets and contrast, large text. Made-up data and passphrases only.

const int _now = FriendsheetDatabase.currentSchemaVersion;

class _Next extends FriendsheetDatabase {
  _Next(super.executor);

  @override
  int get schemaVersion => _now + 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) =>
        customStatement('ALTER TABLE persons ADD COLUMN testowa_ksywka TEXT'),
  );
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory tmp;
  late Directory data;
  late DataLocation location;
  late FriendsheetDatabase live;
  late FakeRestoreDocuments docs;
  late FakeBackupDocuments drive;
  late FakeDataLock lock;
  final List<FriendsheetDatabase> opened = [];

  Future<void> phoneWith({required bool data_}) async {
    await madeUpDatabase(
      location.databaseFile,
      withoutMeetings: 7,
      empty: !data_,
    );
    live = FriendsheetDatabase(NativeDatabase(location.databaseFile));
    opened.add(live);
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('friendsheet_restore_screen_');
    data = Directory('${tmp.path}/data')..createSync();
    location = DataLocation.inDirectory(data);
    docs = FakeRestoreDocuments();
    drive = FakeBackupDocuments(Directory('${tmp.path}/drive'));
    lock = FakeDataLock();
    opened.clear();
  });

  tearDown(() async {
    for (final FriendsheetDatabase db in opened) {
      try {
        await db.close();
      } on Object {
        // Closed by the restore already.
      }
    }
    // On Windows a file of the reopened app may still be held for a moment after the test: a few tries, then the
    // temporary directory is left to the system — only made-up data in it.
    for (int i = 0; i < 5; i++) {
      try {
        await tmp.delete(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  });

  RestoreService restoreFor(
    FriendsheetDatabase db, {
    int schemaVersion = _now,
  }) => RestoreService(
    dataDir: data,
    database: db,
    settings: BackupSettingsStore(File('${data.path}/backup.json')),
    documents: docs,
    backupDocuments: drive,
    lock: lock,
    schemaVersion: schemaVersion,
    openDatabase: schemaVersion != _now
        ? (f) => _Next(NativeDatabase(f))
        : null,
  );

  BackupService backupFor(FriendsheetDatabase db) =>
      backupServiceIn(tmp, db, drive, lock: lock);

  Widget app({int schemaVersion = _now, BirthdayWidget? birthdays}) =>
      FriendsheetApp(
        birthdays: birthdays,
        database: live,
        location: location,
        documents: FakeCopyDocuments(),
        cacheDirectory: () async => tmp,
        backup: backupFor(live),
        restore: restoreFor(live, schemaVersion: schemaVersion),
        reopen: () async {
          final FriendsheetDatabase db = FriendsheetDatabase(
            NativeDatabase(location.databaseFile),
          );
          opened.add(db);
          return AppData(
            database: db,
            backup: backupFor(db),
            restore: restoreFor(db),
          );
        },
      );

  /// A backup of two days: 2026-12-14 has the whole made-up copy, 2026-12-15 lost 5 meetings.
  Future<TestBackup> twoDays(WidgetTester tester) async =>
      (await tester.runAsync(
        () async => writeTestBackup(
          Directory('${tmp.path}/kopia'),
          days: {
            '2026-12-14': await madeUpDatabase(File('${tmp.path}/s/1.db')),
            '2026-12-15': await madeUpDatabase(
              File('${tmp.path}/s/2.db'),
              withoutMeetings: 5,
            ),
          },
        ),
      ))!;

  Future<TestBackup> oneDay(WidgetTester tester) async =>
      (await tester.runAsync(
        () async => writeTestBackup(
          Directory('${tmp.path}/kopia1'),
          days: {
            '2026-12-15': await madeUpDatabase(File('${tmp.path}/s/j.db')),
          },
        ),
      ))!;

  Future<DataState> phoneState(WidgetTester tester) async =>
      (await tester.runAsync(() => stateOfFile(location.databaseFile)))!;

  LipButton filled(WidgetTester tester, String label) =>
      tester.widget<LipButton>(findButton(label));

  /// ⋮ → "Odtwórz z kopii", both files picked, the passphrase typed.
  Future<void> toStep1(
    WidgetTester tester,
    TestBackup b, {
    String passphrase = restorePassphrase,
    void Function()? onScreen,
  }) async {
    final String backupUri = docs.add(b.backup);
    final String keyUri = docs.add(b.key);
    docs.picks.addAll([backupUri, keyUri]);
    await tester.tap(find.byTooltip('Więcej'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Odtwórz z kopii'));
    // The route's transition ends before the list can be scrolled.
    await tester.pumpAndSettle();
    onScreen?.call();
    await tester.pumpAndSettle();
    // At large text the buttons stand below the fold, not even built yet: scrolled to.
    await reveal(tester, findButton('Wybierz plik kopii'));
    await tester.tap(findButton('Wybierz plik kopii'));
    await until(
      tester,
      () => find
          .textContaining('friendsheet-kopia.age', skipOffstage: false)
          .evaluate()
          .isNotEmpty,
    );
    await reveal(tester, findButton('Wybierz plik klucza'));
    await tester.tap(findButton('Wybierz plik klucza'));
    await until(
      tester,
      () => find
          .textContaining('friendsheet-klucz.age', skipOffstage: false)
          .evaluate()
          .isNotEmpty,
    );
    await reveal(tester, find.byType(TextField));
    await tester.enterText(find.byType(TextField), passphrase);
    // The button's colours animate from disabled to enabled, and the contrast check reads pixels: the button whole on
    // screen, its colours settled.
    await reveal(tester, findButton('Otwórz kopię'));
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// "Otwórz kopię", then step 2 with the phone's numbers read (real I/O) and its button built at the end of the list.
  Future<void> openBackup(WidgetTester tester) async {
    await reveal(tester, findButton('Otwórz kopię'));
    await tester.tap(findButton('Otwórz kopię'));
    await until(tester, () => find.text('W kopii').evaluate().isNotEmpty);
    await tester.drag(find.byType(ListView), const Offset(0, -20000));
    await tester.pump();
    await until(
      tester,
      () =>
          findButton('Odtwórz stan z', startsWith: true).evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// [finder] is on screen, found once.
  Future<void> expectShown(WidgetTester tester, Finder finder) async {
    await reveal(tester, finder);
    expect(finder, findsOneWidget);
  }

  testWidgets('⋮ has "Odtwórz z kopii" under "Stan danych" (O2)', (
    tester,
  ) async {
    phone(tester);
    await tester.runAsync(() => phoneWith(data_: false));
    await tester.pumpWidget(app());
    await tester.tap(find.byTooltip('Więcej'));
    await tester.pumpAndSettle();
    final double dataState = tester.getTopLeft(find.text('Stan danych')).dy;
    final double restore = tester.getTopLeft(find.text('Odtwórz z kopii')).dy;
    expect(restore, greaterThan(dataState));
  });

  testWidgets('condition 1, a fresh phone: step 1, step 2 without warning nor ≠, then "Stan danych" with the notice and the '
      'backup\'s fingerprint (O4, O6, O7)', (tester) async {
    phone(tester);
    await tester.runAsync(() => phoneWith(data_: false));
    final TestBackup b = await twoDays(tester);
    await tester.pumpWidget(app());
    await toStep1(tester, b, passphrase: '');
    expect(
      filled(tester, 'Otwórz kopię').onPressed,
      isNull,
      reason: 'no passphrase yet',
    );
    await tester.enterText(find.byType(TextField), restorePassphrase);
    await tester.pump();
    expect(filled(tester, 'Otwórz kopię').onPressed, isNotNull);

    await openBackup(tester);
    await expectShown(tester, find.text('2026-12-15 · najnowszy'));
    await expectShown(tester, find.text('2 dni, od 2026-12-14'));
    // The table, in either layout: three columns, or at the test font's width each label over "w kopii N · w
    // telefonie M".
    await expectShown(tester, find.text('Zdjęcia'));
    // The stacked layout keeps "w kopii N" together with non-breaking spaces; \s matches them.
    expect(find.textContaining(RegExp(r'w\skopii')), findsWidgets);
    expect(find.textContaining(RegExp(r'w\stelefonie')), findsWidgets);
    expect(find.textContaining('≠'), findsNothing);
    expect(
      find.textContaining('w telefonie są dane', skipOffstage: false),
      findsNothing,
    );
    // O10: the passphrase is gone with step 1.
    expect(find.byType(TextField), findsNothing);

    await reveal(tester, findButton('Odtwórz stan z 2026-12-15'));
    await tester.tap(findButton('Odtwórz stan z 2026-12-15'));
    await until(
      tester,
      () => find.textContaining('Odtworzono kopię z').evaluate().isNotEmpty,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(DataStateScreen), findsOneWidget);
    final String short = b.manifest.dataFingerprint.substring(0, 16);
    expect(
      find.textContaining('Odcisk danych w kopii: $short — ten sam co niżej.'),
      findsOneWidget,
    );
    // The fingerprint row of "Stan danych", once its reading (real I/O) ended.
    await until(
      tester,
      () => find.text(short, skipOffstage: false).evaluate().isNotEmpty,
    );
    expect(
      find.textContaining('Kopia działa dalej tym samym kluczem'),
      findsOneWidget,
    );
    // ui review U1: the backup section agrees with the notice — the last success is the backup restored from, not
    // "kopii jeszcze nie było" with a warning that points to a new key.
    // The backup section reads its settings from disk (real I/O) before it is built.
    for (
      int i = 0;
      i < 30 &&
          find
              .text('Stany bazy w kopii', skipOffstage: false)
              .evaluate()
              .isEmpty;
      i++
    ) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await settleIo(tester, rounds: 5);
    }
    await reveal(tester, find.text('Stany bazy w kopii'));
    expect(find.text('2 dni, od 2026-12-14'), findsOneWidget);
    expect(
      find.textContaining('jeszcze nie było', skipOffstage: false),
      findsNothing,
    );
    expect(
      find.textContaining('kopii jeszcze nie było', skipOffstage: false),
      findsNothing,
    );
    expect((await phoneState(tester)).fingerprint, b.manifest.dataFingerprint);

    // Back leads to the start screen. Not `tester.pageBack()`: it looks for the English tooltip "Back", and the app
    // speaks Polish since ISSUE-030.
    await tester.tap(find.byTooltip('Wstecz'));
    await tester.pumpAndSettle();
    expect(find.text('Friendsheet'), findsOneWidget);
  });

  testWidgets(
    'condition 5, a phone with data: the sheet, an older day, ≠, the warning; "Anuluj" changes nothing, "Zastąp dane" '
    'restores that day',
    (tester) async {
      phone(tester);
      await tester.runAsync(() => phoneWith(data_: true));
      final String before = (await phoneState(tester)).fingerprint;
      final TestBackup b = await twoDays(tester);
      await tester.pumpWidget(app());
      await toStep1(tester, b);
      await openBackup(tester);
      await expectShown(tester, find.textContaining('w telefonie są dane'));

      await reveal(tester, find.text('Stan z dnia'));
      await tester.tap(find.text('Stan z dnia'));
      await tester.pumpAndSettle();
      expect(find.text('2026-12-14'), findsOneWidget);
      expect(find.textContaining('spotkania '), findsNWidgets(2));
      await tester.tap(find.text('2026-12-14'));
      await tester.pumpAndSettle();
      await expectShown(tester, find.text('2026-12-14'));
      await reveal(tester, find.text('Spotkania'));
      expect(find.textContaining('≠'), findsWidgets);

      await reveal(tester, findButton('Odtwórz stan z 2026-12-14'));
      await tester.tap(findButton('Odtwórz stan z 2026-12-14'));
      await tester.pumpAndSettle();
      expect(find.text('Zastąpić dane w telefonie?'), findsOneWidget);
      expect(
        find.text(
          'Dane w telefonie zastąpi stan z 2026-12-14. Tego nie da się cofnąć.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Anuluj'));
      await tester.pumpAndSettle();
      await settleIo(tester);
      expect((await phoneState(tester)).fingerprint, before);

      await tester.tap(findButton('Odtwórz stan z 2026-12-14'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zastąp dane'));
      await until(
        tester,
        () => find
            .textContaining('Odtworzono stan z 2026-12-14 z kopii z')
            .evaluate()
            .isNotEmpty,
      );
      final String day1 = b.manifest.history
          .singleWhere((d) => d.day == '2026-12-14')
          .dataFingerprint;
      expect((await phoneState(tester)).fingerprint, day1);
    },
  );

  testWidgets(
    'condition 2: a wrong passphrase — the refusal says the phone\'s data is untouched, and it is',
    (tester) async {
      phone(tester);
      await tester.runAsync(() => phoneWith(data_: true));
      final String before = (await phoneState(tester)).fingerprint;
      final TestBackup b = await twoDays(tester);
      await tester.pumpWidget(app());
      await toStep1(tester, b, passphrase: 'złe hasło');
      await reveal(tester, findButton('Otwórz kopię'));
      await tester.tap(findButton('Otwórz kopię'));
      await until(
        tester,
        () => find
            .text('Złe hasło albo to nie jest plik klucza.')
            .evaluate()
            .isNotEmpty,
      );
      expect(find.text('Dane w telefonie są nietknięte.'), findsOneWidget);
      expect(find.text('W kopii', skipOffstage: false), findsNothing);
      await reveal(tester, findButton('Otwórz kopię'));
      expect(
        filled(tester, 'Otwórz kopię').onPressed,
        isNotNull,
        reason: 'one tap to try again',
      );
      expect((await phoneState(tester)).fingerprint, before);
    },
  );

  testWidgets(
    'ui review U2: a tap on the day already chosen closes the sheet with the same choice',
    (tester) async {
      phone(tester);
      await tester.runAsync(() => phoneWith(data_: true));
      final TestBackup b = await twoDays(tester);
      await tester.pumpWidget(app());
      await toStep1(tester, b);
      await openBackup(tester);
      await reveal(tester, find.text('Stan z dnia'));
      await tester.tap(find.text('Stan z dnia'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('2026-12-15 · najnowszy'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('2026-12-15 · najnowszy'), findsOneWidget);
    },
  );

  testWidgets(
    'ISSUE-030: " · najnowszy" in the helper colour, the day in the text colour — in the row (#15) and the sheet (#16)',
    (tester) async {
      phone(tester);
      await tester.runAsync(() => phoneWith(data_: true));
      final TestBackup b = await twoDays(tester);
      await tester.pumpWidget(app());
      await toStep1(tester, b);
      await openBackup(tester);
      final ColorScheme colors = Theme.of(
        tester.element(find.byType(ListView)),
      ).colorScheme;
      void check(Finder text) {
        final TextSpan span = tester.widget<Text>(text).textSpan! as TextSpan;
        expect(span.text, '2026-12-15');
        expect(
          span.style?.color,
          isNull,
          reason: 'the day keeps its row\'s colour',
        );
        final TextSpan note = span.children!.single as TextSpan;
        expect(note.text, ' · najnowszy');
        expect(note.style!.color, colors.onSurfaceVariant);
      }

      final Finder row = find.text('2026-12-15 · najnowszy');
      await reveal(tester, row);
      check(row);
      expect(tester.widget<Text>(row).style!.color, colors.onSurface);

      await reveal(tester, find.text('Stan z dnia'));
      await tester.tap(find.text('Stan z dnia'));
      await tester.pumpAndSettle();
      check(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('2026-12-15 · najnowszy'),
        ),
      );
      // An older day: no note.
      final Text older = tester.widget<Text>(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text('2026-12-14'),
        ),
      );
      expect((older.textSpan! as TextSpan).children, isEmpty);
    },
  );

  testWidgets(
    'ISSUE-030: sentence #2 — the file names hold a non-breaking hyphen, so they never split at large text',
    (tester) async {
      phone(tester);
      await tester.runAsync(() => phoneWith(data_: false));
      await tester.pumpWidget(app());
      await tester.tap(find.byTooltip('Więcej'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Odtwórz z kopii'));
      await tester.pumpAndSettle();
      expect(find.textContaining('(friendsheet‑kopia.age)'), findsOneWidget);
      expect(find.textContaining('(friendsheet‑klucz.age)'), findsOneWidget);
      expect(find.textContaining('(friendsheet-kopia.age)'), findsNothing);
      expect(find.textContaining('(friendsheet-klucz.age)'), findsNothing);
    },
  );

  testWidgets(
    'the opened backup gone before step 2: back to step 1, the files still chosen, the message there',
    (tester) async {
      phone(tester);
      await tester.runAsync(() => phoneWith(data_: false));
      final TestBackup b = await twoDays(tester);
      await tester.pumpWidget(app());
      await toStep1(tester, b);
      await openBackup(tester);
      // As if the app had been killed between the steps: its next start deletes the staging.
      await tester.runAsync(
        () => Directory('${data.path}/restore-staging').delete(recursive: true),
      );
      await reveal(tester, findButton('Odtwórz stan z 2026-12-15'));
      await tester.tap(findButton('Odtwórz stan z 2026-12-15'));
      await until(
        tester,
        () => find
            .text(
              'Otwarta kopia zniknęła z telefonu. Otwórz kopię jeszcze raz.',
              skipOffstage: false,
            )
            .evaluate()
            .isNotEmpty,
      );
      expect(find.text('W kopii', skipOffstage: false), findsNothing);
      expect(
        find.text('Dane w telefonie są nietknięte.', skipOffstage: false),
        findsOneWidget,
      );
      await reveal(tester, findButton('Wybierz plik kopii'));
      expect(
        find.textContaining('friendsheet-kopia.age ·', skipOffstage: false),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'the phone\'s data unreadable: "—" in the column, the warning says so, and the dialog always comes',
    (tester) async {
      phone(tester);
      await tester.runAsync(() => phoneWith(data_: false));
      final TestBackup b = await twoDays(tester);
      // The screen reads the phone through a file that is not a database, so reading it fails; the restore itself works
      // on the live one. (A closed drift database would not do: it reopens, empty, at the next query.)
      final File garbage = File('${tmp.path}/nie-baza.db')
        ..writeAsStringSync('to nie jest baza SQLite, tylko tekst' * 200);
      final FriendsheetDatabase broken = FriendsheetDatabase(
        NativeDatabase(garbage),
      );
      opened.add(broken);
      docs.picks.addAll([docs.add(b.backup), docs.add(b.key)]);
      await tester.pumpWidget(
        MaterialApp(
          home: RestoreScreen(
            restore: restoreFor(live),
            database: broken,
            location: location,
            onRestored: (_) async {},
          ),
        ),
      );
      await reveal(tester, findButton('Wybierz plik kopii'));
      await tester.tap(findButton('Wybierz plik kopii'));
      await until(
        tester,
        () => find
            .textContaining('friendsheet-kopia.age', skipOffstage: false)
            .evaluate()
            .isNotEmpty,
      );
      await reveal(tester, findButton('Wybierz plik klucza'));
      await tester.tap(findButton('Wybierz plik klucza'));
      await until(
        tester,
        () => find
            .textContaining('friendsheet-klucz.age', skipOffstage: false)
            .evaluate()
            .isNotEmpty,
      );
      await reveal(tester, find.byType(TextField));
      await tester.enterText(find.byType(TextField), restorePassphrase);
      await openBackup(tester);
      await reveal(
        tester,
        find.textContaining('nie udało się odczytać danych w telefonie'),
      );
      await reveal(tester, find.text('Spotkania'));
      expect(find.textContaining('—'), findsWidgets);
      expect(find.textContaining('≠'), findsNothing);
      await reveal(tester, findButton('Odtwórz stan z 2026-12-15'));
      await tester.tap(findButton('Odtwórz stan z 2026-12-15'));
      await tester.pumpAndSettle();
      expect(find.text('Zastąpić dane w telefonie?'), findsOneWidget);
      await tester.tap(find.text('Anuluj'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('O11: "back" does nothing while a step runs', (tester) async {
    phone(tester);
    await tester.runAsync(() => phoneWith(data_: false));
    final TestBackup b = await twoDays(tester);
    await tester.pumpWidget(app());
    await toStep1(tester, b);
    final Completer<void> gate = Completer<void>();
    docs.readGates[docs.files.keys.first] = gate;
    await reveal(tester, findButton('Otwórz kopię'));
    await tester.tap(findButton('Otwórz kopię'));
    await until(
      tester,
      () => find.text('Pobieram plik kopii…').evaluate().isNotEmpty,
    );
    final PopScope<Object?> scope = tester.widget(
      find.byWidgetPredicate((w) => w is PopScope).last,
    );
    expect(scope.canPop, isFalse);
    final IconButton back = tester.widget(
      find.ancestor(
        of: find.byType(BackButtonIcon),
        matching: find.byType(IconButton),
      ),
    );
    expect(back.onPressed, isNull);
    gate.complete();
    await until(tester, () => find.text('W kopii').evaluate().isNotEmpty);
  });

  // ISSUE-021 (vault 05_DESIGN/widget-urodzin.md): the home screen follows the restored journal, and a person touched
  // there does not end a step.
  testWidgets(
    'the birthdays\' widget: the restored people, then their changes; a '
    'touch during a step leaves it running',
    (tester) async {
      phone(tester);
      await tester.runAsync(() => phoneWith(data_: false));
      final FakeHomeWidget home = FakeHomeWidget();
      final BirthdayWidget birthdays = BirthdayWidget(
        file: birthdayWidgetFile(data),
        home: home,
      );
      int birthdaysWritten() => birthdays.file.existsSync()
          ? '"person"'.allMatches(birthdays.file.readAsStringSync()).length
          : -1;
      final TestBackup b = await twoDays(tester);
      await tester.pumpWidget(app(birthdays: birthdays));
      await until(tester, () => birthdaysWritten() == 0);
      await toStep1(tester, b);
      final Completer<void> gate = Completer<void>();
      docs.readGates[docs.files.keys.first] = gate;
      await reveal(tester, findButton('Otwórz kopię'));
      await tester.tap(findButton('Otwórz kopię'));
      await until(
        tester,
        () => find.text('Pobieram plik kopii…').evaluate().isNotEmpty,
      );
      final int someone = (await tester.runAsync(
        () => addPerson(live, firstName: 'Lipomir', lastName: 'Zmyślony'),
      ))!;
      home.touch(someone);
      await until(
        tester,
        () => find.byType(PersonScreen).evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      gate.complete();
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(PersonScreen), findsNothing);
      await until(
        tester,
        () => find.text('W\u00a0kopii').evaluate().isNotEmpty,
      );
      final Finder restoreIt = findButton('Odtwórz stan z', startsWith: true);
      for (int i = 0; i < 40 && restoreIt.evaluate().isEmpty; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -20000));
        await settleIo(tester, rounds: 5);
      }
      await reveal(tester, restoreIt);
      await tester.tap(restoreIt);
      await settleIo(tester);
      if (find.byType(AlertDialog).evaluate().isNotEmpty) {
        await tester.tap(find.text('Zastąp dane'));
      }
      await until(
        tester,
        () => find.textContaining('Odtworzono kopię z').evaluate().isNotEmpty,
      );
      await until(tester, () => birthdaysWritten() > 0);
      final int restored = birthdaysWritten();
      // The new connection is the one listened to now.
      await tester.runAsync(() async {
        final FriendsheetDatabase db = opened.last;
        final int id = await addPerson(
          db,
          firstName: 'Figlimir',
          lastName: 'Zmyślony',
        );
        await setBirthday(db, id, 6, 15);
      });
      await until(tester, () => birthdaysWritten() > restored);
      expect(birthdays.file.readAsStringSync(), contains('Figlimir Zmyślony'));
    },
  );

  testWidgets('one state in the backup: the row "Stan z dnia" opens nothing', (
    tester,
  ) async {
    phone(tester);
    await tester.runAsync(() => phoneWith(data_: false));
    final TestBackup b = await oneDay(tester);
    await tester.pumpWidget(app());
    await toStep1(tester, b);
    await openBackup(tester);
    await reveal(tester, find.text('Stan z dnia'));
    expect(find.byIcon(Icons.expand_more_rounded), findsNothing);
    await tester.tap(find.text('Stan z dnia'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets(
    'condition 3: a state of an older schema says the data will be moved (#19)',
    (tester) async {
      phone(tester);
      await tester.runAsync(() => phoneWith(data_: false));
      final TestBackup b = await oneDay(tester);
      await tester.pumpWidget(app(schemaVersion: _now + 1));
      await toStep1(tester, b);
      await openBackup(tester);
      await expectShown(
        tester,
        find.textContaining(
          'Ten stan ma starszą wersję bazy ($_now). Aplikacja przeniesie dane do wersji ${_now + 1}',
        ),
      );
    },
  );

  for (final Brightness brightness in Brightness.values) {
    testWidgets(
      'touch targets ≥ 48 dp, labels, contrast and tap actions in ${brightness.name} mode: step 1, step 2, the sheet',
      (tester) async {
        phone(tester);
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final SemanticsHandle semantics = tester.ensureSemantics();
        await tester.runAsync(() => phoneWith(data_: true));
        final TestBackup b = await twoDays(tester);
        await tester.pumpWidget(app());
        await toStep1(tester, b);
        await expectTouchAndContrast(tester);
        await openBackup(tester);
        await expectTouchAndContrast(tester);
        await reveal(tester, find.text('Stan z dnia'));
        await tester.tap(find.text('Stan z dnia'));
        await tester.pumpAndSettle();
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        semantics.dispose();
      },
    );
  }

  testWidgets('text at 200 %: step 2 and the sheet lay out without overflow', (
    tester,
  ) async {
    phone(tester);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.runAsync(() => phoneWith(data_: true));
    final TestBackup b = await twoDays(tester);
    await tester.pumpWidget(app());
    // From the restore screen on: the ⋮ menu is not this task's (on the emulator at 200 % it opens the screen).
    await toStep1(
      tester,
      b,
      onScreen: () => tester.platformDispatcher.textScaleFactorTestValue = 2.0,
    );
    await openBackup(tester);
    await reveal(tester, findButton('Odtwórz stan z 2026-12-15'));
    await reveal(tester, find.text('Stan z dnia'));
    await tester.tap(find.text('Stan z dnia'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  group('the notice on "Stan danych" (#1a)', () {
    RestoreResult result({
      String? day,
      int from = 1,
      RestoredBackup backup = RestoredBackup.kept,
    }) => RestoreResult(
      createdAt: DateTime(2026, 12, 15, 14, 2),
      day: day,
      dataFingerprint: '3f9c0b7e5a12d4c8${'0' * 48}',
      schemaFrom: from,
      schemaTo: 2,
      backup: backup,
    );

    test('the texts of the spec', () {
      final RestoreNotice newest = RestoreNotice.restored(result(from: 2));
      expect(newest.heading, 'Odtworzono kopię z 2026-12-15 14:02.');
      expect(
        '${newest.fingerprintBefore}${newest.fingerprint}${newest.fingerprintAfter}',
        'Odcisk danych w kopii: 3f9c0b7e5a12d4c8 — ten sam co niżej.',
      );
      expect(
        newest.backup,
        'Kopia działa jak dotąd: ten sam klucz, ten sam plik.',
      );

      final RestoreNotice older = RestoreNotice.restored(
        result(day: '2026-12-11', backup: RestoredBackup.notConfigured),
      );
      expect(
        older.heading,
        'Odtworzono stan z 2026-12-11 z kopii z 2026-12-15 14:02.',
      );
      expect(
        '${older.fingerprintBefore}${older.fingerprint}${older.fingerprintAfter}',
        'Dane przeniesione z wersji 1 do 2, więc odcisk niżej różni się od odcisku w kopii (3f9c0b7e5a12d4c8).',
      );
      expect(older.backup, startsWith('Kopia nie jest skonfigurowana'));

      expect(
        RestoreNotice.interrupted(
          'Odtworzenie nie powiodło się (FileSystemException).',
        ).heading,
        'Odtworzenie zostało przerwane: Odtworzenie nie powiodło się (FileSystemException). Aplikacja wczytała dane od '
        'nowa — sprawdź odcisk danych.',
      );
    });

    testWidgets(
      'after an interruption past the commit point: the warning colours and an icon, not the colour alone',
      (tester) async {
        phone(tester);
        await tester.runAsync(() => phoneWith(data_: true));
        await tester.pumpWidget(
          MaterialApp(
            home: DataStateScreen(
              database: live,
              location: location,
              documents: FakeCopyDocuments(),
              cacheDirectory: () async => tmp,
              backup: backupFor(live),
              notice: RestoreNotice.interrupted('Zastępowanie przerwane.'),
            ),
          ),
        );
        await settleIo(tester);
        expect(
          find.textContaining('Odtworzenie zostało przerwane:'),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.error_rounded), findsOneWidget);
        final Container panel = tester.widget(
          find
              .ancestor(
                of: find.textContaining('Odtworzenie zostało przerwane:'),
                matching: find.byType(Container),
              )
              .first,
        );
        expect(
          (panel.decoration! as BoxDecoration).color,
          Theme.of(
            tester.element(find.byType(Scaffold)),
          ).colorScheme.errorContainer,
        );
      },
    );
  });
}
