import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/note_check.dart' show runNoteCheck;
import '../support/fake_copy.dart';

// ISSUE-011: tool/note_check.dart is the gate on the real copy, so what it prints enters a session and the task's
// Verification — numbers, "OK" or "NIEZGODNE", never a note or a name. Run here on the made-up copy.
void main() {
  late Directory dir;
  setUp(
    () async =>
        dir = await Directory.systemTemp.createTemp('friendsheet_note_check_'),
  );
  tearDown(() => dir.delete(recursive: true));

  /// Every value of the copy that is text: names, notes, topics, labels, icons, ids, paths.
  List<String> textsOf(Object? node) => switch (node) {
    final String s => [s],
    final Map<String, Object?> m => [
      for (final Object? v in m.values) ...textsOf(v),
    ],
    final List<Object?> l => [for (final Object? v in l) ...textsOf(v)],
    _ => const [],
  };

  test(
    'the fake copy: every check agrees, and the output holds not one text of the copy',
    () async {
      final Map<String, Object?> copy = fakeCopy();
      final File file = File('${dir.path}/kopia.json')
        ..writeAsStringSync(jsonEncode(copy));
      final StringBuffer out = StringBuffer();
      final bool ok = await runNoteCheck(file, out);
      final String report = out.toString();
      expect(ok, isTrue, reason: report);
      expect(report, isNot(contains('NIEZGODNE')));
      for (final String line in [
        'OK       import do bazy w pamięci',
        'OK       kolejność notatek po imporcie: 0, 1, 2… bez dziur w każdym spotkaniu',
        'OK       import po usunięciu notatki odmawia (zmiany w aplikacji) i nic nie zmienia',
        'OK       import po usunięciu i „Cofnij” przechodzi, odcisk jak po pierwszym imporcie',
        'OK       import po dopisaniu notatki odmawia i nic nie zmienia',
        'OK       import po poprawkach odmawia i nic nie zmienia',
        'OK       kolejność notatek na koniec: bez dziur',
        'OK       plik kopii nietknięty',
      ]) {
        expect(report, contains(line));
      }
      expect(
        RegExp(
          r'„Cofnij” → ten sam odcisk co przed usunięciem: (\d+) z (\d+)',
        ).firstMatch(report)?.groups([1, 2]),
        isNotNull,
      );
      final Set<String> texts = {
        for (final String t in textsOf(copy))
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

  test('a file that is not a copy: refused, exit not OK', () async {
    final File file = File('${dir.path}/kopia.json')
      ..writeAsStringSync('{"nie": "kopia"}');
    final StringBuffer out = StringBuffer();
    expect(await runNoteCheck(file, out), isFalse);
    expect(out.toString(), contains('NIEZGODNE import do bazy w pamięci'));
  });
}
