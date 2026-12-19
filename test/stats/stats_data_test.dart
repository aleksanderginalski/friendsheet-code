import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/stats/stats_data.dart';
import 'package:friendsheet/stats/stats_rules.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';
import '../support/stats_fixtures.dart';

// ISSUE-016: what the statistics read from a made-up journal (test/support/stats_fixtures.dart — the sums are worked
// out there by hand), and that reading changes nothing.
void main() {
  late FriendsheetDatabase db;
  late StatsData data;
  setUp(() async {
    db = memoryDatabase();
    await statsJournal(db);
    data = await readStats(db, today: '2026-12-16');
  });
  tearDown(() => db.close());

  List<(int, int, int)> rowsOf(List<StatsEntry> list) => [
    for (final StatsEntry e in list) (e.id, e.value, e.previous),
  ];

  test(
    'warunek 2: the years with meetings, newest first, with their meetings — a planned year too; people per year',
    () {
      expect(
        [for (final YearCount y in data.years) (y.year, y.meetings)],
        [(2027, 1), (2026, 4), (2025, 4), (2024, 1)],
      );
      expect(data.peopleIn(2026), 5);
      expect(data.peopleIn(2025), 4);
      expect(data.peopleIn(2027), 1);
      expect(data.meetingsIn(2030), 0);
    },
  );

  test(
    'warunek 3: yearly — the sum of the weights of the year, a person at two meetings counted twice (the GROUP BY that '
    'once summed by meeting), a meeting with three people whole for each, 1 January in its year, the year before; '
    'someone seen only the year before at the end with 0; twins by id',
    () {
      expect(rowsOf(data.interactions(2026, cumulative: false)), [
        (SP.testyna, 11, 8),
        (SP.przykladek, 10, 3),
        (SP.lzyna, 8, 2),
        (SP.zmyslak, 2, 0),
        (SP.zmyslakTestek, 2, 0),
        (SP.zartomir, 0, 1),
      ]);
      // 2027: the planned meeting; everyone of 2026 with 0, in the people's list order (Ł after L, before P).
      expect(rowsOf(data.interactions(2027, cumulative: false)), [
        (SP.ada, 1, 0),
        (SP.lzyna, 0, 8),
        (SP.przykladek, 0, 10),
        (SP.testyna, 0, 11),
        (SP.zmyslak, 0, 2),
        (SP.zmyslakTestek, 0, 2),
      ]);
    },
  );

  test(
    'warunek 4: cumulative — every meeting up to 31 December of the year, 1 January of the next one not; no year before',
    () {
      expect(rowsOf(data.interactions(2026, cumulative: true)), [
        (SP.testyna, 19, 0),
        (SP.lzyna, 15, 0),
        (SP.przykladek, 13, 0),
        (SP.zmyslak, 2, 0),
        (SP.zmyslakTestek, 2, 0),
        (SP.zartomir, 1, 0),
      ]);
      expect(rowsOf(data.interactions(2025, cumulative: true)), [
        (SP.testyna, 8, 0),
        (SP.lzyna, 7, 0),
        (SP.przykladek, 3, 0),
        (SP.zartomir, 1, 0),
      ]);
    },
  );

  test(
    'warunek 8 (D3 = F-a): a group shows only its people; a group of nobody at a meeting that year is empty',
    () {
      expect(
        rowsOf(
          data.interactions(2026, cumulative: false, groupId: statsGroupTwins),
        ),
        [(SP.zmyslak, 2, 0), (SP.zmyslakTestek, 2, 0)],
      );
      expect(
        rowsOf(
          data.interactions(2026, cumulative: false, groupId: statsGroupQuiet),
        ),
        [(SP.zartomir, 0, 1)],
      );
      expect(
        data.interactions(2027, cumulative: false, groupId: statsGroupQuiet),
        isEmpty,
      );
    },
  );

  test(
    'warunek 5: activities as families — a parent counts its own stored links (the meeting without people counts '
    'here), children under it, a family never stored itself as 0 after the others, a tie by the year before',
    () {
      expect(
        [
          for (final ActivityRanked r in data.activityRows(2026))
            (r.entry.id, r.entry.value, r.entry.previous, r.child),
        ],
        [
          (SA.spacer, 13, 6, false),
          (SA.gry, 13, 3, false),
          (SA.planszowki, 11, 3, true),
          (SA.karcianki, 2, 0, true),
          (SA.jedzenie, 0, 0, false),
          (SA.kawa, 0, 2, true),
        ],
      );
      // 2025: Gry and Planszówki tie at 3 with nothing before — by name.
      expect(
        [
          for (final ActivityRanked r in data.activityRows(2025))
            (r.entry.id, r.entry.value, r.child),
        ],
        [
          (SA.spacer, 6, false),
          (SA.gry, 3, false),
          (SA.planszowki, 3, true),
          (SA.jedzenie, 0, false),
          (SA.kawa, 2, true),
        ],
      );
    },
  );

  test(
    'warunek 6: who was at an activity — by year, from the highest, a tie in the people\'s order (Ł before P), no '
    'year before; the meetings of the activity by year; a meeting without people gives nobody',
    () async {
      final WhoAt planszowki = await readWhoAt(db, SA.planszowki);
      expect(rowsOf(planszowki.rows(2026, tie: data.comparePersons)), [
        (SP.testyna, 11, 0),
        (SP.lzyna, 8, 0),
        (SP.przykladek, 8, 0),
      ]);
      expect(planszowki.meetingsByYear, {2025: 1, 2026: 2});
      expect(planszowki.rows(2024, tie: data.comparePersons), isEmpty);

      final WhoAt gry = await readWhoAt(db, SA.gry);
      expect(rowsOf(gry.rows(2026, tie: data.comparePersons)), [
        (SP.testyna, 11, 0),
        (SP.przykladek, 10, 0),
        (SP.lzyna, 8, 0),
        (SP.zmyslak, 2, 0),
        (SP.zmyslakTestek, 2, 0),
      ]);
      expect(
        rowsOf(
          gry.rows(
            2026,
            tie: data.comparePersons,
            only: data.members[statsGroupTwins],
          ),
        ),
        [(SP.zmyslak, 2, 0), (SP.zmyslakTestek, 2, 0)],
      );

      final WhoAt spacer = await readWhoAt(db, SA.spacer);
      expect(spacer.rows(2026, tie: data.comparePersons), isEmpty);
      expect(spacer.meetingsByYear, {2024: 1, 2025: 2, 2026: 1, 2027: 1});
    },
  );

  test(
    'warunek 9: reading every year, mode, group and activity leaves the fingerprint as it was',
    () async {
      final String before = await fingerprintOf(db);
      final StatsData again = await readStats(db, today: '2026-12-16');
      for (final YearCount y in again.years) {
        for (final bool cumulative in [false, true]) {
          again.interactions(y.year, cumulative: cumulative);
          for (final int g in again.members.keys) {
            again.interactions(y.year, cumulative: cumulative, groupId: g);
          }
        }
        again.activityRows(y.year);
      }
      for (final int a in again.activities.keys) {
        await readWhoAt(db, a);
      }
      expect(await fingerprintOf(db), before);
    },
  );

  test(
    'warunek 9: after reading the statistics of an imported copy, the next import goes on (D4 sees no change)',
    () async {
      final FriendsheetDatabase imported = memoryDatabase();
      final Directory dir = await Directory.systemTemp.createTemp(
        'friendsheet_stats_',
      );
      addTearDown(() async {
        await imported.close();
        await dir.delete(recursive: true);
      });
      final File copy = File('${dir.path}/kopia.json')
        ..writeAsStringSync(jsonEncode(fakeCopy()));
      final InMemoryImportMemory memory = InMemoryImportMemory();
      expect(
        (await importCopyFile(imported, copy, memory: memory)).imported,
        isTrue,
      );
      final StatsData read = await readStats(imported, today: '2026-12-16');
      for (final YearCount y in read.years) {
        read.interactions(y.year, cumulative: true);
        read.activityRows(y.year);
      }
      for (final int a in read.activities.keys) {
        await readWhoAt(imported, a);
      }
      expect(
        (await importCopyFile(imported, copy, memory: memory)).imported,
        isTrue,
      );
    },
  );

  test('an empty journal: no years, no rows', () async {
    final FriendsheetDatabase empty = memoryDatabase();
    addTearDown(empty.close);
    final StatsData none = await readStats(empty, today: '2026-12-16');
    expect(none.isEmpty, isTrue);
    expect(none.interactions(2026, cumulative: false), isEmpty);
    expect(none.activityRows(2026), isEmpty);
  });
}
