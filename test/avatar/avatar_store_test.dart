import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/avatar/avatar_look.dart';
import 'package:friendsheet/avatar/avatar_store.dart';
import 'package:friendsheet/avatar/figure.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/persons/person_writer.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';

// ISSUE-033: the looks as they are stored (vault ADR-007) and their writing. Made-up people only.

void main() {
  group('the stored text', () {
    test('every choice by its name, the keys in a fixed order', () {
      expect(
        AvatarLook(
          shape: const Shape(hair: Hair.bun, hat: Hat.beanie),
          colours: const Colours(skin: 4, hair: 5, cloth: 11, hat: 0),
        ).text,
        '{"hair":"bun","hairColour":"lightBlond","skin":"dark","beard":"none",'
        '"glasses":"none","hat":"beanie","hatColour":"red",'
        '"outfit":"shortSleeve","outfitColour":"graphite","trousers":"grey",'
        '"height":"medium","build":"medium"}',
      );
    });

    // A name is a promise to the data: adding one is fine, renaming or moving to another drawing is not.
    test('the names already given away stay', () {
      List<String> names(List<Enum> values) => [for (final v in values) v.name];
      expect(
        names(Hair.values),
        containsAll([
          'bald', 'buzz', 'short', 'quiff', 'balding', 'curly', //
          'bob', 'shoulder', 'long', 'ponytail', 'bun',
        ]),
      );
      expect(
        names(Beard.values),
        containsAll(['none', 'stubble', 'moustache', 'full']),
      );
      expect(names(Glasses.values), containsAll(['none', 'clear', 'dark']));
      expect(names(Hat.values), containsAll(['none', 'cap', 'beanie', 'brim']));
      expect(
        names(Outfit.values),
        containsAll(['shortSleeve', 'longSleeve', 'dress']),
      );
      expect(names(FigureHeight.values), ['low', 'medium', 'tall']);
      expect(
        names(FigureBuild.values),
        containsAll(['slim', 'medium', 'broad', 'round']),
      );
      // The base tone behind each name.
      Map<String, int> tones(List<String> names, List<Ramp> ramps) => {
        for (final (int i, String n) in names.indexed) n: ramps[i].$2,
      };
      expect(skinNames, hasLength(skins.length));
      expect(hairNames, hasLength(hairs.length));
      expect(clothNames, hasLength(cloths.length));
      expect(trousersNames, hasLength(trousers.length));
      expect(tones(hairNames, hairs)['ginger'], 0xB8622A);
      expect(tones(clothNames, cloths)['teal'], 0x2C9A84);
      expect(tones(skinNames, skins)['deep'], 0x6E4834);
      expect(tones(trousersNames, trousers)['maroon'], 0x7C3C40);
      for (final List<String> l in [
        skinNames,
        hairNames,
        clothNames,
        trousersNames,
      ]) {
        expect(l.toSet(), hasLength(l.length));
      }
    });

    test('read back: every value of every choice', () {
      final AvatarLook plain = AvatarLook();
      final List<AvatarLook> looks = [
        for (final v in Hair.values) plain.copyWith(hair: v),
        for (final v in Beard.values) plain.copyWith(beard: v),
        for (final v in Glasses.values) plain.copyWith(glasses: v),
        for (final v in Hat.values) plain.copyWith(hat: v),
        for (final v in Outfit.values) plain.copyWith(outfit: v),
        for (final v in FigureHeight.values) plain.copyWith(height: v),
        for (final v in FigureBuild.values) plain.copyWith(build: v),
        for (int i = 0; i < skins.length; i++) plain.copyWith(skin: i),
        for (int i = 0; i < hairs.length; i++) plain.copyWith(hairColour: i),
        for (int i = 0; i < cloths.length; i++) plain.copyWith(hatColour: i),
        for (int i = 0; i < cloths.length; i++) plain.copyWith(outfitColour: i),
        for (int i = 0; i < trousers.length; i++) plain.copyWith(trousers: i),
      ];
      for (final AvatarLook l in looks) {
        expect(AvatarLook.decode(l.text), l);
        expect(AvatarLook.decode(l.text)!.text, l.text);
      }
      expect(looks.toSet().length, looks.length - 11);
    });

    test('an unknown name or a missing choice takes the default one; anything '
        'but an object is no avatar', () {
      final AvatarLook read = AvatarLook.decode(
        '{"hair":"irokez","skin":7,"glasses":"dark","przyszłość":true}',
      )!;
      expect(read, AvatarLook(shape: const Shape(glasses: Glasses.dark)));
      for (final String text in ['', 'loki', '[]', '"x"', 'null', '{']) {
        expect(AvatarLook.decode(text), isNull, reason: text);
      }
    });
  });

  group('writing', () {
    late FriendsheetDatabase db;
    late String before;
    setUp(() async {
      db = memoryDatabase();
      await personsJournal(db);
      before = await fingerprintOf(db);
    });
    tearDown(() => db.close());

    final AvatarLook look = AvatarLook(shape: const Shape(hair: Hair.curly));

    test('saved, saved again as it is, changed', () async {
      expect(await readAvatar(db, P.testyna), isNull);
      expect(await saveAvatar(db, P.testyna, look), isTrue);
      expect(await readAvatar(db, P.testyna), look);
      expect(await saveAvatar(db, P.testyna, look), isFalse);
      final AvatarLook other = look.copyWith(hair: Hair.bun);
      expect(await saveAvatar(db, P.testyna, other), isTrue);
      expect(await readAvatars(db), {P.testyna: other});
      expect(await rows(db, 'SELECT * FROM avatars'), hasLength(1));
    });

    test('deleted: the data is as before; "Cofnij" brings the same '
        'one back', () async {
      await saveAvatar(db, P.testyna, look);
      final String with_ = await fingerprintOf(db);
      final AvatarRow row = (await takeAvatarRow(db, P.testyna))!;
      expect(await fingerprintOf(db), before);
      await restoreAvatarRow(db, row);
      expect(await fingerprintOf(db), with_);
      expect(await takeAvatarRow(db, P.przykladek), isNull);
    });

    test('"Cofnij" does not write over an avatar made meanwhile', () async {
      await saveAvatar(db, P.testyna, look);
      final AvatarRow row = (await takeAvatarRow(db, P.testyna))!;
      final AvatarLook newer = look.copyWith(hair: Hair.bald);
      await saveAvatar(db, P.testyna, newer);
      await restoreAvatarRow(db, row);
      expect(await readAvatar(db, P.testyna), newer);
    });

    test('nobody of this number: refused, nothing written', () async {
      await expectLater(saveAvatar(db, 999, look), throwsA(anything));
      expect(await fingerprintOf(db), before);
    });

    test('a row that is not an avatar leaves the person without one, the '
        'others as they are', () async {
      await saveAvatar(db, P.testyna, look);
      await db
          .into(db.avatars)
          .insert(
            const AvatarsCompanion(
              personId: Value(P.przykladek),
              look: Value('nie JSON'),
            ),
          );
      expect(await readAvatars(db), {P.testyna: look});
    });

    test('a person written down nowhere goes with the avatar, and "Cofnij" '
        'gives both back', () async {
      final int id = await addPerson(
        db,
        firstName: 'Nowa',
        lastName: 'Zmyślna',
      );
      await saveAvatar(db, id, look);
      final String with_ = await fingerprintOf(db);
      for (final String step in ['nicknames', 'avatar', 'person']) {
        await expectLater(
          deletePerson(
            db,
            id,
            afterStep: (s) async {
              if (s == step) throw StateError('przerwane w teście');
            },
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), with_, reason: step);
      }
      final PersonSnapshot taken = await deletePerson(db, id);
      expect(await readAvatars(db), isEmpty);
      await restorePerson(db, taken);
      expect(await fingerprintOf(db), with_);
    });
  });
}
