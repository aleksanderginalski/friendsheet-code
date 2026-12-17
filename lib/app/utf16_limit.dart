import 'package:flutter/services.dart';

/// A name's limit counted like the import and the first version — UTF-16 code units — so a name the screen takes is
/// one the write path takes (Flutter's own limit counts characters, and an emoji is two units). A meeting's name
/// (nowe-spotkanie.md #10) and a group's (grupa.md #G8).
class Utf16LengthLimit extends TextInputFormatter {
  const Utf16LengthLimit(this.max);

  final int max;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => newValue.text.length <= max ? newValue : oldValue;
}
