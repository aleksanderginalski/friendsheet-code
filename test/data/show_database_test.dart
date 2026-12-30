import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/data/show_database.dart';
import 'package:friendsheet/meetings/meeting_details.dart';
import 'package:friendsheet/meetings/meeting_list.dart';
import 'package:friendsheet/persons/person_details.dart';
import 'package:friendsheet/story/story_data.dart';

import '../support/story_fixtures.dart';

// ISSUE-020: the journal of the showing mode — the private tables empty, everything else as it is, no writing, the
// file untouched. Only made-up people.

/// The tables whose rows others may see. **Every table of the schema stands here or in [privateTables]**: a new one
/// stops this test until somebody decides.
const Set<String> shownTables = {
  'activities',
  // The pictures of the friends (ISSUE-033), drawn by the author; the words about them are the private ones.
  'avatars',
  'friend_groups',
  'group_members',
  'media',
  'meeting_activities',
  'meeting_media',
  'meeting_persons',
  // Their weight is left out on the screen (meeting_screen.dart) — "show_mode_test.dart".
  'meetings',
  'pairs',
  'person_media',
  'persons',
};

void main() {
  late Directory dir;
  late File file;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('friendsheet_show_db_');
    file = File('${dir.path}/friendsheet.db');
    final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase(file));
    await storyJournal(db);
    await db.close();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> rows(FriendsheetDatabase db, String table) async =>
      (await db.customSelect('SELECT count(*) AS n FROM $table').getSingle())
          .read<int>('n');

  test('every table is either private or shown', () async {
    final FriendsheetDatabase db = FriendsheetDatabase(NativeDatabase(file));
    addTearDown(db.close);
    expect({
      for (final t in db.allTables) t.actualTableName,
    }, shownTables.union(privateTables.toSet()));
    expect(shownTables.intersection(privateTables.toSet()), isEmpty);
  });

  test('the private tables are empty, the others whole; the file stays byte '
      'for byte', () async {
    final List<int> before = file.readAsBytesSync();
    final FriendsheetDatabase whole = FriendsheetDatabase(NativeDatabase(file));
    final FriendsheetDatabase shown = openShowDatabase(file);
    for (final String table in privateTables) {
      expect(await rows(whole, table), greaterThan(0), reason: table);
      expect(await rows(shown, table), 0, reason: table);
    }
    for (final String table in shownTables) {
      expect(await rows(shown, table), await rows(whole, table), reason: table);
    }
    await shown.close();
    await whole.close();
    expect(file.readAsBytesSync(), before);
  });

  test('the readers of the screens get no note, nickname or topic', () async {
    final FriendsheetDatabase shown = openShowDatabase(file);
    addTearDown(shown.close);
    final MeetingListData list = await readMeetingList(
      shown,
      today: '2026-12-16',
    );
    expect(list.meetings, hasLength(11));
    expect(list.meetings.map((m) => m.noteCount).toSet(), {0});
    final MeetingDetails? meeting = await readMeeting(shown, SM.wyjazd);
    expect(meeting!.notes, isEmpty);
    expect(meeting.people, hasLength(3));
    final PersonDetails? person = await readPerson(
      shown,
      S.testyna,
      today: '2026-12-16',
    );
    expect(person!.nicknames, isEmpty);
    expect(person.meetingCount, greaterThan(0));
    final StoryData story = await readStory(shown, today: '2026-12-16');
    expect(story.topics, isEmpty);
    expect(story.meetings.expand((m) => m.notes), isEmpty);
    expect(story.people.values.expand((p) => p.nicknames), isEmpty);
  });

  test('writing is refused — in a shown table, in a private one and past the '
      'cover', () async {
    final FriendsheetDatabase shown = openShowDatabase(file);
    addTearDown(shown.close);
    await shown.customSelect('SELECT 1').getSingle();
    for (final String sql in [
      'DELETE FROM meetings',
      "UPDATE persons SET first_name = 'Inna'",
      "INSERT INTO notes VALUES (1, 1, 0, 'x')",
      'DELETE FROM main.notes',
      'DROP TABLE temp.notes',
    ]) {
      await expectLater(
        shown.customStatement(sql),
        throwsA(anything),
        reason: sql,
      );
    }
    final FriendsheetDatabase whole = FriendsheetDatabase(NativeDatabase(file));
    addTearDown(whole.close);
    expect(await rows(whole, 'meetings'), 11);
    expect(await rows(whole, 'notes'), 10);
  });
}
