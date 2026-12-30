import 'package:flutter/material.dart';

/// A sheet's title with the cross — in the same place in every sheet: 4 dp from the edge, so the cross itself stands
/// over the edge of the content, 16 dp in (ISSUE-033: it used to jump by 12 dp between two kinds of sheets).
class SheetTitle extends StatelessWidget {
  const SheetTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleLarge),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.close_rounded),
          tooltip: 'Zamknij',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
    ),
  );
}
