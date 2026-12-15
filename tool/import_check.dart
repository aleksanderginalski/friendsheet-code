// The import on a PC, with the app's own code, for the check on the real copy (ISSUE-004; again in ISSUE-023):
//
//   dart run tool/import_check.dart <path to firebase-konto.json>
//
// The copy lives outside every repo (friendsheet-agents/.claude/rules/personal-data.md); run this on this computer
// only. The database lives in memory, so no file with the data is ever written. It prints numbers, problems told
// without values, fingerprints and checksums — never a name or a note — because its output may enter a Claude session
// and goes into the task's Verification. Exit code 0 only when everything agrees.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:friendsheet/data/data_state.dart';
import 'package:friendsheet/data/database.dart';
import 'package:friendsheet/import/compare.dart';
import 'package:friendsheet/import/firebase_copy.dart';
import 'package:friendsheet/import/importer.dart';
import 'package:friendsheet/import/polish_day.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tool/import_check.dart <copy.json>');
    exitCode = 64;
    return;
  }
  exitCode = await runImportCheck(File(args.single), stdout) ? 0 : 1;
}

/// Runs the whole check on [file], writing the report to [out]; whether everything agrees.
Future<bool> runImportCheck(File file, StringSink out) async {
  bool ok = true;
  bool check(String what, bool passed) {
    out.writeln('${passed ? 'OK      ' : 'NIEZGODNE'} $what');
    ok &= passed;
    return passed;
  }

  final String sourceBefore = await _sha256(file);

  final FriendsheetDatabase first = FriendsheetDatabase(
    NativeDatabase.memory(),
  );
  final FriendsheetDatabase second = FriendsheetDatabase(
    NativeDatabase.memory(),
  );
  try {
    final ImportReport report = await importCopyFile(first, file);
    if (!report.imported) {
      out.writeln('Import odmówił:');
      for (final ImportProblem p in report.problems) {
        out.writeln('  $p');
      }
      return false;
    }
    final String fingerprint1 = await _fingerprint(first);

    out.writeln('Liczby: w pliku | w bazie');
    for (final String label in controlCountLabels) {
      final int? inFile = report.inFile![label];
      final int? inDatabase = report.inDatabase[label];
      out.writeln(
        '  ${inFile == inDatabase ? ' ' : '!'} $label: $inFile | $inDatabase',
      );
      ok &= inFile == inDatabase;
    }
    final Map<String, Object?> range =
        (await first
                .customSelect(
                  'SELECT MIN(day) AS first, MAX(day) AS last FROM meetings',
                )
                .getSingle())
            .data;
    out.writeln('  dni spotkań: ${range['first']} → ${range['last']}');

    final DataState state = await readDataState(
      first,
      mediaDir: Directory('.'),
      mediaFiles: const [],
    );
    out.writeln('Wiersze tabel (schemat v${state.schemaVersion}):');
    state.rowCounts.forEach((table, rows) => out.writeln('  $table: $rows'));

    final FirebaseCopy copy = readFirebaseCopy(
      jsonDecode(await file.readAsString()),
    ).copy!;
    final List<ImportProblem> diffs = await compareWithCopy(first, copy);
    for (final ImportProblem p in diffs) {
      out.writeln('  różnica: $p');
    }
    check('porównanie pole po polu: ${diffs.length} różnic', diffs.isEmpty);

    // ADR-001: the same file gives the same data — again into the same database, and into a fresh one.
    final bool again = (await importCopyFile(first, file)).imported;
    final String fingerprint2 = await _fingerprint(first);
    final bool fresh = (await importCopyFile(second, file)).imported;
    final String fingerprint3 = await _fingerprint(second);
    out
      ..writeln('Odcisk po imporcie:        $fingerprint1')
      ..writeln('Odcisk po drugim imporcie: $fingerprint2')
      ..writeln('Odcisk w drugiej bazie:    $fingerprint3');
    check(
      'drugi import tego samego pliku: ten sam odcisk',
      again &&
          fresh &&
          fingerprint1 == fingerprint2 &&
          fingerprint1 == fingerprint3,
    );

    // ADR-002: the Polish day against this computer's own calendar (meaningful only in the Polish time zone).
    int differFromLocal = 0;
    int differFromUtc = 0;
    for (final CopyMeeting m in copy.meetings) {
      final String day = polishCalendarDay(m.date);
      if (day != _ymd(m.date.toLocal())) differFromLocal++;
      if (day != _ymd(m.date)) differFromUtc++;
    }
    final DateTime now = DateTime.now();
    out.writeln(
      'Strefa tego komputera: ${now.timeZoneName} (teraz ${now.timeZoneOffset})',
    );
    out.writeln('  dzień w Polsce ≠ dzień w UTC: $differFromUtc spotkań');
    check(
      'dzień w Polsce = dzień w czasie tego komputera: '
      '${copy.meetings.length - differFromLocal} z ${copy.meetings.length}',
      differFromLocal == 0,
    );
  } finally {
    await first.close();
    await second.close();
  }

  final String sourceAfter = await _sha256(file);
  out.writeln('SHA-256 pliku przed: $sourceBefore');
  out.writeln('SHA-256 pliku po:    $sourceAfter');
  check('plik kopii nietknięty', sourceBefore == sourceAfter);
  return ok;
}

Future<String> _fingerprint(FriendsheetDatabase db) async =>
    (await readDataState(
      db,
      mediaDir: Directory('.'),
      mediaFiles: const [],
    )).fingerprint;

Future<String> _sha256(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
