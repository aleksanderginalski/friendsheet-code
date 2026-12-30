import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'database.steps.dart';

part 'database.g.dart';

// Schema v2 — friendsheet-vault/04_ARCHITECTURE/data-model.md (ISSUE-003; v2 = avatars, ISSUE-033). The model's "why"
// lives there; these comments say only what each table must not lose.
//
// Identity (ADR-001): every `id` is a number the database gives. A record carried over from the first version keeps the
// Firestore document id in `legacy_id` — the photo index (ISSUE-018) and the field-by-field comparison of the import
// (ISSUE-004) find it by that id. Records made in this app have none.
//
// Time (ADR-002): instants are ISO-8601 text in UTC with microseconds (`store_date_time_values_as_text` in build.yaml).
// Always write UTC: drift stores a local DateTime with its offset and reads it back as local. A meeting's day is a
// calendar date, never an instant — read as an instant it moves with the phone's time zone.
//
// Rules kept by the write paths, not by SQL (data-model.md → Rules that are not tables): the weights 1, 2, 3, 5, 8, 13,
// 21 · a meeting's name not empty, at most 50 characters · an activity's parent has no parent · a person in at most one
// pair, whichever column · every `position` is 0, 1, 2… without gaps. Values of a fixed set have no CHECK: a new one must
// not need a rebuilt table.

/// A meeting. [day] is `YYYY-MM-DD` — the day as the author sees it in the Polish calendar; the import works it out
/// from the old instant (data-model.md → Map), the time of day is not kept (D1).
@TableIndex(name: 'meetings_day', columns: {#day})
class Meetings extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get legacyId => text().nullable().unique()();
  TextColumn get name => text()();
  TextColumn get day => text()();

  /// 1, 2, 3, 5, 8, 13 or 21 (the first version's scale).
  IntColumn get weight => integer()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  List<String> get customConstraints => [
    // A real calendar date: SQLite's date() normalizes '2027-02-30' to another day, so it is not equal to itself.
    'CHECK (date(day) IS day)',
  ];
}

/// A note of a meeting — its own record in the meeting's order, not one long text (ISSUE-003 AC-3). A note carried over
/// has no id of its own in the old data: its old address is the meeting's `legacy_id` and [position].
class Notes extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get meetingId => integer().references(Meetings, #id)();
  IntColumn get position => integer()();
  TextColumn get content => text()();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {meetingId, position},
  ];
}

/// A person. The birthday has no year — the first version never knew it.
class Persons extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get legacyId => text().nullable().unique()();
  TextColumn get firstName => text()();
  TextColumn get lastName => text().nullable()();
  IntColumn get birthMonth => integer().nullable()();
  IntColumn get birthDay => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  List<String> get customConstraints => [
    'CHECK ((birth_month IS NULL) = (birth_day IS NULL))',
    'CHECK (birth_month BETWEEN 1 AND 12)',
    'CHECK (birth_day BETWEEN 1 AND 31)',
  ];
}

/// A person's nicknames in their order. Like a note, a nickname carried over is found by its person and [position].
class Nicknames extends Table {
  IntColumn get personId => integer().references(Persons, #id)();
  IntColumn get position => integer()();
  TextColumn get content => text()();

  @override
  Set<Column<Object>> get primaryKey => {personId, position};
}

/// A pair — one row, both people and the moment they were linked (ADR-003). The first version wrote it twice, once at
/// each person. Exactly two people follow from the shape; "a person in at most one pair" across both columns is kept by
/// the write path (ISSUE-013), because UNIQUE holds one column at a time.
class Pairs extends Table {
  IntColumn get id => integer().autoIncrement()();
  // Two references to one table need their own names in drift's generated queries.
  @ReferenceName('pairsAsA')
  IntColumn get personAId => integer().unique().references(Persons, #id)();
  @ReferenceName('pairsAsB')
  IntColumn get personBId => integer().unique().references(Persons, #id)();
  DateTimeColumn get linkedAt => dateTime()();

  @override
  List<String> get customConstraints => ['CHECK (person_a_id < person_b_id)'];
}

/// Who was at a meeting, in the old list's order. A meeting without anyone is valid: 17 such came from the first
/// version's spreadsheet.
@TableIndex(name: 'meeting_persons_person', columns: {#personId})
class MeetingPersons extends Table {
  IntColumn get meetingId => integer().references(Meetings, #id)();
  IntColumn get personId => integer().references(Persons, #id)();
  IntColumn get position => integer()();

  @override
  Set<Column<Object>> get primaryKey => {meetingId, personId};
}

/// An activity in a tree of two levels. [icon] is the first version's icon key; how it looks here is ISSUE-014's.
class Activities extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get legacyId => text().nullable().unique()();
  TextColumn get name => text()();
  TextColumn get icon => text()();
  IntColumn get parentId => integer().nullable().references(Activities, #id)();
  BoolColumn get isSelectable => boolean()();
  DateTimeColumn get createdAt => dateTime()();
}

/// What was done at a meeting — an activity of either level, in the old list's order.
class MeetingActivities extends Table {
  IntColumn get meetingId => integer().references(Meetings, #id)();
  IntColumn get activityId => integer().references(Activities, #id)();
  IntColumn get position => integer()();

  @override
  Set<Column<Object>> get primaryKey => {meetingId, activityId};
}

/// A group of friends. Not `groups`: GROUPS is an SQLite keyword.
class FriendGroups extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get legacyId => text().nullable().unique()();
  TextColumn get name => text()();
  TextColumn get icon => text().nullable()();
  DateTimeColumn get createdAt => dateTime().nullable()();
}

/// A group's members in the old list's order.
class GroupMembers extends Table {
  IntColumn get groupId => integer().references(FriendGroups, #id)();
  IntColumn get personId => integer().references(Persons, #id)();
  IntColumn get position => integer()();

  @override
  Set<Column<Object>> get primaryKey => {groupId, personId};
}

/// A topic to talk about. Archived means [archivedAt] is set — in the old data the flag and the date always came
/// together. One topic may be for several people ([TopicPersons]); the import gives each topic its one person and merges
/// nothing (ISSUE-003 → Technical Notes).
class Topics extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get legacyId => text().nullable().unique()();
  TextColumn get content => text()();

  /// When to come back to it, as the author wrote it ("Lipiec 2026").
  TextColumn get contextLabel => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get archivedAt => dateTime().nullable()();
}

/// Whom a topic is for.
class TopicPersons extends Table {
  IntColumn get topicId => integer().references(Topics, #id)();
  IntColumn get personId => integer().references(Persons, #id)();

  @override
  Set<Column<Object>> get primaryKey => {topicId, personId};
}

/// A photo as a record: its file, by its path under the app's photo folder. Meetings and people reach it through links
/// with an order — the shape Grobing arrived at after rebuilding its v1 (its ADR-009). Crop, background and the photo's
/// date come by migration with their screens (ISSUE-017, ISSUE-018).
@DataClassName('MediaFile')
class Media extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get relativePath => text().unique()();
}

/// A meeting's photos in order.
@DataClassName('MeetingMediaLink')
class MeetingMedia extends Table {
  IntColumn get meetingId => integer().references(Meetings, #id)();
  IntColumn get mediaId => integer().references(Media, #id)();
  IntColumn get position => integer()();

  @override
  Set<Column<Object>> get primaryKey => {meetingId, mediaId};
}

/// A person's photos in order.
@DataClassName('PersonMediaLink')
class PersonMedia extends Table {
  IntColumn get personId => integer().references(Persons, #id)();
  IntColumn get mediaId => integer().references(Media, #id)();
  IntColumn get position => integer()();

  @override
  Set<Column<Object>> get primaryKey => {personId, mediaId};
}

/// How a person looks on the screen (ISSUE-033, vault ADR-007): the avatar's choices by name, one JSON object with its
/// keys in a fixed order (avatar_look.dart) — always read and written whole, so a new hairstyle needs no migration. A
/// person without a row keeps the initial.
@DataClassName('AvatarRow')
class Avatars extends Table {
  IntColumn get personId => integer().references(Persons, #id)();
  TextColumn get look => text()();

  @override
  Set<Column<Object>> get primaryKey => {personId};
}

/// Tables added after schema v1, with the version that brought them. Even an empty one changes the data fingerprint, so
/// a fingerprint recorded earlier (import_record.dart) is compared without the ones that came later.
const Map<String, int> tablesAddedIn = {'avatars': 2};

@DriftDatabase(
  tables: [
    Meetings,
    Notes,
    Persons,
    Nicknames,
    Pairs,
    MeetingPersons,
    Activities,
    MeetingActivities,
    FriendGroups,
    GroupMembers,
    Topics,
    TopicPersons,
    Media,
    MeetingMedia,
    PersonMedia,
    Avatars,
  ],
)
class FriendsheetDatabase extends _$FriendsheetDatabase {
  FriendsheetDatabase(super.executor);

  /// The database in [file] — on the phone `DataLocation.databaseFile` (data_location.dart). drift opens it lazily, at
  /// the first query; creating it and checking its version happen then.
  factory FriendsheetDatabase.atFile(File file) =>
      FriendsheetDatabase(NativeDatabase.createInBackground(file));

  /// Stored in `PRAGMA user_version`. Every bump ships with a migration step in [migration], tested from the version
  /// before, and a new schema export (README → Baza danych).
  static const int currentSchemaVersion = 2;

  @override
  int get schemaVersion => currentSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    // One transaction with the version number: a creation interrupted anywhere leaves an empty file, and the next start
    // creates it again. drift writes the version once more after this returns — the same number.
    onCreate: (m) => transaction(() async {
      await m.createAll();
      await customStatement('PRAGMA user_version = $currentSchemaVersion');
    }),
    // Never "drop and recreate": the data is the author's and irreplaceable. drift calls this for any other version in
    // the file — older or newer than the app. A newer one stops the opening and stays as it is. All steps and the
    // version number are one transaction: interrupted anywhere, the file is the old version, whole.
    onUpgrade: (m, from, to) async {
      if (from > to) {
        throw StateError(
          'Database schema v$from, app schema v$to: no migration step. The file was not changed.',
        );
      }
      await transaction(() async {
        await _steps(m, from, to);
        await customStatement('PRAGMA user_version = $to');
      });
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}

/// One step per version (`database.steps.dart` keeps each schema as it was then).
final OnUpgrade _steps = stepByStep(
  // ISSUE-033: a new, empty table. No row that was there is touched.
  from1To2: (m, schema) async {
    await m.createTable(schema.avatars);
  },
);
