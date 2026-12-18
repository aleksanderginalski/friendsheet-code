// The "Dotyka danych" gate of ISSUE-013 on a PC, with the app's own code:
//
//   dart run tool/pair_group_check.dart <path to firebase-konto.json>
//
// Imports the copy into a database in memory (no file with the data is ever written), then: every pair unlinked and
// put back with "Cofnij", every membership taken away and put back — from the group (#G9) and from the person (#R16) —,
// every group deleted and put back; each time the fingerprint of before, and after the change the rest of the journal
// untouched and the places in the group without a gap. On samples: two people without a pair linked and the link
// undone, a person in a pair (in either column) refused without a change, a person added to a group, a group renamed
// and founded — each changes only its own rows; the import refuses after each kind of change and goes on after
// "Cofnij". It counts the group names that repeat (D5) and the people in more than one pair. The copy lives outside
// every repo (friendsheet-agents/.claude/rules/personal-data.md) — run this on this computer only. It prints numbers,
// "OK" or "NIEZGODNE" and short fingerprints — never a name — because its output may enter a Claude session and goes
// into the task's Verification. Exit code 0 only when everything agrees.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/groups/group_writer.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/meetings/search.dart';
import 'package:friendsheet/persons/pair_writer.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/pair_group_check.dart <copy.json>');
    exitCode = 64;
    return;
  }
  exitCode = await runPairGroupCheck(File(args.single), stdout) ? 0 : 1;
}

/// A fixed moment for every change, so a run is the same each time.
final DateTime _at = DateTime.utc(2026, 12, 17, 12);

/// Made-up names for the founded and renamed groups — never a word of the copy.
const String _testGroup = 'Wymyślona grupa sprawdzająca';
const String _testRename = 'Testowa grupa po poprawce';

/// Runs the whole check on [file], writing the report to [out]; whether everything agrees.
Future<bool> runPairGroupCheck(File file, StringSink out) async {
  bool ok = true;
  bool check(String what, bool passed) {
    out.writeln('${passed ? 'OK      ' : 'NIEZGODNE'} $what');
    ok &= passed;
    return passed;
  }

  final String sourceBefore = await _sha256(file);
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  final InMemoryImportMemory memory = InMemoryImportMemory();
  // The refusal for a change made here; with [madeHere] — records no copy holds (a group founded here), its own sentence.
  Future<bool> refuses(String before, {int? madeHere}) async {
    final ImportReport r = await importCopyFile(db, file, memory: memory);
    final String expected = madeHere == null
        ? changedHereMessage
        : madeHereMessage(madeHere);
    return !r.imported &&
        r.problems.any((p) => p.message == expected) &&
        await memory.fingerprintOf(db) == before;
  }

  // After "Cofnij": the import goes on and leaves the fingerprint of the import.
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
    out.writeln(
      'Pary: ${await _n(db, 'SELECT COUNT(*) FROM pairs')} · grupy: '
      '${await _n(db, 'SELECT COUNT(*) FROM friend_groups')} · członkostwa: '
      '${await _n(db, 'SELECT COUNT(*) FROM group_members')} · pustych grup: '
      '${await _n(db, 'SELECT COUNT(*) FROM friend_groups g WHERE NOT EXISTS (SELECT 1 FROM group_members m WHERE m.group_id = g.id)')}',
    );
    check(
      'miejsca w grupach po imporcie: 0, 1, 2… bez dziur w każdej grupie',
      await _gaps(db) == 0,
    );
    check(
      'nikt nie jest w dwóch parach (obie kolumny)',
      await _inTwoPairs(db) == 0,
    );

    // ---- D5: group names that repeat, case and Polish letters aside — numbers only.
    final Map<String, int> byName = {};
    for (final r
        in await db.customSelect('SELECT name FROM friend_groups').get()) {
      final String key = foldPolish(r.read<String>('name').trim());
      byName[key] = (byName[key] ?? 0) + 1;
    }
    final Iterable<int> repeated = byName.values.where((n) => n > 1);
    out.writeln(
      'Nazwy grup powtórzone (bez wielkości liter i polskich znaków): ${repeated.length} nazw, '
      '${repeated.fold(0, (a, b) => a + b)} grup',
    );

    // ---- 1. Every pair unlinked and put back.
    final List<int> pairs = await _ids(db, 'SELECT id FROM pairs ORDER BY id');
    int wrongUnlink = 0, wrongPairBack = 0;
    final Stopwatch clock = Stopwatch()..start();
    for (final int id in pairs) {
      // Topics aside: since ISSUE-015 unlinking also removes the topic copies made at linking (tool/topic_check.dart).
      const Map<String, String> topics = {'topics': '1', 'topic_persons': '1'};
      final String others = await _allBut(db, {'pairs': 'id = $id', ...topics});
      final PairSnapshot taken = await unlinkPair(db, id);
      if (await _n(db, 'SELECT COUNT(*) FROM pairs WHERE id = $id') != 0 ||
          await _allBut(db, {'pairs': 'id = $id', ...topics}) != others) {
        wrongUnlink++;
      }
      await restorePair(db, taken);
      if (await memory.fingerprintOf(db) != start) wrongPairBack++;
    }
    out.writeln(
      'Pary rozłączone i przywrócone: ${pairs.length}, '
      '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
    );
    check(
      'rozłączenie zabiera wiersz pary i nic poza tematami (osoby i spotkania zostają): '
      '${pairs.length - wrongUnlink} z ${pairs.length}',
      wrongUnlink == 0,
    );
    check(
      '„Cofnij” rozłączenia → ten sam odcisk (ten sam id i chwila połączenia): '
      '${pairs.length - wrongPairBack} z ${pairs.length}',
      wrongPairBack == 0,
    );

    // ---- 2. Every membership taken away and put back — from the group and from the person.
    final List<({int group, int person})> memberships = [
      for (final r
          in await db
              .customSelect(
                'SELECT group_id, person_id FROM group_members ORDER BY group_id, position',
              )
              .get())
        (group: r.read<int>('group_id'), person: r.read<int>('person_id')),
    ];
    int wrongTake = 0, wrongOthers = 0, wrongBack = 0;
    int wrongTakeP = 0, wrongBackP = 0;
    clock.reset();
    for (final m in memberships) {
      final List<int> before = await _members(db, m.group);
      final List<int> rest = [
        for (final int p in before)
          if (p != m.person) p,
      ];
      final String others = await _allBut(db, {
        'group_members': 'group_id = ${m.group}',
      });
      // From the group (#G9).
      final MembersSnapshot? taken = await setMembers(db, {m.group: rest});
      if (taken == null ||
          !_same(await _members(db, m.group), rest) ||
          await _gaps(db, group: m.group) != 0) {
        wrongTake++;
      }
      if (await _allBut(db, {'group_members': 'group_id = ${m.group}'}) !=
          others) {
        wrongOthers++;
      }
      if (taken != null) await restoreMembers(db, taken);
      if (await memory.fingerprintOf(db) != start) wrongBack++;
      // From the person (#R16): every group of theirs but this one.
      final Set<int> groups = {
        for (final int g in await _ids(
          db,
          'SELECT group_id FROM group_members WHERE person_id = ${m.person}',
        ))
          if (g != m.group) g,
      };
      final MembersSnapshot? takenP = await setPersonGroups(
        db,
        m.person,
        groups,
      );
      if (takenP == null ||
          !_same(await _members(db, m.group), rest) ||
          await _gaps(db, group: m.group) != 0 ||
          await _allBut(db, {'group_members': 'group_id = ${m.group}'}) !=
              others) {
        wrongTakeP++;
      }
      if (takenP != null) await restoreMembers(db, takenP);
      if (await memory.fingerprintOf(db) != start) wrongBackP++;
    }
    final int n = memberships.length;
    out.writeln(
      'Członkostwa zabrane i przywrócone: $n z grupy i $n z osoby, '
      '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
    );
    check(
      'zabranie z grupy: reszta w tej samej kolejności, miejsca bez dziur: ${n - wrongTake} z $n',
      wrongTake == 0,
    );
    check(
      'zabranie nie zmienia niczego poza tą grupą: ${n - wrongOthers} z $n',
      wrongOthers == 0,
    );
    check(
      '„Cofnij” składu → ten sam odcisk: ${n - wrongBack} z $n',
      wrongBack == 0,
    );
    check(
      'zabranie z ekranu osoby — to samo, tylko ta grupa: ${n - wrongTakeP} z $n',
      wrongTakeP == 0,
    );
    check(
      '„Cofnij” grup osoby → ten sam odcisk: ${n - wrongBackP} z $n',
      wrongBackP == 0,
    );

    // ---- 3. Every group deleted and put back.
    final List<int> groups = await _ids(
      db,
      'SELECT id FROM friend_groups ORDER BY id',
    );
    int wrongDelete = 0, wrongGroupBack = 0;
    for (final int id in groups) {
      final String others = await _allBut(db, {
        'friend_groups': 'id = $id',
        'group_members': 'group_id = $id',
      });
      final GroupSnapshot taken = await deleteGroup(db, id);
      if (await _n(db, 'SELECT COUNT(*) FROM friend_groups WHERE id = $id') !=
              0 ||
          await _n(
                db,
                'SELECT COUNT(*) FROM group_members WHERE group_id = $id',
              ) !=
              0 ||
          await _allBut(db, {
                'friend_groups': 'id = $id',
                'group_members': 'group_id = $id',
              }) !=
              others) {
        wrongDelete++;
      }
      await restoreGroup(db, taken);
      if (await memory.fingerprintOf(db) != start) wrongGroupBack++;
    }
    out.writeln('Grupy usunięte i przywrócone: ${groups.length}');
    check(
      'usunięcie grupy zabiera tylko ją i jej członkostwa (osoby i spotkania zostają): '
      '${groups.length - wrongDelete} z ${groups.length}',
      wrongDelete == 0,
    );
    check(
      '„Cofnij” usunięcia → ten sam odcisk (id, legacy_id, ikona, data, kolejność): '
      '${groups.length - wrongGroupBack} z ${groups.length}',
      wrongGroupBack == 0,
    );

    // ---- 4. The import guard after each kind of change and after its "Cofnij".
    if (pairs.isNotEmpty) {
      final PairSnapshot taken = await unlinkPair(db, pairs.first);
      check(
        'import po rozłączeniu pary odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
      await restorePair(db, taken);
      check(
        'import po rozłączeniu i „Cofnij” przechodzi, odcisk jak po imporcie',
        await passes(start),
      );
    }
    if (memberships.isNotEmpty) {
      final m = memberships.first;
      final MembersSnapshot? taken = await setMembers(db, {
        m.group: [
          for (final int p in await _members(db, m.group))
            if (p != m.person) p,
        ],
      });
      check(
        'import po zmianie składu odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
      if (taken != null) await restoreMembers(db, taken);
      check(
        'import po zmianie składu i „Cofnij” przechodzi, odcisk jak po imporcie',
        await passes(start),
      );
    }
    if (groups.isNotEmpty) {
      final GroupSnapshot taken = await deleteGroup(db, groups.first);
      check(
        'import po usunięciu grupy odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
      await restoreGroup(db, taken);
      check(
        'import po usunięciu grupy i „Cofnij” przechodzi, odcisk jak po imporcie',
        await passes(start),
      );
    }

    // ---- 5. Linking — on a sample of people without a pair; a person in a pair refused in either column.
    final List<int> single = await _ids(
      db,
      'SELECT id FROM persons p WHERE NOT EXISTS (SELECT 1 FROM pairs x WHERE x.person_a_id = p.id OR '
      'x.person_b_id = p.id) ORDER BY id LIMIT 20',
    );
    int wrongLink = 0, linkedSample = 0;
    for (int i = 0; i + 1 < single.length; i += 2) {
      final String everything = await _allBut(db, const {});
      final Pair pair = await linkPair(db, single[i + 1], single[i], now: _at);
      linkedSample++;
      bool right =
          pair.personAId == single[i] &&
          pair.personBId == single[i + 1] &&
          await _allBut(db, {'pairs': 'id = ${pair.id}'}) == everything;
      if (i == 0) {
        check(
          'import po połączeniu pary odmawia i nic nie zmienia',
          await refuses(await memory.fingerprintOf(db)),
        );
      }
      await undoLinkPair(db, pair);
      right &= await memory.fingerprintOf(db) == start;
      if (!right) wrongLink++;
    }
    check(
      'połączenie dopisuje tylko wiersz pary (mniejszy id jako pierwszy), „Cofnij” → ten sam odcisk: '
      '${linkedSample - wrongLink} z $linkedSample',
      wrongLink == 0,
    );
    if (linkedSample > 0) {
      check(
        'import po połączeniu i „Cofnij” przechodzi, odcisk jak po imporcie',
        await passes(start),
      );
    }
    int refused = 0, wrongRefusal = 0;
    if (single.isNotEmpty) {
      for (final r
          in await db
              .customSelect(
                'SELECT person_a_id, person_b_id FROM pairs ORDER BY id',
              )
              .get()) {
        for (final int paired in [
          r.read<int>('person_a_id'),
          r.read<int>('person_b_id'),
        ]) {
          try {
            await linkPair(db, paired, single.first, now: _at);
            wrongRefusal++;
          } on PairRejected {
            refused++;
          }
          if (await memory.fingerprintOf(db) != start) wrongRefusal++;
        }
      }
    }
    check(
      'osoba w parze (w każdej kolumnie) nie dostaje drugiej pary, nic się nie zmienia: '
      '$refused z ${refused + wrongRefusal}',
      wrongRefusal == 0,
    );

    // ---- 6. Changes without "Cofnij", on samples — each only its own rows.
    // A person added to a group: at its end.
    if (groups.isNotEmpty && single.isNotEmpty) {
      final int g = groups.first;
      final List<int> before = await _members(db, g);
      final int joining = single.firstWhere(
        (p) => !before.contains(p),
        orElse: () => -1,
      );
      if (joining > 0) {
        final String others = await _allBut(db, {
          'group_members': 'group_id = $g',
        });
        final String kept = await _digest(
          db,
          'SELECT * FROM group_members WHERE group_id = $g',
        );
        await setMembers(db, {
          g: [...before, joining],
        });
        final List<int> after = await _members(db, g);
        check(
          'dopisanie osoby do grupy: na końcu, reszta bez zmian, nic poza tą grupą',
          _same(after, [...before, joining]) &&
              await _gaps(db, group: g) == 0 &&
              await _digest(
                    db,
                    'SELECT * FROM group_members WHERE group_id = $g AND person_id != $joining',
                  ) ==
                  kept &&
              await _allBut(db, {'group_members': 'group_id = $g'}) == others,
        );
        check(
          'import po dopisaniu do grupy odmawia i nic nie zmienia',
          await refuses(await memory.fingerprintOf(db)),
        );
      }
    }

    // A group renamed: as stored writes nothing; a new name changes only that column.
    if (groups.isNotEmpty) {
      int wrongNoop = 0, wrongRename = 0;
      final List<int> sample = groups.take(10).toList();
      for (int i = 0; i < sample.length; i++) {
        final int id = sample[i];
        final String stored =
            (await db
                    .customSelect(
                      'SELECT name FROM friend_groups WHERE id = $id',
                    )
                    .getSingle())
                .read<String>('name');
        final String noop = await memory.fingerprintOf(db);
        if (await renameGroup(db, id, stored) ||
            await memory.fingerprintOf(db) != noop) {
          wrongNoop++;
        }
        final String others = await _allBut(db, {'friend_groups': 'id = $id'});
        final String rest = await _digest(
          db,
          'SELECT id, legacy_id, icon, created_at FROM friend_groups WHERE id = $id',
        );
        try {
          final bool wrote = await renameGroup(db, id, '$_testRename $i');
          if (!wrote ||
              await _allBut(db, {'friend_groups': 'id = $id'}) != others ||
              await _digest(
                    db,
                    'SELECT id, legacy_id, icon, created_at FROM friend_groups WHERE id = $id',
                  ) !=
                  rest) {
            wrongRename++;
          }
        } on GroupRejected {
          wrongRename++;
        }
      }
      check(
        'poprawka nazwy bez zmian niczego nie zapisuje: ${sample.length - wrongNoop} z ${sample.length}',
        wrongNoop == 0,
      );
      check(
        'poprawka nazwy zmienia tylko nazwę (id, legacy_id, ikona, data, członkowie zostają): '
        '${sample.length - wrongRename} z ${sample.length}',
        wrongRename == 0,
      );
      check(
        'import po poprawce nazwy odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
      // D5: a name of another group — case and Polish letters aside — refused without a change.
      final String before = await memory.fingerprintOf(db);
      bool rejected = false;
      try {
        await createGroup(db, '  ${'$_testRename 0'.toUpperCase()} ', now: _at);
      } on GroupRejected {
        rejected = true;
      }
      check(
        'nazwa innej grupy (inna wielkość liter) odrzucona, nic się nie zmienia',
        rejected && await memory.fingerprintOf(db) == before,
      );
    }

    // A group founded: only its new row.
    final String everything = await _allBut(db, const {});
    final int founded = await createGroup(db, _testGroup, now: _at);
    check(
      'założenie grupy dopisuje tylko jej wiersz (bez osób, bez ikony)',
      await _allBut(db, {'friend_groups': 'id = $founded'}) == everything &&
          await _n(
                db,
                'SELECT COUNT(*) FROM friend_groups WHERE id = $founded AND legacy_id IS NULL AND icon IS NULL',
              ) ==
              1,
    );
    check(
      'import po założeniu grupy odmawia (wpis spoza kopii) i nic nie zmienia',
      await refuses(await memory.fingerprintOf(db), madeHere: 1),
    );
    check('miejsca w grupach na koniec: bez dziur', await _gaps(db) == 0);
    check('nikt nie jest w dwóch parach na koniec', await _inTwoPairs(db) == 0);
  } finally {
    await db.close();
  }

  final String sourceAfter = await _sha256(file);
  check('plik kopii nietknięty', sourceBefore == sourceAfter);
  return ok;
}

/// The people of group [id] by place.
Future<List<int>> _members(FriendsheetDatabase db, int id) => _ids(
  db,
  'SELECT person_id FROM group_members WHERE group_id = $id ORDER BY position, person_id',
);

Future<List<int>> _ids(FriendsheetDatabase db, String sql) async => [
  for (final r in await db.customSelect(sql).get())
    r.data.values.single! as int,
];

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Groups whose people do not stand at 0, 1, 2… — all of them, or only [group].
Future<int> _gaps(FriendsheetDatabase db, {int? group}) async {
  final List<QueryRow> rows = await db
      .customSelect(
        'SELECT group_id, COUNT(*) AS n, MIN(position) AS lo, MAX(position) AS hi, '
        'COUNT(DISTINCT position) AS d FROM group_members '
        '${group == null ? '' : 'WHERE group_id = $group '}GROUP BY group_id',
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

/// People who stand in more than one pair, counting both columns.
Future<int> _inTwoPairs(FriendsheetDatabase db) => _n(
  db,
  'SELECT COUNT(*) FROM (SELECT p FROM (SELECT person_a_id AS p FROM pairs UNION ALL '
  'SELECT person_b_id FROM pairs) GROUP BY p HAVING COUNT(*) > 1)',
);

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
