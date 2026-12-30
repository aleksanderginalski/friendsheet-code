import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/app/theme.dart';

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
    'exceptions are app images in Android resources and README screenshots (personal-data.md, ISSUE-034)',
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
      // ISSUE-034 (D3 = G2): README screenshots come back in one folder, PNG only, no subfolders; the guard in
      // friendsheet-agents also checks the size. Every other exception is an app image.
      expect(
        exceptions.where((line) => !line.startsWith('!/android/')),
        ['!/docs/screenshots/*.png'],
        reason: 'besides app images, only the README screenshots may come back',
      );
      for (final String line in exceptions.where(
        (line) => line.startsWith('!/android/'),
      )) {
        expect(
          line,
          startsWith('!/android/app/src/main/res/'),
          reason: 'only app images may come back',
        );
      }
      // The exceptions sit below the block, so they win over it.
      for (final String line in exceptions) {
        expect(gitignore.indexOf(line), greaterThan(blockEnd), reason: line);
      }
    },
  );

  // ISSUE-008 (and ISSUE-002's note): the window behind the first Flutter frame and the launch screen have the theme's
  // background in both modes, so a dark start does not flash white or black.
  test(
    'the Android window and launch screen take the theme background, light and dark',
    () {
      String hex(Color c) =>
          '#${c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';
      const String res = 'android/app/src/main/res';
      for (final (String dir, FriendsheetPalette p) in [
        ('values', FriendsheetPalette.light),
        ('values-night', FriendsheetPalette.dark),
      ]) {
        final Match? colour = RegExp(
          r'<color name="window_background">(#[0-9A-Fa-f]{8})</color>',
        ).firstMatch(_read('$res/$dir/colors.xml'));
        expect(colour, isNotNull, reason: '$dir/colors.xml');
        expect(colour!.group(1)!.toUpperCase(), hex(p.background), reason: dir);
        final String styles = _read('$res/$dir/styles.xml');
        expect(
          styles,
          contains(
            '<item name="android:windowBackground">@color/window_background</item>',
          ),
          reason: '$dir/styles.xml → NormalTheme',
        );
        expect(
          styles,
          contains(
            '<item name="android:windowBackground">@drawable/launch_background</item>',
          ),
          reason: '$dir/styles.xml → LaunchTheme',
        );
      }
      for (final String drawable in ['drawable', 'drawable-v21']) {
        expect(
          _read('$res/$drawable/launch_background.xml'),
          contains('android:drawable="@color/window_background"'),
          reason: drawable,
        );
      }
    },
  );

  // ISSUE-021: the launcher draws the birthdays' widget from Android resources, so its colours, its words and its
  // privacy live outside Dart.
  group('the birthdays\' widget', () {
    const String res = 'android/app/src/main/res';
    String hex(Color c) =>
        '#${c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';
    Map<String, String> colours(String dir) => {
      for (final Match m in RegExp(
        '<color name="([a-z0-9_]+)">(#[0-9A-Fa-f]{8})</color>',
      ).allMatches(_read('$res/$dir/colors.xml')))
        m.group(1)!: m.group(2)!.toUpperCase(),
    };

    test('takes the colours of the theme, light and dark', () {
      for (final (String dir, FriendsheetPalette p) in [
        ('values', FriendsheetPalette.light),
        ('values-night', FriendsheetPalette.dark),
      ]) {
        final Map<String, String> found = colours(dir);
        expect(found, {
          for (final String name in found.keys)
            if (name.startsWith('widget_disc_')) name: found[name],
          'window_background': hex(p.background),
          'widget_text': hex(p.text),
          'widget_text_muted': hex(p.textMuted),
          'widget_primary': hex(p.primary),
          'widget_outline': hex(p.outline),
          'widget_tile_border': hex(p.tileBorder),
          'widget_tile_lip': hex(p.tileLip),
        }, reason: dir);
      }
      expect([
        for (final MapEntry<String, String> c in colours('values').entries)
          if (c.key.startsWith('widget_disc_')) c.value,
      ], FriendsheetPalette.discs.map(hex));
      final String kotlin = _read(
        'android/app/src/main/kotlin/com/friendsheet/journal/BirthdayWidget.kt',
      );
      expect(
        [
          for (final Match m in RegExp(
            r'R\.drawable\.widget_disc_(\d)',
          ).allMatches(kotlin))
            int.parse(m.group(1)!),
        ],
        [for (int i = 0; i < FriendsheetPalette.discs.length; i++) i],
      );
    });

    test('says nothing with an ordinary space after a one-letter word', () {
      final String strings = _read(
        '$res/values/strings.xml',
      ).replaceAll(RegExp('<!--.*?-->', dotAll: true), '');
      expect(
        RegExp(
          r'(^|[\s>;,.„(])[aiouwzAIOUWZ] ',
          multiLine: true,
        ).allMatches(strings).map((m) => m.group(0)),
        isEmpty,
      );
    });

    test('is closed to other apps and stays off the lock screen', () {
      final String manifest = _read('android/app/src/main/AndroidManifest.xml');
      for (final String part in ['.BirthdayWidget', '.WidgetTouch']) {
        expect(
          manifest,
          matches(
            RegExp(
              'android:name="${RegExp.escape(part)}"\\s+android:exported="false"',
            ),
          ),
          reason: part,
        );
      }
      final String usual = _read('$res/xml/birthday_widget.xml');
      final String android16 = _read('$res/xml-v36/birthday_widget.xml');
      expect(usual, contains('android:widgetCategory="home_screen"'));
      expect(
        android16,
        contains('android:widgetCategory="home_screen|not_keyguard"'),
      );
      // Two files of one widget: only the category (and the comment about it) may differ.
      String same(String xml) => xml
          .replaceAll(RegExp('<!--.*?-->', dotAll: true), '')
          .replaceAll('|not_keyguard', '');
      expect(same(android16), same(usual));
    });
  });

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

  // ISSUE-006 (vault ADR-004): Android's own cloud backup and device-to-device transfer carry none of the app's data —
  // allowBackup="false" alone does not stop D2D on Android 12+, hence the rules, every domain excluded in both.
  test(
    'Android\'s own backup is off: allowBackup="false" and rules that exclude every domain in both sections',
    () {
      final String manifest = _read(
        'android/app/src/main/AndroidManifest.xml',
      ).replaceAll(RegExp('<!--.*?-->', dotAll: true), '');
      expect(manifest, contains('android:allowBackup="false"'));
      expect(
        manifest,
        contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
      );
      final String rules = _read(
        'android/app/src/main/res/xml/data_extraction_rules.xml',
      ).replaceAll(RegExp('<!--.*?-->', dotAll: true), '');
      const List<String> domains = [
        'root',
        'file',
        'database',
        'sharedpref',
        'external',
        'device_root',
        'device_file',
        'device_database',
        'device_sharedpref',
      ];
      for (final String section in ['cloud-backup', 'device-transfer']) {
        final String body = RegExp(
          '<$section>(.*?)</$section>',
          dotAll: true,
        ).firstMatch(rules)!.group(1)!;
        expect(body, isNot(contains('<include')), reason: section);
        for (final String domain in domains) {
          expect(
            body,
            contains('<exclude domain="$domain" path="." />'),
            reason: '$section: $domain',
          );
        }
      }
    },
  );

  // ISSUE-016 (warunek 9): the statistics only read — no write of any kind in lib/stats/.
  test('the statistics have no way to write to the database', () {
    final List<File> files = Directory('lib/stats')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    expect(files, isNotEmpty);
    for (final File f in files) {
      final String code = _read(f.path);
      for (final String write in [
        '.into(',
        '.update(',
        '.delete(',
        'customStatement',
        'customUpdate',
        'customInsert',
        'transaction(',
        'batch(',
        RegExp(r'\b(INSERT|UPDATE|DELETE|REPLACE|DROP|ALTER|CREATE)\b').pattern,
      ]) {
        final bool found = write.startsWith(r'\b')
            ? RegExp(write).hasMatch(code)
            : code.contains(write);
        expect(found, isFalse, reason: '${f.path}: $write');
      }
    }
  });

  // ISSUE-006: the backup's crypto is pinned exactly, like Grobing's — a new version is a reviewed change, gated by
  // the official age vectors and CLI, never a `pub upgrade`.
  test('the backup\'s crypto packages are pinned exactly', () {
    final String pubspec = _read('pubspec.yaml');
    expect(pubspec, contains('\n  cryptography: 2.9.0\n'));
    expect(pubspec, contains('\n  pointycastle: 4.0.0\n'));
  });
}
