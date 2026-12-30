// The check of ISSUE-019 on a PC: the shared story counts the real copy's meetings right.
//
//   dart run tool/story_check.dart <path to firebase-konto.json>
//
// The story's rules are written out again below, the plainest way, and run straight on the copy's records — each
// meeting's year from its instant in the Polish calendar. The new code (lib/story/) runs on the copy imported into a
// database in memory, with the app's own importer — no file with the data is ever written. Whose story: every person,
// every pair and every group. For each of them, every "at least N of M" and every year: the same meetings in the same
// order, the same numbers in the list of N, in the bar of years and on the button that proposes an N. For every one of
// those lists: folding loses and doubles nothing, keeps one year and one name together, and joins two different names
// only when they differ by a number at the end. Notes, others present, frequent activities and topics are compared too.
// At the end the fingerprint of the database equals the one right after the import: reading changed nothing.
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
import 'package:friendsheet/story/story_data.dart';
import 'package:friendsheet/story/story_rules.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/story_check.dart <copy.json>');
    exitCode = 64;
    return;
  }
  exitCode = await runStoryCheck(File(args.single), stdout) ? 0 : 1;
}

/// Whose story is checked: the people by the first version's ids.
class _Choice {
  const _Choice(this.kind, this.people);

  final String kind;
  final Set<String> people;
}

/// A meeting of the copy with what the recount needs.
class _OldMeeting {
  _OldMeeting(this.copy, Map<String, String?> parentOf)
    : day = polishCalendarDay(copy.date),
      people = copy.participantIds.toSet(),
      shownActivities = {
        for (final String a in copy.categoryIds)
          if (!copy.categoryIds.any((other) => parentOf[other] == a)) a,
      };

  final CopyMeeting copy;
  final String day;
  final Set<String> people;

  /// Without a parent that stands together with its own child.
  final Set<String> shownActivities;

  int get year => int.parse(day.substring(0, 4));
}

/// The full check of the copy in [file]; whether everything agrees.
Future<bool> runStoryCheck(File file, StringSink out) async {
  final CopyReading reading = readFirebaseCopy(
    jsonDecode(await file.readAsString()),
  );
  final FirebaseCopy? copy = reading.copy;
  if (copy == null) {
    out.writeln(
      'NIEZGODNE kopia nie do wczytania: ${reading.problems.length} rodzajów problemów',
    );
    return false;
  }
  final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase.memory());
  try {
    final InMemoryImportMemory memory = InMemoryImportMemory();
    final ImportReport report = await importCopyFile(db, file, memory: memory);
    if (!report.imported) {
      out.writeln('NIEZGODNE import do bazy w pamięci');
      return false;
    }
    final String afterImport = await memory.fingerprintOf(db);
    final Map<String, int> person = await _byLegacy(db, 'persons');
    final Map<String, int> meeting = await _byLegacy(db, 'meetings');
    final Map<String, int> activity = await _byLegacy(db, 'activities');

    final StoryData data = await readStory(db, today: '2026-12-14');
    bool ok = true;
    void verdict(String what, int bad) {
      out.writeln('${bad == 0 ? 'OK' : 'NIEZGODNE'} $what: niezgodnych $bad');
      ok &= bad == 0;
    }

    final Map<String, String?> parentOf = {
      for (final CopyActivity a in copy.activities) a.legacyId: a.parentId,
    };
    // The newest day first, on one day the latest entered; the id decides the rest (compared as sets of one moment).
    final List<_OldMeeting> old =
        [
          for (final CopyMeeting m in copy.meetings) _OldMeeting(m, parentOf),
        ]..sort((a, b) {
          final int byDay = b.day.compareTo(a.day);
          if (byDay != 0) return byDay;
          final int byEntry = b.copy.createdAt.compareTo(a.copy.createdAt);
          return byEntry != 0
              ? byEntry
              : meeting[b.copy.legacyId]!.compareTo(meeting[a.copy.legacyId]!);
        });

    // 1. Every meeting as it was read: day, people in their order, notes in full, activities.
    int badMeetings = data.meetings.length == old.length ? 0 : 1;
    for (int i = 0; i < old.length && i < data.meetings.length; i++) {
      final _OldMeeting want = old[i];
      final StoryMeeting got = data.meetings[i];
      if (got.id != meeting[want.copy.legacyId] ||
          got.day != want.day ||
          got.name != want.copy.name ||
          !_same(got.notes, want.copy.notes) ||
          !_same(got.personIds, [
            for (final String p in want.copy.participantIds) person[p]!,
          ]) ||
          !_sameSet(got.activityIds, [
            for (final String a in want.shownActivities) activity[a]!,
          ])) {
        badMeetings++;
      }
    }
    out.writeln(
      'Spotkania: ${old.length}, notatki: '
      '${old.fold<int>(0, (sum, m) => sum + m.copy.notes.length)}',
    );
    verdict('odczyt spotkań, osób, notatek i aktywności', badMeetings);

    final List<_Choice> choices = [
      for (final CopyPerson p in copy.persons) _Choice('osoby', {p.legacyId}),
      for (final CopyPerson p in copy.persons)
        if (p.partnerId case final String partner
            when p.legacyId.compareTo(partner) < 0)
          _Choice('pary', {p.legacyId, partner}),
      for (final CopyGroup g in copy.groups)
        if (g.personIds.isNotEmpty) _Choice('grupy', g.personIds.toSet()),
    ];
    int lists = 0, rows = 0, neverComplete = 0, series = 0, inSeries = 0;
    int biggestSeries = 0;
    int badLists = 0, badYears = 0, badChoices = 0, badFolding = 0;
    int badFrequent = 0, badOpening = 0, badTopics = 0, topicLists = 0;

    for (final _Choice c in choices) {
      final Set<int> people = {for (final String p in c.people) person[p]!};
      final int m = people.length;
      List<_OldMeeting> atLeast(int n) => [
        for (final _OldMeeting o in old)
          if (o.people.where(c.people.contains).length >= n) o,
      ];
      if (c.kind == 'grupy' && atLeast(m).isEmpty) neverComplete++;

      for (int n = 1; n <= m; n++) {
        final List<_OldMeeting> want = atLeast(n);
        final List<StoryMeeting> got = storyMeetings(
          data.meetings,
          people,
          atLeast: n,
        );
        final Map<int, int> years = storyYears(got);
        final Set<int> wantYears = {for (final o in want) o.year};
        if (years.length != wantYears.length ||
            wantYears.any(
              (y) => years[y] != want.where((o) => o.year == y).length,
            )) {
          badYears++;
        }
        for (final int? year in <int?>[null, ...wantYears]) {
          final List<_OldMeeting> wantIn = [
            for (final o in want)
              if (year == null || o.year == year) o,
          ];
          final List<StoryMeeting> gotIn = [
            for (final g in got)
              if (year == null || g.year == year) g,
          ];
          lists++;
          rows += wantIn.length;
          if (!_same(
            [for (final o in wantIn) meeting[o.copy.legacyId]!],
            [for (final g in gotIn) g.id],
          )) {
            badLists++;
          }

          final List<StoryEntry> entries = foldStory(gotIn);
          if (!_foldedRight(gotIn, entries)) badFolding++;
          if (n == m && year != null) {
            for (final StoryEntry e in entries.where((e) => e.isSeries)) {
              series++;
              inSeries += e.meetings.length;
              if (e.meetings.length > biggestSeries) {
                biggestSeries = e.meetings.length;
              }
            }
          }

          final Map<int, int> wantOften = {};
          for (final o in wantIn) {
            for (final String a in o.shownActivities) {
              wantOften[activity[a]!] = (wantOften[activity[a]!] ?? 0) + 1;
            }
          }
          final List<({int id, int meetings})> often = frequentIn(
            gotIn,
            tie: data.compareActivities,
          );
          final List<int> highest = wantOften.values.toList()
            ..sort((a, b) => b.compareTo(a));
          if (!_same(
                [for (final a in often) a.meetings],
                [...highest.take(4)],
              ) ||
              often.any((a) => wantOften[a.id] != a.meetings)) {
            badFrequent++;
          }
        }
      }

      // The list of N — the whole history and every year with any of them.
      final Set<int> anyYears = {for (final o in atLeast(1)) o.year};
      for (final int? year in <int?>[null, ...anyYears]) {
        final List<int> counts = [
          for (int n = 1; n <= m; n++)
            atLeast(n).where((o) => year == null || o.year == year).length,
        ];
        final List<Attendance> got = attendanceChoices([
          for (final g in data.meetings)
            if (year == null || g.year == year) g,
        ], people);
        final List<Attendance> want = [
          for (int n = m; n >= 1; n--)
            if (n == m || counts[n - 1] > counts[n])
              Attendance(n, counts[n - 1]),
        ];
        if (!_same(got, want)) badChoices++;
      }

      // The year it opens on, as if today were 2026-12-14.
      final Set<int> together = {
        for (final o in atLeast(m == 1 ? 1 : 2)) o.year,
      };
      final Iterable<int> past = together.where((y) => y <= 2026);
      final int? wantOpening = together.isEmpty
          ? null
          : past.isNotEmpty
          ? past.reduce((a, b) => a > b ? a : b)
          : together.reduce((a, b) => a < b ? a : b);
      if (storyOpeningYear(data.meetings, people, thisYear: 2026) !=
          wantOpening) {
        badOpening++;
      }

      for (final int? year in <int?>[null, 2025, 2026]) {
        Set<String> texts(bool Function(CopyTopic t) take) => {
          for (final CopyTopic t in copy.topics)
            if (c.people.contains(t.personId) && take(t))
              t.text.trim().toLowerCase(),
        };
        final Set<String> open = texts((t) => t.archivedAt == null);
        final Set<String> discussed = texts(
          (t) =>
              t.archivedAt != null &&
              (year == null ||
                  polishCalendarDay(t.archivedAt!).startsWith('$year')),
        );
        final ({List<SharedTopic> discussed, List<SharedTopic> open}) got =
            storyTopics(data.topics, [...people], year: year);
        topicLists++;
        if (!_sameSet([
              for (final t in got.open) t.content.trim().toLowerCase(),
            ], open) ||
            !_sameSet([
              for (final t in got.discussed) t.content.trim().toLowerCase(),
            ], discussed)) {
          badTopics++;
        }
      }
    }

    int count(String kind) => choices.where((c) => c.kind == kind).length;
    out.writeln(
      'Czyja historia: osób ${count('osoby')}, par ${count('pary')}, grup ${count('grupy')} '
      '(nigdy w komplecie: $neverComplete); porównanych list $lists, wierszy $rows',
    );
    verdict('spotkania i ich kolejność (każde N, każdy rok)', badLists);
    verdict('lata z liczbą spotkań', badYears);
    verdict('lista „co najmniej N z M”', badChoices);
    verdict('rok, na którym się otwiera', badOpening);
    verdict('najczęstsze aktywności', badFrequent);
    out.writeln(
      'Zwinięte wpisy (wszyscy, rok po roku): $series, w nich spotkań $inSeries, największy $biggestSeries',
    );
    verdict('zwijanie: nic nie ginie, nic nie jest dwa razy', badFolding);
    verdict('tematy ($topicLists list)', badTopics);

    final String afterReading = await memory.fingerprintOf(db);
    out.writeln('Odcisk po odczycie: ${afterReading.substring(0, 16)}');
    verdict(
      'odczyt nic nie zmienił, odcisk jak po imporcie',
      afterReading == afterImport ? 0 : 1,
    );
    return ok;
  } finally {
    await db.close();
  }
}

/// Whether [entries] hold every one of [meetings] once, each entry one year, one name — or names that differ only by a
/// number at the end — and no name of a year stands in two entries.
bool _foldedRight(List<StoryMeeting> meetings, List<StoryEntry> entries) {
  final List<int> ids = [
    for (final StoryEntry e in entries)
      for (final StoryMeeting m in e.meetings) m.id,
  ];
  if (ids.length != meetings.length ||
      !_sameSet(ids, [for (final m in meetings) m.id])) {
    return false;
  }
  final Set<(int, String)> seen = {};
  for (final StoryEntry e in entries) {
    final Set<int> years = {for (final m in e.meetings) m.year};
    if (years.length != 1) return false;
    final Set<String> names = {
      for (final m in e.meetings) m.name.trim().toLowerCase(),
    };
    for (final String name in names) {
      if (!seen.add((years.single, name))) return false;
    }
    if (names.length > 1 && {for (final n in names) _plain(n)}.length != 1) {
      return false;
    }
  }
  return true;
}

/// A name's letters without Polish marks, up to the last letter before the number at the end — a second way of saying
/// what `seriesKey` says, without its expression.
String _plain(String name) {
  const String from = 'ąćęłńóśźż', to = 'acelnoszz';
  final List<String> words = [
    for (final String w in name.split(RegExp(r'\s+')))
      [
        for (final String c in w.split(''))
          from.contains(c) ? to[from.indexOf(c)] : c,
      ].join(),
  ];
  String text = words.where((w) => w.isNotEmpty).join(' ');
  bool number = false;
  while (text.isNotEmpty) {
    final String last = text[text.length - 1];
    if ('0123456789'.contains(last)) {
      number = true;
    } else if (!' #.,:;-–()'.contains(last)) {
      break;
    }
    text = text.substring(0, text.length - 1);
  }
  if (number) {
    for (final String joint in const [' nr', ' cz', ' vol']) {
      if (text.endsWith(joint)) {
        text = text.substring(0, text.length - joint.length);
      }
    }
  }
  return text.trim();
}

Future<Map<String, int>> _byLegacy(
  FriendsheetDatabase db,
  String table,
) async => {
  for (final QueryRow r
      in await db
          .customSelect(
            'SELECT id, legacy_id FROM $table WHERE legacy_id IS NOT NULL',
          )
          .get())
    r.read<String>('legacy_id'): r.read<int>('id'),
};

bool _same<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _sameSet<T>(Iterable<T> a, Iterable<T> b) {
  final Set<T> x = a.toSet(), y = b.toSet();
  return x.length == y.length && x.containsAll(y) && x.length == a.length;
}
