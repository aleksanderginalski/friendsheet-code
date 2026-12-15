import 'package:flutter/material.dart';

import '../backup/backup_archive.dart';
import '../backup/backup_service.dart';
import '../backup/backup_settings.dart';
import 'warning_box.dart';

/// "Konfiguracja kopii" (ISSUE-006; vault 05_DESIGN/konfiguracja-kopii.md): the passphrase twice, then two "save as"
/// windows — the key file, then the backup file — and the first backup. Taken from Grobing's backup_setup_screen.dart;
/// the look is Flutter's default Material until ISSUE-008: colours only from the theme's colour scheme.
class BackupSetupScreen extends StatefulWidget {
  const BackupSetupScreen({
    super.key,
    required this.backup,
    this.replacesExisting = false,
  });

  final BackupService backup;

  /// Setting up again makes a new key: the old key file will not open new backups (#5).
  final bool replacesExisting;

  @override
  State<BackupSetupScreen> createState() => _BackupSetupScreenState();
}

class _BackupSetupScreenState extends State<BackupSetupScreen> {
  final TextEditingController _passphrase = TextEditingController();
  final TextEditingController _repeat = TextEditingController();
  final FocusNode _passphraseFocus = FocusNode();
  final FocusNode _repeatFocus = FocusNode();
  BackupSetupStep? _step;
  String? _passphraseError;
  String? _repeatError;
  String? _problem;

  /// The steps of #8, in their order.
  static const Map<BackupSetupStep, String> _stepLabels = {
    // No number (ui review, ISSUE-006): 30.9 s measured on the emulator, about 14 s in Grobing, the phone not yet
    // measured — an upper bound that is never exceeded reads as fast, a promise exceeded reads as a hang.
    BackupSetupStep.protectingKey:
        'Zabezpieczam klucz hasłem — to potrwa do minuty…',
    BackupSetupStep.savingKey:
        'Wybierz miejsce na plik klucza: Dysk Google, folder na kopię.',
    BackupSetupStep.savingBackup:
        'Wybierz miejsce na plik kopii: ten sam folder w Dysku Google.',
    BackupSetupStep.firstBackup: 'Robię pierwszą kopię…',
  };

  @override
  void dispose() {
    _passphrase.dispose();
    _repeat.dispose();
    _passphraseFocus.dispose();
    _repeatFocus.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    // Each message under the field it concerns (decision K5); the steps do not start.
    if (_passphrase.text.isEmpty) {
      setState(() {
        _passphraseError = 'Wpisz hasło.';
        _repeatError = null;
      });
      _passphraseFocus.requestFocus();
      return;
    }
    if (_passphrase.text != _repeat.text) {
      setState(() {
        _passphraseError = null;
        _repeatError = 'Hasła się różnią.';
      });
      _repeatFocus.requestFocus();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _passphraseError = null;
      _repeatError = null;
      _problem = null;
      _step = BackupSetupStep.protectingKey;
    });
    try {
      final BackupSettings? configured = await widget.backup.setUp(
        _passphrase.text,
        onStep: (step) {
          if (mounted) setState(() => _step = step);
        },
      );
      if (!mounted) return;
      if (configured == null) {
        setState(
          () => _problem = 'Przerwano — konfiguracja kopii nie powstała.',
        );
      } else {
        // Configured, even when the first backup failed: "Stan danych" shows that attempt and its reason (#8).
        Navigator.of(context).pop(true);
      }
    } on BackupException catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } on Object catch (e) {
      // Errors too, not only exceptions (ui review, ISSUE-006): scrypt failing for memory in its isolate arrives as an
      // Error, and without this the progress vanished with no word. No details on screen: they could carry paths; the
      // type is enough to report.
      if (mounted) {
        setState(
          () => _problem = 'Konfiguracja nie powiodła się (${e.runtimeType}).',
        );
      }
    } finally {
      if (mounted) setState(() => _step = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool busy = _step != null;
    final ThemeData theme = Theme.of(context);
    final TextStyle? body = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurface,
    );
    final TextStyle? stepStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Konfiguracja kopii'),
          leading: busy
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
              'Kopia to jeden zaszyfrowany plik w Twoim Dysku Google. Każda kopia go nadpisuje, a w środku są też '
              'stany bazy z ostatnich 30 dni. Szyfruje go telefon, więc Dysk dostaje tylko zaszyfrowany plik.',
              style: body,
            ),
            const SizedBox(height: 12),
            Text(
              'Do otwarcia kopii potrzebne są trzy rzeczy: plik kopii, plik klucza i hasło. Bez hasła albo pliku '
              'klucza kopii nie otworzysz — hasła nie da się odzyskać. Hasło zapisz poza telefonem i poza Dyskiem.',
              style: body,
            ),
            const SizedBox(height: 12),
            Text(
              'System dwa razy zapyta, gdzie zapisać plik: najpierw plik klucza, potem plik kopii. Wybierz Dysk '
              'Google, ten sam folder.',
              style: body,
            ),
            if (widget.replacesExisting)
              const WarningBox([
                'nowa konfiguracja tworzy nowy klucz. Poprzedni plik klucza nie otworzy nowych kopii. Poprzednia '
                    'kopia zostaje w Dysku i otwiera ją tylko poprzedni klucz.',
              ]),
            const SizedBox(height: 20),
            TextField(
              controller: _passphrase,
              focusNode: _passphraseFocus,
              enabled: !busy,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.next,
              onChanged: (_) {
                if (_passphraseError != null) {
                  setState(() => _passphraseError = null);
                }
              },
              onSubmitted: (_) => _repeatFocus.requestFocus(),
              decoration: InputDecoration(
                labelText: 'Hasło',
                border: const OutlineInputBorder(),
                errorText: _passphraseError,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _repeat,
              focusNode: _repeatFocus,
              enabled: !busy,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.done,
              onChanged: (_) {
                if (_repeatError != null) setState(() => _repeatError = null);
              },
              decoration: InputDecoration(
                labelText: 'Powtórz hasło',
                border: const OutlineInputBorder(),
                errorText: _repeatError,
              ),
            ),
            if (busy)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Text(_stepLabels[_step]!, style: stepStyle),
                    ),
                  ],
                ),
              ),
            if (_problem != null) WarningBox([_problem!], prefixed: false),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: busy ? null : _start,
              child: const Text('Utwórz klucz i pierwszą kopię'),
            ),
          ],
        ),
      ),
    );
  }
}
