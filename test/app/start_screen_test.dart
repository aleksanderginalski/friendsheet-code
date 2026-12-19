import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/polish.dart';
import 'package:friendsheet/app/start_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/app/topic_question.dart';
import 'package:friendsheet/backup/backup_service.dart';
import 'package:friendsheet/backup/backup_settings.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/topics/topic_writer.dart';

import '../support/backup_fakes.dart';
import '../support/database_helpers.dart';
import '../support/screen_helpers.dart';
import '../support/topic_fixtures.dart';

// ISSUE-009, the start screen (vault 05_DESIGN/ekran-startowy.md): the count of meetings in Polish (condition 5 — one
// more after a save), the backup warning also here (condition 8, D16 = yes: the same sentences as "Stan danych" #8), the
// reminder to keep writing in the first version until the switch (condition 7, D4 = refusal), "Nowe spotkanie".

final DateTime now = DateTime.utc(2026, 12, 16, 20);

void main() {
  late FriendsheetDatabase db;
  late Directory dir;
  late BackupService backup;
  setUp(() async {
    db = memoryDatabase();
    dir = await Directory.systemTemp.createTemp('friendsheet_start009_');
    backup = backupServiceIn(
      dir,
      db,
      FakeBackupDocuments(Directory('${dir.path}/drive')),
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> meetings(int n) async {
    for (int i = 0; i < n; i++) {
      await db
          .into(db.meetings)
          .insert(
            MeetingsCompanion.insert(
              name: 'Wymyślone spotkanie $i',
              day: '2026-12-01',
              weight: 3,
              createdAt: now,
              updatedAt: now,
            ),
          );
    }
  }

  Future<void> settings(BackupSettings? s) async {
    if (s != null) {
      await BackupSettingsStore(File('${dir.path}/data/backup.json')).write(s);
    }
  }

  Widget app({ThemeData? theme, WidgetBuilder? newMeeting}) => MaterialApp(
    theme: theme ?? FriendsheetTheme.light,
    home: StartScreen(
      database: db,
      backup: backup,
      clock: () => now,
      dataStateScreen: (_) => const Scaffold(body: Text('Stan danych — ekran')),
      personsScreen: (_) => const Scaffold(body: Text('Osoby — ekran')),
      statsScreen: (_) => const Scaffold(body: Text('Statystyki — ekran')),
      newMeetingScreen:
          newMeeting ??
          (_) => const Scaffold(body: Text('Nowe spotkanie — ekran')),
    ),
  );

  Future<void> open(
    WidgetTester tester, {
    ThemeData? theme,
    WidgetBuilder? newMeeting,
  }) async {
    phone(tester);
    await tester.pumpWidget(app(theme: theme, newMeeting: newMeeting));
    // The first read (the count and the backup settings) is real I/O: wait for its line, not for a number of frames.
    await until(
      tester,
      () => textsOnScreen().any(
        (t) => t.contains('dzienniku') || t.contains('nie ma spotkań'),
      ),
    );
    await settleIo(tester);
  }

  const BackupSettings fresh = BackupSettings(
    recipient: 'age1test',
    documentUri: 'content://fake/kopia',
  );

  group('the count of meetings, in Polish', () {
    for (final (int n, String shown) in [
      (0, 'Jeszcze nie ma spotkań.'),
      (1, '1 spotkanie w dzienniku'),
      (3, '3 spotkania w dzienniku'),
      (12, '12 spotkań w dzienniku'),
      (22, '22 spotkania w dzienniku'),
    ]) {
      testWidgets('$n → "$shown"', (tester) async {
        await tester.runAsync(() async {
          await meetings(n);
          await settings(fresh.copyWithSuccess(now));
        });
        await open(tester);
        expect(find.text(shown), findsOneWidget);
      });
    }

    test('Polish forms and the thousands', () {
      expect(
        [
          for (final n in [1, 2, 4, 5, 11, 12, 14, 21, 22, 25, 102, 112])
            plural(n, 'a', 'b', 'c'),
        ],
        ['a', 'b', 'b', 'c', 'c', 'c', 'c', 'c', 'b', 'c', 'b', 'c'],
      );
      expect(groupedNumber(1029), '1029');
      expect(groupedNumber(9999), '9999');
      expect(groupedNumber(10000), '10 000');
      expect(groupedNumber(1234567), '1 234 567');
    });
  });

  group('condition 8 (D16 = yes): the backup warning on the start screen', () {
    for (final (String situation, BackupSettings? s, String? sentence) in [
      (
        'not set up',
        null,
        'kopii jeszcze nie było. Dane w aplikacji nie mają kopii poza telefonem.',
      ),
      (
        'older than 7 days',
        BackupSettings(
          recipient: 'age1test',
          documentUri: 'content://fake/kopia',
          lastSuccessAt: now.subtract(const Duration(days: 10)),
        ),
        'ostatnia kopia ma 10 dni. Zmiany z tego czasu nie mają kopii poza telefonem.',
      ),
      (
        'the last attempt failed',
        BackupSettings(
          recipient: 'age1test',
          documentUri: 'content://fake/kopia',
          lastSuccessAt: now.subtract(const Duration(days: 1)),
          lastFailureAt: now.subtract(const Duration(hours: 2)),
          lastFailure: 'brak dostępu do pliku kopii',
        ),
        'nie powiodła się: brak dostępu do pliku kopii',
      ),
      (
        'fresh',
        BackupSettings(
          recipient: 'age1test',
          documentUri: 'content://fake/kopia',
          lastSuccessAt: now.subtract(const Duration(hours: 3)),
        ),
        null,
      ),
    ]) {
      testWidgets(situation, (tester) async {
        await tester.runAsync(() => settings(s));
        await open(tester);
        // The sentences hold hard spaces (ISSUE-030); compared as plain words.
        final String shown = textsOnScreen()
            .join('\n')
            .replaceAll('\u00a0', ' ');
        if (sentence == null) {
          expect(shown, isNot(contains('Uwaga')));
          expect(find.widgetWithText(TextButton, 'Stan danych'), findsNothing);
        } else {
          expect(shown, contains(sentence));
          await tester.tap(find.widgetWithText(TextButton, 'Stan danych'));
          await tester.pumpAndSettle();
          expect(find.text('Stan danych — ekran'), findsOneWidget);
        }
      });
    }
  });

  testWidgets(
    'condition 7 (D4 = refusal; ISSUE-010 D4 = a; ISSUE-012 D5 = "wszystko"): the reminder to keep writing and correcting everything in the first version',
    (tester) async {
      await open(tester);
      expect(
        textsOnScreen(),
        contains(
          'Do przejścia wpisuj i\u00a0poprawiaj wszystko w\u00a0starej aplikacji. Zmiana zrobiona tutaj zatrzyma następne '
          'wczytanie kopii.',
        ),
      );
    },
  );

  testWidgets(
    'ISSUE-012 D2 = E-b: "Osoby" in the bar next to ⋮ opens the list of people',
    (tester) async {
      await open(tester);
      expect(find.widgetWithText(TextButton, 'Osoby'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Osoby')).dx,
        lessThan(tester.getTopLeft(find.byTooltip('Więcej')).dx),
      );
      await tester.tap(find.text('Osoby'));
      await tester.pumpAndSettle();
      expect(find.text('Osoby — ekran'), findsOneWidget);
    },
  );

  testWidgets(
    'ISSUE-016 D1 = E-a: "Statystyki" in the bar left of "Osoby" opens the statistics',
    (tester) async {
      await open(tester);
      expect(find.widgetWithText(TextButton, 'Statystyki'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Statystyki')).dx,
        lessThan(tester.getTopLeft(find.text('Osoby')).dx),
      );
      await tester.tap(find.text('Statystyki'));
      await tester.pumpAndSettle();
      expect(find.text('Statystyki — ekran'), findsOneWidget);
    },
  );

  testWidgets(
    'ISSUE-016 (ui review): at 200 % the words in the bar grow with the screen — not the 134 % of a title — and drop '
    'their icons when both do not fit; at 100 % they keep them',
    (tester) async {
      Future<void> pump(double scale) async {
        phone(tester);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData.fromView(
              tester.view,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: app(),
          ),
        );
        await settleIo(tester);
      }

      await pump(1);
      expect(find.byIcon(Icons.bar_chart_rounded), findsOneWidget);
      expect(find.byIcon(Icons.group_rounded), findsOneWidget);

      await pump(2);
      expect(tester.takeException(), isNull);
      for (final String word in ['Statystyki', 'Osoby']) {
        final RenderParagraph text = tester.renderObject(find.text(word));
        expect(text.textScaler.scale(10), 20, reason: word);
      }
      // The test font draws every letter 1 em wide: the two words alone are wider than the bar, so no icons.
      expect(find.byIcon(Icons.bar_chart_rounded), findsNothing);
      expect(find.byIcon(Icons.group_rounded), findsNothing);
      await tester.tap(find.text('Statystyki'));
      await tester.pumpAndSettle();
      expect(find.text('Statystyki — ekran'), findsOneWidget);
    },
  );

  testWidgets(
    'condition 5: back from "Nowe spotkanie" after a save, the count is one more (setState once returned a Future)',
    (tester) async {
      await tester.runAsync(() => meetings(2));
      await open(
        tester,
        // The screen saved meanwhile (the meeting is written below, outside the tap) and returns true.
        newMeeting: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('zapisz próbne'),
          ),
        ),
      );
      expect(find.text('2 spotkania w dzienniku'), findsOneWidget);
      await tester.tap(findButton('Nowe spotkanie'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => meetings(1));
      await tester.tap(find.text('zapisz próbne'));
      await until(
        tester,
        () => find.text('3 spotkania w dzienniku').evaluate().isNotEmpty,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final (String mode, ThemeData theme) in [
    ('light', FriendsheetTheme.light),
    ('dark', FriendsheetTheme.dark),
  ]) {
    testWidgets(
      'touch targets ≥ 48 dp, labels, contrast and tap actions in $mode mode, with the warning',
      (tester) async {
        await tester.runAsync(() => meetings(3));
        await open(tester, theme: theme);
        expect(find.textContaining('kopii jeszcze nie było'), findsOneWidget);
        await expectTouchAndContrast(tester);
      },
    );
  }

  testWidgets(
    'ISSUE-015: back from the question after a meeting — "Odhaczono 2 tematy." with "Cofnij"; "Cofnij" opens them again',
    (tester) async {
      final ArchivedTopics archived = (await tester.runAsync(() async {
        await db
            .into(db.persons)
            .insert(
              PersonsCompanion.insert(
                firstName: 'Testyna',
                createdAt: DateTime.utc(2020),
              ),
            );
        final List<int> ids = [
          await addTestTopic(
            db,
            1,
            'Wymyślony pierwszy',
            created: DateTime.utc(2025),
          ),
          await addTestTopic(
            db,
            1,
            'Wymyślony drugi',
            created: DateTime.utc(2025),
          ),
        ];
        return archiveTopics(db, ids, now: now);
      }))!;
      await open(
        tester,
        newMeeting: (context) => Scaffold(
          body: TextButton(
            onPressed: () =>
                Navigator.of(context).pop(TopicsDiscussed(archived, 2)),
            child: const Text('gotowe'),
          ),
        ),
      );
      await tester.tap(findButton('Nowe spotkanie'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('gotowe'));
      await settleIo(tester);
      await tester.pumpAndSettle();
      expect(find.text('Odhaczono 2\u00a0tematy.'), findsOneWidget);
      await tester.tap(find.text('Cofnij'));
      await settleIo(tester);
      await tester.pumpAndSettle();
      expect(find.text('Tematy wróciły do otwartych.'), findsOneWidget);
      expect(
        await tester.runAsync(
          () => rows(db, 'SELECT id FROM topics WHERE archived_at IS NOT NULL'),
        ),
        isEmpty,
      );
    },
  );

  testWidgets('text at 200 %: nothing overflows', (tester) async {
    phone(tester);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: app(),
      ),
    );
    await settleIo(tester);
    expect(tester.takeException(), isNull);
  });
}

extension on BackupSettings {
  BackupSettings copyWithSuccess(DateTime at) => BackupSettings(
    recipient: recipient,
    documentUri: documentUri,
    lastSuccessAt: at,
  );
}
