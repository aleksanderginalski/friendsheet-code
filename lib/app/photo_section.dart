import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../photos/photo_list.dart';
import '../photos/photo_preparer.dart';
import '../photos/photo_store.dart';
import 'photo_picker.dart';
import 'photo_viewer_screen.dart';
import 'polish.dart';
import 'show_mode.dart';
import 'theme.dart';
import 'undo_bar.dart';

// The section "Zdjęcia" (ISSUE-017; vault 05_DESIGN/zdjecia.md #Z1–#Z7 — the numbers in comments are its #): the grid of
// a meeting's or a person's photos, "Dodaj zdjęcia" with the system photo picker, the progress while photos are added
// and what went wrong. A tap opens the photo on the whole screen (photo_viewer_screen.dart), where ⋮ deletes it with
// "Cofnij" on this screen.

/// What the photo screens need: the store that adds and the picker that picks.
class PhotoServices {
  const PhotoServices({required this.store, required this.picker});

  final PhotoStore store;
  final PhotoPicker picker;

  Directory get mediaDir => store.mediaDir;
}

/// The sentences of the section that name its owner (zdjecia.md #V1, #V5).
class PhotoOwnerTexts {
  const PhotoOwnerTexts({
    required this.contextLine,
    required this.readerOwner,
    required this.deleteSentence,
  });

  /// Under the viewer's title: „Planszówki u Testyny · 2015-06-12” or „Testyna Wymyślińska”.
  final String contextLine;

  /// For the screen reader after „Zdjęcie 2 z 5”: „ze spotkania „…”” or „osoby Testyna Wymyślińska”.
  final String readerOwner;

  /// The window „Usunąć zdjęcie?”: „Zdjęcie zniknie ze spotkania „…”.” or „… z ekranu osoby …”.
  final String deleteSentence;
}

/// #Z1–#Z7 for [owner]: reads its photos itself and again after every change.
class PhotoSection extends StatefulWidget {
  const PhotoSection({
    super.key,
    required this.services,
    required this.owner,
    required this.texts,
    this.enabled = true,
    this.onChanged,
    this.header = true,
  });

  final PhotoServices services;
  final PhotoOwner owner;
  final PhotoOwnerTexts texts;

  /// False while the screen is busy (deleting the meeting): nothing can be added or opened.
  final bool enabled;

  /// After a photo was added, deleted or put back — the screen may read what depends on it.
  final VoidCallback? onChanged;

  /// #Z1; off when the screen draws its own heading.
  final bool header;

  @override
  State<PhotoSection> createState() => _PhotoSectionState();
}

class _PhotoSectionState extends State<PhotoSection> {
  late Future<List<PhotoItem>> _photos = _read();
  List<PhotoItem> _known = const [];
  int _pending = 0;
  int _done = 0;
  String? _problem;

  Future<List<PhotoItem>> _read() async {
    final List<PhotoItem> photos = switch (widget.owner) {
      MeetingPhotos(:final int meetingId) => await readMeetingPhotos(
        widget.services.store.database,
        meetingId,
      ),
      PersonPhotos(:final int personId) => await readPersonPhotos(
        widget.services.store.database,
        personId,
      ),
    };
    _known = photos;
    return photos;
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _photos = _read();
    });
  }

  bool get _adding => _pending > 0;

  /// #Z3–#Z6: every photo prepared and added on its own; a failed one does not stop the rest, a full phone does.
  /// Leaving the screen does not stop it either — only the redraw.
  Future<void> _add() async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final List<File> picked = await widget.services.picker.pickMany();
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _pending = picked.length;
      _done = 0;
      _problem = null;
    });
    int added = 0;
    final Map<PhotoFailure, int> failed = {};
    bool ownerGone = false;
    for (final File file in picked) {
      if (failed.containsKey(PhotoFailure.noSpace) || ownerGone) {
        await widget.services.picker.discard(file);
        continue;
      }
      try {
        await widget.services.store.add(widget.owner, file);
        added++;
      } on PhotoPreparationFailed catch (e) {
        failed[e.reason] = (failed[e.reason] ?? 0) + 1;
      } on PhotoOwnerNotFound {
        ownerGone = true;
      } on Object {
        failed[PhotoFailure.failed] = (failed[PhotoFailure.failed] ?? 0) + 1;
      } finally {
        await widget.services.picker.discard(file);
      }
      if (mounted) {
        setState(() {
          _done++;
          _photos = _read();
        });
      }
    }
    final String? problem = addProblem(failed);
    if (mounted) {
      setState(() {
        _pending = 0;
        _problem = problem;
      });
    }
    if (added > 0) {
      widget.onChanged?.call();
      unawaited(showInfoBar(messenger, addedMessage(added)));
    }
  }

  Future<void> _open(List<PhotoItem> photos, int index) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final bool showing =
        context.getInheritedWidgetOfExactType<Showing>()?.on ?? false;
    final PhotoViewerResult? result = await Navigator.of(context)
        .push<PhotoViewerResult>(
          MaterialPageRoute(
            settings: const RouteSettings(name: photoViewerRoute),
            builder: (_) => PhotoViewerScreen(
              mediaDir: widget.services.mediaDir,
              photos: [
                for (final PhotoItem photo in photos)
                  ViewedPhoto(
                    photo: photo,
                    contextLine: widget.texts.contextLine,
                    readerOwner: widget.texts.readerOwner,
                  ),
              ],
              initial: index,
              onDelete: showing
                  ? null
                  : (photo) => deletePhoto(
                      widget.services.store.database,
                      widget.owner,
                      photo.mediaId,
                    ),
              deleteSentence: widget.texts.deleteSentence,
            ),
          ),
        );
    if (!mounted) return;
    _reload();
    if (result case PhotoDeleted(:final PhotoDeletion deletion)) {
      widget.onChanged?.call();
      unawaited(
        showRestoreBar(
          messenger,
          message: 'Usunięto zdjęcie.',
          restore: () => restorePhoto(
            widget.services.store.database,
            widget.services.mediaDir,
            deletion,
          ),
          restored: 'Przywrócono zdjęcie.',
          failed:
              'Nie udało się przywrócić zdjęcia. Jest w\u00a0kopii: ⋮ → Odtwórz z\u00a0kopii.',
          onRestored: () {
            _reload();
            widget.onChanged?.call();
          },
        ),
      );
    } else if (result is PhotoNotDeleted) {
      unawaited(
        showInfoBar(messenger, 'Nie usunięto zdjęcia. Spróbuj jeszcze raz.'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ThemeData theme = Theme.of(context);
    return FutureBuilder<List<PhotoItem>>(
      future: _photos,
      builder: (context, snapshot) {
        final List<PhotoItem> photos = snapshot.data ?? _known;
        final int waiting = _adding ? _pending - _done : 0;
        // Shown to others (ISSUE-020): the photos stay, "Dodaj zdjęcia" and an empty section go.
        final bool showing = Showing.of(context);
        if (showing && photos.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.header) photoSectionHeader(context, 'Zdjęcia'),
            if (photos.isNotEmpty || waiting > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: PhotoGrid(
                  mediaDir: widget.services.mediaDir,
                  photos: photos,
                  waiting: waiting,
                  onOpen: widget.enabled && !_adding
                      ? (i) => unawaited(_open(photos, i))
                      : null,
                ),
              ),
            if (_adding)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Dodaję zdjęcia: ${_done + 1 > _pending ? _pending : _done + 1} z\u00a0$_pending…',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: p.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            // #Z3
            if (showing)
              const SizedBox(height: 8)
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: widget.enabled && !_adding
                        ? () => unawaited(_add())
                        : null,
                    icon: const Icon(
                      Icons.add_photo_alternate_rounded,
                      size: 20,
                    ),
                    label: const Text('Dodaj zdjęcia'),
                  ),
                ),
              ),
            // #Z6
            if (_problem != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                // The reader announces it (#Z6).
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _problem!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A section heading as on the meeting's and the person's screens (akcent, `titleMedium`).
Widget photoSectionHeader(BuildContext context, String title) => Padding(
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

/// #Z5: „Dodano zdjęcie.”, „Dodano 3 zdjęcia.”, „Dodano 5 zdjęć.”
String addedMessage(int n) => n == 1
    ? 'Dodano zdjęcie.'
    : 'Dodano $n\u00a0${plural(n, 'zdjęcie', 'zdjęcia', 'zdjęć')}.';

/// #Z6: what went wrong, one sentence; null when nothing did. A full phone says it alone.
String? addProblem(Map<PhotoFailure, int> failed) {
  if (failed.isEmpty) return null;
  if (failed.containsKey(PhotoFailure.noSpace)) {
    return 'Nie dodano zdjęć — w\u00a0telefonie brakuje miejsca.';
  }
  final List<String> parts = [];
  final int unreadable = failed[PhotoFailure.unreadable] ?? 0;
  if (unreadable > 0) {
    parts.add(
      unreadable == 1
          ? 'Nie dodano 1\u00a0zdjęcia — nie da się go otworzyć.'
          : 'Nie dodano $unreadable\u00a0zdjęć — nie da się ich otworzyć.',
    );
  }
  final int other = failed[PhotoFailure.failed] ?? 0;
  if (other > 0) {
    parts.add(
      other == 1
          ? 'Nie dodano zdjęcia. Spróbuj jeszcze raz.'
          : 'Nie dodano $other\u00a0zdjęć. Spróbuj jeszcze raz.',
    );
  }
  return parts.join(' ');
}

/// #Z2: square thumbnails in three columns, 8 dp apart; [waiting] stand-ins with a progress indicator at the end
/// (#Z4). [onOpen] null — the thumbnails are not buttons (while adding or when the screen is busy).
class PhotoGrid extends StatelessWidget {
  const PhotoGrid({
    super.key,
    required this.mediaDir,
    required this.photos,
    this.waiting = 0,
    this.onOpen,
    this.columns = 3,
    this.label,
  });

  final Directory mediaDir;
  final List<PhotoItem> photos;
  final int waiting;
  final void Function(int index)? onOpen;
  final int columns;

  /// The reader's name of a thumbnail; by default „Zdjęcie 2 z 5”.
  final String Function(int index, int count)? label;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const double gap = 8;
        final double tile =
            ((constraints.maxWidth - gap * (columns - 1)) / columns)
                .floorToDouble();
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (int i = 0; i < photos.length; i++)
              PhotoThumbnail(
                file: File('${mediaDir.path}/${photos[i].relativePath}'),
                size: tile,
                label:
                    label?.call(i, photos.length) ??
                    'Zdjęcie ${i + 1} z\u00a0${photos.length}',
                onTap: onOpen == null ? null : () => onOpen!(i),
              ),
            for (int i = 0; i < waiting; i++) _WaitingTile(size: tile),
          ],
        );
      },
    );
  }
}

/// One square thumbnail (#Z2): the middle of the photo, decoded at about the tile's size; a missing or unreadable file
/// shows `broken_image_rounded` (#Z7). Keyboard focus draws a 3 dp ring 1 dp outside the edge, on the background.
class PhotoThumbnail extends StatefulWidget {
  const PhotoThumbnail({
    super.key,
    required this.file,
    required this.size,
    required this.label,
    this.onTap,
    this.hint = 'pokazać',
    this.badge = false,
  });

  final File file;
  final double size;
  final String label;
  final VoidCallback? onTap;
  final String hint;

  /// The ✕ plaque of a photo picked on "Nowe spotkanie" (nowe-spotkanie.md #11a).
  final bool badge;

  @override
  State<PhotoThumbnail> createState() => _PhotoThumbnailState();
}

class _PhotoThumbnailState extends State<PhotoThumbnail> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final double dpr = MediaQuery.devicePixelRatioOf(context);
    // 1.5 × the tile: a 4:3 photo still covers the square without being blown up (zdjecia.md #Z2).
    final int decode = (widget.size * dpr * 1.5).round();
    final Widget missing = ColoredBox(
      color: p.surface,
      child: Center(
        child: Icon(Icons.broken_image_rounded, size: 28, color: p.textMuted),
      ),
    );
    final bool exists = widget.file.existsSync();
    return Semantics(
      container: true,
      button: widget.onTap != null,
      label: exists ? widget.label : '${widget.label}, nie da się go pokazać',
      onTapHint: widget.onTap == null ? null : widget.hint,
      // The tap for the screen reader too: the InkWell below is excluded with the rest of the subtree.
      onTap: widget.onTap,
      excludeSemantics: true,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: Material(
                color: p.surface,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (exists)
                      Image(
                        image: ResizeImage(
                          FileImage(widget.file),
                          width: decode,
                          allowUpscaling: false,
                        ),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => missing,
                      )
                    else
                      missing,
                    // The ripple over the photo, and the target of the finger and the keyboard.
                    Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: widget.onTap,
                        onFocusChange: (f) => setState(() => _focused = f),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_focused)
              Positioned(
                left: -4,
                top: -4,
                right: -4,
                bottom: -4,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: p.text, width: 3),
                    ),
                  ),
                ),
              ),
            if (widget.badge)
              Positioned(
                right: -4,
                top: -4,
                child: IgnorePointer(
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: p.text,
                      shape: BoxShape.circle,
                      border: Border.all(color: p.background, width: 2),
                    ),
                    child: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: p.background,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A stand-in while a photo is prepared (#Z4): the surface colour and a progress indicator in the middle.
class _WaitingTile extends StatelessWidget {
  const _WaitingTile({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: FriendsheetPalette.of(context).surface,
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 3,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    );
  }
}
