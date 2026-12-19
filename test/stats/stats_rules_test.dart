import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/stats/stats_rules.dart';

// ISSUE-016: the rules of the statistics, without a database. The cases of the comparison come from the first
// version's widgets (_DeltaLabel, _PersonDeltaLabel) and their tests: (current − previous) / previous × 100, rounded
// half away from zero, without its sign; nothing the year before — "NOWY"; equal — "—".
void main() {
  group('change (warunek 3)', () {
    for (final (int current, int previous, Change want) in [
      (15, 10, const Change(ChangeKind.up, 50)),
      (5, 10, const Change(ChangeKind.down, 50)),
      (11, 8, const Change(ChangeKind.up, 38)), // 37.5 → 38
      (3, 8, const Change(ChangeKind.down, 63)), // −62.5 → −63 → 63
      (10, 3, const Change(ChangeKind.up, 233)),
      (0, 7, const Change(ChangeKind.down, 100)),
      (23, 1, const Change(ChangeKind.up, 2200)),
      (4, 0, const Change(ChangeKind.isNew)),
      (9, 9, const Change(ChangeKind.same)),
      (0, 0, const Change(ChangeKind.same)),
    ]) {
      test('$current against $previous → $want', () {
        expect(change(current, previous), want);
      });
    }
  });

  group('defaultYear (warunek 2)', () {
    test('this year when it has meetings', () {
      expect(defaultYear([2027, 2026, 2025], 2026), 2026);
    });
    test('otherwise the newest — a planned year too', () {
      expect(defaultYear([2027, 2024], 2026), 2027);
      expect(defaultYear([2024, 2019], 2026), 2024);
    });
    test('none without meetings', () {
      expect(defaultYear(const [], 2026), isNull);
    });
  });

  group('ranking', () {
    // id → year → sum.
    final Map<int, Map<int, int>> sums = {
      1: {2025: 8, 2026: 11},
      2: {2024: 4, 2025: 3, 2026: 10},
      3: {2026: 10},
      4: {2025: 1},
      5: {2027: 2},
    };
    int byId(int a, int b) => a.compareTo(b);

    test(
      'yearly: every id with a sum this year or the year before, the year before kept, from the highest (warunek 3)',
      () {
        expect(ranking(sums, 2026, cumulative: false, tie: byId), const [
          StatsEntry(1, 11, 8),
          StatsEntry(2, 10, 3),
          StatsEntry(3, 10, 0),
          StatsEntry(4, 0, 1),
        ]);
      },
    );

    test('a tie goes by [tie] (here: the higher id first)', () {
      expect(
        ranking(
          sums,
          2026,
          cumulative: false,
          tie: (a, b) => b.compareTo(a),
        ).map((e) => e.id),
        [1, 3, 2, 4],
      );
    });

    test(
      'the year before breaks a tie first when asked — the first version\'s rule for activities (warunek 5)',
      () {
        expect(
          ranking(
            {
              1: {2025: 1, 2026: 5},
              2: {2025: 9, 2026: 5},
            },
            2026,
            cumulative: false,
            tie: byId,
            previousBreaksTies: true,
          ).map((e) => e.id),
          [2, 1],
        );
      },
    );

    test(
      'cumulative: every year up to the chosen one, no year before, a later year not counted (warunek 4)',
      () {
        expect(ranking(sums, 2026, cumulative: true, tie: byId), const [
          StatsEntry(1, 19),
          StatsEntry(2, 17),
          StatsEntry(3, 10),
          StatsEntry(4, 1),
        ]);
        expect(ranking(sums, 2024, cumulative: true, tie: byId), const [
          StatsEntry(2, 4),
        ]);
      },
    );

    test('only the ids in [only] — the group filter (D3 = F-a)', () {
      expect(
        ranking(sums, 2026, cumulative: false, tie: byId, only: {3, 4}),
        const [StatsEntry(3, 10, 0), StatsEntry(4, 0, 1)],
      );
      expect(
        ranking(sums, 2026, cumulative: false, tie: byId, only: const {}),
        isEmpty,
      );
    });
  });

  group('activityFamilies (D4 = P-a, warunek 5)', () {
    // Families 1 (children 2, 3) and 5 (child 6); 4 stands alone.
    const Map<int, int?> parentOf = {
      1: null,
      2: 1,
      3: 1,
      4: null,
      5: null,
      6: 5,
    };
    const Set<int> top = {1, 4, 5};
    int byId(int a, int b) => a.compareTo(b);

    test(
      'a family where its own sum ranks, its children under it in their order; a family without a sum of its own '
      'comes as a 0 row after the others',
      () {
        final List<ActivityRanked> rows = activityFamilies(
          const [
            StatsEntry(4, 13, 6),
            StatsEntry(1, 13, 3),
            StatsEntry(2, 11, 3),
            StatsEntry(3, 2, 0),
            StatsEntry(6, 0, 2),
          ],
          parentOf: parentOf,
          topLevel: top,
          tie: byId,
        );
        expect(
          [
            for (final ActivityRanked r in rows)
              (r.entry.id, r.entry.value, r.child, r.lastChild),
          ],
          [
            (4, 13, false, false),
            (1, 13, false, false),
            (2, 11, true, false),
            (3, 2, true, true),
            (5, 0, false, false),
            (6, 0, true, true),
          ],
        );
      },
    );

    test(
      'every activity of the list stands once; a child whose parent is not top level stands as a family',
      () {
        final List<ActivityRanked> rows = activityFamilies(
          const [StatsEntry(7, 4, 0), StatsEntry(2, 3, 0)],
          parentOf: const {1: null, 2: 1, 7: 2},
          topLevel: const {1},
          tie: byId,
        );
        expect(
          [for (final ActivityRanked r in rows) (r.entry.id, r.child)],
          [(7, false), (1, false), (2, true)],
        );
      },
    );
  });
}
