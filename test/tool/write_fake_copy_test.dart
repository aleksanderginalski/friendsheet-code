import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/import/compare.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/topics/topic_rules.dart' show parseWhen;

import '../../tool/write_fake_copy.dart' as tool;
import '../support/database_helpers.dart';

// ISSUE-005: the made-up copies pushed to the emulator — the full one does the real copy's amount of work, and none
// of them holds a name outside the made-up stems (friendsheet-agents personal-data.md).
const List<String> _stems = ['Wymyśl', 'Zmyśl', 'Testow', 'Przykład'];

void main() {
  test(
    'the full copy: the real copy\'s control numbers, imported without a difference',
    () async {
      final db = memoryDatabase();
      addTearDown(db.close);
      final ImportReport report = await importCopy(db, tool.fullSizeFakeCopy());
      expect(report.problems, isEmpty);
      expect(report.inFile, tool.fullSizeFakeCopyCounts);
      expect(report.inDatabase, tool.fullSizeFakeCopyCounts);
      expect(
        await compareWithCopy(
          db,
          readFirebaseCopy(tool.fullSizeFakeCopy()).copy!,
        ),
        isEmpty,
      );
    },
  );

  test('the full copy is the same on every call', () {
    expect(
      jsonEncode(tool.fullSizeFakeCopy()),
      jsonEncode(tool.fullSizeFakeCopy()),
    );
  });

  test(
    'every name, nickname, group, activity and topic starts with a made-up stem',
    () {
      final List<String> texts = [];
      void collect(Object? node) {
        if (node is Map<String, Object?>) {
          for (final MapEntry<String, Object?> e in node.entries) {
            if (const {
              'firstName',
              'lastName',
              'name',
              'text',
              'contextLabel',
            }.contains(e.key)) {
              // "Kiedy wrócić" in the first version's format ("July 2026", ISSUE-015) is a month and a year, not a name.
              if (e.key == 'contextLabel' &&
                  parseWhen(e.value as String?) != null) {
                continue;
              }
              if (e.value is String) texts.add(e.value! as String);
            } else if (e.key == 'nicknames' && e.value is List) {
              texts.addAll((e.value! as List).cast<String>());
            } else {
              collect(e.value);
            }
          }
        } else if (node is List) {
          node.forEach(collect);
        }
      }

      collect(tool.fullSizeFakeCopy());
      expect(texts.length, greaterThan(1500));
      for (final String t in texts) {
        expect(
          _stems.any(t.trimLeft().startsWith),
          isTrue,
          reason: 'not a made-up stem: $t',
        );
      }
    },
  );

  // ISSUE-034 (D2 = W2): the small diary behind the README screenshots.
  group('the showcase copy', () {
    test('imports without a problem and without a difference', () async {
      final db = memoryDatabase();
      addTearDown(db.close);
      final ImportReport report = await importCopy(db, tool.showcaseFakeCopy());
      expect(report.problems, isEmpty);
      expect(report.imported, isTrue);
      final Map<String, int> inFile = report.inFile!;
      expect(report.inDatabase, inFile);
      expect(inFile['spotkania'], 29);
      expect(
        inFile['osoby'],
        11,
      ); // ISSUE-012: two twins without a nickname and one written down nowhere
      expect(inFile['pary'], 1);
      expect(inFile['grupy'], 2); // ISSUE-013: a second group
      expect(inFile['spotkania bez uczestników'], 0);
      expect(
        await compareWithCopy(
          db,
          readFirebaseCopy(tool.showcaseFakeCopy()).copy!,
        ),
        isEmpty,
      );
    });

    test('is the same on every call', () {
      expect(
        jsonEncode(tool.showcaseFakeCopy()),
        jsonEncode(tool.showcaseFakeCopy()),
      );
    });

    test('people, nicknames and the groups start with a made-up stem', () {
      final Map<String, Object?> collections =
          (tool.showcaseFakeCopy()['user']!
                  as Map<String, Object?>)['collections']!
              as Map<String, Object?>;
      final List<String> texts = [];
      for (final Object? p in collections['persons']! as List) {
        final Map<String, Object?> data =
            (p! as Map<String, Object?>)['data']! as Map<String, Object?>;
        texts
          ..add(data['firstName']! as String)
          ..add(data['lastName']! as String)
          ..addAll(((data['nicknames'] as List?) ?? const []).cast<String>());
      }
      for (final Object? g in collections['friend_groups']! as List) {
        texts.add(
          ((g! as Map<String, Object?>)['data']!
                  as Map<String, Object?>)['name']!
              as String,
        );
      }
      expect(
        texts.length,
        11 * 2 + 2 + 2,
      ); // ISSUE-012: 11 people, two nicknames; ISSUE-013: two groups
      for (final String t in texts) {
        expect(
          _stems.any(t.startsWith),
          isTrue,
          reason: 'not a made-up stem: $t',
        );
      }
    });

    // The personal-data list holds a meeting name only as a phrase of at least three words and 12 letters
    // (friendsheet-agents build-stems.ps1). Such a name here must carry a made-up person, so it can never be a real
    // meeting's beginning; shorter names cannot be on the list at all. Notes are made-up stems.
    test(
      'a meeting name long enough for the list carries a made-up stem; notes are made up',
      () {
        final Map<String, Object?> collections =
            (tool.showcaseFakeCopy()['user']!
                    as Map<String, Object?>)['collections']!
                as Map<String, Object?>;
        int checked = 0;
        for (final Object? m in collections['meetings']! as List) {
          final Map<String, Object?> data =
              (m! as Map<String, Object?>)['data']! as Map<String, Object?>;
          final String name = data['name']! as String;
          final List<String> words = name.split(RegExp(r'\s+'))
            ..removeWhere((w) => w.isEmpty);
          final int letters = name
              .replaceAll(RegExp(r'[^\p{L}]', unicode: true), '')
              .length;
          if (words.length >= 3 && letters >= 12) {
            checked++;
            expect(
              words.any((w) => _stems.any(w.startsWith)),
              isTrue,
              reason: 'a phrase that could match a real meeting: $name',
            );
          }
          for (final String note
              in ((data['notes'] as List?) ?? const []).cast<String>()) {
            expect(_stems.any(note.startsWith), isTrue, reason: note);
          }
        }
        expect(
          checked,
          greaterThan(0),
          reason: 'the rule must have something to check',
        );
      },
    );

    test(
      'the newest meeting is 2026-12-14 and none is in the future of the screenshots',
      () {
        final Map<String, Object?> collections =
            (tool.showcaseFakeCopy()['user']!
                    as Map<String, Object?>)['collections']!
                as Map<String, Object?>;
        final List<String> days = [
          for (final Object? m in collections['meetings']! as List)
            (((m! as Map<String, Object?>)['data']!
                        as Map<String, Object?>)['date']!
                    as Map<String, Object?>)['__timestamp__']!
                as String,
        ]..sort();
        expect(days.first, startsWith('2024-11-23'));
        expect(days.last, startsWith('2026-12-14'));
      },
    );
  });

  group('the files written for the emulator', () {
    late Directory dir;
    setUp(
      () async => dir = await Directory.systemTemp.createTemp('fake_copy_'),
    );
    tearDown(() => dir.delete(recursive: true));

    Future<Object?> write(List<String> flags) async {
      final File out = File('${dir.path}/kopia.json');
      await tool.main([out.path, ...flags]);
      return jsonDecode(await out.readAsString());
    }

    test('the small one is the copy of the tests and imports', () async {
      final db = memoryDatabase();
      addTearDown(db.close);
      expect((await importCopy(db, await write([]))).imported, isTrue);
    });

    test('--broken is refused for its unknown field', () async {
      expect(
        readFirebaseCopy(
          await write(['--broken']),
        ).problems.map((p) => p.message),
        contains('spotkanie: nieznane pole data.testowePole'),
      );
    });

    test('--full holds the full copy', () async {
      expect(
        jsonEncode(await write(['--full'])),
        jsonEncode(tool.fullSizeFakeCopy()),
      );
    });

    test('--showcase holds the showcase copy', () async {
      expect(
        jsonEncode(await write(['--showcase'])),
        jsonEncode(tool.showcaseFakeCopy()),
      );
    });
  });
}
