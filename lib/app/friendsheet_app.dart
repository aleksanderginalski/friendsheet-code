import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show TableUpdate;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../backup/backup_service.dart';
import '../backup/restore_service.dart';
import '../data/data_location.dart';
import '../data/database.dart';
import '../import/copy_documents.dart';
import '../photos/photo_preparer.dart';
import '../photos/photo_store.dart';
import '../photos/platform_photo_preparer.dart';
import 'activities_screen.dart';
import 'data_state_screen.dart';
import 'group_screen.dart';
import 'groups_screen.dart';
import 'meeting_screen.dart';
import 'new_meeting_screen.dart';
import 'person_meetings_screen.dart';
import 'person_screen.dart';
import 'persons_screen.dart';
import 'photo_picker.dart';
import 'photo_section.dart';
import 'restore_notice.dart';
import 'restore_screen.dart';
import 'start_screen.dart';
import 'stats_screen.dart';
import 'story_screen.dart';
import 'theme.dart';

/// Everything that holds the open database — built at the start and again after a restore (`main.dart`).
class AppData {
  const AppData({
    required this.database,
    required this.backup,
    required this.restore,
  });

  final FriendsheetDatabase database;
  final BackupService backup;
  final RestoreService restore;
}

/// Friendsheet — a private journal of one person's friendships.
///
/// The look is style D (ISSUE-008, `theme.dart`), light or dark after the phone's setting. The start screen leads to
/// "Nowe spotkanie" — the first screen that writes (ISSUE-009).
/// [database] is opened by `main.dart` before the first frame (ISSUE-004); the "Stan danych" screen is the first to
/// read it (ISSUE-005). While the app runs, every write through drift asks for a background backup (ISSUE-006). After a
/// restore (ISSUE-007) the app opens its data again through [reopen] and starts over on "Stan danych" with the notice.
class FriendsheetApp extends StatefulWidget {
  const FriendsheetApp({
    super.key,
    required this.database,
    required this.location,
    required this.documents,
    required this.cacheDirectory,
    required this.backup,
    this.restore,
    this.reopen,
    this.photoPicker = const SystemPhotoPicker(),
    this.photoPreparer = const PlatformPhotoPreparer(),
  });

  final FriendsheetDatabase database;
  final DataLocation location;
  final CopyDocuments documents;

  /// The app's temporary directory, for the copy picked during an import.
  final Future<Directory> Function() cacheDirectory;

  final BackupService backup;

  /// The restore behind ⋮ → "Odtwórz z kopii"; without it (tests of other screens) the menu has no such item.
  final RestoreService? restore;

  /// Opens the data again after a restore replaced it (`main.dart`).
  final Future<AppData> Function()? reopen;

  /// The system photo picker and the native 2048 px copy (ISSUE-017); fakes in tests.
  final PhotoPicker photoPicker;
  final PhotoPreparer photoPreparer;

  @override
  State<FriendsheetApp> createState() => _FriendsheetAppState();
}

class _FriendsheetAppState extends State<FriendsheetApp> {
  late FriendsheetDatabase _database = widget.database;
  late BackupService _backup = widget.backup;
  late RestoreService? _restore = widget.restore;
  late StreamSubscription<Set<TableUpdate>> _changes;

  /// A new generation rebuilds every screen on the new data; nothing keeps the closed database.
  int _generation = 0;
  RestoreNotice? _notice;

  @override
  void initState() {
    super.initState();
    _changes = _backup.watchChanges();
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  /// After a restore (or one interrupted after the old database was closed): the data on disk is the old or the new,
  /// never neither — open whichever it is and start over on "Stan danych" (vault 05_DESIGN/stan-danych.md #1a).
  Future<void> _reload(RestoreNotice notice) async {
    final AppData data = await widget.reopen!();
    if (!mounted) return;
    unawaited(_changes.cancel());
    setState(() {
      _database = data.database;
      _backup = data.backup;
      _restore = data.restore;
      _changes = _backup.watchChanges();
      _generation++;
      _notice = notice;
    });
  }

  // The screens that lead to each other — a meeting to its people, a person to their meetings, pair and twins
  // (ISSUE-012), a person to their groups and a group to its people (ISSUE-013) — are built by methods, so each can
  // reach the others.

  /// Adding, showing and deleting photos (ISSUE-017) — over the database of the moment (a restore replaces it).
  PhotoServices get _photos => PhotoServices(
    store: PhotoStore(
      database: _database,
      mediaDir: widget.location.mediaDir,
      stagingDir: photoStagingDir(widget.location),
      preparer: widget.photoPreparer,
    ),
    picker: widget.photoPicker,
  );

  Widget _meetingScreen(int id) => MeetingScreen(
    database: _database,
    meetingId: id,
    editScreen: (details) =>
        NewMeetingScreen(database: _database, editing: details),
    personScreen: _personScreen,
    photos: _photos,
  );

  Widget _personScreen(int id) => PersonScreen(
    database: _database,
    personId: id,
    meetingsScreen: (personId) => PersonMeetingsScreen(
      database: _database,
      personId: personId,
      meetingScreen: _meetingScreen,
    ),
    personScreen: _personScreen,
    twinsScreen: (_) => _personsScreen(twinsOnly: true),
    groupScreen: _groupScreen,
    storyScreen: _storyScreen,
    photos: _photos,
    meetingScreen: _meetingScreen,
  );

  Widget _personsScreen({bool twinsOnly = false}) => PersonsScreen(
    database: _database,
    personScreen: _personScreen,
    groupsScreen: (_) => _groupsScreen(),
    twinsOnly: twinsOnly,
  );

  Widget _groupScreen(int id) => GroupScreen(
    database: _database,
    groupId: id,
    personScreen: _personScreen,
    storyScreen: _storyScreen,
  );

  /// The shared story (ISSUE-019); without [people] it asks first whose.
  Widget _storyScreen([List<int> people = const []]) => StoryScreen(
    database: _database,
    people: people,
    meetingScreen: _meetingScreen,
    mediaDir: widget.location.mediaDir,
  );

  Widget _groupsScreen() =>
      GroupsScreen(database: _database, groupScreen: _groupScreen);

  @override
  Widget build(BuildContext context) {
    final RestoreService? restore = _restore;
    Widget dataState({RestoreNotice? notice}) => DataStateScreen(
      database: _database,
      location: widget.location,
      documents: widget.documents,
      cacheDirectory: widget.cacheDirectory,
      backup: _backup,
      notice: notice,
    );
    Widget start() => StartScreen(
      database: _database,
      backup: _backup,
      newMeetingScreen: (_) =>
          NewMeetingScreen(database: _database, photos: _photos),
      meetingScreen: _meetingScreen,
      personsScreen: (_) => _personsScreen(),
      activitiesScreen: (_) => ActivitiesScreen(database: _database),
      statsScreen: (_) =>
          StatsScreen(database: _database, personScreen: _personScreen),
      storyScreen: (_) => _storyScreen(),
      dataStateScreen: (_) => dataState(),
      restoreScreen: restore == null || widget.reopen == null
          ? null
          : (_) => RestoreScreen(
              restore: restore,
              database: _database,
              location: widget.location,
              onRestored: _reload,
            ),
    );
    return MaterialApp(
      key: ValueKey<int>(_generation),
      title: 'Friendsheet',
      debugShowCheckedModeBanner: false,
      // Style D, light and dark (theme.dart); the phone's setting picks one.
      theme: FriendsheetTheme.light,
      darkTheme: FriendsheetTheme.dark,
      themeMode: ThemeMode.system,
      // Polish only (PROJECT_BRIEF §3: no English version): Flutter's own widgets — the back button's tooltip, the menu's
      // barrier — speak Polish to the screen reader instead of "Back" and "Dismiss menu" (ISSUE-030).
      locale: const Locale('pl'),
      supportedLocales: const [Locale('pl')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // No `home`: Flutter refuses it next to `onGenerateInitialRoutes` (Grobing ISSUE-009). The start screen is the
      // only named route; after a restore "Stan danych" opens on top of it with the notice.
      onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => start()),
      onGenerateInitialRoutes: (_) => [
        MaterialPageRoute<void>(builder: (_) => start()),
        if (_notice != null)
          MaterialPageRoute<void>(builder: (_) => dataState(notice: _notice)),
      ],
    );
  }
}
