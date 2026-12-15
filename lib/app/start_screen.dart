import 'package:flutter/material.dart';

/// The start screen: the app's name until ISSUE-009 brings the meetings, and the ⋮ menu that keeps the rarely used
/// screens — "Stan danych" (ISSUE-005, decision D1 = A; Material 3: the top app bar's menu holds secondary actions) and
/// "Odtwórz z kopii" (ISSUE-007, vault 05_DESIGN/odtworzenie.md O2: a new phone must not look for the restore under
/// "Skonfiguruj kopię od nowa").
class StartScreen extends StatelessWidget {
  const StartScreen({
    super.key,
    required this.dataStateScreen,
    this.restoreScreen,
  });

  /// Builds the "Stan danych" screen when the author opens it.
  final WidgetBuilder dataStateScreen;

  /// Builds the "Odtwórz z kopii" screen; without it (tests of other screens) the menu has no such item.
  final WidgetBuilder? restoreScreen;

  @override
  Widget build(BuildContext context) {
    final WidgetBuilder? restore = restoreScreen;
    return Scaffold(
      appBar: AppBar(
        actions: [
          PopupMenuButton<_Menu>(
            tooltip: 'Więcej',
            onSelected: (item) => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: switch (item) {
                  _Menu.dataState => dataStateScreen,
                  _Menu.restore => restore!,
                },
              ),
            ),
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: _Menu.dataState,
                child: Text('Stan danych'),
              ),
              if (restore != null)
                const PopupMenuItem(
                  value: _Menu.restore,
                  child: Text('Odtwórz z kopii'),
                ),
            ],
          ),
        ],
      ),
      body: const Center(child: Text('Friendsheet')),
    );
  }
}

enum _Menu { dataState, restore }
