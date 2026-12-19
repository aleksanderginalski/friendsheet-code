import 'package:drift/drift.dart';

import '../data/database.dart';
import '../persons/person_rules.dart';
import '../photos/photo_store.dart';
import 'meeting_details.dart';
import 'meeting_rules.dart';
import 'search.dart';

// The first write path of the app (ISSUE-009): a new meeting from the "Nowe spotkanie" screen. The rules SQL does not
// keep (vault 04_ARCHITECTURE/data-model.md → Rules that are not tables) are checked here, before the first write, and
// everything — new people, new activities, the meeting, its links and its note — is written in one transaction: an
// interruption leaves either the whole meeting or nothing. The path only adds rows; it never changes or deletes one.
//
// From the first version: an activity of the second level is stored with its parent, right after it and without
// repeats (statistics count every stored activity, so history and new entries count the same). New here: a person or
// an activity typed on the screen is written together with the meeting, so an abandoned entry leaves nothing behind.
//
// ISSUE-010 adds the second path: a correction of a stored meeting ([updateMeeting], nowe-spotkanie.md → Edit mode). It
// writes only what changed (E-d), so a record from the import stays as it was wherever the author did not touch it.

/// Who was at the meeting: a person already in the journal, or one typed on the screen.
sealed class DraftPerson {
  const DraftPerson();
}

class ExistingPerson extends DraftPerson {
  const ExistingPerson(this.id);

  final int id;
}

class NewPerson extends DraftPerson {
  const NewPerson({required this.firstName, this.lastName, this.nickname});

  final String firstName;
  final String? lastName;

  /// Required when another person has the same first and last name (the first version's rule).
  final String? nickname;
}

/// What was done: an activity already in the journal, or one typed on the screen (first level, can be chosen).
sealed class DraftActivity {
  const DraftActivity();
}

class ExistingActivity extends DraftActivity {
  const ExistingActivity(this.id);

  final int id;
}

class NewActivity extends DraftActivity {
  const NewActivity(this.name);

  final String name;
}

/// A meeting as typed on the screen, before it is checked.
class MeetingDraft {
  const MeetingDraft({
    required this.day,
    required this.name,
    this.weight = meetingDefaultWeight,
    this.note = '',
    required this.people,
    required this.activities,
    this.photos = const [],
  });

  /// `YYYY-MM-DD`, the calendar day (ADR-002).
  final String day;
  final String name;
  final int weight;
  final String note;

  /// In the order they were chosen.
  final List<DraftPerson> people;
  final List<DraftActivity> activities;

  /// Photos picked on the screen (ISSUE-017, 05_DESIGN/nowe-spotkanie.md #11a), already placed in the media directory
  /// (`PhotoStore.place`) — paths relative to it, in the row's order. Written with the meeting, in its transaction.
  final List<String> photos;
}

/// The draft breaks a rule; nothing was written. [problems] are told without any value from the data.
class MeetingDraftRejected implements Exception {
  const MeetingDraftRejected(this.problems);

  final List<String> problems;

  @override
  String toString() => 'MeetingDraftRejected: ${problems.join('; ')}';
}

/// The icon key of an activity typed on the screen — the first version's default; the icons themselves are ISSUE-014.
const String newActivityIcon = 'category';

/// The problems of [draft] that need no database, in the screen's order. Empty = it may be written.
List<String> draftProblems(MeetingDraft draft) => _problems(
  day: draft.day,
  name: draft.name,
  weight: draft.weight,
  people: draft.people,
  activities: draft.activities,
  needPeople: true,
  needActivities: true,
);

List<String> _problems({
  required String day,
  required String name,
  required int weight,
  required List<DraftPerson> people,
  required List<DraftActivity> activities,
  required bool needPeople,
  required bool needActivities,
}) {
  final String trimmed = name.trim();
  return [
    if (!isCalendarDay(day)) 'spotkanie: dzień nie jest datą',
    if (needPeople && people.isEmpty) 'spotkanie: brak osób',
    if (needActivities && activities.isEmpty) 'spotkanie: brak aktywności',
    if (trimmed.isEmpty) 'spotkanie: pusta nazwa',
    if (trimmed.length > meetingNameMaxLength)
      'spotkanie: nazwa dłuższa niż $meetingNameMaxLength znaków',
    if (!meetingWeights.contains(weight))
      'spotkanie: waga spoza ${meetingWeights.join(', ')}',
    if (people.whereType<NewPerson>().any((p) => p.firstName.trim().isEmpty))
      'nowa osoba: puste imię',
    if (activities.whereType<NewActivity>().any((a) => a.name.trim().isEmpty))
      'nowa aktywność: pusta nazwa',
    if (_repeats(people.whereType<ExistingPerson>().map((p) => p.id)))
      'spotkanie: ta sama osoba dwa razy',
    if (_repeats(activities.whereType<ExistingActivity>().map((a) => a.id)))
      'spotkanie: ta sama aktywność dwa razy',
  ];
}

bool _repeats(Iterable<int> ids) => ids.length != ids.toSet().length;

/// Writes [draft] as a new meeting and returns its id; throws [MeetingDraftRejected] — having written nothing — when a
/// rule is broken. [now] is the moment of the entry (tests); [afterStep] lets a test fail the transaction half-way.
Future<int> saveNewMeeting(
  FriendsheetDatabase db,
  MeetingDraft draft, {
  DateTime? now,
  Future<void> Function(String step)? afterStep,
}) async {
  final List<String> problems = draftProblems(draft);
  if (problems.isNotEmpty) throw MeetingDraftRejected(problems);
  final DateTime at = (now ?? DateTime.now()).toUtc();
  Future<void> step(String name) async => afterStep?.call(name);

  return db.transaction(() async {
    await _checkAgainstJournal(db, draft.people, draft.activities);

    final List<int> personIds = await _peopleIds(db, draft.people, at);
    await step('persons');

    final List<int> chosenActivities = await _activityIds(
      db,
      draft.activities,
      at,
    );
    await step('activities');

    final int meetingId = await db
        .into(db.meetings)
        .insert(
          MeetingsCompanion.insert(
            name: draft.name.trim(),
            day: draft.day,
            weight: draft.weight,
            createdAt: at,
            updatedAt: at,
          ),
        );
    await step('meeting');

    for (int i = 0; i < personIds.length; i++) {
      await db
          .into(db.meetingPersons)
          .insert(
            MeetingPersonsCompanion.insert(
              meetingId: meetingId,
              personId: personIds[i],
              position: i,
            ),
          );
    }
    final List<int> stored = await _withParents(db, chosenActivities);
    for (int i = 0; i < stored.length; i++) {
      await db
          .into(db.meetingActivities)
          .insert(
            MeetingActivitiesCompanion.insert(
              meetingId: meetingId,
              activityId: stored[i],
              position: i,
            ),
          );
    }
    await step('links');

    final String note = draft.note.trim();
    if (note.isNotEmpty) {
      await db
          .into(db.notes)
          .insert(
            NotesCompanion.insert(
              meetingId: meetingId,
              position: 0,
              content: note,
            ),
          );
    }
    await step('note');

    await insertMeetingPhotos(db, meetingId, draft.photos);
    await step('photos');
    return meetingId;
  });
}

/// A correction of a stored meeting, as typed on the edit screen (nowe-spotkanie.md → Edit mode).
class MeetingEdit {
  const MeetingEdit({
    required this.day,
    required this.name,
    required this.weight,
    required this.people,
    required this.activities,
  });

  /// `YYYY-MM-DD`, the calendar day (ADR-002).
  final String day;
  final String name;
  final int weight;

  /// In order.
  final List<DraftPerson> people;

  /// The shown activities in order ([MeetingDetails.shownActivities]): a parent stored with its child is not among them
  /// and comes back with the child.
  final List<DraftActivity> activities;
}

/// Writes [edit] over meeting [id] and returns whether anything was written; throws [MeetingDraftRejected] — having
/// written nothing — when a rule is broken or there is no such meeting. One transaction, and **only what changed**
/// (nowe-spotkanie.md E-d): the name, day and weight with `updated_at` in one update; the links to people rewritten only
/// when the people changed, the links to activities only when the shown ones changed (each child with its parent
/// again); `created_at`, `legacy_id` and the notes never. Nothing changed — nothing written, `updated_at` stays (E-c).
/// People and activities are required only when the meeting had them (E-b: 17 meetings came from the import without
/// people). [now] is the moment of the correction (tests); [afterStep] lets a test fail the transaction half-way.
Future<bool> updateMeeting(
  FriendsheetDatabase db,
  int id,
  MeetingEdit edit, {
  DateTime? now,
  Future<void> Function(String step)? afterStep,
}) async {
  final DateTime at = (now ?? DateTime.now()).toUtc();
  Future<void> step(String name) async => afterStep?.call(name);
  return db.transaction(() async {
    final MeetingDetails? stored = await readMeeting(db, id);
    if (stored == null) {
      throw const MeetingDraftRejected(['spotkanie: nie ma go w dzienniku']);
    }
    final List<int> storedPeople = [for (final p in stored.people) p.id];
    final List<int> shown = [for (final a in stored.shownActivities) a.id];
    final List<String> problems = _problems(
      day: edit.day,
      name: edit.name,
      weight: edit.weight,
      people: edit.people,
      activities: edit.activities,
      needPeople: storedPeople.isNotEmpty,
      needActivities: shown.isNotEmpty,
    );
    if (problems.isNotEmpty) throw MeetingDraftRejected(problems);
    await _checkAgainstJournal(
      db,
      edit.people,
      edit.activities,
      kept: {for (final a in stored.activities) a.id},
    );

    // A name as typed is trimmed — but an untouched one stays as stored, spaces at its ends included: the first
    // version did not trim, and a correction must not change what the author did not touch (E-d; found by
    // tool/edit_delete_check.dart on the made-up copy, which has such names as the real one does).
    final bool nameChanged = edit.name != stored.name;
    final String name = nameChanged ? edit.name.trim() : stored.name;
    final bool peopleChanged =
        edit.people.any((p) => p is NewPerson) ||
        !_sameList([
          for (final p in edit.people.whereType<ExistingPerson>()) p.id,
        ], storedPeople);
    final bool activitiesChanged =
        edit.activities.any((a) => a is NewActivity) ||
        !_sameList([
          for (final a in edit.activities.whereType<ExistingActivity>()) a.id,
        ], shown);
    final bool fieldsChanged =
        nameChanged || edit.day != stored.day || edit.weight != stored.weight;
    if (!peopleChanged && !activitiesChanged && !fieldsChanged) return false;

    if (peopleChanged) {
      final List<int> ids = await _peopleIds(db, edit.people, at);
      await (db.delete(
        db.meetingPersons,
      )..where((l) => l.meetingId.equals(id))).go();
      for (int i = 0; i < ids.length; i++) {
        await db
            .into(db.meetingPersons)
            .insert(
              MeetingPersonsCompanion.insert(
                meetingId: id,
                personId: ids[i],
                position: i,
              ),
            );
      }
    }
    await step('persons');

    if (activitiesChanged) {
      final List<int> chosen = await _activityIds(db, edit.activities, at);
      final List<int> links = await _withParents(db, chosen);
      await (db.delete(
        db.meetingActivities,
      )..where((l) => l.meetingId.equals(id))).go();
      for (int i = 0; i < links.length; i++) {
        await db
            .into(db.meetingActivities)
            .insert(
              MeetingActivitiesCompanion.insert(
                meetingId: id,
                activityId: links[i],
                position: i,
              ),
            );
      }
    }
    await step('activities');

    await (db.update(db.meetings)..where((m) => m.id.equals(id))).write(
      MeetingsCompanion(
        name: Value(name),
        day: Value(edit.day),
        weight: Value(edit.weight),
        updatedAt: Value(at),
      ),
    );
    await step('meeting');
    return true;
  });
}

/// The ids of [people] in order: an existing person's own, a new one's after writing them (with the nickname).
Future<List<int>> _peopleIds(
  FriendsheetDatabase db,
  List<DraftPerson> people,
  DateTime at,
) async {
  final List<int> ids = [];
  for (final DraftPerson p in people) {
    switch (p) {
      case ExistingPerson(:final int id):
        ids.add(id);
      case final NewPerson np:
        final String? last = np.lastName?.trim();
        final int id = await db
            .into(db.persons)
            .insert(
              PersonsCompanion.insert(
                firstName: np.firstName.trim(),
                lastName: Value(last == null || last.isEmpty ? null : last),
                createdAt: at,
              ),
            );
        final String? nick = np.nickname?.trim();
        if (nick != null && nick.isNotEmpty) {
          await db
              .into(db.nicknames)
              .insert(
                NicknamesCompanion.insert(
                  personId: id,
                  position: 0,
                  content: nick,
                ),
              );
        }
        ids.add(id);
    }
  }
  return ids;
}

/// The ids of [activities] in order: an existing activity's own, a new one's after writing it (first level, can be
/// chosen, the default icon).
Future<List<int>> _activityIds(
  FriendsheetDatabase db,
  List<DraftActivity> activities,
  DateTime at,
) async {
  final List<int> ids = [];
  for (final DraftActivity a in activities) {
    switch (a) {
      case ExistingActivity(:final int id):
        ids.add(id);
      case NewActivity(:final String name):
        ids.add(
          await db
              .into(db.activities)
              .insert(
                ActivitiesCompanion.insert(
                  name: name.trim(),
                  icon: newActivityIcon,
                  isSelectable: true,
                  createdAt: at,
                ),
              ),
        );
    }
  }
  return ids;
}

/// Rules that need the journal: the people and activities exist, the activities can be chosen at a meeting — except
/// [kept], already stored at the corrected meeting (an import may hold one that cannot be chosen; nowe-spotkanie.md
/// E4) — a new person with the name of another has a nickname, a new activity does not repeat the name of any activity
/// (ISSUE-014 — before, only of those that can be chosen).
Future<void> _checkAgainstJournal(
  FriendsheetDatabase db,
  List<DraftPerson> draftPeople,
  List<DraftActivity> draftActivities, {
  Set<int> kept = const {},
}) async {
  final List<String> problems = [];
  final Set<int> personIds = {
    for (final r in await db.customSelect('SELECT id FROM persons').get())
      r.read<int>('id'),
  };
  if (draftPeople.whereType<ExistingPerson>().any(
    (p) => !personIds.contains(p.id),
  )) {
    problems.add('spotkanie: osoby nie ma w dzienniku');
  }
  final List<QueryRow> activities = await db
      .customSelect('SELECT id, name, is_selectable FROM activities')
      .get();
  final Set<int> selectable = {
    for (final r in activities)
      if (r.read<bool>('is_selectable')) r.read<int>('id'),
  };
  final Set<int> known = {for (final r in activities) r.read<int>('id')};
  if (draftActivities.whereType<ExistingActivity>().any(
    (a) => kept.contains(a.id)
        ? !known.contains(a.id)
        : !selectable.contains(a.id),
  )) {
    problems.add('spotkanie: aktywności nie można wybrać');
  }

  final List<PersonOption> people = [
    for (final r
        in await db
            .customSelect('SELECT id, first_name, last_name FROM persons')
            .get())
      PersonOption(
        id: r.read<int>('id'),
        firstName: r.read<String>('first_name'),
        lastName: r.readNullable<String>('last_name'),
      ),
  ];
  int newId = -1;
  for (final NewPerson p in draftPeople.whereType<NewPerson>()) {
    // The same rule as a person added on the list of people (person_writer.dart → addPerson).
    if (nicknameNeeded(people, p.firstName, p.lastName, p.nickname)) {
      problems.add(
        'nowa osoba: takie imię i nazwisko już jest, potrzebna ksywka',
      );
    }
    people.add(
      PersonOption(id: newId--, firstName: p.firstName, lastName: p.lastName),
    );
  }

  // Every activity, also one that cannot be chosen (ISSUE-014: one rule with the tree, aktywnosci.md #A7).
  final List<ActivityOption> named = [
    for (final r in activities)
      ActivityOption(id: r.read<int>('id'), name: r.read<String>('name')),
  ];
  for (final NewActivity a in draftActivities.whereType<NewActivity>()) {
    if (activityNamed(named, a.name) != null) {
      problems.add('nowa aktywność: taka nazwa już jest');
    }
    named.add(ActivityOption(id: newId--, name: a.name));
  }
  if (problems.isNotEmpty) throw MeetingDraftRejected(problems);
}

/// Whether [a] and [b] hold the same ids in the same order. (Not Flutter's listEquals: this file runs in the PC tools
/// too, without Flutter — tool/edit_delete_check.dart.)
bool _sameList(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The chosen activities with each one's parent right after it, without repeats: two children of one parent →
/// child 1, parent, child 2 (the first version's order).
Future<List<int>> _withParents(FriendsheetDatabase db, List<int> chosen) async {
  final Map<int, int?> parents = {
    for (final r
        in await db.customSelect('SELECT id, parent_id FROM activities').get())
      r.read<int>('id'): r.readNullable<int>('parent_id'),
  };
  final List<int> out = [];
  for (final int id in chosen) {
    if (!out.contains(id)) out.add(id);
    final int? parent = parents[id];
    if (parent != null && !out.contains(parent)) out.add(parent);
  }
  return out;
}
