import 'package:flutter_test/flutter_test.dart';

import '../../tool/copy_shape.dart' show describeShape;

// ISSUE-003: the shape tool runs on the real copy, so what it prints may enter a session — it must print no value.
// The copy below is made up, in the shape of the first version's backup (names from "Wymyśl-", "Testow-", "Zmyśl-").
Map<String, Object?> _timestamp(int seconds) => {
  '__time__': '2026-12-14T20:53:42.123456Z',
  'seconds': seconds,
  'nanoseconds': 123456000,
};

final Map<String, Object?> _copy = {
  'project': 'testowy-projekt',
  'startedAt': '2026-12-14T20:50:00Z',
  'counts': {'users/*/meetings/*': 2, 'users/*/persons/*': 1},
  'user': {
    'path': 'users/TestowyUzytkownik0001',
    'data': {'onboardingCompletedAt': _timestamp(1765745622)},
    'collections': {
      'persons': [
        {
          'path': 'users/TestowyUzytkownik0001/persons/TestowaOsoba00000001',
          'exists': true,
          'data': {
            'firstName': 'Wymyślona',
            'lastName': 'Testowska',
            'nicknames': ['Zmyślka'],
            'birthDayMonth': '07-15',
            'createdAt': _timestamp(1700000000),
          },
          'collections': {
            'catch_up_topics': [
              {
                'path':
                    'users/x/persons/TestowaOsoba00000001/catch_up_topics/TestowyTemat00000001',
                'data': {
                  'text': 'Wymyślony temat do rozmowy',
                  'isArchived': false,
                },
              },
            ],
          },
        },
      ],
      'meetings': [
        {
          'path': 'users/x/meetings/TestoweSpotkanie0001',
          'data': {
            'name': 'Wymyślone spotkanie',
            'notes': ['Testowa notatka 🎉', 'Zmyślona druga'],
            'participantIds': ['TestowaOsoba00000001'],
            'date': _timestamp(1765670400),
          },
        },
        {
          'path': 'users/x/meetings/TestoweSpotkanie0002',
          'data': {
            'name': 'Testowe bez notatek',
            'participantIds': <Object?>[],
          },
        },
      ],
      // A map keyed by data, and a single key that is not a field name.
      'byId': {'TestowaOsoba00000001': 1, 'TestowaOsoba00000002': 2},
      'odd': {'Wymyślona Testowska': true, 'kind': 'testowy'},
    },
  },
};

Iterable<String> _strings(Object? node) sync* {
  if (node is String) {
    yield node;
  } else if (node is Map<String, Object?>) {
    for (final MapEntry<String, Object?> e in node.entries) {
      yield e.key;
      yield* _strings(e.value);
    }
  } else if (node is List<Object?>) {
    for (final Object? item in node) {
      yield* _strings(item);
    }
  }
}

void main() {
  final List<String> lines = describeShape(_copy);
  final String output = lines.join('\n');

  test('prints no string value of the copy, and no key that is data', () {
    final Set<String> fieldNames = {
      for (final String line in lines)
        for (final String part
            in line.split(' ').first.split(RegExp(r'[.\[\]$]')))
          if (part.isNotEmpty) part,
    };
    for (final String s in _strings(_copy).toSet()) {
      if (fieldNames.contains(s)) continue; // a field name, printed on purpose
      expect(output, isNot(contains(s)), reason: 'value or data key printed');
    }
    // No number of the copy either: only counts the tool works out itself.
    expect(output, isNot(contains('1765745622')));
    expect(output, isNot(contains('07-15')));
  });

  test('prints every field path with its types and counts', () {
    expect(
      lines,
      containsAll(<Matcher>[
        startsWith(
          r'$.user.collections.persons[].data.firstName  string=1  present 1/1',
        ),
        startsWith(r'$.user.collections.persons[].data.nicknames  list=1'),
        startsWith(
          r'$.user.collections.persons[].collections.catch_up_topics[].data.isArchived  bool=1',
        ),
        startsWith(
          r'$.user.collections.meetings[].data.date.seconds  int=1  present 1/1',
        ),
        startsWith(
          r'$.user.collections.meetings[].data.date.__time__  string=1',
        ),
        startsWith(
          r'$.user.collections.meetings[].data.notes  list=1  present 1/2',
        ),
        startsWith(r'$.user.data.onboardingCompletedAt  object=1'),
      ]),
    );
    expect(
      lines,
      contains(
        r'$.user.collections.meetings[].data.participantIds  list=2  present 2/2  '
        'lists 2, length min 0 median 1 max 1, empty 1',
      ),
    );
  });

  test('masks a map keyed by data as <*> and a single odd key as <?>', () {
    expect(lines, contains(startsWith(r'$.counts.<*>  int=2  present 2/1')));
    expect(lines, contains(startsWith(r'$.user.collections.byId.<*>  int=2')));
    expect(lines, contains(startsWith(r'$.user.collections.odd.<?>  bool=1')));
    expect(
      lines,
      contains(startsWith(r'$.user.collections.odd.kind  string=1')),
    );
  });

  test('the same copy gives the same lines, sorted', () {
    expect(describeShape(_copy), lines);
    expect([...lines]..sort(), lines);
  });
}
