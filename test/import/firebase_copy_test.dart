import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/import/firebase_copy.dart';

import '../support/fake_copy.dart';

// ISSUE-004: everything checked before a single row is written. AC-5 (an unknown field is reported, not skipped), the
// completeness of the file (AC-1, AC-4) and the rules SQL does not keep (vault data-model.md → Rules that are not
// tables), measured like the first version.

/// Every text of the fake copy that is data — a message must contain none of them.
final List<String> _dataTexts = [
  'Wymyślona',
  'Testowska',
  'Zmyślony',
  'Testowski',
  'Przykładowa',
  'Zmyślak',
  'Zmyślka',
  'Zmyślona notatka',
  'Przykładowy temat',
  'Testowa grupa',
  'Testowa aktywność',
  'Wymyślone spotkanie',
  'Lipiec 2026',
  fakeUserId,
  meetingId(1),
  personId(1),
];

List<String> _problems(Map<String, Object?> copy) {
  final CopyReading reading = readFirebaseCopy(copy);
  expect(reading.copy, reading.problems.isEmpty ? isNotNull : isNull);
  final List<String> messages = [
    for (final ImportProblem p in reading.problems) p.message,
  ];
  for (final String message in messages) {
    for (final String text in _dataTexts) {
      expect(message, isNot(contains(text)), reason: 'a value in: $message');
    }
  }
  return messages;
}

void main() {
  test('the fake copy reads without a problem, every record of it', () {
    final CopyReading reading = readFirebaseCopy(fakeCopy());
    expect(reading.problems, isEmpty);
    final FirebaseCopy copy = reading.copy!;
    expect(copy.meetings, hasLength(6));
    expect(copy.persons, hasLength(5));
    expect(copy.activities, hasLength(4));
    expect(copy.groups, hasLength(2));
    expect(copy.topics, hasLength(3));
  });

  test(
    'an instant comes from seconds + nanoseconds with its microseconds, never from __timestamp__',
    () {
      final CopyMeeting m = readFirebaseCopy(
        fakeCopy(),
      ).copy!.meetings.singleWhere((m) => m.legacyId == meetingId(1));
      // __timestamp__ in the fake has milliseconds only, like the real copy.
      expect(m.createdAt, DateTime.utc(2026, 1, 15, 20, 1, 2, 3, 4));
      expect(m.createdAt.isUtc, isTrue);
    },
  );

  test(
    'missing, null and an empty list mean the same; lastName absent is null, empty stays empty',
    () {
      final FirebaseCopy copy = readFirebaseCopy(fakeCopy()).copy!;
      CopyMeeting meeting(int n) =>
          copy.meetings.singleWhere((m) => m.legacyId == meetingId(n));
      CopyPerson person(int n) =>
          copy.persons.singleWhere((p) => p.legacyId == personId(n));
      expect(meeting(3).notes, isEmpty); // []
      expect(meeting(4).notes, isEmpty); // null
      expect(meeting(5).notes, isEmpty); // absent
      expect(meeting(2).participantIds, isEmpty);
      expect(person(2).nicknames, isEmpty); // null
      expect(person(3).nicknames, isEmpty); // absent
      expect(person(5).nicknames, isEmpty); // []
      expect(person(3).lastName, isNull);
      expect(person(5).lastName, '');
    },
  );

  group('AC-5: whatever the map does not know stops the import, named by its path', () {
    test('a field in a meeting', () {
      final Map<String, Object?> copy = fakeCopy();
      data(copy, 'meetings', meetingId(1))['location'] = 'Wymyślone miejsce';
      expect(_problems(copy), ['spotkanie: nieznane pole data.location']);
    });

    test('a field in a topic, a person, an activity and a group', () {
      final Map<String, Object?> copy = fakeCopy();
      topicData(copy, 1, 1)['mood'] = 'Zmyślony nastrój';
      data(copy, 'persons', personId(2))['phone'] = '000';
      data(copy, 'activity_categories', activityId(1))['color'] = 1;
      data(copy, 'friend_groups', groupId(1))['description'] = 'x';
      expect(
        _problems(copy),
        unorderedEquals([
          'temat: nieznane pole data.mood',
          'osoba: nieznane pole data.phone',
          'aktywność: nieznane pole data.color',
          'grupa: nieznane pole data.description',
        ]),
      );
    });

    test('a key that may be data itself is masked', () {
      final Map<String, Object?> copy = fakeCopy();
      data(copy, 'meetings', meetingId(1))['Wymyślona Testowska'] = true;
      expect(_problems(copy), ['spotkanie: nieznane pole data.<?>']);
    });

    test(
      'a field of a document, of an instant, of the account and of the file',
      () {
        final Map<String, Object?> copy = fakeCopy();
        document(copy, 'meetings', meetingId(2))['labels'] = <Object?>[];
        (data(copy, 'meetings', meetingId(3))['date']!
                as Map<String, Object?>)['zone'] =
            'x';
        ((copy['user']! as Map<String, Object?>)['data']!
                as Map<String, Object?>)['plan'] =
            'x';
        copy['schemaVersion'] = 2;
        expect(
          _problems(copy),
          unorderedEquals([
            'spotkanie: nieznane pole labels',
            'spotkanie: nieznane pole data.date.zone',
            'konto: nieznane pole data.plan',
            'plik: nieznane pole schemaVersion',
          ]),
        );
      },
    );

    test(
      'a collection of the account, a subcollection, documents outside the account',
      () {
        final Map<String, Object?> copy = fakeCopy();
        collections(copy)['friends_quests'] = <Object?>[];
        (document(copy, 'meetings', meetingId(1))['collections']!
                as Map<String, Object?>)['comments'] =
            <Object?>[];
        (copy['legacyRootDocuments']! as Map<String, Object?>)['x'] =
            <String, Object?>{};
        expect(
          _problems(copy),
          unorderedEquals([
            'konto: nieznana kolekcja friends_quests',
            'spotkanie: nieznana kolekcja comments',
            'plik: dokumenty poza kontem (legacyRootDocuments) — import ich nie zna',
          ]),
        );
      },
    );

    test(
      'the skipped fields are known, not unknown (data-model.md → Map → skipped)',
      () {
        // userId, linkedUserId, isGlobal, copiedFromId, the onboarding date, sharing tokens, createTime/updateTime/exists:
        // all present in the fake copy, and it reads without a problem (first test).
        final Map<String, Object?> copy = fakeCopy();
        expect(data(copy, 'persons', personId(3)), contains('linkedUserId'));
        expect(
          data(copy, 'activity_categories', activityId(3)),
          contains('copiedFromId'),
        );
        expect(_problems(copy), isEmpty);
      },
    );
  });

  group('completeness: the header counts every collection', () {
    test('a document missing from the file', () {
      final Map<String, Object?> copy = fakeCopy();
      documents(copy, 'meetings').removeLast();
      expect(_problems(copy), [
        'plik niepełny: spotkania — według nagłówka 6, w pliku 5',
      ]);
    });

    test('a topic missing from the file', () {
      final Map<String, Object?> copy = fakeCopy();
      ((document(copy, 'persons', personId(3))['collections']!
                  as Map<String, Object?>)['catch_up_topics']!
              as List<Object?>)
          .clear();
      expect(_problems(copy), [
        'plik niepełny: tematy — według nagłówka 3, w pliku 2',
      ]);
    });

    test('an unknown count and a collection without its count', () {
      final Map<String, Object?> copy = fakeCopy();
      final Map<String, Object?> counts =
          copy['counts']! as Map<String, Object?>;
      counts['users/*/friends_quests/*'] = 0;
      counts.remove('users/*/friend_groups/*');
      expect(
        _problems(copy),
        unorderedEquals([
          'plik: nieznana liczba kontrolna users/*/friends_quests/*',
          'plik: brak liczby kontrolnej dla: grupy',
        ]),
      );
    });

    test('no header at all', () {
      final Map<String, Object?> copy = fakeCopy()..remove('counts');
      expect(_problems(copy), ['plik: brak liczb kontrolnych (counts)']);
    });

    test('not a copy at all', () {
      expect(
        readFirebaseCopy(<Object?>[]).problems.single.message,
        startsWith('plik:'),
      );
      expect(
        readFirebaseCopy(<String, Object?>{}).problems.map((p) => p.message),
        contains('plik: brak konta (user)'),
      );
    });
  });

  group('rules the first version kept, checked before the write', () {
    test('weight from 1, 2, 3, 5, 8, 13, 21 only', () {
      final Map<String, Object?> copy = fakeCopy();
      data(copy, 'meetings', meetingId(1))['weight'] = 4;
      data(copy, 'meetings', meetingId(2))['weight'] = 0;
      expect(_problems(copy), ['spotkanie: waga spoza 1, 2, 3, 5, 8, 13, 21']);
      expect(readFirebaseCopy(copy).problems.single.count, 2);
    });

    test(
      'a name of 50 code units is fine, 51 is not; an empty or blank name is not',
      () {
        expect(fiftyCharacterName.length, 50);
        final Map<String, Object?> copy = fakeCopy();
        data(copy, 'meetings', meetingId(5))['name'] = '${fiftyCharacterName}x';
        data(copy, 'meetings', meetingId(2))['name'] = '   ';
        expect(
          _problems(copy),
          unorderedEquals([
            'spotkanie: nazwa dłuższa niż 50 znaków',
            'spotkanie: pusta nazwa',
          ]),
        );
      },
    );

    test('a meeting without participants is no problem (AC-3)', () {
      final Map<String, Object?> copy = fakeCopy();
      data(copy, 'meetings', meetingId(1))['participantIds'] = <Object?>[];
      data(copy, 'meetings', meetingId(4)).remove('participantIds');
      expect(_problems(copy), isEmpty);
    });

    test(
      'references: a participant, an activity and a member that do not exist, or appear twice',
      () {
        final Map<String, Object?> copy = fakeCopy();
        data(copy, 'meetings', meetingId(1))['participantIds'] = [
          personId(1),
          personId(1),
          personId(99),
        ];
        data(copy, 'meetings', meetingId(2))['categoryIds'] = [activityId(99)];
        data(copy, 'friend_groups', groupId(2))['personIds'] = [personId(98)];
        expect(
          _problems(copy),
          unorderedEquals([
            'spotkanie: uczestnik dwa razy na liście',
            'spotkanie: uczestnik spoza pliku',
            'spotkanie: aktywność spoza pliku',
            'grupa: członek spoza pliku',
          ]),
        );
      },
    );

    test(
      'the activity tree has two levels; a parent must exist and not be the child itself',
      () {
        final Map<String, Object?> copy = fakeCopy();
        data(copy, 'activity_categories', activityId(1))['parentCategoryId'] =
            activityId(2);
        data(copy, 'activity_categories', activityId(2))['parentCategoryId'] =
            activityId(2);
        data(copy, 'activity_categories', activityId(4))['parentCategoryId'] =
            activityId(99);
        final List<String> problems = _problems(copy);
        expect(problems, contains('aktywność: trzeci poziom drzewa'));
        expect(problems, contains('aktywność: rodzic wskazuje na nią samą'));
        expect(problems, contains('aktywność: rodzic, którego nie ma'));
      },
    );

    test(
      'pairs: mutual, with the same date, with an existing person, never with oneself',
      () {
        List<String> after(void Function(Map<String, Object?> copy) change) {
          final Map<String, Object?> copy = fakeCopy();
          change(copy);
          return _problems(copy);
        }

        expect(
          after(
            (c) => data(c, 'persons', personId(2))['partnerId'] = personId(3),
          ),
          contains('osoba: para niewzajemna'),
        );
        expect(
          after(
            (c) => data(c, 'persons', personId(2))['partnerLinkedAt'] = instant(
              DateTime.utc(2025),
            ),
          ),
          ['osoba: para z inną datą po obu stronach'],
        );
        expect(
          after(
            (c) => data(c, 'persons', personId(2)).remove('partnerLinkedAt'),
          ),
          contains('osoba: para bez daty albo data bez pary'),
        );
        expect(
          after((c) {
            data(c, 'persons', personId(3))['partnerId'] = personId(97);
            data(c, 'persons', personId(3))['partnerLinkedAt'] = instant(
              DateTime.utc(2025),
            );
          }),
          ['osoba: partner, którego nie ma wśród osób'],
        );
        expect(
          after((c) {
            data(c, 'persons', personId(3))['partnerId'] = personId(3);
            data(c, 'persons', personId(3))['partnerLinkedAt'] = instant(
              DateTime.utc(2025),
            );
          }),
          ['osoba: para z samą sobą'],
        );
      },
    );

    test('a birthday is MM-DD of a real day; 29 February is fine', () {
      for (final String wrong in [
        '02-30',
        '2-3',
        '13-01',
        '00-10',
        '04-31',
        '1990-01-01',
      ]) {
        final Map<String, Object?> copy = fakeCopy();
        data(copy, 'persons', personId(3))['birthDayMonth'] = wrong;
        expect(_problems(copy), [
          'osoba: data urodzin nie w postaci MM-DD albo niemożliwa',
        ], reason: wrong);
      }
      expect(parseBirthDayMonth('02-29'), (2, 29));
      expect(parseBirthDayMonth('12-31'), (12, 31));
    });

    test('an archived topic has its date, and a date means archived', () {
      final Map<String, Object?> copy = fakeCopy();
      topicData(copy, 1, 1).remove('archivedAt');
      topicData(copy, 3, 2)['archivedAt'] = instant(DateTime.utc(2025));
      final List<String> problems = _problems(copy);
      expect(problems, ['temat: archiwum bez daty albo data bez archiwum']);
      expect(readFirebaseCopy(copy).problems.single.count, 2);
    });

    test('an instant finer than a microsecond would lose a part: refused', () {
      final Map<String, Object?> copy = fakeCopy();
      (data(copy, 'meetings', meetingId(1))['createdAt']!
              as Map<String, Object?>)['nanoseconds'] =
          123456789;
      expect(_problems(copy), [
        'spotkanie: chwila data.createdAt dokładniejsza niż mikrosekunda',
      ]);
    });

    test('a meeting before 1996: the Polish day rule is unknown, refused', () {
      final Map<String, Object?> copy = fakeCopy();
      data(copy, 'meetings', meetingId(3))['date'] = instant(
        DateTime.utc(1995, 6, 1),
      );
      expect(_problems(copy), [
        'spotkanie: data sprzed 1996 — nieznana reguła czasu letniego',
      ]);
    });

    test(
      'a missing required field, a wrong type, a duplicated id, an unexpected path',
      () {
        final Map<String, Object?> copy = fakeCopy();
        data(copy, 'meetings', meetingId(1)).remove('name');
        data(copy, 'meetings', meetingId(2))['weight'] = '3';
        document(copy, 'meetings', meetingId(4))['path'] =
            'users/$fakeUserId/meetings/${meetingId(3)}';
        document(copy, 'friend_groups', groupId(2))['path'] =
            'users/TestowyUzytkownik999/friend_groups/${groupId(2)}';
        expect(
          _problems(copy),
          unorderedEquals([
            'spotkanie: brak pola data.name',
            'spotkanie: pole data.weight ma zły typ (liczba)',
            'spotkanie: ten sam identyfikator dwa razy',
            'grupa: nieoczekiwana ścieżka dokumentu',
          ]),
        );
      },
    );

    test('a topic whose path names another person than the one it is under', () {
      final Map<String, Object?> copy = fakeCopy();
      final Map<String, Object?> topic =
          ((document(copy, 'persons', personId(3))['collections']!
                          as Map<String, Object?>)['catch_up_topics']!
                      as List<Object?>)
                  .single!
              as Map<String, Object?>;
      topic['path'] =
          'users/$fakeUserId/persons/${personId(4)}/catch_up_topics/${topicId(2)}';
      expect(_problems(copy), ['temat: nieoczekiwana ścieżka dokumentu']);
    });

    test(
      'problems are counted, not repeated, and every one is reported — not just the first',
      () {
        final Map<String, Object?> copy = fakeCopy();
        for (final int n in [1, 2, 3]) {
          data(copy, 'meetings', meetingId(n))['weight'] = 7;
        }
        data(copy, 'meetings', meetingId(4))['venue'] = 'x';
        final CopyReading reading = readFirebaseCopy(copy);
        expect(reading.problems.map((p) => p.toString()), [
          'spotkanie: nieznane pole data.venue',
          'spotkanie: waga spoza 1, 2, 3, 5, 8, 13, 21 (3×)',
        ]);
      },
    );
  });
}
