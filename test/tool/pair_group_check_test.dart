import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/pair_group_check.dart' show runPairGroupCheck;
import '../../tool/write_fake_copy.dart' as tool;
import '../support/fake_copy.dart';

// ISSUE-013: tool/pair_group_check.dart is the gate on the real copy, so what it prints enters a session and the task's
// Verification — numbers, "OK" or "NIEZGODNE", never a name. Run here on made-up copies.
void main() {
  late Directory dir;
  setUp(
    () async => dir = await Directory.systemTemp.createTemp(
      'friendsheet_pair_group_check_',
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
    final bool ok = await runPairGroupCheck(file, out);
    return (ok, out.toString());
  }

  for (final (String name, Map<String, Object?> Function() copy) in [
    ('the fake copy of the tests', fakeCopy),
    ('the showcase copy (one pair, two groups)', tool.showcaseFakeCopy),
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
          'OK       miejsca w grupach po imporcie: 0, 1, 2… bez dziur w każdej grupie',
          'OK       nikt nie jest w dwóch parach (obie kolumny)',
          'OK       import po rozłączeniu pary odmawia i nic nie zmienia',
          'OK       import po rozłączeniu i „Cofnij” przechodzi, odcisk jak po imporcie',
          'OK       import po zmianie składu odmawia i nic nie zmienia',
          'OK       import po zmianie składu i „Cofnij” przechodzi, odcisk jak po imporcie',
          'OK       import po usunięciu grupy odmawia i nic nie zmienia',
          'OK       import po usunięciu grupy i „Cofnij” przechodzi, odcisk jak po imporcie',
          'OK       import po połączeniu pary odmawia i nic nie zmienia',
          'OK       import po połączeniu i „Cofnij” przechodzi, odcisk jak po imporcie',
          'OK       import po poprawce nazwy odmawia i nic nie zmienia',
          'OK       nazwa innej grupy (inna wielkość liter) odrzucona, nic się nie zmienia',
          'OK       założenie grupy dopisuje tylko jej wiersz (bez osób, bez ikony)',
          'OK       import po założeniu grupy odmawia (wpis spoza kopii) i nic nie zmienia',
          'OK       miejsca w grupach na koniec: bez dziur',
          'OK       plik kopii nietknięty',
        ]) {
          expect(report, contains(line));
        }
        expect(
          RegExp(
            r'Nazwy grup powtórzone \(bez wielkości liter i polskich znaków\): \d+ nazw, \d+ grup',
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
    'the showcase copy: the numbers of its pairs, groups and memberships',
    () async {
      final (bool ok, String report) = await run(tool.showcaseFakeCopy());
      expect(ok, isTrue, reason: report);
      expect(
        report,
        contains('Pary: 1 · grupy: 2 · członkostwa: 7 · pustych grup: 0'),
      );
      expect(report, contains('Pary rozłączone i przywrócone: 1'));
      expect(report, contains('Grupy usunięte i przywrócone: 2'));
      expect(
        report,
        contains(
          'Nazwy grup powtórzone (bez wielkości liter i polskich znaków): 0 nazw, 0 grup',
        ),
      );
    },
  );

  test('a file that is not a copy: refused, exit not OK', () async {
    final File file = File('${dir.path}/kopia.json')
      ..writeAsStringSync('{"nie": "kopia"}');
    final StringBuffer out = StringBuffer();
    expect(await runPairGroupCheck(file, out), isFalse);
    expect(out.toString(), contains('NIEZGODNE import do bazy w pamięci'));
  });
}
