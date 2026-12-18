import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/activity_check.dart' show runActivityCheck;
import '../../tool/write_fake_copy.dart' as tool;
import '../support/fake_copy.dart';

// ISSUE-014: tool/activity_check.dart is the gate on the real copy, so what it prints enters a session and the task's
// Verification — numbers, "OK" or "NIEZGODNE", never a name. Run here on made-up copies.
void main() {
  late Directory dir;
  setUp(
    () async => dir = await Directory.systemTemp.createTemp(
      'friendsheet_activity_check_',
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

  Future<(bool, String)> run(Map<String, Object?> copy) async {
    final File file = File('${dir.path}/kopia.json')
      ..writeAsStringSync(jsonEncode(copy));
    final StringBuffer out = StringBuffer();
    final bool ok = await runActivityCheck(file, out);
    return (ok, out.toString());
  }

  for (final (String name, Map<String, Object?> Function() copy) in [
    ('the fake copy of the tests', fakeCopy),
    (
      'the showcase copy (three families, one to delete)',
      tool.showcaseFakeCopy,
    ),
  ]) {
    test(
      '$name: every check agrees, and the output holds not one text of the copy',
      () async {
        final Map<String, Object?> data = copy();
        final (bool ok, String report) = await run(data);
        expect(ok, isTrue, reason: report);
        expect(report, isNot(contains('NIEZGODNE')));
        for (final String line in [
          'OK       import do bazy w pamięci',
          'OK       drzewo ma dwa poziomy (żadna nadrzędna nie jest podrzędną)',
          'OK       import po scaleniu odmawia i nic nie zmienia',
          'OK       import po „Cofnij” scalenia przechodzi',
          'OK       import po poprawce nazwy odmawia i nic nie zmienia',
          'OK       import po zmianie ikony grupy odmawia i nic nie zmienia',
          'OK       import po dodaniu aktywności odmawia (wpisy spoza kopii) i nic nie zmienia',
          'OK       spotkań bez aktywności tyle co po imporcie',
          'OK       plik kopii nietknięty',
        ]) {
          expect(report, contains(line));
        }
        final Set<String> texts = {
          for (final String t in textsOf(data))
            if (!RegExp(r'^\d{4}-\d\d-\d\dT').hasMatch(t) && t.length > 3) t,
        };
        expect(texts, isNotEmpty);
        for (final String t in texts) {
          expect(
            report,
            isNot(contains(t)),
            reason: 'printed a value of the copy',
          );
        }
      },
    );
  }

  test(
    'the showcase copy: its numbers, one deletion, merges into two targets',
    () async {
      final (bool ok, String report) = await run(tool.showcaseFakeCopy());
      expect(ok, isTrue, reason: report);
      expect(
        report,
        contains(
          'Aktywności: 14 · pierwszy poziom: 7 · podrzędne: 7 · nadrzędne z podrzędnymi: 3 · nie do wyboru: 1 · bez spotkań: 2',
        ),
      );
      expect(
        report,
        contains(
          'nieznanych mapie: 0 aktywności (0 kluczy) · grupy — bez klucza: 1, nieznanych mapie: 0',
        ),
      );
      expect(report, contains('Usunięte i przywrócone: 1'));
      expect(
        report,
        contains('OK       import po usunięciu odmawia i nic nie zmienia'),
      );
      expect(
        report,
        contains('OK       import po „Cofnij” usunięcia przechodzi'),
      );
      expect(
        RegExp(r'Scalenia: \d+ \(źródeł 11\)').hasMatch(report),
        isTrue,
        reason: report,
      );
    },
  );

  test(
    'the fake copy of the tests: its unknown keys are counted, not named',
    () async {
      final (bool ok, String report) = await run(fakeCopy());
      expect(ok, isTrue, reason: report);
      expect(
        RegExp(r'nieznanych mapie: [1-9]\d* aktywności').hasMatch(report),
        isTrue,
        reason: report,
      );
      expect(report, isNot(contains('sports_soccer')));
    },
  );

  test('a file that is not a copy: refused, exit not OK', () async {
    final File file = File('${dir.path}/kopia.json')
      ..writeAsStringSync('{"nie": "kopia"}');
    final StringBuffer out = StringBuffer();
    expect(await runActivityCheck(file, out), isFalse);
    expect(out.toString(), contains('NIEZGODNE import do bazy w pamięci'));
  });
}
