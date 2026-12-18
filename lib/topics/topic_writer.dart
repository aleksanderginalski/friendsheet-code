import 'package:drift/drift.dart';

import '../data/database.dart';
import '../persons/person_writer.dart' show AfterStep;
import 'topic_list.dart';
import 'topic_rules.dart';

// Writing topics to talk about (ISSUE-015; vault 05_DESIGN/osoba.md #R17–#R19a, nowe-spotkanie.md #13a; ADR-004): a topic
// added, corrected, discussed (the person's screen and the question after a meeting take the same path), opened again
// and deleted. Each change is one transaction; a meeting's `updated_at` never changes (the first version's topics did not
// touch meetings).
//
// A pair's topic is two copies (ADR-004): while two people are a pair, every change of a topic of one of them is made to
// its copy with the other — the partner's topic with the same text, trimmed and case aside, in the same state
// ([twinIn]) — in the same transaction. Without a pair or without a copy, only the topic itself. Unlike the first
// version, a correction goes to the copy too, so the copies no longer drift apart.
//
// "Cofnij" — the pattern of notes.dart and group_writer.dart (Grobing's ADR-022): a change returns what it took and
// "Cofnij" puts it back; afterwards the data fingerprint is the one from before.

/// Nothing was written: the input breaks a rule, or the topic or person is gone. [reason] never carries a topic's text.
class TopicRejected implements Exception {
  const TopicRejected(this.reason);

  final String reason;

  @override
  String toString() => 'TopicRejected: $reason';
}

/// What [archiveTopics] discussed: the topics, with their copies, and the moment written.
class ArchivedTopics {
  const ArchivedTopics._(this.ids, this.at);

  final List<int> ids;
  final DateTime at;

  /// How many topics the author ticked — the copies of a pair are one topic for them.
  int get count => ids.length;
}

/// What [reopenTopic] opened again: the rows with their moments of discussing.
class ReopenedTopics {
  const ReopenedTopics._(this.rows);

  final List<Topic> rows;
}

/// What [deleteTopic] took: the topic and its copy, with whom they were for.
class DeletedTopics {
  const DeletedTopics._(this.topics, this.links);

  final List<Topic> topics;
  final List<TopicPerson> links;
}

/// Adds a topic of [personId] ("Nowy temat", osoba.md #R18) and returns its id. The text trimmed; empty —
/// [TopicRejected]; no length limit (the first version had none). [label] is "kiedy wrócić" in the stored format
/// ([whenLabel]) or none. `created_at` is now, no `legacy_id`, one person. A person in a pair: the partner gets a copy with
/// the same moment (the first version's rule).
Future<int> addTopic(
  FriendsheetDatabase db,
  int personId,
  String text, {
  String? label,
  DateTime? now,
  AfterStep? afterStep,
}) async {
  final String content = text.trim();
  if (content.isEmpty) throw const TopicRejected('pusty temat');
  final DateTime at = (now ?? DateTime.now()).toUtc();
  return db.transaction(() async {
    await _person(db, personId);
    final int id = await _insert(db, personId, content, label, at);
    await afterStep?.call('topic');
    final int? partner = await partnerOf(db, personId);
    if (partner != null) {
      await _insert(db, partner, content, label, at);
      await afterStep?.call('copy');
    }
    return id;
  });
}

/// Writes [text] and [label] to topic [topicId] ("Popraw temat", osoba.md #R18) and returns whether anything was written.
/// A text equal to the stored one to the letter is no change (an imported text keeps its spaces while the field is
/// untouched); a changed one is trimmed, and empty — [TopicRejected]. The copy with the partner — found by the old text —
/// gets the same. `created_at`, `legacy_id`, the people and the moment of discussing stay.
Future<bool> updateTopic(
  FriendsheetDatabase db,
  int topicId,
  String text, {
  required String? label,
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Topic stored = await _topic(db, topicId);
  String? content;
  if (text != stored.content) {
    content = text.trim();
    if (content.isEmpty) throw const TopicRejected('pusty temat');
    if (content == stored.content) content = null;
  }
  final bool newLabel = label != stored.contextLabel;
  if (content == null && !newLabel) return false;
  final TopicsCompanion change = TopicsCompanion(
    content: content == null ? const Value.absent() : Value(content),
    contextLabel: newLabel ? Value(label) : const Value.absent(),
  );
  final Topic? copy = await _copyOf(db, stored);
  for (final Topic t in [stored, ?copy]) {
    await (db.update(db.topics)..where((r) => r.id.equals(t.id))).write(change);
    await afterStep?.call('topic');
  }
  return true;
});

/// Marks [topicIds] discussed — from the person's screen (#R18) and from the question after a meeting (#13a) — with
/// their copies with the partners: `archived_at` is now. Topics already discussed or gone are passed over. One
/// transaction.
Future<ArchivedTopics> archiveTopics(
  FriendsheetDatabase db,
  List<int> topicIds, {
  DateTime? now,
  AfterStep? afterStep,
}) async {
  final DateTime at = (now ?? DateTime.now()).toUtc();
  return db.transaction(() async {
    final Set<int> ids = {};
    for (final int id in topicIds) {
      final Topic? t = await _maybeTopic(db, id);
      if (t == null || t.archivedAt != null || ids.contains(t.id)) continue;
      ids.add(t.id);
      final Topic? copy = await _copyOf(db, t);
      if (copy != null) ids.add(copy.id);
    }
    if (ids.isNotEmpty) {
      await (db.update(db.topics)..where((r) => r.id.isIn(ids))).write(
        TopicsCompanion(archivedAt: Value(at)),
      );
      await afterStep?.call('topics');
    }
    return ArchivedTopics._(ids.toList()..sort(), at);
  });
}

/// "Cofnij" of [archiveTopics]: the topics are open again — those still discussed at the very moment written; one
/// discussed again meanwhile keeps its later moment.
Future<void> undoArchive(
  FriendsheetDatabase db,
  ArchivedTopics archived, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  if (archived.ids.isEmpty) return;
  await (db.update(db.topics)..where(
        (r) => r.id.isIn(archived.ids) & r.archivedAt.equals(archived.at),
      ))
      .write(const TopicsCompanion(archivedAt: Value(null)));
  await afterStep?.call('topics');
});

/// Opens discussed topic [topicId] again ("Przywróć do otwartych", osoba.md #R19a), with its discussed copy with the
/// partner. [TopicRejected] — having written nothing — when it is open already or gone.
Future<ReopenedTopics> reopenTopic(
  FriendsheetDatabase db,
  int topicId, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Topic t = await _topic(db, topicId);
  if (t.archivedAt == null) throw const TopicRejected('temat jest otwarty');
  final Topic? copy = await _copyOf(db, t);
  final List<Topic> rows = [t, ?copy];
  await (db.update(db.topics)
        ..where((r) => r.id.isIn([for (final r in rows) r.id])))
      .write(const TopicsCompanion(archivedAt: Value(null)));
  await afterStep?.call('topics');
  return ReopenedTopics._(rows);
});

/// "Cofnij" of [reopenTopic]: the topics discussed again with their moments — those still open.
Future<void> undoReopen(
  FriendsheetDatabase db,
  ReopenedTopics reopened, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  for (final Topic t in reopened.rows) {
    await (db.update(db.topics)
          ..where((r) => r.id.equals(t.id) & r.archivedAt.isNull()))
        .write(TopicsCompanion(archivedAt: Value(t.archivedAt)));
  }
  await afterStep?.call('topics');
});

/// Deletes topic [topicId] — open or discussed — with its copy with the partner (osoba.md #R13) and returns what it
/// took: whom they were for first, then the topics (the foreign keys have no cascade). [TopicRejected] — having written
/// nothing — when it is gone.
Future<DeletedTopics> deleteTopic(
  FriendsheetDatabase db,
  int topicId, {
  AfterStep? afterStep,
}) => db.transaction(() async {
  final Topic t = await _topic(db, topicId);
  final Topic? copy = await _copyOf(db, t);
  return _delete(db, [t, ?copy], afterStep: afterStep);
});

/// Deletes [topics] — whom they were for first — and returns what it took. Inside a transaction of the caller (the
/// unlinking of a pair too, pair_writer.dart).
Future<DeletedTopics> deleteTopicRows(
  FriendsheetDatabase db,
  List<Topic> topics, {
  AfterStep? afterStep,
}) => _delete(db, topics, afterStep: afterStep);

Future<DeletedTopics> _delete(
  FriendsheetDatabase db,
  List<Topic> topics, {
  AfterStep? afterStep,
}) async {
  final List<int> ids = [for (final t in topics) t.id];
  if (ids.isEmpty) return const DeletedTopics._([], []);
  final List<TopicPerson> links = await (db.select(
    db.topicPersons,
  )..where((l) => l.topicId.isIn(ids))).get();
  await (db.delete(db.topicPersons)..where((l) => l.topicId.isIn(ids))).go();
  await afterStep?.call('links');
  await (db.delete(db.topics)..where((r) => r.id.isIn(ids))).go();
  await afterStep?.call('topics');
  return DeletedTopics._(topics, links);
}

/// "Cofnij" of [deleteTopic]: the topics come back with their ids, `legacy_id`, moments and people. Fails — having
/// written nothing — when an id was taken meanwhile or a person is gone.
Future<void> restoreTopics(
  FriendsheetDatabase db,
  DeletedTopics deleted, {
  AfterStep? afterStep,
}) => db.transaction(() => restoreTopicRows(db, deleted, afterStep: afterStep));

/// [restoreTopics] inside a transaction of the caller (pair_writer.dart).
Future<void> restoreTopicRows(
  FriendsheetDatabase db,
  DeletedTopics deleted, {
  AfterStep? afterStep,
}) async {
  for (final Topic t in deleted.topics) {
    await db.into(db.topics).insert(t, mode: InsertMode.insertOrAbort);
  }
  await afterStep?.call('topics');
  for (final TopicPerson l in deleted.links) {
    await db.into(db.topicPersons).insert(l, mode: InsertMode.insertOrAbort);
  }
  await afterStep?.call('links');
}

/// A new topic of [personId]; its id.
Future<int> _insert(
  FriendsheetDatabase db,
  int personId,
  String content,
  String? label,
  DateTime at,
) async {
  final int id = await db
      .into(db.topics)
      .insert(
        TopicsCompanion.insert(
          content: content,
          contextLabel: Value(label),
          createdAt: at,
        ),
      );
  await db
      .into(db.topicPersons)
      .insert(TopicPersonsCompanion.insert(topicId: id, personId: personId));
  return id;
}

/// [insertTopicCopy] for pair_writer.dart: a copy of [source] for [personId] made at [at].
Future<int> insertTopicCopy(
  FriendsheetDatabase db,
  Topic source,
  int personId,
  DateTime at,
) => _insert(db, personId, source.content, source.contextLabel, at);

/// The copy of [topic] with the partner of its person (ADR-004), or null.
Future<Topic?> _copyOf(FriendsheetDatabase db, Topic topic) async {
  final TopicPerson? link =
      await (db.select(db.topicPersons)
            ..where((l) => l.topicId.equals(topic.id))
            ..limit(1))
          .getSingleOrNull();
  if (link == null) return null;
  final int? partner = await partnerOf(db, link.personId);
  if (partner == null) return null;
  return twinIn(await topicsOf(db, partner), topic);
}

Future<Topic> _topic(FriendsheetDatabase db, int id) async {
  final Topic? t = await _maybeTopic(db, id);
  if (t == null) throw const TopicRejected('nie ma tematu');
  return t;
}

Future<Topic?> _maybeTopic(FriendsheetDatabase db, int id) =>
    (db.select(db.topics)..where((r) => r.id.equals(id))).getSingleOrNull();

Future<void> _person(FriendsheetDatabase db, int id) async {
  if (await (db.select(
        db.persons,
      )..where((p) => p.id.equals(id))).getSingleOrNull() ==
      null) {
    throw const TopicRejected('nie ma osoby');
  }
}
