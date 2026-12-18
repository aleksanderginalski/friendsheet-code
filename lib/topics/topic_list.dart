import 'package:drift/drift.dart';

import '../data/database.dart';
import 'topic_rules.dart';

// Reading topics to talk about (ISSUE-015; vault 05_DESIGN/osoba.md #R17, #R19, nowe-spotkanie.md #13a). No Flutter
// here — the gate script uses it too. A topic belongs to one person; a pair's topic is two copies (ADR-004, topic_rules).

/// Every topic of [personId] — open and discussed — in no particular order.
Future<List<Topic>> topicsOf(FriendsheetDatabase db, int personId) {
  final query = db.select(db.topics).join([
    innerJoin(db.topicPersons, db.topicPersons.topicId.equalsExp(db.topics.id)),
  ])..where(db.topicPersons.personId.equals(personId));
  return query.map((r) => r.readTable(db.topics)).get();
}

/// The person [personId] is in a pair with, or null.
Future<int?> partnerOf(FriendsheetDatabase db, int personId) async {
  final Pair? pair =
      await (db.select(db.pairs)..where(
            (p) => p.personAId.equals(personId) | p.personBId.equals(personId),
          ))
          .getSingleOrNull();
  if (pair == null) return null;
  return pair.personAId == personId ? pair.personBId : pair.personAId;
}

/// The copy of [topic] among [partnerTopics] (ADR-004): the same text — trimmed, case aside — in the same state, open
/// or discussed; of several the oldest. None — null.
Topic? twinIn(List<Topic> partnerTopics, Topic topic) {
  final String key = topicKey(topic.content);
  final bool open = topic.archivedAt == null;
  Topic? best;
  for (final Topic t in partnerTopics) {
    if (t.id == topic.id ||
        (t.archivedAt == null) != open ||
        topicKey(t.content) != key) {
      continue;
    }
    if (best == null || _older(t, best)) best = t;
  }
  return best;
}

bool _older(Topic a, Topic b) =>
    a.createdAt.isBefore(b.createdAt) ||
    (a.createdAt == b.createdAt && a.id < b.id);

/// Newest first, a tie by the higher id — the order of the first version (`createdAt` descending).
int newestFirst(Topic a, Topic b) {
  final int c = b.createdAt.compareTo(a.createdAt);
  return c != 0 ? c : b.id.compareTo(a.id);
}

/// One topic as the screens show it.
class TopicItem {
  const TopicItem({
    required this.id,
    required this.content,
    required this.label,
    required this.createdAt,
    required this.archivedAt,
    required this.shared,
  });

  final int id;
  final String content;

  /// "Kiedy wrócić" as stored ("July 2026"); the screens show it with [whenPolish].
  final String? label;
  final DateTime createdAt;
  final DateTime? archivedAt;

  /// The partner of a pair holds its copy (osoba.md #R17 „wspólny z parą”).
  final bool shared;

  bool get open => archivedAt == null;
}

/// A person's topics for osoba.md #R17 and #R19.
class PersonTopics {
  const PersonTopics({
    required this.open,
    required this.discussed,
    required this.partnerId,
  });

  /// Newest first.
  final List<TopicItem> open;

  /// The latest discussed first.
  final List<TopicItem> discussed;

  /// The person's pair, if any — a topic added here goes to them too.
  final int? partnerId;
}

/// The topics of [personId] (osoba.md #R17, #R19): open newest first, discussed by the moment of discussing, the latest
/// first; each with whether the pair's partner holds its copy. Two queries.
Future<PersonTopics> readPersonTopics(
  FriendsheetDatabase db,
  int personId,
) async {
  final int? partner = await partnerOf(db, personId);
  final List<Topic> mine = await topicsOf(db, personId);
  final List<Topic> theirs = partner == null
      ? const []
      : await topicsOf(db, partner);
  TopicItem item(Topic t) => TopicItem(
    id: t.id,
    content: t.content,
    label: t.contextLabel,
    createdAt: t.createdAt,
    archivedAt: t.archivedAt,
    shared: twinIn(theirs, t) != null,
  );
  final List<Topic> open = mine.where((t) => t.archivedAt == null).toList()
    ..sort(newestFirst);
  final List<Topic> discussed = mine.where((t) => t.archivedAt != null).toList()
    ..sort((a, b) {
      final int c = b.archivedAt!.compareTo(a.archivedAt!);
      return c != 0 ? c : b.id.compareTo(a.id);
    });
  return PersonTopics(
    open: [for (final t in open) item(t)],
    discussed: [for (final t in discussed) item(t)],
    partnerId: partner,
  );
}

/// One tile of the question after a meeting (nowe-spotkanie.md #13a): a topic — for a pair present whole, both its
/// copies at once.
class QuestionTopic {
  const QuestionTopic({
    required this.ids,
    required this.content,
    required this.label,
  });

  /// The topic, and its copy with the partner when the pair's both were there.
  final List<int> ids;
  final String content;
  final String? label;
}

/// The topics under one heading of #13a: one person, or a pair present whole (their shared topics).
class QuestionGroup {
  const QuestionGroup({required this.personIds, required this.topics});

  /// One person, or the pair's two in the meeting's order.
  final List<int> personIds;

  /// Newest first.
  final List<QuestionTopic> topics;
}

/// The question after a meeting of [personIds] (in the meeting's order) held on [day] (`RRRR-MM-DD`): nothing for a
/// meeting after [today] — it has not happened yet (nowe-spotkanie.md N14). Otherwise the open topics of the people:
/// for a pair present whole first their shared topics once, then each person's own; the headings in the order of the
/// people, a pair at the place of its first. A person without open topics has no heading; nobody with any — an empty
/// list, and the panel "Zapisane!" closes as before.
Future<List<QuestionGroup>> readTopicQuestion(
  FriendsheetDatabase db,
  List<int> personIds,
  String day,
  DateTime today,
) async {
  if (day.compareTo(_day(today)) > 0) return const [];
  final List<int> people = personIds.toSet().toList();
  final Map<int, List<Topic>> open = {
    for (final int p in people)
      p: (await topicsOf(db, p)).where((t) => t.archivedAt == null).toList()
        ..sort(newestFirst),
  };
  final Map<int, int> partner = {};
  if (people.isNotEmpty) {
    for (final Pair pair
        in await (db.select(db.pairs)..where(
              (p) => p.personAId.isIn(people) & p.personBId.isIn(people),
            ))
            .get()) {
      partner[pair.personAId] = pair.personBId;
      partner[pair.personBId] = pair.personAId;
    }
  }
  QuestionTopic tile(Topic t, [Topic? copy]) => QuestionTopic(
    ids: [t.id, if (copy != null) copy.id],
    content: t.content,
    label: t.contextLabel,
  );
  final List<QuestionGroup> groups = [];
  final Set<int> sharedIds = {};
  final Set<int> done = {};
  for (final int p in people) {
    final int? q = partner[p];
    if (q != null && !done.contains(q)) {
      final List<QuestionTopic> shared = [];
      for (final Topic t in open[p]!) {
        final Topic? copy = twinIn(open[q]!, t);
        if (copy == null || sharedIds.contains(copy.id)) continue;
        sharedIds
          ..add(t.id)
          ..add(copy.id);
        shared.add(tile(t, copy));
      }
      if (shared.isNotEmpty) {
        groups.add(QuestionGroup(personIds: [p, q], topics: shared));
      }
    }
    done.add(p);
  }
  // Each person's own topics, after the pair's heading.
  final List<QuestionGroup> result = [];
  for (final int p in people) {
    for (final QuestionGroup g in groups) {
      if (g.personIds.first == p) result.add(g);
    }
    final List<QuestionTopic> own = [
      for (final Topic t in open[p]!)
        if (!sharedIds.contains(t.id)) tile(t),
    ];
    if (own.isNotEmpty) {
      result.add(QuestionGroup(personIds: [p], topics: own));
    }
  }
  return result;
}

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
