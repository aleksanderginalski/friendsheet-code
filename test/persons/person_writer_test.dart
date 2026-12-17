import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/meetings/search.dart';
import 'package:friendsheet/meetings/suggestions.dart';
import 'package:friendsheet/persons/person_details.dart';
import 'package:friendsheet/persons/person_writer.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';
import '../support/meeting_fixtures.dart';
import '../support/person_fixtures.dart';

// ISSUE-012 (vault backlog/issues/ISSUE-012-persons.md, *Implementation plan* → AC → evidence): the write path of a
// person — conditions 3 (added), 4 (name corrected), 5 (nicknames), 6 (birthday), 7 (a nickname tells twins apart),
// 8 (D1 = b: only a person written down nowhere is deleted) and 9 (the import refuses after every kind of change).
// Each change one transaction: an interruption leaves the fingerprint of before; each "Cofnij" gives it back.

/// Every table whole, but `persons` without [person]'s row and `nicknames` without their rows: what a change of one
/// person must not touch.
Future<String> othersOf(FriendsheetDatabase db, int person) async {
  final List<String> parts = [];
  for (final r in await rows(
    db,
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
  )) {
    final String t = r['name']! as String;
    final String sql = switch (t) {
      'persons' => 'SELECT * FROM persons WHERE id != $person ORDER BY id',
      'nicknames' =>
        'SELECT * FROM nicknames WHERE person_id != $person ORDER BY person_id, position',
      _ => 'SELECT * FROM $t',
    };
    parts.add('$t: ${await rows(db, sql)}');
  }
  return parts.join('\n');
}

Future<List<(int, String)>> nicknamesOf(
  FriendsheetDatabase db,
  int id,
) async => [
  for (final r in await rows(
    db,
    'SELECT position, content FROM nicknames WHERE person_id = ? ORDER BY position',
    [id],
  ))
    (r['position']! as int, r['content']! as String),
];

Future<Map<String, Object?>> personRow(FriendsheetDatabase db, int id) async =>
    (await rows(db, 'SELECT * FROM persons WHERE id = ?', [id])).single;

Future<void> Function(String) failAfter(String step) => (s) async {
  if (s == step) throw StateError('przerwane po $step');
};

void main() {
  late FriendsheetDatabase db;
  final DateTime now = DateTime.utc(2026, 12, 17, 12, 0, 0, 0, 7);
  setUp(() async {
    db = memoryDatabase();
    await personsJournal(db);
  });
  tearDown(() => db.close());

  group('condition 3: a person added on the list', () {
    test(
      'trimmed, an empty last name is none, now, no legacy_id; only new rows',
      () async {
        final String before = await othersOf(db, -1);
        final int id = await addPerson(
          db,
          firstName: '  Wymyślon ',
          lastName: '   ',
          now: now,
        );
        final Map<String, Object?> row = await personRow(db, id);
        expect(row['first_name'], 'Wymyślon');
        expect(row['last_name'], isNull);
        expect(row['legacy_id'], isNull);
        expect(row['birth_month'], isNull);
        expect(
          (await (db.select(
            db.persons,
          )..where((p) => p.id.equals(id))).getSingle()).createdAt,
          now,
        );
        expect(await nicknamesOf(db, id), isEmpty);
        expect(await othersOf(db, id), before);
      },
    );

    test('an empty first name: refused, nothing written', () async {
      final String before = await fingerprintOf(db);
      for (final String first in ['', '  ']) {
        await expectLater(
          addPerson(db, firstName: first, lastName: 'Zmyślony'),
          throwsA(isA<PersonRejected>()),
        );
      }
      expect(await fingerprintOf(db), before);
    });

    test(
      'a twin (case and Polish letters aside) needs a nickname — the rule of "Nowe spotkanie"',
      () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          addPerson(db, firstName: 'testyna', lastName: 'WYMYSLINSKA'),
          throwsA(isA<PersonRejected>()),
        );
        await expectLater(
          addPerson(
            db,
            firstName: 'Testyna',
            lastName: 'Wymyślińska',
            nickname: ' ',
          ),
          throwsA(isA<PersonRejected>()),
        );
        expect(await fingerprintOf(db), before);
        final int id = await addPerson(
          db,
          firstName: 'Testyna',
          lastName: 'Wymyślińska',
          nickname: ' Zmyślanka ',
          now: now,
        );
        expect(await nicknamesOf(db, id), [(0, 'Zmyślanka')]);
      },
    );

    test(
      'interrupted after the person, before the nickname: nothing stays',
      () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          addPerson(
            db,
            firstName: 'Testyna',
            lastName: 'Wymyślińska',
            nickname: 'Zmyślanka',
            afterStep: failAfter('person'),
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
      },
    );
  });

  group('condition 4: the first and last name corrected', () {
    test('as stored: nothing written', () async {
      final String before = await fingerprintOf(db);
      expect(
        await renamePerson(
          db,
          P.testyna,
          firstName: 'Testyna',
          lastName: 'Wymyślińska',
        ),
        isFalse,
      );
      expect(
        await renamePerson(
          db,
          P.zartomir,
          firstName: 'Żartomir',
          lastName: 'Testowy',
        ),
        isFalse,
      );
      expect(await fingerprintOf(db), before);
    });

    test(
      'only the names change; legacy_id, created_at, birthday, nicknames and links stay',
      () async {
        final String others = await othersOf(db, P.testyna);
        final List<(int, String)> nicks = await nicknamesOf(db, P.testyna);
        final Map<String, Object?> before = await personRow(db, P.testyna);
        expect(
          await renamePerson(
            db,
            P.testyna,
            firstName: ' Testynka ',
            lastName: '',
          ),
          isTrue,
        );
        final Map<String, Object?> after = await personRow(db, P.testyna);
        expect(after['first_name'], 'Testynka');
        expect(after['last_name'], isNull);
        for (final String k in [
          'id',
          'legacy_id',
          'created_at',
          'birth_month',
          'birth_day',
        ]) {
          expect(after[k], before[k], reason: k);
        }
        expect(await nicknamesOf(db, P.testyna), nicks);
        expect(await othersOf(db, P.testyna), others);
      },
    );

    test(
      'a field left as stored stays to the letter — the spaces the first version kept too',
      () async {
        await (db.update(db.persons)..where((p) => p.id.equals(P.zartomir)))
            .write(const PersonsCompanion(lastName: Value(' Testowy ')));
        expect(
          await renamePerson(
            db,
            P.zartomir,
            firstName: 'Żartomirek',
            lastName: ' Testowy ',
          ),
          isTrue,
        );
        final Map<String, Object?> row = await personRow(db, P.zartomir);
        expect(row['first_name'], 'Żartomirek');
        expect(row['last_name'], ' Testowy ');
      },
    );

    test('an empty first name: refused, nothing written', () async {
      final String before = await fingerprintOf(db);
      await expectLater(
        renamePerson(db, P.testyna, firstName: ' ', lastName: 'X'),
        throwsA(isA<PersonRejected>()),
      );
      expect(await fingerprintOf(db), before);
    });

    test(
      'R-c: a new twin without a nickname is refused; with one, it is written in the same transaction',
      () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          renamePerson(
            db,
            P.zartomir,
            firstName: 'Testyna',
            lastName: 'Wymyslinska',
          ),
          throwsA(isA<PersonRejected>()),
        );
        expect(await fingerprintOf(db), before);
        await expectLater(
          renamePerson(
            db,
            P.zartomir,
            firstName: 'Testyna',
            lastName: 'Wymyslinska',
            nickname: 'Zmyślak',
            afterStep: failAfter('person'),
          ),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before);
        expect(
          await renamePerson(
            db,
            P.zartomir,
            firstName: 'Testyna',
            lastName: 'Wymyslinska',
            nickname: ' Zmyślak ',
          ),
          isTrue,
        );
        expect(await nicknamesOf(db, P.zartomir), [(0, 'Zmyślak')]);
      },
    );

    test(
      'a twin from before does not block; a person with a nickname needs none',
      () async {
        // twinA keeps its name key (only letters' case and diacritics change).
        expect(
          await renamePerson(
            db,
            Q.twinA,
            firstName: 'testowina',
            lastName: 'Wymyslinska',
          ),
          isTrue,
        );
        expect(await nicknamesOf(db, Q.twinA), isEmpty);
        // Przykładek has no nickname; Testyna W. has one — she may take Przykładek's name.
        expect(
          await renamePerson(
            db,
            P.testyna,
            firstName: 'Przykładek',
            lastName: 'Zmyślony',
          ),
          isTrue,
        );
        expect(await nicknamesOf(db, P.testyna), [
          (0, 'Zmyślka'),
          (1, 'Testowa'),
        ]);
      },
    );
  });

  group('condition 5: nicknames', () {
    test(
      'added at the end, trimmed; only the person\'s nicknames change',
      () async {
        final String others = await othersOf(db, P.testyna);
        await addNickname(db, P.testyna, '  Testowiec  ');
        expect(await nicknamesOf(db, P.testyna), [
          (0, 'Zmyślka'),
          (1, 'Testowa'),
          (2, 'Testowiec'),
        ]);
        expect(await othersOf(db, P.testyna), others);
        await addNickname(db, P.przykladek, 'Pierwsza');
        expect(await nicknamesOf(db, P.przykladek), [(0, 'Pierwsza')]);
      },
    );

    test(
      'empty, repeated (case and Polish letters aside), or a person gone: refused, nothing written',
      () async {
        final String before = await fingerprintOf(db);
        for (final String text in ['', '  ', 'zmyslka', ' ZMYŚLKA ']) {
          await expectLater(
            addNickname(db, P.testyna, text),
            throwsA(isA<PersonRejected>()),
            reason: text,
          );
        }
        await expectLater(
          addNickname(db, 99, 'Zmyślak'),
          throwsA(isA<PersonRejected>()),
        );
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'a correction changes one text, the place stays; unchanged writes nothing',
      () async {
        final String before = await fingerprintOf(db);
        expect(await updateNickname(db, P.testyna, 1, 'Testowa'), isFalse);
        expect(await updateNickname(db, P.testyna, 1, ' Testowa '), isFalse);
        expect(await fingerprintOf(db), before);
        final String others = await othersOf(db, P.testyna);
        expect(await updateNickname(db, P.testyna, 1, ' Testówka '), isTrue);
        expect(await nicknamesOf(db, P.testyna), [
          (0, 'Zmyślka'),
          (1, 'Testówka'),
        ]);
        expect(await othersOf(db, P.testyna), others);
        // Its own spelling may change ("zmyślka" → "Zmyślka!") — only the other ones count as a repeat.
        expect(await updateNickname(db, P.testyna, 0, 'ZMYŚLKA'), isTrue);
      },
    );

    test(
      'a correction to empty, to another one of theirs, or of a gone nickname: refused',
      () async {
        final String before = await fingerprintOf(db);
        await expectLater(
          updateNickname(db, P.testyna, 1, ' '),
          throwsA(isA<PersonRejected>()),
        );
        await expectLater(
          updateNickname(db, P.testyna, 1, 'zmyślka'),
          throwsA(isA<PersonRejected>()),
        );
        await expectLater(
          updateNickname(db, P.testyna, 5, 'X'),
          throwsA(isA<PersonRejected>()),
        );
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      '"Ustaw jako pierwszą": to place 0, the others keep their order; the first already — nothing',
      () async {
        await addNickname(db, P.testyna, 'Trzecia');
        await addNickname(db, P.testyna, 'Czwarta');
        final String before = await fingerprintOf(db);
        expect(await moveNicknameFirst(db, P.testyna, 0), isFalse);
        expect(await fingerprintOf(db), before);
        final String others = await othersOf(db, P.testyna);
        expect(await moveNicknameFirst(db, P.testyna, 2), isTrue);
        expect(await nicknamesOf(db, P.testyna), [
          (0, 'Trzecia'),
          (1, 'Zmyślka'),
          (2, 'Testowa'),
          (3, 'Czwarta'),
        ]);
        expect(await othersOf(db, P.testyna), others);
        // The first nickname is the label of the tiles (shortName) — it follows the move.
        final List<PersonOption> people = await readPeople(
          db,
          today: fixtureToday,
        );
        final PersonOption testyna = people.firstWhere(
          (p) => p.id == P.testyna,
        );
        expect(testyna.nicknames.first, 'Trzecia');
        expect(personHint(testyna), 'ksywka: Trzecia');
      },
    );

    test(
      '"Ustaw jako pierwszą" interrupted half-way: the fingerprint of before',
      () async {
        await addNickname(db, P.testyna, 'Trzecia');
        final String before = await fingerprintOf(db);
        for (final String step in ['parked', 'moved']) {
          await expectLater(
            moveNicknameFirst(db, P.testyna, 2, afterStep: failAfter(step)),
            throwsStateError,
          );
          expect(await fingerprintOf(db), before, reason: step);
        }
      },
    );

    test(
      'deleted — first, middle, last — no gap; "Cofnij" gives the fingerprint of before',
      () async {
        await addNickname(db, P.testyna, 'Trzecia');
        await addNickname(db, P.testyna, 'Czwarta');
        final String before = await fingerprintOf(db);
        for (int place = 0; place < 4; place++) {
          final String others = await othersOf(db, P.testyna);
          final NicknameSnapshot taken = await deleteNickname(
            db,
            P.testyna,
            place,
          );
          expect(
            [for (final n in await nicknamesOf(db, P.testyna)) n.$1],
            [0, 1, 2],
          );
          expect(await othersOf(db, P.testyna), others);
          await restoreNickname(db, taken);
          expect(await fingerprintOf(db), before, reason: 'place $place');
        }
      },
    );

    test('a deletion interrupted half-way leaves everything', () async {
      final String before = await fingerprintOf(db);
      for (final String step in ['deleted', 'moved']) {
        await expectLater(
          deleteNickname(db, P.testyna, 0, afterStep: failAfter(step)),
          throwsStateError,
        );
        expect(await fingerprintOf(db), before, reason: step);
      }
    });

    test(
      '"Cofnij" after another one went meanwhile: last, no gap; after the same was added again: refused',
      () async {
        final NicknameSnapshot first = await deleteNickname(db, P.testyna, 1);
        await deleteNickname(db, P.testyna, 0);
        await restoreNickname(db, first);
        expect(await nicknamesOf(db, P.testyna), [(0, 'Testowa')]);

        final NicknameSnapshot again = await deleteNickname(db, P.testyna, 0);
        await addNickname(db, P.testyna, 'TESTOWA');
        final String before = await fingerprintOf(db);
        await expectLater(
          restoreNickname(db, again),
          throwsA(isA<PersonRejected>()),
        );
        expect(await fingerprintOf(db), before);
      },
    );
  });

  group('condition 6: the birthday', () {
    test('set: 29 February yes; only that row; as stored — nothing', () async {
      final String others = await othersOf(db, P.zartomir);
      expect(await setBirthday(db, P.zartomir, 2, 29), isTrue);
      final Map<String, Object?> row = await personRow(db, P.zartomir);
      expect((row['birth_month'], row['birth_day']), (2, 29));
      expect(await othersOf(db, P.zartomir), others);
      final String before = await fingerprintOf(db);
      expect(await setBirthday(db, P.zartomir, 2, 29), isFalse);
      expect(await fingerprintOf(db), before);
    });

    test(
      '31 April, 30 February, month 13, day 0: refused, nothing written',
      () async {
        final String before = await fingerprintOf(db);
        for (final (int m, int d) in [(4, 31), (2, 30), (13, 1), (1, 0)]) {
          await expectLater(
            setBirthday(db, P.zartomir, m, d),
            throwsA(isA<PersonRejected>()),
            reason: '$m/$d',
          );
        }
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'deleted with "Cofnij": both fields empty, then the fingerprint of before',
      () async {
        final String before = await fingerprintOf(db);
        final String others = await othersOf(db, P.testyna);
        final BirthdaySnapshot taken = await deleteBirthday(db, P.testyna);
        final Map<String, Object?> row = await personRow(db, P.testyna);
        expect((row['birth_month'], row['birth_day']), (null, null));
        expect(await othersOf(db, P.testyna), others);
        await restoreBirthday(db, taken);
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'no birthday to delete: refused; a date set meanwhile stays after "Cofnij"',
      () async {
        await expectLater(
          deleteBirthday(db, P.zartomir),
          throwsA(isA<PersonRejected>()),
        );
        final BirthdaySnapshot taken = await deleteBirthday(db, P.testyna);
        await setBirthday(db, P.testyna, 7, 7);
        await restoreBirthday(db, taken);
        final Map<String, Object?> row = await personRow(db, P.testyna);
        expect((row['birth_month'], row['birth_day']), (7, 7));
      },
    );
  });

  group('condition 8 (D1 = b): deleting a person', () {
    test(
      'written down anywhere — at a meeting, in a pair, a group, a topic, with a photo: refused, nothing written',
      () async {
        // Żartomir is written down nowhere; give him one link at a time.
        Future<void> refusedWith(
          Future<void> Function() link,
          bool Function(PersonLinks) has,
        ) async {
          await link();
          final String before = await fingerprintOf(db);
          try {
            await deletePerson(db, P.zartomir);
            fail('deleted a person with a link');
          } on PersonHasLinks catch (e) {
            expect(has(e.links), isTrue);
            expect(e.links.none, isFalse);
          }
          expect(await fingerprintOf(db), before);
        }

        await refusedWith(
          () => db
              .into(db.meetingPersons)
              .insert(
                MeetingPersonsCompanion.insert(
                  meetingId: M.spacer,
                  personId: P.zartomir,
                  position: 1,
                ),
              ),
          (l) => l.meetings == 1,
        );
        await db.delete(db.meetingPersons).go();
        await refusedWith(
          () => db
              .into(db.groupMembers)
              .insert(
                GroupMembersCompanion.insert(
                  groupId: paczkaId,
                  personId: P.zartomir,
                  position: 2,
                ),
              ),
          (l) => l.groups == 1,
        );
        await db.delete(db.groupMembers).go();
        await refusedWith(
          () => db
              .into(db.pairs)
              .insert(
                PairsCompanion.insert(
                  personAId: P.lzyna,
                  personBId: P.zartomir,
                  linkedAt: DateTime.utc(2020),
                ),
              ),
          (l) => l.pair,
        );
        await db.delete(db.pairs).go();
        await refusedWith(() async {
          final int topic = await db
              .into(db.topics)
              .insert(
                TopicsCompanion.insert(
                  content: 'Zmyślony temat',
                  createdAt: DateTime.utc(2020),
                ),
              );
          await db
              .into(db.topicPersons)
              .insert(
                TopicPersonsCompanion.insert(
                  topicId: topic,
                  personId: P.zartomir,
                ),
              );
        }, (l) => l.topics == 1);
        await db.delete(db.topicPersons).go();
        await refusedWith(() async {
          final int media = await db
              .into(db.media)
              .insert(MediaCompanion.insert(relativePath: 'zmyslone.jpg'));
          await db
              .into(db.personMedia)
              .insert(
                PersonMediaCompanion.insert(
                  personId: P.zartomir,
                  mediaId: media,
                  position: 0,
                ),
              );
        }, (l) => l.photos == 1);
      },
    );

    test(
      'written down nowhere: gone with the nicknames; "Cofnij" — the fingerprint of before',
      () async {
        await addNickname(db, P.zartomir, 'Zmyślak');
        await addNickname(db, P.zartomir, 'Testowiec');
        await setBirthday(db, P.zartomir, 1, 2);
        final String before = await fingerprintOf(db);
        final PersonSnapshot taken = await deletePerson(db, P.zartomir);
        expect(
          await rows(db, 'SELECT * FROM persons WHERE id = ?', [P.zartomir]),
          isEmpty,
        );
        expect(await nicknamesOf(db, P.zartomir), isEmpty);
        await restorePerson(db, taken);
        expect(await fingerprintOf(db), before);
      },
    );

    test(
      'interrupted half-way: everything stays; "Cofnij" onto a taken id: refused, nothing written',
      () async {
        await addNickname(db, P.zartomir, 'Zmyślak');
        final String before = await fingerprintOf(db);
        for (final String step in ['nicknames', 'person']) {
          await expectLater(
            deletePerson(db, P.zartomir, afterStep: failAfter(step)),
            throwsStateError,
          );
          expect(await fingerprintOf(db), before, reason: step);
        }
        final PersonSnapshot taken = await deletePerson(db, P.zartomir);
        await db
            .into(db.persons)
            .insert(
              PersonsCompanion.insert(
                id: const Value(P.zartomir),
                firstName: 'Zajęty',
                createdAt: now,
              ),
            );
        final String occupied = await fingerprintOf(db);
        await expectLater(restorePerson(db, taken), throwsA(anything));
        expect(await fingerprintOf(db), occupied);
      },
    );
  });

  group('condition 9: the next import refuses after every kind of change (D4 = a)', () {
    late Directory dir;
    late FileImportMemory memory;
    late FriendsheetDatabase imported;
    late int withNicks;
    late int withBirthday;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('friendsheet_import012_');
      memory = FileImportMemory(DataLocation.inDirectory(dir));
      imported = memoryDatabase();
      expect(
        (await importCopy(
          imported,
          copyWithLonePerson(),
          memory: memory,
        )).imported,
        isTrue,
      );
      withNicks =
          (await rows(
                imported,
                'SELECT person_id FROM nicknames GROUP BY person_id HAVING COUNT(*) > 1 ORDER BY person_id LIMIT 1',
              )).single['person_id']!
              as int;
      withBirthday =
          (await rows(
                imported,
                'SELECT id FROM persons WHERE birth_month IS NOT NULL ORDER BY id LIMIT 1',
              )).single['id']!
              as int;
    });
    tearDown(() async {
      await imported.close();
      await dir.delete(recursive: true);
    });

    Future<void> refuses({bool madeHere = false}) async {
      final String before = await fingerprintOf(imported);
      final ImportReport report = await importCopy(
        imported,
        copyWithLonePerson(),
        memory: memory,
      );
      expect(report.imported, isFalse);
      expect(
        report.problems.map((p) => p.message),
        contains(madeHere ? madeHereMessage(1) : changedHereMessage),
      );
      expect(await fingerprintOf(imported), before);
    }

    Future<void> goesOn() async => expect(
      (await importCopy(
        imported,
        copyWithLonePerson(),
        memory: memory,
      )).imported,
      isTrue,
    );

    test('after a person added (a record no copy holds)', () async {
      await addPerson(imported, firstName: 'Wymyślon', now: now);
      await refuses(madeHere: true);
    });

    test('after the first and last name corrected', () async {
      await renamePerson(
        imported,
        withNicks,
        firstName: 'Wymyślon',
        lastName: 'Zmyślony',
      );
      await refuses();
    });

    test('after a nickname added', () async {
      await addNickname(imported, withNicks, 'Zmyślak nowy');
      await refuses();
    });

    test('after a nickname corrected', () async {
      await updateNickname(imported, withNicks, 0, 'Zmyślak poprawiony');
      await refuses();
    });

    test('after a nickname put first', () async {
      await moveNicknameFirst(imported, withNicks, 1);
      await refuses();
    });

    test('after a birthday set', () async {
      await setBirthday(imported, withBirthday, 12, 31);
      await refuses();
    });

    test(
      'after a nickname deleted; after its "Cofnij" the import goes on',
      () async {
        final NicknameSnapshot taken = await deleteNickname(
          imported,
          withNicks,
          0,
        );
        await refuses();
        await restoreNickname(imported, taken);
        await goesOn();
      },
    );

    test(
      'after a birthday deleted; after its "Cofnij" the import goes on',
      () async {
        final BirthdaySnapshot taken = await deleteBirthday(
          imported,
          withBirthday,
        );
        await refuses();
        await restoreBirthday(imported, taken);
        await goesOn();
      },
    );

    test('after a person deleted; after its "Cofnij" the import goes on', () async {
      final int lone = await rows(
        imported,
        'SELECT p.id FROM persons p WHERE NOT EXISTS (SELECT 1 FROM meeting_persons m WHERE m.person_id = p.id) '
        'AND NOT EXISTS (SELECT 1 FROM group_members g WHERE g.person_id = p.id) '
        'AND NOT EXISTS (SELECT 1 FROM pairs x WHERE x.person_a_id = p.id OR x.person_b_id = p.id) '
        'AND NOT EXISTS (SELECT 1 FROM topic_persons t WHERE t.person_id = p.id) ORDER BY p.id LIMIT 1',
      ).then((r) => r.single['id']! as int);
      final PersonSnapshot taken = await deletePerson(imported, lone);
      await refuses();
      await restorePerson(imported, taken);
      await goesOn();
    });
  });
}

/// The made-up copy with one more person written down nowhere — the only kind D1 = b deletes.
Map<String, Object?> copyWithLonePerson() {
  final Map<String, Object?> copy = fakeCopy();
  final Map<String, Object?> user = copy['user']! as Map<String, Object?>;
  final List<Object?> persons =
      (user['collections']! as Map<String, Object?>)['persons']!
          as List<Object?>;
  persons.add({
    'path': 'users/$fakeUserId/persons/${personId(99)}',
    'exists': true,
    'createTime': '2026-12-14T20:00:00.000000Z',
    'updateTime': '2026-12-14T20:00:00.000000Z',
    'data': {
      'firstName': 'Zmyślon',
      'lastName': 'Testowy',
      'createdAt': instant(DateTime.utc(2024, 2, 3)),
      'userId': fakeUserId,
    },
    'collections': <String, Object?>{},
  });
  (copy['counts']! as Map<String, Object?>)['users/*/persons/*'] =
      persons.length;
  return copy;
}
