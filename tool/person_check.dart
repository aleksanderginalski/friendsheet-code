// The "Dotyka danych" gate of ISSUE-012 on a PC, with the app's own code:
//
//   dart run tool/person_check.dart <path to firebase-konto.json>
//
// Imports the copy into a database in memory (no file with the data is ever written), then: every nickname deleted and
// put back with "Cofnij", every birthday deleted and put back, every person written down nowhere deleted and put back
// (D1 = b) — each time the fingerprint of before, and after a deletion the person's nicknames keep their places without a
// gap while nothing else changes; a person written down somewhere is refused without a change; on a sample a nickname
// corrected and put first, a first and last name corrected, a person and a nickname added — each changes only its own
// rows; the import refuses after each kind of change and goes on after "Cofnij". With D6 = yes it counts the first and
// last names repeated without a nickname. The copy lives outside every repo (friendsheet-agents/.claude/rules/
// personal-data.md) — run this on this computer only. It prints numbers, "OK" or "NIEZGODNE" and short fingerprints —
// never a name or a nickname — because its output may enter a Claude session and goes into the task's Verification.
// Exit code 0 only when everything agrees.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/persons/person_list.dart';
import 'package:friendsheet/persons/person_writer.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/person_check.dart <copy.json>');
    exitCode = 64;
    return;
  }
  exitCode = await runPersonCheck(File(args.single), stdout) ? 0 : 1;
}

/// A fixed moment for every change, so a run is the same each time.
final DateTime _at = DateTime.utc(2026, 12, 17, 12);

/// "Today" of the twin count — fixed for the same reason.
const String _today = '2026-12-17';

/// Made-up texts for the added and corrected rows — never a word of the copy.
const String _testNickname = 'Testowa ksywka';
const String _testFirst = 'Testowit';
const String _testLast = 'Sprawdzający';

/// Runs the whole check on [file], writing the report to [out]; whether everything agrees.
Future<bool> runPersonCheck(File file, StringSink out) async {
  bool ok = true;
  bool check(String what, bool passed) {
    out.writeln('${passed ? 'OK      ' : 'NIEZGODNE'} $what');
    ok &= passed;
    return passed;
  }

  final String sourceBefore = await _sha256(file);
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  final InMemoryImportMemory memory = InMemoryImportMemory();
  // The refusal for a change made here; with [madeHere] — records no copy holds (a person added here), its own sentence.
  Future<bool> refuses(String before, {int? madeHere}) async {
    final ImportReport r = await importCopyFile(db, file, memory: memory);
    final String expected = madeHere == null
        ? changedHereMessage
        : madeHereMessage(madeHere);
    return !r.imported &&
        r.problems.any((p) => p.message == expected) &&
        await memory.fingerprintOf(db) == before;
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
      'Osoby: ${await _n(db, 'SELECT COUNT(*) FROM persons')} · z ksywką: '
      '${await _n(db, 'SELECT COUNT(DISTINCT person_id) FROM nicknames')} · ksywki: '
      '${await _n(db, 'SELECT COUNT(*) FROM nicknames')} · z urodzinami: '
      '${await _n(db, 'SELECT COUNT(*) FROM persons WHERE birth_month IS NOT NULL')}',
    );
    check(
      'kolejność ksywek po imporcie: 0, 1, 2… bez dziur u każdej osoby',
      await _gaps(db) == 0,
    );

    // ---- D6: twins of first and last name without a nickname — numbers only.
    final PersonListData list = await readPersonList(db, today: _today);
    out.writeln(
      'Bliźniacy bez ksywki: ${list.twins.length} imion i nazwisk, ${list.twinIds.length} osób',
    );

    // ---- 1. Every nickname deleted and put back.
    final List<({int person, int position})> nicknames = [
      for (final r
          in await db
              .customSelect(
                'SELECT person_id, position FROM nicknames ORDER BY person_id, position',
              )
              .get())
        (person: r.read<int>('person_id'), position: r.read<int>('position')),
    ];
    int wrongTake = 0, wrongOthers = 0, wrongBack = 0, middle = 0;
    final Stopwatch clock = Stopwatch()..start();
    for (final n in nicknames) {
      final int count = await _nicknamesOf(db, n.person);
      if (n.position > 0 && n.position < count - 1) middle++;
      final String others = await _allBut(
        db,
        'nicknames',
        'person_id = ${n.person}',
      );
      final NicknameSnapshot taken = await deleteNickname(
        db,
        n.person,
        n.position,
      );
      if (await _nicknamesOf(db, n.person) != count - 1 ||
          await _gaps(db, person: n.person) != 0) {
        wrongTake++;
      }
      if (await _allBut(db, 'nicknames', 'person_id = ${n.person}') != others) {
        wrongOthers++;
      }
      await restoreNickname(db, taken);
      if (await memory.fingerprintOf(db) != start) wrongBack++;
    }
    out.writeln(
      'Ksywki usunięte i przywrócone: ${nicknames.length} ($middle ze środka listy), '
      '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
    );
    check(
      'usunięcie zabiera jedną ksywkę, reszta osoby bez dziur: ${nicknames.length - wrongTake} z ${nicknames.length}',
      wrongTake == 0,
    );
    check(
      'usunięcie ksywki nie zmienia niczego poza ksywkami tej osoby: ${nicknames.length - wrongOthers} z ${nicknames.length}',
      wrongOthers == 0,
    );
    check(
      '„Cofnij” ksywki → ten sam odcisk co przed usunięciem: ${nicknames.length - wrongBack} z ${nicknames.length}',
      wrongBack == 0,
    );

    // ---- 2. Every birthday deleted and put back.
    final List<int> withBirthday = [
      for (final r
          in await db
              .customSelect(
                'SELECT id FROM persons WHERE birth_month IS NOT NULL ORDER BY id',
              )
              .get())
        r.read<int>('id'),
    ];
    int wrongBirthday = 0, wrongBirthdayBack = 0;
    for (final int id in withBirthday) {
      final String others = await _allBut(db, 'persons', 'id = $id');
      final String rest = await _digest(
        db,
        'SELECT id, legacy_id, first_name, last_name, created_at FROM persons WHERE id = $id',
      );
      final BirthdaySnapshot taken = await deleteBirthday(db, id);
      if (await _n(
                db,
                'SELECT COUNT(*) FROM persons WHERE id = $id AND birth_month IS NULL AND birth_day IS NULL',
              ) !=
              1 ||
          await _allBut(db, 'persons', 'id = $id') != others ||
          await _digest(
                db,
                'SELECT id, legacy_id, first_name, last_name, created_at FROM persons WHERE id = $id',
              ) !=
              rest) {
        wrongBirthday++;
      }
      await restoreBirthday(db, taken);
      if (await memory.fingerprintOf(db) != start) wrongBirthdayBack++;
    }
    out.writeln('Urodziny usunięte i przywrócone: ${withBirthday.length}');
    check(
      'usunięcie urodzin zmienia tylko datę tej osoby: ${withBirthday.length - wrongBirthday} z ${withBirthday.length}',
      wrongBirthday == 0,
    );
    check(
      '„Cofnij” urodzin → ten sam odcisk: ${withBirthday.length - wrongBirthdayBack} z ${withBirthday.length}',
      wrongBirthdayBack == 0,
    );

    // ---- 3. Deleting a person (D1 = b): only one written down nowhere.
    final List<int> everyone = [
      for (final r
          in await db.customSelect('SELECT id FROM persons ORDER BY id').get())
        r.read<int>('id'),
    ];
    int free = 0, linked = 0, wrongFree = 0, wrongLinked = 0;
    for (final int id in everyone) {
      try {
        final PersonSnapshot taken = await deletePerson(db, id);
        free++;
        if (await _n(db, 'SELECT COUNT(*) FROM persons WHERE id = $id') != 0 ||
            await _n(
                  db,
                  'SELECT COUNT(*) FROM nicknames WHERE person_id = $id',
                ) !=
                0) {
          wrongFree++;
        }
        await restorePerson(db, taken);
        if (await memory.fingerprintOf(db) != start) wrongFree++;
      } on PersonHasLinks {
        linked++;
        if (await memory.fingerprintOf(db) != start) wrongLinked++;
      }
    }
    out.writeln(
      'Osoby: $free bez powiązań (usunięte i przywrócone), $linked z powiązaniami (odmowa)',
    );
    check(
      'usunięcie osoby bez powiązań i „Cofnij” → ten sam odcisk: ${free - wrongFree} z $free',
      wrongFree == 0,
    );
    check(
      'osoba z powiązaniami nie znika i nic się nie zmienia: ${linked - wrongLinked} z $linked',
      wrongLinked == 0,
    );

    // ---- 4. The import guard after a deletion and after its "Cofnij".
    if (nicknames.isNotEmpty) {
      final n = nicknames.first;
      final NicknameSnapshot taken = await deleteNickname(
        db,
        n.person,
        n.position,
      );
      check(
        'import po usunięciu ksywki odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
      await restoreNickname(db, taken);
      final ImportReport back = await importCopyFile(db, file, memory: memory);
      check(
        'import po usunięciu ksywki i „Cofnij” przechodzi, odcisk jak po imporcie',
        back.imported && await memory.fingerprintOf(db) == start,
      );
    }
    if (withBirthday.isNotEmpty) {
      final BirthdaySnapshot taken = await deleteBirthday(
        db,
        withBirthday.first,
      );
      check(
        'import po usunięciu urodzin odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
      await restoreBirthday(db, taken);
      final ImportReport back = await importCopyFile(db, file, memory: memory);
      check(
        'import po usunięciu urodzin i „Cofnij” przechodzi, odcisk jak po imporcie',
        back.imported && await memory.fingerprintOf(db) == start,
      );
    }

    // ---- 5. Changes that have no "Cofnij", on samples — each only its own rows; the import refuses after each kind.
    // "Ustaw jako pierwszą": people with two nicknames or more.
    final List<int> several = [
      for (final r
          in await db
              .customSelect(
                'SELECT person_id FROM nicknames GROUP BY person_id HAVING COUNT(*) > 1 ORDER BY person_id LIMIT 20',
              )
              .get())
        r.read<int>('person_id'),
    ];
    int wrongFirst = 0;
    for (final int person in several) {
      final List<String> before = await _nicknameDigests(db, person);
      final String others = await _allBut(
        db,
        'nicknames',
        'person_id = $person',
      );
      final bool moved = await moveNicknameFirst(db, person, before.length - 1);
      final List<String> after = await _nicknameDigests(db, person);
      final bool order =
          after.length == before.length &&
          after.first == before.last &&
          _same(after.sublist(1), before.sublist(0, before.length - 1));
      if (!moved ||
          !order ||
          await _gaps(db, person: person) != 0 ||
          await _allBut(db, 'nicknames', 'person_id = $person') != others) {
        wrongFirst++;
      }
    }
    check(
      '„Ustaw jako pierwszą”: ostatnia na początku, reszta w tej samej kolejności, nic poza tym: '
      '${several.length - wrongFirst} z ${several.length}',
      wrongFirst == 0,
    );
    if (several.isNotEmpty) {
      check(
        'import po „Ustaw jako pierwszą” odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
    }

    // Corrections of a nickname: unchanged writes nothing; a new text changes only that row, the place stays.
    final List<({int person, int position})> toCorrect = nicknames
        .take(20)
        .toList();
    int wrongNoop = 0, wrongEdit = 0;
    for (final n in toCorrect) {
      final String stored =
          (await db
                  .customSelect(
                    'SELECT content FROM nicknames WHERE person_id = ${n.person} AND position = ${n.position}',
                  )
                  .getSingle())
              .read<String>('content');
      final String noop = await memory.fingerprintOf(db);
      if (await updateNickname(db, n.person, n.position, stored) ||
          await memory.fingerprintOf(db) != noop) {
        wrongNoop++;
      }
      final String others = await _allBut(
        db,
        'nicknames',
        'person_id = ${n.person} AND position = ${n.position}',
      );
      final bool wrote = await updateNickname(
        db,
        n.person,
        n.position,
        '$_testNickname ${n.person}.${n.position}',
      );
      if (!wrote ||
          await _n(
                db,
                'SELECT COUNT(*) FROM nicknames WHERE person_id = ${n.person} AND position = ${n.position} '
                "AND content = '$_testNickname ${n.person}.${n.position}'",
              ) !=
              1 ||
          await _allBut(
                db,
                'nicknames',
                'person_id = ${n.person} AND position = ${n.position}',
              ) !=
              others) {
        wrongEdit++;
      }
    }
    check(
      'poprawka ksywki bez zmian niczego nie zapisuje: ${toCorrect.length - wrongNoop} z ${toCorrect.length}',
      wrongNoop == 0,
    );
    check(
      'poprawka ksywki zmienia tylko jej treść, miejsce zostaje: ${toCorrect.length - wrongEdit} z ${toCorrect.length}',
      wrongEdit == 0,
    );

    // Corrections of the first and last name: as stored writes nothing; a new one changes only that row.
    final List<int> toRename = everyone.take(20).toList();
    int wrongRenameNoop = 0, wrongRename = 0;
    for (int i = 0; i < toRename.length; i++) {
      final int id = toRename[i];
      final QueryRow p = await db
          .customSelect(
            'SELECT first_name, last_name FROM persons WHERE id = $id',
          )
          .getSingle();
      final String noop = await memory.fingerprintOf(db);
      if (await renamePerson(
            db,
            id,
            firstName: p.read<String>('first_name'),
            lastName: p.readNullable<String>('last_name'),
          ) ||
          await memory.fingerprintOf(db) != noop) {
        wrongRenameNoop++;
      }
      final String others = await _allBut(db, 'persons', 'id = $id');
      final String rest = await _digest(
        db,
        'SELECT id, legacy_id, birth_month, birth_day, created_at FROM persons WHERE id = $id',
      );
      final bool wrote = await renamePerson(
        db,
        id,
        firstName: '$_testFirst$i',
        lastName: _testLast,
      );
      if (!wrote ||
          await _allBut(db, 'persons', 'id = $id') != others ||
          await _digest(
                db,
                'SELECT id, legacy_id, birth_month, birth_day, created_at FROM persons WHERE id = $id',
              ) !=
              rest) {
        wrongRename++;
      }
    }
    check(
      'poprawka imienia i nazwiska bez zmian niczego nie zapisuje: ${toRename.length - wrongRenameNoop} z ${toRename.length}',
      wrongRenameNoop == 0,
    );
    check(
      'poprawka imienia i nazwiska zmienia tylko je, reszta osoby i dziennika zostaje: '
      '${toRename.length - wrongRename} z ${toRename.length}',
      wrongRename == 0,
    );
    check(
      'import po poprawkach odmawia i nic nie zmienia',
      await refuses(await memory.fingerprintOf(db)),
    );

    // A person and a nickname added: only new rows.
    final String everythingBefore = await _exceptPerson(db, null);
    final int added = await addPerson(
      db,
      firstName: _testFirst,
      lastName: '$_testLast nowy',
      now: _at,
    );
    await addNickname(db, added, _testNickname);
    final bool onlyNew =
        await _exceptPerson(db, added) == everythingBefore &&
        await _n(db, 'SELECT COUNT(*) FROM persons WHERE id = $added') == 1 &&
        await _n(
              db,
              'SELECT COUNT(*) FROM nicknames WHERE person_id = $added',
            ) ==
            1;
    check('dodanie osoby i ksywki dopisuje tylko nowe wiersze', onlyNew);
    check(
      'import po dodaniu osoby odmawia (wpis spoza kopii) i nic nie zmienia',
      await refuses(await memory.fingerprintOf(db), madeHere: 1),
    );
    check('kolejność ksywek na koniec: bez dziur', await _gaps(db) == 0);
  } finally {
    await db.close();
  }

  final String sourceAfter = await _sha256(file);
  check('plik kopii nietknięty', sourceBefore == sourceAfter);
  return ok;
}

/// A digest of every table whole, without person [id]'s row and nicknames (null — everything).
Future<String> _exceptPerson(FriendsheetDatabase db, int? id) async {
  final List<String> parts = [];
  for (final String table in await _tables(db)) {
    parts.add(
      await _digest(db, switch (table) {
        'persons' when id != null => 'SELECT * FROM persons WHERE id != $id',
        'nicknames' when id != null =>
          'SELECT * FROM nicknames WHERE person_id != $id',
        _ => 'SELECT * FROM $table',
      }),
    );
  }
  return parts.join('|');
}

/// The digests of a person's nicknames by place.
Future<List<String>> _nicknameDigests(
  FriendsheetDatabase db,
  int person,
) async => [
  for (final r
      in await db
          .customSelect(
            'SELECT content FROM nicknames WHERE person_id = $person ORDER BY position',
          )
          .get())
    sha256.convert(utf8.encode(r.read<String>('content'))).toString(),
];

bool _same(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// People whose nicknames do not stand at 0, 1, 2… — all of them, or only [person].
Future<int> _gaps(FriendsheetDatabase db, {int? person}) async {
  final List<QueryRow> rows = await db
      .customSelect(
        'SELECT person_id, COUNT(*) AS n, MIN(position) AS lo, MAX(position) AS hi FROM nicknames '
        '${person == null ? '' : 'WHERE person_id = $person '}GROUP BY person_id',
      )
      .get();
  return rows
      .where(
        (r) =>
            r.read<int>('lo') != 0 || r.read<int>('hi') != r.read<int>('n') - 1,
      )
      .length;
}

Future<int> _nicknamesOf(FriendsheetDatabase db, int person) =>
    _n(db, 'SELECT COUNT(*) FROM nicknames WHERE person_id = $person');

/// A digest of every table whole, but [table] without the rows matching [where].
Future<String> _allBut(
  FriendsheetDatabase db,
  String table,
  String where,
) async {
  final List<String> parts = [];
  for (final String t in await _tables(db)) {
    parts.add(
      await _digest(
        db,
        t == table ? 'SELECT * FROM $t WHERE NOT ($where)' : 'SELECT * FROM $t',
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
