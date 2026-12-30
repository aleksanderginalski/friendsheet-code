import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../backup/backup_archive.dart';
import '../backup/backup_service.dart';
import '../backup/backup_settings.dart';
import '../data/data_location.dart';
import '../data/data_state.dart';
import '../data/database.dart';
import '../import/copy_documents.dart';
import '../import/firebase_copy.dart';
import '../import/import_from_document.dart';
import '../import/import_record.dart';
import '../import/importer.dart';
import '../packages/package_from_document.dart';
import '../packages/photo_package_loader.dart';
import 'backup_setup_screen.dart';
import 'backup_warning.dart';
import 'bar_title.dart';
import 'data_rows.dart';
import 'lip_button.dart';
import 'photo_package_screen.dart';
import 'polish.dart';
import 'restore_notice.dart';
import 'theme.dart';
import 'warning_box.dart';

// The warning's sentences moved to backup_warning.dart in ISSUE-009: the start screen shows the same warning.
export 'backup_warning.dart' show backupWarning, backupWarningSentences;

/// "Stan danych" (ISSUE-005; vault 05_DESIGN/stan-danych.md): the numbers, the schema version, the data fingerprint
/// and the backup — what the author checks to know the app has everything — and the import of the first version's
/// copy with the file's numbers next to the app's. ISSUE-006 makes the backup section real: setup, "Zrób kopię
/// teraz", the last success and the last failed attempt. The look is style D (theme.dart, vault
/// 05_DESIGN/brand/style.md): colours only from the theme.
class DataStateScreen extends StatefulWidget {
  const DataStateScreen({
    super.key,
    required this.database,
    required this.location,
    required this.documents,
    required this.cacheDirectory,
    required this.backup,
    this.notice,
    this.now = DateTime.now,
  });

  final FriendsheetDatabase database;
  final DataLocation location;
  final CopyDocuments documents;

  /// Where the picked copy is held during the import (the app's temporary directory).
  final Future<Directory> Function() cacheDirectory;

  /// The backup: its state for the section, its actions, and the data lock the import shares with it.
  final BackupService backup;

  /// Right after a restore (ISSUE-007): what was restored (#1a), until the author leaves the screen.
  final RestoreNotice? notice;

  final DateTime Function() now;

  @override
  State<DataStateScreen> createState() => _DataStateScreenState();
}

/// The eight numbers of AC-1, in its order: label and table.
const List<(String, String)> dataStateMainCounts = [
  ('Spotkania', 'meetings'),
  ('Notatki', 'notes'),
  ('Osoby', 'persons'),
  ('Pary', 'pairs'),
  ('Aktywności', 'activities'),
  ('Tematy', 'topics'),
  ('Grupy', 'friend_groups'),
  ('Zdjęcia', 'media'),
];

class _DataStateScreenState extends State<DataStateScreen>
    with WidgetsBindingObserver {
  late Future<DataState> _state = _read();
  late Future<BackupSettings?> _backup = widget.backup.readSettings();

  /// The backup state last read; null until the first read ends (`settings` itself is null when not configured).
  ({BackupSettings? settings})? _knownBackup;
  bool _importing = false;
  DocumentImport? _result;
  final GlobalKey _resultKey = GlobalKey();

  /// "Zrób kopię teraz" runs (#8b).
  bool _backingUp = false;

  /// Why "Zrób kopię teraz" could not start (#8d), until the next tap or leaving the screen.
  String? _backupNotice;

  Future<DataState> _read() =>
      readDataState(widget.database, mediaDir: widget.location.mediaDir);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back in the app: a background backup may have finished meanwhile (decision D8 — no "Odśwież" button).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _rereadBackup();
  }

  void _rereadBackup() {
    if (!mounted) return;
    // A block body: an arrow would return the Future to setState.
    setState(() {
      _backup = widget.backup.readSettings();
    });
  }

  /// The system window is open or the import runs: another tap does nothing (review U4 — without this, a second tap
  /// before the window covers the screen got the channel's "busy" and showed a refusal for a window already closed).
  bool _busy = false;

  /// A photo package is being checked, and why the last one was not opened (paczka-z-komputera.md #K1).
  bool _checkingPackage = false;
  String? _packageProblem;

  /// What the last package put in, for "Cofnij" (#K7), and the sentence once it is taken back.
  PackageAddition? _addedPackage;
  String? _packageNote;
  bool _undoingPackage = false;
  final GlobalKey _packageResultKey = GlobalKey();

  /// "Wczytaj paczkę zdjęć" (ISSUE-018): the window, the check, the summary; what the author agreed to can be taken back
  /// with "Cofnij" here (#K7).
  Future<void> _loadPackage() async {
    if (_busy || _backingUp) return;
    _busy = true;
    setState(() {
      _packageProblem = null;
      _packageNote = null;
    });
    final NavigatorState navigator = Navigator.of(context);
    PackageAddition? added;
    String? problem;
    try {
      final PickedPackage picked = await pickPhotoPackage(
        widget.documents,
        await widget.cacheDirectory(),
        widget.location,
        onPicked: () {
          if (mounted) setState(() => _checkingPackage = true);
        },
      );
      switch (picked) {
        case PackageNotPicked():
          break;
        case PackageNotOpened(:final String message):
          problem = message;
        case PackageOpened(:final package):
          final bool imported =
              await FileImportMemory(widget.location).lastFingerprint() != null;
          if (mounted) {
            setState(() => _checkingPackage = false);
            added = await navigator.push(
              MaterialPageRoute<PackageAddition>(
                builder: (_) => PhotoPackageScreen(
                  database: widget.database,
                  mediaDir: widget.location.mediaDir,
                  package: package,
                  lock: widget.backup.lock,
                  warnAboutImport: imported,
                ),
              ),
            );
          }
      }
    } on Object {
      problem = 'Nie udało się wczytać paczki. Spróbuj jeszcze raz.';
    } finally {
      _busy = false;
      final Directory staging = packageStagingDir(widget.location);
      try {
        if (staging.existsSync()) staging.deleteSync(recursive: true);
      } on FileSystemException {
        // The next start empties it (clearPhotoStaging).
      }
    }
    if (!mounted) return;
    if (added != null && added.photoCount == 0) added = null;
    setState(() {
      _checkingPackage = false;
      _packageProblem = problem;
      if (added != null) {
        _addedPackage = added;
        _packageNote = null;
        _state = _read();
      }
    });
    if (problem != null || added != null) _scrollTo(_packageResultKey);
    if (added != null) unawaited(widget.backup.requestBackgroundIfChanged());
  }

  /// #K7: takes the whole package back. It stays possible until the author leaves this screen — a bar that goes after
  /// four seconds is too little for a hundred photos at once.
  Future<void> _undoPackage(PackageAddition added) async {
    if (_busy || _backingUp) return;
    _busy = true;
    setState(() => _undoingPackage = true);
    bool undone = false;
    try {
      await undoPhotoPackage(widget.database, added);
      undone = true;
    } on Object {
      // One transaction: every photo is still at its meeting.
    } finally {
      _busy = false;
    }
    if (!mounted) return;
    setState(() {
      _undoingPackage = false;
      if (undone) {
        _addedPackage = null;
        _packageNote =
            'Cofnięto. Zdjęć z\u00a0tej paczki nie ma w\u00a0dzienniku.';
        _state = _read();
      } else {
        _packageProblem =
            'Nie udało się cofnąć. Zdjęcia zostały przy spotkaniach. Spróbuj jeszcze raz.';
      }
    });
    _scrollTo(_packageResultKey);
  }

  Future<void> _import() async {
    if (_busy || _backingUp) return;
    _busy = true;
    setState(() {});
    final DocumentImport result;
    try {
      result = await importFromDocument(
        widget.database,
        widget.documents,
        await widget.cacheDirectory(),
        lock: widget.backup.lock,
        // D4 = a (ISSUE-010): a change made here since the last import stops the next one.
        memory: FileImportMemory(widget.location),
        onPicked: () {
          // A new file is on its way: the last result no longer describes the app's data.
          if (mounted) {
            setState(() {
              _importing = true;
              _result = null;
            });
          }
        },
        onImported: widget.backup.requestBackgroundIfChanged,
      );
    } finally {
      _busy = false;
    }
    if (!mounted) return;
    setState(() {
      _importing = false;
      // A closed window changes nothing, not even an earlier result (spec: States).
      if (result is! ImportCancelled) {
        _result = result;
        _state = _read();
        _backup = widget.backup.readSettings();
      }
    });
    if (result is ImportCancelled) return;
    _scrollTo(_resultKey);
  }

  /// Brings what just appeared under a button onto the screen, once it is laid out.
  void _scrollTo(GlobalKey key) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final BuildContext? target = key.currentContext;
        if (target != null && target.mounted) {
          Scrollable.ensureVisible(
            target,
            duration: const Duration(milliseconds: 300),
          );
        }
      });

  @override
  Widget build(BuildContext context) {
    // D7: no way back while the import runs, so its result is never lost unseen.
    return PopScope(
      canPop: !_importing,
      child: Scaffold(
        appBar: AppBar(
          title: const BarTitle('Stan danych'),
          leading: _importing
              ? const IconButton(onPressed: null, icon: BackButtonIcon())
              : null,
        ),
        body: FutureBuilder<DataState>(
          future: _state,
          builder: (context, snapshot) {
            final DataState? state = snapshot.data;
            return ListView(
              // Below the last element: the system's gesture bar, which the app draws under (edge to edge).
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                32 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                if (widget.notice case final RestoreNotice notice)
                  RestoreNoticePanel(notice),
                const SectionHeader('Dane w aplikacji'),
                if (state != null)
                  ..._dataSection(context, state)
                else if (snapshot.hasError)
                  _Message(
                    'Nie udało się odczytać danych: ${snapshot.error}',
                    error: true,
                  )
                else
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                const Divider(height: 32),
                ..._backupSection(context),
                const Divider(height: 32),
                ..._importSection(context, canImport: state != null),
                const Divider(height: 32),
                ..._packageSection(context, canLoad: state != null),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _dataSection(BuildContext context, DataState state) {
    final TextStyle? help = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return [
      for (final (String label, String table) in dataStateMainCounts)
        LabelValueRow(label: label, value: '${state.rowCounts[table] ?? 0}'),
      const Divider(height: 24),
      LabelValueRow(label: 'Wersja bazy', value: '${state.schemaVersion}'),
      LabelValueRow(
        label: 'Odcisk danych',
        value: state.shortFingerprint,
        monospace: true,
      ),
      Text(
        'Ten sam odcisk znaczy te same dane — co do litery i co do zdjęcia.',
        style: help,
      ),
      // No list of all the tables: no restore of ISSUE-007 needed it (spec decision D2, removed in ISSUE-030). The
      // fingerprint above still counts every table and the photo files.
    ];
  }

  /// "Zrób kopię teraz" (#8b): the outcome lands in the backup settings, which the section reads again; only a backup
  /// that could not start (already running, the lock held) is told under the button (#8d).
  Future<void> _backUpNow() async {
    setState(() {
      _backingUp = true;
      _backupNotice = null;
    });
    try {
      await widget.backup.backUpNow();
    } on BackupException catch (e) {
      if (mounted) setState(() => _backupNotice = e.message);
    } finally {
      if (mounted) {
        setState(() {
          _backingUp = false;
          _backup = widget.backup.readSettings();
        });
      }
    }
  }

  Future<void> _setUp({required bool replacesExisting}) async {
    setState(() => _backupNotice = null);
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => BackupSetupScreen(
          backup: widget.backup,
          replacesExisting: replacesExisting,
        ),
      ),
    );
    _rereadBackup();
  }

  List<Widget> _backupSection(BuildContext context) {
    return [
      const SectionHeader('Kopia zapasowa'),
      FutureBuilder<BackupSettings?>(
        future: _backup,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _BackupBody(
              readError: snapshot.error.runtimeType.toString(),
              settings: null,
              now: widget.now(),
              busy: _busy || _importing,
              backingUp: _backingUp,
              notice: _backupNotice,
              onSetUp: () => _setUp(replacesExisting: false),
              onSetUpAgain: () => _setUp(replacesExisting: true),
              onBackUpNow: _backUpNow,
            );
          }
          if (snapshot.connectionState == ConnectionState.done) {
            _knownBackup = (settings: snapshot.data);
          }
          // While the state is read again (after an action, on return to the app), the last known one stays: a
          // section that vanished for a moment would make everything below it jump (qa, ISSUE-006).
          final ({BackupSettings? settings})? known = _knownBackup;
          if (known == null) return const SizedBox.shrink();
          return _BackupBody(
            settings: known.settings,
            now: widget.now(),
            busy: _busy || _importing,
            backingUp: _backingUp,
            notice: _backupNotice,
            onSetUp: () => _setUp(replacesExisting: false),
            onSetUpAgain: () => _setUp(replacesExisting: true),
            onBackUpNow: _backUpNow,
          );
        },
      ),
    ];
  }

  List<Widget> _importSection(BuildContext context, {required bool canImport}) {
    return [
      const SectionHeader('Kopia z pierwszej wersji'),
      Text(
        'Wczytanie zastępuje dane w aplikacji zawartością pliku kopii. Plik się nie zmienia. '
        'Przerwane wczytywanie zostawia dane takie, jakie były.',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
      const SizedBox(height: 12),
      if (_importing)
        SizedBox(
          height: 48,
          child: Row(
            children: [
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  'Wczytuję kopię…',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        )
      else
        LipButton.filled(
          label: 'Wczytaj kopię',
          // A database that cannot be read cannot show what the import would replace (spec: States); a backup that runs
          // from this screen holds the data lock (ISSUE-006).
          onPressed: canImport && !_backingUp ? _import : null,
        ),
      if (_result != null)
        KeyedSubtree(key: _resultKey, child: _ResultPanel(_result!)),
    ];
  }

  /// paczka-z-komputera.md #K1
  List<Widget> _packageSection(BuildContext context, {required bool canLoad}) {
    final ThemeData theme = Theme.of(context);
    final TextStyle? help = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return [
      const SectionHeader('Zdjęcia z\u00a0komputera'),
      Text(
        'Paczkę ze zdjęciami przygotowuje narzędzie na komputerze. Zanim cokolwiek się doda, zobaczysz, co w\u00a0niej '
        'jest.',
        style: help,
      ),
      const SizedBox(height: 12),
      Stack(
        children: [
          // The button keeps its place while the package is checked, so nothing below or above it jumps.
          Visibility(
            visible: !_checkingPackage,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: SizedBox(
              width: double.infinity,
              child: LipButton.outlined(
                label: 'Wczytaj paczkę zdjęć',
                onPressed:
                    canLoad &&
                        !_backingUp &&
                        !_importing &&
                        !_undoingPackage &&
                        !_checkingPackage
                    ? _loadPackage
                    : null,
              ),
            ),
          ),
          if (_checkingPackage)
            Positioned.fill(
              child: Row(
                children: [
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 3),
                  ),
                  const SizedBox(width: 16),
                  Expanded(child: Text('Sprawdzam paczkę…', style: help)),
                ],
              ),
            ),
        ],
      ),
      if (_packageProblem != null ||
          _packageNote != null ||
          _addedPackage != null)
        Padding(
          key: _packageResultKey,
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_packageProblem != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _packageProblem!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              if (_packageNote != null)
                Semantics(
                  liveRegion: true,
                  child: Text(_packageNote!, style: help),
                ),
              if (_addedPackage case final PackageAddition added)
                _AddedPackage(
                  count: added.photoCount,
                  onUndo: _undoingPackage || _checkingPackage || _backingUp
                      ? null
                      : () => _undoPackage(added),
                ),
            ],
          ),
        ),
    ];
  }
}

/// #K7: what the package put in, with "Cofnij" as long as the author stays here.
class _AddedPackage extends StatelessWidget {
  const _AddedPackage({required this.count, required this.onUndo});

  final int count;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Dodano $count\u00a0${plural(count, 'zdjęcie', 'zdjęcia', 'zdjęć')}.',
                style: text.titleMedium?.copyWith(color: p.text),
              ),
              Text(
                'Cofnąć możesz, dopóki nie wyjdziesz z\u00a0tego ekranu.',
                style: text.bodyMedium?.copyWith(color: p.textMuted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        LipButton.outlined(label: 'Cofnij dodanie zdjęć', onPressed: onUndo),
      ],
    );
  }
}

/// "N dni, od RRRR-MM-DD" (#7a); one day is "1 dzień".
String backupDaysLabel(int days, String oldestDay) =>
    '${days == 1 ? '1 dzień' : '$days dni'}, od $oldestDay';

/// The backup section under its header (vault 05_DESIGN/stan-danych.md #7–#8d): the last success, the day states, the
/// two sentences on Drive and timing, the warning, and the actions. [readError] = `backup.json` could not be read: only
/// "Skonfiguruj kopię od nowa" stays, because only it repairs that.
class _BackupBody extends StatelessWidget {
  const _BackupBody({
    required this.settings,
    required this.now,
    required this.busy,
    required this.backingUp,
    required this.notice,
    required this.onSetUp,
    required this.onSetUpAgain,
    required this.onBackUpNow,
    this.readError,
  });

  final BackupSettings? settings;
  final DateTime now;

  /// The import's window is open or the import runs: no backup action.
  final bool busy;
  final bool backingUp;
  final String? notice;
  final VoidCallback onSetUp;
  final VoidCallback onSetUpAgain;
  final VoidCallback onBackUpNow;
  final String? readError;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextStyle? help = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final TextStyle? error = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.error,
    );
    final Widget setUpAgain = Padding(
      padding: const EdgeInsets.only(top: 4),
      child: TextButton(
        style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        onPressed: busy || backingUp ? null : onSetUpAgain,
        child: const Text('Skonfiguruj kopię od nowa'),
      ),
    );

    if (readError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              'Nie udało się odczytać stanu kopii ($readError).',
              style: error,
            ),
          ),
          setUpAgain,
        ],
      );
    }

    final BackupSettings? s = settings;
    final DateTime? last = s?.lastSuccessAt;
    final List<String> warning = backupWarningSentences(s, now);
    final bool fresh = last != null && backupWarning(last, now) == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LabelValueRow(
          label: 'Ostatnia udana kopia',
          value: last == null
              ? 'jeszcze nie było'
              : '${formatLocal(last)}${s!.lastSuccessInBackground ? ' (w tle)' : ''}',
        ),
        // Under the date, not under the label: it belongs to the value (spec #7, as "Kopia z" in restore_screen.dart).
        if (fresh)
          Text(daysAgo(last, now), textAlign: TextAlign.end, style: help),
        if (s?.lastSuccessDays case final int days when days > 0)
          LabelValueRow(
            label: 'Stany bazy w kopii',
            value: backupDaysLabel(days, s!.lastSuccessOldestDay ?? '—'),
          ),
        if (s != null) ...[
          const SizedBox(height: 4),
          Text(
            'Kopia jest zapisana w Dysku na telefonie. Do chmury wysyła ją aplikacja Dysk — Friendsheet nie '
            'widzi, kiedy.',
            style: help,
          ),
          const SizedBox(height: 4),
          Text(
            'Kopia w tle: ok. 10 minut po ostatniej zmianie, przy dłuższej pracy co godzinę; dokładny termin '
            'wyznacza Android.',
            style: help,
          ),
        ],
        if (warning.isNotEmpty) WarningBox(warning),
        const SizedBox(height: 12),
        if (s == null)
          LipButton.outlined(
            label: 'Skonfiguruj kopię',
            onPressed: busy ? null : onSetUp,
          )
        else ...[
          if (backingUp)
            SizedBox(
              height: 48,
              child: Row(
                children: [
                  const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 3),
                  ),
                  const SizedBox(width: 16),
                  Expanded(child: Text('Robię kopię…', style: help)),
                ],
              ),
            )
          else
            LipButton.outlined(
              label: 'Zrób kopię teraz',
              onPressed: busy ? null : onBackUpNow,
            ),
          if (notice != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(notice!, style: error),
            ),
          setUpAgain,
        ],
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.error = false});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(
        text,
        style: TextStyle(color: error ? colors.error : colors.onSurface),
      ),
    );
  }
}

/// The import's result under the button (element 12 of the spec): the conclusion, the file, the time, and the 17
/// control numbers "w pliku" next to "w aplikacji"; on a refusal the problems first.
class _ResultPanel extends StatelessWidget {
  const _ResultPanel(this.result);

  final DocumentImport result;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final DocumentImport r = result;

    final bool ok = r is ImportDone && r.report.imported;
    final Color background = ok
        ? colors.surfaceContainer
        : colors.errorContainer;
    final Color foreground = ok ? colors.onSurface : colors.onErrorContainer;
    final Color muted = ok ? colors.onSurfaceVariant : colors.onErrorContainer;

    final List<Widget> body = switch (r) {
      ImportDone(
        :final ImportReport report,
        :final String? name,
        :final int? size,
        :final Duration elapsed,
      )
          when report.imported =>
        [
          _heading(
            Icons.check_circle_rounded,
            'Kopia wczytana — ${_equal(report)} z ${controlCountLabels.length} liczb zgodnych',
            foreground,
            text,
          ),
          _meta(
            [name, _size(size), 'trwało ${_seconds(elapsed)}'],
            muted,
            text,
          ),
          _importCounts(report, unchanged: false, color: foreground),
        ],
      ImportDone(
        :final ImportReport report,
        :final String? name,
        :final int? size,
      ) =>
        [
          _heading(
            Icons.block_rounded,
            'Nie wczytano — dane w aplikacji bez zmian',
            foreground,
            text,
          ),
          _meta([name, _size(size)], muted, text),
          _problems(report.problems, foreground, text),
          if (report.inFile != null)
            _importCounts(report, unchanged: true, color: foreground)
          else
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Plik nie przeszedł sprawdzenia, więc liczb z pliku nie ma.',
                style: text.bodyMedium?.copyWith(color: foreground),
              ),
            ),
        ],
      ImportReadFailed(
        :final String message,
        :final String? name,
        :final int? size,
      ) =>
        [
          _heading(
            Icons.block_rounded,
            'Nie wczytano — dane w aplikacji bez zmian',
            foreground,
            text,
          ),
          _meta([name, _size(size)], muted, text),
          _problems([ImportProblem(message, 1)], foreground, text),
        ],
      ImportFailed(
        :final String errorType,
        :final String? name,
        :final int? size,
      ) =>
        [
          _heading(
            Icons.error_rounded,
            'Wczytywanie przerwane błędem',
            foreground,
            text,
          ),
          _meta([name, _size(size)], muted, text),
          Text(
            'Liczby wyżej pokazują, co jest teraz w aplikacji. Błąd: $errorType.',
            style: text.bodyMedium?.copyWith(color: foreground),
          ),
        ],
      ImportCancelled() => const [],
    };

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(16),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: foreground),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: body,
        ),
      ),
    );
  }

  /// The 17 control numbers of `controlCountLabels`, "w pliku" next to "w aplikacji".
  static Widget _importCounts(
    ImportReport report, {
    required bool unchanged,
    required Color color,
  }) => CountsTable(
    labels: controlCountLabels,
    left: report.inFile!,
    right: report.inDatabase,
    leftName: 'w pliku',
    rightName: 'w aplikacji',
    rightHeader: unchanged ? 'w aplikacji\n(bez zmian)' : null,
    color: color,
  );

  static int _equal(ImportReport report) => controlCountLabels
      .where((l) => report.inFile![l] == report.inDatabase[l])
      .length;

  static Widget _heading(
    IconData icon,
    String label,
    Color color,
    TextTheme text,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(label, style: text.titleSmall?.copyWith(color: color)),
        ),
      ],
    ),
  );

  static Widget _meta(List<String?> parts, Color color, TextTheme text) {
    final String line = parts.whereType<String>().join(' · ');
    if (line.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(line, style: text.bodySmall?.copyWith(color: color)),
    );
  }

  static Widget _problems(
    List<ImportProblem> problems,
    Color color,
    TextTheme text,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final ImportProblem p in problems)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            '• ${p.message}${p.count > 1 ? ' — ${p.count} razy' : ''}',
            style: text.bodyMedium?.copyWith(color: color),
          ),
        ),
    ],
  );

  static String? _size(int? bytes) {
    if (bytes == null) return null;
    if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} kB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} MB';
  }

  static String _seconds(Duration d) =>
      '${(d.inMilliseconds / 1000).toStringAsFixed(1).replaceAll('.', ',')} s';
}
