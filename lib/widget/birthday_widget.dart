import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/services.dart';

import '../data/database.dart';
import '../meetings/meeting_rules.dart' show calendarDay;
import '../meetings/search.dart';
import '../persons/birthday_calendar.dart';

// The birthdays on the phone's home screen (ISSUE-021; vault 05_DESIGN/widget-urodzin.md). The widget never opens the
// database: a second SQLite in the process would not see Dart's locks (https://www.sqlite.org/howtocorrupt.html, 2.3).
// The app writes the birthdays of the next three years to a private file next to the database, and `BirthdayWidget.kt`
// draws the day's ones from it, at midnight too, without starting the app.

/// The Android side: `WidgetChannel` in `BirthdayWidget.kt`.
abstract interface class HomeWidget {
  /// Draws the widget from the file again.
  Future<void> refresh();

  /// The person touched on the widget since the last call; null — none.
  Future<int?> takePerson();

  /// Called when a person was touched while the app runs; [takePerson] says who.
  void onPerson(void Function()? touched);
}

class PlatformHomeWidget implements HomeWidget {
  const PlatformHomeWidget();

  static const MethodChannel _channel = MethodChannel(
    'com.friendsheet.journal/widget',
  );

  @override
  Future<void> refresh() => _channel.invokeMethod<void>('refresh');

  @override
  Future<int?> takePerson() => _channel.invokeMethod<int>('takePerson');

  @override
  void onPerson(void Function()? touched) => _channel.setMethodCallHandler(
    touched == null
        ? null
        : (MethodCall call) async {
            if (call.method == 'personTouched') touched();
          },
  );
}

/// The file the widget reads, in the app's private directory [directory]. Not a part of the backup: it follows from
/// the database.
File birthdayWidgetFile(Directory directory) =>
    File('${directory.path}/birthday_widget.json');

/// Keeps the widget's file in step with the journal.
class BirthdayWidget {
  BirthdayWidget({
    required this.file,
    this.home = const PlatformHomeWidget(),
    this.clock = DateTime.now,
  });

  final File file;
  final HomeWidget home;
  final DateTime Function() clock;

  Future<void> _last = Future<void>.value();

  /// Writes the birthdays of [database] now and after every change of the people or their nicknames, until cancelled.
  StreamSubscription<Set<TableUpdate>> follow(FriendsheetDatabase database) {
    unawaited(write(database));
    return database
        .tableUpdates(
          TableUpdateQuery.onAllTables([database.persons, database.nicknames]),
        )
        .listen((_) => unawaited(write(database)));
  }

  /// Writes the file and draws the widget again. One write after another; never throws — without it the widget shows
  /// the birthdays written before, and the next start writes again.
  Future<void> write(FriendsheetDatabase database) => _last = _last.then((
    _,
  ) async {
    try {
      final String content = birthdayFileContent(
        birthdayCalendar(await readBirthdays(database), calendarDay(clock())),
      );
      // Whole or not at all: the widget may read at any moment.
      final File next = File('${file.path}.tmp');
      await next.writeAsString(content, flush: true);
      await next.rename(file.path);
      await home.refresh();
    } on Object {
      // See above.
    }
  });
}

/// The person touched on the widget, when the journal [db] still has them.
Future<int?> touchedPerson(HomeWidget home, FriendsheetDatabase db) async {
  final int? person = await home.takePerson();
  if (person == null) return null;
  final List<QueryRow> found = await db
      .customSelect(
        'SELECT 1 FROM persons WHERE id = ?1',
        variables: [Variable<int>(person)],
      )
      .get();
  return found.isEmpty ? null : person;
}

/// The people of [db] with their nicknames and birthdays.
Future<List<PersonBirthday>> readBirthdays(FriendsheetDatabase db) async {
  final Map<int, List<String>> nicknames = {};
  for (final QueryRow r
      in await db
          .customSelect(
            'SELECT person_id, content FROM nicknames ORDER BY person_id, position',
          )
          .get()) {
    nicknames
        .putIfAbsent(r.read<int>('person_id'), () => [])
        .add(r.read<String>('content'));
  }
  return [
    for (final QueryRow r
        in await db
            .customSelect(
              'SELECT id, first_name, last_name, birth_month, birth_day FROM persons ORDER BY id',
            )
            .get())
      PersonBirthday(
        person: PersonOption(
          id: r.read<int>('id'),
          firstName: r.read<String>('first_name'),
          lastName: r.readNullable<String>('last_name'),
          nicknames: nicknames[r.read<int>('id')] ?? const [],
        ),
        month: r.readNullable<int>('birth_month'),
        day: r.readNullable<int>('birth_day'),
      ),
  ];
}

/// What `BirthdayRules.kt` reads.
String birthdayFileContent(List<BirthdayDay> days) => jsonEncode({
  'version': 1,
  'birthdays': [
    for (final BirthdayDay d in days)
      {'person': d.person.id, 'name': d.name, 'day': d.day, 'date': d.date},
  ],
});
