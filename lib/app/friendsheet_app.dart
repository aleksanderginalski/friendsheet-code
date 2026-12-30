import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show TableUpdate;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../backup/backup_service.dart';
import '../backup/restore_service.dart';
import '../data/data_location.dart';
import '../data/database.dart';
import '../data/show_database.dart';
import '../import/copy_documents.dart';
import '../photos/photo_preparer.dart';
import '../photos/photo_store.dart';
import '../photos/platform_photo_preparer.dart';
import '../widget/birthday_widget.dart';
import 'activities_screen.dart';
import 'avatar_view.dart';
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
import 'show_mode.dart';
import 'start_screen.dart';
import 'stats_screen.dart';
import 'story_screen.dart';
import 'theme.dart';
import 'undo_bar.dart';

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
/// In the showing mode (ISSUE-020) every screen stands on a second connection, without the private words and without
/// writing; entering and leaving starts the screens over, so none of the other side stays under them.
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
    this.openForShowing = openShowDatabase,
    this.birthdays,
    this.touchedPerson,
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

  /// The journal of the showing mode (ISSUE-020), from the database's file; tests open it without a background isolate.
  final FriendsheetDatabase Function(File file) openForShowing;

  /// The birthdays on the phone's home screen (ISSUE-021); without it (tests of other parts) nothing is written.
  final BirthdayWidget? birthdays;

  /// The person touched on the widget that started the app: their screen opens over the start.
  final int? touchedPerson;

  @override
  State<FriendsheetApp> createState() => _FriendsheetAppState();
}

class _FriendsheetAppState extends State<FriendsheetApp> {
  late FriendsheetDatabase _database = widget.database;
  late BackupService _backup = widget.backup;
  late RestoreService? _restore = widget.restore;
  late StreamSubscription<Set<TableUpdate>> _changes;
  StreamSubscription<Set<TableUpdate>>? _birthdays;

  /// A new generation rebuilds every screen on the new data; nothing keeps the closed database.
  int _generation = 0;
  RestoreNotice? _notice;

  /// The showing mode's journal; null — the usual app. [_story] is the story the mode was started from.
  FriendsheetDatabase? _showing;
  StoryView? _story;
  bool _switching = false;
  FullScreenObserver _observer = FullScreenObserver();

  /// The person's screen last opened from the widget.
  ({int person, Route<Object?> route})? _touched;

  /// Rings when that screen closed: the start under it reads the journal again.
  final ValueNotifier<int> _changedOver = ValueNotifier<int>(0);

  /// What the screens read: in the showing mode the connection without the private words.
  FriendsheetDatabase get _journal => _showing ?? _database;

  @override
  void initState() {
    super.initState();
    _changes = _backup.watchChanges();
    _birthdays = widget.birthdays?.follow(_database);
    widget.birthdays?.home.onPerson(() => unawaited(_openTouched()));
  }

  @override
  void dispose() {
    widget.birthdays?.home.onPerson(null);
    unawaited(_birthdays?.cancel());
    unawaited(_changes.cancel());
    unawaited(_showing?.close());
    _changedOver.dispose();
    super.dispose();
  }

  /// "Pokaż innym" (pokazywanie.md #T1): the window first; then the same [story], or the start.
  Future<void> _show(BuildContext context, [StoryView? story]) async {
    if (_switching || _showing != null) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    if (!await askToShow(context) || _switching || !mounted) return;
    _switching = true;
    FriendsheetDatabase? journal;
    try {
      journal = widget.openForShowing(widget.location.databaseFile);
      // drift opens at the first query: a connection that cannot be had says so here, not on every screen.
      await journal.customSelect('SELECT 1').getSingle();
    } on Object {
      _switching = false;
      unawaited(journal?.close());
      unawaited(showInfoBar(messenger, 'Nie udało się włączyć pokazywania.'));
      return;
    }
    _switching = false;
    if (!mounted) {
      unawaited(journal.close());
      return;
    }
    unawaited(keepScreenOn(true));
    setState(() {
      _showing = journal;
      _story = story;
      _notice = null;
      _observer = FullScreenObserver();
      _generation++;
    });
  }

  /// "Zakończ" (#T2, #T2a): asks, then goes to the start, never to the screen before — a television still mirroring the
  /// phone would get the notes.
  Future<void> _endShowing() async {
    final FriendsheetDatabase? journal = _showing;
    final NavigatorState? navigator = _observer.navigator;
    if (journal == null || navigator == null || _switching) return;
    // The bar stands above the window too: a second touch opens no second one.
    _switching = true;
    final bool sure = await askToEnd(navigator.context);
    _switching = false;
    if (!sure || !mounted) return;
    unawaited(keepScreenOn(false));
    setState(() {
      _showing = null;
      _story = null;
      _observer = FullScreenObserver();
      _generation++;
    });
    // The mode's screens are gone after this frame; nothing asks the connection any more.
    await WidgetsBinding.instance.endOfFrame;
    await journal.close();
  }

  /// After a restore (or one interrupted after the old database was closed): the data on disk is the old or the new,
  /// never neither — open whichever it is and start over on "Stan danych" (vault 05_DESIGN/stan-danych.md #1a).
  Future<void> _reload(RestoreNotice notice) async {
    final AppData data = await widget.reopen!();
    if (!mounted) return;
    unawaited(_changes.cancel());
    unawaited(_birthdays?.cancel());
    setState(() {
      _database = data.database;
      _backup = data.backup;
      _restore = data.restore;
      _changes = _backup.watchChanges();
      _birthdays = widget.birthdays?.follow(_database);
      _generation++;
      _notice = notice;
    });
  }

  /// A person touched on the widget while the app runs (widget-urodzin.md → Navigation). As from the start: the screens
  /// open now close, and the person stands over the start — but never at the cost of something half-done: over an open
  /// sheet or a form that would ask before closing, the person opens on top. In the showing mode — in the mode.
  Future<void> _openTouched() async {
    final int? person;
    try {
      person = await touchedPerson(widget.birthdays!.home, _journal);
    } on Object {
      // No journal to read just now — a restore is replacing it.
      return;
    }
    final NavigatorState? navigator = _observer.navigator;
    if (person == null || navigator == null || !mounted) return;
    final ({int person, Route<Object?> route})? before = _touched;
    if (before != null && before.person == person && before.route.isCurrent) {
      return;
    }
    navigator.popUntil(
      (route) =>
          route.isFirst ||
          route is PopupRoute<Object?> ||
          route.popDisposition == RoutePopDisposition.doNotPop,
    );
    unawaited(navigator.push(_touchedRoute(person)));
  }

  /// The person's screen from the widget; when it closes, the start reads again, and a person deleted there can be
  /// brought back.
  Route<Object?> _touchedRoute(int person) {
    final Route<Object?> route = MaterialPageRoute<Object?>(
      builder: (_) => _personScreen(person),
    );
    _touched = (person: person, route: route);
    unawaited(
      route.popped.then((result) {
        final NavigatorState? navigator = _observer.navigator;
        if (!mounted || navigator == null) return;
        _changedOver.value++;
        if (result is PersonDeleted) {
          showPersonUndoBar(
            ScaffoldMessenger.of(navigator.context),
            _database,
            result,
            onRestored: () => _changedOver.value++,
          );
        }
      }),
    );
    return route;
  }

  // The screens that lead to each other — a meeting to its people, a person to their meetings, pair and twins
  // (ISSUE-012), a person to their groups and a group to its people (ISSUE-013) — are built by methods, so each can
  // reach the others.

  /// Adding, showing and deleting photos (ISSUE-017) — over the database of the moment (a restore or the showing mode
  /// replaces it).
  PhotoServices get _photos => PhotoServices(
    store: PhotoStore(
      database: _journal,
      mediaDir: widget.location.mediaDir,
      stagingDir: photoStagingDir(widget.location),
      preparer: widget.photoPreparer,
    ),
    picker: widget.photoPicker,
  );

  Widget _meetingScreen(int id) => MeetingScreen(
    database: _journal,
    meetingId: id,
    editScreen: (details) =>
        NewMeetingScreen(database: _database, editing: details),
    personScreen: _personScreen,
    photos: _photos,
  );

  Widget _personScreen(int id) => PersonScreen(
    database: _journal,
    personId: id,
    meetingsScreen: (personId) => PersonMeetingsScreen(
      database: _journal,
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
    database: _journal,
    personScreen: _personScreen,
    groupsScreen: (_) => _groupsScreen(),
    twinsOnly: twinsOnly,
  );

  Widget _groupScreen(int id) => GroupScreen(
    database: _journal,
    groupId: id,
    personScreen: _personScreen,
    storyScreen: _storyScreen,
  );

  /// The shared story (ISSUE-019); without [people] it asks first whose. [view] — the one the showing mode was started
  /// from, with its people, year and N (ISSUE-020).
  Widget _storyScreen([List<int> people = const [], StoryView? view]) =>
      StoryScreen(
        database: _journal,
        people: view?.people ?? people,
        view: view,
        meetingScreen: _meetingScreen,
        mediaDir: widget.location.mediaDir,
        onShow: _showing == null ? _show : null,
      );

  Widget _groupsScreen() =>
      GroupsScreen(database: _journal, groupScreen: _groupScreen);

  @override
  Widget build(BuildContext context) {
    final RestoreService? restore = _restore;
    final bool showing = _showing != null;
    final StoryView? story = _story;
    Widget dataState({RestoreNotice? notice}) => DataStateScreen(
      database: _database,
      location: widget.location,
      documents: widget.documents,
      cacheDirectory: widget.cacheDirectory,
      backup: _backup,
      notice: notice,
    );
    // In the showing mode the start leads only to what is shown (pokazywanie.md #T3).
    Widget start() => showing
        ? StartScreen(
            database: _journal,
            meetingScreen: _meetingScreen,
            personsScreen: (_) => _personsScreen(),
            storyScreen: (_) => _storyScreen(),
            dataStateScreen: (_) => dataState(),
            changedOver: _changedOver,
          )
        : StartScreen(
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
            onShow: _show,
            changedOver: _changedOver,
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
      navigatorObservers: [_observer],
      // Over every screen, sheet and window: whose avatar is which (ISSUE-033).
      builder: (context, child) => AvatarBookKeeper(
        database: _journal,
        child: showing
            ? ShowFrame(
                fullScreen: _observer.fullScreen,
                onEnd: () => unawaited(_endShowing()),
                child: child!,
              )
            : child!,
      ),
      // No `home`: Flutter refuses it next to `onGenerateInitialRoutes` (Grobing ISSUE-009). The start screen is the
      // only named route; after a restore "Stan danych" opens on top of it with the notice.
      onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => start()),
      onGenerateInitialRoutes: (_) => [
        MaterialPageRoute<void>(builder: (_) => start()),
        if (_notice != null)
          MaterialPageRoute<void>(builder: (_) => dataState(notice: _notice)),
        if (story != null)
          MaterialPageRoute<void>(
            builder: (_) => _storyScreen(story.people, story),
          ),
        if (_generation == 0)
          if (widget.touchedPerson case final int person) _touchedRoute(person),
      ],
    );
  }
}
