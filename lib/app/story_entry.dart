import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../activities/activity_tree.dart';
import '../photos/photo_list.dart';
import '../story/story_data.dart';
import '../story/story_rules.dart';
import 'activity_icons.dart';
import 'photo_section.dart';
import 'photo_viewer_screen.dart';
import 'polish.dart';
import 'show_mode.dart';
import 'theme.dart';

// One entry of the shared story (ISSUE-019; vault 05_DESIGN/wspolna-historia.md #W7, #W7a): a meeting, or the meetings
// of one year with the same name folded into one. The top is a button — the meeting's screen, or the days unfolding —
// and under it the notes in full and the photos.

/// How many notes stand at an entry before "Pokaż wszystkie" (#W7; one meeting of the journal has 34).
const int storyNotesShown = 5;

/// How many thumbnails stand in the entry's one row; on the last "+N" when there are more. On a wide screen fewer and
/// larger: they are looked at from a sofa (pokazywanie.md → Wide layout).
const int storyPhotosShown = 4;
const int storyPhotosShownWide = 3;

class StoryEntryTile extends StatelessWidget {
  const StoryEntryTile({
    super.key,
    required this.data,
    required this.entry,
    required this.chosen,
    required this.today,
    required this.unfolded,
    required this.allNotes,
    required this.onUnfold,
    required this.onAllNotes,
    required this.openMeeting,
    this.mediaDir,
    this.meetingScreen,
    this.onPhotosClosed,
  });

  final StoryData data;
  final StoryEntry entry;

  /// The people of the story: the others were there "także", a chosen one missing is "nieobecni".
  final List<int> chosen;

  /// `YYYY-MM-DD` — a later day is "zaplanowane".
  final String today;

  /// The days of a folded entry are shown (#W7a); kept by the screen, because a row scrolled away is thrown away.
  final bool unfolded;
  final bool allNotes;
  final VoidCallback onUnfold;
  final VoidCallback onAllNotes;
  final void Function(int meetingId) openMeeting;

  /// Without it (tests of other parts) the entry has no photos.
  final Directory? mediaDir;
  final Widget Function(int meetingId)? meetingScreen;
  final VoidCallback? onPhotosClosed;

  /// Where the text of an entry begins: the margin, the disc and the gap.
  static const double indent = 16 + 40 + 12;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final StoryMeeting newest = entry.newest;
    final int n = entry.meetings.length;
    final String title = entry.title;
    final List<String> lines = entry.isSeries
        ? [
            'od\u00a0${entry.oldest.day} do\u00a0${newest.day}${_planned(newest)}',
          ]
        : ['${newest.day}${_planned(newest)}', ...who(data, newest, chosen)];
    final String times = '$n\u00a0razy';
    final ActivityNode? activity = data.activities[entry.activityId];
    final VoidCallback onTap = entry.isSeries
        ? onUnfold
        : () => openMeeting(newest.id);
    final List<({String text, String day})> notes = [
      for (final StoryMeeting m in entry.meetings)
        for (final String note in m.notes) (text: note, day: m.day),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            // Its own node: the reader's frame is this row, not the whole entry with its notes.
            container: true,
            button: true,
            expanded: entry.isSeries ? unfolded : null,
            label: [title, if (entry.isSeries) times, ...lines].join(', '),
            onTapHint: entry.isSeries
                ? (unfolded ? 'zwinąć' : 'pokazać dni')
                : 'pokazać spotkanie',
            excludeSemantics: true,
            onTap: onTap,
            child: InkWell(
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (activity == null)
                        _NoActivityDisc(p: p)
                      else
                        ActivityDisc(
                          id: activity.id,
                          parentId: activity.parentId,
                          icon: activity.icon,
                          size: 40,
                        ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text.rich(
                              TextSpan(
                                text: title,
                                children: [
                                  if (entry.isSeries)
                                    TextSpan(
                                      text: ' ·\u00a0$times',
                                      style: TextStyle(color: p.textMuted),
                                    ),
                                ],
                              ),
                              style: Theme.of(context).textTheme.bodyLarge
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            for (final String line in lines)
                              Text(line, style: smallMuted(context)),
                          ],
                        ),
                      ),
                      if (entry.isSeries)
                        Padding(
                          padding: const EdgeInsets.only(left: 8, top: 8),
                          child: Icon(
                            unfolded
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // Unfolded: every day with its own notes, in full, and its own photos.
          if (entry.isSeries && unfolded)
            for (final StoryMeeting m in entry.meetings) ...[
              _DayRow(
                data: data,
                meeting: m,
                chosen: chosen,
                planned: _planned(m),
                onTap: () => openMeeting(m.id),
              ),
              if (m.notes.isNotEmpty)
                _notes(context, [
                  for (final String note in m.notes) (text: note, day: m.day),
                ], ofDay: true),
              if (mediaDir case final Directory dir)
                _photos(context, dir, StoryEntry([m])),
            ]
          else ...[
            if (notes.isNotEmpty) _notes(context, notes),
            if (mediaDir case final Directory dir) _photos(context, dir, entry),
          ],
        ],
      ),
    );
  }

  String _planned(StoryMeeting m) =>
      m.day.compareTo(today) > 0 ? ' ·\u00a0zaplanowane' : '';

  /// [ofDay]: under its own day's row, so without the day and all of them.
  Widget _notes(
    BuildContext context,
    List<({String text, String day})> notes, {
    bool ofDay = false,
  }) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ThemeData theme = Theme.of(context);
    final bool cut = !ofDay && notes.length > storyNotesShown;
    final List<({String text, String day})> shown = cut && !allNotes
        ? notes.sublist(0, storyNotesShown)
        : notes;
    // In a folded entry the day stands once, over its first note.
    bool newDay(int i) =>
        entry.isSeries &&
        !ofDay &&
        (i == 0 || shown[i].day != shown[i - 1].day);
    return Padding(
      padding: const EdgeInsets.fromLTRB(indent, 2, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (int i, ({String text, String day}) note)
                    in shown.indexed)
                  Padding(
                    padding: EdgeInsets.only(
                      top: i == 0
                          ? 0
                          : newDay(i)
                          ? 12
                          : 8,
                    ),
                    child: Semantics(
                      container: true,
                      label: entry.isSeries
                          ? 'Notatka z\u00a0${note.day}: ${note.text.trim()}'
                          : 'Notatka: ${note.text.trim()}',
                      excludeSemantics: true,
                      child: Text.rich(
                        TextSpan(
                          children: [
                            if (newDay(i))
                              TextSpan(
                                text: '${note.day}\n',
                                style: smallMuted(context),
                              ),
                            TextSpan(text: note.text.trim()),
                          ],
                        ),
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: p.text,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (cut)
            TextButton(
              // The words in line with the notes above.
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              onPressed: onAllNotes,
              child: Text(
                allNotes
                    ? 'Zwiń notatki'
                    : 'Pokaż wszystkie notatki ·\u00a0${notes.length}',
              ),
            ),
        ],
      ),
    );
  }

  Widget _photos(BuildContext context, Directory dir, StoryEntry of) {
    final List<MeetingPhotoItem> photos = data.photosOf(of);
    if (photos.isEmpty) return const SizedBox.shrink();
    final bool wide = isWide(context);
    final int inRow = wide ? storyPhotosShownWide : storyPhotosShown;
    final int shown = photos.length > inRow ? inRow : photos.length;
    final int hidden = photos.length - shown;
    return Padding(
      padding: const EdgeInsets.fromLTRB(indent, 6, 16, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const double gap = 8;
          final double room =
              (constraints.maxWidth - gap * (inRow - 1)) / inRow;
          // On a television as large as three fit; a lone photo no larger than one of three.
          final double most = wide
              ? MediaQuery.sizeOf(context).width * 0.19
              : 96;
          final double tile = room > most ? most : room;
          return Row(
            children: [
              for (int i = 0; i < shown; i++) ...[
                if (i > 0) const SizedBox(width: gap),
                _thumbnail(
                  context,
                  dir,
                  photos,
                  i,
                  tile,
                  more: i == shown - 1 ? hidden : 0,
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _thumbnail(
    BuildContext context,
    Directory dir,
    List<MeetingPhotoItem> photos,
    int i,
    double size, {
    required int more,
  }) {
    final Widget photo = PhotoThumbnail(
      file: File('${dir.path}/${photos[i].relativePath}'),
      size: size,
      label:
          'Zdjęcie ${i + 1} z\u00a0${photos.length} ze spotkania „${photos[i].meetingName.trim()}”',
      onTap: () => unawaited(_openPhotos(context, dir, photos, i)),
    );
    if (more == 0) return photo;
    // On a wide screen the last of the three photos is a third of what is seen from a sofa: the number in its corner,
    // not a shade over all of it (ui review of ISSUE-020).
    if (isWide(context)) {
      return Stack(
        children: [
          photo,
          Positioned(
            right: 6,
            bottom: 6,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xB3000000),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: _more(more),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Stack(
      children: [
        photo,
        Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0x8C000000),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Center(child: _more(more)),
              ),
            ),
          ),
        ),
      ],
    );
  }

  static Widget _more(int n) => Text(
    '+$n',
    textScaler: TextScaler.noScaling,
    style: const TextStyle(
      color: Colors.white,
      fontSize: 20,
      fontWeight: FontWeight.w800,
    ),
  );

  Future<void> _openPhotos(
    BuildContext context,
    Directory dir,
    List<MeetingPhotoItem> photos,
    int index,
  ) async {
    await Navigator.of(context).push<PhotoViewerResult>(
      MaterialPageRoute(
        settings: const RouteSettings(name: photoViewerRoute),
        builder: (_) => PhotoViewerScreen(
          mediaDir: dir,
          photos: [
            for (final MeetingPhotoItem photo in photos)
              ViewedPhoto(
                photo: photo,
                contextLine: '${photo.meetingName.trim()} · ${photo.day}',
                readerOwner: 'ze spotkania „${photo.meetingName.trim()}”',
                meetingId: photo.meetingId,
              ),
          ],
          initial: index,
          meetingScreen: meetingScreen,
        ),
      ),
    );
    onPhotosClosed?.call();
  }
}

/// "także: Zmyślony, Przykładowa +3" — who else was at [meeting] — and "nieobecni: Wymyślona" — who of [chosen] was not.
List<String> who(StoryData data, StoryMeeting meeting, List<int> chosen) {
  final List<String> others = [
    for (final int id in meeting.personIds)
      if (!chosen.contains(id)) data.label(id),
  ];
  final List<String> absent = [
    for (final int id in chosen)
      if (!meeting.personIds.contains(id)) data.label(id),
  ];
  return [
    if (others.isNotEmpty) 'także: ${whoLine(others)}',
    if (absent.isNotEmpty) 'nieobecni: ${whoLine(absent)}',
  ];
}

/// The second lines of the story's rows.
TextStyle? smallMuted(BuildContext context) =>
    Theme.of(context).textTheme.bodySmall?.copyWith(
      color: FriendsheetPalette.of(context).textMuted,
      fontWeight: FontWeight.w600,
    );

/// One day of a folded entry (#W7a): the day, the meeting's own name and who else was there.
class _DayRow extends StatelessWidget {
  const _DayRow({
    required this.data,
    required this.meeting,
    required this.chosen,
    required this.planned,
    required this.onTap,
  });

  final StoryData data;
  final StoryMeeting meeting;
  final List<int> chosen;
  final String planned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final List<String> lines = [
      '${meeting.day}$planned',
      ...who(data, meeting, chosen),
    ];
    return Semantics(
      container: true,
      button: true,
      label: [meeting.name.trim(), ...lines].join(', '),
      onTapHint: 'pokazać spotkanie',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(StoryEntryTile.indent, 6, 16, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        meeting.name.trim(),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: p.text,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      for (final String line in lines)
                        Text(line, style: smallMuted(context)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: p.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The disc of an entry whose meetings have no activity.
class _NoActivityDisc extends StatelessWidget {
  const _NoActivityDisc({required this.p});

  final FriendsheetPalette p;

  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(color: p.off, shape: BoxShape.circle),
    child: Icon(Icons.event_rounded, size: 23, color: p.onOff),
  );
}
