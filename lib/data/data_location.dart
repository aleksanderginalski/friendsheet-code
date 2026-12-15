import 'dart:io';

/// Where the data lives on the phone: the database file and the photo directory next to it (Grobing's layout).
class DataLocation {
  const DataLocation({required this.databaseFile, required this.mediaDir});

  final File databaseFile;

  /// Empty until photos arrive (ISSUE-017); the data fingerprint already counts it, so its definition will not change.
  final Directory mediaDir;

  /// The layout inside [directory] — on the phone, the app's private support directory (`main.dart`). No
  /// `path_provider` here, so the data layer also runs on a PC (`tool/`).
  factory DataLocation.inDirectory(Directory directory) => DataLocation(
    databaseFile: File('${directory.path}/friendsheet.db'),
    mediaDir: Directory('${directory.path}/media'),
  );
}
