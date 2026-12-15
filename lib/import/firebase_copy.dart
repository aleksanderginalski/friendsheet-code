// Reading the copy of the first version's Firebase account (`firebase-konto.json`, made by the scripts in the data
// folder) and every check that comes before a single row is written (ISSUE-004).
//
// The map of fields — what each one becomes and what is skipped, with the reason — is vault
// 04_ARCHITECTURE/data-model.md → Map. A field, collection or document outside that map stops the import: data the map
// does not know must not vanish without a word (AC-5).
//
// Every problem is told without a value from the data — a kind of record, a field path, how many times — because the
// message reaches the screen, the tool's output and possibly a Claude session (friendsheet-agents personal-data.md).

import 'polish_day.dart';

/// One thing wrong with a copy or an import, told without any value from the data.
class ImportProblem {
  const ImportProblem(this.message, this.count);

  /// Polish, for the author: what and where, never a name or a note.
  final String message;

  /// How many records or fields have it.
  final int count;

  @override
  String toString() => count == 1 ? message : '$message ($count×)';
}

/// Problems gathered by message, in the order they were first met.
class ProblemList {
  final Map<String, int> _counts = {};

  void add(String message) => _counts[message] = (_counts[message] ?? 0) + 1;

  bool get isEmpty => _counts.isEmpty;

  List<ImportProblem> toList() => [
    for (final MapEntry<String, int> e in _counts.entries)
      ImportProblem(e.key, e.value),
  ];
}

/// A meeting as the copy has it. [date] is the old instant; its Polish day is worked out at the write.
class CopyMeeting {
  const CopyMeeting({
    required this.legacyId,
    required this.name,
    required this.date,
    required this.weight,
    required this.createdAt,
    required this.updatedAt,
    required this.participantIds,
    required this.categoryIds,
    required this.notes,
  });

  final String legacyId;
  final String name;
  final DateTime date;
  final int weight;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<String> participantIds;
  final List<String> categoryIds;
  final List<String> notes;
}

/// A person as the copy has it. [birthDayMonth] stays the old `MM-DD` text, so the comparison after the write checks
/// the conversion instead of repeating it.
class CopyPerson {
  const CopyPerson({
    required this.legacyId,
    required this.firstName,
    required this.lastName,
    required this.birthDayMonth,
    required this.createdAt,
    required this.nicknames,
    required this.partnerId,
    required this.partnerLinkedAt,
  });

  final String legacyId;
  final String firstName;

  /// Null when the copy has no `lastName`; an empty text stays empty.
  final String? lastName;
  final String? birthDayMonth;
  final DateTime createdAt;
  final List<String> nicknames;
  final String? partnerId;
  final DateTime? partnerLinkedAt;
}

class CopyActivity {
  const CopyActivity({
    required this.legacyId,
    required this.name,
    required this.icon,
    required this.parentId,
    required this.isSelectable,
    required this.createdAt,
  });

  final String legacyId;
  final String name;
  final String icon;
  final String? parentId;
  final bool isSelectable;
  final DateTime createdAt;
}

class CopyGroup {
  const CopyGroup({
    required this.legacyId,
    required this.name,
    required this.icon,
    required this.createdAt,
    required this.personIds,
  });

  final String legacyId;
  final String name;
  final String? icon;
  final DateTime? createdAt;
  final List<String> personIds;
}

/// A topic to talk about, found under its person ([personId]) in the copy.
class CopyTopic {
  const CopyTopic({
    required this.legacyId,
    required this.personId,
    required this.text,
    required this.contextLabel,
    required this.createdAt,
    required this.archivedAt,
  });

  final String legacyId;
  final String personId;
  final String text;
  final String? contextLabel;
  final DateTime createdAt;

  /// Set exactly when the old `isArchived` was true (checked while reading).
  final DateTime? archivedAt;
}

/// Everything the import carries over, read and checked.
class FirebaseCopy {
  const FirebaseCopy({
    required this.meetings,
    required this.persons,
    required this.activities,
    required this.groups,
    required this.topics,
  });

  final List<CopyMeeting> meetings;
  final List<CopyPerson> persons;
  final List<CopyActivity> activities;
  final List<CopyGroup> groups;
  final List<CopyTopic> topics;
}

/// The copy, or why it cannot be imported. [copy] is null exactly when [problems] is not empty.
class CopyReading {
  const CopyReading._(this.copy, this.problems);

  final FirebaseCopy? copy;
  final List<ImportProblem> problems;
}

/// The meeting weights of the first version (`Meeting.validWeights`).
const List<int> meetingWeights = [1, 2, 3, 5, 8, 13, 21];

/// The longest meeting name, counted like the first version (`name.length`, UTF-16 code units).
const int meetingNameMaxLength = 50;

const String _meetingsKey = 'meetings';
const String _personsKey = 'persons';
const String _activitiesKey = 'activity_categories';
const String _groupsKey = 'friend_groups';
const String _sharingKey = 'sharing_tokens';
const String _topicsKey = 'catch_up_topics';

/// The keys of the copy's `counts`, and the collection each one counts.
const Map<String, String> _countKeys = {
  'users/*': 'konto',
  'users/*/$_activitiesKey/*': _activitiesKey,
  'users/*/$_groupsKey/*': _groupsKey,
  'users/*/$_meetingsKey/*': _meetingsKey,
  'users/*/$_personsKey/*': _personsKey,
  'users/*/$_personsKey/*/$_topicsKey/*': _topicsKey,
  'users/*/$_sharingKey/*': _sharingKey,
};

/// Polish names of the kinds of records, for messages.
const Map<String, String> _kindNames = {
  _meetingsKey: 'spotkanie',
  _personsKey: 'osoba',
  _activitiesKey: 'aktywność',
  _groupsKey: 'grupa',
  _topicsKey: 'temat',
  _sharingKey: 'udostępnienie',
};

/// Polish names of the collections, for the completeness check.
const Map<String, String> _collectionNames = {
  'konto': 'konto',
  _meetingsKey: 'spotkania',
  _personsKey: 'osoby',
  _activitiesKey: 'aktywności',
  _groupsKey: 'grupy',
  _topicsKey: 'tematy',
  _sharingKey: 'udostępnienia',
};

/// The envelope of the file (data-model.md → Map → skipped: the copy's own description; `counts` checks completeness).
const Set<String> _envelopeKeys = {
  'project',
  'startedAt',
  'finishedAt',
  'counts',
  'legacyRootDocuments',
  'user',
};

/// The keys of every Firestore document in the copy; only `path`, `data` and `collections` carry anything over.
const Set<String> _documentKeys = {
  'path',
  'data',
  'collections',
  'createTime',
  'updateTime',
  'exists',
};

/// Reads the decoded JSON of a copy. Reports every problem it finds, not just the first.
CopyReading readFirebaseCopy(Object? json) {
  final _Reader reader = _Reader();
  final FirebaseCopy? copy = reader.read(json);
  final List<ImportProblem> problems = reader.problems.toList();
  return CopyReading._(problems.isEmpty ? copy : null, problems);
}

class _Reader {
  final ProblemList problems = ProblemList();

  FirebaseCopy? read(Object? json) {
    if (json is! Map<String, Object?>) {
      problems.add('plik: to nie jest kopia konta (brak obiektu na górze)');
      return null;
    }
    for (final String key in json.keys) {
      if (!_envelopeKeys.contains(key)) {
        problems.add('plik: nieznane pole ${_fieldLabel(key)}');
      }
    }
    final Object? legacyRoot = json['legacyRootDocuments'];
    if (!(legacyRoot == null ||
        (legacyRoot is Map && legacyRoot.isEmpty) ||
        (legacyRoot is List && legacyRoot.isEmpty))) {
      problems.add(
        'plik: dokumenty poza kontem (legacyRootDocuments) — import ich nie zna',
      );
    }

    final Object? user = json['user'];
    if (user is! Map<String, Object?>) {
      problems.add('plik: brak konta (user)');
      return null;
    }
    final String? userId = _accountId(user);
    final Map<String, List<Map<String, Object?>>> collections =
        _accountCollections(user);

    final Map<String, int> found = {
      'konto': 1,
      for (final MapEntry<String, List<Map<String, Object?>>> e
          in collections.entries)
        e.key: e.value.length,
      _topicsKey: 0,
    };

    final List<CopyPerson> persons = [];
    final List<CopyTopic> topics = [];
    for (final Map<String, Object?> doc in collections[_personsKey]!) {
      final _Document? d = _document(doc, _personsKey, userId, const {
        _topicsKey,
      });
      if (d == null) continue;
      final CopyPerson? person = _person(d);
      if (person != null) persons.add(person);
      for (final Map<String, Object?> topicDoc in d.subcollection(
        _topicsKey,
        this,
      )) {
        found[_topicsKey] = found[_topicsKey]! + 1;
        final _Document? t = _document(
          topicDoc,
          _topicsKey,
          userId,
          const {},
          parent: (_personsKey, d.legacyId),
        );
        if (t == null) continue;
        final CopyTopic? topic = _topic(t, d.legacyId);
        if (topic != null) topics.add(topic);
      }
    }
    final List<CopyMeeting> meetings = [
      for (final Map<String, Object?> doc in collections[_meetingsKey]!)
        ?_meeting(_document(doc, _meetingsKey, userId, const {})),
    ];
    final List<CopyActivity> activities = [
      for (final Map<String, Object?> doc in collections[_activitiesKey]!)
        ?_activity(_document(doc, _activitiesKey, userId, const {})),
    ];
    final List<CopyGroup> groups = [
      for (final Map<String, Object?> doc in collections[_groupsKey]!)
        ?_group(_document(doc, _groupsKey, userId, const {})),
    ];
    // Sharing tokens are skipped whole (data-model.md → Map: sharing between accounts is a Won't); only counted.

    _checkCounts(json['counts'], found);
    _checkUnique(_meetingsKey, meetings.map((m) => m.legacyId));
    _checkUnique(_personsKey, persons.map((p) => p.legacyId));
    _checkUnique(_activitiesKey, activities.map((a) => a.legacyId));
    _checkUnique(_groupsKey, groups.map((g) => g.legacyId));
    _checkUnique(_topicsKey, topics.map((t) => t.legacyId));
    _checkRules(meetings, persons, activities, groups);

    return FirebaseCopy(
      meetings: meetings,
      persons: persons,
      activities: activities,
      groups: groups,
      topics: topics,
    );
  }

  /// The account document: `path` is `users/<id>`; its one field, the onboarding date, is skipped.
  String? _accountId(Map<String, Object?> user) {
    for (final String key in user.keys) {
      if (!_documentKeys.contains(key)) {
        problems.add('konto: nieznane pole ${_fieldLabel(key)}');
      }
    }
    final Object? data = user['data'];
    if (data is Map<String, Object?>) {
      for (final String key in data.keys) {
        if (key != 'onboardingCompletedAt') {
          problems.add('konto: nieznane pole data.${_fieldLabel(key)}');
        }
      }
    }
    final Object? path = user['path'];
    final List<String>? segments = path is String ? path.split('/') : null;
    if (segments == null ||
        segments.length != 2 ||
        segments[0] != 'users' ||
        segments[1].isEmpty) {
      problems.add('konto: nieoczekiwana ścieżka dokumentu');
      return null;
    }
    return segments[1];
  }

  Map<String, List<Map<String, Object?>>> _accountCollections(
    Map<String, Object?> user,
  ) {
    final Map<String, List<Map<String, Object?>>> result = {
      _meetingsKey: [],
      _personsKey: [],
      _activitiesKey: [],
      _groupsKey: [],
      _sharingKey: [],
    };
    final Object? collections = user['collections'];
    if (collections == null) return result;
    if (collections is! Map<String, Object?>) {
      problems.add('konto: pole collections ma zły typ');
      return result;
    }
    for (final MapEntry<String, Object?> e in collections.entries) {
      if (!result.containsKey(e.key)) {
        problems.add('konto: nieznana kolekcja ${_fieldLabel(e.key)}');
        continue;
      }
      result[e.key] = _documentList(e.value, 'konto: kolekcja ${e.key}');
    }
    return result;
  }

  List<Map<String, Object?>> _documentList(Object? value, String where) {
    if (value == null) return [];
    if (value is! List<Object?>) {
      problems.add('$where ma zły typ');
      return [];
    }
    final List<Map<String, Object?>> docs = [];
    for (final Object? item in value) {
      if (item is Map<String, Object?>) {
        docs.add(item);
      } else {
        problems.add('$where: element, który nie jest dokumentem');
      }
    }
    return docs;
  }

  /// A Firestore document of [collection]: its keys, its path and its subcollections checked. Sharing tokens are
  /// skipped whole, so they are not read here.
  _Document? _document(
    Map<String, Object?>? doc,
    String collection,
    String? userId,
    Set<String> subcollections, {
    (String, String)? parent,
  }) {
    if (doc == null) return null;
    final String kind = _kindNames[collection]!;
    for (final String key in doc.keys) {
      if (!_documentKeys.contains(key)) {
        problems.add('$kind: nieznane pole ${_fieldLabel(key)}');
      }
    }
    final Object? path = doc['path'];
    final List<String> expected = [
      'users',
      userId ?? '',
      if (parent != null) ...[parent.$1, parent.$2],
      collection,
    ];
    final List<String>? segments = path is String ? path.split('/') : null;
    bool pathOk =
        segments != null &&
        segments.length == expected.length + 1 &&
        segments.last.isNotEmpty;
    for (int i = 0; pathOk && i < expected.length; i++) {
      pathOk = segments![i] == expected[i];
    }
    if (!pathOk) {
      problems.add('$kind: nieoczekiwana ścieżka dokumentu');
      return null;
    }
    final Object? data = doc['data'];
    if (data is! Map<String, Object?>) {
      problems.add('$kind: brak pola data');
      return null;
    }
    final Object? collections = doc['collections'];
    final Map<String, Object?> subs;
    if (collections == null) {
      subs = const {};
    } else if (collections is Map<String, Object?>) {
      subs = collections;
    } else {
      problems.add('$kind: pole collections ma zły typ');
      return null;
    }
    for (final String key in subs.keys) {
      if (!subcollections.contains(key)) {
        problems.add('$kind: nieznana kolekcja ${_fieldLabel(key)}');
      }
    }
    return _Document(kind, segments!.last, _Fields(kind, data, problems), subs);
  }

  CopyMeeting? _meeting(_Document? d) {
    if (d == null) return null;
    final _Fields f = d.fields;
    final String? name = f.text('name', required: true);
    final DateTime? date = f.instant('date', required: true);
    final int? weight = f.integer('weight', required: true);
    final DateTime? createdAt = f.instant('createdAt', required: true);
    final DateTime? updatedAt = f.instant('updatedAt', required: true);
    final List<String> participantIds = f.texts('participantIds');
    final List<String> categoryIds = f.texts('categoryIds');
    final List<String> notes = f.texts('notes');
    f.skip('userId');
    f.reportUnknown();
    if (name == null ||
        date == null ||
        weight == null ||
        createdAt == null ||
        updatedAt == null) {
      return null;
    }
    return CopyMeeting(
      legacyId: d.legacyId,
      name: name,
      date: date,
      weight: weight,
      createdAt: createdAt,
      updatedAt: updatedAt,
      participantIds: participantIds,
      categoryIds: categoryIds,
      notes: notes,
    );
  }

  CopyPerson? _person(_Document d) {
    final _Fields f = d.fields;
    final String? firstName = f.text('firstName', required: true);
    final String? lastName = f.text('lastName');
    final String? birthDayMonth = f.text('birthDayMonth');
    final DateTime? createdAt = f.instant('createdAt', required: true);
    final List<String> nicknames = f.texts('nicknames');
    final String? partnerId = f.text('partnerId');
    final DateTime? partnerLinkedAt = f.instant('partnerLinkedAt');
    f
      ..skip('userId')
      ..skip('linkedUserId')
      ..reportUnknown();
    if (firstName == null || createdAt == null) return null;
    return CopyPerson(
      legacyId: d.legacyId,
      firstName: firstName,
      lastName: lastName,
      birthDayMonth: birthDayMonth,
      createdAt: createdAt,
      nicknames: nicknames,
      partnerId: partnerId,
      partnerLinkedAt: partnerLinkedAt,
    );
  }

  CopyActivity? _activity(_Document? d) {
    if (d == null) return null;
    final _Fields f = d.fields;
    final String? name = f.text('name', required: true);
    final String? icon = f.text('iconIdentifier', required: true);
    final String? parentId = f.text('parentCategoryId');
    final bool? isSelectable = f.flag('isSelectableAsActivity', required: true);
    final DateTime? createdAt = f.instant('createdAt', required: true);
    f
      ..skip('userId')
      ..skip('isGlobal')
      ..skip('copiedFromId')
      ..reportUnknown();
    if (name == null ||
        icon == null ||
        isSelectable == null ||
        createdAt == null) {
      return null;
    }
    return CopyActivity(
      legacyId: d.legacyId,
      name: name,
      icon: icon,
      parentId: parentId,
      isSelectable: isSelectable,
      createdAt: createdAt,
    );
  }

  CopyGroup? _group(_Document? d) {
    if (d == null) return null;
    final _Fields f = d.fields;
    final String? name = f.text('name', required: true);
    final String? icon = f.text('iconIdentifier');
    final DateTime? createdAt = f.instant('createdAt');
    final List<String> personIds = f.texts('personIds');
    f
      ..skip('userId')
      ..reportUnknown();
    if (name == null) return null;
    return CopyGroup(
      legacyId: d.legacyId,
      name: name,
      icon: icon,
      createdAt: createdAt,
      personIds: personIds,
    );
  }

  CopyTopic? _topic(_Document d, String personId) {
    final _Fields f = d.fields;
    final String? text = f.text('text', required: true);
    final String? contextLabel = f.text('contextLabel');
    final DateTime? createdAt = f.instant('createdAt', required: true);
    final bool? isArchived = f.flag('isArchived');
    final DateTime? archivedAt = f.instant('archivedAt');
    f
      ..skip('userId')
      ..reportUnknown();
    if ((isArchived ?? false) != (archivedAt != null)) {
      // One column keeps both (data-model.md → Map); a flag without its date or a date without the flag would lose one.
      problems.add('temat: archiwum bez daty albo data bez archiwum');
    }
    if (text == null || createdAt == null) return null;
    return CopyTopic(
      legacyId: d.legacyId,
      personId: personId,
      text: text,
      contextLabel: contextLabel,
      createdAt: createdAt,
      archivedAt: archivedAt,
    );
  }

  /// Completeness: the header's count of every collection equals the documents in the file.
  void _checkCounts(Object? counts, Map<String, int> found) {
    if (counts is! Map<String, Object?>) {
      problems.add('plik: brak liczb kontrolnych (counts)');
      return;
    }
    final Set<String> declared = {};
    for (final MapEntry<String, Object?> e in counts.entries) {
      final String? collection = _countKeys[e.key];
      if (collection == null) {
        problems.add('plik: nieznana liczba kontrolna ${_maskIds(e.key)}');
        continue;
      }
      declared.add(collection);
      final Object? value = e.value;
      final int inFile = found[collection] ?? 0;
      if (value is! int) {
        problems.add('plik: liczba kontrolna ${_maskIds(e.key)} ma zły typ');
      } else if (value != inFile) {
        problems.add(
          'plik niepełny: ${_collectionNames[collection]} — według nagłówka '
          '$value, w pliku $inFile',
        );
      }
    }
    for (final MapEntry<String, int> e in found.entries) {
      if (e.value > 0 && !declared.contains(e.key)) {
        problems.add(
          'plik: brak liczby kontrolnej dla: ${_collectionNames[e.key]}',
        );
      }
    }
  }

  void _checkUnique(String collection, Iterable<String> ids) {
    final Set<String> seen = {};
    for (final String id in ids) {
      if (!seen.add(id)) {
        problems.add(
          '${_kindNames[collection]}: ten sam identyfikator dwa razy',
        );
      }
    }
  }

  /// The rules SQL does not keep (data-model.md → Rules that are not tables), measured like the first version, and
  /// every reference between records.
  void _checkRules(
    List<CopyMeeting> meetings,
    List<CopyPerson> persons,
    List<CopyActivity> activities,
    List<CopyGroup> groups,
  ) {
    final Map<String, CopyPerson> personById = {
      for (final CopyPerson p in persons) p.legacyId: p,
    };
    final Map<String, CopyActivity> activityById = {
      for (final CopyActivity a in activities) a.legacyId: a,
    };

    for (final CopyMeeting m in meetings) {
      if (m.name.trim().isEmpty) problems.add('spotkanie: pusta nazwa');
      if (m.name.length > meetingNameMaxLength) {
        problems.add(
          'spotkanie: nazwa dłuższa niż $meetingNameMaxLength znaków',
        );
      }
      if (!meetingWeights.contains(m.weight)) {
        problems.add('spotkanie: waga spoza ${meetingWeights.join(', ')}');
      }
      if (!isPolishDayKnown(m.date)) {
        problems.add(
          'spotkanie: data sprzed $polishDayFirstYear — nieznana reguła czasu letniego',
        );
      }
      // No participants is fine: 17 such meetings came from the first version's spreadsheet (AC-3).
      _checkReferences(
        'spotkanie',
        'uczestnik',
        m.participantIds,
        personById.keys.toSet(),
      );
      _checkReferences(
        'spotkanie',
        'aktywność',
        m.categoryIds,
        activityById.keys.toSet(),
      );
    }

    for (final CopyPerson p in persons) {
      final String? birthday = p.birthDayMonth;
      if (birthday != null && parseBirthDayMonth(birthday) == null) {
        problems.add('osoba: data urodzin nie w postaci MM-DD albo niemożliwa');
      }
      final String? partnerId = p.partnerId;
      if ((partnerId == null) != (p.partnerLinkedAt == null)) {
        problems.add('osoba: para bez daty albo data bez pary');
      }
      if (partnerId == null) continue;
      final CopyPerson? partner = personById[partnerId];
      if (partnerId == p.legacyId) {
        problems.add('osoba: para z samą sobą');
      } else if (partner == null) {
        problems.add('osoba: partner, którego nie ma wśród osób');
      } else if (partner.partnerId != p.legacyId) {
        // Mutual pairs also keep a person in at most one pair (ADR-003).
        problems.add('osoba: para niewzajemna');
      } else if (partner.partnerLinkedAt != p.partnerLinkedAt) {
        problems.add('osoba: para z inną datą po obu stronach');
      }
    }

    for (final CopyActivity a in activities) {
      final String? parentId = a.parentId;
      if (parentId == null) continue;
      final CopyActivity? parent = activityById[parentId];
      if (parentId == a.legacyId) {
        problems.add('aktywność: rodzic wskazuje na nią samą');
      } else if (parent == null) {
        problems.add('aktywność: rodzic, którego nie ma');
      } else if (parent.parentId != null) {
        problems.add('aktywność: trzeci poziom drzewa');
      }
    }

    for (final CopyGroup g in groups) {
      _checkReferences(
        'grupa',
        'członek',
        g.personIds,
        personById.keys.toSet(),
      );
    }
  }

  void _checkReferences(
    String kind,
    String what,
    List<String> ids,
    Set<String> existing,
  ) {
    final Set<String> seen = {};
    for (final String id in ids) {
      if (!existing.contains(id)) {
        problems.add('$kind: $what spoza pliku');
      }
      if (!seen.add(id)) problems.add('$kind: $what dwa razy na liście');
    }
  }
}

/// `MM-DD` → (month, day), a day that exists in some year (29 February included); null otherwise.
(int, int)? parseBirthDayMonth(String text) {
  final RegExpMatch? match = RegExp(r'^(\d\d)-(\d\d)$').firstMatch(text);
  if (match == null) return null;
  final int month = int.parse(match[1]!);
  final int day = int.parse(match[2]!);
  if (month < 1 || month > 12 || day < 1) return null;
  // 2000 is a leap year, so February has 29 days here.
  if (day > DateTime.utc(2000, month + 1, 0).day) return null;
  return (month, day);
}

class _Document {
  _Document(this.kind, this.legacyId, this.fields, this._subcollections);

  final String kind;

  /// The Firestore document id: the last segment of `path` (ADR-001).
  final String legacyId;
  final _Fields fields;
  final Map<String, Object?> _subcollections;

  List<Map<String, Object?>> subcollection(String name, _Reader reader) =>
      reader._documentList(_subcollections[name], '$kind: kolekcja $name');
}

/// Reads the `data` of one document. A field is either read, skipped with its reason in data-model.md, or unknown.
/// A missing field, `null` and an empty list mean the same (data-model.md → Map → reading rules).
class _Fields {
  _Fields(this.kind, this.data, this.problems);

  final String kind;
  final Map<String, Object?> data;
  final ProblemList problems;
  final Set<String> _known = {};

  String? text(String name, {bool required = false}) =>
      _value<String>(name, 'tekst', required);

  int? integer(String name, {bool required = false}) =>
      _value<int>(name, 'liczba', required);

  bool? flag(String name, {bool required = false}) =>
      _value<bool>(name, 'tak/nie', required);

  List<String> texts(String name) {
    _known.add(name);
    final Object? value = data[name];
    if (value == null) return const [];
    if (value is! List<Object?> || value.any((item) => item is! String)) {
      problems.add('$kind: pole data.$name ma zły typ (lista tekstów)');
      return const [];
    }
    return value.cast<String>();
  }

  /// An instant from `seconds` + `nanoseconds`, never from `__timestamp__`: that text has only milliseconds and
  /// differs in 2296 of the 3519 instants of the copy from 2026-12-14.
  DateTime? instant(String name, {bool required = false}) {
    _known.add(name);
    final Object? value = data[name];
    if (value == null) {
      if (required) problems.add('$kind: brak pola data.$name');
      return null;
    }
    if (value is! Map<String, Object?>) {
      problems.add('$kind: pole data.$name ma zły typ (chwila)');
      return null;
    }
    for (final String key in value.keys) {
      if (key != 'seconds' && key != 'nanoseconds' && key != '__timestamp__') {
        problems.add('$kind: nieznane pole data.$name.${_fieldLabel(key)}');
      }
    }
    final Object? seconds = value['seconds'];
    final Object? nanoseconds = value['nanoseconds'];
    if (seconds is! int ||
        nanoseconds is! int ||
        nanoseconds < 0 ||
        nanoseconds > 999999999) {
      problems.add('$kind: pole data.$name nie jest chwilą');
      return null;
    }
    if (nanoseconds % 1000 != 0) {
      // The database keeps microseconds (ADR-002); a finer instant would lose a part without a word.
      problems.add('$kind: chwila data.$name dokładniejsza niż mikrosekunda');
      return null;
    }
    return DateTime.fromMicrosecondsSinceEpoch(
      seconds * 1000000 + nanoseconds ~/ 1000,
      isUtc: true,
    );
  }

  void skip(String name) => _known.add(name);

  void reportUnknown() {
    for (final String key in data.keys) {
      if (!_known.contains(key)) {
        problems.add('$kind: nieznane pole data.${_fieldLabel(key)}');
      }
    }
  }

  T? _value<T>(String name, String typeName, bool required) {
    _known.add(name);
    final Object? value = data[name];
    if (value == null) {
      if (required) problems.add('$kind: brak pola data.$name');
      return null;
    }
    if (value is! T) {
      problems.add('$kind: pole data.$name ma zły typ ($typeName)');
      return null;
    }
    return value as T;
  }
}

/// A field name as it may be shown: a key that does not look like a field name may be data (a name used as a key),
/// so it is masked — the rule of `tool/copy_shape.dart`.
String _fieldLabel(String key) =>
    RegExp(r'^_{0,2}[a-z][A-Za-z0-9_]{0,39}$').hasMatch(key) ? key : '<?>';

/// A `counts` key with any Firestore-id-like segment masked.
String _maskIds(String key) => key
    .split('/')
    .map((s) => RegExp(r'^[A-Za-z0-9]{15,}$').hasMatch(s) ? '<id>' : s)
    .join('/');
