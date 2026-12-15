import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/compare.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/importer.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';

// ISSUE-004 AC-2: the comparison is only worth something if it sees every kind of difference. Each test spoils one
// thing in a correctly imported database and expects exactly that difference — named without a value.
void main() {
  late FriendsheetDatabase db;
  late FirebaseCopy copy;

  setUp(() async {
    db = memoryDatabase();
    copy = readFirebaseCopy(fakeCopy()).copy!;
    expect((await importCopy(db, fakeCopy())).imported, isTrue);
  });
  tearDown(() => db.close());

  Future<List<String>> after(String sql) async {
    await db.customStatement(sql);
    return [
      for (final ImportProblem p in await compareWithCopy(db, copy))
        p.toString(),
    ];
  }

  final String m1 = meetingId(1);
  final String p1 = personId(1);

  test('no difference in a correct import', () async {
    expect(await compareWithCopy(db, copy), isEmpty);
  });

  test('a meeting: name, day, weight, created and corrected', () async {
    expect(
      await after(
        "UPDATE meetings SET name = name || 'x' WHERE legacy_id = '$m1'",
      ),
      ['spotkanie: w bazie inne pole name'],
    );
    expect(
      await after(
        "UPDATE meetings SET name = rtrim(name), day = '2026-01-14', weight = 5, "
        "created_at = '2026-01-15T20:01:02.003005Z', updated_at = '2026-01-15T22:01:02.003004+00:00' "
        "WHERE legacy_id = '$m1'",
      ),
      unorderedEquals([
        'spotkanie: w bazie inne pole name',
        'spotkanie: w bazie inne pole day',
        'spotkanie: w bazie inne pole weight',
        'spotkanie: w bazie inne pole created_at',
      ]),
      // updated_at: the same instant written with "+00:00" is still the same instant in UTC — no difference.
    );
  });

  test('an instant one microsecond off', () async {
    expect(
      await after(
        "UPDATE persons SET created_at = replace(created_at, '789123Z', '789124Z') WHERE legacy_id = '$p1'",
      ),
      ['osoba: w bazie inne pole created_at'],
    );
  });

  test(
    'notes: a changed one, a swapped order, a missing one, a gap in the positions',
    () async {
      expect(
        await after(
          "UPDATE notes SET content = 'Zmyślona inna' WHERE position = 2",
        ),
        ['spotkanie: w bazie inne notatki'],
      );
      await db.customStatement(
        "UPDATE notes SET content = 'Zmyślona notatka trzecia' WHERE position = 2",
      );
      // A swap in three steps: (meeting, position) is unique at every row.
      final String ofM1 =
          "meeting_id = (SELECT id FROM meetings WHERE legacy_id = '$m1')";
      await db.customStatement(
        'UPDATE notes SET position = 100 WHERE position = 0 AND $ofM1',
      );
      await db.customStatement(
        'UPDATE notes SET position = 0 WHERE position = 1 AND $ofM1',
      );
      expect(
        await after(
          'UPDATE notes SET position = 1 WHERE position = 100 AND $ofM1',
        ),
        ['spotkanie: w bazie inne notatki'],
      );
    },
  );

  test('a gap in the positions, with the order kept', () async {
    expect(await after('UPDATE notes SET position = 5 WHERE position = 2'), [
      'spotkanie: notatki z dziurą w kolejności',
    ]);
  });

  test('a note too few, and one beyond the file', () async {
    expect(await after('DELETE FROM notes WHERE position = 2'), [
      'spotkanie: w bazie inne notatki',
    ]);
    expect(
      await after(
        "INSERT INTO notes (meeting_id, position, content) SELECT id, 0, 'Zmyślona dodana' "
        "FROM meetings WHERE legacy_id = '${meetingId(3)}'",
      ),
      // Two meetings now differ: the one short of a note and the one with a note beyond the file.
      ['spotkanie: w bazie inne notatki (2×)'],
    );
  });

  test('participants and activities of a meeting', () async {
    expect(
      await after(
        "DELETE FROM meeting_persons WHERE position = 2 AND meeting_id = (SELECT id FROM meetings WHERE legacy_id = '$m1')",
      ),
      ['spotkanie: w bazie inne uczestnicy'],
    );
    expect(
      await after(
        "UPDATE meeting_activities SET activity_id = (SELECT id FROM activities WHERE legacy_id = '${activityId(2)}') "
        "WHERE position = 0 AND meeting_id = (SELECT id FROM meetings WHERE legacy_id = '$m1')",
      ),
      unorderedEquals([
        'spotkanie: w bazie inne uczestnicy',
        'spotkanie: w bazie inne aktywności',
      ]),
    );
  });

  test(
    'a person: first and last name (null against empty), birthday, nicknames',
    () async {
      expect(
        await after(
          "UPDATE persons SET last_name = '' WHERE legacy_id = '${personId(3)}'",
        ),
        ['osoba: w bazie inne pole last_name'],
      );
      await db.customStatement(
        "UPDATE persons SET last_name = NULL WHERE legacy_id = '${personId(3)}'",
      );
      expect(
        await after(
          "UPDATE persons SET birth_month = 3, birth_day = 1 WHERE legacy_id = '$p1'",
        ),
        ['osoba: w bazie inne pole birth_month, birth_day'],
      );
      await db.customStatement(
        "UPDATE persons SET birth_month = 2, birth_day = 29 WHERE legacy_id = '$p1'",
      );
      expect(
        await after(
          "UPDATE nicknames SET content = 'Testka2' WHERE position = 1",
        ),
        ['osoba: w bazie inne ksywki'],
      );
    },
  );

  test('a pair gone: both people miss their partner', () async {
    expect(await after('DELETE FROM pairs'), ['osoba: w bazie inna para (2×)']);
  });

  test('a pair with another date', () async {
    expect(
      await after("UPDATE pairs SET linked_at = '2020-01-01T00:00:00.000000Z'"),
      ['para: w bazie inne pole linked_at (2×)'],
    );
  });

  test('an activity: parent, selectability, icon', () async {
    expect(
      await after(
        "UPDATE activities SET parent_id = NULL, is_selectable = 0, icon = 'x' WHERE legacy_id = '${activityId(3)}'",
      ),
      unorderedEquals([
        'aktywność: w bazie inne pole parent_id',
        'aktywność: w bazie inne pole is_selectable',
        'aktywność: w bazie inne pole icon',
      ]),
    );
  });

  test('a group: name and the order of its members', () async {
    expect(
      await after(
        'UPDATE group_members SET position = CASE position WHEN 0 THEN 2 WHEN 2 THEN 0 ELSE position END '
        "WHERE group_id = (SELECT id FROM friend_groups WHERE legacy_id = '${groupId(1)}')",
      ),
      ['grupa: w bazie inne członkowie'],
    );
  });

  test('a topic: text, when to come back, archived, and whom it is for', () async {
    expect(
      await after(
        "UPDATE topics SET context_label = NULL, archived_at = NULL WHERE legacy_id = '${topicId(1)}'",
      ),
      unorderedEquals([
        'temat: w bazie inne pole context_label',
        'temat: w bazie inne pole archived_at',
      ]),
    );
    final FriendsheetDatabase fresh = memoryDatabase();
    addTearDown(fresh.close);
    await importCopy(fresh, fakeCopy());
    await fresh.customStatement(
      "UPDATE topic_persons SET person_id = (SELECT id FROM persons WHERE legacy_id = '${personId(2)}') "
      "WHERE topic_id = (SELECT id FROM topics WHERE legacy_id = '${topicId(1)}')",
    );
    expect(
      [
        for (final ImportProblem p in await compareWithCopy(fresh, copy))
          p.message,
      ],
      ['temat: w bazie inna osoba tematu'],
    );
  });

  test(
    'records beyond the file: without an old id, or with one the file does not have',
    () async {
      expect(
        await after(
          "INSERT INTO friend_groups (name) VALUES ('Zmyślona nowa grupa')",
        ),
        ['grupa: w bazie rekord bez starego identyfikatora'],
      );
      expect(
        await after(
          "INSERT INTO topics (legacy_id, content, created_at) VALUES ('PrzykladowyTemat0099', 'Przykładowy', '2026-01-01T00:00:00.000000Z')",
        ),
        unorderedEquals([
          'grupa: w bazie rekord bez starego identyfikatora',
          'temat: w bazie, ale nie w pliku',
        ]),
      );
    },
  );

  test('a record missing from the database', () async {
    await db.customStatement(
      "DELETE FROM meeting_activities WHERE meeting_id = (SELECT id FROM meetings WHERE legacy_id = '${meetingId(5)}')",
    );
    expect(
      await after("DELETE FROM meetings WHERE legacy_id = '${meetingId(5)}'"),
      unorderedEquals([
        'spotkanie: brak w bazie',
        'spotkanie: w bazie inne aktywności',
      ]),
    );
  });

  test(
    'the counts the import compares as well, counted apart with SQL',
    () async {
      expect(await countsInDatabase(db), countsInCopy(copy));
    },
  );
}
