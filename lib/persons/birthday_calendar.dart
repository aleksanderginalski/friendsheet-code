import '../meetings/search.dart';
import 'person_rules.dart';

// The birthdays of the home-screen widget (ISSUE-021; vault 05_DESIGN/widget-urodzin.md) as days of a calendar — pure
// functions, without Flutter. The rules of dates stay here, in one place; Android only counts the days to each of them
// (BirthdayRules.kt).

/// A person of the journal with their birthday — both parts or neither.
class PersonBirthday {
  const PersonBirthday({
    required this.person,
    required this.month,
    required this.day,
  });

  final PersonOption person;
  final int? month;
  final int? day;
}

/// One person's birthday on one day, ready to show.
class BirthdayDay {
  const BirthdayDay({
    required this.person,
    required this.name,
    required this.day,
    required this.date,
  });

  final PersonOption person;

  /// The full name; a nickname in brackets where someone else has the same one.
  final String name;

  /// Days since 1 January 1970, as the widget counts them.
  final int day;

  /// "30 grudnia"; "1 marca (z 29 lutego)" in a year without 29 February.
  final String date;
}

/// The day [day] (`YYYY-MM-DD`) as days since 1 January 1970.
int epochDay(String day) =>
    _utc(day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;

DateTime _utc(String day) => DateTime.utc(
  int.parse(day.substring(0, 4)),
  int.parse(day.substring(5, 7)),
  int.parse(day.substring(8, 10)),
);

/// The birthdays of [everyone] on the days from [back] days before [today] to [years] years after it, by the day, and
/// on one day in the order of the people's list. The widget lives on them until the app writes the next ones, so they
/// reach far: an app not opened for months still reminds.
List<BirthdayDay> birthdayCalendar(
  List<PersonBirthday> everyone,
  String today, {
  int back = 10,
  int years = 3,
}) {
  final DateTime t = _utc(today);
  final DateTime first = t.subtract(Duration(days: back));
  final DateTime last = DateTime.utc(t.year + years, t.month, t.day);
  final List<PersonOption> people = [for (final p in everyone) p.person];
  final List<BirthdayDay> days = [
    for (final PersonBirthday p in everyone)
      if (p.month case final int month)
        if (p.day case final int day)
          for (int year = first.year; year <= last.year; year++)
            // DateTime rolls 29 February of a common year over to 1 March, as daysUntilBirthday does.
            if (DateTime.utc(year, month, day) case final DateTime on
                when !on.isBefore(first) && !on.isAfter(last))
              BirthdayDay(
                person: p.person,
                name: _nameIn(p.person, people),
                day: on.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay,
                date: on.month == month
                    ? birthdayText(month, day)
                    : '${birthdayText(on.month, on.day)} (z\u00a0${birthdayText(month, day)})',
              ),
  ];
  return days..sort((a, b) {
    final int byDay = a.day.compareTo(b.day);
    return byDay != 0 ? byDay : comparePeople(a.person, b.person);
  });
}

String _nameIn(PersonOption person, List<PersonOption> everyone) {
  final String name = person.fullName.trim();
  return person.nicknames.isNotEmpty && hasNameTwin(person, everyone)
      ? '$name (${person.nicknames.first.trim()})'
      : name;
}
