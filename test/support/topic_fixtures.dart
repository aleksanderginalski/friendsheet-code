import 'package:drift/drift.dart' show Value;
import 'package:friendsheet/data/database.dart';

// ISSUE-015: topics for the tests — as the import writes them, one person each; a pair's topic is two copies (ADR-004).
// Only made-up texts.

int _legacy = 0;

/// Adds a topic of [person] and returns its id. [legacy] — as the import writes it.
Future<int> addTestTopic(
  FriendsheetDatabase db,
  int person,
  String text, {
  required DateTime created,
  DateTime? archived,
  String? label,
  bool legacy = true,
}) async {
  final int id = await db
      .into(db.topics)
      .insert(
        TopicsCompanion.insert(
          legacyId: legacy
              ? Value('PrzykladowyTematTestowy${++_legacy}')
              : const Value.absent(),
          content: text,
          contextLabel: Value(label),
          createdAt: created,
          archivedAt: Value(archived),
        ),
      );
  await db
      .into(db.topicPersons)
      .insert(TopicPersonsCompanion.insert(topicId: id, personId: person));
  return id;
}
