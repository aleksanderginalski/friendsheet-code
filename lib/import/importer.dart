// The import of the first version's copy (ISSUE-004). It can run from scratch any number of times until the switch
// (ISSUE-023); each run replaces what an earlier run wrote.
//
// All or nothing: the whole import is one SQLite transaction — delete what the last import wrote, write the copy,
// compare the result with the copy field by field, commit. Interrupted anywhere before the commit (the phone switched
// off, the app killed, an error, a difference) SQLite rolls the transaction back from its journal, and the data stays
// as it was (https://www.sqlite.org/atomiccommit.html). The copy file is only read.
//
// Every `id` is given here, never by AUTOINCREMENT: `sqlite_sequence` remembers the highest number after the rows are
// deleted, so a second import would get other ids and another fingerprint (ADR-001). The order is ADR-001's: by
// `createdAt`, then by `legacy_id`.

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';

import '../app/polish.dart';
import '../data/database.dart';
import 'compare.dart';
import 'firebase_copy.dart';
import 'import_record.dart';
import 'polish_day.dart';

/// What an import did: the numbers in the file and in the database, or why nothing changed.
class ImportReport {
  const ImportReport({
    required this.problems,
    required this.inFile,
    required this.inDatabase,
  });

  /// Empty exactly when the import is committed. Otherwise the database is as it was before.
  final List<ImportProblem> problems;

  /// The control numbers of the file ([controlCountLabels]); null when the file could not be read.
  final Map<String, int>? inFile;

  /// The control numbers of the database after the import — or of the untouched database when it was refused.
  final Map<String, int> inDatabase;

  bool get imported => problems.isEmpty;
}

/// The control numbers, in the order the "Stan danych" screen (ISSUE-005) and `tool/import_check.dart` show them —
/// the numbers of vault kickoff/RECON.md and a few more.
const List<String> controlCountLabels = [
  'spotkania',
  'spotkania bez uczestników',
  'spotkania z notatką',
  'notatki',
  'uczestnictwa',
  'aktywności przy spotkaniach',
  'osoby',
  'osoby z urodzinami',
  'osoby z ksywką',
  'ksywki',
  'pary',
  'aktywności',
  'aktywności główne',
  'grupy',
  'przypisania do grup',
  'tematy',
  'tematy w archiwum',
];

/// Reads [file] (only reads it) and imports it — see [importCopy].
Future<ImportReport> importCopyFile(
  FriendsheetDatabase db,
  File file, {
  void Function(String step)? onStep,
  ImportMemory? memory,
}) async {
  final Object? json;
  try {
    json = jsonDecode(await file.readAsString());
  } on FileSystemException {
    return _refused(db, 'plik: nie da się go odczytać jako tekstu UTF-8');
  } on FormatException {
    return _refused(db, 'plik: to nie jest JSON');
  }
  return importCopy(db, json, onStep: onStep, memory: memory);
}

/// Imports the decoded JSON of a copy into [db], replacing what an earlier import wrote.
///
/// Refuses — and changes nothing — when the copy has a problem ([readFirebaseCopy]), when the database holds anything
/// made in this app (it could not come back from the file), when the data changed since the last import ([memory] —
/// ISSUE-010, D4 = a: a correction or a deletion here would be undone), or when the written data differs from the copy
/// in any field or number. After a committed import [memory] remembers the new fingerprint. Without [memory] (the PC
/// tool's database in memory, tests of other things) there is no record to compare. [onStep] is for tests: it is
/// called inside the transaction after `deleted`, `written` and `compared`, and an exception thrown there interrupts
/// the import like a crash would.
Future<ImportReport> importCopy(
  FriendsheetDatabase db,
  Object? json, {
  void Function(String step)? onStep,
  ImportMemory? memory,
}) async {
  final CopyReading reading = readFirebaseCopy(json);
  final FirebaseCopy? copy = reading.copy;
  if (copy == null) {
    return ImportReport(
      problems: reading.problems,
      inFile: null,
      inDatabase: await countsInDatabase(db),
    );
  }
  final Map<String, int> inFile = countsInCopy(copy);

  final int madeHere = await recordsMadeInThisApp(db);
  if (madeHere > 0) {
    return ImportReport(
      problems: [ImportProblem(madeHereMessage(madeHere), 1)],
      inFile: inFile,
      inDatabase: await countsInDatabase(db),
    );
  }
  // D4 = a (ISSUE-010): anything changed here since the last import — a correction, a deletion — stops it. An empty
  // database has nothing to lose; a database without a record (or with an unreadable one) cannot be vouched for.
  if (memory != null && !await _isEmpty(db)) {
    final String? last = await memory.lastFingerprint();
    if (last == null || last != await memory.fingerprintOf(db)) {
      return ImportReport(
        problems: const [ImportProblem(changedHereMessage, 1)],
        inFile: inFile,
        inDatabase: await countsInDatabase(db),
      );
    }
  }

  try {
    await db.transaction(() async {
      await _deleteImported(db);
      onStep?.call('deleted');
      await _write(db, copy);
      onStep?.call('written');
      final List<ImportProblem> diffs = [
        ...await compareWithCopy(db, copy),
        ..._differentCounts(inFile, await countsInDatabase(db)),
      ];
      onStep?.call('compared');
      if (diffs.isNotEmpty) throw _Mismatch(diffs);
    });
  } on _Mismatch catch (mismatch) {
    return ImportReport(
      problems: [
        for (final ImportProblem p in mismatch.diffs)
          ImportProblem('po zapisie, import cofnięty — ${p.message}', p.count),
      ],
      inFile: inFile,
      inDatabase: await countsInDatabase(db),
    );
  }
  if (memory != null) {
    try {
      await memory.remember(await memory.fingerprintOf(db));
    } on Object {
      // Not remembered: the next import refuses — the safe side; the way out is the restore of the state before.
    }
  }
  return ImportReport(
    problems: const [],
    inFile: inFile,
    inDatabase: await countsInDatabase(db),
  );
}

/// The refusal when records made in this app exist (D5 = a, ISSUE-010: the number in the sentence, hard spaces).
String madeHereMessage(int n) => n == 1
    ? 'w\u00a0aplikacji jest 1\u00a0wpis, którego nie ma w\u00a0żadnej kopii — import by go skasował'
    : 'w\u00a0aplikacji ${plural(n, 'jest', 'są', 'jest')} $n\u00a0${plural(n, 'wpis', 'wpisy', 'wpisów')}, '
          'których nie ma w\u00a0żadnej kopii — import by je skasował';

/// The refusal when the data changed since the last import (D4 = a, ISSUE-010).
const String changedHereMessage =
    'w\u00a0aplikacji są zmiany, których nie ma w\u00a0żadnej kopii — import by je cofnął';

/// Whether nothing is in the journal — nothing an import could undo.
Future<bool> _isEmpty(GeneratedDatabase db) async =>
    await _count(
      db,
      'SELECT (SELECT COUNT(*) FROM meetings) + (SELECT COUNT(*) FROM persons) + '
      '(SELECT COUNT(*) FROM activities) + (SELECT COUNT(*) FROM friend_groups) + '
      '(SELECT COUNT(*) FROM topics) + (SELECT COUNT(*) FROM media)',
    ) ==
    0;

/// Records that no copy holds: made in this app (no `legacy_id`) or photos. None can exist before ISSUE-009 and
/// ISSUE-017; until a task decides what a new import does with them, the import refuses rather than delete them.
Future<int> recordsMadeInThisApp(GeneratedDatabase db) async {
  int total = 0;
  for (final String table in const [
    'meetings',
    'persons',
    'activities',
    'friend_groups',
    'topics',
  ]) {
    total += await _count(
      db,
      'SELECT COUNT(*) FROM $table WHERE legacy_id IS NULL',
    );
  }
  for (final String table in const ['media', 'meeting_media', 'person_media']) {
    total += await _count(db, 'SELECT COUNT(*) FROM $table');
  }
  return total;
}

/// The control numbers of [copy], under [controlCountLabels].
Map<String, int> countsInCopy(FirebaseCopy copy) {
  int sum<T>(List<T> items, int Function(T) count) =>
      items.fold(0, (total, item) => total + count(item));
  final List<int> values = [
    copy.meetings.length,
    copy.meetings.where((m) => m.participantIds.isEmpty).length,
    copy.meetings.where((m) => m.notes.isNotEmpty).length,
    sum(copy.meetings, (m) => m.notes.length),
    sum(copy.meetings, (m) => m.participantIds.length),
    sum(copy.meetings, (m) => m.categoryIds.length),
    copy.persons.length,
    copy.persons.where((p) => p.birthDayMonth != null).length,
    copy.persons.where((p) => p.nicknames.isNotEmpty).length,
    sum(copy.persons, (p) => p.nicknames.length),
    copy.persons.where((p) => p.partnerId != null).length ~/ 2,
    copy.activities.length,
    copy.activities.where((a) => a.parentId == null).length,
    copy.groups.length,
    sum(copy.groups, (g) => g.personIds.length),
    copy.topics.length,
    copy.topics.where((t) => t.archivedAt != null).length,
  ];
  return Map.fromIterables(controlCountLabels, values);
}

/// The control numbers of [db], under [controlCountLabels] — counted with SQL, apart from [countsInCopy].
Future<Map<String, int>> countsInDatabase(GeneratedDatabase db) async {
  const List<String> queries = [
    'SELECT COUNT(*) FROM meetings',
    'SELECT COUNT(*) FROM meetings m WHERE NOT EXISTS '
        '(SELECT 1 FROM meeting_persons mp WHERE mp.meeting_id = m.id)',
    'SELECT COUNT(DISTINCT meeting_id) FROM notes',
    'SELECT COUNT(*) FROM notes',
    'SELECT COUNT(*) FROM meeting_persons',
    'SELECT COUNT(*) FROM meeting_activities',
    'SELECT COUNT(*) FROM persons',
    'SELECT COUNT(*) FROM persons WHERE birth_month IS NOT NULL',
    'SELECT COUNT(DISTINCT person_id) FROM nicknames',
    'SELECT COUNT(*) FROM nicknames',
    'SELECT COUNT(*) FROM pairs',
    'SELECT COUNT(*) FROM activities',
    'SELECT COUNT(*) FROM activities WHERE parent_id IS NULL',
    'SELECT COUNT(*) FROM friend_groups',
    'SELECT COUNT(*) FROM group_members',
    'SELECT COUNT(*) FROM topics',
    'SELECT COUNT(*) FROM topics WHERE archived_at IS NOT NULL',
  ];
  return Map.fromIterables(controlCountLabels, [
    for (final String sql in queries) await _count(db, sql),
  ]);
}

Future<int> _count(GeneratedDatabase db, String sql) async =>
    (await db.customSelect(sql).getSingle()).data.values.single! as int;

List<ImportProblem> _differentCounts(
  Map<String, int> inFile,
  Map<String, int> inDatabase,
) => [
  for (final String label in controlCountLabels)
    if (inFile[label] != inDatabase[label])
      ImportProblem(
        'liczba „$label” — w pliku ${inFile[label]}, w bazie ${inDatabase[label]}',
        1,
      ),
];

Future<ImportReport> _refused(FriendsheetDatabase db, String message) async =>
    ImportReport(
      problems: [ImportProblem(message, 1)],
      inFile: null,
      inDatabase: await countsInDatabase(db),
    );

class _Mismatch implements Exception {
  const _Mismatch(this.diffs);

  final List<ImportProblem> diffs;
}

/// Deletes what an import wrote, children before parents (foreign keys are on). The photo tables are not touched: the
/// import refuses when they hold anything ([recordsMadeInThisApp]).
Future<void> _deleteImported(FriendsheetDatabase db) async {
  for (final String table in const [
    'notes',
    'meeting_persons',
    'meeting_activities',
    'nicknames',
    'pairs',
    'group_members',
    'topic_persons',
    'meetings',
    'topics',
    'friend_groups',
    'persons',
    // One statement: SQLite checks the activity's own foreign key at the end of it.
    'activities',
  ]) {
    await db.customStatement('DELETE FROM $table');
  }
}

/// Numbers [items] 1, 2, 3… by `createdAt` (none first), then by `legacy_id` (ADR-001).
Map<String, int> _numbered<T>(
  List<T> items,
  DateTime? Function(T) createdAt,
  String Function(T) legacyId,
) {
  final List<T> sorted = [...items]
    ..sort((a, b) {
      final DateTime? ca = createdAt(a);
      final DateTime? cb = createdAt(b);
      final int byTime = ca == null
          ? (cb == null ? 0 : -1)
          : (cb == null ? 1 : ca.compareTo(cb));
      return byTime != 0 ? byTime : legacyId(a).compareTo(legacyId(b));
    });
  return {for (int i = 0; i < sorted.length; i++) legacyId(sorted[i]): i + 1};
}

/// Writes [copy] by data-model.md → Map, parents before children.
Future<void> _write(FriendsheetDatabase db, FirebaseCopy copy) async {
  final Map<String, int> meetingIds = _numbered(
    copy.meetings,
    (m) => m.createdAt,
    (m) => m.legacyId,
  );
  final Map<String, int> personIds = _numbered(
    copy.persons,
    (p) => p.createdAt,
    (p) => p.legacyId,
  );
  final Map<String, int> activityIds = _numbered(
    copy.activities,
    (a) => a.createdAt,
    (a) => a.legacyId,
  );
  final Map<String, int> groupIds = _numbered(
    copy.groups,
    (g) => g.createdAt,
    (g) => g.legacyId,
  );
  final Map<String, int> topicIds = _numbered(
    copy.topics,
    (t) => t.createdAt,
    (t) => t.legacyId,
  );

  final List<CopyMeeting> meetings = [
    ...copy.meetings,
  ]..sort((a, b) => meetingIds[a.legacyId]!.compareTo(meetingIds[b.legacyId]!));

  // Notes: numbered by their meeting's id, then by their place in it.
  final List<NotesCompanion> notes = [];
  for (final CopyMeeting m in meetings) {
    for (int i = 0; i < m.notes.length; i++) {
      notes.add(
        NotesCompanion.insert(
          id: Value(notes.length + 1),
          meetingId: meetingIds[m.legacyId]!,
          position: i,
          content: m.notes[i],
        ),
      );
    }
  }

  // Pairs: one row for two people who point at each other (ADR-003), numbered by the lower person id.
  final Map<int, (int, DateTime)> pairByLowerId = {};
  for (final CopyPerson p in copy.persons) {
    final String? partner = p.partnerId;
    if (partner == null) continue;
    final int self = personIds[p.legacyId]!;
    final int other = personIds[partner]!;
    if (self < other) pairByLowerId[self] = (other, p.partnerLinkedAt!);
  }
  final List<int> pairOrder = pairByLowerId.keys.toList()..sort();

  await db.batch((b) {
    // Activities: the top level first, so every parent exists when its child arrives.
    final List<CopyActivity> activities = [
      ...copy.activities.where((a) => a.parentId == null),
      ...copy.activities.where((a) => a.parentId != null),
    ];
    b.insertAll(db.activities, [
      for (final CopyActivity a in activities)
        ActivitiesCompanion.insert(
          id: Value(activityIds[a.legacyId]!),
          legacyId: Value(a.legacyId),
          name: a.name,
          icon: a.icon,
          parentId: Value(a.parentId == null ? null : activityIds[a.parentId]!),
          isSelectable: a.isSelectable,
          createdAt: a.createdAt,
        ),
    ]);
    b.insertAll(db.persons, [
      for (final CopyPerson p in copy.persons)
        PersonsCompanion.insert(
          id: Value(personIds[p.legacyId]!),
          legacyId: Value(p.legacyId),
          firstName: p.firstName,
          lastName: Value(p.lastName),
          birthMonth: Value(_birth(p)?.$1),
          birthDay: Value(_birth(p)?.$2),
          createdAt: p.createdAt,
        ),
    ]);
    b.insertAll(db.nicknames, [
      for (final CopyPerson p in copy.persons)
        for (int i = 0; i < p.nicknames.length; i++)
          NicknamesCompanion.insert(
            personId: personIds[p.legacyId]!,
            position: i,
            content: p.nicknames[i],
          ),
    ]);
    b.insertAll(db.pairs, [
      for (int i = 0; i < pairOrder.length; i++)
        PairsCompanion.insert(
          id: Value(i + 1),
          personAId: pairOrder[i],
          personBId: pairByLowerId[pairOrder[i]]!.$1,
          linkedAt: pairByLowerId[pairOrder[i]]!.$2,
        ),
    ]);
    b.insertAll(db.meetings, [
      for (final CopyMeeting m in meetings)
        MeetingsCompanion.insert(
          id: Value(meetingIds[m.legacyId]!),
          legacyId: Value(m.legacyId),
          name: m.name,
          day: polishCalendarDay(m.date),
          weight: m.weight,
          createdAt: m.createdAt,
          updatedAt: m.updatedAt,
        ),
    ]);
    b.insertAll(db.notes, notes);
    b.insertAll(db.meetingPersons, [
      for (final CopyMeeting m in meetings)
        for (int i = 0; i < m.participantIds.length; i++)
          MeetingPersonsCompanion.insert(
            meetingId: meetingIds[m.legacyId]!,
            personId: personIds[m.participantIds[i]]!,
            position: i,
          ),
    ]);
    b.insertAll(db.meetingActivities, [
      for (final CopyMeeting m in meetings)
        for (int i = 0; i < m.categoryIds.length; i++)
          MeetingActivitiesCompanion.insert(
            meetingId: meetingIds[m.legacyId]!,
            activityId: activityIds[m.categoryIds[i]]!,
            position: i,
          ),
    ]);
    b.insertAll(db.friendGroups, [
      for (final CopyGroup g in copy.groups)
        FriendGroupsCompanion.insert(
          id: Value(groupIds[g.legacyId]!),
          legacyId: Value(g.legacyId),
          name: g.name,
          icon: Value(g.icon),
          createdAt: Value(g.createdAt),
        ),
    ]);
    b.insertAll(db.groupMembers, [
      for (final CopyGroup g in copy.groups)
        for (int i = 0; i < g.personIds.length; i++)
          GroupMembersCompanion.insert(
            groupId: groupIds[g.legacyId]!,
            personId: personIds[g.personIds[i]]!,
            position: i,
          ),
    ]);
    b.insertAll(db.topics, [
      for (final CopyTopic t in copy.topics)
        TopicsCompanion.insert(
          id: Value(topicIds[t.legacyId]!),
          legacyId: Value(t.legacyId),
          content: t.text,
          contextLabel: Value(t.contextLabel),
          createdAt: t.createdAt,
          archivedAt: Value(t.archivedAt),
        ),
    ]);
    b.insertAll(db.topicPersons, [
      for (final CopyTopic t in copy.topics)
        TopicPersonsCompanion.insert(
          topicId: topicIds[t.legacyId]!,
          personId: personIds[t.personId]!,
        ),
    ]);
  });
}

(int, int)? _birth(CopyPerson p) {
  final String? text = p.birthDayMonth;
  return text == null ? null : parseBirthDayMonth(text);
}
