import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/backup_setup_screen.dart';
import 'package:friendsheet/backup/backup_archive.dart';
import 'package:friendsheet/backup/backup_settings.dart';
import 'package:friendsheet/data/database.dart';

import '../support/backup_fakes.dart';
import '../support/database_helpers.dart';
import '../support/screen_helpers.dart';

// ISSUE-006: "Konfiguracja kopii" (vault 05_DESIGN/konfiguracja-kopii.md, K1–K5) — states E to I, where it returns,
// and touch and contrast. A made-up passphrase; the real scrypt runs, so a setup takes seconds.
const String _texts2 =
    'Kopia to jeden zaszyfrowany plik w Twoim Dysku Google. Każda kopia go nadpisuje, a w środku są też stany bazy z '
    'ostatnich 30 dni. Szyfruje go telefon, więc Dysk dostaje tylko zaszyfrowany plik.';
const String _texts3 =
    'Do otwarcia kopii potrzebne są trzy rzeczy: plik kopii, plik klucza i hasło. Bez hasła albo pliku klucza kopii '
    'nie otworzysz — hasła nie da się odzyskać. Hasło zapisz poza telefonem i poza Dyskiem.';
const String _texts4 =
    'System dwa razy zapyta, gdzie zapisać plik: najpierw plik klucza, potem plik kopii. Wybierz Dysk Google, ten '
    'sam folder.';
const String _passphrase = 'testowe haslo wymyslone';

void main() {
  late FriendsheetDatabase db;
  late Directory dir;
  late FakeBackupDocuments drive;
  bool? popped;

  setUp(() async {
    db = memoryDatabase();
    dir = await Directory.systemTemp.createTemp('friendsheet_setup_');
    drive = FakeBackupDocuments(Directory('${dir.path}/drive'));
    popped = null;
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  /// A host page that opens the screen and remembers what it returned.
  Widget host({bool replaces = false, ThemeMode mode = ThemeMode.light}) =>
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        darkTheme: ThemeData(brightness: Brightness.dark),
        themeMode: mode,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  popped = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => BackupSetupScreen(
                        backup: backupServiceIn(dir, db, drive),
                        replacesExisting: replaces,
                      ),
                    ),
                  );
                },
                child: const Text('otwórz'),
              ),
            ),
          ),
        ),
      );

  Future<void> open(
    WidgetTester tester, {
    bool replaces = false,
    ThemeMode mode = ThemeMode.light,
  }) async {
    phone(tester);
    await tester.pumpWidget(host(replaces: replaces, mode: mode));
    await tester.tap(find.text('otwórz'));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  Future<void> type(WidgetTester tester, String first, String second) async {
    await tester.enterText(field('Hasło'), first);
    await tester.enterText(field('Powtórz hasło'), second);
    await tester.pump();
  }

  Future<void> create(WidgetTester tester) async {
    await reveal(tester, find.text('Utwórz klucz i pierwszą kopię'));
    await tester.tap(find.text('Utwórz klucz i pierwszą kopię'));
    await tester.pump();
  }

  testWidgets(
    'E — the three sentences, two hidden fields, one filled button, no warning',
    (tester) async {
      await open(tester);
      expect(find.text('Konfiguracja kopii'), findsOneWidget);
      expect(find.text(_texts2), findsOneWidget);
      expect(find.text(_texts3), findsOneWidget);
      expect(find.text(_texts4), findsOneWidget);
      for (final String label in ['Hasło', 'Powtórz hasło']) {
        final TextField f = tester.widget(field(label));
        expect(f.obscureText, isTrue, reason: label);
        expect(f.enableSuggestions, isFalse, reason: label);
        expect(f.autocorrect, isFalse, reason: label);
        expect(f.keyboardType, TextInputType.visiblePassword, reason: label);
      }
      expect(
        tester.widget<TextField>(field('Hasło')).textInputAction,
        TextInputAction.next,
      );
      expect(
        tester.widget<TextField>(field('Powtórz hasło')).textInputAction,
        TextInputAction.done,
      );
      expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
      expect(
        find.widgetWithText(FilledButton, 'Utwórz klucz i pierwszą kopię'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'I — set up again: the warning about the new key and the old backup (K4)',
    (tester) async {
      await open(tester, replaces: true);
      expect(
        find.text(
          'Uwaga: nowa konfiguracja tworzy nowy klucz. Poprzedni plik klucza nie otworzy nowych kopii. Poprzednia '
          'kopia zostaje w Dysku i otwiera ją tylko poprzedni klucz.',
          findRichText: true,
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'F — each message under the field it concerns (K5); the steps do not start; typing clears it',
    (tester) async {
      await open(tester);
      await create(tester);
      expect(find.text('Wpisz hasło.'), findsOneWidget);
      expect(
        tester.widget<TextField>(field('Hasło')).decoration!.errorText,
        'Wpisz hasło.',
      );
      expect(drive.suggestedNames, isEmpty);

      await type(tester, 'pierwsze haslo', 'drugie haslo');
      await create(tester);
      expect(find.text('Wpisz hasło.'), findsNothing);
      expect(
        tester.widget<TextField>(field('Powtórz hasło')).decoration!.errorText,
        'Hasła się różnią.',
      );
      await tester.enterText(field('Powtórz hasło'), 'drugie hasl');
      await tester.pump();
      expect(find.text('Hasła się różnią.'), findsNothing);
      expect(drive.suggestedNames, isEmpty);
    },
  );

  testWidgets(
    'G — the steps in order; fields and button off; "back" does nothing while they run',
    (tester) async {
      await open(tester);
      drive.windowGate = Completer<void>();
      await type(tester, _passphrase, _passphrase);
      await create(tester);
      expect(
        find.text('Zabezpieczam klucz hasłem — to potrwa do minuty…'),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(field('Hasło')).enabled, isFalse);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(
                FilledButton,
                'Utwórz klucz i pierwszą kopię',
              ),
            )
            .onPressed,
        isNull,
      );
      await until(
        tester,
        () => find
            .text(
              'Wybierz miejsce na plik klucza: Dysk Google, folder na kopię.',
            )
            .evaluate()
            .isNotEmpty,
      );
      // "Back" while the steps run: the screen stays.
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(BackupSetupScreen), findsOneWidget);
      final IconButton back = tester.widget(
        find.ancestor(
          of: find.byType(BackButtonIcon),
          matching: find.byType(IconButton),
        ),
      );
      expect(back.onPressed, isNull);
      drive.windowGate!.complete();
      await until(tester, () => popped != null);
      expect(popped, isTrue);
      expect(drive.suggestedNames, [backupKeyFileName, backupFileName]);
    },
  );

  testWidgets(
    'H — a closed window: "Przerwano…", the fields keep their text, the button works again',
    (tester) async {
      drive = FakeBackupDocuments(
        Directory('${dir.path}/drive'),
        answers: [null],
      );
      await open(tester);
      await type(tester, _passphrase, _passphrase);
      await create(tester);
      await until(
        tester,
        () => find
            .text('Przerwano — konfiguracja kopii nie powstała.')
            .evaluate()
            .isNotEmpty,
      );
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(
        tester.widget<TextField>(field('Hasło')).controller!.text,
        _passphrase,
      );
      expect(
        tester.widget<TextField>(field('Powtórz hasło')).controller!.text,
        _passphrase,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(
                FilledButton,
                'Utwórz klucz i pierwszą kopię',
              ),
            )
            .onPressed,
        isNotNull,
      );
      expect(File('${dir.path}/data/backup.json').existsSync(), isFalse);
      expect(popped, isNull);
    },
  );

  testWidgets(
    'an Error, not only an Exception, ends in the message with its type — never a silent stop (ui review)',
    (tester) async {
      drive.createError = StateError('testowy błąd okna');
      await open(tester);
      await type(tester, _passphrase, _passphrase);
      await create(tester);
      await until(
        tester,
        () => find
            .text('Konfiguracja nie powiodła się (StateError).')
            .evaluate()
            .isNotEmpty,
      );
      expect(find.textContaining('testowy błąd okna'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(
                FilledButton,
                'Utwórz klucz i pierwszą kopię',
              ),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'the key file cannot be written: the reason on this screen, nothing configured',
    (tester) async {
      drive.writeError = PlatformException(code: 'write_failed');
      await open(tester);
      await type(tester, _passphrase, _passphrase);
      await create(tester);
      await until(
        tester,
        () => find
            .text('Nie udało się zapisać pliku w Dysku (write_failed).')
            .evaluate()
            .isNotEmpty,
      );
      expect(popped, isNull);
      expect(File('${dir.path}/data/backup.json').existsSync(), isFalse);
    },
  );

  testWidgets(
    'the first backup fails after both files are saved: configured, so the screen returns; the attempt is recorded for "Stan danych"',
    (tester) async {
      drive.writeErrorFor[backupFileName] = PlatformException(
        code: 'not_found',
      );
      await open(tester);
      await type(tester, _passphrase, _passphrase);
      await create(tester);
      await until(tester, () => popped != null);
      expect(popped, isTrue);
      final BackupSettings? read = await tester.runAsync<BackupSettings?>(
        () => BackupSettingsStore(File('${dir.path}/data/backup.json')).read(),
      );
      expect(read!.lastSuccessAt, isNull);
      expect(read.lastAttemptFailed, isTrue);
      expect(
        read.lastFailure,
        'Pliku kopii nie ma już w Dysku. Skonfiguruj kopię od nowa.',
      );
    },
  );

  testWidgets(
    'success: the screen returns true and the backup is configured with its first success',
    (tester) async {
      await open(tester);
      await type(tester, _passphrase, _passphrase);
      await create(tester);
      await until(tester, () => popped != null);
      expect(popped, isTrue);
      final BackupSettings? read = await tester.runAsync<BackupSettings?>(
        () => BackupSettingsStore(File('${dir.path}/data/backup.json')).read(),
      );
      final BackupSettings s = read!;
      expect(s.lastSuccessAt, isNotNull);
      expect(s.lastAttemptFailed, isFalse);
    },
  );

  for (final ThemeMode mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'touch targets, labels, contrast in E, F and I (${mode.name})',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await open(tester, replaces: true, mode: mode);
        await expectTouchAndContrast(tester);
        await create(tester); // F: the error under the field
        await expectTouchAndContrast(tester);
        semantics.dispose();
      },
    );
  }

  testWidgets('at 200 % text: no overflow, the button still reachable', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: host(replaces: true),
      ),
    );
    await tester.tap(find.text('otwórz'));
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Utwórz klucz i pierwszą kopię'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
