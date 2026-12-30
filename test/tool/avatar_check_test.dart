import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/avatar_check.dart' as gate;
import '../../tool/write_fake_copy.dart' as tool;
import '../support/fake_copy.dart';

// ISSUE-033: tool/avatar_check.dart is the gate of the first schema change on the real copy, so what it prints enters a
// session and the task's Verification — numbers, never a name. Run here on made-up copies.
void main() {
  late Directory dir;
  setUp(
    () async => dir = await Directory.systemTemp.createTemp(
      'friendsheet_avatar_check_',
    ),
  );
  tearDown(() => dir.delete(recursive: true));

  List<String> textsOf(Object? node) => switch (node) {
    final String s => [s],
    final Map<String, Object?> m => [
      for (final Object? v in m.values) ...textsOf(v),
    ],
    final List<Object?> l => [for (final Object? v in l) ...textsOf(v)],
    _ => const [],
  };

  File write(Map<String, Object?> copy) =>
      File('${dir.path}/kopia.json')..writeAsStringSync(jsonEncode(copy));

  for (final (String name, Map<String, Object?> Function() copy) in [
    ('the fake copy of the tests', fakeCopy),
    ('the showcase copy', tool.showcaseFakeCopy),
  ]) {
    test(
      '$name: every check agrees, the output holds not one text of the copy, '
      'the work folder is gone',
      () async {
        final Map<String, Object?> data = copy();
        final StringBuffer out = StringBuffer();
        final Directory work = Directory('${dir.path}/praca');
        final bool ok = await gate.runAvatarCheck(write(data), work, out);
        final String report = out.toString();
        expect(ok, isTrue, reason: report);
        expect(report, isNot(contains('NIEZGODNE')));
        expect('OK      '.allMatches(report).length, 17);
        expect(report, contains('zmiana przerwana przed zapisem: baza v1'));
        expect(report, contains('WYNIK: OK'));
        expect(work.existsSync(), isFalse);
        for (final String t in textsOf(data).toSet()) {
          if (t.length > 3 && !RegExp(r'^\d{4}-\d\d-\d\dT').hasMatch(t)) {
            expect(report.contains(t), isFalse, reason: 'a text of the copy');
          }
        }
      },
    );
  }

  test('another fingerprint at v1 than the one known: NIEZGODNE', () async {
    final StringBuffer out = StringBuffer();
    final bool ok = await gate.runAvatarCheck(
      write(fakeCopy()),
      Directory('${dir.path}/praca'),
      out,
      atV1: '0123456789abcdef',
    );
    expect(ok, isFalse);
    expect(out.toString(), contains('NIEZGODNE ten sam odcisk co przed'));
  });

  test('a work folder in a repo, or one that is there: refused', () async {
    for (final Directory work in [Directory('build/praca'), dir]) {
      exitCode = 0;
      await gate.main([write(fakeCopy()).path, work.path]);
      expect(exitCode, 64);
      exitCode = 0;
    }
    expect(dir.existsSync(), isTrue);
  });
}
