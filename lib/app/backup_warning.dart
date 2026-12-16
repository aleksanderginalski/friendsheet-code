import '../backup/backup_settings.dart';
import 'data_rows.dart';

// The backup warning of "Stan danych" (#8, vault 05_DESIGN/stan-danych.md) — since ISSUE-009 also on the start screen
// (05_DESIGN/ekran-startowy.md S4, D16 = yes): the same container and the same sentences in both places.

/// The warning of AC-4: no backup yet (decision D3), or the last one more than 7 × 24 h ago — an absolute duration,
/// so a change of summer time inside the week does not move it. Null when the backup is fresh.
String? backupWarning(DateTime? lastSuccess, DateTime now) {
  if (lastSuccess == null) {
    return 'kopii jeszcze nie było. Dane w aplikacji nie mają kopii poza telefonem.';
  }
  final Duration age = now.difference(lastSuccess);
  if (age <= const Duration(days: 7)) return null;
  return 'ostatnia kopia ma ${age.inDays} dni. Zmiany z tego czasu nie mają kopii poza telefonem.';
}

/// The sentences of the warning (#8), in their order: (1) the failed attempt, when it is later than the last success;
/// (2) the age of the backup ([backupWarning]). Empty when there is nothing to warn about.
List<String> backupWarningSentences(BackupSettings? settings, DateTime now) => [
  if (settings != null && settings.lastAttemptFailed)
    'ostatnia próba kopii (${formatLocal(settings.lastFailureAt!)}) nie powiodła się: ${settings.lastFailure}',
  ?backupWarning(settings?.lastSuccessAt, now),
];
