import 'package:flutter/material.dart';

/// Friendsheet — a private journal of one person's friendships.
///
/// ISSUE-002: an empty app with its name on the screen. The look comes with ISSUE-008; until then
/// Flutter's own light and dark themes, following the phone's setting.
class FriendsheetApp extends StatelessWidget {
  const FriendsheetApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Friendsheet',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.light),
      darkTheme: ThemeData(brightness: Brightness.dark),
      themeMode: ThemeMode.system,
      home: const Scaffold(body: Center(child: Text('Friendsheet'))),
    );
  }
}
