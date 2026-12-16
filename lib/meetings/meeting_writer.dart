import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../data/database.dart';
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
  });

  /// `YYYY-MM-DD`, the calendar day (ADR-002).
  final String day;
  final String name;
  final int weight;
  final String note;

  /// In the order they were chosen.
  final List<DraftPerson> people;
  final List<DraftActivity> activities;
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
List<String> draftProblems(MeetingDraft draft) {
  final String name = draft.name.trim();
  return [
    if (!isCalendarDay(draft.day)) 'spotkanie: dzień nie jest datą',
    if (draft.people.isEmpty) 'spotkanie: brak osób',
    if (draft.activities.isEmpty) 'spotkanie: brak aktywności',
    if (name.isEmpty) 'spotkanie: pusta nazwa',
    if (name.length > meetingNameMaxLength)
      'spotkanie: nazwa dłuższa niż $meetingNameMaxLength znaków',
    if (!meetingWeights.contains(draft.weight))
      'spotkanie: waga spoza ${meetingWeights.join(', ')}',
    if (draft.people.whereType<NewPerson>().any(
      (p) => p.firstName.trim().isEmpty,
    ))
      'nowa osoba: puste imię',
    if (draft.activities.whereType<NewActivity>().any(
      (a) => a.name.trim().isEmpty,
    ))
      'nowa aktywność: pusta nazwa',
    if (_repeats(draft.people.whereType<ExistingPerson>().map((p) => p.id)))
      'spotkanie: ta sama osoba dwa razy',
    if (_repeats(
      draft.activities.whereType<ExistingActivity>().map((a) => a.id),
    ))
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
  @visibleForTesting Future<void> Function(String step)? afterStep,
}) async {
  final List<String> problems = draftProblems(draft);
  if (problems.isNotEmpty) throw MeetingDraftRejected(problems);
  final DateTime at = (now ?? DateTime.now()).toUtc();
  Future<void> step(String name) async => afterStep?.call(name);

  return db.transaction(() async {
    await _checkAgainstJournal(db, draft);

    final List<int> personIds = [];
    for (final DraftPerson p in draft.people) {
      switch (p) {
        case ExistingPerson(:final int id):
          personIds.add(id);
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
          personIds.add(id);
      }
    }
    await step('persons');

    final List<int> chosenActivities = [];
    for (final DraftActivity a in draft.activities) {
      switch (a) {
        case ExistingActivity(:final int id):
          chosenActivities.add(id);
        case NewActivity(:final String name):
          chosenActivities.add(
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
    return meetingId;
  });
}

/// Rules that need the journal: the people and activities exist, the activities can be chosen at a meeting, a new
/// person with the name of another has a nickname, a new activity does not repeat a name.
Future<void> _checkAgainstJournal(
  FriendsheetDatabase db,
  MeetingDraft draft,
) async {
  final List<String> problems = [];
  final Set<int> personIds = {
    for (final r in await db.customSelect('SELECT id FROM persons').get())
      r.read<int>('id'),
  };
  if (draft.people.whereType<ExistingPerson>().any(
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
  if (draft.activities.whereType<ExistingActivity>().any(
    (a) => !selectable.contains(a.id),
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
  for (final NewPerson p in draft.people.whereType<NewPerson>()) {
    final bool twin = personNamed(people, p.firstName, p.lastName) != null;
    if (twin && (p.nickname ?? '').trim().isEmpty) {
      problems.add(
        'nowa osoba: takie imię i nazwisko już jest, potrzebna ksywka',
      );
    }
    people.add(
      PersonOption(id: newId--, firstName: p.firstName, lastName: p.lastName),
    );
  }

  final List<ActivityOption> named = [
    for (final r in activities)
      if (r.read<bool>('is_selectable'))
        ActivityOption(id: r.read<int>('id'), name: r.read<String>('name')),
  ];
  for (final NewActivity a in draft.activities.whereType<NewActivity>()) {
    if (activityNamed(named, a.name) != null) {
      problems.add('nowa aktywność: taka nazwa już jest');
    }
    named.add(ActivityOption(id: newId--, name: a.name));
  }
  if (problems.isNotEmpty) throw MeetingDraftRejected(problems);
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
