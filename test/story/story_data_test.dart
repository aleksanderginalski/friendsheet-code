import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/photos/photo_list.dart';
import 'package:friendsheet/story/story_data.dart';
import 'package:friendsheet/story/story_rules.dart';

import '../support/database_helpers.dart';
import '../support/story_fixtures.dart';

// ISSUE-019: the one read behind the shared story (lib/story/story_data.dart) on the made-up journal of
// test/support/story_fixtures.dart.
void main() {
  late FriendsheetDatabase db;
  late StoryData data;
  setUp(() async {
    db = memoryDatabase();
    await storyJournal(db);
    data = await readStory(db, today: '2026-12-16');
  });
  tearDown(() => db.close());

  test('meetings from the newest day; on one day the latest entered first', () {
    expect(
      [for (final StoryMeeting m in data.meetings) m.id],
      [
        SM.kulig,
        SM.gry4,
        SM.kawa,
        SM.wieczor,
        SM.wyjazd,
        SM.gry3,
        SM.gry2,
        SM.spacer,
        SM.gry1,
        SM.nikt,
        SM.kawaDawno,
      ],
    );
  });

  test(
    'a meeting has its people and notes in the stored order; a parent stored with its child is not shown',
    () {
      final StoryMeeting m = data.meetings.firstWhere((m) => m.id == SM.gry2);
      expect(m.personIds, [S.testyna, S.zmyslimir, S.figlina]);
      expect(m.notes, ['Zmyślona notatka a', 'Zmyślona notatka b']);
      expect(m.activityIds, [2]);
      final StoryMeeting alone = data.meetings.firstWhere(
        (m) => m.id == SM.kulig,
      );
      expect(alone.activityIds, isEmpty);
      expect(alone.notes, isEmpty);
    },
  );

  test(
    'the photos of a folded entry: of all its meetings, each with its own',
    () {
      final List<StoryEntry> entries = foldStory([
        for (final StoryMeeting m in data.meetings)
          if (m.year == 2026) m,
      ]);
      final StoryEntry games = entries.firstWhere((e) => e.isSeries);
      expect(games.meetings.map((m) => m.id), [SM.gry4, SM.gry3, SM.gry2]);
      expect(games.title, 'Planszówki u Testyny');
      final List<MeetingPhotoItem> photos = data.photosOf(games);
      expect(photos.single.meetingId, SM.gry2);
      expect(photos.single.day, '2026-01-10');
      expect(
        data
            .photosOf(entries.firstWhere((e) => e.newest.id == SM.wyjazd))
            .map((p) => p.mediaId),
        [1, 2, 3, 4, 5, 6],
      );
    },
  );

  test('the group is recognised by exactly its people, in any order', () {
    expect(data.groupOf({3, 1, 2})?.id, storyGroup);
    expect(data.groupOf({1, 2}), isNull);
    expect(data.groupOf({1, 2, 3, 4}), isNull);
    expect(data.groupOf({}), isNull);
  });

  test('every topic with its person, also the two copies of a pair\'s', () {
    expect(data.topics, hasLength(5));
    final ({List<SharedTopic> discussed, List<SharedTopic> open}) pair =
        storyTopics(data.topics, [S.testyna, S.zmyslimir], year: 2026);
    expect(pair.open.single.personIds, [S.testyna, S.zmyslimir]);
    expect(pair.open.single.label, 'July 2027');
    expect(pair.discussed.single.content, 'Omówiony w tym roku');
  });

  test('reading changes nothing (warunek 7)', () async {
    final String before = await fingerprintOf(db);
    await readStory(db, today: '2026-12-16');
    expect(await fingerprintOf(db), before);
  });
}
