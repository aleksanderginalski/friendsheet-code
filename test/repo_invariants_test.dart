import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// ISSUE-002: invariants of the repo that are expensive to break by accident.
const String _appId = 'com.friendsheet.journal';
const String _firstVersionId = 'com.friendsheet.app';

String _read(String path) =>
    // core.autocrlf may check a file out with CRLF on Windows.
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  test('only the Android platform exists (AC-1)', () {
    for (final String platform in ['ios', 'web', 'linux', 'macos', 'windows']) {
      expect(Directory(platform).existsSync(), isFalse, reason: platform);
    }
    expect(Directory('android').existsSync(), isTrue);
  });

  test('Flutter is pinned to 3.41.1 in pubspec.yaml (AC-1)', () {
    expect(
      RegExp(
        r'^  flutter: 3\.41\.1\s*$',
        multiLine: true,
      ).hasMatch(_read('pubspec.yaml')),
      isTrue,
    );
  });

  test(
    'application ID is $_appId (D1) — it must never change — and differs from the first version',
    () {
      final String gradle = _read('android/app/build.gradle.kts');
      expect(gradle, contains('namespace = "$_appId"'));
      expect(gradle, contains('applicationId = "$_appId"'));
      expect(gradle, isNot(contains('"$_firstVersionId"')));
      expect(
        File(
          'android/app/src/main/kotlin/com/friendsheet/journal/MainActivity.kt',
        ).existsSync(),
        isTrue,
      );
      expect(
        _read(
          'android/app/src/main/kotlin/com/friendsheet/journal/MainActivity.kt',
        ),
        startsWith('package $_appId\n'),
      );
    },
  );

  test(
    'the personal data block starts .gitignore, the Flutter defaults come below it, and the only '
    'exceptions are app images in Android resources (personal-data.md)',
    () {
      final String gitignore = _read('.gitignore');
      final int block = gitignore.indexOf('# --- Personal data');
      final int blockEnd = gitignore.indexOf(
        '# --- end of the personal data block ---',
      );
      final int flutterDefaults = gitignore.indexOf('# --- Flutter defaults');
      expect(block, 0);
      expect(blockEnd, greaterThan(block));
      expect(flutterDefaults, greaterThan(blockEnd));

      for (final String entry in [
        '*.db',
        '*.sqlite',
        '*.age',
        '*.tar',
        '*.zip',
        'friendsheet_export*.json',
        '*.csv',
        '*.jpg',
        '*.png',
        '*.heic',
        '*.jks',
        '*.keystore',
        'key.properties',
        'google-services.json',
        '/backups/',
        '/real-data/',
      ]) {
        final int at = gitignore.indexOf('\n$entry\n');
        expect(at, greaterThan(block), reason: entry);
        expect(at, lessThan(blockEnd), reason: '$entry inside the block');
      }

      final List<String> exceptions = [
        for (final String line in gitignore.split('\n'))
          if (line.startsWith('!')) line,
      ];
      expect(exceptions, isNotEmpty);
      for (final String line in exceptions) {
        expect(
          line,
          startsWith('!/android/app/src/main/res/'),
          reason: 'only app images may come back',
        );
      }
    },
  );

  test('no keystore inside the project tree', () {
    final List<String> keystores = Directory('.')
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .map((f) => f.path.replaceAll(r'\', '/'))
        .where(
          (p) =>
              !p.startsWith('./build/') &&
              !p.startsWith('./.dart_tool/') &&
              !p.startsWith('./.git/'),
        )
        .where((p) => p.endsWith('.jks') || p.endsWith('.keystore'))
        .toList();
    expect(keystores, isEmpty);
  });

  // AC-5: no INTERNET. The debug and profile manifests add it for the Flutter tools only; the release APK is
  // checked with aapt (Verification in ISSUE-002).
  test(
    'the main manifest asks for no permission at all, so no INTERNET (AC-5)',
    () {
      // Comments explain the rule and may name it; only the markup counts.
      final String manifest = _read(
        'android/app/src/main/AndroidManifest.xml',
      ).replaceAll(RegExp('<!--.*?-->', dotAll: true), '');
      expect(manifest, contains('<application'), reason: 'manifest parsed');
      expect(manifest, isNot(contains('<uses-permission')));
      expect(manifest, isNot(contains('android.permission.INTERNET')));
    },
  );
}
