import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/activities/activity_tree.dart';
import 'package:friendsheet/activities/activity_writer.dart';
import 'package:friendsheet/data/database.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';

// ISSUE-014, condition 1 (the tree, its numbers, the search — the first version's rule) and the numbers of the merge's
// summary (#A9). smallJournal: Jedzenie (cannot be chosen) → Kawa, Obiad; Gry → Planszówki; Spacer; Stare.

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
  });
  tearDown(() => db.close());

  List<String> names(Iterable<ActivityRow> rows) => [
    for (final ActivityRow r in rows)
      '${r.headerOnly ? '#' : ''}${r.node.name}',
  ];

  test(
    'the first level in Polish order, each followed by its children; counts of meetings and children',
    () async {
      final List<ActivityNode> tree = await readActivityTree(db);
      expect(
        [for (final a in tree) a.name],
        ['Gry', 'Planszówki', 'Jedzenie', 'Kawa', 'Obiad', 'Spacer', 'Stare'],
      );
      ActivityNode n(String name) => tree.firstWhere((a) => a.name == name);
      expect(n('Jedzenie').childCount, 2);
      expect(n('Jedzenie').meetingCount, 3);
      expect(n('Jedzenie').selectable, isFalse);
      expect(
        n('Stare').selectable,
        isFalse,
        reason: 'on the list though it cannot be chosen',
      );
      expect(n('Kawa').parentName, 'Jedzenie');
      expect(n('Kawa').meetingCount, 2);
      expect(n('Spacer').meetingCount, 2);
      expect(n('Spacer').childCount, 0);
      expect(n('Kawa').icon, 'star');
    },
  );

  test('Polish order: "Łowy" after "Lody", "Żagle" last; a tie by id', () async {
    for (final String name in ['Żagle', 'Łowy', 'Lody', 'Lody ']) {
      await db.customStatement(
        "INSERT INTO activities (name, icon, is_selectable, created_at) VALUES ('$name', 'category', 1, '2026-01-01T00:00:00.000000Z')",
      );
    }
    final List<String> top = [
      for (final a in await readActivityTree(db))
        if (a.parentId == null) a.name,
    ];
    expect(top.indexOf('Lody'), lessThan(top.indexOf('Lody ')));
    expect(top.indexOf('Lody '), lessThan(top.indexOf('Łowy')));
    expect(top.last, 'Żagle');
  });

  test(
    'search: the first version\'s rule, case and Polish letters aside',
    () async {
      final List<ActivityNode> tree = await readActivityTree(db);
      expect(names(searchActivityTree(tree, '')), [
        'Gry',
        'Planszówki',
        'Jedzenie',
        'Kawa',
        'Obiad',
        'Spacer',
        'Stare',
      ]);
      // A matching child under its parent, the parent as a header.
      expect(names(searchActivityTree(tree, 'KAW')), ['#Jedzenie', 'Kawa']);
      expect(resultCount(searchActivityTree(tree, 'kaw')), 1);
      // A matching parent alone, without its children.
      expect(names(searchActivityTree(tree, 'jedz')), ['Jedzenie']);
      expect(names(searchActivityTree(tree, 'planszowki')), [
        '#Gry',
        'Planszówki',
      ]);
      // A fragment anywhere.
      expect(names(searchActivityTree(tree, 'a')).contains('Spacer'), isTrue);
      expect(searchActivityTree(tree, 'nicniema'), isEmpty);
      // The last child under a parent ends the line of the tree.
      final List<ActivityRow> all = searchActivityTree(tree, '');
      expect(all.firstWhere((r) => r.node.name == 'Obiad').lastChild, isTrue);
      expect(all.firstWhere((r) => r.node.name == 'Kawa').lastChild, isFalse);
    },
  );

  test(
    'a third level (the first version allowed it; the import refuses it) is never lost from the list',
    () async {
      await db.customStatement(
        'INSERT INTO activities (name, icon, parent_id, is_selectable, created_at) '
        "VALUES ('Wnuczka', 'category', ${A.kawa}, 1, '2026-01-01T00:00:00.000000Z')",
      );
      final List<ActivityNode> tree = await readActivityTree(db);
      expect([for (final a in tree) a.name], contains('Wnuczka'));
      expect(names(searchActivityTree(tree, '')), contains('Wnuczka'));
    },
  );

  test('the merge preview counts what the merge does (#A9)', () async {
    // Kawa → Obiad: Kawa in 2 meetings, none holds Obiad; Obiad's parent Jedzenie is in both.
    MergePreview p = await previewMerge(db, A.kawa, A.obiad);
    expect((p.meetings, p.withTarget, p.gettingParent), (2, 0, 0));
    // Spacer → Planszówki: 2 meetings, the target's parent Gry missing in both.
    p = await previewMerge(db, A.spacer, A.planszowki);
    expect((p.meetings, p.withTarget, p.gettingParent), (2, 0, 2));
    // Planszówki → Kawa: 1 meeting, it already holds Kawa.
    p = await previewMerge(db, A.planszowki, A.kawa);
    expect((p.meetings, p.withTarget, p.gettingParent), (1, 1, 0));
    // The preview agrees with the merge itself.
    final MergeSnapshot taken = await mergeActivity(db, A.spacer, A.planszowki);
    expect(taken.meetingCount, 2);
  });
}
