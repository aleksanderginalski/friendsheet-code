// The "Dotyka danych" gate of ISSUE-015 on a PC, with the app's own code:
//
//   dart run tool/topic_check.dart <path to firebase-konto.json>
//   dart run tool/topic_check.dart --counts <path to firebase-konto.json>
//
// Both import the copy into a database in memory (no file with the data is ever written). The gate: every topic deleted
// and put back, every open one discussed and the discussing undone, every discussed one opened again and undone, every
// pair unlinked with each way of splitting its topics and put back, every pair linked again with its topics copied and
// the link undone, the question after a meeting answered and undone on the meetings of the last year — each time the
// fingerprint of before, and each change touching only its own rows; on samples a topic added and corrected; the import
// refuses after each kind of change and goes on after "Cofnij". `--counts` (step 0 of the plan) only prints the shape of
// the topics — how many, whose, the labels' format, and for the pairs how many topics have their copy
// with the partner, how many of the couple era have none, how many copies made at linking would go at unlinking and how
// many topics stand just before the moment of linking (the falsifier of ADR-004). The copy lives outside every repo
// (friendsheet-agents/.claude/rules/personal-data.md) — run this on this computer only. It prints numbers and short
// fingerprints — never a name, never a topic's text — because its output may enter a Claude session and goes into the
// task's Verification.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/firebase_copy.dart' show ImportProblem;
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/persons/pair_writer.dart';
import 'package:friendsheet/topics/topic_list.dart';
import 'package:friendsheet/topics/topic_rules.dart';
import 'package:friendsheet/topics/topic_writer.dart';

Future<void> main(List<String> args) async {
  if (args.length == 2 && args.first == '--counts') {
    exitCode = await runTopicCounts(File(args.last), stdout) ? 0 : 1;
    return;
  }
  if (args.length == 1) {
    exitCode = await runTopicCheck(File(args.single), stdout) ? 0 : 1;
    return;
  }
  stderr.writeln(
    'usage: dart run tool/topic_check.dart [--counts] <copy.json>',
  );
  exitCode = 64;
}

/// One topic as the counts need it — its text stays in memory, never printed.
class _T {
  _T(this.id, this.person, this.key, this.label, this.created, this.archived);

  final int id;
  final int person;
  final String key;
  final String? label;
  final DateTime created;
  final DateTime? archived;

  bool get open => archived == null;
}

/// Step 0: the shape of the topics in the copy in [file], as numbers, to [out]; whether the import went through.
Future<bool> runTopicCounts(
  File file,
  StringSink out, {
  DateTime? today,
}) async {
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  try {
    final ImportReport report = await importCopyFile(
      db,
      file,
      memory: InMemoryImportMemory(),
    );
    if (!report.imported) {
      out.writeln('NIEZGODNE import do bazy w pamięci');
      return false;
    }
    await _counts(db, out, today ?? DateTime.now());
    return true;
  } finally {
    await db.close();
  }
}

/// The shape of the topics of the imported [db], as numbers, to [out]; [day] is today.
Future<void> _counts(
  FriendsheetDatabase db,
  StringSink out,
  DateTime day,
) async {
  {
    final Map<int, List<int>> whose = {};
    for (final TopicPerson tp in await db.select(db.topicPersons).get()) {
      whose.putIfAbsent(tp.topicId, () => []).add(tp.personId);
    }
    final List<_T> all = [
      for (final Topic t in await db.select(db.topics).get())
        for (final int p in whose[t.id] ?? const <int>[])
          _T(
            t.id,
            p,
            topicKey(t.content),
            t.contextLabel,
            t.createdAt,
            t.archivedAt,
          ),
    ];
    final Iterable<_T> open = all.where((t) => t.open);
    out.writeln(
      'Tematy: ${all.length} (otwarte ${open.length}, omówione ${all.length - open.length}); '
      'tematów z więcej niż jedną osobą: ${whose.values.where((p) => p.length > 1).length}',
    );

    final Map<int, List<_T>> openOf = {};
    for (final _T t in open) {
      openOf.putIfAbsent(t.person, () => []).add(t);
    }
    final List<int> perPerson = [for (final l in openOf.values) l.length]
      ..sort();
    out.writeln(
      'Osoby z otwartymi tematami: ${openOf.length}; otwartych u jednej osoby: najwięcej '
      '${perPerson.isEmpty ? 0 : perPerson.last}, mediana '
      '${perPerson.isEmpty ? 0 : perPerson[perPerson.length ~/ 2]}',
    );

    int oldFormat = 0, other = 0, none = 0;
    for (final _T t in all) {
      if (t.label == null) {
        none++;
      } else if (parseWhen(t.label) != null) {
        oldFormat++;
      } else {
        other++;
      }
    }
    out.writeln(
      'Etykiety „kiedy”: w formacie starej $oldFormat, inne $other, brak $none',
    );

    int repeated = 0;
    for (final List<_T> l in openOf.values) {
      repeated += l.length - l.map((t) => t.key).toSet().length;
    }
    out.writeln(
      'Otwarte tematy powtórzone u jednej osoby (ten sam tekst): $repeated',
    );

    // ---- The pairs (ADR-004, its falsifier).
    int pairs = 0, pairOpen = 0, withCopy = 0, couple = 0, coupleNoCopy = 0;
    int linkCopies = 0, justBefore = 0, justAfter = 0;
    int coupleArchived = 0;
    // Topics made just before the moment of linking that look like copies made at linking: the partner holds the same
    // text, made earlier. The first version took `partnerLinkedAt` from the phone's clock and a copy's `createdAt` from
    // the server's, so a phone clock ahead puts the copies before the link (ADR-004 → What would overturn this).
    int skewedCopies = 0, skewedPairs = 0, skewMaxMs = 0;
    int beforeNoTwin = 0,
        beforeTwinOlder = 0,
        beforeTwinNewer = 0,
        beforeUnder5s = 0;
    for (final Pair p in await db.select(db.pairs).get()) {
      pairs++;
      final DateTime at = p.linkedAt;
      bool skewedHere = false;
      for (final (int me, int other) in [
        (p.personAId, p.personBId),
        (p.personBId, p.personAId),
      ]) {
        for (final _T t in all.where((t) => t.person == me)) {
          final Duration gap = t.created.difference(at);
          if (!gap.isNegative || gap <= const Duration(seconds: -60)) continue;
          final Iterable<_T> twins = all.where(
            (o) => o.person == other && o.key == t.key,
          );
          if (twins.isEmpty) {
            beforeNoTwin++;
          } else if (twins.any((o) => o.created.isBefore(t.created))) {
            beforeTwinOlder++;
          } else {
            beforeTwinNewer++;
          }
          if (gap > const Duration(seconds: -5)) {
            beforeUnder5s++;
          }
          final bool copy = twins.any((o) => o.created.isBefore(t.created));
          if (!copy) continue;
          skewedCopies++;
          skewedHere = true;
          if (-gap.inMilliseconds > skewMaxMs) skewMaxMs = -gap.inMilliseconds;
        }
      }
      if (skewedHere) skewedPairs++;
      for (final (int me, int other) in [
        (p.personAId, p.personBId),
        (p.personBId, p.personAId),
      ]) {
        final List<_T> mine = all.where((t) => t.person == me).toList();
        final List<_T> theirs = all.where((t) => t.person == other).toList();
        final Set<String> minePre = {
          for (final t in mine)
            if (t.open && t.created.isBefore(at)) t.key,
        };
        final Set<String> theirPre = {
          for (final t in theirs)
            if (t.open && t.created.isBefore(at)) t.key,
        };
        final Set<String> theirOpen = {
          for (final t in theirs)
            if (t.open) t.key,
        };
        for (final _T t in mine) {
          final Duration gap = t.created.difference(at);
          if (gap.isNegative && gap > const Duration(seconds: -60)) {
            justBefore++;
          }
          if (!gap.isNegative && gap < const Duration(seconds: 60)) justAfter++;
          if (!t.open) {
            if (!t.created.isBefore(at)) coupleArchived++;
            continue;
          }
          pairOpen++;
          if (theirOpen.contains(t.key)) withCopy++;
          if (theirPre.contains(t.key) && !minePre.contains(t.key)) {
            linkCopies++;
          } else if (!t.created.isBefore(at)) {
            couple++;
            if (!theirOpen.contains(t.key)) coupleNoCopy++;
          }
        }
      }
    }
    out.writeln(
      'Pary: $pairs; otwarte tematy osób w parach: $pairOpen, z kopią u drugiej osoby: $withCopy',
    );
    out.writeln(
      'Tematy z czasu pary (otwarte, od połączenia, nie kopie sprzed niego): $couple, '
      'z nich bez kopii u drugiej osoby: $coupleNoCopy'
      '${couple == 0 ? '' : ' (${(100 * coupleNoCopy / couple).toStringAsFixed(1)} %)'}; '
      'omówione z czasu pary: $coupleArchived',
    );
    out.writeln(
      'Kopie sprzed połączenia, które rozłączenie usunie: $linkCopies',
    );
    out.writeln(
      'Tematy osób w parach utworzone do 60 s przed połączeniem: $justBefore; do 60 s po: $justAfter',
    );
    out.writeln(
      'Z nich wyglądają na kopie z chwili łączenia (druga osoba ma ten tekst, starszy): $skewedCopies, '
      'w parach: $skewedPairs; najdalej ${(skewMaxMs / 1000).toStringAsFixed(1)} s przed połączeniem',
    );
    out.writeln(
      'Tematy do 60 s przed połączeniem: bez tekstu u drugiej osoby $beforeNoTwin, druga ma go starszy '
      '$beforeTwinOlder, druga ma go nowszy albo równy $beforeTwinNewer; do 5 s przed: $beforeUnder5s',
    );

    // ---- How often the question after a meeting would come (D2): meetings of the last 365 days with someone who has
    // an open topic today.
    final String from = _day(day.subtract(const Duration(days: 365)));
    final String to = _day(day);
    final Set<int> withTopics = openOf.keys.toSet();
    final Map<int, Set<int>> people = {};
    for (final r
        in await db
            .customSelect(
              'SELECT mp.meeting_id AS m, mp.person_id AS p FROM meeting_persons mp '
              'JOIN meetings x ON x.id = mp.meeting_id WHERE x.day >= ? AND x.day <= ?',
              variables: [Variable<String>(from), Variable<String>(to)],
            )
            .get()) {
      people.putIfAbsent(r.read<int>('m'), () => {}).add(r.read<int>('p'));
    }
    final int asked = people.values
        .where((s) => s.any(withTopics.contains))
        .length;
    out.writeln(
      'Spotkania z ostatnich 365 dni (z osobami): ${people.length}; '
      'pytanie padłoby po: $asked'
      '${people.isEmpty ? '' : ' (${(100 * asked / people.length).toStringAsFixed(0)} %)'}',
    );
  }
}

/// A fixed moment for every change, so a run is the same each time.
final DateTime _at = DateTime.utc(2026, 12, 18, 12);

/// Made-up texts for the topics added and corrected — never a word of the copy.
const String _testTopic = 'Wymyślony temat sprawdzający';
const String _testCorrection = 'Testowy temat po poprawce';

/// Runs the whole gate on [file], writing the report to [out]; whether everything agrees.
Future<bool> runTopicCheck(File file, StringSink out) async {
  bool ok = true;
  bool check(String what, bool passed) {
    out.writeln('${passed ? 'OK      ' : 'NIEZGODNE'} $what');
    ok &= passed;
    return passed;
  }

  final String sourceBefore = await _sha256(file);
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  final InMemoryImportMemory memory = InMemoryImportMemory();
  // The refusal for a change made here; with [madeHere] — records no copy holds (a topic added here), its own sentence.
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

  const Map<String, String> noTopics = {'topics': '1', 'topic_persons': '1'};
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
    await _counts(db, out, DateTime.now());
    final Stopwatch clock = Stopwatch()..start();

    // ---- 1. Every topic deleted and put back (with its copy at the pair).
    final List<int> topics = await _ids(
      db,
      'SELECT id FROM topics ORDER BY id',
    );
    int wrongDelete = 0, wrongDeleteBack = 0, withCopy = 0;
    for (final int id in topics) {
      final String rest = await _allBut(db, noTopics);
      final Set<String> rowsBefore = await _rowsOf(db);
      final DeletedTopics d = await deleteTopic(db, id);
      final Set<String> rowsAfter = await _rowsOf(db);
      final Set<int> gone = {for (final t in d.topics) t.id};
      if (gone.length > 1) withCopy++;
      if (!gone.contains(id) ||
          gone.length > 2 ||
          await _allBut(db, noTopics) != rest ||
          rowsAfter.difference(rowsBefore).isNotEmpty ||
          rowsBefore.difference(rowsAfter).length !=
              d.topics.length + d.links.length ||
          await _n(
                db,
                'SELECT COUNT(*) FROM topics WHERE id IN (${gone.join(',')})',
              ) !=
              0) {
        wrongDelete++;
      }
      await restoreTopics(db, d);
      if (await memory.fingerprintOf(db) != start) wrongDeleteBack++;
    }
    out.writeln(
      'Tematy usunięte i przywrócone: ${topics.length} (z kopią u pary: $withCopy), '
      '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
    );
    check(
      'usunięcie zabiera tylko temat, jego kopię u pary i ich łącza: '
      '${topics.length - wrongDelete} z ${topics.length}',
      wrongDelete == 0,
    );
    check(
      '„Cofnij” usunięcia → ten sam odcisk (id, legacy_id, daty, osoby): '
      '${topics.length - wrongDeleteBack} z ${topics.length}',
      wrongDeleteBack == 0,
    );

    // ---- 2. Every open topic discussed and the discussing undone; every discussed one opened again and undone.
    final List<int> open = await _ids(
      db,
      'SELECT id FROM topics WHERE archived_at IS NULL ORDER BY id',
    );
    int wrongTick = 0, wrongTickBack = 0, tickCopy = 0;
    clock.reset();
    for (final int id in open) {
      final String rest = await _allBut(db, noTopics);
      final ArchivedTopics a = await archiveTopics(db, [id], now: _at);
      if (a.ids.length > 1) tickCopy++;
      final int stamped = await _n(
        db,
        "SELECT COUNT(*) FROM topics WHERE id IN (${a.ids.join(',')}) AND archived_at IS NOT NULL",
      );
      if (!a.ids.contains(id) ||
          a.ids.length > 2 ||
          stamped != a.ids.length ||
          await _allBut(db, noTopics) != rest ||
          await _openCount(db) != open.length - a.ids.length) {
        wrongTick++;
      }
      await undoArchive(db, a);
      if (await memory.fingerprintOf(db) != start) wrongTickBack++;
    }
    out.writeln(
      'Otwarte odhaczone i cofnięte: ${open.length} (z kopią u pary: $tickCopy), '
      '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
    );
    check(
      'odhaczenie ustawia chwilę omówienia tylko temu tematowi i jego kopii: '
      '${open.length - wrongTick} z ${open.length}',
      wrongTick == 0,
    );
    check(
      '„Cofnij” odhaczenia → ten sam odcisk: ${open.length - wrongTickBack} z ${open.length}',
      wrongTickBack == 0,
    );
    final List<int> discussed = await _ids(
      db,
      'SELECT id FROM topics WHERE archived_at IS NOT NULL ORDER BY id',
    );
    int wrongReopen = 0, wrongReopenBack = 0;
    for (final int id in discussed) {
      final ReopenedTopics r = await reopenTopic(db, id);
      if (!r.rows.any((t) => t.id == id) ||
          r.rows.length > 2 ||
          await _openCount(db) != open.length + r.rows.length) {
        wrongReopen++;
      }
      await undoReopen(db, r);
      if (await memory.fingerprintOf(db) != start) wrongReopenBack++;
    }
    check(
      'powrót omówionego do otwartych — tylko on i jego kopia: '
      '${discussed.length - wrongReopen} z ${discussed.length}',
      wrongReopen == 0,
    );
    check(
      '„Cofnij” powrotu → ten sam odcisk: ${discussed.length - wrongReopenBack} z ${discussed.length}',
      wrongReopenBack == 0,
    );

    // ---- 3. Every pair unlinked — from each side, with each way of splitting the couple-era topics — and put back.
    final List<Pair> pairs = await db.select(db.pairs).get();
    int unlinks = 0, wrongUnlink = 0, wrongUnlinkBack = 0;
    int eraTopics = 0, linkCopies = 0, goneByDefault = 0;
    clock.reset();
    for (final Pair pair in pairs) {
      linkCopies += await linkCopiesOf(db, pair.id);
      for (final int side in [pair.personAId, pair.personBId]) {
        final List<Topic> era = await coupleEraTopics(db, pair.id, side);
        if (side == pair.personAId) eraTopics += era.length;
        for (final TopicShare share in TopicShare.values) {
          unlinks++;
          final String rest = await _allBut(db, {
            'pairs': 'id = ${pair.id}',
            ...noTopics,
          });
          final int copies = await linkCopiesOf(db, pair.id);
          final PairSnapshot taken = await unlinkPair(
            db,
            pair.id,
            personId: side,
            shares: {for (final t in era) t.id: share},
          );
          final int gone = taken.topics.topics.length;
          if (share == TopicShare.both && side == pair.personAId) {
            goneByDefault += gone;
          }
          // Both: only the copies made at linking; one side's or none: at most one more per couple-era topic, both
          // gone: at most two more. Discussed topics never.
          final int most =
              copies + era.length * (share == TopicShare.delete ? 2 : 1);
          if (await _n(
                    db,
                    'SELECT COUNT(*) FROM pairs WHERE id = ${pair.id}',
                  ) !=
                  0 ||
              await _allBut(db, {'pairs': 'id = ${pair.id}', ...noTopics}) !=
                  rest ||
              gone < copies ||
              (share == TopicShare.both && gone != copies) ||
              gone > most ||
              taken.topics.topics.any((t) => t.archivedAt != null)) {
            wrongUnlink++;
          }
          await restorePair(db, taken);
          if (await memory.fingerprintOf(db) != start) wrongUnlinkBack++;
        }
      }
    }
    out.writeln(
      'Pary rozłączone i przywrócone: ${pairs.length} × 2 strony × 4 podziały = $unlinks; '
      'tematy z czasu pary (strona pierwszej osoby): $eraTopics; kopie sprzed połączenia: $linkCopies; '
      'usunięte przy podziale „Oboje”: $goneByDefault, '
      '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
    );
    check(
      'rozłączenie zabiera wiersz pary i tylko tematy według podziału i kopie sprzed połączenia; '
      'omówione, osoby i spotkania zostają: ${unlinks - wrongUnlink} z $unlinks',
      wrongUnlink == 0,
    );
    check(
      '„Cofnij” rozłączenia → ten sam odcisk (para i tematy): ${unlinks - wrongUnlinkBack} z $unlinks',
      wrongUnlinkBack == 0,
    );

    // ---- 4. Every pair linked again with its topics copied, the link undone, the pair put back.
    int wrongRelink = 0, copiedTotal = 0;
    for (final Pair pair in pairs) {
      final PairSnapshot taken = await unlinkPair(
        db,
        pair.id,
        personId: pair.personAId,
      );
      final String unlinked = await memory.fingerprintOf(db);
      final ({int mine, int theirs}) toCopy = await topicsToCopy(
        db,
        pair.personAId,
        pair.personBId,
      );
      final LinkedPair linked = await linkPairWithTopics(
        db,
        pair.personAId,
        pair.personBId,
        copyTopics: true,
        now: _at,
      );
      copiedTotal += linked.copies.length;
      final ({int mine, int theirs}) after = await topicsToCopy(
        db,
        pair.personAId,
        pair.personBId,
      );
      bool right =
          linked.copies.length == toCopy.mine + toCopy.theirs &&
          after.mine == 0 &&
          after.theirs == 0 &&
          linked.copies.every((c) => c.createdAt == _at && c.legacyId == null);
      if (pair == pairs.first) {
        check(
          'import po połączeniu z kopiowaniem tematów odmawia i nic nie zmienia',
          await refuses(
            await memory.fingerprintOf(db),
            madeHere: linked.copies.isEmpty ? null : linked.copies.length,
          ),
        );
      }
      await undoLinkPair(db, linked.pair, copies: linked.copies);
      right &= await memory.fingerprintOf(db) == unlinked;
      await restorePair(db, taken);
      right &= await memory.fingerprintOf(db) == start;
      if (!right) wrongRelink++;
    }
    out.writeln('Kopie tematów przy ponownym połączeniu: $copiedTotal');
    check(
      'połączenie z „Połącz tematy” kopiuje brakujące otwarte tematy w obie strony; „Cofnij” → odcisk sprzed: '
      '${pairs.length - wrongRelink} z ${pairs.length}',
      wrongRelink == 0,
    );
    if (pairs.isNotEmpty) {
      check(
        'import po „Cofnij” połączenia i przywróceniu pary przechodzi',
        await passes(start),
      );
    }

    // ---- 5. The question after a meeting, on the meetings of the last year.
    final DateTime today = DateTime.now();
    final String from = _day(today.subtract(const Duration(days: 365)));
    final String to = _day(today);
    final List<int> meetings = await _ids(
      db,
      "SELECT id FROM meetings WHERE day >= '$from' AND day <= '$to' ORDER BY id",
    );
    int asked = 0, tiles = 0, wrongQuestion = 0, wrongQuestionBack = 0;
    for (final int m in meetings) {
      final List<int> people = await _ids(
        db,
        'SELECT person_id FROM meeting_persons WHERE meeting_id = $m ORDER BY position',
      );
      final String day =
          (await db
                  .customSelect('SELECT day FROM meetings WHERE id = $m')
                  .getSingle())
              .read<String>('day');
      final List<QuestionGroup> q = await readTopicQuestion(
        db,
        people,
        day,
        today,
      );
      if (q.isEmpty) continue;
      asked++;
      final List<int> ids = [
        for (final g in q)
          for (final t in g.topics) ...t.ids,
      ];
      tiles += [for (final g in q) ...g.topics].length;
      // Every tile is an open topic of someone at the meeting; a pair's tile — its two copies.
      bool right = true;
      for (final QuestionGroup g in q) {
        for (final QuestionTopic t in g.topics) {
          final List<int> whose = await _ids(
            db,
            'SELECT tp.person_id FROM topic_persons tp JOIN topics x ON x.id = tp.topic_id '
            'WHERE x.archived_at IS NULL AND tp.topic_id IN (${t.ids.join(',')}) ORDER BY tp.person_id',
          );
          right &=
              whose.length == t.ids.length &&
              whose.every(g.personIds.contains) &&
              t.ids.length == g.personIds.length;
        }
      }
      final ArchivedTopics a = await archiveTopics(db, ids, now: _at);
      right &= a.ids.toSet().containsAll(ids);
      if (!right) wrongQuestion++;
      await undoArchive(db, a);
      if (await memory.fingerprintOf(db) != start) wrongQuestionBack++;
    }
    out.writeln(
      'Pytanie po spotkaniu: spotkań z ostatniego roku ${meetings.length}, z pytaniem $asked, kafelków $tiles',
    );
    check(
      'kafelki pytania to otwarte tematy osób ze spotkania, temat pary raz (obie kopie); odhaczenie obejmuje je wszystkie: '
      '${asked - wrongQuestion} z $asked',
      wrongQuestion == 0,
    );
    check(
      '„Cofnij” odhaczenia z pytania → ten sam odcisk: ${asked - wrongQuestionBack} z $asked',
      wrongQuestionBack == 0,
    );
    if (meetings.isNotEmpty) {
      final List<int> people = await _ids(
        db,
        'SELECT person_id FROM meeting_persons WHERE meeting_id = ${meetings.last}',
      );
      check(
        'spotkanie w przyszłości — bez pytania',
        (await readTopicQuestion(
          db,
          people,
          _day(today.add(const Duration(days: 1))),
          today,
        )).isEmpty,
      );
    }

    // ---- 6. The import guard after each kind of change and after its "Cofnij".
    if (topics.isNotEmpty) {
      final DeletedTopics d = await deleteTopic(db, topics.first);
      check(
        'import po usunięciu tematu odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
      await restoreTopics(db, d);
      check(
        'import po usunięciu i „Cofnij” przechodzi, odcisk jak po imporcie',
        await passes(start),
      );
    }
    if (open.isNotEmpty) {
      final ArchivedTopics a = await archiveTopics(db, [open.first], now: _at);
      check(
        'import po odhaczeniu tematu odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
      await undoArchive(db, a);
      check(
        'import po odhaczeniu i „Cofnij” przechodzi, odcisk jak po imporcie',
        await passes(start),
      );
    }
    if (discussed.isNotEmpty) {
      final ReopenedTopics r = await reopenTopic(db, discussed.first);
      check(
        'import po powrocie tematu do otwartych odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
      await undoReopen(db, r);
      check(
        'import po powrocie i „Cofnij” przechodzi, odcisk jak po imporcie',
        await passes(start),
      );
    }
    if (pairs.isNotEmpty) {
      final PairSnapshot taken = await unlinkPair(
        db,
        pairs.first.id,
        personId: pairs.first.personAId,
        shares: {
          for (final t in await coupleEraTopics(
            db,
            pairs.first.id,
            pairs.first.personAId,
          ))
            t.id: TopicShare.delete,
        },
      );
      check(
        'import po rozłączeniu pary z podziałem tematów odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
      await restorePair(db, taken);
      check(
        'import po rozłączeniu i „Cofnij” przechodzi, odcisk jak po imporcie',
        await passes(start),
      );
    }

    // ---- 7. On samples, without "Cofnij" at the end — a topic added; a correction.
    // Added to a person without a pair: one topic and its link; with a pair: the copy too, at the same moment.
    final List<int> single = await _ids(
      db,
      'SELECT id FROM persons p WHERE NOT EXISTS (SELECT 1 FROM pairs x WHERE x.person_a_id = p.id OR '
      'x.person_b_id = p.id) ORDER BY id LIMIT 1',
    );
    if (single.isNotEmpty) {
      final String rest = await _allBut(db, noTopics);
      final int before = await _n(db, 'SELECT COUNT(*) FROM topics');
      final int id = await addTopic(
        db,
        single.first,
        '  $_testTopic  ',
        label: whenLabel((month: 7, year: 2027)),
        now: _at,
      );
      check(
        'dopisanie tematu (osoba bez pary) dopisuje tylko jego wiersz i łącze, obcięty, bez legacy_id',
        await _allBut(db, noTopics) == rest &&
            await _n(db, 'SELECT COUNT(*) FROM topics') == before + 1 &&
            await _n(
                  db,
                  "SELECT COUNT(*) FROM topics WHERE id = $id AND content = '$_testTopic' AND legacy_id IS NULL "
                  "AND context_label = 'July 2027' AND archived_at IS NULL",
                ) ==
                1,
      );
      check(
        'import po dopisaniu tematu odmawia (wpis spoza kopii) i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db), madeHere: 1),
      );
      await deleteTopic(db, id);
      check(
        'usunięcie dopisanego tematu → odcisk jak po imporcie',
        await memory.fingerprintOf(db) == start,
      );
    }
    if (pairs.isNotEmpty) {
      final int before = await _n(db, 'SELECT COUNT(*) FROM topics');
      final int id = await addTopic(
        db,
        pairs.first.personAId,
        _testTopic,
        now: _at,
      );
      final int copies = await _n(
        db,
        "SELECT COUNT(*) FROM topics t JOIN topic_persons p ON p.topic_id = t.id WHERE t.content = '$_testTopic' "
        'AND p.person_id = ${pairs.first.personBId}',
      );
      check(
        'dopisanie tematu osobie w parze dopisuje też kopię drugiej osobie',
        await _n(db, 'SELECT COUNT(*) FROM topics') == before + 2 &&
            copies == 1,
      );
      await deleteTopic(db, id);
      check(
        'usunięcie tematu pary zabiera obie kopie → odcisk jak po imporcie',
        await memory.fingerprintOf(db) == start,
      );
    }
    // A correction: the text as stored writes nothing; a new one changes the topic and its copy, nothing else.
    final List<int> sample = open.take(10).toList();
    int wrongNoop = 0, wrongCorrect = 0;
    for (int i = 0; i < sample.length; i++) {
      final Topic t = await (db.select(
        db.topics,
      )..where((r) => r.id.equals(sample[i]))).getSingle();
      final String noop = await memory.fingerprintOf(db);
      if (await updateTopic(db, t.id, t.content, label: t.contextLabel) ||
          await memory.fingerprintOf(db) != noop) {
        wrongNoop++;
      }
      final String rest = await _allBut(db, noTopics);
      final Set<String> before = await _rowsOf(db);
      await updateTopic(db, t.id, '$_testCorrection $i', label: t.contextLabel);
      final Set<String> changed = (await _rowsOf(db)).difference(before);
      if (await _allBut(db, noTopics) != rest ||
          changed.isEmpty ||
          changed.length > 2 ||
          await _n(
                db,
                "SELECT COUNT(*) FROM topics WHERE id = ${t.id} AND content = '$_testCorrection $i'",
              ) !=
              1) {
        wrongCorrect++;
      }
    }
    check(
      'poprawka bez zmian niczego nie zapisuje: ${sample.length - wrongNoop} z ${sample.length}',
      wrongNoop == 0,
    );
    check(
      'poprawka zmienia tylko temat i jego kopię u pary: ${sample.length - wrongCorrect} z ${sample.length}',
      wrongCorrect == 0,
    );
    if (sample.isNotEmpty) {
      check(
        'import po poprawce tematu odmawia i nic nie zmienia',
        await refuses(await memory.fingerprintOf(db)),
      );
    }
  } finally {
    await db.close();
  }

  final String sourceAfter = await _sha256(file);
  check('plik kopii nietknięty', sourceBefore == sourceAfter);
  return ok;
}

Future<int> _openCount(FriendsheetDatabase db) =>
    _n(db, 'SELECT COUNT(*) FROM topics WHERE archived_at IS NULL');

/// The rows of `topics` and `topic_persons` as text — compared in memory, never printed.
Future<Set<String>> _rowsOf(FriendsheetDatabase db) async => {
  for (final String t in ['topics', 'topic_persons'])
    for (final r in await db.customSelect('SELECT * FROM $t').get())
      '$t ${jsonEncode(r.data.map((k, v) => MapEntry(k, '$v')))}',
};

Future<List<int>> _ids(FriendsheetDatabase db, String sql) async => [
  for (final r in await db.customSelect(sql).get())
    r.data.values.single! as int,
];

/// A digest of every table whole, but each table in [but] without the rows matching its condition.
Future<String> _allBut(FriendsheetDatabase db, Map<String, String> but) async {
  final List<String> parts = [];
  for (final r
      in await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
          )
          .get()) {
    final String t = r.read<String>('name');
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

/// SHA-256 of the rows [sql] returns, in a fixed order — never printed whole, never with a value.
Future<String> _digest(FriendsheetDatabase db, String sql) async {
  final List<String> lines = [
    for (final r in await db.customSelect(sql).get())
      jsonEncode(r.data.map((k, v) => MapEntry(k, '$v'))),
  ]..sort();
  return sha256.convert(utf8.encode(lines.join('\n'))).toString();
}

Future<int> _n(FriendsheetDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).data.values.single! as int;

Future<String> _sha256(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
