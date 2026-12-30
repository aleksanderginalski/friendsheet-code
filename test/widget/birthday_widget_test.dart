import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/persons/birthday_calendar.dart';
import 'package:friendsheet/persons/person_writer.dart';
import 'package:friendsheet/widget/birthday_widget.dart';

import '../support/database_helpers.dart';
import '../support/fake_copy.dart';
import '../support/fake_home_widget.dart';

// ISSUE-021: the file the home screen reads follows the journal. Only made-up people.

void main() {
  late Directory dir;
  late FriendsheetDatabase db;
  late FakeHomeWidget home;
  late BirthdayWidget widget;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('friendsheet_widget_');
    db = memoryDatabase();
    home = FakeHomeWidget();
    widget = BirthdayWidget(
      file: birthdayWidgetFile(dir),
      home: home,
      clock: () => DateTime(2026, 12, 30, 23, 59),
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  /// "name, date" of the birthdays from today to a week ahead.
  List<String> written() {
    final Object? content = jsonDecode(widget.file.readAsStringSync());
    final int today = epochDay('2026-12-30');
    return [
      for (final Object? row
          in (content! as Map<String, Object?>)['birthdays']! as List<Object?>)
        if (row case {
          'person': int _,
          'name': final String name,
          'day': final int day,
          'date': final String date,
        } when day - today <= 7)
          '$name, $date',
    ];
  }

  /// The changes reach the stream after the transaction, the file after them.
  Future<void> followed() async {
    await pumpEventQueue();
    await widget.write(db);
  }

  Future<int> person(String first, {String? nickname}) => addPerson(
    db,
    firstName: first,
    lastName: 'Testowska',
    nickname: nickname,
  );

  test('what Android reads: the person, the name, the day, the date', () async {
    final int id = await person('Testyna');
    await setBirthday(db, id, 1, 2);
    await widget.write(db);
    final Map<String, Object?> content =
        jsonDecode(widget.file.readAsStringSync()) as Map<String, Object?>;
    expect(content.keys, ['version', 'birthdays']);
    expect((content['birthdays']! as List<Object?>).first, {
      'person': id,
      'name': 'Testyna Testowska',
      'day': epochDay('2027-01-02'),
      'date': '2\u00a0stycznia',
    });
    expect(home.drawn, 1);
  });

  test('follows a birthday set, changed and deleted, a new name, a nickname of '
      'a twin, a person deleted and brought back', () async {
    final subscription = widget.follow(db);
    final int id = await person('Testyna');
    await followed();
    expect(written(), isEmpty);

    // From here on nothing but the change itself writes the file.
    Future<void> after(Future<Object?> change, List<String> expected) async {
      final int before = home.drawn;
      await change;
      for (int i = 0; i < 200 && home.drawn == before; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(home.drawn, greaterThan(before), reason: 'the widget drawn');
      // Two tables in one transaction may write twice.
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect([
        for (final String s in written()) s.replaceAll('\u00a0', ' '),
      ], expected);
    }

    await after(setBirthday(db, id, 1, 2), ['Testyna Testowska, 2 stycznia']);
    await after(setBirthday(db, id, 12, 31), ['Testyna Testowska, 31 grudnia']);
    await after(
      renamePerson(db, id, firstName: 'Figlina', lastName: 'Testowska'),
      ['Figlina Testowska, 31 grudnia'],
    );
    await after(addNickname(db, id, 'Figa'), ['Figlina Testowska, 31 grudnia']);
    await after(person('Figlina', nickname: 'Druga'), [
      'Figlina Testowska (Figa), 31 grudnia',
    ]);
    final BirthdaySnapshot birthday = await deleteBirthday(db, id);
    await followed();
    expect(written(), isEmpty);
    await after(restoreBirthday(db, birthday), [
      'Figlina Testowska (Figa), 31 grudnia',
    ]);
    late PersonSnapshot deleted;
    await after(deletePerson(db, id).then((s) => deleted = s), []);
    await after(restorePerson(db, deleted), [
      'Figlina Testowska (Figa), 31 grudnia',
    ]);
    await subscription.cancel();
  });

  test('the import of the first version\'s copy reaches the widget', () async {
    final subscription = widget.follow(db);
    await widget.write(db);
    final int before = home.drawn;
    await importCopy(db, fakeCopy());
    await followed();
    expect(home.drawn, greaterThan(before + 1), reason: 'the import itself');
    final List<Object?> all =
        (jsonDecode(widget.file.readAsStringSync())
                as Map<String, Object?>)['birthdays']!
            as List<Object?>;
    final int withBirthday =
        (await rows(
              db,
              'SELECT COUNT(*) AS n FROM persons WHERE birth_month IS NOT NULL',
            )).single['n']!
            as int;
    expect(withBirthday, greaterThan(0));
    expect({
      for (final Object? r in all) (r! as Map<String, Object?>)['person'],
    }, hasLength(withBirthday));
    await subscription.cancel();
  });

  test('a phone that cannot draw, a directory gone: the app goes on', () async {
    home.broken = true;
    await widget.write(db);
    expect(widget.file.existsSync(), isTrue);
    final BirthdayWidget nowhere = BirthdayWidget(
      file: File('${dir.path}/nie-ma/birthday_widget.json'),
      home: home,
    );
    await nowhere.write(db);
    expect(nowhere.file.existsSync(), isFalse);
  });

  test('no half-written file is left beside', () async {
    await widget.write(db);
    expect(
      [
        for (final FileSystemEntity e in dir.listSync())
          e.uri.pathSegments.last,
      ],
      ['birthday_widget.json'],
    );
  });
}
