import 'package:drift/drift.dart';

import '../data/database.dart';
import '../topics/topic_list.dart';
import '../topics/topic_rules.dart';
import '../topics/topic_writer.dart';
import 'person_writer.dart' show AfterStep;

// Writing a pair (ISSUE-013; vault 05_DESIGN/osoba.md #R7, #R13–#R15, #R21, #R22; ADR-003, ADR-004): two people linked
// and unlinked. One row of `pairs` is the whole pair — the first version kept no history of former pairs (its unlink
// deleted `partnerId` and `partnerLinkedAt`), so unlinking deletes the row. Each change is one transaction; a meeting's
// `updated_at` never changes.
//
// Rules (data-model.md → `pairs`): the smaller id is `person_a_id`, and a person is in at most one pair. SQL keeps
// UNIQUE on each column alone, so a person who is `person_b_id` of one pair could still be `person_a_id` of another —
// the write path refuses that, looking at both columns.
//
// Topics (ISSUE-015, the first version's rules — `catch_up_topic_repository.dart`, `person_detail_screen.dart`): a pair's
// topic is two copies (ADR-004). Linking may copy the open topics each of the two lacks to the other (#R21, D5 = P-a);
// a copy is made at the moment of linking. Unlinking sorts the open topics of the person whose screen it is: those of
// the couple era — made from the moment of linking and not a copy of a topic the partner had before it — go where the
// author says (#R22: only this person · both · only the partner · neither; both by default), and the copies made at
// linking go on both sides by themselves; discussed topics stay. The pair's row and its topics in one transaction.

/// Nothing was written: the same person twice, a person gone, or one of the two already in a pair. [reason] never
/// carries a name.
class PairRejected implements Exception {
  const PairRejected(this.reason);

  final String reason;

  @override
  String toString() => 'PairRejected: $reason';
}

/// What [unlinkPair] took: the pair's row with its id and `linked_at`, and the topics the unlinking deleted.
class PairSnapshot {
  const PairSnapshot._(this.pair, this.topics);

  final Pair pair;
  final DeletedTopics topics;
}

/// What [linkPairWithTopics] wrote: the pair's row and the copies of topics made at linking.
class LinkedPair {
  const LinkedPair._(this.pair, this.copies);

  final Pair pair;
  final List<Topic> copies;
}

/// Where a topic of the couple era goes at unlinking (#R22), as seen from the person whose screen it is.
enum TopicShare {
  /// Only this person keeps it — the partner's copy goes.
  mine,

  /// Both keep it, each their own copy (the default; the first version's "Shared").
  both,

  /// Only the partner keeps it — this person's topic goes.
  theirs,

  /// Neither: the topic and its copy go.
  delete,
}

/// Links [personId] and [otherId] (osoba.md #R15) without copying topics and returns the row written — `linked_at` is
/// now. The same person, a person gone, or either of them in a pair already (in either column) — [PairRejected],
/// nothing written.
Future<Pair> linkPair(
  FriendsheetDatabase db,
  int personId,
  int otherId, {
  DateTime? now,
  AfterStep? afterStep,
}) async => (await linkPairWithTopics(
  db,
  personId,
  otherId,
  copyTopics: false,
  now: now,
  afterStep: afterStep,
)).pair;

/// How many open topics of [personId] — and of [otherId] — the other one lacks (by text, trimmed, case aside): what
/// linking with "Połącz tematy" would copy (#R21). Both zero — no question.
Future<({int mine, int theirs})> topicsToCopy(
  FriendsheetDatabase db,
  int personId,
  int otherId,
) async {
  final List<Topic> mine = await _open(db, personId);
  final List<Topic> theirs = await _open(db, otherId);
  return (
    mine: _missing(mine, theirs).length,
    theirs: _missing(theirs, mine).length,
  );
}

/// Links [personId] and [otherId] as [linkPair] does; with [copyTopics] ("Połącz tematy", #R21) the open topics each
/// of them lacks are copied to the other, made at the moment of linking with the same "kiedy" — in the same
/// transaction.
Future<LinkedPair> linkPairWithTopics(
  FriendsheetDatabase db,
  int personId,
  int otherId, {
  required bool copyTopics,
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
    final List<int> copied = [];
    if (copyTopics) {
      final List<Topic> mine = await _open(db, personId);
      final List<Topic> theirs = await _open(db, otherId);
      for (final Topic t in _missing(mine, theirs)) {
        copied.add(await insertTopicCopy(db, t, otherId, at));
      }
      for (final Topic t in _missing(theirs, mine)) {
        copied.add(await insertTopicCopy(db, t, personId, at));
      }
      await afterStep?.call('copies');
    }
    return LinkedPair._(
      await (db.select(db.pairs)..where((p) => p.id.equals(id))).getSingle(),
      await (db.select(db.topics)..where((t) => t.id.isIn(copied))).get(),
    );
  });
}

/// "Cofnij" of [linkPair] and [linkPairWithTopics]: the row goes again, with the topic copies made at linking — only
/// while they are the same rows (the same id, people and `linked_at`; each copy untouched); otherwise [PairRejected]
/// and nothing is written.
Future<void> undoLinkPair(
  FriendsheetDatabase db,
  Pair linked, {
  List<Topic> copies = const [],
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Pair? stored = await (db.select(
    db.pairs,
  )..where((p) => p.id.equals(linked.id))).getSingleOrNull();
  if (stored != linked) throw const PairRejected('para się zmieniła');
  final List<Topic> now = copies.isEmpty
      ? const []
      : await (db.select(
          db.topics,
        )..where((t) => t.id.isIn([for (final c in copies) c.id]))).get();
  for (final Topic c in copies) {
    if (!now.contains(c)) throw const PairRejected('temat się zmienił');
  }
  await deleteTopicRows(db, copies, afterStep: afterStep);
  await (db.delete(db.pairs)..where((p) => p.id.equals(linked.id))).go();
  await afterStep?.call('pair');
});

/// The open topics of [personId] from the couple era of pair [pairId] (#R22, the first version's rule): made from the
/// moment of linking, and not a copy of a topic the partner had before it. Newest first.
Future<List<Topic>> coupleEraTopics(
  FriendsheetDatabase db,
  int pairId,
  int personId,
) async {
  final Pair pair = await _pair(db, pairId);
  final int other = _other(pair, personId);
  final DateTime at = pair.linkedAt;
  final Set<String> theirPre = _keysBefore(await _open(db, other), at);
  return (await _open(db, personId))
      .where(
        (t) =>
            !t.createdAt.isBefore(at) &&
            !theirPre.contains(topicKey(t.content)),
      )
      .toList()
    ..sort(newestFirst);
}

/// How many open topics unlinking pair [pairId] removes by itself: the copies made at linking, on both sides (the
/// second sentence of the window #R13).
Future<int> linkCopiesOf(FriendsheetDatabase db, int pairId) async {
  final Pair pair = await _pair(db, pairId);
  return (await _linkCopies(db, pair)).length;
}

/// Unlinks pair [pairId] (osoba.md #R13, #R22) and returns what it took. [personId] is the person whose screen it is
/// (by default the pair's first); [shares] says where each of their couple-era topics goes ([coupleEraTopics]) — one
/// left out stays with both. The copies made at linking go by themselves on both sides; discussed topics, both people
/// and their meetings stay.
Future<PairSnapshot> unlinkPair(
  FriendsheetDatabase db,
  int pairId, {
  int? personId,
  Map<int, TopicShare> shares = const {},
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Pair pair = await _pair(db, pairId);
  final int me = personId ?? pair.personAId;
  final int other = _other(pair, me);
  final List<Topic> theirs = await _open(db, other);
  final Map<int, Topic> gone = {
    for (final Topic t in await _linkCopies(db, pair)) t.id: t,
  };
  for (final Topic t in await coupleEraTopics(db, pairId, me)) {
    final Topic? copy = twinIn(theirs, t);
    switch (shares[t.id] ?? TopicShare.both) {
      case TopicShare.both:
        break;
      case TopicShare.mine:
        if (copy != null) gone[copy.id] = copy;
      case TopicShare.theirs:
        gone[t.id] = t;
      case TopicShare.delete:
        gone[t.id] = t;
        if (copy != null) gone[copy.id] = copy;
    }
  }
  final DeletedTopics deleted = await deleteTopicRows(
    db,
    gone.values.toList()..sort((a, b) => a.id.compareTo(b.id)),
    afterStep: afterStep,
  );
  await (db.delete(db.pairs)..where((p) => p.id.equals(pairId))).go();
  await afterStep?.call('pair');
  return PairSnapshot._(pair, deleted);
});

/// "Cofnij" of [unlinkPair]: the pair with the same id and `linked_at`, and the topics the unlinking took with their ids.
/// Fails — having written nothing — when either person went into another pair meanwhile, or is gone.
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
  await restoreTopicRows(db, snapshot.topics, afterStep: afterStep);
});

/// Whether any of [people] is in a pair, in either column.
Future<bool> _paired(FriendsheetDatabase db, List<int> people) async =>
    await (db.select(db.pairs)
          ..where((p) => p.personAId.isIn(people) | p.personBId.isIn(people))
          ..limit(1))
        .getSingleOrNull() !=
    null;

Future<Pair> _pair(FriendsheetDatabase db, int pairId) async {
  final Pair? pair = await (db.select(
    db.pairs,
  )..where((p) => p.id.equals(pairId))).getSingleOrNull();
  if (pair == null) throw const PairRejected('nie ma pary');
  return pair;
}

int _other(Pair pair, int personId) {
  if (personId == pair.personAId) return pair.personBId;
  if (personId == pair.personBId) return pair.personAId;
  throw const PairRejected('osoba nie jest w tej parze');
}

/// The open topics of [personId], oldest first.
Future<List<Topic>> _open(FriendsheetDatabase db, int personId) async =>
    (await topicsOf(db, personId)).where((t) => t.archivedAt == null).toList()
      ..sort((a, b) => -newestFirst(a, b));

/// The topics of [from] whose text [to] lacks — each text once.
List<Topic> _missing(List<Topic> from, List<Topic> to) {
  final Set<String> have = {for (final t in to) topicKey(t.content)};
  final List<Topic> out = [];
  for (final Topic t in from) {
    if (have.add(topicKey(t.content))) out.add(t);
  }
  return out;
}

Set<String> _keysBefore(List<Topic> topics, DateTime at) => {
  for (final t in topics)
    if (t.createdAt.isBefore(at)) topicKey(t.content),
};

/// The copies made at linking, on both sides: open topics whose text the other one had before the moment of linking
/// and this one had not (the first version's rule).
Future<List<Topic>> _linkCopies(FriendsheetDatabase db, Pair pair) async {
  final List<Topic> a = await _open(db, pair.personAId);
  final List<Topic> b = await _open(db, pair.personBId);
  final Set<String> aPre = _keysBefore(a, pair.linkedAt);
  final Set<String> bPre = _keysBefore(b, pair.linkedAt);
  return [
    for (final t in a)
      if (bPre.contains(topicKey(t.content)) &&
          !aPre.contains(topicKey(t.content)))
        t,
    for (final t in b)
      if (aPre.contains(topicKey(t.content)) &&
          !bPre.contains(topicKey(t.content)))
        t,
  ];
}
