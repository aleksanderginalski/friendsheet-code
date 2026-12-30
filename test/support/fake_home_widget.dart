import 'package:friendsheet/widget/birthday_widget.dart';

/// The home screen without Android (ISSUE-021): counts the drawings and hands over a touched person.
class FakeHomeWidget implements HomeWidget {
  int drawn = 0;

  /// Fails to draw, as a phone without the native side does.
  bool broken = false;
  int? _person;
  void Function()? _touched;

  /// Whether the app listens.
  bool get listened => _touched != null;

  /// A touch on [person] while the app runs.
  void touch(int person) {
    _person = person;
    _touched?.call();
  }

  @override
  Future<void> refresh() async {
    if (broken) throw StateError('no widget');
    drawn++;
  }

  @override
  Future<int?> takePerson() async {
    final int? person = _person;
    _person = null;
    return person;
  }

  @override
  void onPerson(void Function()? touched) => _touched = touched;
}
