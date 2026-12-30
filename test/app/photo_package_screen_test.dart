import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/data_state_screen.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/photo_package_screen.dart';
import 'package:friendsheet/app/photo_section.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/app/warning_box.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/packages/package_from_document.dart';

import '../support/backup_fakes.dart';
import '../support/database_helpers.dart';
import '../support/fake_documents.dart';
import '../support/meeting_fixtures.dart';
import '../support/package_fixtures.dart';
import '../support/screen_helpers.dart';

// ISSUE-018: "Wczytaj paczkę zdjęć" on "Stan danych" and the screen "Paczka zdjęć" (vault
// 05_DESIGN/paczka-z-komputera.md #K1–#K7) — nothing is written before "Dodaj…", "Cofnij" takes it all back.
void main() {
  late FriendsheetDatabase db;
  late Directory dir;
  late DataLocation location;
  late FakeCopyDocuments documents;
  late FakeDataLock lock;
  // Finished readings of the photo files.
  int digested = 0;
  const String nb = '\u{00A0}';
  const String first = 'TestoweSpotkanie1', second = 'TestoweSpotkanie2';

  setUpAll(loadNunito);
  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
    dir = await Directory.systemTemp.createTemp('friendsheet_paczka_ekran_');
    location = DataLocation.inDirectory(
      await Directory('${dir.path}/dane').create(),
    );
    documents = FakeCopyDocuments();
    lock = FakeDataLock();
    mediaDigester = (dir, files) async {
      try {
        return await digestMediaFiles(dir, files);
      } finally {
        digested++;
      }
    };
  });
  tearDown(() async {
    mediaDigester = digestMediaFiles;
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    ThemeData? theme,
    double scale = 1,
    Size size = const Size(1080, 2400),
  }) async {
    phone(tester, size: size);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? FriendsheetTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: DataStateScreen(
          database: db,
          location: location,
          documents: documents,
          cacheDirectory: () async => dir,
          backup: backupServiceIn(
            dir,
            db,
            FakeBackupDocuments(Directory('${dir.path}/dysk')),
            lock: lock,
          ),
        ),
      ),
    );
    await until(
      tester,
      () => find.text('Wersja bazy', skipOffstage: false).evaluate().isNotEmpty,
    );
  }

  Future<void> load(WidgetTester tester, List<(int, String)> photos) async {
    documents.bytes = await tester.runAsync(
      () async => (await packageOf(dir, photos)).readAsBytes(),
    );
    await reveal(tester, findButton('Wczytaj paczkę zdjęć'));
    await tester.tap(findButton('Wczytaj paczkę zdjęć'));
    await until(
      tester,
      () => find.byType(PhotoPackageScreen).evaluate().isNotEmpty,
    );
    await settleIo(tester);
    await tester.pumpAndSettle();
  }

  Future<int> count(WidgetTester tester, String table) async =>
      (await tester.runAsync(() => rows(db, 'SELECT * FROM $table')))!.length;

  Future<void> tapAdd(WidgetTester tester, String label) async {
    final int before = digested;
    await tester.tap(findButton(label));
    await until(
      tester,
      () => find.textContaining('Dodano ').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPackageScreen), findsNothing);
    // "Stan danych" reads the new photo files again; the test's clock would stop it with one of them open.
    await until(tester, () => digested > before);
  }

  testWidgets(
    '#K3–#K6: the summary says how many, where and what is left out; nothing is written yet',
    (tester) async {
      await open(tester);
      await load(tester, [
        (1, first),
        (2, first),
        (3, second),
        (4, 'NieMaTakiego'),
      ]);
      expect(find.text('3${nb}zdjęcia do${nb}2${nb}spotkań'), findsOneWidget);
      expect(
        find.text(
          '1${nb}zdjęcie bez spotkania w${nb}dzienniku — zostanie pominięte.',
        ),
        findsOneWidget,
      );
      expect(find.byType(PhotoThumbnail), findsNWidgets(3));
      expect(findButton('Dodaj 3${nb}zdjęcia'), findsOneWidget);
      expect(await count(tester, 'media'), 0);
    },
  );

  testWidgets('going back writes nothing and leaves no unpacked photos', (
    tester,
  ) async {
    await open(tester);
    await load(tester, [(1, first)]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await settleIo(tester);
    expect(await count(tester, 'media'), 0);
    expect(packageStagingDir(location).existsSync(), isFalse);
    expect(findButton('Cofnij dodanie zdjęć'), findsNothing);
  });

  testWidgets(
    '#K6, #K7: "Dodaj" writes all of it, the number and "Cofnij" stand on "Stan danych"; "Cofnij" takes it back',
    (tester) async {
      await open(tester);
      await load(tester, [(1, first), (2, second)]);
      await tapAdd(tester, 'Dodaj 2${nb}zdjęcia');
      expect(await count(tester, 'meeting_media'), 2);
      expect(find.text('Dodano 2${nb}zdjęcia.'), findsOneWidget);
      expect(lock.held, isFalse);
      // A hundred photos at once: no bar that goes after four seconds.
      await tester.pump(const Duration(minutes: 5));
      final int before = digested;
      await reveal(tester, findButton('Cofnij dodanie zdjęć'));
      await tester.tap(findButton('Cofnij dodanie zdjęć'));
      await until(tester, () => digested > before);
      await tester.pumpAndSettle();
      expect(await count(tester, 'meeting_media'), 0);
      expect(await count(tester, 'media'), 0);
      expect(find.textContaining('Cofnięto.'), findsOneWidget);
      expect(findButton('Cofnij dodanie zdjęć'), findsNothing);
      expect(findButton('Wczytaj paczkę zdjęć'), findsOneWidget);
    },
  );

  testWidgets(
    'adding fails half-way: nothing added, the sentence, and "Dodaj" works again',
    (tester) async {
      await open(tester);
      await load(tester, [(1, first), (2, second)]);
      await tester.runAsync(
        () => db.customStatement(
          'CREATE TRIGGER zepsute BEFORE INSERT ON meeting_media WHEN NEW.meeting_id = (SELECT id FROM meetings '
          "WHERE legacy_id = '$first') BEGIN SELECT RAISE(ABORT, 'wymyslony blad'); END",
        ),
      );
      await tester.tap(findButton('Dodaj 2${nb}zdjęcia'));
      await until(
        tester,
        () => find.textContaining('Nie udało się dodać').evaluate().isNotEmpty,
      );
      expect(await count(tester, 'media'), 0);
      expect(await count(tester, 'meeting_media'), 0);
      expect(lock.held, isFalse);
      await tester.runAsync(() => db.customStatement('DROP TRIGGER zepsute'));
      await tapAdd(tester, 'Dodaj 2${nb}zdjęcia');
      expect(await count(tester, 'meeting_media'), 2);
      final List<Map<String, Object?>> kept = (await tester.runAsync(
        () => rows(db, 'SELECT relative_path FROM media'),
      ))!;
      for (final Map<String, Object?> r in kept) {
        expect(
          File('${location.mediaDir.path}/${r['relative_path']}').existsSync(),
          isTrue,
        );
      }
    },
  );

  testWidgets('the same package again: everything is there, only "Wróć"', (
    tester,
  ) async {
    await open(tester);
    await load(tester, [(1, first)]);
    await tapAdd(tester, 'Dodaj 1${nb}zdjęcie');
    await load(tester, [(1, first)]);
    expect(
      find.text('Wszystkie zdjęcia z${nb}tej paczki są już w${nb}dzienniku.'),
      findsOneWidget,
    );
    expect(findButton('Wróć'), findsOneWidget);
    await tester.tap(findButton('Wróć'));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoPackageScreen), findsNothing);
    // What the first loading added can still be taken back.
    expect(findButton('Cofnij dodanie zdjęć'), findsOneWidget);
    // Partly there, partly without a meeting: nothing says "all of them".
    await load(tester, [(1, first), (2, 'NieMaTakiego')]);
    expect(find.text('Nie ma nowych zdjęć do${nb}dodania.'), findsOneWidget);
    expect(
      find.text('1${nb}zdjęcie już jest w${nb}dzienniku.'),
      findsOneWidget,
    );
    expect(
      find.text(
        '1${nb}zdjęcie pominięte: jego spotkania nie ma w${nb}dzienniku.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    '#K4: the warning stands only while the app remembers an import',
    (tester) async {
      await open(tester);
      await load(tester, [(1, first)]);
      expect(find.byType(WarningBox), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => FileImportMemory(location).remember('wymyslony'),
      );
      await load(tester, [(1, first)]);
      expect(find.byType(WarningBox), findsOneWidget);
      expect(
        find.textContaining('zrób to najpierw', findRichText: true),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a wrong file, a closed window, no space: a sentence or silence, and nothing written',
    (tester) async {
      await open(tester);
      await reveal(tester, findButton('Wczytaj paczkę zdjęć'));
      await tester.tap(findButton('Wczytaj paczkę zdjęć'));
      await settleIo(tester);
      expect(find.textContaining('paczka'), findsNothing);
      documents.content = 'to nie paczka';
      Future<void> again(String sentence) async {
        await reveal(tester, findButton('Wczytaj paczkę zdjęć'));
        await tester.tap(findButton('Wczytaj paczkę zdjęć'));
        await until(
          tester,
          () => find.textContaining(sentence).evaluate().isNotEmpty,
        );
      }

      await again('To nie jest paczka zdjęć');
      documents.free = 10;
      await again('brakuje miejsca');
      documents.free = 1 << 34;
      documents.readError = 'no_access';
      await again('System nie dał dostępu');
      expect(await count(tester, 'media'), 0);
    },
  );

  testWidgets(
    '200 % on 360 dp: the sentence about a wrong file is scrolled to, whole',
    (tester) async {
      await open(tester, scale: 2, size: const Size(945, 2100));
      documents.content = 'to nie paczka';
      await reveal(tester, findButton('Wczytaj paczkę zdjęć'));
      await tester.tap(findButton('Wczytaj paczkę zdjęć'));
      final Finder sentence = find.textContaining('To nie jest paczka zdjęć');
      await until(
        tester,
        () => find
            .textContaining('To nie jest paczka zdjęć', skipOffstage: false)
            .evaluate()
            .isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(sentence).bottom, lessThanOrEqualTo(800));
      expect(tester.getRect(sentence).top, greaterThan(56));
    },
  );

  testWidgets(
    'a backup running: nothing added, the sentence, and the button works again after it',
    (tester) async {
      await open(tester);
      await load(tester, [(1, first)]);
      lock.held = true;
      await tester.tap(findButton('Dodaj 1${nb}zdjęcie'));
      await until(
        tester,
        () => find.textContaining('Trwa kopia w tle').evaluate().isNotEmpty,
      );
      expect(await count(tester, 'media'), 0);
      lock.held = false;
      await tapAdd(tester, 'Dodaj 1${nb}zdjęcie');
      expect(await count(tester, 'media'), 1);
    },
  );

  testWidgets('a meeting deleted before "Dodaj" is left out; the rest goes in', (
    tester,
  ) async {
    await open(tester);
    await load(tester, [(1, first), (2, second)]);
    await tester.runAsync(() async {
      for (final String t in [
        'notes',
        'meeting_persons',
        'meeting_activities',
      ]) {
        await db.customUpdate(
          'DELETE FROM $t WHERE meeting_id = (SELECT id FROM meetings WHERE legacy_id = ?)',
          variables: [Variable.withString(second)],
        );
      }
      await db.customUpdate(
        'DELETE FROM meetings WHERE legacy_id = ?',
        variables: [Variable.withString(second)],
      );
    });
    await tapAdd(tester, 'Dodaj 2${nb}zdjęcia');
    expect(await count(tester, 'meeting_media'), 1);
    expect(find.text('Dodano 1${nb}zdjęcie.'), findsOneWidget);
  });

  for (final (String mode, ThemeData theme) in [
    ('jasny', FriendsheetTheme.light),
    ('ciemny', FriendsheetTheme.dark),
  ]) {
    testWidgets(
      '$mode: touch targets, labels, contrast; 200 % on 360 dp without overflow',
      (tester) async {
        final SemanticsHandle handle = tester.ensureSemantics();
        await open(tester, theme: theme);
        await tester.runAsync(
          () => FileImportMemory(location).remember('wymyslony'),
        );
        await load(tester, [(1, first), (2, second), (3, 'NieMaTakiego')]);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      },
    );

    testWidgets(
      '$mode, 200 % on 360 dp: nothing overflows, the button stays in reach',
      (tester) async {
        await open(tester, theme: theme, scale: 2, size: const Size(945, 2100));
        await load(tester, [
          for (int i = 1; i < 9; i++) (i, first),
          (9, second),
        ]);
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.byType(LipButton)).bottom,
          lessThanOrEqualTo(800),
        );
        await tapAdd(tester, 'Dodaj 9${nb}zdjęć');
        final RenderParagraph said = tester.renderObject(
          find.text('Dodano 9${nb}zdjęć.'),
        );
        expect(said.didExceedMaxLines, isFalse);
        expect(
          tester.getRect(findButton('Cofnij dodanie zdjęć')).bottom,
          lessThanOrEqualTo(800),
        );
      },
    );
  }
}
