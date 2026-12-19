import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/photo_check.dart' show runPhotoCheck;
import '../../tool/write_fake_copy.dart' as tool;
import '../support/fake_copy.dart';

// ISSUE-017 condition 10: the real-copy gate's tool, run here on made-up copies — everything agrees, the report holds no
// name, nickname, note or topic of the copy, and the tool leaves nothing behind in its folder. The full copy (1029
// meetings, 1186 photos) takes minutes — it is run with `dart run`, see the task's Verification.

void main() {
  late Directory dir;
  setUp(
    () async =>
        dir = await Directory.systemTemp.createTemp('friendsheet_photo_check_'),
  );
  tearDown(() => dir.delete(recursive: true));

  /// Every value of the copy that is text.
  List<String> textsOf(Object? node) => switch (node) {
    final String s => [s],
    final Map<String, Object?> m => [
      for (final Object? v in m.values) ...textsOf(v),
    ],
    final List<Object?> l => [for (final Object? v in l) ...textsOf(v)],
    _ => const [],
  };

  /// [text] as a whole word or phrase of [report].
  bool holds(String report, String text) => RegExp(
    '(?<!\\p{L})${RegExp.escape(text)}(?!\\p{L})',
    unicode: true,
  ).hasMatch(report);

  for (final (String name, Map<String, Object?> Function() copy) in [
    ('the fake copy of the tests', fakeCopy),
    ('the showcase copy', tool.showcaseFakeCopy),
  ]) {
    test(
      '$name: all OK, no text of the copy in the report, the work folder gone',
      () async {
        final Map<String, Object?> json = copy();
        final File file = File('${dir.path}/kopia.json')
          ..writeAsStringSync(jsonEncode(json));
        final String before = file.readAsStringSync();
        final StringBuffer out = StringBuffer();
        final bool ok = await runPhotoCheck(
          file,
          Directory('${dir.path}/praca'),
          out,
        );
        final String report = out.toString();
        expect(ok, isTrue, reason: report);
        expect(report, contains('WYNIK: OK'));
        expect(report, isNot(contains('NIEZGODNE')));
        final List<String> telling = textsOf(json)
            .where(
              (t) =>
                  t.length >= 4 &&
                  !RegExp(r'^[\d\-:.TZ ]+$').hasMatch(t) &&
                  !t.startsWith('users/') &&
                  !const {
                    'January',
                    'December',
                    'true',
                    'false',
                    'testowy-projekt',
                  }.contains(t),
            )
            .toList();
        expect(telling, isNotEmpty);
        for (final String t in telling) {
          expect(holds(report, t), isFalse, reason: 'the report names "$t"');
        }
        expect(
          Directory('${dir.path}/praca/photo-check').existsSync(),
          isFalse,
        );
        expect(file.readAsStringSync(), before, reason: 'the copy untouched');
      },
    );
  }
}
