import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/avatar/avatar_look.dart';
import 'package:friendsheet/avatar/avatar_store.dart';
import 'package:friendsheet/data/data_location.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/import_record.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/meetings/deletion.dart';
import 'package:friendsheet/meetings/meeting_details.dart';
import 'package:friendsheet/meetings/meeting_writer.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';
import '../support/restore_fakes.dart';

// ISSUE-010 condition 6 (D4 = a, the author at stop #1, 2026-12-16): after a correction or a deletion made in the app
// since the last import, the next import refuses and changes nothing; a deletion put back with "Cofnij" is no change.
// The record of the last import lives in `import.json` next to the database. Also D5 = a: the number of records made
// here in the sentence. Made-up copy only.

void main() {
  late Directory dir;
  late DataLocation location;
  late FriendsheetDatabase db;
  late FileImportMemory memory;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('friendsheet_import010_');
    location = DataLocation.inDirectory(dir);
    db = memoryDatabase();
    memory = FileImportMemory(location);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<int> firstMeeting() async =>
      (await rows(db, 'SELECT MIN(id) AS id FROM meetings')).single['id']!
          as int;

  group('the record', () {
    test(
      'an import into an empty database is allowed and writes the fingerprint',
      () async {
        expect(await memory.lastFingerprint(), isNull);
        final ImportReport report = await importCopy(
          db,
          fakeCopy(),
          memory: memory,
        );
        expect(report.imported, isTrue);
        expect(await memory.lastFingerprint(), await memory.fingerprintOf(db));
        expect(memory.file.existsSync(), isTrue);
        expect(File('${memory.file.path}.tmp').existsSync(), isFalse);
      },
    );

    test('an unreadable record reads as none', () async {
      await memory.file.parent.create(recursive: true);
      await memory.file.writeAsString('{to nie jest JSON');
      expect(await memory.lastFingerprint(), isNull);
      await memory.file.writeAsString('{"inne": 1}');
      expect(await memory.lastFingerprint(), isNull);
    });

    test('an interrupted import leaves the record as it was', () async {
      await importCopy(db, fakeCopy(), memory: memory);
      final String? before = await memory.lastFingerprint();
      await expectLater(
        importCopy(
          db,
          fakeCopy(),
          memory: memory,
          onStep: (s) {
            if (s == 'written') throw StateError('przerwane w teście');
          },
        ),
        throwsStateError,
      );
      expect(await memory.lastFingerprint(), before);
    });
  });

  group('condition 6: D4 = a', () {
    setUp(() async {
      expect(
        (await importCopy(db, fakeCopy(), memory: memory)).imported,
        isTrue,
      );
    });

    test('nothing changed since: the import goes on', () async {
      expect(
        (await importCopy(db, fakeCopy(), memory: memory)).imported,
        isTrue,
      );
    });

    test('after a correction: refused, nothing changed', () async {
      final int id = await firstMeeting();
      final MeetingDetails m = (await readMeeting(db, id))!;
      await updateMeeting(
        db,
        id,
        MeetingEdit(
          day: m.day,
          name: '${m.name.trim()} — poprawione',
          weight: m.weight,
          people: [for (final p in m.people) ExistingPerson(p.id)],
          activities: [
            for (final a in m.shownActivities) ExistingActivity(a.id),
          ],
        ),
      );
      final String before = await fingerprintOf(db);
      final ImportReport report = await importCopy(
        db,
        fakeCopy(),
        memory: memory,
      );
      expect(report.imported, isFalse);
      expect(report.problems.single.message, changedHereMessage);
      expect(report.problems.single.count, 1);
      expect(await fingerprintOf(db), before);
    });

    test(
      'after a deletion: refused; after its "Cofnij": the import goes on',
      () async {
        final MeetingSnapshot taken = await deleteMeeting(
          db,
          await firstMeeting(),
        );
        final String before = await fingerprintOf(db);
        final ImportReport refused = await importCopy(
          db,
          fakeCopy(),
          memory: memory,
        );
        expect(refused.imported, isFalse);
        expect(refused.problems.single.message, changedHereMessage);
        expect(await fingerprintOf(db), before);

        await restoreMeeting(db, taken);
        expect(
          (await importCopy(db, fakeCopy(), memory: memory)).imported,
          isTrue,
        );
      },
    );

    test(
      'a database with data and no record: refused (cannot be vouched for)',
      () async {
        await memory.file.delete();
        final ImportReport report = await importCopy(
          db,
          fakeCopy(),
          memory: memory,
        );
        expect(report.imported, isFalse);
        expect(report.problems.single.message, changedHereMessage);
      },
    );

    test('without a memory (the PC tool): no record to compare', () async {
      await deleteMeeting(db, await firstMeeting());
      expect((await importCopy(db, fakeCopy())).imported, isTrue);
    });
  });

  test(
    'D5 = a: the number of records made here in the sentence, Polish forms, hard spaces',
    () {
      const String nb = ' ';
      expect(
        madeHereMessage(1),
        'w${nb}aplikacji jest 1${nb}wpis, którego nie ma w$nbżadnej kopii — import by go skasował',
      );
      expect(
        madeHereMessage(3),
        'w${nb}aplikacji są 3${nb}wpisy, których nie ma w$nbżadnej kopii — import by je skasował',
      );
      expect(
        madeHereMessage(7),
        startsWith('w${nb}aplikacji jest 7${nb}wpisów,'),
      );
      expect(
        madeHereMessage(12),
        startsWith('w${nb}aplikacji jest 12${nb}wpisów,'),
      );
      expect(
        madeHereMessage(22),
        startsWith('w${nb}aplikacji są 22${nb}wpisy,'),
      );
      expect(
        changedHereMessage,
        'w${nb}aplikacji są zmiany, których nie ma w$nbżadnej kopii — import by je cofnął',
      );
    },
  );

  group('ISSUE-033: a schema change is no change of the data', () {
    late File file;
    setUp(() async {
      // The phone before the update: a v1 database right after an import, with the record as v1 wrote it.
      file = location.databaseFile;
      await asV1(await madeUpDatabase(file));
      await memory.file.writeAsString(
        jsonEncode({
          'fingerprint': (await stateOfFile(file)).fingerprint,
          'at': '2026-12-19T10:00:00.000Z',
        }),
      );
      await db.close();
      db = FriendsheetDatabase(NativeDatabase(file));
    });

    test(
      'after the update the next import goes on, and the one after it',
      () async {
        expect(
          await memory.fingerprintOf(db),
          isNot(await memory.lastFingerprint()),
        );
        expect(await memory.unchanged(db), isTrue);
        expect(
          (await importCopy(db, fakeCopy(), memory: memory)).imported,
          isTrue,
        );
        expect(await memory.lastFingerprint(), await memory.fingerprintOf(db));
        expect(await memory.unchanged(db), isTrue);
      },
    );

    test('a change made before or after the update still stops it', () async {
      await db.customStatement(
        "UPDATE persons SET first_name = 'Zmyślona' WHERE id = 1",
      );
      expect(await memory.unchanged(db), isFalse);
      final ImportReport report = await importCopy(
        db,
        fakeCopy(),
        memory: memory,
      );
      expect(report.problems.single.message, changedHereMessage);
    });

    test('an avatar stops the import and says how many; deleted, it does '
        'not', () async {
      await saveAvatar(db, 1, AvatarLook.startFor(1));
      final String before =
          (await rows(db, 'SELECT look FROM avatars')).single['look']!
              as String;
      final ImportReport report = await importCopy(
        db,
        fakeCopy(),
        memory: memory,
      );
      expect(report.problems.single.message, madeHereMessage(1));
      expect(
        (await rows(db, 'SELECT look FROM avatars')).single['look'],
        before,
      );
      expect(await memory.unchanged(db), isFalse);

      await takeAvatarRow(db, 1);
      expect(
        (await importCopy(db, fakeCopy(), memory: memory)).imported,
        isTrue,
      );
    });
  });
}
