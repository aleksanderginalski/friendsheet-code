import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/import_check.dart' show runImportCheck;
import '../support/fake_copy.dart';

// ISSUE-004: tool/import_check.dart runs on the real copy, so what it prints enters a session and the task's
// Verification — it must print numbers, never a value. Run here on the made-up copy.
void main() {
  late Directory dir;
  setUp(
    () async =>
        dir = await Directory.systemTemp.createTemp('friendsheet_check_'),
  );
  tearDown(() => dir.delete(recursive: true));

  Future<(bool, String)> check(Map<String, Object?> copy) async {
    final File file = File('${dir.path}/kopia.json')
      ..writeAsStringSync(jsonEncode(copy));
    final StringBuffer out = StringBuffer();
    final bool ok = await runImportCheck(file, out);
    return (ok, out.toString());
  }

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
    'the fake copy: everything agrees, and the output holds not one text of the copy',
    () async {
      final Map<String, Object?> copy = fakeCopy();
      final (bool ok, String out) = await check(copy);
      expect(ok, isTrue, reason: out);
      expect(out, contains('OK       porównanie pole po polu: 0 różnic'));
      expect(
        out,
        contains('OK       drugi import tego samego pliku: ten sam odcisk'),
      );
      expect(out, contains('OK       plik kopii nietknięty'));
      expect(out, contains('spotkania bez uczestników: 2 | 2'));
      expect(out, contains('dni spotkań: 2006-03-21 → 2027-04-17'));
      final Set<String> texts = {
        for (final String t in textsOf(copy))
          // Dates of the envelope and of Firestore metadata are not data of the author; everything else must not show.
          if (!RegExp(r'^\d{4}-\d\d-\d\dT').hasMatch(t) && t.length > 3) t,
      };
      expect(texts, isNotEmpty);
      for (final String t in texts) {
        expect(out, isNot(contains(t)), reason: 'printed a value of the copy');
      }
    },
  );

  test(
    'a broken copy: refused, with the problem told and nothing more',
    () async {
      final Map<String, Object?> copy = fakeCopy();
      data(copy, 'meetings', meetingId(1))['location'] = 'Wymyślone miejsce';
      final (bool ok, String out) = await check(copy);
      expect(ok, isFalse);
      expect(out, contains('spotkanie: nieznane pole data.location'));
      expect(out, isNot(contains('Wymyślone miejsce')));
    },
  );
}
