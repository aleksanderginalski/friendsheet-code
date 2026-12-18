import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/groups/group_writer.dart';

import '../support/database_helpers.dart';
import '../support/person_fixtures.dart';

// ISSUE-014, D5 = a (grupa.md #G8a): a group's icon chosen when it is founded and corrected; "bez ikony" is none.

final DateTime now = DateTime.utc(2026, 12, 18, 12);

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  Future<FriendGroup> group(int id) =>
      (db.select(db.friendGroups)..where((g) => g.id.equals(id))).getSingle();

  test('founded with a key; without one — none', () async {
    expect(
      (await group(
        await createGroup(db, 'Wymyślona z ikoną', icon: 'game', now: now),
      )).icon,
      'game',
    );
    expect(
      (await group(
        await createGroup(db, 'Wymyślona bez ikony', now: now),
      )).icon,
      isNull,
    );
    await expectLater(
      createGroup(db, 'Zmyślona', icon: 'nieznana', now: now),
      throwsA(isA<GroupRejected>()),
    );
  });

  test(
    'the icon alone is a change; as stored — nothing; none again; only that column',
    () async {
      final FriendGroup before = await group(paczkaId);
      expect(
        await updateGroup(db, paczkaId, before.name, icon: before.icon),
        isFalse,
      );
      expect(
        await updateGroup(db, paczkaId, before.name, icon: 'party'),
        isTrue,
      );
      final FriendGroup after = await group(paczkaId);
      expect(after.icon, 'party');
      expect(
        (after.name, after.legacyId, after.createdAt),
        (before.name, before.legacyId, before.createdAt),
      );
      expect(await updateGroup(db, paczkaId, before.name, icon: null), isTrue);
      expect((await group(paczkaId)).icon, isNull);
    },
  );

  test(
    'an unknown imported key may stay; a new unknown one is refused; renameGroup keeps the icon',
    () async {
      await db.customStatement(
        "UPDATE friend_groups SET icon = 'group_work' WHERE id = $paczkaId",
      );
      final String start = await fingerprintOf(db);
      final FriendGroup g = await group(paczkaId);
      expect(
        await updateGroup(db, paczkaId, g.name, icon: 'group_work'),
        isFalse,
      );
      await expectLater(
        updateGroup(db, paczkaId, g.name, icon: 'inna_nieznana'),
        throwsA(isA<GroupRejected>()),
      );
      expect(await fingerprintOf(db), start);
      await renameGroup(db, paczkaId, 'Testowa po poprawce');
      expect((await group(paczkaId)).icon, 'group_work');
    },
  );
}
