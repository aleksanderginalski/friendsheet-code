// Made-up avatars for a made-up journal, to look at the screens (ISSUE-033, the review session ISSUE-036):
//
//   dart run tool/fake_avatars.dart <database file>
//
// Writes an avatar for about four people in five of the database in the file — the rest keep the initial, as a real
// journal in use would have it — and prints two numbers. The looks come from the person's id, so they are the same each
// time, and have nothing to do with who the person is. For databases of tool/write_fake_copy.dart only: on the author's
// data it would make up how friends look.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:friendsheet/avatar/avatar_look.dart';
import 'package:friendsheet/avatar/avatar_store.dart';
import 'package:friendsheet/avatar/figure.dart';
import 'package:friendsheet/data/database.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1 || !File(args.single).existsSync()) {
    stderr.writeln('usage: dart run tool/fake_avatars.dart <database file>');
    exitCode = 64;
    return;
  }
  final FriendsheetDatabase db = FriendsheetDatabase(
    NativeDatabase(File(args.single)),
  );
  try {
    final (int made, int people) = await makeFakeAvatars(db);
    stdout.writeln('Awatary: $made z $people osób');
  } finally {
    await db.close();
  }
}

/// Gives the people of [db] made-up looks; returns how many got one, and of how many.
Future<(int, int)> makeFakeAvatars(FriendsheetDatabase db) async {
  final List<Person> people = await db.select(db.persons).get();
  int made = 0;
  for (final Person p in people) {
    if (p.id % 5 == 4) continue;
    await saveAvatar(db, p.id, fakeLook(p.id));
    made++;
  }
  return (made, people.length);
}

/// A made-up look for the number [id]: most heads bare, few beards and glasses, as among people.
AvatarLook fakeLook(int id) {
  int state = id * 2654435761 & 0x7FFFFFFF;
  int pick(int n) {
    state = (state * 1103515245 + 12345) & 0x7FFFFFFF;
    return (state >> 12) % n;
  }

  T one<T>(List<T> of) => of[pick(of.length)];
  return AvatarLook(
    shape: Shape(
      hair: one(Hair.values),
      beard: pick(4) == 0 ? one(Beard.values) : Beard.none,
      glasses: pick(3) == 0 ? one(Glasses.values) : Glasses.none,
      hat: pick(6) == 0 ? one(Hat.values) : Hat.none,
      outfit: one(Outfit.values),
      height: one(FigureHeight.values),
      build: one(FigureBuild.values),
    ),
    colours: Colours(
      skin: pick(skins.length),
      hair: pick(hairs.length),
      cloth: pick(cloths.length),
      trousers: pick(trousers.length),
      hat: pick(cloths.length),
    ),
  );
}
