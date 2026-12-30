import 'package:flutter/material.dart';

/// A screen's title in the top bar (ISSUE-035, vault 05_DESIGN/brand/style.md → Typography): one short, fixed line in
/// Material 3's title large, 22 sp. Between the back arrow and the bar's buttons it may get less room than it needs — a
/// narrow phone, large text, "Nowa grupa" next to it — and then it gets smaller instead of losing letters to "…".
///
/// Only for words the app itself knows. A name from the journal can have 50 characters, so it stands in the screen's
/// body as a headline that wraps ([screenHeadline]), as on the screens of a person, a group and a meeting.
class BarTitle extends StatelessWidget {
  const BarTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Text(text, maxLines: 1, softWrap: false),
  );
}

/// The height of a bar with two lines — a title and a context line (the photo viewer): 56 dp at the usual text size,
/// more when the text grows. The bar caps its title's growth at 134 % (Flutter 3.41.1, `_kMaxTitleTextScaleFactor`).
/// Measured at the title's own 22 sp: Android scales large text less than small, and 100 sp not at all.
double twoLineBarHeight(BuildContext context) =>
    kToolbarHeight *
    (MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.34).scale(22) /
            22)
        .clamp(1.0, 1.34);

/// A name as the headline of a screen's body, read by the screen reader as a header.
Widget screenHeadline(BuildContext context, String name) => Semantics(
  header: true,
  child: Text(
    name,
    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurface,
    ),
  ),
);
