import 'dart:async';

import 'package:flutter/material.dart';

import '../backup/backup_archive.dart';
import '../backup/restore_service.dart';
import '../data/data_location.dart';
import '../data/data_state.dart';
import '../data/database.dart';
import '../import/copy_documents.dart';
import 'data_rows.dart';
import 'data_state_screen.dart' show backupDaysLabel, dataStateMainCounts;
import 'restore_notice.dart';
import 'warning_box.dart';

/// "Odtwórz z kopii" (ISSUE-007; vault 05_DESIGN/odtworzenie.md): the backup file and the key file from the system
/// "open" window and the passphrase; "Otwórz kopię" checks the backup and shows what it holds — the newest state, and
/// on the row "Stan z dnia" every day state (O3 = B) — and only "Odtwórz stan z …" replaces the phone's data. Taken from
/// Grobing's restore_screen.dart (its ISSUE-009) and split in the two steps of `restore_service.dart` (O1). The look is
/// Flutter's default Material until ISSUE-008.
class RestoreScreen extends StatefulWidget {
  const RestoreScreen({
    super.key,
    required this.restore,
    required this.database,
    required this.location,
    required this.onRestored,
    this.now = DateTime.now,
  });

  final RestoreService restore;

  /// The phone's data now, for the column "w telefonie" and the warning (O4, O6).
  final FriendsheetDatabase database;
  final DataLocation location;

  /// Reopens the app on the restored data, with the notice for "Stan danych" (#1a).
  final Future<void> Function(RestoreNotice notice) onRestored;

  final DateTime Function() now;

  @override
  State<RestoreScreen> createState() => _RestoreScreenState();
}

class _Picked {
  const _Picked(this.uri, this.info);

  final String uri;
  final DocumentInfo info;
}

class _RestoreScreenState extends State<RestoreScreen> {
  final TextEditingController _passphrase = TextEditingController();
  late final Future<DataState> _phone = readDataState(
    widget.database,
    mediaDir: widget.location.mediaDir,
  );

  _Picked? _backupFile;
  _Picked? _keyFile;
  bool _picking = false;
  RestoreOpenStep? _openStep;

  /// Step 1's refusal (#8), or step 2's before the commit point (#23).
  String? _problem;

  /// Step 2 waits for the author's choice.
  OpenedBackup? _opened;
  RestoreDay? _chosen;

  /// Days refused in step 2 because their state did not hold (O9); they stay greyed until the files change.
  final Set<String> _damaged = {};
  bool _replacing = false;
  RestoreStep? _replaceStep;

  static const Map<RestoreOpenStep, String> _openLabels = {
    RestoreOpenStep.checkingSpace: 'Sprawdzam miejsce w telefonie…',
    // The same scrypt as the setup: vault konfiguracja-kopii.md, step 1 — no number, the measurements differ twofold.
    RestoreOpenStep.unlockingKey:
        'Otwieram plik klucza hasłem — to potrwa do minuty…',
    RestoreOpenStep.copying: 'Pobieram plik kopii…',
    RestoreOpenStep.decrypting: 'Odszyfrowuję i rozpakowuję kopię…',
    RestoreOpenStep.verifying:
        'Sprawdzam sumy kontrolne, bazę i odcisk danych…',
    RestoreOpenStep.readingDays: 'Czytam stany z poprzednich dni…',
  };

  static const Map<RestoreStep, String> _replaceLabels = {
    RestoreStep.migrating: 'Przenoszę dane do tej wersji aplikacji…',
    RestoreStep.replacing: 'Zastępuję dane…',
  };

  bool get _busy => _picking || _openStep != null || _replacing;

  @override
  void initState() {
    super.initState();
    _passphrase.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _passphrase.dispose();
    // The opened backup is the author's data in the clear: it never outlives the screen (O10). After a restore the
    // swap has already taken it.
    unawaited(widget.restore.discard());
    super.dispose();
  }

  Future<_Picked?> _pick() async {
    setState(() {
      _picking = true;
      _problem = null;
    });
    try {
      final String? uri = await widget.restore.pickFile();
      if (uri == null) return null;
      return _Picked(uri, await widget.restore.describe(uri));
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => _problem = 'Nie udało się wybrać pliku (${e.runtimeType}).',
        );
      }
      return null;
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _open() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _problem = null;
      _openStep = RestoreOpenStep.checkingSpace;
    });
    try {
      final OpenedBackup opened = await widget.restore.open(
        backupUri: _backupFile!.uri,
        keyUri: _keyFile!.uri,
        passphrase: _passphrase.text,
        onStep: (step) {
          if (mounted) setState(() => _openStep = step);
        },
      );
      // O10: the passphrase is not needed any more.
      _passphrase.clear();
      if (!mounted) {
        unawaited(widget.restore.discard());
        return;
      }
      setState(() {
        _opened = opened;
        _chosen = opened.newest;
        // Days refused belong to the backup they were refused in, not to the one just opened (ui re-review).
        _damaged.clear();
      });
    } on BackupException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } on Object catch (e) {
      // Errors too, not only exceptions (ui review, ISSUE-006): scrypt failing for memory arrives as an Error.
      if (mounted) {
        setState(
          () => _problem = 'Odtworzenie nie powiodło się (${e.runtimeType}).',
        );
      }
    } finally {
      if (mounted) setState(() => _openStep = null);
    }
  }

  /// "Wybierz inne pliki" (#11): back to step 1 with the files chosen and an empty passphrase.
  Future<void> _otherFiles() async {
    setState(() {
      _opened = null;
      _chosen = null;
      _problem = null;
      _damaged.clear();
    });
    await widget.restore.discard();
  }

  Future<void> _chooseDay() async {
    final OpenedBackup opened = _opened!;
    final RestoreDay? day = await showModalBottomSheet<RestoreDay>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) =>
          _DaySheet(days: opened.days, chosen: _chosen!, damaged: _damaged),
    );
    if (day != null && mounted) {
      setState(() {
        _chosen = day;
        _problem = null;
      });
    }
  }

  Future<bool> _confirmReplace(String day) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Zastąpić dane w telefonie?'),
          content: Text(
            'Dane w telefonie zastąpi stan z $day. Tego nie da się cofnąć.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Anuluj'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Zastąp dane'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _replace({required bool confirm}) async {
    final OpenedBackup opened = _opened!;
    final RestoreDay day = _chosen!;
    if (confirm && !await _confirmReplace(day.day)) return;
    if (!mounted) return;
    setState(() {
      _problem = null;
      _replacing = true;
      _replaceStep = null;
    });
    try {
      final RestoreResult result = await widget.restore.restore(
        opened,
        day,
        onStep: (step) {
          if (mounted) setState(() => _replaceStep = step);
        },
      );
      await widget.onRestored(RestoreNotice.restored(result));
    } on Object catch (e) {
      final String message = e is BackupException
          ? e.message
          : 'Odtworzenie nie powiodło się (${e.runtimeType}).';
      if (widget.restore.databaseClosed) {
        // Past the commit point the data on disk decides; reopen whatever it is.
        await widget.onRestored(RestoreNotice.interrupted(message));
        return;
      }
      if (!mounted) return;
      setState(() {
        _problem = message;
        if (e is RestoreOpenedGone) {
          // Nothing left to restore from: back to step 1, the files still chosen, where "Otwórz kopię" is (ui review).
          _opened = null;
          _chosen = null;
        } else if (e is RestoreDayDamaged) {
          // Greyed in the sheet from now on, and its button off (O9).
          _damaged.add(day.day);
        }
      });
    } finally {
      if (mounted) {
        setState(() {
          _replacing = false;
          _replaceStep = null;
        });
      }
    }
  }

  static String _describe(_Picked? picked) {
    if (picked == null) return 'nie wybrano';
    final String name = picked.info.name ?? 'wybrany plik';
    final int? size = picked.info.size;
    return size == null ? name : '$name · ${_size(size)}';
  }

  /// A number and its unit never part at large text.
  static String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} MB';

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextStyle? body = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurface,
    );
    final TextStyle? help = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return PopScope(
      // O11: no way back while a step runs.
      canPop: !(_openStep != null || _replacing),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Odtwórz z kopii'),
          leading: _openStep != null || _replacing
              ? const IconButton(onPressed: null, icon: BackButtonIcon())
              : null,
        ),
        body: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            32 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Text(
              'Odtworzenie zastępuje dane w telefonie danymi z kopii. Potrzebne są trzy rzeczy: plik kopii '
              // A non-breaking hyphen (U+2011): at large text a file name never splits in the middle (ISSUE-030).
              '(friendsheet‑kopia.age), plik klucza (friendsheet‑klucz.age) i hasło.',
              style: body,
            ),
            const SizedBox(height: 12),
            Text(
              'Najpierw aplikacja otwiera kopię i ją sprawdza: hasło, sumy kontrolne, spójność bazy, liczby i odcisk '
              'danych. Potem pokazuje, co jest w kopii. Do tej chwili nic w telefonie się nie zmienia.',
              style: body,
            ),
            const SizedBox(height: 12),
            // Grobing SPIKE-003 (M6) and its ISSUE-009, qa note 2.
            Text(
              'Na nowym telefonie folder Dysku w oknie wyboru bywa przez kilka minut pusty. Wtedy dotknij lupy u góry '
              'okna i wpisz „friendsheet”. Kopia zrobiona przed chwilą na innym telefonie może jeszcze nie być '
              'w chmurze.',
              style: help,
            ),
            const SizedBox(height: 8),
            if (_opened case final OpenedBackup opened)
              ..._contents(context, opened, body, help)
            else
              ..._choice(context, help),
          ],
        ),
      ),
    );
  }

  /// Step 1 (#5–#10).
  List<Widget> _choice(BuildContext context, TextStyle? help) {
    final bool ready =
        _backupFile != null &&
        _keyFile != null &&
        _passphrase.text.isNotEmpty &&
        !_busy;
    return [
      LabelValueRow(label: 'Plik kopii', value: _describe(_backupFile)),
      _outlined(
        'Wybierz plik kopii',
        _busy
            ? null
            : () async {
                final _Picked? picked = await _pick();
                if (picked != null && mounted) {
                  setState(() => _backupFile = picked);
                }
              },
      ),
      const SizedBox(height: 8),
      LabelValueRow(label: 'Plik klucza', value: _describe(_keyFile)),
      _outlined(
        'Wybierz plik klucza',
        _busy
            ? null
            : () async {
                final _Picked? picked = await _pick();
                if (picked != null && mounted) {
                  setState(() => _keyFile = picked);
                }
              },
      ),
      const SizedBox(height: 20),
      TextField(
        controller: _passphrase,
        enabled: !_busy,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        keyboardType: TextInputType.visiblePassword,
        textInputAction: TextInputAction.done,
        decoration: const InputDecoration(
          labelText: 'Hasło',
          border: OutlineInputBorder(),
        ),
      ),
      if (_problem != null)
        WarningBox([
          _problem!,
          'Dane w telefonie są nietknięte.',
        ], prefixed: false),
      const SizedBox(height: 16),
      if (_openStep != null)
        _progress(_openLabels[_openStep]!, help)
      else
        _filled('Otwórz kopię', ready ? _open : null),
    ];
  }

  /// Step 2 (#11–#23).
  List<Widget> _contents(
    BuildContext context,
    OpenedBackup opened,
    TextStyle? body,
    TextStyle? help,
  ) {
    final RestoreDay chosen = _chosen!;
    final DateTime now = widget.now();
    return [
      LabelValueRow(
        label: 'Plik kopii',
        value:
            '${_backupFile?.info.name ?? 'wybrany plik'} · ${_size(opened.backupSize)}',
      ),
      LabelValueRow(label: 'Plik klucza', value: _describe(_keyFile)),
      TextButton(
        style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        onPressed: _replacing ? null : _otherFiles,
        child: const Text('Wybierz inne pliki'),
      ),
      const Divider(height: 24),
      const SectionHeader('W kopii'),
      LabelValueRow(label: 'Kopia z', value: formatLocal(opened.createdAt)),
      // Under the date, not under the label (ui review of ISSUE-006, row ISSUE-008 in the backlog).
      Text(
        daysAgo(opened.createdAt, now),
        textAlign: TextAlign.end,
        style: help,
      ),
      LabelValueRow(
        label: 'Stany bazy w kopii',
        value: backupDaysLabel(
          opened.stateCount,
          opened.oldestDay ?? opened.days.last.day,
        ),
      ),
      _DayRow(
        chosen: chosen,
        onTap: opened.days.length > 1 && !_replacing ? _chooseDay : null,
      ),
      FutureBuilder<DataState>(
        future: _phone,
        builder: (context, snapshot) =>
            _stateOf(context, chosen, snapshot, body, help),
      ),
    ];
  }

  /// #17–#23 for the chosen state, against the phone's data.
  Widget _stateOf(
    BuildContext context,
    RestoreDay chosen,
    AsyncSnapshot<DataState> phone,
    TextStyle? body,
    TextStyle? help,
  ) {
    if (phone.connectionState != ConnectionState.done) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final DataState? state = phone.data;
    final bool unreadable = state == null;
    final bool phoneHasData =
        state != null &&
        (state.mediaFileCount > 0 || state.rowCounts.values.any((n) => n > 0));
    final Map<String, int> counts = chosen.rowCounts!;
    final List<String> labels = [for (final (l, _) in dataStateMainCounts) l];
    final int appVersion = widget.restore.schemaVersion;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CountsTable(
          labels: labels,
          left: {for (final (l, t) in dataStateMainCounts) l: counts[t] ?? 0},
          right: {
            for (final (l, t) in dataStateMainCounts)
              l: state == null ? null : state.rowCounts[t] ?? 0,
          },
          leftName: 'w kopii',
          rightName: 'w telefonie',
          // O4: on an empty phone almost every row differs, and the sign would say nothing.
          markDifferences: phoneHasData,
          color: Theme.of(context).colorScheme.onSurface,
        ),
        const SizedBox(height: 4),
        LabelValueRow(label: 'Wersja bazy', value: '${chosen.schemaVersion}'),
        LabelValueRow(
          label: 'Odcisk danych',
          value: chosen.fingerprint.substring(0, 16),
          monospace: true,
        ),
        if (chosen.schemaVersion < appVersion)
          Text(
            'Ten stan ma starszą wersję bazy (${chosen.schemaVersion}). Aplikacja przeniesie dane do wersji '
            '$appVersion, więc odcisk po odtworzeniu będzie inny niż w kopii. Liczby zostaną te same.',
            style: help,
          ),
        if (unreadable)
          const WarningBox([
            'nie udało się odczytać danych w telefonie. Odtworzenie zastąpi je w całości.',
          ])
        else if (phoneHasData)
          const WarningBox([
            // A non-breaking space keeps the quoted column name in one piece.
            'w telefonie są dane (kolumna „w telefonie”). Odtworzenie zastąpi je w całości. Tego nie da się '
                'cofnąć.',
          ]),
        if (_problem != null)
          WarningBox([
            _problem!,
            'Dane w telefonie są nietknięte.',
          ], prefixed: false),
        const SizedBox(height: 16),
        if (_replacing)
          _progress(
            _replaceLabels[_replaceStep ?? RestoreStep.replacing]!,
            help,
          )
        else
          _filled(
            'Odtwórz stan z ${chosen.day}',
            _damaged.contains(chosen.day)
                ? null
                : () => _replace(confirm: phoneHasData || unreadable),
          ),
      ],
    );
  }

  static Widget _outlined(String label, VoidCallback? onPressed) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: OutlinedButton(
      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      onPressed: onPressed,
      child: Text(label),
    ),
  );

  static Widget _filled(String label, VoidCallback? onPressed) => FilledButton(
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
    onPressed: onPressed,
    child: Text(label, textAlign: TextAlign.center),
  );

  static Widget _progress(String label, TextStyle? style) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48),
    child: Row(
      children: [
        const SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 3),
        ),
        const SizedBox(width: 16),
        Expanded(child: Text(label, style: style)),
      ],
    ),
  );
}

/// #15: "Stan z dnia" with the chosen day; the whole row is the touch target and opens the sheet (O3 = B). With one
/// state in the backup it shows the day and nothing to open.
class _DayRow extends StatelessWidget {
  const _DayRow({required this.chosen, required this.onTap});

  final RestoreDay chosen;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Semantics(
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          // Like `LabelValueRow`: the value keeps its own width, up to 60 % of the row; the label takes the rest.
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                Expanded(
                  child: Text(
                    'Stan z dnia',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.6,
                  ),
                  child: Text.rich(
                    _dayLabel(chosen, theme),
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                if (onTap != null) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.expand_more, color: theme.colorScheme.primary),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The day in the text's colour and, for the newest, " · najnowszy" in the helper colour — a note to the value, like
/// "dziś" under a date (#15–#16; ui review of ISSUE-007, done in ISSUE-030).
TextSpan _dayLabel(RestoreDay day, ThemeData theme) => TextSpan(
  text: day.day,
  children: [
    if (day.newest)
      TextSpan(
        text: ' · najnowszy',
        style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
      ),
  ],
);

/// #16: every state of the backup, newest first, with the meetings, notes and people of each (O5); a damaged one is
/// greyed and cannot be chosen (O9). Choosing closes the sheet — the day already chosen too (ui review U2: a radio list
/// ignores a tap on its selected row, and the sheet would stay open).
class _DaySheet extends StatefulWidget {
  const _DaySheet({
    required this.days,
    required this.chosen,
    required this.damaged,
  });

  final List<RestoreDay> days;
  final RestoreDay chosen;

  /// Days refused in step 2 because their state did not hold once checked (O9).
  final Set<String> damaged;

  @override
  State<_DaySheet> createState() => _DaySheetState();
}

class _DaySheetState extends State<_DaySheet> {
  final GlobalKey _chosenKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // The chosen day is in view when the sheet opens (odtworzenie.md → States, 30 days).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? target = _chosenKey.currentContext;
      if (target != null && target.mounted) {
        Scrollable.ensureVisible(target, alignment: 0.5);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text('Stan z dnia', style: theme.textTheme.titleMedium),
          ),
          Flexible(
            child: RadioGroup<RestoreDay>(
              groupValue: widget.chosen,
              // A tap on the chosen row comes as null (toggleable): the same choice.
              onChanged: (day) =>
                  Navigator.of(context).pop(day ?? widget.chosen),
              child: SingleChildScrollView(
                padding: EdgeInsets.only(
                  bottom: 16 + MediaQuery.paddingOf(context).bottom,
                ),
                child: Column(
                  children: [
                    for (final RestoreDay day in widget.days)
                      RadioListTile<RestoreDay>(
                        key: identical(day, widget.chosen) ? _chosenKey : null,
                        value: day,
                        toggleable: true,
                        enabled: !_isDamaged(day),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                        ),
                        title: Text.rich(_dayLabel(day, theme)),
                        subtitle: Text(_counts(day)),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  bool _isDamaged(RestoreDay day) =>
      day.damaged || widget.damaged.contains(day.day);

  String _counts(RestoreDay day) {
    final Map<String, int>? c = day.rowCounts;
    if (c == null || _isDamaged(day)) return 'stan uszkodzony';
    // A label and its number never part at large text (stan-danych.md → States, skrajny); lines break at the dots.
    return 'spotkania ${c['meetings'] ?? 0} · notatki ${c['notes'] ?? 0} · '
        'osoby ${c['persons'] ?? 0}';
  }
}
