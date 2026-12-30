import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/avatar/avatar_look.dart';
import 'package:friendsheet/avatar/avatar_store.dart';
import 'package:friendsheet/import/importer.dart';

import '../../tool/fake_avatars.dart';
import '../../tool/write_fake_copy.dart' as tool;
import '../support/database_helpers.dart';

// ISSUE-033: the made-up avatars for looking at the screens — different ones, the same each time, and somebody is left
// with the initial.
void main() {
  test('most people get a look, the same each time', () async {
    final Map<int, AvatarLook> once = {}, twice = {};
    for (final Map<int, AvatarLook> looks in [once, twice]) {
      final db = memoryDatabase();
      await importCopy(db, tool.showcaseFakeCopy());
      final (int made, int people) = await makeFakeAvatars(db);
      looks.addAll(await readAvatars(db));
      expect(looks, hasLength(made));
      expect(made, allOf(greaterThan(people ~/ 2), lessThan(people)));
      await db.close();
    }
    expect(twice, once);
    expect(once.values.toSet(), hasLength(once.length));
  });
}
