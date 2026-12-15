// The field-by-field comparison of the database with the copy (ISSUE-004, AC-2): every record by its old id, every
// field of data-model.md → Map, every list with its order. Only the fields of Map → skipped stay out; the meeting's day
// is compared with its day in the Polish calendar instead of the old instant (ADR-002).
//
// Written apart from the write on purpose: it reads the database with SQL, joined on `legacy_id`, never through the
// import's maps of ids, and it converts back (a birthday to `MM-DD`, a stored instant to an instant) instead of
// converting forward again. A mistake in the write therefore cannot repeat itself here. The import runs it inside its
// transaction — any difference rolls everything back — and `tool/import_check.dart` prints its result.

import 'package:drift/drift.dart';

import 'firebase_copy.dart';
import 'polish_day.dart';

/// The differences between [db] and [copy], each told without a value. Empty when the two are the same.
Future<List<ImportProblem>> compareWithCopy(
  GeneratedDatabase db,
  FirebaseCopy copy,
) async {
  final _Comparison c = _Comparison(db);
  await c.meetings(copy.meetings);
  await c.persons(copy.persons);
  await c.activities(copy.activities);
  await c.groups(copy.groups);
  await c.topics(copy.topics);
  return c.diffs.toList();
}

class _Comparison {
  _Comparison(this.db);

  final GeneratedDatabase db;
  final ProblemList diffs = ProblemList();

  Future<void> meetings(List<CopyMeeting> copy) async {
    const String kind = 'spotkanie';
    final Map<String, Map<String, Object?>> rows = await _byLegacyId(
      kind,
      'SELECT legacy_id, name, day, weight, created_at, updated_at FROM meetings',
    );
    for (final CopyMeeting m in copy) {
      final Map<String, Object?>? row = rows[m.legacyId];
      if (row == null) {
        diffs.add('$kind: brak w bazie');
        continue;
      }
      _same(kind, 'name', row['name'], m.name);
      _same(kind, 'day', row['day'], polishCalendarDay(m.date));
      _same(kind, 'weight', row['weight'], m.weight);
      _sameInstant(kind, 'created_at', row['created_at'], m.createdAt);
      _sameInstant(kind, 'updated_at', row['updated_at'], m.updatedAt);
    }
    _noneBeyond(kind, rows.keys, copy.map((m) => m.legacyId));

    await _lists(
      kind,
      'notatki',
      'SELECT m.legacy_id AS owner, n.position AS position, n.content AS value '
          'FROM notes n JOIN meetings m ON m.id = n.meeting_id',
      {for (final CopyMeeting m in copy) m.legacyId: m.notes},
    );
    await _lists(
      kind,
      'uczestnicy',
      'SELECT m.legacy_id AS owner, mp.position AS position, p.legacy_id AS value '
          'FROM meeting_persons mp JOIN meetings m ON m.id = mp.meeting_id '
          'JOIN persons p ON p.id = mp.person_id',
      {for (final CopyMeeting m in copy) m.legacyId: m.participantIds},
    );
    await _lists(
      kind,
      'aktywności',
      'SELECT m.legacy_id AS owner, ma.position AS position, a.legacy_id AS value '
          'FROM meeting_activities ma JOIN meetings m ON m.id = ma.meeting_id '
          'JOIN activities a ON a.id = ma.activity_id',
      {for (final CopyMeeting m in copy) m.legacyId: m.categoryIds},
    );
  }

  Future<void> persons(List<CopyPerson> copy) async {
    const String kind = 'osoba';
    final Map<String, Map<String, Object?>> rows = await _byLegacyId(
      kind,
      'SELECT legacy_id, first_name, last_name, birth_month, birth_day, created_at '
      'FROM persons',
    );
    for (final CopyPerson p in copy) {
      final Map<String, Object?>? row = rows[p.legacyId];
      if (row == null) {
        diffs.add('$kind: brak w bazie');
        continue;
      }
      _same(kind, 'first_name', row['first_name'], p.firstName);
      _same(kind, 'last_name', row['last_name'], p.lastName);
      _same(
        kind,
        'birth_month, birth_day',
        _birthDayMonth(row['birth_month'], row['birth_day']),
        p.birthDayMonth,
      );
      _sameInstant(kind, 'created_at', row['created_at'], p.createdAt);
    }
    _noneBeyond(kind, rows.keys, copy.map((p) => p.legacyId));

    await _lists(
      kind,
      'ksywki',
      'SELECT p.legacy_id AS owner, n.position AS position, n.content AS value '
          'FROM nicknames n JOIN persons p ON p.id = n.person_id',
      {for (final CopyPerson p in copy) p.legacyId: p.nicknames},
    );

    // Pairs: one row each (ADR-003), checked from both people's side.
    final Map<String, String> partner = {};
    final Map<String, Object?> linkedAt = {};
    for (final QueryRow row
        in await db
            .customSelect(
              'SELECT a.legacy_id AS a, b.legacy_id AS b, pr.linked_at AS linked '
              'FROM pairs pr JOIN persons a ON a.id = pr.person_a_id '
              'JOIN persons b ON b.id = pr.person_b_id',
            )
            .get()) {
      final String? a = row.data['a'] as String?;
      final String? b = row.data['b'] as String?;
      if (a == null || b == null) {
        diffs.add('para: osoba bez starego identyfikatora');
        continue;
      }
      for (final (String self, String other) in [(a, b), (b, a)]) {
        if (partner.containsKey(self)) diffs.add('para: osoba w dwóch parach');
        partner[self] = other;
        linkedAt[self] = row.data['linked'];
      }
    }
    for (final CopyPerson p in copy) {
      if (partner[p.legacyId] != p.partnerId) {
        diffs.add('$kind: w bazie inna para');
      } else if (p.partnerLinkedAt != null) {
        _sameInstant(
          'para',
          'linked_at',
          linkedAt[p.legacyId],
          p.partnerLinkedAt!,
        );
      }
    }
    final Set<String> inCopy = {for (final CopyPerson p in copy) p.legacyId};
    for (final String id in partner.keys) {
      if (!inCopy.contains(id)) diffs.add('para: w bazie, ale nie w pliku');
    }
  }

  Future<void> activities(List<CopyActivity> copy) async {
    const String kind = 'aktywność';
    final Map<String, Map<String, Object?>> rows = await _byLegacyId(
      kind,
      'SELECT a.legacy_id AS legacy_id, a.name AS name, a.icon AS icon, '
      'p.legacy_id AS parent, a.parent_id AS parent_id, '
      'a.is_selectable AS is_selectable, a.created_at AS created_at '
      'FROM activities a LEFT JOIN activities p ON p.id = a.parent_id',
    );
    for (final CopyActivity a in copy) {
      final Map<String, Object?>? row = rows[a.legacyId];
      if (row == null) {
        diffs.add('$kind: brak w bazie');
        continue;
      }
      _same(kind, 'name', row['name'], a.name);
      _same(kind, 'icon', row['icon'], a.icon);
      if (a.parentId == null) {
        _same(kind, 'parent_id', row['parent_id'], null);
      } else {
        _same(kind, 'parent_id', row['parent'], a.parentId);
      }
      _same(
        kind,
        'is_selectable',
        row['is_selectable'],
        a.isSelectable ? 1 : 0,
      );
      _sameInstant(kind, 'created_at', row['created_at'], a.createdAt);
    }
    _noneBeyond(kind, rows.keys, copy.map((a) => a.legacyId));
  }

  Future<void> groups(List<CopyGroup> copy) async {
    const String kind = 'grupa';
    final Map<String, Map<String, Object?>> rows = await _byLegacyId(
      kind,
      'SELECT legacy_id, name, icon, created_at FROM friend_groups',
    );
    for (final CopyGroup g in copy) {
      final Map<String, Object?>? row = rows[g.legacyId];
      if (row == null) {
        diffs.add('$kind: brak w bazie');
        continue;
      }
      _same(kind, 'name', row['name'], g.name);
      _same(kind, 'icon', row['icon'], g.icon);
      if (g.createdAt == null) {
        _same(kind, 'created_at', row['created_at'], null);
      } else {
        _sameInstant(kind, 'created_at', row['created_at'], g.createdAt!);
      }
    }
    _noneBeyond(kind, rows.keys, copy.map((g) => g.legacyId));

    await _lists(
      kind,
      'członkowie',
      'SELECT g.legacy_id AS owner, gm.position AS position, p.legacy_id AS value '
          'FROM group_members gm JOIN friend_groups g ON g.id = gm.group_id '
          'JOIN persons p ON p.id = gm.person_id',
      {for (final CopyGroup g in copy) g.legacyId: g.personIds},
    );
  }

  Future<void> topics(List<CopyTopic> copy) async {
    const String kind = 'temat';
    final Map<String, Map<String, Object?>> rows = await _byLegacyId(
      kind,
      'SELECT legacy_id, content, context_label, created_at, archived_at FROM topics',
    );
    for (final CopyTopic t in copy) {
      final Map<String, Object?>? row = rows[t.legacyId];
      if (row == null) {
        diffs.add('$kind: brak w bazie');
        continue;
      }
      _same(kind, 'content', row['content'], t.text);
      _same(kind, 'context_label', row['context_label'], t.contextLabel);
      _sameInstant(kind, 'created_at', row['created_at'], t.createdAt);
      if (t.archivedAt == null) {
        _same(kind, 'archived_at', row['archived_at'], null);
      } else {
        _sameInstant(kind, 'archived_at', row['archived_at'], t.archivedAt!);
      }
    }
    _noneBeyond(kind, rows.keys, copy.map((t) => t.legacyId));

    // Each topic of the import is for its one person (ISSUE-003 → Technical Notes: no merging).
    final Map<String, List<String>> whom = {};
    for (final QueryRow row
        in await db
            .customSelect(
              'SELECT t.legacy_id AS topic, p.legacy_id AS person FROM topic_persons tp '
              'JOIN topics t ON t.id = tp.topic_id JOIN persons p ON p.id = tp.person_id',
            )
            .get()) {
      final String? topic = row.data['topic'] as String?;
      final String? person = row.data['person'] as String?;
      if (topic == null || person == null) {
        diffs.add('$kind: osoba tematu bez starego identyfikatora');
        continue;
      }
      whom.putIfAbsent(topic, () => []).add(person);
    }
    for (final CopyTopic t in copy) {
      final List<String> persons = whom.remove(t.legacyId) ?? const [];
      if (persons.length != 1 || persons.single != t.personId) {
        diffs.add('$kind: w bazie inna osoba tematu');
      }
    }
    if (whom.isNotEmpty) {
      for (int i = 0; i < whom.length; i++) {
        diffs.add('$kind: osoba tematu spoza pliku');
      }
    }
  }

  /// The rows of one query, by `legacy_id`. A row without one was not imported, so the import compares it as extra.
  Future<Map<String, Map<String, Object?>>> _byLegacyId(
    String kind,
    String sql,
  ) async {
    final Map<String, Map<String, Object?>> rows = {};
    for (final QueryRow row in await db.customSelect(sql).get()) {
      final Object? id = row.data['legacy_id'];
      if (id is! String) {
        diffs.add('$kind: w bazie rekord bez starego identyfikatora');
        continue;
      }
      rows[id] = row.data;
    }
    return rows;
  }

  void _noneBeyond(
    String kind,
    Iterable<String> inDatabase,
    Iterable<String> inCopy,
  ) {
    final Set<String> expected = inCopy.toSet();
    for (final String id in inDatabase) {
      if (!expected.contains(id)) diffs.add('$kind: w bazie, ale nie w pliku');
    }
  }

  /// A list of each owner: the rows of [sql] (`owner`, `position`, `value`), sorted by position, must be exactly
  /// [expected] — same values, same order — and the positions 0, 1, 2… without gaps (data-model.md → Rules).
  Future<void> _lists(
    String kind,
    String what,
    String sql,
    Map<String, List<String>> expected,
  ) async {
    final Map<String, List<(int, Object?)>> actual = {};
    for (final QueryRow row in await db.customSelect(sql).get()) {
      final Object? owner = row.data['owner'];
      if (owner is! String) {
        diffs.add('$kind: $what przy rekordzie bez starego identyfikatora');
        continue;
      }
      actual.putIfAbsent(owner, () => []).add((
        row.data['position']! as int,
        row.data['value'],
      ));
    }
    for (final MapEntry<String, List<String>> e in expected.entries) {
      final List<(int, Object?)> items = actual.remove(e.key) ?? [];
      items.sort((a, b) => a.$1.compareTo(b.$1));
      for (int i = 0; i < items.length; i++) {
        if (items[i].$1 != i) {
          diffs.add('$kind: $what z dziurą w kolejności');
          break;
        }
      }
      final List<Object?> values = [
        for (final (int, Object?) item in items) item.$2,
      ];
      if (!_sameList(values, e.value)) diffs.add('$kind: w bazie inne $what');
    }
    for (int i = 0; i < actual.length; i++) {
      diffs.add('$kind: $what przy rekordzie spoza pliku');
    }
  }

  void _same(String kind, String field, Object? actual, Object? expected) {
    if (actual != expected) diffs.add('$kind: w bazie inne pole $field');
  }

  /// A stored instant (ISO-8601 text, ADR-002) against the copy's: the same microsecond, in UTC.
  void _sameInstant(
    String kind,
    String field,
    Object? actual,
    DateTime expected,
  ) {
    final DateTime? stored = actual is String
        ? DateTime.tryParse(actual)
        : null;
    if (stored == null ||
        !stored.isUtc ||
        stored.microsecondsSinceEpoch != expected.microsecondsSinceEpoch) {
      diffs.add('$kind: w bazie inne pole $field');
    }
  }

  static bool _sameList(List<Object?> a, List<String> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// The stored birthday as the first version's `MM-DD`, or null.
  static String? _birthDayMonth(Object? month, Object? day) {
    if (month == null && day == null) return null;
    if (month is! int || day is! int) return '?';
    return '${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
  }
}
