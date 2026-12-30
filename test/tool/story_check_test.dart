import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/review_copy.dart';
import '../../tool/story_check.dart' show runStoryCheck;
import '../../tool/write_fake_copy.dart' as tool;
import '../support/fake_copy.dart';

// ISSUE-019: tool/story_check.dart recounts the shared story on the real copy, so what it prints enters a session and
// the task's Verification — numbers, "OK" or "NIEZGODNE", never a name. Run here on made-up copies.
void main() {
  late Directory dir;
  setUp(
    () async =>
        dir = await Directory.systemTemp.createTemp('friendsheet_story_check_'),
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

  bool holds(String report, String text) => RegExp(
    '(?<!\\p{L})${RegExp.escape(text)}(?!\\p{L})',
    unicode: true,
  ).hasMatch(report);

  /// The names, notes and topics of the copy.
  Iterable<String> telling(Map<String, Object?> copy) => textsOf(copy).where(
    (t) =>
        t.length >= 4 &&
        !RegExp(r'^[\d\-:.TZ ]+$').hasMatch(t) &&
        !t.startsWith('users/') &&
        t != 'testowy-projekt',
  );

  for (final (String name, Map<String, Object?> Function() copy) in [
    ('the fake copy of the tests', fakeCopy),
    ('the showcase copy', tool.showcaseFakeCopy),
    ('the journal of several years', reviewFakeCopy),
  ]) {
    test(
      '$name: every story agrees with the plain recount, the fingerprint stays, and the output holds not one text of '
      'the copy',
      () async {
        final Map<String, Object?> data = copy();
        final StringBuffer out = StringBuffer();
        final bool ok = await runStoryCheck(
          File('${dir.path}/kopia.json')..writeAsStringSync(jsonEncode(data)),
          out,
        );
        final String report = out.toString();
        expect(ok, isTrue, reason: report);
        expect(report, isNot(contains('NIEZGODNE')));
        expect(
          RegExp(r'^OK ', multiLine: true).allMatches(report),
          hasLength(9),
        );
        for (final String text in telling(data).toSet()) {
          expect(
            holds(report, text),
            isFalse,
            reason: 'the report holds "$text"',
          );
        }
      },
    );
  }

  test('a copy it cannot read — "NIEZGODNE" and no agreement', () async {
    final Map<String, Object?> data = fakeCopy();
    ((data['user']! as Map<String, Object?>)['collections']!
            as Map<String, Object?>)
        .remove('meetings');
    final StringBuffer out = StringBuffer();
    expect(
      await runStoryCheck(
        File('${dir.path}/kopia.json')..writeAsStringSync(jsonEncode(data)),
        out,
      ),
      isFalse,
    );
    expect(out.toString(), contains('NIEZGODNE'));
  });
}
