import 'package:drift/drift.dart';

import '../data/database.dart';
import 'avatar_look.dart';

// Reading and writing avatars (ISSUE-033; vault 05_DESIGN/awatar.md). Each write is one transaction on one row; the
// person's own row is never touched.

/// Every person's looks, by the person's id; without those that cannot be read ([AvatarLook.decode]).
Future<Map<int, AvatarLook>> readAvatars(FriendsheetDatabase db) async => {
  for (final AvatarRow row in await db.select(db.avatars).get())
    row.personId: ?AvatarLook.decode(row.look),
};

/// The looks of person [personId]; null — no avatar.
Future<AvatarLook?> readAvatar(FriendsheetDatabase db, int personId) async {
  final AvatarRow? row = await _row(db, personId);
  return row == null ? null : AvatarLook.decode(row.look);
}

/// Writes the looks of person [personId] and returns whether anything was written — as stored, nothing is. Fails, with
/// nothing written, when the person is gone (the foreign key).
Future<bool> saveAvatar(
  FriendsheetDatabase db,
  int personId,
  AvatarLook look,
) => db.transaction(() async {
  if ((await _row(db, personId))?.look == look.text) return false;
  await db
      .into(db.avatars)
      .insertOnConflictUpdate(
        AvatarsCompanion.insert(personId: Value(personId), look: look.text),
      );
  return true;
});

/// Deletes the avatar of person [personId] and returns the row it took, for "Cofnij"; null when there was none.
Future<AvatarRow?> takeAvatarRow(FriendsheetDatabase db, int personId) =>
    db.transaction(() async {
      final AvatarRow? row = await _row(db, personId);
      if (row != null) {
        await (db.delete(
          db.avatars,
        )..where((a) => a.personId.equals(personId))).go();
      }
      return row;
    });

/// "Cofnij" of [takeAvatarRow]: the avatar comes back — unless another was made meanwhile, which stays.
Future<void> restoreAvatarRow(FriendsheetDatabase db, AvatarRow row) =>
    db.transaction(() async {
      if (await _row(db, row.personId) != null) return;
      await db.into(db.avatars).insert(row, mode: InsertMode.insertOrAbort);
    });

Future<AvatarRow?> _row(FriendsheetDatabase db, int personId) => (db.select(
  db.avatars,
)..where((a) => a.personId.equals(personId))).getSingleOrNull();
