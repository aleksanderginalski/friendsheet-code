import 'package:flutter/material.dart';

// The pieces "Stan danych" (ISSUE-005) and "Odtwórz z kopii" (ISSUE-007) share — moved out of data_state_screen.dart
// in ISSUE-007 unchanged, except that the counts table names its two columns instead of "w pliku" / "w aplikacji".

String _two(int v) => v.toString().padLeft(2, '0');

/// `RRRR-MM-DD GG:MM` in the phone's time.
String formatLocal(DateTime time) {
  final DateTime t = time.toLocal();
  return '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}';
}

/// "dziś", "wczoraj" or "N dni temu", by the phone's calendar.
String daysAgo(DateTime last, DateTime now) {
  final DateTime a = last.toLocal();
  final DateTime b = now.toLocal();
  final int days = DateTime.utc(
    b.year,
    b.month,
    b.day,
  ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  return switch (days) {
    <= 0 => 'dziś',
    1 => 'wczoraj',
    _ => '$days dni temu',
  };
}

/// The width [text] takes in one line with [style] at the phone's text size.
double textWidth(BuildContext context, String text, TextStyle? style) {
  final TextPainter painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final double width = painter.width;
  painter.dispose();
  return width;
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

/// A label on the left, its value on the right; at large text both wrap, each in its half.
class LabelValueRow extends StatelessWidget {
  const LabelValueRow({
    super.key,
    required this.label,
    required this.value,
    this.monospace = false,
  });

  final String label;
  final String value;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Text labelText = Text(
      label,
      style: theme.textTheme.bodyLarge?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    final TextStyle? valueStyle = theme.textTheme.bodyLarge?.copyWith(
      color: theme.colorScheme.onSurface,
      fontFamily: monospace ? 'monospace' : null,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final Text valueText = Text(
      value,
      textAlign: TextAlign.end,
      style: valueStyle,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // The value keeps its own width at the right edge, up to 60 % of the row; the label takes the rest.
          if (textWidth(context, value, valueStyle) <=
              constraints.maxWidth * 0.6) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: labelText),
                const SizedBox(width: 12),
                valueText,
              ],
            );
          }
          // Wider than that (the fingerprint at large text): under the label, in one line where the row allows —
          // a fingerprint is compared sign by sign, so it must not break at a random place (review U1).
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [labelText, valueText],
          );
        },
      ),
    );
  }
}

/// Numbers of two sources side by side, a row per label: "w pliku" next to "w aplikacji" after an import (ISSUE-005),
/// "w kopii" next to "w telefonie" before a restore (ISSUE-007). A row that differs carries ≠ when [markDifferences].
///
/// A table of three columns while the longest word of a label fits beside the two number columns; at large text
/// (measured, not guessed) each row instead puts its label on a line of its own and the two numbers under it, so no
/// word breaks in the middle.
class CountsTable extends StatelessWidget {
  const CountsTable({
    super.key,
    required this.labels,
    required this.left,
    required this.right,
    required this.leftName,
    required this.rightName,
    required this.color,
    this.rightHeader,
    this.markDifferences = true,
  });

  final List<String> labels;
  final Map<String, int> left;

  /// A missing number shows as "—" (a phone whose data could not be read).
  final Map<String, int?> right;

  /// The columns' names, also used in the stacked layout ("w pliku 48 · w aplikacji 48").
  final String leftName;
  final String rightName;

  /// The right column's header when it says more than [rightName] ("w aplikacji\n(bez zmian)").
  final String? rightHeader;
  final bool markDifferences;

  /// The panel's text colour: on a refusal `onErrorContainer`, like the rest of the panel (review U3).
  final Color color;

  static const double _gap = 12;

  /// [text] with non-breaking spaces, so it never splits across lines.
  static String _together(String text) => text.replaceAll(' ', ' ');

  bool _differs(String label) =>
      markDifferences && right[label] != null && left[label] != right[label];

  String _rightValue(String label) {
    final int? value = right[label];
    if (value == null) return '—';
    return _differs(label) ? '≠ $value' : '$value';
  }

  @override
  Widget build(BuildContext context) {
    final TextStyle? style = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    double width(String text, {bool bold = false}) => text
        .split('\n')
        .map(
          (line) => textWidth(
            context,
            line,
            bold ? style?.copyWith(fontWeight: FontWeight.w600) : style,
          ),
        )
        .fold(0.0, (a, b) => a > b ? a : b);
    double column(String header, Iterable<String> values) => [
      width(header),
      for (final String v in values) width(v, bold: true),
    ].fold(0.0, (a, b) => a > b ? a : b);

    final double numbers =
        column(leftName, labels.map((l) => '${left[l]}')) +
        column(rightHeader ?? rightName, labels.map(_rightValue)) +
        2 * _gap;
    final double longestWord = [
      for (final String label in labels)
        for (final String word in label.split(' ')) width(word),
    ].fold(0.0, (a, b) => a > b ? a : b);

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: LayoutBuilder(
        builder: (context, constraints) =>
            constraints.maxWidth - numbers >= longestWord
            ? _table(context, style)
            : _stacked(context, style),
      ),
    );
  }

  Widget _stacked(BuildContext context, TextStyle? style) {
    final Color line = Theme.of(context).colorScheme.outlineVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final String label in labels)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: line)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(label, style: style),
                // No break inside "w pliku X" nor "w aplikacji ≠ Y": a line breaks only between them (review U2).
                Text(
                  '${_together('$leftName ${left[label]}')} · '
                  '${_together('$rightName ${_rightValue(label)}')}',
                  textAlign: TextAlign.end,
                  style: _differs(label)
                      ? style?.copyWith(fontWeight: FontWeight.w600)
                      : style,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _table(BuildContext context, TextStyle? style) {
    final Color line = Theme.of(context).colorScheme.outlineVariant;
    Widget cell(String text, {bool end = true, bool bold = false}) => Padding(
      padding: EdgeInsets.fromLTRB(end ? _gap : 0, 4, 0, 4),
      child: Text(
        text,
        textAlign: end ? TextAlign.end : TextAlign.start,
        style: bold ? style?.copyWith(fontWeight: FontWeight.w600) : style,
      ),
    );
    return Table(
      columnWidths: const {
        0: FlexColumnWidth(),
        1: IntrinsicColumnWidth(),
        2: IntrinsicColumnWidth(),
      },
      children: [
        TableRow(
          children: [
            cell('', end: false),
            cell(leftName),
            cell(rightHeader ?? rightName),
          ],
        ),
        for (final String label in labels)
          TableRow(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: line)),
            ),
            children: [
              cell(label, end: false),
              cell('${left[label]}'),
              cell(_rightValue(label), bold: _differs(label)),
            ],
          ),
      ],
    );
  }
}
