// The "Dotyka danych" gate of ISSUE-014 on a PC, with the app's own code:
//
//   dart run tool/activity_check.dart <path to firebase-konto.json>
//
// Imports the copy into a database in memory (no file with the data is ever written), then: every activity that can be
// merged (no children) merged into two targets — one already in some of its meetings, one a child of another family
// (D2 = a: its parent comes along) — each time the target's meetings are the union, no meeting is left without an
// activity, the places have no gap, the rest of the journal is untouched, and after "Cofnij" the fingerprint of before;
// every activity that can be deleted (no meetings, no children — D1 = a) deleted and put back, the same fingerprint.
// On samples: a name, an icon and a parent corrected, a group's icon changed, a top-level activity and a child added —
// each changes only its own row; a repeated name and a parent for an activity with children refused without a change;
// the import refuses after each kind of change and goes on after "Cofnij". It counts the tree (top level, children,
// not to be picked, without meetings), the icon keys the map does not know (activities and groups) and the repeated
// names. The copy lives outside every repo (friendsheet-agents/.claude/rules/personal-data.md) — run this on this
// computer only. It prints numbers, "OK" or "NIEZGODNE" and short fingerprints — never a name — because its output may
// enter a Claude session and goes into the task's Verification. Exit code 0 only when everything agrees.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:friendsheet/activities/activity_keys.dart';
import 'package:friendsheet/activities/activity_writer.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/groups/group_writer.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/meetings/search.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/activity_check.dart <copy.json>');
    exitCode = 64;
    return;
  }
  exitCode = await runActivityCheck(File(args.single), stdout) ? 0 : 1;
}

/// A fixed moment for every change, so a run is the same each time.
final DateTime _at = DateTime.utc(2026, 12, 18, 12);

/// Made-up names for the added and renamed activities — never a word of the copy.
const String _testTop = 'Wymyślona aktywność sprawdzająca';
const String _testChild = 'Zmyślona podrzędna sprawdzająca';
const String _testRename = 'Testowa aktywność po poprawce';

/// Runs the whole check on [file], writing the report to [out]; whether everything agrees.
Future<bool> runActivityCheck(File file, StringSink out) async {
  bool ok = true;
  bool check(String what, bool passed) {
    out.writeln('${passed ? 'OK      ' : 'NIEZGODNE'} $what');
    ok &= passed;
    return passed;
  }

  final String sourceBefore = await _sha256(file);
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  final InMemoryImportMemory memory = InMemoryImportMemory();
  Future<bool> refuses(String before, {int? madeHere}) async {
    final ImportReport r = await importCopyFile(db, file, memory: memory);
    final String expected = madeHere == null
        ? changedHereMessage
        : madeHereMessage(madeHere);
    return !r.imported &&
        r.problems.any((p) => p.message == expected) &&
        await memory.fingerprintOf(db) == before;
  }

  Future<bool> passes(String start) async {
    final ImportReport r = await importCopyFile(db, file, memory: memory);
    return r.imported && await memory.fingerprintOf(db) == start;
  }

  try {
    final ImportReport report = await importCopyFile(db, file, memory: memory);
    if (!check('import do bazy w pamięci', report.imported)) {
      for (final ImportProblem p in report.problems) {
        out.writeln('  $p');
      }
      return false;
    }
    final String start = await memory.fingerprintOf(db);
    out.writeln('Odcisk po imporcie: ${start.substring(0, 16)}');

    // ---- Numbers only: the tree, the keys, the names.
    final int all = await _n(db, 'SELECT COUNT(*) FROM activities');
    out.writeln(
      'Aktywności: $all · pierwszy poziom: '
      '${await _n(db, 'SELECT COUNT(*) FROM activities WHERE parent_id IS NULL')} · podrzędne: '
      '${await _n(db, 'SELECT COUNT(*) FROM activities WHERE parent_id IS NOT NULL')} · '
      'nadrzędne z podrzędnymi: '
      '${await _n(db, 'SELECT COUNT(DISTINCT parent_id) FROM activities WHERE parent_id IS NOT NULL')} · '
      'nie do wyboru: ${await _n(db, 'SELECT COUNT(*) FROM activities WHERE is_selectable = 0')} · '
      'bez spotkań: ${await _n(db, 'SELECT COUNT(*) FROM activities a WHERE NOT EXISTS (SELECT 1 FROM meeting_activities l WHERE l.activity_id = a.id)')}',
    );
    final List<String> activityKeys = [
      for (final r
          in await db.customSelect('SELECT icon FROM activities').get())
        r.read<String>('icon'),
    ];
    final List<String?> groupKeys = [
      for (final r
          in await db.customSelect('SELECT icon FROM friend_groups').get())
        r.readNullable<String>('icon'),
    ];
    final Iterable<String> unknown = activityKeys.where(
      (k) => !isKnownIconKey(k),
    );
    final Iterable<String> unknownGroups = groupKeys.whereType<String>().where(
      (k) => k.isNotEmpty && !isKnownIconKey(k),
    );
    out.writeln(
      'Klucze ikon: aktywności — ${activityKeys.toSet().length} różnych, nieznanych mapie: '
      '${unknown.length} aktywności (${unknown.toSet().length} kluczy) · grupy — bez klucza: '
      '${groupKeys.where((k) => k == null || k.isEmpty).length}, nieznanych mapie: ${unknownGroups.length}',
    );
    final Map<String, int> byName = {};
    for (final r
        in await db.customSelect('SELECT name FROM activities').get()) {
      final String key = foldPolish(r.read<String>('name').trim());
      byName[key] = (byName[key] ?? 0) + 1;
    }
    final Iterable<int> repeated = byName.values.where((n) => n > 1);
    out.writeln(
      'Nazwy aktywności powtórzone (bez wielkości liter i polskich znaków): ${repeated.length} nazw, '
      '${repeated.fold(0, (a, b) => a + b)} aktywności',
    );
    check(
      'drzewo ma dwa poziomy (żadna nadrzędna nie jest podrzędną)',
      await _n(
            db,
            'SELECT COUNT(*) FROM activities c JOIN activities p ON p.id = c.parent_id WHERE p.parent_id IS NOT NULL',
          ) ==
          0,
    );
    final int bare = await _bareMeetings(db);
    out.writeln('Spotkania bez aktywności po imporcie: $bare');
    check(
      'miejsca aktywności w spotkaniach po imporcie bez dziur',
      await _gaps(db) == 0,
    );

    // ---- 1. Every activity without children merged into two targets and put back.
    final List<int> sources = await _ids(
      db,
      'SELECT id FROM activities a WHERE NOT EXISTS (SELECT 1 FROM activities c WHERE c.parent_id = a.id) ORDER BY id',
    );
    int merges = 0, wrongUnion = 0, wrongBare = 0, wrongGaps = 0, wrongRest = 0;
    int wrongBack = 0, parentsAdded = 0;
    final Stopwatch clock = Stopwatch()..start();
    bool refusedAfterMerge = false, passedAfterMerge = false;
    for (final int source in sources) {
      for (final int? target in [
        await _together(db, source),
        await _otherFamily(db, source),
      ]) {
        if (target == null) continue;
        final List<int> affected = await _ids(
          db,
          'SELECT meeting_id FROM meeting_activities WHERE activity_id = $source ORDER BY meeting_id',
        );
        final String inAffected = affected.isEmpty ? '-1' : affected.join(',');
        final Set<int> union = {...await _holding(db, target), ...affected};
        final String rest = await _allBut(db, {
          'meeting_activities': 'meeting_id IN ($inAffected)',
          'meetings': 'id IN ($inAffected)',
          'activities': 'id = $source',
        });
        final int? targetParent = await _parentOf(db, target);
        final int lackingParent = targetParent == null
            ? 0
            : await _n(
                db,
                'SELECT COUNT(*) FROM meeting_activities s WHERE s.activity_id = $source '
                'AND NOT EXISTS (SELECT 1 FROM meeting_activities t WHERE t.meeting_id = s.meeting_id AND t.activity_id = $target) '
                'AND NOT EXISTS (SELECT 1 FROM meeting_activities p WHERE p.meeting_id = s.meeting_id AND p.activity_id = $targetParent)',
              );
        final MergeSnapshot taken = await mergeActivity(
          db,
          source,
          target,
          now: _at,
        );
        merges++;
        parentsAdded += lackingParent;
        final Set<int> holding = (await _holding(db, target)).toSet();
        if (holding.length != union.length || !holding.containsAll(union)) {
          wrongUnion++;
        }
        if (await _bareMeetings(db) != bare) wrongBare++;
        if (await _gaps(db) != 0) wrongGaps++;
        if (await _n(
                  db,
                  'SELECT COUNT(*) FROM activities WHERE id = $source',
                ) !=
                0 ||
            await _allBut(db, {
                  'meeting_activities': 'meeting_id IN ($inAffected)',
                  'meetings': 'id IN ($inAffected)',
                  'activities': 'id = $source',
                }) !=
                rest) {
          wrongRest++;
        }
        if (!refusedAfterMerge) {
          refusedAfterMerge = true;
          check(
            'import po scaleniu odmawia i nic nie zmienia',
            await refuses(await memory.fingerprintOf(db)),
          );
        }
        await restoreMerge(db, taken);
        if (await memory.fingerprintOf(db) != start) wrongBack++;
        if (!passedAfterMerge) {
          passedAfterMerge = true;
          check('import po „Cofnij” scalenia przechodzi', await passes(start));
        }
      }
    }
    out.writeln(
      'Scalenia: $merges (źródeł ${sources.length}), spotkań z dopisaną nadrzędną celu: $parentsAdded, '
      '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
    );
    check(
      'spotkania celu = suma spotkań celu i źródła: ${merges - wrongUnion} z $merges',
      wrongUnion == 0,
    );
    check(
      'żadne spotkanie nie zostało bez aktywności: ${merges - wrongBare} z $merges',
      wrongBare == 0,
    );
    check(
      'miejsca bez dziur po scaleniu: ${merges - wrongGaps} z $merges',
      wrongGaps == 0,
    );
    check(
      'źródło znika, reszta dziennika bez zmian: ${merges - wrongRest} z $merges',
      wrongRest == 0,
    );
    check(
      '„Cofnij” scalenia → ten sam odcisk: ${merges - wrongBack} z $merges',
      wrongBack == 0,
    );

    // ---- 2. Every activity without meetings and children deleted and put back.
    final List<int> deletable = await _ids(
      db,
      'SELECT id FROM activities a WHERE NOT EXISTS (SELECT 1 FROM activities c WHERE c.parent_id = a.id) '
      'AND NOT EXISTS (SELECT 1 FROM meeting_activities l WHERE l.activity_id = a.id) ORDER BY id',
    );
    int wrongDelete = 0, wrongDeleteBack = 0;
    for (int k = 0; k < deletable.length; k++) {
      final int id = deletable[k];
      final String others = await _allBut(db, {'activities': 'id = $id'});
      final ActivitySnapshot taken = await deleteActivity(db, id);
      if (await _n(db, 'SELECT COUNT(*) FROM activities WHERE id = $id') != 0 ||
          await _allBut(db, {'activities': 'id = $id'}) != others) {
        wrongDelete++;
      }
      if (k == 0) {
        check(
          'import po usunięciu odmawia i nic nie zmienia',
          await refuses(await memory.fingerprintOf(db)),
        );
      }
      await restoreActivity(db, taken);
      if (await memory.fingerprintOf(db) != start) wrongDeleteBack++;
    }
    out.writeln('Usunięte i przywrócone: ${deletable.length}');
    check(
      'usunięcie zabiera tylko ten wiersz: ${deletable.length - wrongDelete} z ${deletable.length}',
      wrongDelete == 0,
    );
    check(
      '„Cofnij” usunięcia → ten sam odcisk: ${deletable.length - wrongDeleteBack} z ${deletable.length}',
      wrongDeleteBack == 0,
    );
    if (deletable.isNotEmpty) {
      check('import po „Cofnij” usunięcia przechodzi', await passes(start));
    }
    // An activity with meetings is refused, nothing changes.
    final List<int> used = await _ids(
      db,
      'SELECT activity_id FROM meeting_activities GROUP BY activity_id ORDER BY activity_id LIMIT 1',
    );
    if (used.isNotEmpty) {
      bool refused = false;
      try {
        await deleteActivity(db, used.single);
      } on ActivityRejected {
        refused = true;
      }
      check(
        'usunięcie aktywności ze spotkaniami odrzucone, nic się nie zmienia',
        refused && await memory.fingerprintOf(db) == start,
      );
    }

    // ---- 3. Samples — they stay changed; the import refuses after each kind.
    final List<int> tops = await _ids(
      db,
      'SELECT id FROM activities WHERE parent_id IS NULL ORDER BY id',
    );
    final List<int> children = await _ids(
      db,
      'SELECT id FROM activities WHERE parent_id IS NOT NULL ORDER BY id',
    );
    // A stored name as it is writes nothing.
    if (tops.isNotEmpty) {
      final Activity a = await _row(db, tops.first);
      check(
        'poprawka bez zmian niczego nie zapisuje',
        !await updateActivity(
              db,
              a.id,
              name: a.name,
              icon: a.icon,
              parentId: a.parentId,
            ) &&
            await memory.fingerprintOf(db) == start,
      );
    }
    // A name, then an icon, then a parent: only the one column of the one row.
    Future<bool> onlyColumn(
      int id,
      String column,
      Future<void> Function() change,
    ) async {
      final String others = await _allBut(db, {'activities': 'id = $id'});
      final String kept = await _digest(
        db,
        'SELECT ${_columns.where((c) => c != column).join(', ')} FROM activities WHERE id = $id',
      );
      final String was = await _digest(
        db,
        'SELECT $column FROM activities WHERE id = $id',
      );
      await change();
      return await _allBut(db, {'activities': 'id = $id'}) == others &&
          await _digest(
                db,
                'SELECT ${_columns.where((c) => c != column).join(', ')} FROM activities WHERE id = $id',
              ) ==
              kept &&
          await _digest(db, 'SELECT $column FROM activities WHERE id = $id') !=
              was;
    }

    if (children.isNotEmpty) {
      final Activity a = await _row(db, children.first);
      check(
        'poprawka nazwy zmienia tylko nazwę',
        await onlyColumn(
          a.id,
          'name',
          () => updateActivity(
            db,
            a.id,
            name: _testRename,
            icon: a.icon,
            parentId: a.parentId,
          ),
        ),
      );
      check(
        'import po poprawce nazwy odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
      final Activity renamed = await _row(db, a.id);
      final String newIcon = renamed.icon == 'walk' ? 'coffee' : 'walk';
      check(
        'poprawka ikony zmienia tylko ikonę',
        await onlyColumn(
          a.id,
          'icon',
          () => updateActivity(
            db,
            a.id,
            name: renamed.name,
            icon: newIcon,
            parentId: renamed.parentId,
          ),
        ),
      );
      final int? otherTop = [
        for (final int t in tops)
          if (t != renamed.parentId) t,
      ].firstOrNull;
      if (otherTop != null) {
        final int meetingsBefore = await _n(
          db,
          'SELECT COUNT(*) FROM meeting_activities',
        );
        check(
          'zmiana nadrzędnej zmienia tylko nadrzędną, spotkania bez zmian (D3 = a)',
          await onlyColumn(
                a.id,
                'parent_id',
                () => updateActivity(
                  db,
                  a.id,
                  name: renamed.name,
                  icon: newIcon,
                  parentId: otherTop,
                ),
              ) &&
              await _n(db, 'SELECT COUNT(*) FROM meeting_activities') ==
                  meetingsBefore,
        );
      }
      // A repeated name — case and Polish letters aside — refused without a change.
      final String before = await memory.fingerprintOf(db);
      bool rejected = false;
      try {
        await createActivity(db, '  ${_testRename.toUpperCase()} ', now: _at);
      } on ActivityRejected {
        rejected = true;
      }
      check(
        'nazwa innej aktywności (inna wielkość liter) odrzucona, nic się nie zmienia',
        rejected && await memory.fingerprintOf(db) == before,
      );
    }
    // Read now: the parent changed above may have left its old parent without children.
    final List<int> withChildren = await _ids(
      db,
      'SELECT DISTINCT parent_id FROM activities WHERE parent_id IS NOT NULL ORDER BY parent_id',
    );
    final List<int> otherTops = [
      for (final int t in tops)
        if (withChildren.isNotEmpty && t != withChildren.first) t,
    ];
    if (withChildren.isNotEmpty && otherTops.isNotEmpty) {
      final Activity p = await _row(db, withChildren.first);
      final String before = await memory.fingerprintOf(db);
      bool rejected = false;
      try {
        await updateActivity(
          db,
          p.id,
          name: p.name,
          icon: p.icon,
          parentId: otherTops.first,
        );
      } on ActivityRejected {
        rejected = true;
      }
      check(
        'aktywność z podrzędnymi nie dostaje nadrzędnej, nic się nie zmienia',
        rejected && await memory.fingerprintOf(db) == before,
      );
    }
    // A group's icon: only that column.
    final List<int> groups = await _ids(
      db,
      'SELECT id FROM friend_groups ORDER BY id LIMIT 1',
    );
    if (groups.isNotEmpty) {
      final int g = groups.single;
      final String others = await _allBut(db, {'friend_groups': 'id = $g'});
      final String kept = await _digest(
        db,
        'SELECT id, legacy_id, name, created_at FROM friend_groups WHERE id = $g',
      );
      final String name =
          (await db
                  .customSelect('SELECT name FROM friend_groups WHERE id = $g')
                  .getSingle())
              .read<String>('name');
      final String? icon =
          (await db
                  .customSelect('SELECT icon FROM friend_groups WHERE id = $g')
                  .getSingle())
              .readNullable<String>('icon');
      await updateGroup(db, g, name, icon: icon == 'game' ? 'party' : 'game');
      check(
        'zmiana ikony grupy zmienia tylko ikonę',
        await _allBut(db, {'friend_groups': 'id = $g'}) == others &&
            await _digest(
                  db,
                  'SELECT id, legacy_id, name, created_at FROM friend_groups WHERE id = $g',
                ) ==
                kept,
      );
      check(
        'import po zmianie ikony grupy odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
    }
    // A top-level activity and a child added: only their rows.
    final String everything = await _allBut(db, const {});
    final int top = await createActivity(db, _testTop, now: _at);
    final int child = await createActivity(
      db,
      _testChild,
      icon: 'walk',
      parentId: top,
      now: _at,
    );
    check(
      'dodanie aktywności i podrzędnej dopisuje tylko ich wiersze (do wyboru, bez legacy_id)',
      await _allBut(db, {'activities': 'id IN ($top, $child)'}) == everything &&
          await _n(
                db,
                'SELECT COUNT(*) FROM activities WHERE id IN ($top, $child) AND legacy_id IS NULL AND is_selectable = 1',
              ) ==
              2,
    );
    check(
      'import po dodaniu aktywności odmawia (wpisy spoza kopii) i nic nie zmienia',
      await refuses(await memory.fingerprintOf(db), madeHere: 2),
    );
    check(
      'drzewo ma dwa poziomy na koniec',
      await _n(
            db,
            'SELECT COUNT(*) FROM activities c JOIN activities p ON p.id = c.parent_id WHERE p.parent_id IS NOT NULL',
          ) ==
          0,
    );
    check('miejsca aktywności bez dziur na koniec', await _gaps(db) == 0);
    check(
      'spotkań bez aktywności tyle co po imporcie',
      await _bareMeetings(db) == bare,
    );
  } finally {
    await db.close();
  }

  final String sourceAfter = await _sha256(file);
  check('plik kopii nietknięty', sourceBefore == sourceAfter);
  return ok;
}

const List<String> _columns = [
  'id',
  'legacy_id',
  'name',
  'icon',
  'parent_id',
  'is_selectable',
  'created_at',
];

/// The activity most often at a meeting together with [source] — its parent only when there is no other. Null when it
/// is at no meeting with another activity.
Future<int?> _together(FriendsheetDatabase db, int source) async {
  final int? parent = await _parentOf(db, source);
  final List<int> found = await _ids(
    db,
    'SELECT t.activity_id FROM meeting_activities s JOIN meeting_activities t '
    'ON t.meeting_id = s.meeting_id AND t.activity_id != s.activity_id '
    'WHERE s.activity_id = $source GROUP BY t.activity_id '
    'ORDER BY (t.activity_id = ${parent ?? -1}), COUNT(*) DESC, t.activity_id LIMIT 1',
  );
  return found.isEmpty ? null : found.single;
}

/// The first child of another family than [source]'s (D2: its parent comes along), not [source] itself.
Future<int?> _otherFamily(FriendsheetDatabase db, int source) async {
  final int? parent = await _parentOf(db, source);
  final List<int> found = await _ids(
    db,
    'SELECT id FROM activities WHERE parent_id IS NOT NULL AND id != $source '
    '${parent == null ? '' : 'AND parent_id != $parent '}ORDER BY id LIMIT 1',
  );
  return found.isEmpty ? null : found.single;
}

Future<int?> _parentOf(FriendsheetDatabase db, int id) async =>
    (await db
            .customSelect('SELECT parent_id FROM activities WHERE id = $id')
            .getSingle())
        .readNullable<int>('parent_id');

Future<Activity> _row(FriendsheetDatabase db, int id) =>
    (db.select(db.activities)..where((a) => a.id.equals(id))).getSingle();

Future<List<int>> _holding(FriendsheetDatabase db, int activity) => _ids(
  db,
  'SELECT meeting_id FROM meeting_activities WHERE activity_id = $activity',
);

/// Meetings with no activity at all.
Future<int> _bareMeetings(FriendsheetDatabase db) => _n(
  db,
  'SELECT COUNT(*) FROM meetings m WHERE NOT EXISTS (SELECT 1 FROM meeting_activities l WHERE l.meeting_id = m.id)',
);

/// Meetings whose activities do not stand at 0, 1, 2….
Future<int> _gaps(FriendsheetDatabase db) async {
  final List<QueryRow> rows = await db
      .customSelect(
        'SELECT meeting_id, COUNT(*) AS n, MIN(position) AS lo, MAX(position) AS hi, '
        'COUNT(DISTINCT position) AS d FROM meeting_activities GROUP BY meeting_id',
      )
      .get();
  return rows
      .where(
        (r) =>
            r.read<int>('lo') != 0 ||
            r.read<int>('hi') != r.read<int>('n') - 1 ||
            r.read<int>('d') != r.read<int>('n'),
      )
      .length;
}

Future<List<int>> _ids(FriendsheetDatabase db, String sql) async => [
  for (final r in await db.customSelect(sql).get())
    r.data.values.single! as int,
];

/// A digest of every table whole, but each table in [but] without the rows matching its condition.
Future<String> _allBut(FriendsheetDatabase db, Map<String, String> but) async {
  final List<String> parts = [];
  for (final String t in await _tables(db)) {
    final String? where = but[t];
    parts.add(
      await _digest(
        db,
        where == null
            ? 'SELECT * FROM $t'
            : 'SELECT * FROM $t WHERE NOT ($where)',
      ),
    );
  }
  return parts.join('|');
}

Future<List<String>> _tables(FriendsheetDatabase db) async => [
  for (final r
      in await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
          )
          .get())
    r.read<String>('name'),
];

/// SHA-256 of the rows [sql] returns, in a fixed order — never printed whole, never with a value.
Future<String> _digest(FriendsheetDatabase db, String sql) async {
  final List<QueryRow> rows = await db.customSelect(sql).get();
  final List<String> lines = [
    for (final r in rows) jsonEncode(r.data.map((k, v) => MapEntry(k, '$v'))),
  ]..sort();
  return sha256.convert(utf8.encode(lines.join('\n'))).toString();
}

Future<int> _n(FriendsheetDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).data.values.single! as int;

Future<String> _sha256(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();
