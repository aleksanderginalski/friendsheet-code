import 'package:drift/drift.dart';

import '../avatar/avatar_store.dart';
import '../data/database.dart';
import '../meetings/search.dart';
import 'person_details.dart';
import 'person_rules.dart';

// Writing a person (ISSUE-012; vault 05_DESIGN/osoba.md, lista-osob.md): a person added on the list, the first and last
// name corrected, nicknames added, corrected, put first and deleted, the birthday set and deleted, and — D1 = b — a
// person written down nowhere deleted. Each is one transaction: an interruption leaves all of it or nothing. Each
// touches only the rows of one person; a meeting's `updated_at` never changes (the first version's changes of a person
// did not touch meetings either).
//
// Order (data-model.md → Rules that are not tables): a person's nicknames have places 0, 1, 2… without gaps, and the
// key of `nicknames` is the person and the place — a nickname has no id of its own. So a deletion moves the later ones
// up **one row at a time, lowest first**, "Cofnij" moves them back **highest first**, and "Ustaw jako pierwszą" parks
// the moved one at −1 while the others step down — a single `UPDATE … SET position = position ± 1` may hit the key
// half-way (as notes.dart).
//
// "Cofnij" — the pattern of deletion.dart and notes.dart (Grobing's ADR-022): a deletion returns what it took and
// "Cofnij" puts it back through drift in one transaction. Afterwards the data fingerprint is the one from before.

/// Nothing was written: the input breaks a rule, or the person or nickname is gone. [reason] never carries a name.
class PersonRejected implements Exception {
  const PersonRejected(this.reason);

  final String reason;

  @override
  String toString() => 'PersonRejected: $reason';
}

/// The person is written down somewhere (D1 = b): they cannot be deleted. Nothing was written.
class PersonHasLinks implements Exception {
  const PersonHasLinks(this.links);

  final PersonLinks links;

  @override
  String toString() => 'PersonHasLinks';
}

/// What [deleteNickname] took, to put back with "Cofnij".
class NicknameSnapshot {
  const NicknameSnapshot._(this.nickname);

  /// The row as it was, with its place.
  final Nickname nickname;
}

/// What [deleteBirthday] took.
class BirthdaySnapshot {
  const BirthdaySnapshot._({
    required this.personId,
    required this.month,
    required this.day,
  });

  final int personId;
  final int month;
  final int day;
}

/// What [deletePerson] took: the person's row with its id, their nicknames and avatar.
class PersonSnapshot {
  const PersonSnapshot._({
    required this.person,
    required this.nicknames,
    required this.avatar,
  });

  final Person person;
  final List<Nickname> nicknames;
  final AvatarRow? avatar;
}

/// A step a test may fail the transaction after.
typedef AfterStep = Future<void> Function(String step);

/// Adds a person without a meeting (lista-osob.md #LO9) and returns their id. Names trimmed; an empty last name is none;
/// an empty first name — [PersonRejected]. The same first and last name as someone's (case and Polish letters aside)
/// needs [nickname] — the rule of "Nowe spotkanie" ([nicknameNeeded], meeting_writer.dart). Nothing else changes.
Future<int> addPerson(
  FriendsheetDatabase db, {
  required String firstName,
  String? lastName,
  String? nickname,
  DateTime? now,
  AfterStep? afterStep,
}) async {
  final String first = firstName.trim();
  if (first.isEmpty) throw const PersonRejected('puste imię');
  final String? last = _lastName(lastName);
  final String nick = (nickname ?? '').trim();
  final DateTime at = (now ?? DateTime.now()).toUtc();
  return db.transaction(() async {
    if (nicknameNeeded(await _everyone(db), first, last, nick)) {
      throw const PersonRejected(
        'takie imię i nazwisko już jest, potrzebna ksywka',
      );
    }
    final int id = await db
        .into(db.persons)
        .insert(
          PersonsCompanion.insert(
            firstName: first,
            lastName: Value(last),
            createdAt: at,
          ),
        );
    await afterStep?.call('person');
    if (nick.isNotEmpty) {
      await db
          .into(db.nicknames)
          .insert(
            NicknamesCompanion.insert(personId: id, position: 0, content: nick),
          );
      await afterStep?.call('nickname');
    }
    return id;
  });
}

/// Writes the first and last name of person [id] (osoba.md #R12) and returns whether anything was written. Trimmed; an
/// empty last name is none; as stored → nothing written. An empty first name — [PersonRejected]. A name that makes a
/// **new** twin (another person has it, this one had another and has no nickname) needs [nickname], written in the same
/// transaction (R-c); a twin from before does not block. `created_at`, `legacy_id`, the birthday and the links stay.
Future<bool> renamePerson(
  FriendsheetDatabase db,
  int id, {
  required String firstName,
  String? lastName,
  String? nickname,
  AfterStep? afterStep,
}) async {
  if (firstName.trim().isEmpty) throw const PersonRejected('puste imię');
  final String nick = (nickname ?? '').trim();
  return db.transaction(() async {
    final Person stored = await _person(db, id);
    // A field left as stored stays to the letter — spaces the first version kept included; a typed one is trimmed (the
    // rule of a meeting's name, data-model.md → Poprawka i usunięcie spotkania).
    final String first = untouchedName(firstName, stored.firstName)
        ? stored.firstName
        : firstName.trim();
    final String? last = untouchedName(lastName, stored.lastName)
        ? stored.lastName
        : _lastName(lastName);
    if (first == stored.firstName && last == stored.lastName) return false;
    final bool newName =
        personNameKey(first, last) !=
        personNameKey(stored.firstName, stored.lastName);
    final List<Nickname> own = await _nicknames(db, id);
    final List<PersonOption> others = [
      for (final PersonOption p in await _everyone(db))
        if (p.id != id) p,
    ];
    final bool needsNick =
        newName && own.isEmpty && personNamed(others, first, last) != null;
    if (needsNick && nick.isEmpty) {
      throw const PersonRejected(
        'takie imię i nazwisko już jest, potrzebna ksywka',
      );
    }
    await (db.update(db.persons)..where((p) => p.id.equals(id))).write(
      PersonsCompanion(firstName: Value(first), lastName: Value(last)),
    );
    await afterStep?.call('person');
    if (needsNick) {
      await db
          .into(db.nicknames)
          .insert(
            NicknamesCompanion.insert(personId: id, position: 0, content: nick),
          );
      await afterStep?.call('nickname');
    }
    return true;
  });
}

/// Adds [text] as the last nickname of person [personId] (osoba.md #R10). Trimmed; empty, or the same as one of theirs
/// (case and Polish letters aside) — [PersonRejected], nothing written.
Future<void> addNickname(
  FriendsheetDatabase db,
  int personId,
  String text, {
  AfterStep? afterStep,
}) async {
  final String content = text.trim();
  if (content.isEmpty) throw const PersonRejected('pusta ksywka');
  await db.transaction(() async {
    await _person(db, personId);
    final List<Nickname> own = await _nicknames(db, personId);
    if (nicknameTaken(own.map((n) => n.content), content)) {
      throw const PersonRejected('taka ksywka już jest');
    }
    await db
        .into(db.nicknames)
        .insert(
          NicknamesCompanion.insert(
            personId: personId,
            // After the last: with places 0, 1, 2… that is their number; a gap in older data would collide with it.
            position: own.isEmpty ? 0 : own.last.position + 1,
            content: content,
          ),
        );
    await afterStep?.call('nickname');
  });
}

/// Whether [text] repeats one of [nicknames] — case and Polish letters aside, spaces at the ends cut.
bool nicknameTaken(Iterable<String> nicknames, String text) {
  final String key = foldPolish(text.trim());
  return nicknames.any((n) => foldPolish(n.trim()) == key);
}

/// Writes [text] over the nickname at [position] of person [personId] and returns whether anything was written. The
/// place stays. As stored → nothing; empty or the same as another of theirs — [PersonRejected].
Future<bool> updateNickname(
  FriendsheetDatabase db,
  int personId,
  int position,
  String text, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final List<Nickname> own = await _nicknames(db, personId);
  final Nickname stored = _at(own, position);
  if (text == stored.content) return false;
  final String content = text.trim();
  if (content.isEmpty) throw const PersonRejected('pusta ksywka');
  if (content == stored.content) return false;
  if (nicknameTaken([
    for (final Nickname n in own)
      if (n.position != position) n.content,
  ], content)) {
    throw const PersonRejected('taka ksywka już jest');
  }
  await _nicknameRow(
    db,
    personId,
    position,
  ).write(NicknamesCompanion(content: Value(content)));
  await afterStep?.call('nickname');
  return true;
});

/// "Ustaw jako pierwszą" (osoba.md #R10, K2): the nickname at [position] goes to place 0, the ones before it step down
/// one, keeping their order; returns false — nothing written — when it is first already.
Future<bool> moveNicknameFirst(
  FriendsheetDatabase db,
  int personId,
  int position, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final List<Nickname> own = await _nicknames(db, personId);
  _at(own, position);
  if (position == own.first.position) return false;
  await _nicknameRow(
    db,
    personId,
    position,
  ).write(const NicknamesCompanion(position: Value(-1)));
  await afterStep?.call('parked');
  for (final Nickname n in own.reversed) {
    if (n.position >= position) continue;
    await _nicknameRow(
      db,
      personId,
      n.position,
    ).write(NicknamesCompanion(position: Value(n.position + 1)));
  }
  await afterStep?.call('moved');
  await _nicknameRow(
    db,
    personId,
    -1,
  ).write(NicknamesCompanion(position: Value(own.first.position)));
  return true;
});

/// Deletes the nickname at [position] of person [personId] and returns what it took; the later ones move up a place.
Future<NicknameSnapshot> deleteNickname(
  FriendsheetDatabase db,
  int personId,
  int position, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final List<Nickname> own = await _nicknames(db, personId);
  final Nickname taken = _at(own, position);
  await (db.delete(db.nicknames)..where(
        (n) => n.personId.equals(personId) & n.position.equals(position),
      ))
      .go();
  await afterStep?.call('deleted');
  for (final Nickname n in own) {
    if (n.position <= position) continue;
    await _nicknameRow(
      db,
      personId,
      n.position,
    ).write(NicknamesCompanion(position: Value(n.position - 1)));
  }
  await afterStep?.call('moved');
  return NicknameSnapshot._(taken);
});

/// "Cofnij": the nickname comes back in its place — the ones from that place on move down a place first, highest
/// first. Fails — having written nothing — when the person is gone or the same nickname was added meanwhile.
Future<void> restoreNickname(
  FriendsheetDatabase db,
  NicknameSnapshot snapshot, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Nickname n = snapshot.nickname;
  await _person(db, n.personId);
  final List<Nickname> own = await _nicknames(db, n.personId);
  if (nicknameTaken(own.map((o) => o.content), n.content)) {
    throw const PersonRejected('taka ksywka już jest');
  }
  for (final Nickname o in own.reversed) {
    if (o.position < n.position) continue;
    await _nicknameRow(
      db,
      n.personId,
      o.position,
    ).write(NicknamesCompanion(position: Value(o.position + 1)));
  }
  await afterStep?.call('moved');
  // With fewer nicknames than before (one deleted meanwhile) the place is past the end: last, no gap.
  final int end = own.isEmpty ? 0 : own.last.position + 1;
  await db
      .into(db.nicknames)
      .insert(
        n.copyWith(position: n.position > end ? end : n.position),
        mode: InsertMode.insertOrAbort,
      );
});

/// Sets the birthday of person [id] (osoba.md #R11) and returns whether anything was written: 29 February yes, 31 April
/// no — [PersonRejected]. As stored → nothing.
Future<bool> setBirthday(
  FriendsheetDatabase db,
  int id,
  int month,
  int day, {
  AfterStep? afterStep,
}) async {
  if (!isBirthday(month, day)) {
    throw const PersonRejected('nie ma takiego dnia');
  }
  return db.transaction(() async {
    final Person stored = await _person(db, id);
    if (stored.birthMonth == month && stored.birthDay == day) return false;
    await (db.update(db.persons)..where((p) => p.id.equals(id))).write(
      PersonsCompanion(birthMonth: Value(month), birthDay: Value(day)),
    );
    await afterStep?.call('person');
    return true;
  });
}

/// Deletes the birthday of person [id] and returns what it took; [PersonRejected] when there is none.
Future<BirthdaySnapshot> deleteBirthday(
  FriendsheetDatabase db,
  int id, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Person stored = await _person(db, id);
  final int? month = stored.birthMonth, day = stored.birthDay;
  if (month == null || day == null) {
    throw const PersonRejected('nie ma urodzin');
  }
  await (db.update(db.persons)..where((p) => p.id.equals(id))).write(
    const PersonsCompanion(birthMonth: Value(null), birthDay: Value(null)),
  );
  await afterStep?.call('person');
  return BirthdaySnapshot._(personId: id, month: month, day: day);
});

/// "Cofnij" of [deleteBirthday]: the date comes back — unless another was set meanwhile, which stays.
Future<void> restoreBirthday(
  FriendsheetDatabase db,
  BirthdaySnapshot snapshot,
) => db.transaction(() async {
  final Person stored = await _person(db, snapshot.personId);
  if (stored.birthMonth != null) return;
  await (db.update(
    db.persons,
  )..where((p) => p.id.equals(snapshot.personId))).write(
    PersonsCompanion(
      birthMonth: Value(snapshot.month),
      birthDay: Value(snapshot.day),
    ),
  );
});

/// Deletes person [id] with their nicknames and avatar (D1 = b) and returns what it took. A person written down
/// anywhere — at a meeting, in a pair, a group, a topic or with a photo — is not deleted: [PersonHasLinks], nothing
/// written.
Future<PersonSnapshot> deletePerson(
  FriendsheetDatabase db,
  int id, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Person person = await _person(db, id);
  final PersonLinks links = await readPersonLinks(db, id);
  if (!links.none) throw PersonHasLinks(links);
  final List<Nickname> nicknames = await _nicknames(db, id);
  await (db.delete(db.nicknames)..where((n) => n.personId.equals(id))).go();
  await afterStep?.call('nicknames');
  final AvatarRow? avatar = await takeAvatarRow(db, id);
  await afterStep?.call('avatar');
  await (db.delete(db.persons)..where((p) => p.id.equals(id))).go();
  await afterStep?.call('person');
  return PersonSnapshot._(person: person, nicknames: nicknames, avatar: avatar);
});

/// "Cofnij" of [deletePerson]: the person with the same id, then their nicknames in their places and the avatar. Fails —
/// having written nothing — when the id was taken meanwhile.
Future<void> restorePerson(
  FriendsheetDatabase db,
  PersonSnapshot snapshot, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  await db
      .into(db.persons)
      .insert(snapshot.person, mode: InsertMode.insertOrAbort);
  await afterStep?.call('person');
  for (final Nickname n in snapshot.nicknames) {
    await db.into(db.nicknames).insert(n, mode: InsertMode.insertOrAbort);
  }
  if (snapshot.avatar case final AvatarRow avatar) {
    await db.into(db.avatars).insert(avatar, mode: InsertMode.insertOrAbort);
  }
});

/// Whether [typed] is the stored name as it was — an empty field for no last name.
bool untouchedName(String? typed, String? stored) =>
    (typed ?? '') == (stored ?? '');

String? _lastName(String? lastName) {
  final String? last = lastName?.trim();
  return last == null || last.isEmpty ? null : last;
}

Future<Person> _person(FriendsheetDatabase db, int id) async {
  final Person? p = await (db.select(
    db.persons,
  )..where((r) => r.id.equals(id))).getSingleOrNull();
  if (p == null) throw const PersonRejected('nie ma osoby');
  return p;
}

/// The person's nicknames by place.
Future<List<Nickname>> _nicknames(FriendsheetDatabase db, int personId) =>
    (db.select(db.nicknames)
          ..where((n) => n.personId.equals(personId))
          ..orderBy([(n) => OrderingTerm.asc(n.position)]))
        .get();

Nickname _at(List<Nickname> own, int position) {
  for (final Nickname n in own) {
    if (n.position == position) return n;
  }
  throw const PersonRejected('nie ma ksywki');
}

UpdateStatement<$NicknamesTable, Nickname> _nicknameRow(
  FriendsheetDatabase db,
  int personId,
  int position,
) =>
    db.update(db.nicknames)
      ..where((n) => n.personId.equals(personId) & n.position.equals(position));

/// Every person's first and last name, for the twin rule.
Future<List<PersonOption>> _everyone(FriendsheetDatabase db) async => [
  for (final QueryRow r
      in await db
          .customSelect('SELECT id, first_name, last_name FROM persons')
          .get())
    PersonOption(
      id: r.read<int>('id'),
      firstName: r.read<String>('first_name'),
      lastName: r.readNullable<String>('last_name'),
    ),
];
