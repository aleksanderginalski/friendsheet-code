import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

// The showing mode (ISSUE-020; vault 05_DESIGN/pokazywanie.md — the element numbers in comments are its #): the author
// hands the phone to someone or mirrors it on a television. The private words never reach the screens
// (`lib/data/show_database.dart`); this file tells the screens to leave out what changes the journal, and frames them.

/// From this width a screen has room for two columns: a phone held sideways, a television (→ Wide layout).
const double wideFrom = 720;

bool isWide(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= wideFrom;

/// Whether two columns fit: a wide screen whose words are not so large that a narrow column would break them in the
/// middle (200 % on a phone held sideways — one column, as upright).
bool hasTwoColumns(BuildContext context) =>
    isWide(context) &&
    MediaQuery.sizeOf(context).width /
            (MediaQuery.textScalerOf(context).scale(16) / 16) >=
        600;

/// Whether the journal is being shown to others. Screens ask [of] and leave out their buttons that change something and
/// the sections that would only invite to write.
class Showing extends InheritedWidget {
  const Showing({super.key, required this.on, required super.child});

  final bool on;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Showing>()?.on ?? false;

  @override
  bool updateShouldNotify(Showing oldWidget) => on != oldWidget.on;
}

/// #T1: what will go and what stays — said before, because the bar #T2 does not tell the people looking on.
Future<bool> askToShow(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pokazać innym?'),
        // Two paragraphs scroll at large text.
        scrollable: true,
        content: const Text(
          'Znikną notatki, tematy do rozmowy, ksywki, wagi spotkań i\u00a0statystyki. Zostaną spotkania, także '
          'zaplanowane, osoby z\u00a0urodzinami i\u00a0awatarami, pary, grupy i\u00a0zdjęcia. Niczego nie da się zmienić.\n\n'
          'Na telewizorze: najpierw włącz pokazywanie, potem połącz telefon i\u00a0obróć go poziomo. Wycisz '
          'powiadomienia, bo też je widać. Ekran nie zgaśnie sam.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Zostaw'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Pokaż'),
          ),
        ],
      ),
    ) ==
    true;

/// #T2a: the phone is in someone else's hand, so one stray touch must not bring the notes back. Whoever holds it reads
/// this too — it does not say that anything is hidden.
Future<bool> askToEnd(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Zakończyć pokazywanie?'),
        scrollable: true,
        content: const Text(
          'Dziennik otworzy się do pisania. Jeśli pokazujesz go na telewizorze, najpierw odłącz telefon.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Pokazuj dalej'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Zakończ'),
          ),
        ],
      ),
    ) ==
    true;

const MethodChannel _screen = MethodChannel('com.friendsheet.journal/screen');

/// The screen stays on while the mode lasts (`ScreenOn.kt`). Without the native side — nothing.
Future<void> keepScreenOn(bool on) async {
  try {
    await _screen.invokeMethod<Object?>('keepOn', on);
  } on PlatformException {
    // The phone goes to sleep as always; nothing else depends on it.
  } on MissingPluginException {
    // Tests.
  }
}

/// The name of the photo viewer's route: a photo fills the screen, without the bar #T2.
const String photoViewerRoute = 'zdjęcie';

/// Knows whether the photo viewer is the screen on top.
class FullScreenObserver extends NavigatorObserver {
  final ValueNotifier<bool> fullScreen = ValueNotifier<bool>(false);

  void _top(Route<Object?>? route) =>
      fullScreen.value = route?.settings.name == photoViewerRoute;

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) =>
      _top(route);

  @override
  void didPop(Route<Object?> route, Route<Object?>? previousRoute) =>
      _top(previousRoute);

  @override
  void didRemove(Route<Object?> route, Route<Object?>? previousRoute) =>
      _top(previousRoute);

  @override
  void didReplace({Route<Object?>? newRoute, Route<Object?>? oldRoute}) =>
      _top(newRoute);
}

/// How large the words are at least on a wide screen while showing: read from a sofa, not from the hand (→ Wide
/// layout). A phone set to larger text keeps its own.
const double showTextFactor = 1.2;

/// A screen wider than this is laid out as if it had this width and enlarged whole: a television that gives an app all
/// its 1920 points would otherwise get small icons and photos around the words.
const double widestShown = 960;

/// Around every screen of the mode: the bar #T2 — above them, on a wide screen at their left — and the larger text. On
/// a wide screen the system's bars go away: a phone held sideways has no height to spare, and a television would show
/// the clock and the icons of the phone's notifications.
class ShowFrame extends StatefulWidget {
  const ShowFrame({
    super.key,
    required this.fullScreen,
    required this.onEnd,
    required this.child,
  });

  final ValueNotifier<bool> fullScreen;
  final VoidCallback onEnd;
  final Widget child;

  @override
  State<ShowFrame> createState() => _ShowFrameState();
}

class _ShowFrameState extends State<ShowFrame> {
  bool _barsHidden = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hideBars(isWide(context));
  }

  @override
  void dispose() {
    _hideBars(false);
    super.dispose();
  }

  void _hideBars(bool hide) {
    if (hide == _barsHidden) return;
    _barsHidden = hide;
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        hide ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      ),
    );
  }

  /// [screen] as [widestShown] sees it; the pixels stay the same, so photos are decoded as sharp as they are drawn.
  static MediaQueryData _zoomed(MediaQueryData screen, double zoom) => zoom == 1
      ? screen
      : screen.copyWith(
          size: screen.size / zoom,
          devicePixelRatio: screen.devicePixelRatio * zoom,
          padding: screen.padding / zoom,
          viewPadding: screen.viewPadding / zoom,
          viewInsets: screen.viewInsets / zoom,
          systemGestureInsets: screen.systemGestureInsets / zoom,
        );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: widget.fullScreen,
    builder: (context, full, _) {
      final MediaQueryData screen = MediaQuery.of(context);
      final double zoom = math.max(1, screen.size.width / widestShown);
      final MediaQueryData media = _zoomed(screen, zoom);
      final bool wide = isWide(context);
      final MediaQueryData inner = full
          ? media
          : media.removePadding(removeTop: !wide, removeLeft: wide);
      // The same tree in every case, so the screens under it keep their state when the phone turns.
      final Widget frame = Flex(
        direction: wide ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (full)
            const SizedBox.shrink()
          else
            MediaQuery(
              data: media,
              child: _ShowBar(wide: wide, onEnd: widget.onEnd),
            ),
          Expanded(
            child: MediaQuery(
              data: wide
                  ? inner.copyWith(
                      textScaler: _larger(media.textScaler, showTextFactor),
                    )
                  : inner,
              // Its own semantics container: a route's barrier blocks what was painted before it, and would take the bar
              // away from the screen reader (found on the emulator).
              child: Semantics(
                container: true,
                explicitChildNodes: true,
                child: Showing(on: true, child: widget.child),
              ),
            ),
          ),
        ],
      );
      return FittedBox(
        alignment: Alignment.topLeft,
        child: SizedBox.fromSize(size: media.size, child: frame),
      );
    },
  );

  /// Measured at the size of the body text: Android scales small text more than large.
  static TextScaler _larger(TextScaler phone, double factor) =>
      phone.scale(16) / 16 >= factor ? phone : TextScaler.linear(factor);
}

/// #T2: "Pokazujesz dziennik" and "Zakończ" in the colours of a choice. It does not say that anything is hidden — the
/// people looking on read it too.
class _ShowBar extends StatelessWidget {
  const _ShowBar({required this.wide, required this.onEnd});

  final bool wide;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final ThemeData theme = Theme.of(context);
    final Widget sign = Icon(
      Icons.co_present_rounded,
      size: 20,
      color: p.onSelected,
    );
    const String end = 'Zakończ pokazywanie';
    final bool large = MediaQuery.textScalerOf(context).scale(10) > 13;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: statusBarFor(theme.brightness),
      child: Material(
        color: p.selected,
        child: wide
            ? SafeArea(
                right: false,
                child: SizedBox(
                  width: 56,
                  child: Column(
                    children: [
                      const SizedBox(height: 18),
                      // Nodes of their own: without that they became one button as large as the screen.
                      Semantics(
                        container: true,
                        label: 'Pokazujesz dziennik',
                        child: sign,
                      ),
                      const Spacer(),
                      // At the bottom: at the top it stood next to "back" and read as "close this screen" (ui review).
                      Semantics(
                        container: true,
                        button: true,
                        label: end,
                        excludeSemantics: true,
                        onTap: onEnd,
                        child: InkWell(
                          onTap: onEnd,
                          child: SizedBox(
                            width: 56,
                            height: 64,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.close_rounded, color: p.onSelected),
                                // The strip has the room for the word at the usual text size only.
                                if (!large)
                                  Text(
                                    'Zakończ',
                                    maxLines: 1,
                                    textScaler: TextScaler.noScaling,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: p.onSelected,
                                      fontSize: 12,
                                      letterSpacing: 0,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
                  child: Row(
                    children: [
                      sign,
                      const SizedBox(width: 10),
                      Expanded(
                        child: Semantics(
                          container: true,
                          child: Text(
                            'Pokazujesz dziennik',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: p.onSelected,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: p.onSelected,
                        ),
                        onPressed: onEnd,
                        child: const Text('Zakończ', semanticsLabel: end),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
