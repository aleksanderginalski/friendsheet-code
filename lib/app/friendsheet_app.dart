import 'dart:io';

import 'package:flutter/material.dart';

import '../data/data_location.dart';
import '../data/database.dart';
import '../import/copy_documents.dart';
import 'data_state_screen.dart';
import 'start_screen.dart';

/// Friendsheet — a private journal of one person's friendships.
///
/// The look comes with ISSUE-008; until then Flutter's own light and dark themes, following the phone's setting.
/// [database] is opened by `main.dart` before the first frame (ISSUE-004); the "Stan danych" screen is the first to
/// read it (ISSUE-005).
class FriendsheetApp extends StatelessWidget {
  const FriendsheetApp({
    super.key,
    required this.database,
    required this.location,
    required this.documents,
    required this.cacheDirectory,
  });

  final FriendsheetDatabase database;
  final DataLocation location;
  final CopyDocuments documents;

  /// The app's temporary directory, for the copy picked during an import.
  final Future<Directory> Function() cacheDirectory;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Friendsheet',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.light),
      darkTheme: ThemeData(brightness: Brightness.dark),
      themeMode: ThemeMode.system,
      home: StartScreen(
        dataStateScreen: (_) => DataStateScreen(
          database: database,
          location: location,
          documents: documents,
          cacheDirectory: cacheDirectory,
        ),
      ),
    );
  }
}
