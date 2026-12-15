import 'package:flutter/material.dart';

/// The start screen: the app's name until ISSUE-009 brings the meetings, and the ⋮ menu that keeps the rarely used
/// screens — today "Stan danych" (ISSUE-005, decision D1 = A; Material 3: the top app bar's menu holds secondary
/// actions).
class StartScreen extends StatelessWidget {
  const StartScreen({super.key, required this.dataStateScreen});

  /// Builds the "Stan danych" screen when the author opens it.
  final WidgetBuilder dataStateScreen;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        actions: [
          PopupMenuButton<_Menu>(
            tooltip: 'Więcej',
            onSelected: (item) => switch (item) {
              _Menu.dataState => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: dataStateScreen)),
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: _Menu.dataState, child: Text('Stan danych')),
            ],
          ),
        ],
      ),
      body: const Center(child: Text('Friendsheet')),
    );
  }
}

enum _Menu { dataState }
