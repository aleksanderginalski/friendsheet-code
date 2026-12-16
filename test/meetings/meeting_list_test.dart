import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/meetings/meeting_details.dart';
import 'package:friendsheet/meetings/meeting_list.dart';
import 'package:friendsheet/meetings/search.dart';

import '../support/database_helpers.dart';
import '../support/meeting_fixtures.dart';

// ISSUE-010 condition 1 (the list from the newest), 2 (search by name and by person) and 3 (the meeting's details);
// vault 05_DESIGN/lista-spotkan.md → Search rules, spotkanie.md #P5. Only made-up people.

void main() {
  late FriendsheetDatabase db;
  setUp(() async {
    db = memoryDatabase();
    await smallJournal(db);
  });
  tearDown(() => db.close());

  group('condition 1: the list', () {
    test(
      'the newest day first, a planned meeting at the top, on one day the latest entered first',
      () async {
        final MeetingListData data = await readMeetingList(
          db,
          today: fixtureToday,
        );
        expect(
          [for (final m in data.meetings) m.id],
          [M.wyjazd, M.kawa, M.spacer, M.obiad, M.bezOsob, M.planszowki],
        );
      },
    );

    test(
      'each row: its people in the stored order, its notes counted, its month',
      () async {
        final MeetingListData data = await readMeetingList(
          db,
          today: fixtureToday,
        );
        final MeetingSummary p = data.meetings.firstWhere(
          (m) => m.id == M.planszowki,
        );
        expect(p.personIds, [P.testyna, P.przykladek, P.lzyna]);
        expect(p.noteCount, 2);
        expect(p.month, '2009-06');
        final MeetingSummary none = data.meetings.firstWhere(
          (m) => m.id == M.bezOsob,
        );
        expect(none.personIds, isEmpty);
        expect(none.noteCount, 0);
      },
    );

    test(
      'meetings per person, and labels that tell people apart (two Testynas)',
      () async {
        final MeetingListData data = await readMeetingList(
          db,
          today: fixtureToday,
        );
        expect(data.meetingsOf[P.testyna], 3);
        expect(data.meetingsOf[P.zartomir], isNull);
        expect(data.labels[P.testyna], 'Testyna W.');
        expect(data.labels[P.testynaZ], 'Testyna Z.');
        expect(data.labels[P.lzyna], 'Łżyna');
        expect(data.person(P.lzyna)!.fullName, 'Łżyna Zmyślona');
      },
    );
  });

  group('condition 2: search by name and by person', () {
    late MeetingListData data;
    setUp(() async => data = await readMeetingList(db, today: fixtureToday));

    List<int> ids(List<MeetingSummary> found) => [for (final m in found) m.id];

    test('by name: a fragment anywhere, case aside, Polish letters folded', () {
      expect(ids(filterMeetings(data.meetings, 'PLANSZ')), [M.planszowki]);
      expect(ids(filterMeetings(data.meetings, 'lzyn')), [M.spacer]);
      expect(ids(filterMeetings(data.meetings, 'zmyslony szczyt')), [M.wyjazd]);
    });

    test(
      'by name: every word must stand somewhere in the name, in any order',
      () {
        expect(ids(filterMeetings(data.meetings, 'tes plan')), [M.planszowki]);
        expect(filterMeetings(data.meetings, 'plan obiad'), isEmpty);
      },
    );

    test('an empty query keeps the whole list', () {
      expect(filterMeetings(data.meetings, '  ').length, data.meetings.length);
    });

    test('a person filter: only their meetings, newest first', () {
      expect(ids(filterMeetings(data.meetings, '', personId: P.testyna)), [
        M.wyjazd,
        M.kawa,
        M.planszowki,
      ]);
    });

    test(
      'a person and a word together narrow to the meeting from years ago',
      () {
        expect(
          ids(filterMeetings(data.meetings, 'plansz', personId: P.testyna)),
          [M.planszowki],
        );
        expect(
          filterMeetings(data.meetings, 'obiad', personId: P.testyna),
          isEmpty,
        );
      },
    );

    test(
      'people found: only those with meetings, at most 3, by nickname too',
      () {
        final List<PersonMatch> tes = searchPeopleWithMeetings(data, 'tes');
        expect(tes.length, lessThanOrEqualTo(3));
        expect([for (final m in tes) m.person.id], isNot(contains(P.zartomir)));
        expect([for (final m in tes) m.person.id], contains(P.testyna));
        final List<PersonMatch> nick = searchPeopleWithMeetings(
          data,
          'zmyslka',
        );
        expect(nick.single.person.id, P.testyna);
        expect(nick.single.viaNickname, 'Zmyślka');
        expect(searchPeopleWithMeetings(data, 'zartomir'), isEmpty);
      },
    );
  });

  group('condition 3: one meeting', () {
    test(
      'people, activities and notes in the stored order; a parent stored with its child is hidden',
      () async {
        final MeetingDetails d = (await readMeeting(db, M.planszowki))!;
        expect(d.name, 'Planszówki u Testyny');
        expect(d.day, '2009-06-12');
        expect(d.weight, 5);
        expect(
          [for (final p in d.people) p.id],
          [P.testyna, P.przykladek, P.lzyna],
        );
        expect(
          [for (final a in d.activities) a.id],
          [A.planszowki, A.gry, A.kawa, A.jedzenie],
        );
        expect(
          [for (final a in d.shownActivities) a.id],
          [A.planszowki, A.kawa],
        );
        expect(d.shownActivities.first.parentName, 'Gry');
        expect(d.notes, [
          'Wymyślona notatka: wygrała trzy razy.',
          'Druga notatka 🎲 ż',
        ]);
      },
    );

    test(
      'a meeting without people and with an activity that cannot be chosen, alone: shown, not hidden',
      () async {
        final MeetingDetails d = (await readMeeting(db, M.bezOsob))!;
        expect(d.people, isEmpty);
        expect([for (final a in d.shownActivities) a.id], [A.stare]);
        expect(d.shownActivities.single.selectable, isFalse);
      },
    );

    test('a meeting that is not there: null', () async {
      expect(await readMeeting(db, 999), isNull);
    });
  });
}
