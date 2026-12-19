// The check of ISSUE-016 on a PC: the statistics give the first version's numbers.
//
//   dart run tool/stats_check.dart <path to firebase-konto.json>
//   dart run tool/stats_check.dart --counts <path to firebase-konto.json>
//
// The first version's rules (its statistics_repository.dart: computeInteractionDistribution, getCumulativeInteractions,
// computeActivityBreakdown, computePersonsForActivity) are written out again below and run straight on the copy's
// records — each meeting's year from its instant in the Polish calendar, as the phone in Poland counted it. The new
// code (lib/stats/) runs on the copy imported into a database in memory, with the app's own importer — no file with the
// data is ever written. For every year: the yearly and the cumulative ranking of people, the activities' ranking and
// "who was at" every activity — the same rows with the same sums (and the year before), the order by the value the
// same; a tie may be ordered differently (the first version compared code units, the new code the Polish alphabet), and
// those ties are counted. The families' list (D4 = P-a) holds every activity of the year once. At the end the
// fingerprint of the database equals the one right after the import: reading changed nothing. `--counts` (step 0 of
// the plan) prints only the shape: years, sizes, the highest values, what the first version would count differently.
//
// The copy lives outside every repo (friendsheet-agents/.claude/rules/personal-data.md) — run this on this computer
// only. It prints numbers, "OK" or "NIEZGODNE" and short fingerprints — never a name — because its output may enter a
// Claude session and goes into the task's Verification. Exit code 0 only when everything agrees.
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/import/polish_day.dart';
import 'package:friendsheet/persons/person_rules.dart';
import 'package:friendsheet/stats/stats_data.dart';
import 'package:friendsheet/stats/stats_rules.dart';

Future<void> main(List<String> args) async {
  if (args.length == 2 && args.first == '--counts') {
    exitCode = await runStatsCounts(File(args.last), stdout) ? 0 : 1;
    return;
  }
  if (args.length == 1) {
    exitCode = await runStatsCheck(File(args.single), stdout) ? 0 : 1;
    return;
  }
  stderr.writeln(
    'usage: dart run tool/stats_check.dart [--counts] <copy.json>',
  );
  exitCode = 64;
}

/// The first version's view of the copy: its records as it read them.
class _Old {
  _Old(FirebaseCopy copy)
    : meetings = copy.meetings,
      fullName = {
        for (final CopyPerson p in copy.persons)
          p.legacyId: (p.lastName == null || p.lastName!.trim().isEmpty)
              ? p.firstName
              : '${p.firstName} ${p.lastName}',
      },
      activityIds = {for (final CopyActivity a in copy.activities) a.legacyId},
      parentOf = {
        for (final CopyActivity a in copy.activities) a.legacyId: a.parentId,
      };

  final List<CopyMeeting> meetings;

  /// person → the first version's `fullName` (kept in memory, never printed).
  final Map<String, String> fullName;
  final Set<String> activityIds;
  final Map<String, String?> parentOf;

  static int yearOf(CopyMeeting m) =>
      int.parse(polishCalendarDay(m.date).substring(0, 4));

  List<int> get years =>
      ({for (final CopyMeeting m in meetings) yearOf(m)}.toList()
        ..sort((a, b) => b.compareTo(a)));

  Iterable<CopyMeeting> inYear(int year) =>
      meetings.where((m) => yearOf(m) == year);

  /// computeInteractionDistribution: person → (current, previous), every participant id counted as listed.
  Map<String, (int, int)> interaction(int year) {
    final Map<String, int> current = {}, previous = {};
    for (final CopyMeeting m in inYear(year)) {
      for (final String p in m.participantIds) {
        current[p] = (current[p] ?? 0) + m.weight;
      }
    }
    for (final CopyMeeting m in inYear(year - 1)) {
      for (final String p in m.participantIds) {
        previous[p] = (previous[p] ?? 0) + m.weight;
      }
    }
    return {
      for (final String p in {...current.keys, ...previous.keys})
        if (fullName.containsKey(p)) p: (current[p] ?? 0, previous[p] ?? 0),
    };
  }

  /// getCumulativeInteractions: every meeting before 1 January of the next year.
  Map<String, (int, int)> cumulative(int year) {
    final Map<String, int> sums = {};
    for (final CopyMeeting m in meetings.where((m) => yearOf(m) <= year)) {
      for (final String p in m.participantIds) {
        sums[p] = (sums[p] ?? 0) + m.weight;
      }
    }
    return {
      for (final MapEntry<String, int> e in sums.entries)
        if (fullName.containsKey(e.key)) e.key: (e.value, 0),
    };
  }

  /// computeActivityBreakdown: each activity of a meeting once (`toSet`).
  Map<String, (int, int)> activities(int year) {
    final Map<String, int> current = {}, previous = {};
    for (final CopyMeeting m in inYear(year)) {
      for (final String a in m.categoryIds.toSet()) {
        current[a] = (current[a] ?? 0) + m.weight;
      }
    }
    for (final CopyMeeting m in inYear(year - 1)) {
      for (final String a in m.categoryIds.toSet()) {
        previous[a] = (previous[a] ?? 0) + m.weight;
      }
    }
    return {
      for (final String a in {...current.keys, ...previous.keys})
        if (activityIds.contains(a)) a: (current[a] ?? 0, previous[a] ?? 0),
    };
  }

  /// computePersonsForActivity: the meetings of [year] holding [activity], every participant id counted as listed.
  Map<String, (int, int)> whoAt(String activity, int year) {
    final Map<String, int> sums = {};
    for (final CopyMeeting m in inYear(
      year,
    ).where((m) => m.categoryIds.contains(activity))) {
      for (final String p in m.participantIds) {
        sums[p] = (sums[p] ?? 0) + m.weight;
      }
    }
    return {
      for (final MapEntry<String, int> e in sums.entries)
        if (fullName.containsKey(e.key)) e.key: (e.value, 0),
    };
  }

  /// The first version's order of people: the value from the highest, then `name.compareTo` (code units).
  List<String> orderPeople(Map<String, (int, int)> rows) =>
      rows.keys.toList()..sort((a, b) {
        final int byValue = rows[b]!.$1.compareTo(rows[a]!.$1);
        return byValue != 0 ? byValue : fullName[a]!.compareTo(fullName[b]!);
      });
}

/// The copy read the first version's way, or null with the reason printed.
Future<_Old?> _readOld(File file, StringSink out) async {
  final CopyReading reading = readFirebaseCopy(
    jsonDecode(await file.readAsString()),
  );
  final FirebaseCopy? copy = reading.copy;
  if (copy == null) {
    out.writeln(
      'NIEZGODNE kopia nie do wczytania: ${reading.problems.length} rodzajów problemów',
    );
    return null;
  }
  return _Old(copy);
}

/// Step 0: the shape of the statistics of the copy in [file], as numbers, to [out]; whether the copy could be read.
Future<bool> runStatsCounts(File file, StringSink out) async {
  final _Old? old = await _readOld(file, out);
  if (old == null) return false;
  final List<int> years = old.years;
  out.writeln(
    'Lata ze spotkaniami: ${years.length} (${years.last}–${years.first}); '
    'spotkań w roku: najmniej ${years.map((y) => old.inYear(y).length).reduce(_min)}, '
    'najwięcej ${years.map((y) => old.inYear(y).length).reduce(_max)}',
  );

  int peopleMax = 0, activitiesMax = 0, valueMax = 0, cumulativeMax = 0;
  int percentMax = 0, percentRows = 0;
  int tieGroups = 0, tieGroupsDiffering = 0;
  for (final int y in years) {
    final Map<String, (int, int)> people = old.interaction(y);
    final Map<String, (int, int)> acts = old.activities(y);
    peopleMax = _max(peopleMax, people.values.where((v) => v.$1 > 0).length);
    activitiesMax = _max(
      activitiesMax,
      acts.values.where((v) => v.$1 > 0).length,
    );
    for (final (int, int) v in [...people.values, ...acts.values]) {
      valueMax = _max(valueMax, v.$1);
      final Change c = change(v.$1, v.$2);
      if (c.kind == ChangeKind.up || c.kind == ChangeKind.down) {
        percentRows++;
        percentMax = _max(percentMax, c.percent);
      }
    }
    for (final (int, int) v in old.cumulative(y).values) {
      cumulativeMax = _max(cumulativeMax, v.$1);
    }
    // Ties of people: the first version's code-unit order against the Polish alphabet (comparePeople keys the full
    // name the same way, then the id — an id tie-break never meets two equal names in one tie here).
    final Map<int, List<String>> byValue = {};
    for (final MapEntry<String, (int, int)> e in people.entries) {
      byValue.putIfAbsent(e.value.$1, () => []).add(e.key);
    }
    for (final List<String> group in byValue.values) {
      if (group.length < 2) continue;
      tieGroups++;
      final List<String> codeUnits = [...group]
        ..sort((a, b) => old.fullName[a]!.compareTo(old.fullName[b]!));
      final List<String> polish = [...group]
        ..sort(
          (a, b) => polishSortKey(
            old.fullName[a]!.trim(),
          ).compareTo(polishSortKey(old.fullName[b]!.trim())),
        );
      if (!_sameOrder(codeUnits, polish)) tieGroupsDiffering++;
    }
  }
  out.writeln(
    'Wiersze w roku: osób najwięcej $peopleMax, aktywności najwięcej $activitiesMax; '
    'najwyższa wartość roczna $valueMax, łączna $cumulativeMax (cyfr: ${'$cumulativeMax'.length})',
  );
  out.writeln(
    'Porównania z procentem: $percentRows, najwyższy procent $percentMax',
  );
  out.writeln(
    'Remisy osób w rankingu rocznym: $tieGroups, w tym o innej kolejności niż w starej: $tieGroupsDiffering',
  );

  int duplicatePeople = 0, duplicateActivities = 0, outsidePeople = 0;
  int outsideActivities = 0, childWithoutParent = 0, noPeople = 0;
  for (final CopyMeeting m in old.meetings) {
    if (m.participantIds.toSet().length != m.participantIds.length) {
      duplicatePeople++;
    }
    if (m.categoryIds.toSet().length != m.categoryIds.length) {
      duplicateActivities++;
    }
    if (m.participantIds.any((p) => !old.fullName.containsKey(p))) {
      outsidePeople++;
    }
    if (m.categoryIds.any((a) => !old.activityIds.contains(a))) {
      outsideActivities++;
    }
    if (m.participantIds.isEmpty) noPeople++;
    if (m.categoryIds.any(
      (a) =>
          old.parentOf[a] != null && !m.categoryIds.contains(old.parentOf[a]),
    )) {
      childWithoutParent++;
    }
  }
  out.writeln(
    'Spotkania: z osobą dwa razy $duplicatePeople, z aktywnością dwa razy $duplicateActivities, '
    'z osobą spoza kopii $outsidePeople, z aktywnością spoza kopii $outsideActivities, '
    'bez osób $noPeople, z podrzędną bez nadrzędnej $childWithoutParent',
  );
  final bool stop =
      duplicatePeople +
          duplicateActivities +
          outsidePeople +
          outsideActivities >
      0;
  out.writeln(
    stop
        ? 'STOP: stara liczyłaby te spotkania inaczej niż nowa baza'
        : 'OK: nic, co stara liczyłaby inaczej niż nowa baza',
  );
  return true;
}

/// The full check of the copy in [file]; whether everything agrees.
Future<bool> runStatsCheck(File file, StringSink out) async {
  final _Old? old = await _readOld(file, out);
  if (old == null) return false;
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  try {
    final InMemoryImportMemory memory = InMemoryImportMemory();
    final ImportReport report = await importCopyFile(db, file, memory: memory);
    if (!report.imported) {
      out.writeln('NIEZGODNE import do bazy w pamięci');
      return false;
    }
    final String afterImport = await memory.fingerprintOf(db);
    final Map<int, String> personLegacy = await _legacy(db, 'persons');
    final Map<int, String> activityLegacy = await _legacy(db, 'activities');
    final Map<String, int> activityByLegacy = {
      for (final MapEntry<int, String> e in activityLegacy.entries)
        e.value: e.key,
    };

    final StatsData data = await readStats(db, today: '2026-12-14');
    bool ok = true;
    void verdict(String what, bool good) {
      out.writeln('${good ? 'OK' : 'NIEZGODNE'} $what');
      ok &= good;
    }

    final List<int> years = old.years;
    verdict(
      'lata: ${years.length}, liczba spotkań w każdym roku',
      _sameOrder(
            years.map((y) => '$y').toList(),
            data.years.map((y) => '${y.year}').toList(),
          ) &&
          years.every((y) => old.inYear(y).length == data.meetingsIn(y)),
    );

    int listsYearly = 0, listsCumulative = 0, listsActivities = 0, listsWho = 0;
    int rows = 0, badYearly = 0, badCumulative = 0, badActivities = 0;
    int badWho = 0, badOrder = 0, tiesOrderedOtherwise = 0, badFamilies = 0;
    for (final int y in years) {
      for (final bool cumulative in [false, true]) {
        final Map<String, (int, int)> want = cumulative
            ? old.cumulative(y)
            : old.interaction(y);
        final List<StatsEntry> got = data.interactions(
          y,
          cumulative: cumulative,
        );
        rows += got.length;
        if (cumulative) {
          listsCumulative++;
        } else {
          listsYearly++;
        }
        if (!_sameRows(want, got, personLegacy)) {
          cumulative ? badCumulative++ : badYearly++;
        }
        if (!_byValue(got)) badOrder++;
        final List<String> oldOrder = old.orderPeople(want);
        final List<String> newOrder = [
          for (final e in got) personLegacy[e.id]!,
        ];
        if (!_sameOrder(oldOrder, newOrder)) tiesOrderedOtherwise++;
      }

      final Map<String, (int, int)> wantActs = old.activities(y);
      final List<StatsEntry> gotActs = ranking(
        data.activityYears,
        y,
        cumulative: false,
        tie: data.compareActivities,
        previousBreaksTies: true,
      );
      listsActivities++;
      rows += gotActs.length;
      if (!_sameRows(wantActs, gotActs, activityLegacy)) badActivities++;
      if (!_byValue(gotActs)) badOrder++;
      final List<ActivityRanked> families = data.activityRows(y);
      final List<int> realIds = [
        for (final ActivityRanked r in families)
          if (r.entry.value > 0 || r.entry.previous > 0) r.entry.id,
      ];
      if (realIds.length != gotActs.length ||
          realIds.toSet().length != realIds.length ||
          !realIds.toSet().containsAll(gotActs.map((e) => e.id))) {
        badFamilies++;
      }

      for (final String activity in old.activityIds) {
        final WhoAt who = await readWhoAt(db, activityByLegacy[activity]!);
        final List<StatsEntry> got = who.rows(y, tie: data.comparePersons);
        final Map<String, (int, int)> want = old.whoAt(activity, y);
        listsWho++;
        rows += got.length;
        if (!_sameRows(want, got, personLegacy)) badWho++;
        if (!_byValue(got)) badOrder++;
        final int meetingsWithIt = old
            .inYear(y)
            .where((m) => m.categoryIds.contains(activity))
            .length;
        if ((who.meetingsByYear[y] ?? 0) != meetingsWithIt) badWho++;
      }
    }
    out.writeln(
      'Porównane listy: rocznych $listsYearly, łącznych $listsCumulative, aktywności $listsActivities, '
      '„kto przy” $listsWho; wierszy $rows',
    );
    verdict(
      'rozkład roczny (osoba, wartość, poprzedni rok): niezgodnych list $badYearly',
      badYearly == 0,
    );
    verdict(
      'rozkład łączny: niezgodnych list $badCumulative',
      badCumulative == 0,
    );
    verdict(
      'podział aktywności: niezgodnych list $badActivities',
      badActivities == 0,
    );
    verdict(
      '„kto przy” i liczba spotkań aktywności: niezgodnych $badWho',
      badWho == 0,
    );
    verdict('kolejność po wartości: niezgodnych list $badOrder', badOrder == 0);
    verdict(
      'rodziny aktywności (P-a): każda aktywność roku raz, niezgodnych lat $badFamilies',
      badFamilies == 0,
    );
    out.writeln(
      'Listy osób z remisem ułożonym inaczej niż w starej (polski alfabet zamiast kodów znaków): $tiesOrderedOtherwise',
    );

    final String afterReading = await memory.fingerprintOf(db);
    verdict(
      'odczyt nic nie zmienił: odcisk ${afterReading.substring(0, 16)} = odcisk po imporcie',
      afterReading == afterImport,
    );
    return ok;
  } finally {
    await db.close();
  }
}

Future<Map<int, String>> _legacy(FriendsheetDatabase db, String table) async =>
    {
      for (final QueryRow r
          in await db
              .customSelect(
                'SELECT id, legacy_id FROM $table WHERE legacy_id IS NOT NULL',
              )
              .get())
        r.read<int>('id'): r.read<String>('legacy_id'),
    };

/// The same rows — the same ids with the same value and year before — on both sides.
bool _sameRows(
  Map<String, (int, int)> want,
  List<StatsEntry> got,
  Map<int, String> legacyOf,
) {
  if (want.length != got.length) return false;
  for (final StatsEntry e in got) {
    final (int, int)? w = want[legacyOf[e.id]];
    if (w == null || w.$1 != e.value || w.$2 != e.previous) return false;
  }
  return true;
}

/// The values never grow down the list.
bool _byValue(List<StatsEntry> rows) {
  for (int i = 1; i < rows.length; i++) {
    if (rows[i].value > rows[i - 1].value) return false;
  }
  return true;
}

bool _sameOrder(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

int _min(int a, int b) => a < b ? a : b;
int _max(int a, int b) => a > b ? a : b;
