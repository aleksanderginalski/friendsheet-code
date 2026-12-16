import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/backup_setup_screen.dart';
import 'package:friendsheet/app/data_state_screen.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/backup/age/age.dart';
import 'package:friendsheet/backup/backup_archive.dart';
import 'package:friendsheet/backup/backup_settings.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';

import '../support/backup_fakes.dart';
import '../support/database_helpers.dart';
import '../support/fake_documents.dart';
import '../support/screen_helpers.dart';

// ISSUE-006: the backup section of "Stan danych" (vault 05_DESIGN/stan-danych.md #7–#8d, D11–D16) — every state of
// the spec, its actions, and touch and contrast. Made-up data.
void main() {
  late FriendsheetDatabase db;
  late Directory dir;
  late FakeBackupDocuments drive;
  late FakeDataLock lock;
  late X25519Identity identity;

  final DateTime now = DateTime.utc(2026, 12, 15, 12);
  final String uri = FakeBackupDocuments.uriOf(backupFileName);

  setUp(() async {
    db = memoryDatabase();
    dir = await Directory.systemTemp.createTemp('friendsheet_section_');
    drive = FakeBackupDocuments(Directory('${dir.path}/drive'));
    lock = FakeDataLock();
    identity = X25519Identity.generate();
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  File settingsFile() => File('${dir.path}/data/backup.json');

  Future<void> state(WidgetTester tester, BackupSettings s) =>
      tester.runAsync(() => BackupSettingsStore(settingsFile()).write(s));

  BackupSettings configured({
    DateTime? lastSuccessAt,
    bool inBackground = false,
    int? days,
    String? oldest,
    DateTime? lastFailureAt,
    String? lastFailure,
  }) => BackupSettings(
    recipient: identity.recipient.encode(),
    documentUri: uri,
    lastSuccessAt: lastSuccessAt,
    lastSuccessInBackground: inBackground,
    lastSuccessDays: days,
    lastSuccessOldestDay: oldest,
    lastFailureAt: lastFailureAt,
    lastFailure: lastFailure,
  );

  String local(DateTime t) {
    final DateTime l = t.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }

  Widget app({ThemeMode mode = ThemeMode.light}) => MaterialApp(
    theme: ThemeData(brightness: Brightness.light),
    darkTheme: ThemeData(brightness: Brightness.dark),
    themeMode: mode,
    home: DataStateScreen(
      database: db,
      location: DataLocation.inDirectory(dir),
      documents: FakeCopyDocuments(),
      cacheDirectory: () async => dir,
      backup: backupServiceIn(dir, db, drive, lock: lock, clock: () => now),
      now: () => now,
    ),
  );

  Future<void> open(
    WidgetTester tester, {
    ThemeMode mode = ThemeMode.light,
  }) async {
    phone(tester);
    await tester.pumpWidget(app(mode: mode));
    await until(tester, () => find.text('Wersja bazy').evaluate().isNotEmpty);
    await reveal(tester, find.text('Kopia zapasowa'));
    await until(
      tester,
      () => find.text('Ostatnia udana kopia').evaluate().isNotEmpty,
    );
    await reveal(tester, find.text('Kopia z pierwszej wersji'));
  }

  /// The texts of the warning container (#8), or null without one.
  String? warning(WidgetTester tester) {
    final Finder box = find.ancestor(
      of: find.byIcon(Icons.warning_rounded),
      matching: find.byType(Container),
    );
    if (box.evaluate().isEmpty) return null;
    return [
      for (final Text t in tester.widgetList<Text>(
        find.descendant(of: box.first, matching: find.byType(Text)),
      ))
        t.textSpan?.toPlainText() ?? t.data!,
    ].join('\n');
  }

  ButtonStyleButton button(WidgetTester tester, String label) =>
      tester.widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );

  testWidgets(
    'A — not configured: the warning, "Skonfiguruj kopię", nothing else',
    (tester) async {
      await open(tester);
      final List<String> texts = textsOnScreen();
      expect(texts, contains('jeszcze nie było'));
      expect(
        warning(tester),
        'Uwaga: kopii jeszcze nie było. Dane w aplikacji nie mają kopii poza telefonem.',
      );
      expect(
        tester.widget<LipButton>(findButton('Skonfiguruj kopię')).filled,
        isFalse,
      );
      expect(findButton('Zrób kopię teraz'), findsNothing);
      expect(find.text('Skonfiguruj kopię od nowa'), findsNothing);
      expect(find.text('Stany bazy w kopii'), findsNothing);
      expect(find.textContaining('Kopia jest zapisana w Dysku'), findsNothing);
      // One filled action on the screen: "Wczytaj kopię".
      expect(
        find.byWidgetPredicate((w) => w is LipButton && w.filled),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'B — fresh, made in the background: "(w tle)", "dziś", the day states, the two sentences, no warning',
    (tester) async {
      final DateTime at = now.subtract(const Duration(hours: 2));
      await state(
        tester,
        configured(
          lastSuccessAt: at,
          inBackground: true,
          days: 12,
          oldest: '2026-12-03',
        ),
      );
      await open(tester);
      final List<String> texts = textsOnScreen();
      expect(texts, contains('${local(at)} (w tle)'));
      expect(texts, contains('dziś'));
      // ISSUE-030 (#7): "dziś" belongs to the value — under the date, at its right edge, not under the label.
      final Finder date = find.text(
        texts.firstWhere((t) => t.endsWith('tle)')),
      );
      final Finder today = find.text('dziś');
      expect(tester.widget<Text>(today).textAlign, TextAlign.end);
      expect(
        tester.getTopLeft(today).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(date).dy),
      );
      expect(
        tester.getTopRight(today).dx,
        moreOrLessEquals(tester.getTopRight(date).dx, epsilon: 1),
      );
      expect(texts, contains('Stany bazy w kopii'));
      expect(texts, contains('12 dni, od 2026-12-03'));
      expect(
        texts,
        contains(
          'Kopia jest zapisana w Dysku na telefonie. Do chmury wysyła ją aplikacja Dysk — Friendsheet nie widzi, kiedy.',
        ),
      );
      expect(
        texts,
        contains(
          'Kopia w tle: ok. 10 minut po ostatniej zmianie, przy dłuższej pracy co godzinę; dokładny termin wyznacza Android.',
        ),
      );
      expect(warning(tester), isNull);
      expect(
        tester.widget<LipButton>(findButton('Zrób kopię teraz')).filled,
        isFalse,
      );
      expect(button(tester, 'Skonfiguruj kopię od nowa'), isA<TextButton>());
      expect(findButton('Skonfiguruj kopię'), findsNothing);
    },
  );

  test('#7a: "1 dzień", otherwise "N dni"', () {
    expect(backupDaysLabel(1, '2026-12-15'), '1 dzień, od 2026-12-15');
    expect(backupDaysLabel(2, '2026-12-14'), '2 dni, od 2026-12-14');
    expect(backupDaysLabel(30, '2026-11-16'), '30 dni, od 2026-11-16');
  });

  group('#8 — the warning sentences (D13)', () {
    test('a failed attempt after a fresh success: sentence (1) only', () {
      final List<String> s = backupWarningSentences(
        configured(
          lastSuccessAt: now.subtract(const Duration(days: 1)),
          lastFailureAt: now.subtract(const Duration(hours: 1)),
          lastFailure:
              'Aplikacja nie ma już dostępu do pliku kopii. Skonfiguruj kopię od nowa.',
        ),
        now,
      );
      expect(s, [
        'ostatnia próba kopii (${local(now.subtract(const Duration(hours: 1)))}) nie powiodła się: '
            'Aplikacja nie ma już dostępu do pliku kopii. Skonfiguruj kopię od nowa.',
      ]);
    });

    test('a failure older than the last success: nothing', () {
      expect(
        backupWarningSentences(
          configured(
            lastSuccessAt: now.subtract(const Duration(hours: 1)),
            lastFailureAt: now.subtract(const Duration(days: 1)),
            lastFailure: 'Kopia nie powiodła się (TestowyBlad).',
          ),
          now,
        ),
        isEmpty,
      );
    });

    test('configured, the first backup failed: (1) then (2)', () {
      final List<String> s = backupWarningSentences(
        configured(
          lastFailureAt: now,
          lastFailure: 'Brak miejsca w telefonie na przygotowanie kopii.',
        ),
        now,
      );
      expect(s, hasLength(2));
      expect(s[0], startsWith('ostatnia próba kopii ('));
      expect(
        s[1],
        'kopii jeszcze nie było. Dane w aplikacji nie mają kopii poza telefonem.',
      );
    });
  });

  testWidgets(
    'D — a failed attempt and an 8-day-old backup: one container, the attempt first, the age under it',
    (tester) async {
      final DateTime success = now.subtract(const Duration(days: 8, hours: 1));
      final DateTime failure = now.subtract(const Duration(hours: 1));
      await state(
        tester,
        configured(
          lastSuccessAt: success,
          inBackground: true,
          days: 9,
          oldest: '2026-11-27',
          lastFailureAt: failure,
          lastFailure:
              'Aplikacja nie ma już dostępu do pliku kopii. Skonfiguruj kopię od nowa.',
        ),
      );
      await open(tester);
      expect(find.byIcon(Icons.warning_rounded), findsOneWidget);
      expect(
        warning(tester),
        'Uwaga: ostatnia próba kopii (${local(failure)}) nie powiodła się: Aplikacja nie ma już dostępu do pliku kopii. '
        'Skonfiguruj kopię od nowa.\n'
        'Ostatnia kopia ma 8 dni. Zmiany z tego czasu nie mają kopii poza telefonem.',
      );
      expect(textsOnScreen(), contains('${local(success)} (w tle)'));
      expect(find.text('dziś'), findsNothing);
      expect(findButton('Zrób kopię teraz'), findsOneWidget);
    },
  );

  testWidgets(
    'backup.json that cannot be read: the message in the error colour, and only "Skonfiguruj kopię od nowa"',
    (tester) async {
      await tester.runAsync(() async {
        await settingsFile().parent.create(recursive: true);
        await settingsFile().writeAsString('{to nie jest JSON');
      });
      phone(tester);
      await tester.pumpWidget(app());
      await until(
        tester,
        () => find.text('Kopia zapasowa').evaluate().isNotEmpty,
      );
      await reveal(tester, find.text('Kopia zapasowa'));
      await until(
        tester,
        () => find
            .textContaining('Nie udało się odczytać stanu kopii')
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.text('Nie udało się odczytać stanu kopii (FormatException).'),
        findsOneWidget,
      );
      final Text message = tester.widget(
        find.textContaining('Nie udało się odczytać stanu kopii'),
      );
      expect(
        message.style!.color,
        Theme.of(tester.element(find.text('Kopia zapasowa'))).colorScheme.error,
      );
      expect(findButton('Zrób kopię teraz'), findsNothing);
      expect(findButton('Skonfiguruj kopię'), findsNothing);
      expect(button(tester, 'Skonfiguruj kopię od nowa').onPressed, isNotNull);
      expect(find.text('Ostatnia udana kopia'), findsNothing);
    },
  );

  testWidgets(
    'C — "Zrób kopię teraz": progress in its place, "od nowa" and "Wczytaj kopię" off; then the new date',
    (tester) async {
      drive.fileFor(uri).createSync(recursive: true);
      drive.kept.add(uri);
      await state(
        tester,
        configured(
          lastSuccessAt: now.subtract(const Duration(days: 2)),
          days: 1,
          oldest: '2026-12-13',
        ),
      );
      await open(tester);
      drive.writeGate = Completer<void>();
      await tester.tap(findButton('Zrób kopię teraz'));
      await until(
        tester,
        () => find.text('Robię kopię…').evaluate().isNotEmpty,
      );
      expect(findButton('Zrób kopię teraz'), findsNothing);
      expect(button(tester, 'Skonfiguruj kopię od nowa').onPressed, isNull);
      await reveal(tester, findButton('Wczytaj kopię'));
      expect(
        tester.widget<LipButton>(findButton('Wczytaj kopię')).onPressed,
        isNull,
      );
      drive.writeGate!.complete();
      await until(tester, () => find.text('dziś').evaluate().isNotEmpty);
      await reveal(tester, find.text('Kopia zapasowa'));
      expect(textsOnScreen(), contains(local(now)));
      expect(textsOnScreen(), contains('1 dzień, od 2026-12-15'));
      expect(find.text('Robię kopię…'), findsNothing);
    },
  );

  testWidgets(
    '#8d — the data lock held elsewhere: the busy message under the button, in the error colour',
    (tester) async {
      await state(
        tester,
        configured(
          lastSuccessAt: now.subtract(const Duration(hours: 1)),
          days: 1,
          oldest: '2026-12-15',
        ),
      );
      await open(tester);
      await lock.tryAcquire(); // a background backup runs
      await tester.tap(findButton('Zrób kopię teraz'));
      await until(
        tester,
        () => find
            .text('Trwa kopia w tle — spróbuj za chwilę.')
            .evaluate()
            .isNotEmpty,
      );
      final Text notice = tester.widget(
        find.text('Trwa kopia w tle — spróbuj za chwilę.'),
      );
      expect(
        notice.style!.color,
        Theme.of(tester.element(find.text('Kopia zapasowa'))).colorScheme.error,
      );
      expect(warning(tester), isNull, reason: '"busy" is not a failed backup');
      // The section reads backup.json again after the tap; let that read end before the folder goes.
      await settleIo(tester);
    },
  );

  for (final (String label, bool replaces) in [
    ('Skonfiguruj kopię', false),
    ('Skonfiguruj kopię od nowa', true),
  ]) {
    testWidgets(
      '"$label" opens "Konfiguracja kopii" (replacesExisting: $replaces)',
      (tester) async {
        if (replaces) {
          await state(
            tester,
            configured(lastSuccessAt: now, days: 1, oldest: '2026-12-15'),
          );
        }
        await open(tester);
        // "Skonfiguruj kopię" is a lip button (capitals on screen), "… od nowa" a text button.
        await tester.tap(replaces ? find.text(label) : findButton(label));
        await tester.pumpAndSettle();
        final BackupSetupScreen screen = tester.widget(
          find.byType(BackupSetupScreen),
        );
        expect(screen.replacesExisting, replaces);
        expect(find.text('Konfiguracja kopii'), findsOneWidget);
      },
    );
  }

  for (final ThemeMode mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'touch targets, labels, contrast and button actions in A, B and D (${mode.name})',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await open(tester, mode: mode); // A
        await expectTouchAndContrast(tester);
        await state(
          tester,
          configured(
            lastSuccessAt: now.subtract(const Duration(days: 8)),
            inBackground: true,
            days: 9,
            oldest: '2026-11-27',
            lastFailureAt: now,
            lastFailure: 'Brak miejsca w telefonie na przygotowanie kopii.',
          ),
        );
        await tester.pumpWidget(const SizedBox());
        await open(tester, mode: mode); // D
        await reveal(tester, findButton('Zrób kopię teraz'));
        await expectTouchAndContrast(tester);
        semantics.dispose();
      },
    );
  }
}
