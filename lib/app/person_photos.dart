import 'dart:async';

import 'package:flutter/material.dart';

import '../photos/photo_list.dart';
import '../photos/photo_store.dart';
import 'photo_section.dart';
import 'photo_viewer_screen.dart';
import 'show_mode.dart';
import 'theme.dart';

/// How many photos of the person's meetings stand on the screen before "Pokaż wszystkie" (osoba.md #R20, Z-b).
const int personMeetingPhotosShown = 6;

/// #R20 of the person's screen (ISSUE-017, D2 = Z-b; vault 05_DESIGN/osoba.md and zdjecia.md): the photos added to the
/// person — the section "Zdjęcia" with "Dodaj zdjęcia" — and under them „Ze spotkań · N”: the photos of the meetings
/// the person was at, newest meeting first, six of them and "Pokaż wszystkie". A meeting's photo opens in the viewer
/// with its meeting and "Pokaż spotkanie", and is not deleted here (it belongs to the meeting).
class PersonPhotoSection extends StatefulWidget {
  const PersonPhotoSection({
    super.key,
    required this.services,
    required this.personId,
    required this.fullName,
    this.enabled = true,
    this.meetingScreen,
  });

  final PhotoServices services;
  final int personId;
  final String fullName;
  final bool enabled;
  final Widget Function(int meetingId)? meetingScreen;

  @override
  State<PersonPhotoSection> createState() => _PersonPhotoSectionState();
}

class _PersonPhotoSectionState extends State<PersonPhotoSection> {
  late Future<List<MeetingPhotoItem>> _meetingPhotos = _read();
  List<MeetingPhotoItem> _known = const [];

  Future<List<MeetingPhotoItem>> _read() async {
    final List<MeetingPhotoItem> photos = await readPersonMeetingPhotos(
      widget.services.store.database,
      widget.personId,
    );
    _known = photos;
    return photos;
  }

  Future<void> _open(List<MeetingPhotoItem> photos, int index) async {
    await Navigator.of(context).push<PhotoViewerResult>(
      MaterialPageRoute(
        settings: const RouteSettings(name: photoViewerRoute),
        builder: (_) => PhotoViewerScreen(
          mediaDir: widget.services.mediaDir,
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
          meetingScreen: widget.meetingScreen,
        ),
      ),
    );
    if (!mounted) return;
    // "Pokaż spotkanie" may have added or deleted some.
    setState(() {
      _meetingPhotos = _read();
    });
  }

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PhotoSection(
          services: widget.services,
          owner: PersonPhotos(widget.personId),
          enabled: widget.enabled,
          texts: PhotoOwnerTexts(
            contextLine: widget.fullName,
            readerOwner: 'osoby ${widget.fullName}',
            deleteSentence:
                'Zdjęcie zniknie z\u00a0ekranu osoby ${widget.fullName}. Oryginał w\u00a0galerii telefonu zostaje.',
          ),
        ),
        FutureBuilder<List<MeetingPhotoItem>>(
          future: _meetingPhotos,
          builder: (context, snapshot) {
            final List<MeetingPhotoItem> photos = snapshot.data ?? _known;
            if (photos.isEmpty) return const SizedBox.shrink();
            final List<MeetingPhotoItem> shown = photos
                .take(personMeetingPhotosShown)
                .toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Ze spotkań · ${photos.length}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: p.textMuted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: PhotoGrid(
                    mediaDir: widget.services.mediaDir,
                    photos: shown,
                    label: (i, _) =>
                        'Zdjęcie ${i + 1} z\u00a0${photos.length} ze spotkania „${shown[i].meetingName.trim()}”',
                    onOpen: widget.enabled
                        ? (i) => unawaited(_open(photos, i))
                        : null,
                  ),
                ),
                if (photos.length > personMeetingPhotosShown)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: widget.enabled
                            ? () => unawaited(_open(photos, 0))
                            : null,
                        child: Text('Pokaż wszystkie · ${photos.length}'),
                      ),
                    ),
                  )
                else
                  const SizedBox(height: 8),
              ],
            );
          },
        ),
      ],
    );
  }
}
