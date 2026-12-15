import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// ISSUE-030: in the fixed texts of the screens a one-letter word ("a", "i", "o", "u", "w", "z", also capitalised) never
// stays at the end of a line — the space after it is a non-breaking one (U+00A0). The check reads the screens' source,
// whole lines rather than string literals only, so a text inside `${...}` (" (w tle)") counts too; the screens' code
// has no one-letter name followed by a word, so a hit is a text.

/// A one-letter word, an ordinary space and a word (or „ or a bracket): not inside a word, a number, a name or `${`.
final RegExp _orphan = RegExp(
  r'(?<![0-9A-Za-zĄĆĘŁŃÓŚŹŻąćęłńóśźż_$.{\\])[aiouwzAIOUWZ] (?=[A-Za-zĄĆĘŁŃÓŚŹŻąćęłńóśźż„(])',
);

/// The same word at the end of a literal whose sentence goes on in the next one: `'… bazy z '` + `'ostatnich …'`.
final RegExp _orphanAtEnd = RegExp(
  r"(?<![0-9A-Za-zĄĆĘŁŃÓŚŹŻąćęłńóśźż_$.{\\])[aiouwzAIOUWZ] '\s*$",
);

void main() {
  test(
    'the rule itself: a space after "w" is caught, a non-breaking one is not',
    () {
      expect(_orphan.hasMatch("'Kopia jest zapisana w Dysku'"), isTrue);
      expect(_orphan.hasMatch("'Odtwórz z kopii'"), isTrue);
      expect(_orphan.hasMatch("'W kopii'"), isTrue);
      expect(_orphan.hasMatch(r"x ? ' (w tle)' : ''"), isTrue);
      expect(_orphan.hasMatch("'Kopia jest zapisana w Dysku'"), isFalse);
      expect(_orphan.hasMatch("'dwa słowa'"), isFalse);
      expect(_orphan.hasMatch(r"'${a} b'"), isFalse);
      expect(_orphanAtEnd.hasMatch("    'stany bazy z '"), isTrue);
      expect(_orphanAtEnd.hasMatch("    'stany bazy z '"), isFalse);
    },
  );

  test(
    'no ordinary space after a one-letter word on the code lines of lib/app',
    () {
      final List<String> found = [];
      final List<File> files =
          Directory('lib/app')
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      expect(files, isNotEmpty);
      for (final File file in files) {
        final List<String> lines = file.readAsLinesSync();
        for (int i = 0; i < lines.length; i++) {
          if (lines[i].trimLeft().startsWith('//')) continue;
          if (_orphan.hasMatch(lines[i]) || _orphanAtEnd.hasMatch(lines[i])) {
            found.add('${file.path}:${i + 1}: ${lines[i].trim()}');
          }
        }
      }
      expect(found, isEmpty);
    },
  );
}
