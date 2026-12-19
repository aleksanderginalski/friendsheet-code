import 'dart:io';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../meetings/deletion.dart';
import '../meetings/notes.dart';
import 'accessibility_time.dart';

/// How long the bar with "Cofnij" stays (D3 = U1, stop #1 of ISSUE-010 — as Grobing's K2, "4 s").
const Duration undoBarTime = Duration(seconds: 4);

/// How long a bar without an action stays ("Zapisano zmiany.").
const Duration infoBarTime = Duration(seconds: 4);

/// The bar after a deletion (vault 05_DESIGN/spotkanie.md #P8; taken from Grobing's lib/app/widgets/deletion.dart):
/// [message] and "Cofnij" for [undoBarTime], or as long as "Czas na działanie" asks; with a screen reader on it stays
/// until it is touched (WCAG 2.2 SC 2.2.1). Flutter 3.41 keeps every bar with an action until it is touched
/// (`SnackBar.persist` defaults to true then), so the time is given here. "Cofnij" puts back what [snapshot] took, then
/// [onRestored]; when that fails — also when a photo's file in [mediaDir] is gone (ISSUE-017) — the bar says so and
/// points to the restore.
Future<void> showUndoBar(
  ScaffoldMessengerState messenger, {
  required FriendsheetDatabase database,
  required String message,
  required MeetingSnapshot snapshot,
  Directory? mediaDir,
  VoidCallback? onRestored,
}) => _showUndo(
  messenger,
  message: message,
  restore: () => restoreMeeting(database, snapshot, mediaDir: mediaDir),
  restored: 'Przywrócono spotkanie.',
  failed:
      'Nie udało się przywrócić spotkania. Jest w kopii: ⋮ → Odtwórz z kopii.',
  onRestored: onRestored,
);

/// The bar after a note was deleted (spotkanie.md #P8n, ISSUE-011 D3 = a): "Usunięto notatkę." and "Cofnij" — the same
/// time and the same screen-reader rule as after a meeting; "Cofnij" puts the note back in its place.
Future<void> showNoteUndoBar(
  ScaffoldMessengerState messenger, {
  required FriendsheetDatabase database,
  required NoteSnapshot snapshot,
  VoidCallback? onRestored,
}) => _showUndo(
  messenger,
  message: 'Usunięto notatkę.',
  restore: () => restoreNote(database, snapshot),
  restored: 'Przywrócono notatkę.',
  failed:
      'Nie udało się przywrócić notatki. Jest w kopii: ⋮ → Odtwórz z kopii.',
  onRestored: onRestored,
);

/// The same bar for what a person's screen deletes (ISSUE-012, osoba.md #R14, lista-osob.md #LO10): a nickname, a
/// birthday, a person written down nowhere. [restore] puts back what was taken; [restored] and [failed] say how it went.
Future<void> showRestoreBar(
  ScaffoldMessengerState messenger, {
  required String message,
  required Future<void> Function() restore,
  required String restored,
  required String failed,
  VoidCallback? onRestored,
}) => _showUndo(
  messenger,
  message: message,
  restore: restore,
  restored: restored,
  failed: failed,
  onRestored: onRestored,
);

Future<void> _showUndo(
  ScaffoldMessengerState messenger, {
  required String message,
  required Future<void> Function() restore,
  required String restored,
  required String failed,
  VoidCallback? onRestored,
}) async {
  final Duration time = await recommendedTimeout(undoBarTime);
  if (!messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      _bar(
        messenger,
        time: time,
        message: message,
        maxLines: 1,
        action: SnackBarAction(
          label: 'Cofnij',
          onPressed: () async {
            try {
              await restore();
            } on Object {
              if (!messenger.mounted) return;
              messenger.showSnackBar(
                _bar(
                  messenger,
                  time: time,
                  message: failed,
                  action: SnackBarAction(label: 'OK', onPressed: () {}),
                  // The only pointer to getting it back: it stays until "OK" (spotkanie.md → States, przegląd `ui`
                  // 2026-12-16; WCAG 2.2 SC 2.2.1).
                  persist: true,
                ),
              );
              return;
            }
            onRestored?.call();
            if (!messenger.mounted) return;
            messenger.showSnackBar(
              _bar(
                messenger,
                time: const Duration(seconds: 2),
                message: restored,
              ),
            );
          },
        ),
      ),
    );
}

/// A bar without an action: "Zapisano zmiany.", "Zapisano notatkę.", "Nie usunięto spotkania. Spróbuj jeszcze raz."
Future<void> showInfoBar(
  ScaffoldMessengerState messenger,
  String message,
) async {
  final Duration time = await recommendedTimeout(infoBarTime, controls: false);
  if (!messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(_bar(messenger, time: time, message: message));
}

/// A bar of style D (theme.dart → snackBarTheme). With an action and a screen reader on, it waits to be touched; with
/// [persist], always. The bar after a deletion keeps to one line — a long name ends with an ellipsis (spotkanie.md #P8).
SnackBar _bar(
  ScaffoldMessengerState messenger, {
  required Duration time,
  required String message,
  SnackBarAction? action,
  int? maxLines,
  bool persist = false,
}) => SnackBar(
  duration: time,
  persist:
      persist ||
      action != null && MediaQuery.accessibleNavigationOf(messenger.context),
  // Only "Usunięto „…”." keeps to one line; the other bars wrap, so at 200 % no advice is cut (przegląd `ui`).
  content: Text(
    message,
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
  ),
  action: action,
);
