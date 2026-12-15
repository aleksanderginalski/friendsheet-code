import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/import/compare.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/importer.dart';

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
  });
}
