import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/person_check.dart' show runPersonCheck;
import '../../tool/write_fake_copy.dart' as tool;
import '../support/fake_copy.dart';

// ISSUE-012: tool/person_check.dart is the gate on the real copy, so what it prints enters a session and the task's
// Verification — numbers, "OK" or "NIEZGODNE", never a name or a nickname. Run here on made-up copies.
void main() {
  late Directory dir;
  setUp(
    () async => dir = await Directory.systemTemp.createTemp(
      'friendsheet_person_check_',
    ),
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

  Future<(bool, String)> run(Map<String, Object?> copy) async {
    final File file = File('${dir.path}/kopia.json')
      ..writeAsStringSync(jsonEncode(copy));
    final StringBuffer out = StringBuffer();
    final bool ok = await runPersonCheck(file, out);
    return (ok, out.toString());
  }

  for (final (String name, Map<String, Object?> Function() copy) in [
    ('the fake copy of the tests', fakeCopy),
    (
      'the showcase copy (twins, a person written down nowhere)',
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
          'OK       kolejność ksywek po imporcie: 0, 1, 2… bez dziur u każdej osoby',
          'OK       import po usunięciu ksywki odmawia i nic nie zmienia',
          'OK       import po usunięciu ksywki i „Cofnij” przechodzi, odcisk jak po imporcie',
          'OK       import po usunięciu urodzin odmawia i nic nie zmienia',
          'OK       import po usunięciu urodzin i „Cofnij” przechodzi, odcisk jak po imporcie',
          'OK       import po poprawkach odmawia i nic nie zmienia',
          'OK       dodanie osoby i ksywki dopisuje tylko nowe wiersze',
          'OK       import po dodaniu osoby odmawia (wpis spoza kopii) i nic nie zmienia',
          'OK       kolejność ksywek na koniec: bez dziur',
          'OK       plik kopii nietknięty',
        ]) {
          expect(report, contains(line));
        }
        expect(
          RegExp(
            r'Bliźniacy bez ksywki: \d+ imion i nazwisk, \d+ osób',
          ).hasMatch(report),
          isTrue,
        );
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
    'the showcase copy: one twin name of two people; two written down nowhere (a twin and one more)',
    () async {
      final (bool ok, String report) = await run(tool.showcaseFakeCopy());
      expect(ok, isTrue, reason: report);
      expect(
        report,
        contains('Bliźniacy bez ksywki: 1 imion i nazwisk, 2 osób'),
      );
      expect(
        report,
        contains(
          'Osoby: 2 bez powiązań (usunięte i przywrócone), 9 z powiązaniami (odmowa)',
        ),
      );
    },
  );

  test('a file that is not a copy: refused, exit not OK', () async {
    final File file = File('${dir.path}/kopia.json')
      ..writeAsStringSync('{"nie": "kopia"}');
    final StringBuffer out = StringBuffer();
    expect(await runPersonCheck(file, out), isFalse);
    expect(out.toString(), contains('NIEZGODNE import do bazy w pamięci'));
  });
}
