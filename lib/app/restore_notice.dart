import 'package:flutter/material.dart';

import '../backup/restore_service.dart';
import 'data_rows.dart';

/// What "Stan danych" says right after a restore (vault 05_DESIGN/stan-danych.md #1a, odtworzenie.md O7): lives until
/// the author leaves the screen, never saved. Texts from Grobing's restore_screen.dart (`_notice`).
class RestoreNotice {
  const RestoreNotice._({
    required this.failed,
    required this.heading,
    this.fingerprint,
    this.fingerprintBefore = '',
    this.fingerprintAfter = '',
    this.backup,
  });

  /// After a restore that finished: what was restored, its fingerprint, and what the backup does now.
  factory RestoreNotice.restored(RestoreResult result) {
    final String fingerprint = result.dataFingerprint.substring(0, 16);
    final bool migrated = result.schemaFrom != result.schemaTo;
    return RestoreNotice._(
      failed: false,
      heading: result.day == null
          ? 'Odtworzono kopię z ${formatLocal(result.createdAt)}.'
          : 'Odtworzono stan z ${result.day} z kopii z ${formatLocal(result.createdAt)}.',
      fingerprint: fingerprint,
      fingerprintBefore: migrated
          ? 'Dane przeniesione z wersji ${result.schemaFrom} do ${result.schemaTo}, więc odcisk niżej różni się od '
                'odcisku w kopii ('
          : 'Odcisk danych w kopii: ',
      fingerprintAfter: migrated ? ').' : ' — ten sam co niżej.',
      backup: switch (result.backup) {
        RestoredBackup.kept =>
          'Kopia działa jak dotąd: ten sam klucz, ten sam plik.',
        RestoredBackup.continued =>
          'Kopia działa dalej tym samym kluczem, do pliku, z którego odtworzono.',
        RestoredBackup.notConfigured =>
          'Kopia nie jest skonfigurowana: Dysk nie pozwolił zapisywać do tego pliku. Skonfiguruj ją niżej — nowa '
              'konfiguracja utworzy nowy klucz.',
      },
    );
  }

  /// After an error past the commit point: the app read its data again, old or new in whole.
  factory RestoreNotice.interrupted(String message) => RestoreNotice._(
    failed: true,
    heading:
        'Odtworzenie zostało przerwane: $message Aplikacja wczytała dane od nowa — sprawdź odcisk danych.',
  );

  final bool failed;
  final String heading;

  /// The first 16 signs of the restored state's fingerprint, set in monospace between the two texts.
  final String? fingerprint;
  final String fingerprintBefore;
  final String fingerprintAfter;
  final String? backup;
}

/// #1a: a panel like the import's result — after a success on `surfaceContainer` with ✓, after an interruption in the
/// warning colours with an icon; never the colour alone.
class RestoreNoticePanel extends StatelessWidget {
  const RestoreNoticePanel(this.notice, {super.key});

  final RestoreNotice notice;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final TextTheme text = Theme.of(context).textTheme;
    final Color background = notice.failed
        ? colors.errorContainer
        : colors.surfaceContainer;
    final Color foreground = notice.failed
        ? colors.onErrorContainer
        : colors.onSurface;
    final Color muted = notice.failed
        ? colors.onErrorContainer
        : colors.onSurfaceVariant;
    final String? fingerprint = notice.fingerprint;
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                notice.failed
                    ? Icons.error_rounded
                    : Icons.check_circle_rounded,
                color: foreground,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  notice.heading,
                  style: text.titleSmall?.copyWith(color: foreground),
                ),
              ),
            ],
          ),
          if (fingerprint != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: notice.fingerprintBefore),
                    TextSpan(
                      text: fingerprint,
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                    TextSpan(text: notice.fingerprintAfter),
                  ],
                ),
                style: text.bodyMedium?.copyWith(color: foreground),
              ),
            ),
          if (notice.backup case final String backup)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                backup,
                style: text.bodyMedium?.copyWith(color: muted),
              ),
            ),
        ],
      ),
    );
  }
}
