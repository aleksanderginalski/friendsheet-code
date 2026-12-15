import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/backup/age/age.dart';
import 'package:friendsheet/backup/backup_archive.dart';

import '../../tool/backup_check.dart'
    show runFake, runMeasure, runVerify, runWrite;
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

  // ISSUE-007: with a TEST passphrase, `write` also writes the key file the restore screen asks for (the data gate D2
  // of ISSUE-007), and `fake` makes the made-up backup of 12 days for the emulator.
  test(
    'write with a test passphrase: the key file opens with it and holds the backup\'s key',
    () async {
      final Directory folder = Directory('${dir.path}/kopia-haslo');
      final StringBuffer out = StringBuffer();
      expect(
        await runWrite(copyFile(), folder, out, passphrase: 'testowe haslo'),
        isTrue,
      );
      final X25519Identity fromKey = await identityFromKeyFile(
        File('${folder.path}/$backupKeyFileName'),
        'testowe haslo',
      );
      final X25519Identity fromTest = X25519Identity.parse(
        File('${folder.path}/test-tozsamosc.txt').readAsLinesSync().singleWhere(
          (l) => l.startsWith('AGE-SECRET-KEY-1'),
        ),
      );
      expect(fromKey.recipient.encode(), fromTest.recipient.encode());
      expectNoValueOfTheCopy(out.toString());
    },
  );

  test(
    'fake: 12 days, the newest lost meetings the day before has, numbers only, nothing in the clear left',
    () async {
      final Directory folder = Directory('${dir.path}/fake');
      final StringBuffer out = StringBuffer();
      expect(
        await runFake(copyFile(), folder, 'testowe haslo', out),
        isTrue,
        reason: '$out',
      );
      expect(
        folder.listSync().map((e) => e.uri.pathSegments.last).toSet(),
        {backupFileName, backupKeyFileName},
        reason: 'no snapshot nor day state in the clear',
      );
      final Directory opened = Directory('${dir.path}/fake-otwarta');
      await openBackupFile(
        File('${folder.path}/$backupFileName'),
        await identityFromKeyFile(
          File('${folder.path}/$backupKeyFileName'),
          'testowe haslo',
        ),
        opened,
      );
      final BackupManifest manifest = manifestIn(opened);
      expect(manifest.history, hasLength(12));
      final List<String> lines = out
          .toString()
          .split('\n')
          .where((l) => l.contains(': spotkania '))
          .toList();
      expect(lines, hasLength(12));
      int meetings(String line) =>
          int.parse(RegExp(r'spotkania (\d+)').firstMatch(line)!.group(1)!);
      expect(meetings(lines.last), lessThan(meetings(lines[10])));
      expectNoValueOfTheCopy(out.toString());
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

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
