import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/backup/age/age.dart';
import 'package:friendsheet/backup/backup_archive.dart';

import '../../tool/backup_check.dart' show runMeasure, runVerify, runWrite;
import '../support/backup_fakes.dart';
import '../support/fake_copy.dart';

// ISSUE-006, the data gate (decision D2 = a): tool/backup_check.dart runs on the real copy, so what it prints enters a
// session and the task's Verification — numbers, never a value. Here on the made-up copy: write a backup with a test
// key, open it as a PC does, verify it, and catch a changed byte.
void main() {
  late Directory dir;
  setUp(
    () async =>
        dir = await Directory.systemTemp.createTemp('friendsheet_bcheck_'),
  );
  tearDown(() => dir.delete(recursive: true));

  File copyFile() =>
      File('${dir.path}/kopia.json')..writeAsStringSync(jsonEncode(fakeCopy()));

  List<String> textsOf(Object? node) => switch (node) {
    final String s => [s],
    final Map<String, Object?> m => [
      for (final Object? v in m.values) ...textsOf(v),
    ],
    final List<Object?> l => [for (final Object? v in l) ...textsOf(v)],
    _ => const [],
  };

  void expectNoValueOfTheCopy(String out) {
    for (final String t in textsOf(fakeCopy())) {
      if (RegExp(r'^\d{4}-\d\d-\d\dT').hasMatch(t) || t.length <= 3) continue;
      expect(out, isNot(contains(t)), reason: 'printed a value of the copy');
    }
  }

  Future<Directory> writeAndOpen(StringBuffer out) async {
    final Directory folder = Directory('${dir.path}/kopia');
    expect(await runWrite(copyFile(), folder, out), isTrue, reason: '$out');
    final X25519Identity identity = X25519Identity.parse(
      File(
        '${folder.path}/test-tozsamosc.txt',
      ).readAsLinesSync().singleWhere((l) => l.startsWith('AGE-SECRET-KEY-1')),
    );
    final Directory opened = Directory('${dir.path}/rozpakowana');
    await openBackupFile(
      File('${folder.path}/$backupFileName'),
      identity,
      opened,
    );
    expect(
      File('${folder.path}/$backupDatabaseName').existsSync(),
      isFalse,
      reason: 'the snapshot in the clear is deleted',
    );
    return opened;
  }

  test(
    'write → open → verify: everything agrees, and no value of the copy is printed',
    () async {
      final StringBuffer out = StringBuffer();
      final Directory opened = await writeAndOpen(out);
      expect(await runVerify(opened, out), isTrue, reason: '$out');
      final String text = out.toString();
      expect(text, contains('OK       odcisk w manifeście = odcisk migawki'));
      expect(text, contains('OK       rozmiar i SHA-256: 2 z 2'));
      expect(text, contains('OK       liczby wierszy = manifest'));
      expect(text, contains('OK       odcisk = manifest'));
      expect(text, contains('integrity_check'));
      expect(text, isNot(contains('NIEZGODNE')));
      expectNoValueOfTheCopy(text);
    },
  );

  test('a changed byte in a day state: NIEZGODNE', () async {
    final StringBuffer out = StringBuffer();
    final Directory opened = await writeAndOpen(out);
    final File state = Directory(
      '${opened.path}/history',
    ).listSync().whereType<File>().single;
    final List<int> bytes = state.readAsBytesSync();
    bytes[bytes.length ~/ 2] ^= 0xff;
    state.writeAsBytesSync(bytes);
    final StringBuffer verify = StringBuffer();
    expect(await runVerify(opened, verify), isFalse);
    expect(verify.toString(), contains('NIEZGODNE rozmiar i SHA-256: 1 z 2'));
  });

  test('a file missing from the archive: NIEZGODNE', () async {
    final Directory opened = await writeAndOpen(StringBuffer());
    Directory('${opened.path}/history').deleteSync(recursive: true);
    final StringBuffer verify = StringBuffer();
    expect(await runVerify(opened, verify), isFalse);
    expect(verify.toString(), contains('NIEZGODNE pliki = manifest'));
  });

  test('measure: the 50 MB threshold, numbers only', () async {
    final StringBuffer out = StringBuffer();
    expect(
      await runMeasure(copyFile(), Directory('${dir.path}/pomiar'), out),
      isTrue,
    );
    expect(out.toString(), contains('kopia z 31 stanami'));
    expect(out.toString(), contains('OK       próg 50 MB'));
    expect(File('${dir.path}/pomiar/pomiar.db').existsSync(), isFalse);
    expectNoValueOfTheCopy(out.toString());
  });
}
