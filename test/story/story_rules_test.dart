import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/story/story_rules.dart';

// ISSUE-019: the rules of the shared story (lib/story/story_rules.dart). Only made-up names.

int _next = 1;

StoryMeeting meeting(
  String day,
  List<int> people, {
  String name = 'Wymyślone spotkanie',
  List<int> activities = const [],
  List<String> notes = const [],
}) => StoryMeeting(
  id: _next++,
  name: name,
  day: day,
  personIds: people,
  activityIds: activities,
  notes: notes,
);

void main() {
  setUp(() => _next = 1);

  group('at least N of M (warunek 2)', () {
    final List<StoryMeeting> meetings = [
      meeting('2026-05-01', [1, 2, 3, 9]),
      meeting('2026-04-01', [1, 2]),
      meeting('2026-03-01', [2, 3]),
      meeting('2026-02-01', [3]),
      meeting('2026-01-01', [9]),
      meeting('2025-01-01', []),
    ];

    test('everyone, at least two, at least one, nobody chosen', () {
      List<String> days(Set<int> people, int n) => [
        for (final StoryMeeting m in storyMeetings(
          meetings,
          people,
          atLeast: n,
        ))
          m.day,
      ];
      expect(days({1, 2, 3}, 3), ['2026-05-01']);
      expect(days({1, 2, 3}, 2), ['2026-05-01', '2026-04-01', '2026-03-01']);
      expect(days({1, 2, 3}, 1), hasLength(4));
      expect(days({9}, 1), ['2026-05-01', '2026-01-01']);
      expect(days({}, 0), isEmpty);
    });

    test('the choices: everyone first, then every N that adds meetings', () {
      expect(attendanceChoices(meetings, {1, 2, 3}), const [
        Attendance(3, 1),
        Attendance(2, 3),
        Attendance(1, 4),
      ]);
      // Never complete: everyone stays with 0. Nothing for "at least 4" and 3 and 2, which would say the same.
      expect(attendanceChoices(meetings, {1, 4, 5, 6, 7}), const [
        Attendance(5, 0),
        Attendance(1, 2),
      ]);
      expect(attendanceChoices(const [], {1, 2}), const [Attendance(2, 0)]);
      expect(attendanceChoices(meetings, {}), isEmpty);
    });

    test('every choice gives as many meetings as it says', () {
      for (final Set<int> people in [
        {1},
        {1, 2},
        {1, 2, 3},
        {2, 3, 9},
        {1, 2, 3, 9},
      ]) {
        for (final Attendance a in attendanceChoices(meetings, people)) {
          expect(
            storyMeetings(meetings, people, atLeast: a.atLeast),
            hasLength(a.meetings),
          );
        }
      }
    });
  });

  group('years (warunek 3)', () {
    test('newest first with their meetings', () {
      expect(
        storyYears([
          meeting('2026-12-31', [1]),
          meeting('2026-01-01', [1]),
          meeting('2024-06-01', [1]),
        ]),
        {2026: 2, 2024: 1},
      );
    });

    test(
      'opens on this year when at least two of the chosen met, else the last such year',
      () {
        final List<StoryMeeting> meetings = [
          meeting('2027-04-17', [1, 2]),
          meeting('2026-02-02', [1]),
          meeting('2024-02-02', [1, 2]),
          meeting('2020-02-02', [1, 2, 3]),
        ];
        int? year(Set<int> people) =>
            storyOpeningYear(meetings, people, thisYear: 2026);
        expect(year({1}), 2026);
        expect(year({1, 2}), 2024);
        expect(year({2, 3}), 2020);
        expect(year({4}), isNull);
        // Only a planned meeting: the nearest year ahead.
        expect(
          storyOpeningYear(
            [
              meeting('2029-01-01', [5]),
              meeting('2027-01-01', [5]),
            ],
            {5},
            thisYear: 2026,
          ),
          2027,
        );
      },
    );
  });

  group('repeating meetings (warunek 4)', () {
    test('the key: case, Polish letters, spaces and the number at the end', () {
      expect(seriesKey('Planszówki'), seriesKey(' planszowki '));
      expect(seriesKey('Planszówki  u Testowej'), 'planszowki u testowej');
      for (final String name in [
        'Planszówki 2',
        'Planszówki #12',
        'Planszówki nr 3',
        'Planszówki - 4.',
        'Planszówki (5)',
      ]) {
        expect(seriesKey(name), 'planszowki', reason: name);
        expect(seriesTitle(name), 'Planszówki', reason: name);
      }
    });

    test('a number elsewhere, a number alone and a short name stay', () {
      expect(seriesKey('18-tka Testowej'), '18-tka testowej');
      expect(
        seriesKey('18-tka Testowej') == seriesKey('30-tka Testowej'),
        isFalse,
      );
      expect(seriesKey('2026'), '2026');
      expect(seriesTitle('2026'), '2026');
      expect(seriesKey('V 2'), 'v 2');
      expect(seriesTitle('V 2'), 'V 2');
      expect(seriesKey(''), '');
    });

    test(
      'folded within a year at the place of the newest; none lost, none twice',
      () {
        final List<StoryMeeting> meetings = [
          meeting('2026-11-03', [1], name: 'Planszówki 3', activities: [7]),
          meeting('2026-10-01', [1], name: 'Kawa', activities: [8]),
          meeting('2026-05-05', [1], name: 'planszówki 2', activities: [9]),
          meeting('2026-01-10', [1], name: 'Planszówki', activities: [7]),
          meeting('2025-11-03', [1], name: 'Planszówki'),
        ];
        final List<StoryEntry> entries = foldStory(meetings);
        expect(
          [for (final StoryEntry e in entries) (e.title, e.meetings.length)],
          [('Planszówki', 3), ('Kawa', 1), ('Planszówki', 1)],
        );
        expect(entries.first.isSeries, isTrue);
        expect(entries.first.newest.day, '2026-11-03');
        expect(entries.first.oldest.day, '2026-01-10');
        expect(entries.first.activityId, 7);
        expect(entries.last.activityId, isNull);
        expect(
          [for (final StoryEntry e in entries) ...e.meetings]
            ..sort((a, b) => a.id.compareTo(b.id)),
          meetings,
        );
      },
    );

    test('the same name every time keeps its number', () {
      final StoryEntry twice = foldStory([
        meeting('2026-02-02', [1], name: 'Festiwal 2026'),
        meeting('2026-02-01', [1], name: 'Festiwal 2026 '),
      ]).single;
      expect(twice.title, 'Festiwal 2026');
    });
  });

  test(
    'the most frequent activities: once per meeting, ties by the given order',
    () {
      final List<StoryMeeting> meetings = [
        meeting('2026-01-01', [1], activities: [5, 5, 6]),
        meeting('2026-01-02', [1], activities: [6, 7]),
        meeting('2026-01-03', [1], activities: [5]),
        meeting('2026-01-04', [1], activities: [8, 9]),
      ];
      expect(frequentIn(meetings, tie: (a, b) => a.compareTo(b), limit: 3), [
        (id: 5, meetings: 2),
        (id: 6, meetings: 2),
        (id: 7, meetings: 1),
      ]);
    },
  );

  group('topics (warunek 5)', () {
    StoryTopic topic(
      int person,
      String text, {
      int day = 1,
      DateTime? archived,
      String? label,
    }) => StoryTopic(
      personId: person,
      content: text,
      createdAt: DateTime(2026, 1, day),
      archivedAt: archived,
      label: label,
    );

    test('the two copies of a pair are one, with both people', () {
      final topics = storyTopics(
        [
          topic(1, 'Wymyślony wyjazd', day: 2),
          topic(2, ' wymyślony WYJAZD ', day: 2, label: 'July 2026'),
          topic(2, 'Tylko drugiej osoby', day: 3),
          topic(3, 'Cudzy temat'),
        ],
        [1, 2],
      );
      expect(
        [
          for (final t in topics.open)
            (t.content, t.personIds.join('+'), t.label),
        ],
        [
          ('Tylko drugiej osoby', '2', null),
          ('Wymyślony wyjazd', '1+2', 'July 2026'),
        ],
      );
      expect(topics.discussed, isEmpty);
    });

    test('discussed only from the year in view, open always', () {
      final List<StoryTopic> all = [
        topic(1, 'Otwarty'),
        topic(1, 'Omówiony teraz', archived: DateTime(2026, 6, 1)),
        topic(1, 'Omówiony dawniej', archived: DateTime(2024, 6, 1)),
      ];
      expect(storyTopics(all, [1], year: 2026).open, hasLength(1));
      expect(
        storyTopics(all, [1], year: 2026).discussed.map((t) => t.content),
        ['Omówiony teraz'],
      );
      expect(storyTopics(all, [1]).discussed.map((t) => t.content), [
        'Omówiony teraz',
        'Omówiony dawniej',
      ]);
    });
  });
}
