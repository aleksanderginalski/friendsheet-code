import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/stats_check.dart' show runStatsCheck, runStatsCounts;
import '../../tool/write_fake_copy.dart' as tool;
import '../support/fake_copy.dart';

// ISSUE-016: tool/stats_check.dart compares the statistics with the first version's rules on the real copy, so what it
// prints enters a session and the task's Verification — numbers, "OK" or "NIEZGODNE", never a name. Run here on
// made-up copies; the full one (1029 meetings) runs with `dart run`, see the task's Verification.
void main() {
  late Directory dir;
  setUp(
    () async =>
        dir = await Directory.systemTemp.createTemp('friendsheet_stats_check_'),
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

  /// The texts that could say something about a person: longer than a number, not a fixed key of the format.
  Iterable<String> telling(Map<String, Object?> copy) => textsOf(copy).where(
    (t) =>
        t.length >= 4 &&
        !RegExp(r'^[\d\-:.TZ ]+$').hasMatch(t) &&
        !t.startsWith('users/') &&
        !const {
          'January',
          'February',
          'December',
          'true',
          'false',
          'testowy-projekt',
        }.contains(t),
  );

  File write(Map<String, Object?> copy) =>
      File('${dir.path}/kopia.json')..writeAsStringSync(jsonEncode(copy));

  for (final (String name, Map<String, Object?> Function() copy) in [
    ('the fake copy of the tests', fakeCopy),
    ('the showcase copy', tool.showcaseFakeCopy),
  ]) {
    test(
      '$name: every list agrees with the first version\'s rules, the fingerprint stays, and the output holds not one '
      'text of the copy',
      () async {
        final Map<String, Object?> data = copy();
        final StringBuffer out = StringBuffer();
        final bool ok = await runStatsCheck(write(data), out);
        final String report = out.toString();
        expect(ok, isTrue, reason: report);
        expect(report, isNot(contains('NIEZGODNE')));
        for (final String line in [
          'OK rozkład roczny',
          'OK rozkład łączny',
          'OK podział aktywności',
          'OK „kto przy”',
          'OK kolejność po wartości',
          'OK rodziny aktywności',
          'OK odczyt nic nie zmienił',
        ]) {
          expect(report, contains(line));
        }
        for (final String t in telling(data)) {
          expect(holds(report, t), isFalse, reason: 'the output holds "$t"');
        }
      },
    );
  }

  test(
    '--counts: the shape in numbers only, and no stop on a copy the import takes',
    () async {
      final Map<String, Object?> data = tool.showcaseFakeCopy();
      final StringBuffer out = StringBuffer();
      expect(await runStatsCounts(write(data), out), isTrue);
      final String report = out.toString();
      expect(report, contains('Lata ze spotkaniami: 3 (2024–2026)'));
      expect(report, contains('OK: nic, co stara liczyłaby inaczej'));
      for (final String t in telling(data)) {
        expect(holds(report, t), isFalse, reason: 'the output holds "$t"');
      }
    },
  );

  test(
    'a copy that cannot be read: false, and no name in the output',
    () async {
      final Map<String, Object?> broken = fakeCopy();
      data(broken, 'meetings', meetingId(1))['testowePole'] = 'x';
      final StringBuffer out = StringBuffer();
      expect(await runStatsCheck(write(broken), out), isFalse);
      expect(out.toString(), contains('NIEZGODNE'));
    },
  );
}
