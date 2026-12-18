import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/topic_check.dart' show runTopicCheck, runTopicCounts;
import '../../tool/write_fake_copy.dart' as tool;
import '../support/fake_copy.dart';

// ISSUE-015: tool/topic_check.dart is the gate on the real copy (and its step 0), so what it prints enters a session and
// the task's Verification — numbers, "OK" or "NIEZGODNE", never a name or a topic's text. Run here on made-up copies.
void main() {
  late Directory dir;
  setUp(
    () async =>
        dir = await Directory.systemTemp.createTemp('friendsheet_topic_check_'),
  );
  tearDown(() => dir.delete(recursive: true));

  /// Every value of the copy that is text: names, nicknames, notes, topics, labels, icons, ids, paths.
  List<String> textsOf(Object? node) => switch (node) {
    final String s => [s],
    final Map<String, Object?> m => [
      for (final Object? v in m.values) ...textsOf(v),
    ],
    final List<Object?> l => [for (final Object? v in l) ...textsOf(v)],
    _ => const [],
  };

  /// [text] as a whole word or phrase of [report] — "star" (an icon key) is not in "starszy".
  bool holds(String report, String text) => RegExp(
    '(?<!\\p{L})${RegExp.escape(text)}(?!\\p{L})',
    unicode: true,
  ).hasMatch(report);

  File write(Map<String, Object?> copy) =>
      File('${dir.path}/kopia.json')..writeAsStringSync(jsonEncode(copy));

  /// The texts that could say something about a person: longer than a number, not a fixed key of the format.
  Iterable<String> telling(Map<String, Object?> copy) => textsOf(copy).where(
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
  );

  for (final (String name, Map<String, Object?> Function() copy) in [
    ('the fake copy of the tests', fakeCopy),
    (
      'the showcase copy (a pair with copies, a discussed topic)',
      tool.showcaseFakeCopy,
    ),
    // The full copy (141 topics, 18 pairs) takes minutes here — it is run with `dart run`, see the task's Verification.
  ]) {
    test(
      '$name: every check agrees, and the output holds not one text of the copy',
      () async {
        final Map<String, Object?> data = copy();
        final StringBuffer out = StringBuffer();
        final bool ok = await runTopicCheck(write(data), out);
        final String report = out.toString();
        expect(ok, isTrue, reason: report);
        expect(report, isNot(contains('NIEZGODNE')));
        for (final String line in [
          'OK       import do bazy w pamięci',
          'OK       import po usunięciu tematu odmawia i nic nie zmienia',
          'OK       import po odhaczeniu tematu odmawia i nic nie zmienia',
          'OK       plik kopii nietknięty',
        ]) {
          expect(report, contains(line));
        }
        for (final String t in telling(data)) {
          expect(
            holds(report, t),
            isFalse,
            reason: 'a text of the copy in the output: $t',
          );
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }

  test(
    '--counts on the showcase copy: the numbers of its topics and pair, no text',
    () async {
      final Map<String, Object?> data = tool.showcaseFakeCopy();
      final StringBuffer out = StringBuffer();
      expect(
        await runTopicCounts(write(data), out, today: DateTime(2026, 12, 18)),
        isTrue,
      );
      final String report = out.toString();
      expect(report, contains('Tematy: 18 (otwarte 15, omówione 3)'));
      expect(
        report,
        contains(
          'Pary: 1; otwarte tematy osób w parach: 7, z kopią u drugiej osoby: 6',
        ),
      );
      expect(
        report,
        contains('Kopie sprzed połączenia, które rozłączenie usunie: 1'),
      );
      expect(
        report,
        contains(
          'Z nich wyglądają na kopie z chwili łączenia (druga osoba ma ten tekst, starszy): 0',
        ),
      );
      for (final String t in telling(data)) {
        expect(holds(report, t), isFalse, reason: t);
      }
    },
  );

  test('a broken copy: no import, false', () async {
    final StringBuffer out = StringBuffer();
    final File file = File('${dir.path}/zla.json')..writeAsStringSync('{}');
    expect(await runTopicCheck(file, out), isFalse);
    expect(out.toString(), contains('NIEZGODNE import do bazy w pamięci'));
  });
}
