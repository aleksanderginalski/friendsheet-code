import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/avatar_screen.dart';
import 'package:friendsheet/app/avatar_view.dart';
import 'package:friendsheet/app/choice_tile.dart';
import 'package:friendsheet/app/lip_button.dart';
import 'package:friendsheet/app/person_screen.dart';
import 'package:friendsheet/app/persons_screen.dart';
import 'package:friendsheet/app/theme.dart';
import 'package:friendsheet/avatar/avatar_look.dart';
import 'package:friendsheet/avatar/avatar_store.dart';
import 'package:friendsheet/avatar/figure.dart';
import 'package:friendsheet/data/database.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';
import '../support/screen_helpers.dart';

// ISSUE-033: the avatar's creator (vault 05_DESIGN/awatar.md #V1–#V6) from the person's screen and back, and the figure
// where the initial stood. Conditions 1, 2, 7 and 8. Only made-up people.

const String nb = '\u00a0';

/// Every choice at once, without scrolling.
const Size tall = Size(1080, 9000);

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  Widget app(
    Widget home, {
    ThemeData? theme,
    double scale = 1,
    bool still = false,
  }) => MaterialApp(
    theme: theme ?? FriendsheetTheme.light,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(scale),
        disableAnimations: still,
      ),
      child: AvatarBookKeeper(database: db, child: child!),
    ),
    home: home,
  );

  Future<void> openPerson(WidgetTester tester, int id) async {
    phone(tester);
    await tester.pumpWidget(
      app(
        PersonScreen(
          database: db,
          personId: id,
          clock: () => fixtureNow,
          meetingsScreen: (_) => const Scaffold(),
          personScreen: (_) => const Scaffold(),
          twinsScreen: (_) => const Scaffold(),
          groupScreen: (_) => const Scaffold(),
        ),
      ),
    );
    await until(
      tester,
      () => textsOnScreen().any((t) => t.startsWith('Do przejścia')),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openCreator(
    WidgetTester tester, {
    AvatarLook? stored,
    ThemeData? theme,
    double scale = 1,
    bool still = false,
    Size size = const Size(1080, 2400),
  }) async {
    phone(tester, size: size);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      app(
        AvatarScreen(
          database: db,
          personId: P.testyna,
          fullName: 'Testyna Wymyślińska',
          stored: stored,
        ),
        theme: theme,
        scale: scale,
        still: still,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<AvatarLook?> stored(WidgetTester tester, int id) async =>
      tester.runAsync<AvatarLook?>(() => readAvatar(db, id));

  /// The whole figure of the preview.
  Finder preview() => find.byWidgetPredicate(
    (w) => w is FigureView && w.height == 136,
    description: 'the preview',
  );
  AvatarLook shown(WidgetTester tester) =>
      tester.widget<FigureView>(preview()).look;

  /// "Bez zmian." over the button; hidden, it keeps its place.
  bool unchangedLine(WidgetTester tester) => tester
      .widget<Visibility>(
        find.ancestor(
          of: find.text('Bez zmian.'),
          matching: find.byType(Visibility),
        ),
      )
      .visible;

  Finder tile(String label) => find.byWidgetPredicate(
    (w) => w is ChoiceTile && w.label == label,
    description: 'tile "$label"',
  );

  /// The write runs, then the screen slides away.
  Future<void> gone(WidgetTester tester) async {
    await settleIo(tester);
    await tester.pumpAndSettle();
    expect(find.byType(AvatarScreen), findsNothing);
  }

  Future<void> choose(WidgetTester tester, Finder choice) async {
    if (!tester.any(choice)) {
      await tester.scrollUntilVisible(
        choice,
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
    }
    await tester.ensureVisible(choice);
    await tester.pumpAndSettle();
    await tester.tap(choice);
    await tester.pumpAndSettle();
  }

  LipButton save(WidgetTester tester) =>
      tester.widget<LipButton>(findButton('Zapisz awatar'));

  /// The disc of the person's own screen.
  Finder face() => find.byWidgetPredicate(
    (w) => w is InitialDisc && w.size == 56,
    description: 'the 56 dp disc',
  );

  group('condition 1: made, changed, deleted', () {
    testWidgets(
      'from the disc: chosen, saved, and the figure stands where the letter was; then changed from ⋮',
      (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await openPerson(tester, P.testyna);
        expect(
          find.descendant(of: face(), matching: find.text('T')),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Bez awatara'), findsOneWidget);
        await tester.tap(face());
        await tester.pumpAndSettle();
        expect(find.byType(AvatarScreen), findsOneWidget);
        expect(shown(tester), AvatarLook.startFor(P.testyna));
        expect(save(tester).onPressed, isNotNull, reason: 'new: at once');

        await choose(tester, tile('loki'));
        await choose(tester, find.byTooltip('rude'));
        await choose(tester, tile('okulary'));
        final AvatarLook made = AvatarLook.startFor(
          P.testyna,
        ).copyWith(hair: Hair.curly, hairColour: 3, glasses: Glasses.clear);
        expect(shown(tester), made);
        expect(await stored(tester, P.testyna), isNull, reason: 'not yet');
        await tester.tap(findButton('Zapisz awatar'));
        await gone(tester);
        await tester.pumpAndSettle();
        expect(find.text('Zapisano awatar.'), findsOneWidget);
        expect(await stored(tester, P.testyna), made);
        expect(
          tester
              .widget<AvatarDisc>(
                find.descendant(of: face(), matching: find.byType(AvatarDisc)),
              )
              .look,
          made,
        );
        expect(
          find.descendant(of: face(), matching: find.text('T')),
          findsNothing,
        );
        expect(find.bySemanticsLabel('Awatar'), findsOneWidget);
        await tester.pumpAndSettle(const Duration(seconds: 5));

        await tester.tap(find.byTooltip('Więcej'));
        await tester.pumpAndSettle();
        expect(find.text('Zrób awatar'), findsNothing);
        await tester.tap(find.text('Zmień awatar'));
        await tester.pumpAndSettle();
        expect(shown(tester), made);
        expect(unchangedLine(tester), isTrue);
        expect(save(tester).onPressed, isNull);
        await choose(tester, tile('kok'));
        expect(unchangedLine(tester), isFalse);
        await tester.tap(findButton('Zapisz awatar'));
        await gone(tester);
        expect(await stored(tester, P.testyna), made.copyWith(hair: Hair.bun));
        await tester.pumpAndSettle(const Duration(seconds: 5));
        semantics.dispose();
      },
    );

    testWidgets('⋮ without an avatar says "Zrób awatar"', (tester) async {
      await openPerson(tester, P.lzyna);
      await tester.tap(find.byTooltip('Więcej'));
      await tester.pumpAndSettle();
      expect(find.text('Zmień awatar'), findsNothing);
      await tester.tap(find.text('Zrób awatar'));
      await tester.pumpAndSettle();
      expect(find.byType(AvatarScreen), findsOneWidget);
      expect(find.text('Usuń awatar'), findsNothing, reason: 'none to delete');
    });

    testWidgets('deleted after a question, "Cofnij" gives the same back', (
      tester,
    ) async {
      final AvatarLook look = AvatarLook(
        shape: const Shape(hair: Hair.long, hat: Hat.brim),
      );
      await tester.runAsync(() => saveAvatar(db, P.testyna, look));
      await openPerson(tester, P.testyna);
      await tester.tap(face());
      await tester.pumpAndSettle();
      await choose(tester, find.text('Usuń awatar'));
      expect(find.text('Usunąć awatar?'), findsOneWidget);
      await tester.tap(find.text('Zostaw'));
      await tester.pumpAndSettle();
      expect(await stored(tester, P.testyna), look);
      await choose(tester, find.text('Usuń awatar'));
      await tester.tap(find.text('Usuń'));
      await gone(tester);
      await tester.pumpAndSettle();
      expect(await stored(tester, P.testyna), isNull);
      expect(
        find.descendant(of: face(), matching: find.text('T')),
        findsOneWidget,
      );
      expect(find.text('Usunięto awatar.'), findsOneWidget);
      await tester.tap(find.text('Cofnij'));
      await until(
        tester,
        () => tester.any(
          find.descendant(of: face(), matching: find.byType(AvatarDisc)),
        ),
      );
      expect(await stored(tester, P.testyna), look);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets(
      '✕ leaves at once without a change; with one it asks, and "Odrzuć" writes nothing',
      (tester) async {
        await openPerson(tester, P.testyna);
        await tester.tap(face());
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Zamknij'));
        await tester.pumpAndSettle();
        expect(find.byType(AvatarScreen), findsNothing);

        await tester.tap(face());
        await tester.pumpAndSettle();
        await choose(tester, tile('jeżyk'));
        await tester.tap(find.byTooltip('Zamknij'));
        await tester.pumpAndSettle();
        expect(find.text('Odrzucić zmiany?'), findsOneWidget);
        await tester.tap(find.text('Poprawiaj dalej'));
        await tester.pumpAndSettle();
        expect(shown(tester).shape.hair, Hair.buzz);
        // The system's "back" asks the same.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Odrzuć'));
        await tester.pumpAndSettle();
        expect(find.byType(AvatarScreen), findsNothing);
        expect(find.text('Zapisano awatar.'), findsNothing);
        expect(await stored(tester, P.testyna), isNull);
      },
    );

    testWidgets('a change taken back is no change', (tester) async {
      final AvatarLook look = AvatarLook();
      await openCreator(tester, stored: look);
      await choose(tester, tile('loki'));
      expect(save(tester).onPressed, isNotNull);
      await choose(tester, tile('krótkie'));
      expect(save(tester).onPressed, isNull);
      expect(unchangedLine(tester), isTrue);
    });

    testWidgets('a write that fails says so, and the choices stay', (
      tester,
    ) async {
      await openCreator(tester);
      await choose(tester, tile('loki'));
      await tester.runAsync(
        () => db.customStatement('ALTER TABLE avatars RENAME TO schowane'),
      );
      await tester.tap(findButton('Zapisz awatar'));
      await until(
        tester,
        () => textsOnScreen().any(
          (t) => t.contains('Nie zapisano. Spróbuj jeszcze raz.'),
        ),
      );
      expect(shown(tester).shape.hair, Hair.curly);
      await tester.runAsync(
        () => db.customStatement('ALTER TABLE schowane RENAME TO avatars'),
      );
      await tester.tap(findButton('Zapisz awatar'));
      await gone(tester);
      expect((await stored(tester, P.testyna))!.shape.hair, Hair.curly);
    });
  });

  group('the choices (#V4)', () {
    // Tall enough to build every choice at once.

    testWidgets('each tile and each colour changes one thing of the person', (
      tester,
    ) async {
      final AvatarLook start = AvatarLook(
        shape: const Shape(
          hair: Hair.long,
          beard: Beard.full,
          glasses: Glasses.dark,
          hat: Hat.cap,
          outfit: Outfit.longSleeve,
          height: FigureHeight.tall,
          build: FigureBuild.round,
        ),
        colours: const Colours(
          skin: 5,
          hair: 8,
          cloth: 11,
          trousers: 5,
          hat: 4,
        ),
      );
      await openCreator(tester, stored: start, size: tall);
      final Map<String, Object?> before = _parts(start);
      final Map<String, Set<Object?>> seen = {
        for (final String k in before.keys) k: {before[k]},
      };
      final Finder choices = find.byWidgetPredicate(
        (w) => w is ChoiceTile || w is IconButton && w.tooltip != 'Zamknij',
      );
      final int count = choices.evaluate().length;
      expect(count, 32 + 10 + 6 + 12 + 12 + 6);
      for (int i = 0; i < count; i++) {
        await openCreator(tester, stored: start, size: tall);
        await tester.tap(choices.at(i));
        await tester.pumpAndSettle();
        final Map<String, Object?> after = _parts(shown(tester));
        final List<String> changed = [
          for (final String k in before.keys)
            if (after[k] != before[k]) k,
        ];
        expect(changed.length, lessThanOrEqualTo(1), reason: 'choice $i');
        for (final String k in changed) {
          expect(seen[k]!.add(after[k]), isTrue, reason: '$k twice');
        }
      }
      expect(
        {for (final MapEntry(:key, :value) in seen.entries) key: value.length},
        {
          'hair': Hair.values.length,
          'hairColour': hairs.length,
          'skin': skins.length,
          'beard': Beard.values.length,
          'glasses': Glasses.values.length,
          'hat': Hat.values.length,
          'hatColour': cloths.length,
          'outfit': Outfit.values.length,
          'outfitColour': cloths.length,
          'trousers': trousers.length,
          'height': FigureHeight.values.length,
          'build': FigureBuild.values.length,
        },
      );
    });

    testWidgets('a choice without an effect is not there; its value stays', (
      tester,
    ) async {
      await openCreator(tester, stored: AvatarLook(), size: tall);
      expect(find.text('Kolor nakrycia głowy'), findsNothing);
      await choose(tester, tile('kapelusz'));
      expect(find.text('Kolor nakrycia głowy'), findsOneWidget);
      await choose(tester, find.byTooltip('fioletowy').first);
      final int violet = shown(tester).colours.hat;
      expect(clothNames[violet], 'violet');
      await choose(tester, tile('bez nakrycia'));
      expect(find.text('Kolor nakrycia głowy'), findsNothing);
      await choose(tester, tile('zimowa'));
      expect(shown(tester).colours.hat, violet);

      expect(find.text('Spodnie'), findsOneWidget);
      await choose(tester, tile('sukienka'));
      expect(find.text('Spodnie'), findsNothing);

      await choose(tester, tile('bez włosów'));
      expect(find.text('Kolor włosów'), findsNothing);
      expect(find.text('Kolor zarostu'), findsNothing);
      await choose(tester, tile('wąsy'));
      expect(find.text('Kolor zarostu'), findsOneWidget);
    });

    testWidgets(
      'each tile shows this person; a hairstyle without the hat over it',
      (tester) async {
        final AvatarLook look = AvatarLook(
          shape: const Shape(hair: Hair.bob, hat: Hat.beanie),
          colours: const Colours(skin: 4, cloth: 7),
        );
        await openCreator(tester, stored: look, size: tall);
        AvatarLook inTile(String label) => tester
            .widget<AvatarDisc>(
              find.descendant(
                of: tile(label),
                matching: find.byType(AvatarDisc),
              ),
            )
            .look;
        expect(
          inTile('kucyk'),
          look.copyWith(hair: Hair.ponytail, hat: Hat.none),
        );
        expect(inTile('ciemne'), look.copyWith(glasses: Glasses.dark));
        expect(inTile('kapelusz'), look.copyWith(hat: Hat.brim));
        expect(
          tester
              .widget<FigureView>(
                find.descendant(
                  of: tile('wysoki'),
                  matching: find.byType(FigureView),
                ),
              )
              .look,
          look.copyWith(height: FigureHeight.tall),
        );
      },
    );
  });

  group('nothing slides under the finger (ui review 2026-12-30)', () {
    testWidgets('the first change at the very end of the choices', (
      tester,
    ) async {
      await openCreator(tester, stored: AvatarLook());
      await tester.drag(find.byType(ListView), const Offset(0, -5000));
      await tester.pumpAndSettle();
      final Rect before = tester.getRect(tile('krągła'));
      await tester.tap(tile('krągła'));
      await tester.pumpAndSettle();
      expect(unchangedLine(tester), isFalse);
      expect(tester.getRect(tile('krągła')), before);
    });

    testWidgets('a beard for a person without hair', (tester) async {
      await openCreator(
        tester,
        stored: AvatarLook(shape: const Shape(hair: Hair.bald)),
        size: tall,
      );
      final Rect before = tester.getRect(tile('broda'));
      await tester.tap(tile('broda'));
      await tester.pumpAndSettle();
      expect(tester.getRect(tile('broda')), before);
      expect(
        tester.getTopLeft(find.text('Kolor zarostu')).dy,
        greaterThan(before.bottom),
      );
    });
  });

  testWidgets('a whole figure never stands on a bare tile', (tester) async {
    await openCreator(tester, size: tall, theme: FriendsheetTheme.dark);
    for (final String label in ['sukienka', 'wysoki', 'krągła']) {
      final Container ground = tester.widget<Container>(
        find
            .ancestor(
              of: find.descendant(
                of: tile(label),
                matching: find.byType(FigureView),
              ),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(
        (ground.decoration! as BoxDecoration).color,
        FriendsheetPalette.dark.avatarBackground,
        reason: label,
      );
    }
  });

  test('the ✓ has at least 3:1 on every colour', () {
    for (final Ramp ramp in [...hairs, ...skins, ...cloths, ...trousers]) {
      final Color colour = Color(0xFF000000 | ramp.$2);
      final List<double> light = [
        colour.computeLuminance() + 0.05,
        tickOn(colour).computeLuminance() + 0.05,
      ]..sort();
      expect(
        light.last / light.first,
        greaterThanOrEqualTo(3),
        reason: '$ramp',
      );
    }
  });

  group('"Obróć" (#V3)', () {
    testWidgets('eight facings and back; eight steps, then it stands', (
      tester,
    ) async {
      await openCreator(tester);
      FigureView figure() => tester.widget<FigureView>(preview());
      for (int i = 1; i <= Facing.values.length; i++) {
        await tester.tap(find.text('Obróć'));
        await tester.pump();
        expect(figure().facing, Facing.values[i % Facing.values.length]);
        final Set<int> frames = {};
        for (int ms = 0; ms < 900; ms += 20) {
          await tester.pump(const Duration(milliseconds: 20));
          frames.add(figure().frame);
        }
        expect(frames, containsAll([1, 2, 3, 4, 5, 6, 7, 8]));
        await tester.pumpAndSettle();
        expect(figure().frame, 0);
      }
    });

    testWidgets('with animations switched off it only turns', (tester) async {
      await openCreator(tester, still: true);
      await tester.tap(find.text('Obróć'));
      for (int i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.widget<FigureView>(preview()).frame, 0);
      }
      expect(tester.widget<FigureView>(preview()).facing, Facing.values[1]);
    });
  });

  group('the layout', () {
    for (final (String mode, ThemeData theme) in [
      ('light', FriendsheetTheme.light),
      ('dark', FriendsheetTheme.dark),
    ]) {
      testWidgets('touch targets, labels and contrast in $mode mode', (
        tester,
      ) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        final AvatarLook look = AvatarLook(shape: const Shape(hat: Hat.cap));
        // Tall: no tile is half under an edge.
        await openCreator(
          tester,
          stored: look,
          theme: theme,
          size: const Size(1080, 9000),
        );
        await expectTouchAndContrast(tester);
        await choose(tester, tile('loki'));
        await expectTouchAndContrast(tester);
        semantics.dispose();
      });
    }

    for (final (String name, Size size, double scale) in [
      ('a narrow phone at 200 %', const Size(945, 2100), 2.0),
      ('a narrow phone', const Size(945, 1680), 1.0),
      ('sideways', const Size(2400, 1080), 1.0),
      ('sideways at 200 %', const Size(2400, 1080), 2.0),
      ('a narrow phone sideways', const Size(1680, 945), 1.0),
    ]) {
      testWidgets('$name: everything within reach, nothing overflows', (
        tester,
      ) async {
        await openCreator(
          tester,
          stored: AvatarLook(),
          size: size,
          scale: scale,
        );
        expect(tester.takeException(), isNull);
        final double height = size.height / 2.625;
        expect(
          tester.getBottomLeft(findButton('Zapisz awatar')).dy,
          lessThanOrEqualTo(height),
        );
        // The choices have at least a third of the screen.
        final Finder list = find.byType(ListView);
        expect(tester.getSize(list).height, greaterThan(height / 3));
        final Finder last = tile('krągła');
        await tester.scrollUntilVisible(
          last,
          120,
          scrollable: find
              .descendant(of: list, matching: find.byType(Scrollable))
              .first,
        );
        await choose(tester, last);
        expect(tester.takeException(), isNull);
        expect(save(tester).onPressed, isNotNull);
      });
    }

    testWidgets('sideways the preview stands beside the choices', (
      tester,
    ) async {
      await openCreator(tester, size: const Size(2400, 1080));
      final Rect figure = tester.getRect(preview());
      expect(
        figure.right,
        lessThan(tester.getTopLeft(find.byType(ListView)).dx),
      );
      final double before = figure.top;
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(tester.getRect(preview()).top, before);
    });
  });

  group('condition 2: the figure instead of the letter', () {
    testWidgets('on the list of people, only for those who have one', (
      tester,
    ) async {
      final AvatarLook look = AvatarLook(shape: const Shape(hair: Hair.bun));
      await tester.runAsync(() => saveAvatar(db, P.lzyna, look));
      phone(tester);
      await tester.pumpWidget(
        app(
          PersonsScreen(
            database: db,
            clock: () => fixtureNow,
            personScreen: (_) => const Scaffold(),
          ),
        ),
      );
      await until(tester, () => tester.any(find.text('Łżyna Zmyślona')));
      await until(tester, () => tester.any(find.byType(AvatarDisc)));
      await tester.pumpAndSettle();
      expect(
        tester.widget<AvatarDisc>(find.byType(AvatarDisc)).look,
        look,
        reason: 'one figure',
      );
      expect(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is InitialDisc && w.id == P.przykladek,
          ),
          matching: find.text('P'),
        ),
        findsOneWidget,
      );
      // Made while the list is open, it comes by itself.
      await tester.runAsync(() => saveAvatar(db, P.przykladek, look));
      await until(tester, () => find.byType(AvatarDisc).evaluate().length == 2);
    });

    testWidgets(
      'every square of the drawing is as large as the next, wherever the disc stands',
      (tester) async {
        phone(tester);
        final AvatarLook look = AvatarLook(
          shape: const Shape(glasses: Glasses.clear, outfit: Outfit.longSleeve),
        );
        for (final double size in [28, 40, 56]) {
          for (final double x in [0, 0.2, 7.3]) {
            final GlobalKey key = GlobalKey();
            await tester.pumpWidget(
              MaterialApp(
                theme: FriendsheetTheme.light,
                home: RepaintBoundary(
                  key: key,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: EdgeInsets.only(left: x, top: x),
                      child: AvatarDisc(look: look, size: size),
                    ),
                  ),
                ),
              ),
            );
            final int cell = (size * 2.625 / bustRows).floor();
            final ByteData bytes = (await tester.runAsync(() async {
              final ui.Image image =
                  await (key.currentContext!.findRenderObject()!
                          as RenderRepaintBoundary)
                      .toImage(pixelRatio: 2.625);
              final ByteData data = (await image.toByteData())!;
              expect(image.width, 1080);
              return data;
            }))!;
            // The face lies away from the disc's edge: every run of its colour in a row is a multiple of the square.
            final int face = skins[look.colours.skin].$2;
            final int wide = ((x + size) * 2.625).ceil();
            int runs = 0;
            for (int row = 0; row < wide; row++) {
              int run = 0;
              for (int column = 0; column <= wide; column++) {
                final int at = (row * 1080 + column) * 4;
                final int rgb =
                    bytes.getUint8(at) << 16 |
                    bytes.getUint8(at + 1) << 8 |
                    bytes.getUint8(at + 2);
                if (rgb == face) {
                  run++;
                } else if (run > 0) {
                  expect(
                    run % cell,
                    0,
                    reason: 'size $size at $x: a run of $run by $cell',
                  );
                  runs++;
                  run = 0;
                }
              }
            }
            expect(runs, greaterThan(cell), reason: 'size $size at $x');
          }
        }
      },
    );
  });

  testWidgets(
    'condition 7: deleting the person says that the avatar goes too',
    (tester) async {
      await tester.runAsync(() => saveAvatar(db, P.zartomir, AvatarLook()));
      await openPerson(tester, P.zartomir);
      await until(
        tester,
        () => tester.any(
          find.descendant(of: face(), matching: find.byType(AvatarDisc)),
        ),
      );
      await tester.tap(find.byTooltip('Więcej'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usuń osobę'));
      await until(tester, () => tester.any(find.text('Usunąć osobę?')));
      expect(find.textContaining('razem z${nb}awatarem.'), findsOneWidget);
    },
  );
}

Map<String, Object?> _parts(AvatarLook l) => {
  'hair': l.shape.hair,
  'hairColour': l.colours.hair,
  'skin': l.colours.skin,
  'beard': l.shape.beard,
  'glasses': l.shape.glasses,
  'hat': l.shape.hat,
  'hatColour': l.colours.hat,
  'outfit': l.shape.outfit,
  'outfitColour': l.colours.cloth,
  'trousers': l.colours.trousers,
  'height': l.shape.height,
  'build': l.shape.build,
};
