import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../data/database.dart';
import '../meetings/deletion.dart';
import '../meetings/meeting_details.dart';
import '../meetings/meeting_rules.dart';
import '../meetings/notes.dart';
import '../meetings/search.dart';
import '../photos/photo_list.dart';
import '../photos/photo_store.dart';
import 'activity_icons.dart';
import 'choice_tile.dart';
import 'note_sheet.dart';
import 'photo_section.dart';
import 'polish.dart';
import 'show_mode.dart';
import 'theme.dart';
import 'undo_bar.dart';

/// What the meeting's screen hands back to the list.
sealed class MeetingScreenResult {
  const MeetingScreenResult();
}

/// The meeting was deleted; the list shows the bar with "Cofnij" (spotkanie.md #P8).
class MeetingDeleted extends MeetingScreenResult {
  const MeetingDeleted(this.snapshot, {this.mediaDir});

  final MeetingSnapshot snapshot;

  /// Where the photos' files are: "Cofnij" refuses when one is gone (ISSUE-017).
  final Directory? mediaDir;
}

/// A person was tapped: the list shows their meetings (spotkanie.md P-d — the person's own screen is ISSUE-012).
class ShowPersonMeetings extends MeetingScreenResult {
  const ShowPersonMeetings(this.personId);

  final int personId;
}

/// One meeting (ISSUE-010; vault 05_DESIGN/spotkanie.md — the element numbers in comments are its #): the name, the day
/// with its weekday and distance in time, who was there, what was done and the notes. "Popraw" opens "Nowe spotkanie"
/// in its edit mode; ⋮ → "Usuń spotkanie" asks first (D3 = U1), deletes and goes back to the list, where the bar offers
/// "Cofnij". A note is written, corrected and deleted in the sheet of note_sheet.dart (ISSUE-011, D2 = W1): a tap on a
/// note corrects it, "Dopisz notatkę" adds the next one.
class MeetingScreen extends StatefulWidget {
  const MeetingScreen({
    super.key,
    required this.database,
    required this.meetingId,
    required this.editScreen,
    this.personScreen,
    this.photos,
    this.clock = DateTime.now,
  });

  /// The section "Zdjęcia" (#P17, ISSUE-017); without it the screen has none (tests of other parts).
  final PhotoServices? photos;

  /// A person's screen (ISSUE-012, D2: #P4 → osoba.md). Without it a person shows their meetings on the list, as
  /// before (P-d).
  final Widget Function(int personId)? personScreen;

  final FriendsheetDatabase database;
  final int meetingId;

  /// Builds "Popraw spotkanie" for the meeting; it returns true when changes were saved.
  final Widget Function(MeetingDetails details) editScreen;

  final DateTime Function() clock;

  @override
  State<MeetingScreen> createState() => _MeetingScreenState();
}

class _MeetingScreenState extends State<MeetingScreen> {
  late Future<MeetingDetails?> _details = _read();
  MeetingDetails? _known;
  bool _deleting = false;

  Future<MeetingDetails?> _read() async {
    final MeetingDetails? d = await readMeeting(
      widget.database,
      widget.meetingId,
    );
    if (d == null) {
      // Gone meanwhile (spotkanie.md → States, błąd): back to the list.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    }
    _known = d;
    return d;
  }

  Future<void> _edit(MeetingDetails details) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final bool? saved = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => widget.editScreen(details)));
    if (!mounted || saved != true) return;
    setState(() {
      _details = _read();
    });
    unawaited(showInfoBar(messenger, 'Zapisano zmiany.'));
  }

  /// The sheet of a note (#P10–#P16): [note] corrects it, without — a new one at the end.
  Future<void> _writeNote(MeetingDetails details, {StoredNote? note}) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NoteSheetResult? result = await showNoteSheet(
      context,
      database: widget.database,
      meetingId: details.id,
      meetingName: details.name,
      about:
          '${distanceInTime(details.day, calendarDay(widget.clock()))} · ${whoLine([for (final PersonOption person in details.people) shortName(person, details.people)])}',
      note: note,
      clock: widget.clock,
    );
    if (!mounted || result == null) return;
    setState(() {
      _details = _read();
    });
    switch (result) {
      case NoteSaved():
        unawaited(showInfoBar(messenger, 'Zapisano notatkę.'));
      case NoteDeleted(:final NoteSnapshot snapshot):
        unawaited(
          showNoteUndoBar(
            messenger,
            database: widget.database,
            snapshot: snapshot,
            onRestored: () {
              if (mounted) {
                setState(() {
                  _details = _read();
                });
              }
            },
          ),
        );
    }
  }

  /// #P4: the person's screen (D2 of ISSUE-012); back here the meeting is read again — the name may have changed.
  Future<void> _openPerson(int personId) async {
    final Widget Function(int)? screen = widget.personScreen;
    if (screen == null) {
      Navigator.of(context).pop(ShowPersonMeetings(personId));
      return;
    }
    await Navigator.of(
      context,
    ).push<Object?>(MaterialPageRoute(builder: (_) => screen(personId)));
    if (!mounted) return;
    setState(() {
      _details = _read();
    });
  }

  Future<void> _delete(MeetingDetails details) async {
    final int photos = widget.photos == null
        ? 0
        : (await readMeetingPhotos(widget.database, details.id)).length;
    if (!mounted) return;
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Usunąć spotkanie?'),
        content: Text(
          meetingDeletionSentence(
            name: details.name.trim(),
            day: details.day,
            notes: details.notes.length,
            photos: photos,
          ),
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
    if (sure != true || !mounted || _deleting) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    setState(() => _deleting = true);
    try {
      final MeetingSnapshot taken = await deleteMeeting(
        widget.database,
        details.id,
      );
      if (mounted) {
        Navigator.of(
          context,
        ).pop(MeetingDeleted(taken, mediaDir: widget.photos?.mediaDir));
      }
    } on MeetingNotFound {
      if (mounted) Navigator.of(context).pop();
    } on Object {
      if (!mounted) return;
      setState(() => _deleting = false);
      unawaited(
        showInfoBar(messenger, 'Nie usunięto spotkania. Spróbuj jeszcze raz.'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<MeetingDetails?>(
      future: _details,
      builder: (context, snapshot) {
        final MeetingDetails? d = snapshot.data ?? _known;
        final bool showing = Showing.of(context);
        return Scaffold(
          // #P1: back, "Popraw", ⋮ → "Usuń spotkanie".
          appBar: AppBar(
            actions: d == null || showing
                ? null
                : [
                    TextButton.icon(
                      onPressed: _deleting ? null : () => unawaited(_edit(d)),
                      icon: const Icon(Icons.edit_rounded, size: 20),
                      label: const Text('Popraw'),
                    ),
                    PopupMenuButton<int>(
                      tooltip: 'Więcej',
                      enabled: !_deleting,
                      onSelected: (_) => unawaited(_delete(d)),
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 0,
                          child: Row(
                            children: [
                              Icon(Icons.delete_rounded),
                              SizedBox(width: 12),
                              Text('Usuń spotkanie'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
          ),
          body: snapshot.hasError
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Nie udało się odczytać spotkania.',
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                )
              : d == null
              ? const SizedBox.shrink()
              : _body(context, d),
        );
      },
    );
  }

  Widget _body(BuildContext context, MeetingDetails d) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final String today = calendarDay(widget.clock());
    final TextStyle? muted = theme.textTheme.bodyMedium?.copyWith(
      color: p.textMuted,
      fontWeight: FontWeight.w600,
    );
    final List<StoredActivity> activities = d.shownActivities;
    // Shown to others (ISSUE-020): no notes and no way to write one, no weight (how much the evening meant is the
    // author's own), no empty sections.
    final bool showing = Showing.of(context);
    return SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          // #P2
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Semantics(
              header: true,
              child: Text(
                // Without the spaces at its ends the first version kept; stored as it is (przegląd `ui`).
                d.name.trim(),
                style: theme.textTheme.headlineSmall?.copyWith(color: p.text),
              ),
            ),
          ),
          // #P3
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              '${d.day} ·\u00a0${weekday(d.day)} ·\u00a0${distanceInTime(d.day, today)}${showing ? '' : ' ·\u00a0waga ${d.weight}'}',
              style: muted,
            ),
          ),
          // #P4
          if (!showing || d.people.isNotEmpty) _section(context, 'Kto'),
          if (d.people.isEmpty)
            if (showing)
              const SizedBox.shrink()
            else
              _none(context, 'Nikt nie jest wpisany.')
          else
            for (final PersonOption person in d.people)
              _PersonRow(
                person: person,
                toPerson: widget.personScreen != null,
                onTap: () => unawaited(_openPerson(person.id)),
              ),
          // #P5
          if (!showing || activities.isNotEmpty)
            _section(context, 'Co robiliście?'),
          if (activities.isEmpty)
            if (showing)
              const SizedBox.shrink()
            else
              _none(context, 'Bez aktywności.')
          else
            for (final StoredActivity activity in activities)
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      ExcludeSemantics(
                        child: ActivityDisc(
                          id: activity.id,
                          parentId: activity.parentId,
                          icon: activity.icon,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: activity.name),
                              if (activity.parentName != null)
                                TextSpan(
                                  text: ' · ${activity.parentName}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: p.textMuted,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          // #P6, #P6a — in the showing mode (ISSUE-020) this section does not exist. Without notes only "Dopisz
          // notatkę": it says the same as "Bez notatki." did.
          if (!showing) ...[
            _section(context, 'Notatki'),
            for (int i = 0; i < d.storedNotes.length; i++)
              _NotePanel(
                note: d.storedNotes[i],
                place: i + 1,
                of: d.storedNotes.length,
                onTap: _deleting
                    ? null
                    : () => unawaited(_writeNote(d, note: d.storedNotes[i])),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _deleting ? null : () => unawaited(_writeNote(d)),
                  icon: const Icon(Icons.add_rounded, size: 20),
                  label: const Text('Dopisz notatkę'),
                ),
              ),
            ),
          ],
          // #P17 (M1 — D3 of ISSUE-017): the last section, under the notes. In the showing mode (ISSUE-020) the photos
          // stay, without "Dodaj zdjęcia".
          if (widget.photos case final PhotoServices photos)
            PhotoSection(
              services: photos,
              owner: MeetingPhotos(d.id),
              enabled: !_deleting,
              texts: PhotoOwnerTexts(
                contextLine: '${d.name.trim()} · ${d.day}',
                readerOwner: 'ze spotkania „${d.name.trim()}”',
                deleteSentence:
                    'Zdjęcie zniknie ze spotkania „${d.name.trim()}”. Oryginał w\u00a0galerii telefonu zostaje.',
              ),
            ),
        ],
      ),
    );
  }

  Widget _section(BuildContext context, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    ),
  );

  Widget _none(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: FriendsheetPalette.of(context).textMuted,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// #P7: „„Planszówki u Testyny” (2015-06-12) zniknie razem z 2 notatkami i 3 zdjęciami. Osoby i aktywności zostają
/// w dzienniku, a oryginały zdjęć — w galerii telefonu.” (ISSUE-010, since ISSUE-017 with photos).
String meetingDeletionSentence({
  required String name,
  required String day,
  required int notes,
  required int photos,
}) {
  final String withNotes = notes == 0
      ? ''
      : notes == 1
      ? 'notatką'
      : '$notes\u00a0notatkami';
  final String withPhotos = photos == 0
      ? ''
      : photos == 1
      ? 'zdjęciem'
      : '$photos\u00a0zdjęciami';
  final String what = [
    withNotes,
    withPhotos,
  ].where((t) => t.isNotEmpty).join(' i\u00a0');
  final String together = what.isEmpty
      ? ''
      : what == 'zdjęciem'
      ? ' ze zdjęciem'
      : ' razem z\u00a0$what';
  final String rest = photos == 0
      ? 'Osoby i\u00a0aktywności zostają w\u00a0dzienniku.'
      : 'Osoby i\u00a0aktywności zostają w\u00a0dzienniku, a\u00a0${photos == 1 ? 'oryginał zdjęcia' : 'oryginały zdjęć'} — w\u00a0galerii telefonu.';
  return '„$name” ($day) zniknie$together. $rest';
}

/// #P6: a note as a panel; the whole panel corrects it (P-g), ✎ in its corner says so. Copying is done in the sheet's
/// field.
class _NotePanel extends StatelessWidget {
  const _NotePanel({
    required this.note,
    required this.place,
    required this.of,
    required this.onTap,
  });

  final StoredNote note;
  final int place;
  final int of;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    // The padding outside the node: the reader's and the finger's target is the panel itself, not the margins.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Semantics(
        container: true,
        button: true,
        label: 'Notatka $place z\u00a0$of: ${note.content}',
        onTapHint: 'poprawić',
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: p.surface,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        note.content,
                        style: Theme.of(
                          context,
                        ).textTheme.bodyLarge?.copyWith(color: p.text),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Icon(Icons.edit_rounded, size: 18, color: p.textMuted),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// #P4: a person of the meeting — a tap opens their screen (ISSUE-012), or without it shows their meetings.
class _PersonRow extends StatelessWidget {
  const _PersonRow({
    required this.person,
    required this.onTap,
    this.toPerson = false,
  });

  final PersonOption person;
  final VoidCallback onTap;
  final bool toPerson;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return MergeSemantics(
      child: Semantics(
        button: true,
        onTapHint: toPerson ? 'pokazać osobę' : 'pokazać spotkania',
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: InitialDisc(id: person.id, text: person.firstName),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      person.fullName,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: p.textMuted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
