import 'dart:convert';
import 'dart:io';

// Taken from Grobing's backup_settings.dart; ISSUE-006 adds the day states of the last successful backup (decision D12
// of vault 05_DESIGN/stan-danych.md).

/// What the app remembers about the backup. Kept in `backup.json` next to the database, **not in it**: a backup time
/// inside the database would change the data fingerprint with every backup and need a schema migration. Holds no
/// secret — never the passphrase, never the secret key; the recipient is a public key.
class BackupSettings {
  const BackupSettings({
    required this.recipient,
    required this.documentUri,
    this.lastSuccessAt,
    this.lastSuccessStamp,
    this.lastSuccessInBackground = false,
    this.lastSuccessDays,
    this.lastSuccessOldestDay,
    this.lastFailureAt,
    this.lastFailure,
  });

  factory BackupSettings.fromJson(Map<String, Object?> json) => BackupSettings(
    recipient: json['recipient']! as String,
    documentUri: json['document_uri']! as String,
    lastSuccessAt: _time(json['last_success_at']),
    lastSuccessStamp: json['last_success_stamp'] as String?,
    lastSuccessInBackground:
        json['last_success_in_background'] as bool? ?? false,
    lastSuccessDays: json['last_success_days'] as int?,
    lastSuccessOldestDay: json['last_success_oldest_day'] as String?,
    lastFailureAt: _time(json['last_failure_at']),
    lastFailure: json['last_failure'] as String?,
  );

  /// The X25519 public key the backup is encrypted to (`age1…`).
  final String recipient;

  /// The backup file the author placed in the system "save as" window, with a persisted permission.
  final String documentUri;

  /// When the provider (e.g. Google Drive) last accepted the whole file — not when it reached the cloud; the app
  /// cannot see that.
  final DateTime? lastSuccessAt;

  /// The data stamp (`data_stamp.dart`) taken right before the last successful backup's snapshot: a different stamp
  /// now means data the backup does not have. Null before the first backup — read as "changed".
  final String? lastSuccessStamp;

  /// Whether the last successful backup was the background one, for the screen ("(w tle)").
  final bool lastSuccessInBackground;

  /// How many day states the last successful backup holds, and the oldest day (`YYYY-MM-DD`) — "Stany bazy w kopii".
  final int? lastSuccessDays;
  final String? lastSuccessOldestDay;

  final DateTime? lastFailureAt;

  /// Polish, for the screen; no data, no paths, no secrets.
  final String? lastFailure;

  bool get lastAttemptFailed =>
      lastFailureAt != null &&
      (lastSuccessAt == null || lastFailureAt!.isAfter(lastSuccessAt!));

  BackupSettings succeeded(
    DateTime at, {
    required String stamp,
    required bool inBackground,
    required int days,
    required String? oldestDay,
  }) => BackupSettings(
    recipient: recipient,
    documentUri: documentUri,
    lastSuccessAt: at,
    lastSuccessStamp: stamp,
    lastSuccessInBackground: inBackground,
    lastSuccessDays: days,
    lastSuccessOldestDay: oldestDay,
    lastFailureAt: lastFailureAt,
    lastFailure: lastFailure,
  );

  BackupSettings failed(DateTime at, String reason) => BackupSettings(
    recipient: recipient,
    documentUri: documentUri,
    lastSuccessAt: lastSuccessAt,
    lastSuccessStamp: lastSuccessStamp,
    lastSuccessInBackground: lastSuccessInBackground,
    lastSuccessDays: lastSuccessDays,
    lastSuccessOldestDay: lastSuccessOldestDay,
    lastFailureAt: at,
    lastFailure: reason,
  );

  Map<String, Object?> toJson() => {
    'recipient': recipient,
    'document_uri': documentUri,
    'last_success_at': lastSuccessAt?.toUtc().toIso8601String(),
    'last_success_stamp': lastSuccessStamp,
    'last_success_in_background': lastSuccessInBackground,
    'last_success_days': lastSuccessDays,
    'last_success_oldest_day': lastSuccessOldestDay,
    'last_failure_at': lastFailureAt?.toUtc().toIso8601String(),
    'last_failure': lastFailure,
  };

  static DateTime? _time(Object? value) =>
      value == null ? null : DateTime.parse(value as String);
}

/// Reads and writes [BackupSettings] in one JSON file.
class BackupSettingsStore {
  const BackupSettingsStore(this.file);

  final File file;

  /// Null while the backup is not configured.
  Future<BackupSettings?> read() async {
    if (!await file.exists()) return null;
    return BackupSettings.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, Object?>,
    );
  }

  /// Written next to the target and renamed over it, so a crash never leaves half a file.
  Future<void> write(BackupSettings settings) async {
    final File temporary = File('${file.path}.tmp');
    await temporary.parent.create(recursive: true);
    await temporary.writeAsString(jsonEncode(settings.toJson()), flush: true);
    await temporary.rename(file.path);
  }
}
