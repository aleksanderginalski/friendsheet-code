import 'dart:async';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../meetings/notes.dart';
import 'lip_button.dart';
import 'sheet_title.dart';
import 'theme.dart';

/// What the note's sheet hands back.
sealed class NoteSheetResult {
  const NoteSheetResult();
}

/// The note was added or corrected: the caller shows "Zapisano notatkę." (spotkanie.md #P9).
class NoteSaved extends NoteSheetResult {
  const NoteSaved();
}

/// The note was deleted: the caller shows the bar with "Cofnij" (spotkanie.md #P8n).
class NoteDeleted extends NoteSheetResult {
  const NoteDeleted(this.snapshot);

  final NoteSnapshot snapshot;
}

/// Opens the sheet "Dopisz notatkę" — or, with [note], "Popraw notatkę" (ISSUE-011, D2 = W1; vault
/// 05_DESIGN/spotkanie.md #P10–#P16). The same sheet over the start screen and over the meeting's screen. [meetingName]
/// and [about] ("wczoraj · Testyna W., Przykładek") remind what the note is about while the keyboard covers the rest.
/// Null — closed without a change.
Future<NoteSheetResult?> showNoteSheet(
  BuildContext context, {
  required FriendsheetDatabase database,
  required int meetingId,
  required String meetingName,
  required String about,
  StoredNote? note,
  DateTime Function() clock = DateTime.now,
}) => showModalBottomSheet<NoteSheetResult>(
  context: context,
  isScrollControlled: true,
  // At 200 % with a long note the sheet grows to the full height: its handle and title stay below the status bar.
  useSafeArea: true,
  // Flutter's own drag closes the sheet with Navigator.pop, past PopScope (bottom_sheet.dart, 3.41.1), and would drop a
  // typed note without the question #P15. The handle below closes through maybePop instead, as "back" does.
  enableDrag: false,
  builder: (_) => _NoteSheet(
    database: database,
    meetingId: meetingId,
    meetingName: meetingName,
    about: about,
    note: note,
    clock: clock,
  ),
);

class _NoteSheet extends StatefulWidget {
  const _NoteSheet({
    required this.database,
    required this.meetingId,
    required this.meetingName,
    required this.about,
    required this.note,
    required this.clock,
  });

  final FriendsheetDatabase database;
  final int meetingId;
  final String meetingName;
  final String about;
  final StoredNote? note;
  final DateTime Function() clock;

  @override
  State<_NoteSheet> createState() => _NoteSheetState();
}

class _NoteSheetState extends State<_NoteSheet> {
  late final TextEditingController _text = TextEditingController(
    text: widget.note?.content ?? '',
  );

  /// Saving or deleting: the buttons wait.
  bool _busy = false;

  /// Written, deleted or dropped on purpose: the sheet may close without asking.
  bool _done = false;

  /// What went wrong, in the error colour under the button (spotkanie.md → States, błąd).
  String? _failure;

  bool get _editing => widget.note != null;

  /// Something typed that is not saved: closing asks first (#P15).
  bool get _dirty => _editing
      ? _text.text.trim() != widget.note!.content.trim()
      : _text.text.trim().isNotEmpty;

  /// #P14: not empty, and — when correcting — changed.
  bool get _canSave {
    final String t = _text.text.trim();
    if (t.isEmpty) return false;
    return !_editing ||
        (_text.text != widget.note!.content && t != widget.note!.content);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      final StoredNote? note = widget.note;
      if (note == null) {
        await addNote(
          widget.database,
          widget.meetingId,
          _text.text,
          now: widget.clock(),
        );
      } else {
        await updateNote(
          widget.database,
          note.id,
          _text.text,
          now: widget.clock(),
        );
      }
    } on Object {
      // The text stays in the field — never lost to a failed write.
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = 'Nie zapisano notatki. Spróbuj jeszcze raz.';
        });
      }
      return;
    }
    if (!mounted) return;
    _done = true;
    Navigator.of(context).pop(const NoteSaved());
  }

  Future<void> _delete() async {
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usunąć notatkę?'),
        content: Text(
          'Notatka zniknie z „${widget.meetingName.trim()}”. Spotkanie zostaje.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Zostaw'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Usuń'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final NoteSnapshot taken;
    try {
      taken = await deleteNote(
        widget.database,
        widget.note!.id,
        now: widget.clock(),
      );
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = 'Nie usunięto notatki. Spróbuj jeszcze raz.';
        });
      }
      return;
    }
    if (!mounted) return;
    _done = true;
    Navigator.of(context).pop(NoteDeleted(taken));
  }

  /// #P15 — asked when something typed would be lost.
  Future<void> _confirmDiscard() async {
    final bool? drop = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Odrzucić notatkę?'),
        content: const Text('To, co wpisane, nie zostanie zapisane.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Pisz dalej'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Odrzuć'),
          ),
        ],
      ),
    );
    if (drop == true && mounted) {
      _done = true;
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final bool large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final String title = _editing ? 'Popraw notatkę' : 'Dopisz notatkę';
    final bool emptied = _editing && _text.text.trim().isEmpty;
    return PopScope<Object?>(
      canPop: _done || !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmDiscard());
      },
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: title,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // #P10: the handle and the title row are the drag zone (≥ 48 dp, przegląd `ui` 2026-12-17); "Zamknij"
                  // keeps its own tap.
                  DragToClose(
                    onClose: () => Navigator.of(context).maybePop(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [const SheetHandle(), SheetTitle(title)],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // #P11: what the note is about.
                        Text(
                          widget.meetingName.trim(),
                          maxLines: large ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          widget.about,
                          maxLines: large ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: p.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 10),
                        // #P12: active at once, with the keyboard; Enter is a new line.
                        TextField(
                          controller: _text,
                          autofocus: true,
                          // Not disabled while writing: that would take the keyboard away, and a failed write keeps the text.
                          readOnly: _busy,
                          keyboardType: TextInputType.multiline,
                          textCapitalization: TextCapitalization.sentences,
                          minLines: 3,
                          maxLines: 8,
                          decoration: const InputDecoration(
                            hintText: 'Kilka słów: co się działo?',
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                        if (emptied)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              'Pusta notatka się nie zapisze. Żeby ją usunąć: „Usuń notatkę”.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: p.textMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        // #P13
                        if (_editing)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () => unawaited(_delete()),
                              icon: const Icon(Icons.delete_rounded, size: 20),
                              label: const Text('Usuń notatkę'),
                            ),
                          )
                        else
                          const SizedBox(height: 12),
                        // #P14
                        LipButton.filled(
                          label: 'Zapisz notatkę',
                          onPressed: _canSave && !_busy
                              ? () => unawaited(_save())
                              : null,
                        ),
                        if (_failure != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                _failure!,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.error,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The handle and the title row of the sheet, dragged down, close it the way "back" does — through maybePop, so a
/// typed note is asked about first (#P15). Flutter's own drag would pop past it (`bottom_sheet.dart`, 3.41.1). The sheet
/// does not follow the finger (dev deviation 1, accepted in the `ui` review 2026-12-17).
class DragToClose extends StatefulWidget {
  const DragToClose({super.key, required this.onClose, required this.child});

  final VoidCallback onClose;
  final Widget child;

  @override
  State<DragToClose> createState() => _DragToCloseState();
}

class _DragToCloseState extends State<DragToClose> {
  double _down = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onVerticalDragStart: (_) => _down = 0,
    onVerticalDragUpdate: (d) => _down += d.delta.dy,
    onVerticalDragEnd: (d) {
      if (_down > 40 || (d.primaryVelocity ?? 0) > 400) widget.onClose();
    },
    child: widget.child,
  );
}

/// The handle line, as in the app's other sheets (`showDragHandle`: 32 × 4 dp, the muted text's colour). Decoration for
/// the screen reader, which has "Zamknij".
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      // As high as the system's own handle, so the title and the cross stand where they do in the other sheets.
      height: 48,
      child: Center(
        child: Container(
          width: 32,
          height: 4,
          decoration: BoxDecoration(
            color: FriendsheetPalette.of(context).textMuted,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    ),
  );
}
