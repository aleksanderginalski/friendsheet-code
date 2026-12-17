import 'package:drift/drift.dart';

import '../data/database.dart';
import 'person_writer.dart' show AfterStep;

// Writing a pair (ISSUE-013; vault 05_DESIGN/osoba.md #R7, #R13–#R15; ADR-003): two people linked and unlinked. One row
// of `pairs` is the whole pair — the first version kept no history of former pairs (its unlink deleted `partnerId` and
// `partnerLinkedAt`), so unlinking deletes the row. The topics of a pair stay as they are (D1 = a: their merging and
// splitting is ISSUE-015's). Each change is one transaction; a meeting's `updated_at` never changes.
//
// Rules (data-model.md → `pairs`): the smaller id is `person_a_id`, and a person is in at most one pair. SQL keeps
// UNIQUE on each column alone, so a person who is `person_b_id` of one pair could still be `person_a_id` of another —
// the write path refuses that, looking at both columns.

/// Nothing was written: the same person twice, a person gone, or one of the two already in a pair. [reason] never
/// carries a name.
class PairRejected implements Exception {
  const PairRejected(this.reason);

  final String reason;

  @override
  String toString() => 'PairRejected: $reason';
}

/// What [unlinkPair] took: the pair's row with its id and `linked_at`.
class PairSnapshot {
  const PairSnapshot._(this.pair);

  final Pair pair;
}

/// Links [personId] and [otherId] (osoba.md #R15) and returns the row written — `linked_at` is now. The same person,
/// a person gone, or either of them in a pair already (in either column) — [PairRejected], nothing written.
Future<Pair> linkPair(
  FriendsheetDatabase db,
  int personId,
  int otherId, {
  DateTime? now,
  AfterStep? afterStep,
}) async {
  if (personId == otherId) throw const PairRejected('ta sama osoba');
  final DateTime at = (now ?? DateTime.now()).toUtc();
  return db.transaction(() async {
    for (final int id in [personId, otherId]) {
      if (await (db.select(
            db.persons,
          )..where((p) => p.id.equals(id))).getSingleOrNull() ==
          null) {
        throw const PairRejected('nie ma osoby');
      }
    }
    if (await _paired(db, [personId, otherId])) {
      throw const PairRejected('osoba jest już w parze');
    }
    final int a = personId < otherId ? personId : otherId;
    final int b = personId < otherId ? otherId : personId;
    final int id = await db
        .into(db.pairs)
        .insert(
          PairsCompanion.insert(personAId: a, personBId: b, linkedAt: at),
        );
    await afterStep?.call('pair');
    return (db.select(db.pairs)..where((p) => p.id.equals(id))).getSingle();
  });
}

/// "Cofnij" of [linkPair]: the row goes again — only while it is the same row (the same id, people and `linked_at`);
/// otherwise [PairRejected] and nothing is written.
Future<void> undoLinkPair(
  FriendsheetDatabase db,
  Pair linked, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Pair? stored = await (db.select(
    db.pairs,
  )..where((p) => p.id.equals(linked.id))).getSingleOrNull();
  if (stored != linked) throw const PairRejected('para się zmieniła');
  await (db.delete(db.pairs)..where((p) => p.id.equals(linked.id))).go();
  await afterStep?.call('pair');
});

/// Unlinks pair [pairId] (osoba.md #R13) and returns what it took. Both people, their meetings and topics stay.
Future<PairSnapshot> unlinkPair(
  FriendsheetDatabase db,
  int pairId, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Pair? pair = await (db.select(
    db.pairs,
  )..where((p) => p.id.equals(pairId))).getSingleOrNull();
  if (pair == null) throw const PairRejected('nie ma pary');
  await (db.delete(db.pairs)..where((p) => p.id.equals(pairId))).go();
  await afterStep?.call('pair');
  return PairSnapshot._(pair);
});

/// "Cofnij" of [unlinkPair]: the pair with the same id and `linked_at`. Fails — having written nothing — when either
/// person went into another pair meanwhile, or is gone.
Future<void> restorePair(
  FriendsheetDatabase db,
  PairSnapshot snapshot, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Pair p = snapshot.pair;
  if (await _paired(db, [p.personAId, p.personBId])) {
    throw const PairRejected('osoba jest już w parze');
  }
  await db.into(db.pairs).insert(p, mode: InsertMode.insertOrAbort);
  await afterStep?.call('pair');
});

/// Whether any of [people] is in a pair, in either column.
Future<bool> _paired(FriendsheetDatabase db, List<int> people) async =>
    await (db.select(db.pairs)
          ..where((p) => p.personAId.isIn(people) | p.personBId.isIn(people))
          ..limit(1))
        .getSingleOrNull() !=
    null;
