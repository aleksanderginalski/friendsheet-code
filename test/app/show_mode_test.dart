import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/avatar_screen.dart';
import 'package:friendsheet/app/avatar_view.dart';
import 'package:friendsheet/app/friendsheet_app.dart';
import 'package:friendsheet/app/group_screen.dart';
import 'package:friendsheet/app/groups_screen.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/meeting_screen.dart';
import 'package:friendsheet/app/person_meetings_screen.dart';
import 'package:friendsheet/app/person_row.dart';
import 'package:friendsheet/app/person_screen.dart';
import 'package:friendsheet/app/persons_screen.dart';
import 'package:friendsheet/app/photo_section.dart';
import 'package:friendsheet/app/photo_viewer_screen.dart';
import 'package:friendsheet/app/show_mode.dart';
import 'package:friendsheet/app/start_screen.dart';
import 'package:friendsheet/app/stats_row.dart';
import 'package:friendsheet/app/story_screen.dart';
import 'package:friendsheet/avatar/avatar_look.dart';
import 'package:friendsheet/avatar/avatar_store.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/data/show_database.dart';

import '../support/backup_fakes.dart';
import '../support/fake_documents.dart';
import '../support/screen_helpers.dart';
import '../support/story_fixtures.dart';

// ISSUE-020: the showing mode (vault 05_DESIGN/pokazywanie.md) in the whole app, on a journal in a file: a walk over
// every screen it reaches looks for the private words — in the texts and in what the screen reader hears — and for
// every button that would change something. Only made-up people.

/// The screens the walk must have stood on; a new one the mode leads to belongs here.
const Set<Type> screensOfTheMode = {
  StartScreen,
  MeetingScreen,
  PersonScreen,
  PersonMeetingsScreen,
  PersonsScreen,
  GroupsScreen,
  GroupScreen,
  StoryScreen,
  PhotoViewerScreen,
};

/// Words that name something private or change something.
final RegExp forbidden = RegExp(
  r'notat|ksywk|temat|omówion|waga|wagi|dopisz|dodaj|popraw|usuń|połącz|rozłącz|skład|zmień|nowa grupa|nowa osoba'
  r'|nowe spotkanie|statystyk|stan danych|odtwórz|kopi|aktywności|starej aplikacji|nie wpisan|bez pary|żadnej grupie'
  r'|pokaż innym|awatar',
  caseSensitive: false,
);

void main() {
  late Directory dir;
  late DataLocation location;
  late FriendsheetDatabase db;
  final List<FriendsheetDatabase> shown = [];
  late Set<String> private;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('friendsheet_show_');
    location = DataLocation.inDirectory(dir);
    db = FriendsheetDatabase(NativeDatabase(location.databaseFile));
    await storyJournal(db);
    // ISSUE-033: every second person has an avatar — shown, but not to be changed.
    for (final Person p in await db.select(db.persons).get()) {
      if (p.id.isEven) await saveAvatar(db, p.id, AvatarLook());
    }
    private = {
      for (final Note n in await db.select(db.notes).get()) n.content.trim(),
      for (final Nickname n in await db.select(db.nicknames).get())
        n.content.trim(),
      for (final Topic t in await db.select(db.topics).get()) t.content.trim(),
    };
    expect(private, hasLength(greaterThan(10)));
  });
  tearDown(() async {
    for (final FriendsheetDatabase s in shown) {
      await s.close();
    }
    shown.clear();
    await db.close();
    await dir.delete(recursive: true);
  });

  Widget app({FriendsheetDatabase Function(File)? open}) => FriendsheetApp(
    key: UniqueKey(),
    database: db,
    location: location,
    documents: FakeCopyDocuments(),
    cacheDirectory: () async => dir,
    backup: backupServiceIn(
      dir,
      db,
      FakeBackupDocuments(Directory('${dir.path}/drive')),
    ),
    openForShowing:
        open ??
        (file) {
          final FriendsheetDatabase s = FriendsheetDatabase(
            NativeDatabase(file, setup: hidePrivateTables),
          );
          shown.add(s);
          return s;
        },
  );

  /// Everything the screen says, and everything the reader hears.
  List<String> everything(WidgetTester tester) {
    final List<String> all = [
      ...textsOnScreen(),
      for (final Element e in find.byType(Tooltip).evaluate())
        (e.widget as Tooltip).message ?? '',
      for (final Element e in find.byType(LipButton).evaluate())
        (e.widget as LipButton).label,
      for (final Element e in find.byType(TextField).evaluate())
        (e.widget as TextField).decoration?.hintText ?? '',
    ];
    void visit(SemanticsNode node) {
      final SemanticsData d = node.getSemanticsData();
      all.addAll([
        d.label,
        d.value,
        d.hint,
        d.tooltip,
        for (final int id in d.customSemanticsActionIds ?? const <int>[])
          CustomSemanticsAction.getAction(id)?.hint ?? '',
      ]);
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(
      tester
          .binding
          .renderViews
          .first
          .owner!
          .semanticsOwner!
          .rootSemanticsNode!,
    );
    return [
      for (final String s in all)
        if (s.trim().isNotEmpty) s.replaceAll('\u00a0', ' '),
    ];
  }

  /// What can be tapped, by its label; the bar of the mode and "back" are not the walk's way.
  List<(String, SemanticsNode)> tappable(WidgetTester tester) {
    final List<(String, SemanticsNode)> found = [];
    void visit(SemanticsNode node) {
      final SemanticsData d = node.getSemanticsData();
      if (d.hasAction(SemanticsAction.tap)) {
        final String name = d.label.isEmpty ? d.tooltip : d.label;
        if (!RegExp(
          'Zakończ|Wstecz|Zamknij|Zasłona|przyciemn',
        ).hasMatch(name)) {
          found.add((name, node));
        }
      }
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(
      tester
          .binding
          .renderViews
          .first
          .owner!
          .semanticsOwner!
          .rootSemanticsNode!,
    );
    return found;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    if (tester.any(find.byType(PhotoThumbnail)) ||
        tester.any(find.byType(PhotoViewerScreen))) {
      await settleIo(tester, rounds: 2);
    }
  }

  Future<void> press(WidgetTester tester, String name) async {
    final SemanticsNode node = tappable(
      tester,
    ).firstWhere((t) => t.$1 == name).$2;
    node.owner!.performAction(node.id, SemanticsAction.tap);
    await settle(tester);
  }

  /// The start has read the journal.
  bool journalRead() => textsOnScreen().any(
    (t) =>
        t.contains('spotkań w\u00a0dzienniku') ||
        t.contains('spotkań w dzienniku'),
  );

  /// ⋮ → "Pokaż innym" → "Pokaż".
  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await until(tester, journalRead);
    await tester.tap(find.byTooltip('Więcej'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pokaż innym'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pokaż'));
    await until(tester, () => find.byType(ShowFrame).evaluate().isNotEmpty);
    await until(tester, journalRead);
    await tester.pumpAndSettle();
  }

  /// The bar's "Zakończ" and the window's.
  Future<void> end(WidgetTester tester) async {
    await tester.tap(find.text('Zakończ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zakończ').last);
    await until(tester, () => find.byType(ShowFrame).evaluate().isEmpty);
    await until(tester, journalRead);
    await tester.pumpAndSettle();
  }

  Type screen(WidgetTester tester) => [
    for (final Element e
        in find
            .byWidgetPredicate((w) => screensOfTheMode.contains(w.runtimeType))
            .evaluate())
      e.widget.runtimeType,
  ].last;

  /// Every way out of every kind of screen once, from the start; on the way every word is read. With [from] — only the
  /// ways out of those screens.
  Future<Set<Type>> walk(WidgetTester tester, {Set<Type>? from}) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    final Set<Type> stood = {};
    final Set<String> taken = {};
    final List<List<String>> ways = [[]];
    while (ways.isNotEmpty) {
      final List<String> way = ways.removeAt(0);
      await show(tester);
      for (final String step in way) {
        await press(tester, step);
      }
      final Type here = screen(tester);
      stood.add(here);
      for (final String said in everything(tester)) {
        expect(
          private.where(said.contains),
          isEmpty,
          reason: 'private words on $here, after $way',
        );
        expect(
          forbidden.hasMatch(said),
          isFalse,
          reason: '"$said" on $here, after $way',
        );
      }
      expect(tester.takeException(), isNull, reason: '$here, after $way');
      if (way.length > 6 || !(from?.contains(here) ?? true)) continue;
      final bool sheet = tester.any(find.byType(BottomSheet));
      for (final (String name, _) in tappable(tester)) {
        if (taken.add('$here ${sheet ? 'arkusz ' : ''}$name')) {
          ways.add([...way, name]);
        }
      }
    }
    semantics.dispose();
    expect(taken.length, greaterThan(20));
    return stood;
  }

  testWidgets('no private word and no change on any screen the mode reaches', (
    tester,
  ) async {
    // Tall enough to build every row, so nothing waits below the edge.
    phone(tester, size: const Size(1080, 9000));
    expect(await walk(tester), screensOfTheMode);
  });

  testWidgets('avatars are shown, without the way to change them', (
    tester,
  ) async {
    phone(tester, size: const Size(1080, 9000));
    await show(tester);
    expect(find.byType(AvatarDisc), findsWidgets);
    await tester.tap(find.text('Wyjazd'));
    await settle(tester);
    await tester.tap(find.byType(AvatarDisc).first);
    await settle(tester);
    expect(find.byType(PersonScreen), findsOneWidget);
    final Finder face = find.byWidgetPredicate(
      (w) => w is AvatarDisc && w.size == 56,
    );
    expect(face, findsOneWidget);
    await tester.tap(face, warnIfMissed: false);
    await settle(tester);
    expect(find.byType(AvatarScreen), findsNothing);
    expect(find.byIcon(Icons.edit_rounded), findsNothing);
    expect(find.byIcon(Icons.add_rounded), findsNothing);
  });

  testWidgets('the same sideways, on the screens with a wide layout', (
    tester,
  ) async {
    phone(tester, size: const Size(2400, 9000));
    expect(
      await walk(tester, from: {StartScreen, StoryScreen, PhotoViewerScreen}),
      containsAll([StoryScreen, PhotoViewerScreen]),
    );
  });

  testWidgets('the walk would notice: the usual app says what it looks for', (
    tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    phone(tester, size: const Size(1080, 9000));
    await tester.pumpWidget(app());
    await until(tester, journalRead);
    expect(everything(tester).where(forbidden.hasMatch), isNotEmpty);
    await tester.tap(find.text('Wyjazd'));
    await settle(tester);
    expect(
      private.where((p) => everything(tester).any((said) => said.contains(p))),
      hasLength(7),
    );
    semantics.dispose();
  });

  testWidgets('"Zostaw" changes nothing', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    await until(tester, journalRead);
    await tester.tap(find.byTooltip('Więcej'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pokaż innym'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Znikną notatki'), findsOneWidget);
    await tester.tap(find.text('Zostaw'));
    await tester.pumpAndSettle();
    expect(find.byType(ShowFrame), findsNothing);
    expect(find.text('NOWE SPOTKANIE'), findsOneWidget);
    expect(shown, isEmpty);
  });

  testWidgets('a journal that does not open: said so, the usual app stays', (
    tester,
  ) async {
    phone(tester);
    await tester.pumpWidget(
      app(open: (_) => throw const FileSystemException('w teście')),
    );
    await until(tester, journalRead);
    await tester.tap(find.byTooltip('Więcej'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pokaż innym'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pokaż'));
    await until(
      tester,
      () =>
          find.text('Nie udało się włączyć pokazywania.').evaluate().isNotEmpty,
    );
    expect(find.byType(ShowFrame), findsNothing);
    expect(find.text('NOWE SPOTKANIE'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets(
    'from a story: the same people, N and year; "Zakończ" goes to the start, not to the notes; the screen stays on '
    'meanwhile, and the file is the same',
    (tester) async {
      final List<Object?> screenOn = [];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.friendsheet.journal/screen'),
        (call) async {
          screenOn.add(call.arguments);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('com.friendsheet.journal/screen'),
          null,
        ),
      );
      final List<int> before = location.databaseFile.readAsBytesSync();
      phone(tester);
      await tester.pumpWidget(app());
      await until(tester, journalRead);
      await tester.tap(find.byTooltip('Więcej'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wspólna historia'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zmyślona paczka'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(LipButton));
      await tester.pumpAndSettle();
      // Another year and another N than the ones a story opens with.
      await tester.tap(find.text('Wszyscy'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Co najmniej 1').last);
      await tester.pumpAndSettle();
      while (tester.widget<YearBar>(find.byType(YearBar)).year > 2025) {
        await tester.tap(find.byIcon(Icons.chevron_left_rounded));
        await tester.pumpAndSettle();
      }
      expect(find.text('Spacer'), findsWidgets);

      await tester.tap(find.byTooltip('Pokaż innym'));
      await tester.pumpAndSettle();
      expect(screenOn, isEmpty);
      await tester.tap(find.text('Pokaż'));
      await until(tester, () => find.byType(ShowFrame).evaluate().isNotEmpty);
      await until(tester, () => find.byType(YearBar).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(screenOn, [true]);
      expect(find.text('Zmyślona paczka'), findsOneWidget);
      expect(tester.widget<YearBar>(find.byType(YearBar)).year, 2025);
      expect(find.textContaining('Co najmniej 1'), findsOneWidget);
      expect(find.text('Spacer'), findsWidgets);
      expect(find.text('Pokazujesz dziennik'), findsOneWidget);
      expect(find.byTooltip('Pokaż innym'), findsNothing);
      // Choosing others is not correcting: no pencil.
      expect(find.text('Kto?'), findsOneWidget);
      expect(find.byIcon(Icons.edit_rounded), findsNothing);

      // "Back" goes to the start of the mode.
      await tester.tap(find.byTooltip('Wstecz'));
      await tester.pumpAndSettle();
      expect(find.byType(StartScreen), findsOneWidget);
      expect(find.text('WSPÓLNA HISTORIA'), findsOneWidget);
      expect(find.byTooltip('Więcej'), findsNothing);
      await tester.tap(find.text('WSPÓLNA HISTORIA'));
      await tester.pumpAndSettle();
      expect(find.text('Czyja historia?'), findsOneWidget);

      // From under an open sheet too: the bar is above everything. One touch only asks, and the window tells whoever
      // holds the phone nothing about hidden words.
      await tester.tap(find.text('Zakończ'));
      await tester.pumpAndSettle();
      expect(find.text('Zakończyć pokazywanie?'), findsOneWidget);
      expect(
        textsOnScreen().where(
          (t) => forbidden.hasMatch(t) || RegExp('ukry|znik').hasMatch(t),
        ),
        isEmpty,
      );
      // The bar is above the window: a second touch of it opens no second one.
      await tester.tap(find.text('Zakończ').first);
      await tester.pumpAndSettle();
      expect(find.text('Zakończyć pokazywanie?'), findsOneWidget);
      await tester.tap(find.text('Pokazuj dalej'));
      await tester.pumpAndSettle();
      expect(find.byType(ShowFrame), findsOneWidget);
      expect(find.text('Czyja historia?'), findsOneWidget);
      expect(screenOn, [true]);
      await end(tester);
      expect(screenOn, [true, false]);
      expect(find.byType(StoryScreen, skipOffstage: false), findsNothing);
      expect(find.text('NOWE SPOTKANIE'), findsOneWidget);
      expect(find.byTooltip('Więcej'), findsOneWidget);
      // The mode's connection is closed.
      await expectLater(
        shown.single.customSelect('SELECT 1').get(),
        throwsA(anything),
      );
      expect(location.databaseFile.readAsBytesSync(), before);
    },
  );

  testWidgets(
    'people row under row without the number of meetings: that is the '
    'ranking the mode hides',
    (tester) async {
      phone(tester);
      await show(tester);
      await tester.enterText(find.byType(TextField), 'testyna');
      await tester.pumpAndSettle();
      expect(find.text('Testyna Wymyślińska'), findsOneWidget);
      Finder counted() => find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is PersonRow || w.runtimeType.toString() == '_FoundPerson',
        ),
        matching: find.textContaining(RegExp('spotka|ostatnio')),
      );
      expect(counted(), findsNothing);
      await tester.tap(find.byTooltip('Wyczyść'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Osoby'));
      await tester.pumpAndSettle();
      expect(find.byType(PersonRow), findsWidgets);
      expect(counted(), findsNothing);
      // The usual list has it.
      await tester.tap(find.byTooltip('Wstecz'));
      await tester.pumpAndSettle();
      await end(tester);
      await tester.tap(find.text('Osoby'));
      await tester.pumpAndSettle();
      expect(counted(), findsWidgets);
    },
  );

  testWidgets('a nickname finds nobody; a name does', (tester) async {
    phone(tester);
    await show(tester);
    await tester.tap(find.text('Osoby'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'tyśka');
    await tester.pumpAndSettle();
    expect(find.text('Nikt nie pasuje do „tyśka”.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'testyna');
    await tester.pumpAndSettle();
    expect(find.text('Testyna Wymyślińska'), findsOneWidget);
    // Back clears the search first, then leaves.
    await tester.tap(find.byTooltip('Wstecz'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Wstecz'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'tyśka');
    await tester.pumpAndSettle();
    expect(find.text('Nic nie pasuje do „tyśka”.'), findsOneWidget);
  });

  testWidgets(
    'a photo: no ⋮ and no bar over it, the bar comes back with the screen below',
    (tester) async {
      phone(tester);
      await show(tester);
      await tester.scrollUntilVisible(
        find.text('Wyjazd'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Wyjazd'));
      await settle(tester);
      expect(find.text('Pokazujesz dziennik'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byType(PhotoThumbnail).first,
        200,
        scrollable: find
            .descendant(
              of: find.byType(MeetingScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.byType(PhotoThumbnail).first);
      await settle(tester);
      expect(find.byType(PhotoViewerScreen), findsOneWidget);
      expect(find.text('Pokazujesz dziennik'), findsNothing);
      expect(find.byTooltip('Więcej'), findsNothing);
      await tester.tap(find.byTooltip('Wstecz'));
      await settle(tester);
      expect(find.text('Pokazujesz dziennik'), findsOneWidget);
    },
  );

  group('sideways', () {
    const Size sideways = Size(2400, 1080); // 914 × 411 dp

    Future<void> toStory(WidgetTester tester) async {
      await show(tester);
      // In the bar, so the list keeps the height.
      expect(find.byType(LipButton), findsNothing);
      await tester.tap(find.text('Wspólna historia'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zmyślona paczka'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is LipButton && w.label.startsWith('Pokaż historię'),
        ),
      );
      await settle(tester);
      while (tester.widget<YearBar>(find.byType(YearBar)).year != 2026) {
        final int year = tester.widget<YearBar>(find.byType(YearBar)).year;
        await tester.tap(
          find.byIcon(
            year > 2026
                ? Icons.chevron_left_rounded
                : Icons.chevron_right_rounded,
          ),
        );
        await settle(tester);
      }
    }

    testWidgets(
      'the story in two columns, the words larger, the mode at the left edge; turned back — one column, same year',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        phone(tester, size: sideways);
        await toStory(tester);
        final Rect whose = tester.getRect(find.text('Zmyślona paczka'));
        final Rect entry = tester.getRect(find.text('Wyjazd'));
        expect(entry.left, greaterThan(whose.right));
        expect(entry.top, lessThan(whose.top));
        // The year stands under whose story it is, not under the entries.
        expect(
          tester.getRect(find.byType(YearBar)).right,
          lessThan(entry.left),
        );
        expect(
          MediaQuery.textScalerOf(
            tester.element(find.text('Wyjazd')),
          ).scale(16),
          closeTo(16 * 1.2, 0.01),
        );
        // Three larger photos in the row, "+3" on the last.
        expect(find.text('+3'), findsOneWidget);
        expect(
          tester.getSize(find.byType(PhotoThumbnail).first).width,
          greaterThan(120),
        );
        // The bar is a strip: its button is a target, not the whole screen.
        final Rect end = tester
            .getSemantics(find.bySemanticsLabel('Zakończ pokazywanie'))
            .rect;
        expect(end.width, inInclusiveRange(48, 72));
        expect(end.height, inInclusiveRange(48, 72));

        tester.view.physicalSize = const Size(1080, 2400);
        await settle(tester);
        expect(tester.widget<YearBar>(find.byType(YearBar)).year, 2026);
        expect(find.text('Pokazujesz dziennik'), findsOneWidget);
        expect(
          tester.getRect(find.text('Wyjazd')).top,
          greaterThan(tester.getRect(find.text('Zmyślona paczka')).bottom),
        );
        semantics.dispose();
      },
    );

    testWidgets('a photo gets the whole height; the pages keep their place '
        'when the phone turns', (tester) async {
      phone(tester, size: sideways);
      await toStory(tester);
      await tester.tap(find.byType(PhotoThumbnail).at(1));
      await settle(tester);
      expect(find.text('2 z\u00a06'), findsOneWidget);
      // The day under the name, without a "·" left at the end of a line.
      expect(find.text('Wyjazd\n2026-06-20'), findsOneWidget);
      expect(tester.getSize(find.byType(PageView)).height, closeTo(411, 1));
      expect(find.byTooltip('Pokaż innym'), findsNothing);
      await tester.tap(find.byTooltip('Następne'));
      await settle(tester);
      expect(find.text('3 z\u00a06'), findsOneWidget);
      tester.view.physicalSize = const Size(1080, 2400);
      await settle(tester);
      expect(find.text('3 z\u00a06'), findsOneWidget);
      expect(find.text('Wyjazd · 2026-06-20'), findsOneWidget);
    });
  });

  testWidgets('sideways with 200 % text: one column, the phone\'s own size', (
    tester,
  ) async {
    await loadNunito();
    phone(tester, size: const Size(945, 2100));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester);
    await tester.tap(find.text('WSPÓLNA HISTORIA'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Zmyślona paczka'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zmyślona paczka'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(LipButton).last);
    await settle(tester);
    tester.view.physicalSize = const Size(2100, 945); // 800 × 360 dp
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(VerticalDivider), findsNothing);
    expect(
      MediaQuery.textScalerOf(
        tester.element(find.text('Zmyślona paczka')),
      ).scale(16),
      32,
    );
  });

  testWidgets('a television of 1920 dp gets the layout of 960 dp, everything '
      'twice as large, and what is touched is what is seen', (tester) async {
    phone(tester, size: const Size(1920, 1080));
    tester.view.devicePixelRatio = 1;
    await show(tester);
    final MediaQueryData inner = MediaQuery.of(
      tester.element(find.text('Osoby')),
    );
    expect(inner.size, const Size(960, 540));
    expect(inner.devicePixelRatio, 2);
    final Rect icon = tester.getRect(find.byIcon(Icons.close_rounded));
    expect(icon.width, 48);
    expect(tester.getRect(find.byType(StartScreen)).right, 1920);
    expect(tester.getRect(find.byType(StartScreen)).bottom, 1080);
    await tester.tap(find.text('Osoby'));
    await tester.pumpAndSettle();
    expect(find.byType(PersonsScreen), findsOneWidget);
  });

  testWidgets('sideways the clock and the notifications of the phone go away, '
      'and come back upright and after the mode', (tester) async {
    final List<Object?> bars = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
          bars.add(call.arguments);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    const String hidden = 'SystemUiMode.immersiveSticky';
    const String back = 'SystemUiMode.edgeToEdge';
    phone(tester);
    await show(tester);
    expect(bars, isEmpty);
    tester.view.physicalSize = const Size(2400, 1080);
    await settle(tester);
    expect(bars, [hidden]);
    tester.view.physicalSize = const Size(1080, 2400);
    await settle(tester);
    expect(bars, [hidden, back]);
    tester.view.physicalSize = const Size(2400, 1080);
    await settle(tester);
    await end(tester);
    expect(bars, [hidden, back, hidden, back]);
  });

  for (final Brightness mode in Brightness.values) {
    testWidgets('targets, labels and contrast of the mode, ${mode.name}', (
      tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      tester.platformDispatcher.platformBrightnessTestValue = mode;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      phone(tester);
      await show(tester);
      await expectTouchAndContrast(tester);
      tester.view.physicalSize = const Size(2400, 1080);
      await settle(tester);
      await expectTouchAndContrast(tester);
      semantics.dispose();
    });
  }

  testWidgets('200 % at 360 dp: nothing overflows, "Zakończ" stays', (
    tester,
  ) async {
    await loadNunito();
    phone(tester, size: const Size(945, 2100));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Zakończ').hitTestable(), findsOneWidget);
    await tester.tap(find.text('WSPÓLNA HISTORIA'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty journal: no invitation to write, no story to show', (
    tester,
  ) async {
    final File empty = File('${dir.path}/pusty/friendsheet.db');
    empty.parent.createSync();
    final FriendsheetDatabase none = FriendsheetDatabase(NativeDatabase(empty));
    addTearDown(none.close);
    await none.customSelect('SELECT 1').getSingle();
    phone(tester);
    await tester.pumpWidget(
      FriendsheetApp(
        database: none,
        location: DataLocation.inDirectory(empty.parent),
        documents: FakeCopyDocuments(),
        cacheDirectory: () async => dir,
        backup: backupServiceIn(
          dir,
          none,
          FakeBackupDocuments(Directory('${dir.path}/drive')),
        ),
        openForShowing: (file) {
          final FriendsheetDatabase s = FriendsheetDatabase(
            NativeDatabase(file, setup: hidePrivateTables),
          );
          shown.add(s);
          return s;
        },
      ),
    );
    await until(
      tester,
      () => find.text('Jeszcze nie ma spotkań.').evaluate().isNotEmpty,
    );
    await tester.tap(find.byTooltip('Więcej'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pokaż innym'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pokaż'));
    await until(tester, () => find.byType(ShowFrame).evaluate().isNotEmpty);
    await until(
      tester,
      () => find.text('Jeszcze nie ma spotkań.').evaluate().isNotEmpty,
    );
    expect(find.textContaining('dodasz'), findsNothing);
    expect(find.byType(LipButton), findsNothing);
    await tester.tap(find.text('Osoby'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Dodasz'), findsNothing);
  });
}
