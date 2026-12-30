import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../photos/photo_list.dart';
import '../photos/photo_store.dart';
import 'bar_title.dart';
import 'show_mode.dart';
import 'theme.dart';

// A photo on the whole screen (ISSUE-017; vault 05_DESIGN/zdjecia.md #V1–#V6): always in the dark mode's values, in
// both modes (F-b). The whole photo; swipe or "‹ Poprzednie / Następne ›" (F-h, WCAG 2.2 SC 2.5.7); a double tap zooms
// 2× where it lands, two fingers up to 4×. ⋮ → "Usuń zdjęcie" asks (#V5), deletes and closes; the screen below shows
// the bar with "Cofnij" (#V6).

/// One photo of the viewer, with what it says about where the photo belongs.
class ViewedPhoto {
  const ViewedPhoto({
    required this.photo,
    required this.contextLine,
    required this.readerOwner,
    this.meetingId,
  });

  final PhotoItem photo;

  /// Under the title (#V1).
  final String contextLine;

  /// After „Zdjęcie 2 z 5” for the screen reader (#V2).
  final String readerOwner;

  /// A meeting's photo shown at a person (osoba.md #R20, Z-b): "Pokaż spotkanie" opens it, and it cannot be deleted
  /// here.
  final int? meetingId;
}

/// How the viewer was left.
sealed class PhotoViewerResult {
  const PhotoViewerResult();
}

/// "Usuń" in #V5 took the photo; the screen below offers "Cofnij".
class PhotoDeleted extends PhotoViewerResult {
  const PhotoDeleted(this.deletion);

  final PhotoDeletion deletion;
}

/// The deletion failed; the screen below says so.
class PhotoNotDeleted extends PhotoViewerResult {
  const PhotoNotDeleted();
}

class PhotoViewerScreen extends StatefulWidget {
  const PhotoViewerScreen({
    super.key,
    required this.mediaDir,
    required this.photos,
    required this.initial,
    this.onDelete,
    this.deleteSentence,
    this.meetingScreen,
  });

  final Directory mediaDir;
  final List<ViewedPhoto> photos;
  final int initial;

  /// Deletes the photo; null — no ⋮ (a meeting's photo at a person, the showing mode).
  final Future<PhotoDeletion> Function(PhotoItem photo)? onDelete;

  /// The window's sentence (#V5).
  final String? deleteSentence;

  /// "Pokaż spotkanie" for a photo with [ViewedPhoto.meetingId] (Z-b).
  final Widget Function(int meetingId)? meetingScreen;

  @override
  State<PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends State<PhotoViewerScreen> {
  late final PageController _pages = PageController(
    initialPage: widget.initial,
  );
  late int _index = widget.initial;
  final TransformationController _zoom = TransformationController();
  bool _zoomed = false;
  bool _deleting = false;
  Offset? _doubleTapAt;

  /// The pages keep their place when the phone turns and the layout changes.
  final GlobalKey _pagesKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() {
      final bool zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
      if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    _zoom.dispose();
    super.dispose();
  }

  ViewedPhoto get _current => widget.photos[_index];

  void _go(int index) {
    if (index < 0 || index >= widget.photos.length) return;
    _zoom.value = Matrix4.identity();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(index);
    } else {
      unawaited(
        _pages.animateToPage(
          index,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _toggleZoom() {
    if (_zoomed) {
      _zoom.value = Matrix4.identity();
      return;
    }
    final Offset at = _doubleTapAt ?? Offset.zero;
    // 2× around the tapped point: move it to the origin, scale, move back.
    _zoom.value = Matrix4.identity()
      ..translateByDouble(-at.dx, -at.dy, 0, 1)
      ..scaleByDouble(2, 2, 1, 1);
  }

  Future<void> _delete() async {
    final Future<PhotoDeletion> Function(PhotoItem)? delete = widget.onDelete;
    if (delete == null || _deleting) return;
    final bool? sure = await showDialog<bool>(
      context: context,
      // #V5 stands over the dark viewer: the dark values in both modes (F-b), not the app's theme the route gets.
      builder: (context) => Theme(
        data: FriendsheetTheme.dark,
        child: AlertDialog(
          title: const Text('Usunąć zdjęcie?'),
          content: Text(widget.deleteSentence ?? ''),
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
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _deleting = true);
    PhotoViewerResult result;
    try {
      result = PhotoDeleted(await delete(_current.photo));
    } on Object {
      result = const PhotoNotDeleted();
    }
    if (mounted) Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    // F-b: the dark mode's values in both modes, the system bars too.
    return Theme(
      data: FriendsheetTheme.dark,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: FriendsheetPalette.dark.background,
          systemNavigationBarColor: FriendsheetPalette.dark.background,
          systemNavigationBarIconBrightness: Brightness.light,
        ),
        child: Builder(builder: _scaffold),
      ),
    );
  }

  Widget _scaffold(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final int count = widget.photos.length;
    final ViewedPhoto current = _current;
    final Widget Function(int)? meetingScreen = widget.meetingScreen;
    if (isWide(context)) return _wide(context, count, current, meetingScreen);
    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        backgroundColor: p.background,
        foregroundColor: p.text,
        titleSpacing: 0,
        // Two lines: the bar grows with the phone's text (ISSUE-035).
        toolbarHeight: twoLineBarHeight(context),
        // #V1
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_title(count), style: _titleStyle(theme, p)),
            Text(
              current.contextLine,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: p.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        actions: [?_menu(current)],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // #V2
            Expanded(child: _photos(count)),
            // #V3
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: _bottomBar(context, count, current, meetingScreen),
            ),
          ],
        ),
      ),
    );
  }

  String _title(int count) => '${_index + 1} z\u00a0$count';

  TextStyle? _titleStyle(ThemeData theme, FriendsheetPalette p) => theme
      .textTheme
      .titleLarge
      ?.copyWith(color: p.text, fontWeight: FontWeight.w700);

  /// ⋮ → "Usuń zdjęcie" (#V1, #V5); null where the photo is not deleted.
  Widget? _menu(ViewedPhoto current) =>
      widget.onDelete == null || current.meetingId != null
      ? null
      : PopupMenuButton<int>(
          tooltip: 'Więcej',
          enabled: !_deleting,
          onSelected: (_) => unawaited(_delete()),
          itemBuilder: (context) => [
            const PopupMenuItem(
              value: 0,
              child: Row(
                children: [
                  Icon(Icons.delete_rounded),
                  SizedBox(width: 12),
                  Text('Usuń zdjęcie'),
                ],
              ),
            ),
          ],
        );

  /// #V2
  Widget _photos(int count) => PageView.builder(
    key: _pagesKey,
    controller: _pages,
    physics: _zoomed
        ? const NeverScrollableScrollPhysics()
        : const PageScrollPhysics(),
    itemCount: count,
    onPageChanged: (i) {
      _zoom.value = Matrix4.identity();
      setState(() => _index = i);
    },
    itemBuilder: (context, i) => _page(context, i, count),
  );

  /// The wide layout (pokazywanie.md → Wide layout): a phone held sideways, a television — the photo gets the whole
  /// height, and everything else a column at its left. A 16:9 photo loses nothing by it.
  Widget _wide(
    BuildContext context,
    int count,
    ViewedPhoto current,
    Widget Function(int)? meetingScreen,
  ) {
    final ThemeData theme = Theme.of(context);
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final int? meetingId = current.meetingId;
    Widget step(IconData icon, String name, VoidCallback? go) => IconButton(
      onPressed: go,
      icon: Icon(icon, size: 32),
      color: theme.colorScheme.primary,
      tooltip: name,
    );
    return Scaffold(
      backgroundColor: p.background,
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              // Wider for large text; a 16:9 photo then gives up a little of its height.
              width:
                  (MediaQuery.sizeOf(context).width *
                          (MediaQuery.textScalerOf(context).scale(10) > 13
                              ? 0.28
                              : 0.2))
                      .clamp(168, 540),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      BackButton(color: p.text),
                      const Spacer(),
                      ?_menu(current),
                    ],
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_title(count), style: _titleStyle(theme, p)),
                          const SizedBox(height: 4),
                          Text(
                            // The day in its own line: the column is narrow, and the "·" would hang at a line's end.
                            current.contextLine.replaceFirst(
                              RegExp(r' · (?=\d{4}-\d\d-\d\d$)'),
                              '\n',
                            ),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: p.textMuted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (meetingId != null && meetingScreen != null)
                    // The words in line with the caption above.
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                        ),
                        onPressed: () => _showMeeting(meetingScreen, meetingId),
                        child: const Text('Pokaż spotkanie'),
                      ),
                    ),
                  if (count > 1)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        step(
                          Icons.chevron_left_rounded,
                          'Poprzednie',
                          _index > 0 ? () => _go(_index - 1) : null,
                        ),
                        step(
                          Icons.chevron_right_rounded,
                          'Następne',
                          _index < count - 1 ? () => _go(_index + 1) : null,
                        ),
                      ],
                    ),
                  const SizedBox(height: 4),
                ],
              ),
            ),
            Expanded(child: _photos(count)),
          ],
        ),
      ),
    );
  }

  void _showMeeting(Widget Function(int) meetingScreen, int id) => unawaited(
    Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => meetingScreen(id))),
  );

  /// #V3: "‹ Poprzednie" · ("Pokaż spotkanie") · "Następne ›". When the words do not fit — a 360 dp phone with
  /// "Pokaż spotkanie", large text — the two become "‹" and "›" with their names for the screen reader and a tooltip
  /// (zdjecia.md → States, skrajny); "Pokaż spotkanie" then takes the room left and may wrap.
  Widget _bottomBar(
    BuildContext context,
    int count,
    ViewedPhoto current,
    Widget Function(int)? meetingScreen,
  ) {
    final bool meeting = current.meetingId != null && meetingScreen != null;
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    // The text button's own style (style D: 15 sp, 700), not labelLarge — ui review 2026-12-19.
    final TextStyle? style =
        TextButtonTheme.of(
          context,
        ).style?.textStyle?.resolve(const <WidgetState>{}) ??
        Theme.of(context).textTheme.labelLarge;
    // A text button's width: its words and its 12 dp on each side.
    double width(String text) =>
        (TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1,
        )..layout()).width +
        24;
    final VoidCallback? previous = _index > 0 ? () => _go(_index - 1) : null;
    final VoidCallback? next = _index < count - 1
        ? () => _go(_index + 1)
        : null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final bool compact =
            width('‹ Poprzednie') +
                width('Następne ›') +
                (meeting ? width('Pokaż spotkanie') : 0) >
            constraints.maxWidth;
        Widget step(
          String words,
          String arrow,
          String name,
          VoidCallback? go,
        ) => compact
            ? Tooltip(
                message: name,
                excludeFromSemantics: true,
                child: TextButton(
                  onPressed: go,
                  child: Text(arrow, semanticsLabel: name),
                ),
              )
            : TextButton(onPressed: go, child: Text(words));
        return Row(
          children: [
            step('‹ Poprzednie', '‹', 'Poprzednie', previous),
            Expanded(
              child: meeting
                  ? Center(
                      child: TextButton(
                        onPressed: () =>
                            _showMeeting(meetingScreen, current.meetingId!),
                        child: const Text(
                          'Pokaż spotkanie',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            step('Następne ›', '›', 'Następne', next),
          ],
        );
      },
    );
  }

  Widget _page(BuildContext context, int i, int count) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ViewedPhoto viewed = widget.photos[i];
    final File file = File(
      '${widget.mediaDir.path}/${viewed.photo.relativePath}',
    );
    final String label = 'Zdjęcie ${i + 1} z\u00a0$count ${viewed.readerOwner}';
    // #V4: no file, or one that does not decode.
    Widget missing() => Semantics(
      label: '$label. Nie da się pokazać tego zdjęcia.',
      child: Center(
        child: ExcludeSemantics(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.broken_image_rounded, size: 48, color: p.textMuted),
              const SizedBox(height: 12),
              Text(
                'Nie da się pokazać tego zdjęcia.',
                style: Theme.of(
                  context,
                ).textTheme.bodyLarge?.copyWith(color: p.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
    if (!file.existsSync()) return missing();
    final Widget image = Semantics(
      image: true,
      label: label,
      child: Image.file(
        file,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => missing(),
      ),
    );
    if (i != _index) return image;
    return GestureDetector(
      onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _zoom,
        maxScale: 4,
        child: SizedBox.expand(child: image),
      ),
    );
  }
}
