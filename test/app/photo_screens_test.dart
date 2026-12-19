import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/meeting_screen.dart';
import 'package:friendsheet/app/new_meeting_screen.dart';
import 'package:friendsheet/app/person_screen.dart';
import 'package:friendsheet/app/photo_section.dart';
import 'package:friendsheet/app/photo_viewer_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/meetings/meeting_details.dart';
import 'package:friendsheet/meetings/suggestions.dart';
import 'package:friendsheet/photos/photo_list.dart';
import 'package:friendsheet/photos/photo_preparer.dart';
import 'package:friendsheet/photos/photo_store.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/photo_fakes.dart';
import '../support/screen_helpers.dart';

// ISSUE-017 conditions 1, 3, 4, 5, 12 on the screens (vault 05_DESIGN/zdjecia.md #Z1–#Z7, #V1–#V6; spotkanie.md #P17,
// #P7; osoba.md #R20 Z-b; nowe-spotkanie.md #11a, #13): adding with a fake system window and preparer, the viewer,
// deleting with "Cofnij", the errors, the person's photos, the photo row of "Nowe spotkanie". Made-up people and photos.

const String nb = '\u00a0';

void main() {
  late FriendsheetDatabase db;
  late Directory dir;
  late Directory media;
  late FakePicker picker;
  late FakePreparer preparer;
  late PhotoServices services;

  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
    dir = Directory.systemTemp.createTempSync('fs-photo-screens-');
    media = Directory('${dir.path}/media');
    picker = FakePicker(Directory('${dir.path}/galeria')..createSync());
    preparer = FakePreparer();
    services = PhotoServices(
      store: PhotoStore(
        database: db,
        mediaDir: media,
        stagingDir: Directory('${dir.path}/photos-incoming'),
        preparer: preparer,
      ),
      picker: picker,
    );
  });
  tearDown(() async {
    await db.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows: an image still being read keeps its file open; the temporary folder goes with the system's cleanup.
    }
  });

  Future<void> seed(WidgetTester tester, PhotoOwner owner, int n) async {
    await tester.runAsync(() async {
      for (int i = 0; i < n; i++) {
        await services.store.add(
          owner,
          File('${dir.path}/seed.jpg')..writeAsBytesSync([i]),
        );
      }
    });
  }

  Widget meeting(int id) => MeetingScreen(
    database: db,
    meetingId: id,
    clock: () => fixtureNow,
    editScreen: (MeetingDetails d) => const SizedBox(),
    photos: services,
  );

  Future<void> open(
    WidgetTester tester,
    Widget Function() screen, {
    ThemeData? theme,
    required String ready,
  }) async {
    phone(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? FriendsheetTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(
                context,
              ).push<Object?>(MaterialPageRoute(builder: (_) => screen())),
              child: const Text('otwórz'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('otwórz'));
    await until(tester, () => textsOnScreen().contains(ready));
    await tester.pumpAndSettle();
  }

  Finder thumb(String label) => find.bySemanticsLabel(label);

  group('the meeting\'s screen (#P17, M1)', () {
    testWidgets(
      'empty: the heading and "Dodaj zdjęcia" under the notes; two photos added: thumbnails, the bar, the picks discarded',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await open(tester, () => meeting(M.planszowki), ready: 'Notatki');
        await reveal(tester, find.text('Dodaj zdjęcia'));
        expect(
          tester.getTopLeft(find.text('Zdjęcia')).dy,
          greaterThan(tester.getTopLeft(find.text('Dopisz notatkę')).dy),
          reason: 'M1: under the notes',
        );
        picker.next = 2;
        await tester.tap(find.text('Dodaj zdjęcia'));
        await until(
          tester,
          () => textsOnScreen().contains('Dodano 2${nb}zdjęcia.'),
        );
        await tester.pumpAndSettle();
        expect(thumb('Zdjęcie 1 z${nb}2'), findsOneWidget);
        expect(thumb('Zdjęcie 2 z${nb}2'), findsOneWidget);
        expect(picker.discarded, hasLength(2));
        expect(
          await tester.runAsync(() => readMeetingPhotos(db, M.planszowki)),
          hasLength(2),
        );
        await expectTouchAndContrast(tester);
        semantics.dispose();
      },
    );

    testWidgets(
      'while photos are prepared: stand-ins, the line, "Dodaj zdjęcia" off',
      (tester) async {
        final Completer<void> gate = Completer<void>();
        preparer.gate = gate.future;
        await open(tester, () => meeting(M.planszowki), ready: 'Notatki');
        await reveal(tester, find.text('Dodaj zdjęcia'));
        picker.next = 2;
        await tester.tap(find.text('Dodaj zdjęcia'));
        await until(
          tester,
          () => textsOnScreen().contains('Dodaję zdjęcia: 1 z${nb}2…'),
        );
        final TextButton add = tester.widget<TextButton>(
          find.ancestor(
            of: find.text('Dodaj zdjęcia'),
            matching: find.byWidgetPredicate((w) => w is TextButton),
          ),
        );
        expect(add.onPressed, isNull);
        expect(find.byType(CircularProgressIndicator), findsNWidgets(3));
        gate.complete();
        await until(
          tester,
          () => textsOnScreen().contains('Dodano 2${nb}zdjęcia.'),
        );
        await tester.pumpAndSettle();
      },
    );

    for (final (PhotoFailure failure, String sentence) in [
      (
        PhotoFailure.unreadable,
        'Nie dodano 2${nb}zdjęć — nie da się ich otworzyć.',
      ),
      (
        PhotoFailure.noSpace,
        'Nie dodano zdjęć — w${nb}telefonie brakuje miejsca.',
      ),
      (PhotoFailure.failed, 'Nie dodano 2${nb}zdjęć. Spróbuj jeszcze raz.'),
    ]) {
      testWidgets('#Z6 — ${failure.name}: "$sentence", nothing added', (
        tester,
      ) async {
        preparer.failWith = failure;
        await open(tester, () => meeting(M.planszowki), ready: 'Notatki');
        await reveal(tester, find.text('Dodaj zdjęcia'));
        picker.next = 2;
        await tester.tap(find.text('Dodaj zdjęcia'));
        await until(tester, () => textsOnScreen().contains(sentence));
        expect(
          await tester.runAsync(() => readMeetingPhotos(db, M.planszowki)),
          isEmpty,
        );
        expect(picker.discarded, hasLength(2));
      });
    }

    testWidgets(
      'the viewer: always dark, "1 z 2" and the meeting, the buttons; ⋮ → the window → the bar → "Cofnij" puts it back in place',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await seed(tester, const MeetingPhotos(M.planszowki), 2);
        final List<int> ids = (await tester.runAsync(
          () => readMeetingPhotos(db, M.planszowki),
        ))!.map((p) => p.mediaId).toList();
        await open(tester, () => meeting(M.planszowki), ready: 'Notatki');
        await reveal(tester, thumb('Zdjęcie 1 z${nb}2'));
        await tester.tap(thumb('Zdjęcie 1 z${nb}2'));
        await tester.pumpAndSettle();
        expect(find.text('1 z${nb}2'), findsOneWidget);
        expect(find.text('Planszówki u Testyny · 2009-06-12'), findsOneWidget);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold).last).backgroundColor,
          FriendsheetPalette.dark.background,
          reason: 'F-b: dark in the light mode too',
        );
        expect(
          thumb('Zdjęcie 1 z${nb}2 ze spotkania „Planszówki u Testyny”'),
          findsOneWidget,
        );
        TextButton button(String text) => tester.widget<TextButton>(
          find.ancestor(
            of: find.text(text),
            matching: find.byWidgetPredicate((w) => w is TextButton),
          ),
        );
        expect(button('‹ Poprzednie').onPressed, isNull);
        await expectTouchAndContrast(tester);
        await tester.tap(find.text('Następne ›'));
        await tester.pumpAndSettle();
        expect(find.text('2 z${nb}2'), findsOneWidget);
        expect(button('Następne ›').onPressed, isNull);

        await tester.tap(find.byTooltip('Więcej'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Usuń zdjęcie'));
        await tester.pumpAndSettle();
        expect(
          Theme.of(tester.element(find.byType(AlertDialog))).brightness,
          Brightness.dark,
          reason:
              '#V5 over the dark viewer, also in the light mode (ui review)',
        );
        expect(
          find.text(
            'Zdjęcie zniknie ze spotkania „Planszówki u Testyny”. Oryginał w${nb}galerii telefonu zostaje.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Usuń'));
        await until(
          tester,
          () => textsOnScreen().contains('Usunięto zdjęcie.'),
        );
        await tester.pumpAndSettle();
        expect(
          (await tester.runAsync(
            () => readMeetingPhotos(db, M.planszowki),
          ))!.map((p) => p.mediaId),
          [ids[0]],
        );
        await tester.tap(find.text('Cofnij'));
        // The bar "Przywrócono zdjęcie." waits for this one to slide away (fake time): wait for the photo instead.
        await until(
          tester,
          () => thumb('Zdjęcie 2 z\u00a02').evaluate().isNotEmpty,
        );
        await settleIo(tester);
        expect(
          (await tester.runAsync(
            () => readMeetingPhotos(db, M.planszowki),
          ))!.map((p) => p.mediaId),
          ids,
        );
        semantics.dispose();
      },
    );

    testWidgets(
      '#Z7: a photo whose file is gone says so and opens to "Nie da się pokazać tego zdjęcia."',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await seed(tester, const MeetingPhotos(M.planszowki), 1);
        final PhotoItem photo = (await tester.runAsync(
          () => readMeetingPhotos(db, M.planszowki),
        ))!.single;
        File('${media.path}/${photo.relativePath}').deleteSync();
        await open(tester, () => meeting(M.planszowki), ready: 'Notatki');
        final Finder missing = thumb(
          'Zdjęcie 1 z${nb}1, nie da się go pokazać',
        );
        await reveal(tester, missing);
        await tester.tap(missing);
        await tester.pumpAndSettle();
        expect(find.text('Nie da się pokazać tego zdjęcia.'), findsOneWidget);
        semantics.dispose();
      },
    );

    testWidgets(
      'dark mode: the section in the dark roles, touch and contrast',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await seed(tester, const MeetingPhotos(M.planszowki), 2);
        await open(
          tester,
          () => meeting(M.planszowki),
          theme: FriendsheetTheme.dark,
          ready: 'Notatki',
        );
        await reveal(tester, find.text('Dodaj zdjęcia'));
        await expectTouchAndContrast(tester);
        semantics.dispose();
      },
    );
  });

  group('#P7: the window names the photos', () {
    test('notes and photos, photos only, one photo, none', () {
      expect(
        meetingDeletionSentence(
          name: 'Planszówki u Testyny',
          day: '2009-06-12',
          notes: 2,
          photos: 3,
        ),
        '„Planszówki u Testyny” (2009-06-12) zniknie razem z${nb}2${nb}notatkami i${nb}3${nb}zdjęciami. '
        'Osoby i${nb}aktywności zostają w${nb}dzienniku, a${nb}oryginały zdjęć — w${nb}galerii telefonu.',
      );
      expect(
        meetingDeletionSentence(
          name: 'Kawa',
          day: '2026-12-14',
          notes: 0,
          photos: 3,
        ),
        '„Kawa” (2026-12-14) zniknie razem z${nb}3${nb}zdjęciami. '
        'Osoby i${nb}aktywności zostają w${nb}dzienniku, a${nb}oryginały zdjęć — w${nb}galerii telefonu.',
      );
      expect(
        meetingDeletionSentence(
          name: 'Kawa',
          day: '2026-12-14',
          notes: 0,
          photos: 1,
        ),
        '„Kawa” (2026-12-14) zniknie ze zdjęciem. '
        'Osoby i${nb}aktywności zostają w${nb}dzienniku, a${nb}oryginał zdjęcia — w${nb}galerii telefonu.',
      );
      expect(
        meetingDeletionSentence(
          name: 'Kawa',
          day: '2026-12-14',
          notes: 1,
          photos: 0,
        ),
        '„Kawa” (2026-12-14) zniknie razem z${nb}notatką. Osoby i${nb}aktywności zostają w${nb}dzienniku.',
      );
    });

    testWidgets('on the screen: the count read before the window', (
      tester,
    ) async {
      await seed(tester, const MeetingPhotos(M.obiad), 2);
      await open(tester, () => meeting(M.obiad), ready: 'Notatki');
      await tester.tap(find.byTooltip('Więcej'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usuń spotkanie'));
      await until(
        tester,
        () => textsOnScreen().any((t) => t.contains('2${nb}zdjęciami')),
      );
    });
  });

  test('#Z5 and #Z6 sentences', () {
    expect(addedMessage(1), 'Dodano zdjęcie.');
    expect(addedMessage(3), 'Dodano 3${nb}zdjęcia.');
    expect(addedMessage(5), 'Dodano 5${nb}zdjęć.');
    expect(addProblem({}), isNull);
    expect(
      addProblem({PhotoFailure.unreadable: 1}),
      'Nie dodano 1${nb}zdjęcia — nie da się go otworzyć.',
    );
    expect(
      addProblem({PhotoFailure.unreadable: 1, PhotoFailure.failed: 1}),
      'Nie dodano 1${nb}zdjęcia — nie da się go otworzyć. Nie dodano zdjęcia. Spróbuj jeszcze raz.',
    );
    expect(
      addProblem({PhotoFailure.noSpace: 1, PhotoFailure.failed: 3}),
      'Nie dodano zdjęć — w${nb}telefonie brakuje miejsca.',
    );
  });

  group('the person\'s screen (#R20, Z-b)', () {
    testWidgets(
      'own photos with "Dodaj zdjęcia", "Ze spotkań · N" under them; a meeting\'s photo: no ⋮, "Pokaż spotkanie" opens it',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await seed(tester, const MeetingPhotos(M.planszowki), 2);
        await seed(tester, const PersonPhotos(P.testyna), 1);
        await open(
          tester,
          () => PersonScreen(
            database: db,
            personId: P.testyna,
            clock: () => fixtureNow,
            photos: services,
            meetingScreen: meeting,
          ),
          ready: 'Urodziny',
        );
        await reveal(tester, find.text('Ze spotkań · 2'));
        expect(
          tester.getTopLeft(find.text('Zdjęcia')).dy,
          lessThan(tester.getTopLeft(find.text('Ze spotkań · 2')).dy),
        );
        expect(thumb('Zdjęcie 1 z${nb}1'), findsOneWidget);
        final Finder fromMeeting = thumb(
          'Zdjęcie 1 z${nb}2 ze spotkania „Planszówki u Testyny”',
        );
        expect(fromMeeting, findsOneWidget);
        await expectTouchAndContrast(tester);
        await tester.tap(fromMeeting);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Więcej'), findsNothing);
        await tester.tap(find.text('Pokaż spotkanie'));
        await until(tester, () => textsOnScreen().contains('Co robiliście?'));
        semantics.dispose();
      },
    );

    testWidgets(
      'a person without photos: the heading and "Dodaj zdjęcia", no "Ze spotkań"',
      (tester) async {
        await open(
          tester,
          () => PersonScreen(
            database: db,
            personId: P.zartomir,
            clock: () => fixtureNow,
            photos: services,
          ),
          ready: 'Urodziny',
        );
        expect(find.text('Dodaj zdjęcia'), findsOneWidget);
        expect(find.textContaining('Ze spotkań'), findsNothing);
      },
    );

    testWidgets(
      'own photo deleted from the viewer: the person\'s window sentence',
      (tester) async {
        await seed(tester, const PersonPhotos(P.zartomir), 1);
        await open(
          tester,
          () => PersonScreen(
            database: db,
            personId: P.zartomir,
            clock: () => fixtureNow,
            photos: services,
          ),
          ready: 'Urodziny',
        );
        await tester.tap(find.byWidgetPredicate((w) => w is PhotoThumbnail));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Więcej'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Usuń zdjęcie'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Zdjęcie zniknie z${nb}ekranu osoby'),
          findsOneWidget,
        );
      },
    );
  });

  group('"Nowe spotkanie" (#11a, N-a)', () {
    Widget newMeeting() => NewMeetingScreen(
      database: db,
      clock: () => fixtureNow,
      suggestions: () => readSuggestions(db, today: fixtureToday),
      photos: services,
    );

    Finder saveButton() => find.byWidgetPredicate(
      (w) => w is LipButton && w.label == 'Zapisz spotkanie',
    );

    testWidgets(
      'the row under the note; picked photos as 72 dp thumbnails, a tap takes one off; save waits while preparing',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await open(tester, newMeeting, ready: 'Kto dziś był?');
        await reveal(tester, find.text('Dodaj zdjęcia'));
        final Completer<void> gate = Completer<void>();
        preparer.gate = gate.future;
        picker.next = 2;
        await tester.tap(find.text('Dodaj zdjęcia'));
        await until(
          tester,
          () => textsOnScreen().contains('Przygotowuję zdjęcia: 1 z${nb}2…'),
        );
        expect(
          find.bySemanticsLabel(RegExp('Przygotowuję zdjęcia')),
          findsWidgets,
        );
        expect(tester.widget<LipButton>(saveButton()).onPressed, isNull);
        gate.complete();
        await until(
          tester,
          () =>
              find.bySemanticsLabel('Zdjęcie 2 z${nb}2').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();
        expect(
          tester.getSize(
            find.byWidgetPredicate((w) => w is PhotoThumbnail).first,
          ),
          const Size(72, 72),
        );
        await tester.tap(find.bySemanticsLabel('Zdjęcie 1 z${nb}2'));
        await settleIo(tester);
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Zdjęcie 1 z${nb}1'), findsOneWidget);
        expect(
          Directory('${dir.path}/photos-incoming').listSync(),
          hasLength(1),
          reason: 'the taken-off photo\'s prepared copy is deleted',
        );
        semantics.dispose();
      },
    );

    testWidgets(
      'a meeting saved with 2 photos: the photos in its transaction, "· 2 zdjęcia" in "Zapisane!"',
      (tester) async {
        await open(tester, newMeeting, ready: 'Kto dziś był?');
        await tester.enterText(
          find.widgetWithText(TextField, 'Wpisz imię albo ksywkę'),
          'przyk',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Przykładek Zmyślony').first);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Wpisz aktywność'),
          'spacer',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Spacer').first);
        await tester.pumpAndSettle();
        // The third field is the name (it may already hold a proposal, so not found by its hint).
        await tester.enterText(
          find.byType(TextField).at(2),
          'Wymyślony spacer',
        );
        await tester.pumpAndSettle();
        await reveal(tester, find.text('Dodaj zdjęcia'));
        picker.next = 2;
        await tester.tap(find.text('Dodaj zdjęcia'));
        await until(
          tester,
          () =>
              find
                  .byWidgetPredicate((w) => w is PhotoThumbnail)
                  .evaluate()
                  .length ==
              2,
        );
        await tester.pumpAndSettle();
        await tester.tap(saveButton());
        await until(
          tester,
          () => textsOnScreen().any((t) => t.contains('2${nb}zdjęcia')),
        );
        final List<Map<String, Object?>> saved = (await tester.runAsync(
          () => rows(
            db,
            "SELECT m.id FROM meetings m WHERE m.name = 'Wymyślony spacer'",
          ),
        ))!;
        expect(
          await tester.runAsync(
            () => readMeetingPhotos(db, saved.single['id']! as int),
          ),
          hasLength(2),
        );
      },
    );
  });

  testWidgets(
    'the viewer alone: "‹ Poprzednie" and "Następne ›" for one photo are both off',
    (tester) async {
      phone(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: FriendsheetTheme.light,
          home: PhotoViewerScreen(
            mediaDir: media,
            photos: const [
              ViewedPhoto(
                photo: PhotoItem(mediaId: 1, relativePath: 'zdjecia/brak.jpg'),
                contextLine: 'Testyna Wymyślińska',
                readerOwner: 'osoby Testyna Wymyślińska',
              ),
            ],
            initial: 0,
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final String text in ['‹ Poprzednie', 'Następne ›']) {
        expect(
          tester
              .widget<TextButton>(
                find.ancestor(
                  of: find.text(text),
                  matching: find.byWidgetPredicate((w) => w is TextButton),
                ),
              )
              .onPressed,
          isNull,
        );
      }
      expect(find.byTooltip('Więcej'), findsNothing, reason: 'no onDelete');
    },
  );
}
