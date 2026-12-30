import 'dart:async';

import 'package:flutter/material.dart';

import '../avatar/avatar_look.dart';
import '../avatar/avatar_store.dart';
import '../avatar/figure.dart';
import '../data/database.dart';
import 'avatar_view.dart';
import 'bar_title.dart';
import 'choice_tile.dart';
import 'lip_button.dart';
import 'person_sheets.dart' show askSure;
import 'show_mode.dart';
import 'theme.dart';
import 'warning_box.dart';

/// What the avatar's creator hands back.
sealed class AvatarScreenResult {
  const AvatarScreenResult();
}

class AvatarSaved extends AvatarScreenResult {
  const AvatarSaved();
}

/// The avatar was deleted: the person's screen offers "Cofnij".
class AvatarDeleted extends AvatarScreenResult {
  const AvatarDeleted(this.row);

  final AvatarRow row;
}

// The words of the choices, in the order of the values (figure.dart) and of the colours' names (avatar_look.dart).
const Map<Hair, String> _hairWords = {
  Hair.bald: 'bez włosów',
  Hair.buzz: 'jeżyk',
  Hair.short: 'krótkie',
  Hair.quiff: 'do góry',
  Hair.balding: 'zakola',
  Hair.curly: 'loki',
  Hair.bob: 'z\u00a0grzywką',
  Hair.shoulder: 'do ramion',
  Hair.long: 'długie',
  Hair.ponytail: 'kucyk',
  Hair.bun: 'kok',
};
const Map<Beard, String> _beardWords = {
  Beard.none: 'bez zarostu',
  Beard.stubble: 'kilkudniowy',
  Beard.moustache: 'wąsy',
  Beard.full: 'broda',
};
const Map<Glasses, String> _glassesWords = {
  Glasses.none: 'bez okularów',
  Glasses.clear: 'okulary',
  Glasses.dark: 'ciemne',
};
const Map<Hat, String> _hatWords = {
  Hat.none: 'bez nakrycia',
  Hat.cap: 'z\u00a0daszkiem',
  Hat.beanie: 'zimowa',
  Hat.brim: 'kapelusz',
};
const Map<Outfit, String> _outfitWords = {
  Outfit.shortSleeve: 'krótki rękaw',
  Outfit.longSleeve: 'długi rękaw',
  Outfit.dress: 'sukienka',
};
const Map<FigureHeight, String> _heightWords = {
  FigureHeight.low: 'niski',
  FigureHeight.medium: 'średni',
  FigureHeight.tall: 'wysoki',
};
const Map<FigureBuild, String> _buildWords = {
  FigureBuild.slim: 'drobna',
  FigureBuild.medium: 'zwykła',
  FigureBuild.broad: 'barczysta',
  FigureBuild.round: 'krągła',
};
const List<String> _skinWords = [
  'bardzo jasna',
  'jasna',
  'śniada',
  'brązowa',
  'ciemnobrązowa',
  'bardzo ciemna',
];
const List<String> _hairColourWords = [
  'czarne',
  'ciemnobrązowe',
  'brązowe',
  'rude',
  'ciemny blond',
  'jasny blond',
  'siwe',
  'białe',
  'różowe',
  'niebieskie',
];
const List<String> _clothWords = [
  'czerwony',
  'pomarańczowy',
  'żółty',
  'zielony',
  'morski',
  'niebieski',
  'granatowy',
  'fioletowy',
  'różowy',
  'brązowy',
  'biały',
  'grafitowy',
];
const List<String> _trousersWords = [
  'szare',
  'dżinsowe',
  'czarne',
  'beżowe',
  'oliwkowe',
  'bordowe',
];

/// The avatar's creator (ISSUE-033; vault 05_DESIGN/awatar.md — the element numbers in comments are its #): the preview
/// stands still, the choices scroll under it — beside it on a wide screen — and every tile shows the same person with
/// that one thing changed.
class AvatarScreen extends StatefulWidget {
  const AvatarScreen({
    super.key,
    required this.database,
    required this.personId,
    required this.fullName,
    this.stored,
  });

  final FriendsheetDatabase database;
  final int personId;
  final String fullName;

  /// The avatar the person has; null — a new one.
  final AvatarLook? stored;

  @override
  State<AvatarScreen> createState() => _AvatarScreenState();
}

class _AvatarScreenState extends State<AvatarScreen>
    with SingleTickerProviderStateMixin {
  late final AvatarLook _first =
      widget.stored ?? AvatarLook.startFor(widget.personId);
  late AvatarLook _look = _first;

  /// #V3: the walk after a turn — once through its eight steps, then the figure stands.
  late final AnimationController _walk = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 880),
  );
  Facing _facing = Facing.south;
  bool _busy = false;
  bool _leaving = false;
  String? _failure;

  bool get _new => widget.stored == null;
  bool get _changed => _look != _first;

  @override
  void dispose() {
    _walk.dispose();
    super.dispose();
  }

  void _choose(AvatarLook look) {
    if (!_busy) setState(() => _look = look);
  }

  void _turn() {
    setState(
      () => _facing = Facing.values[(_facing.index + 1) % Facing.values.length],
    );
    if (!MediaQuery.disableAnimationsOf(context)) {
      unawaited(_walk.forward(from: 0));
    }
  }

  void _pop([AvatarScreenResult? result]) {
    _leaving = true;
    Navigator.of(context).pop(result);
  }

  Future<void> _write(
    Future<AvatarScreenResult?> Function() write,
    String failed,
  ) async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    final AvatarScreenResult? result;
    try {
      result = await write();
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = failed;
        });
      }
      return;
    }
    if (mounted) _pop(result);
  }

  Future<void> _save() => _write(() async {
    await saveAvatar(widget.database, widget.personId, _look);
    return const AvatarSaved();
  }, 'Nie zapisano. Spróbuj jeszcze raz.');

  /// #V6
  Future<void> _delete() async {
    final bool sure = await askSure(
      context,
      'Usunąć awatar?',
      'Wróci kółko z\u00a0literą.',
    );
    if (!sure || !mounted || _busy) return;
    await _write(() async {
      final AvatarRow? row = await takeAvatarRow(
        widget.database,
        widget.personId,
      );
      return row == null ? null : AvatarDeleted(row);
    }, 'Nie usunięto. Spróbuj jeszcze raz.');
  }

  Future<void> _confirmDiscard() async {
    final bool? drop = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Odrzucić zmiany?'),
        content: const Text('Zmiany nie zostaną zapisane.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Poprawiaj dalej'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Odrzuć'),
          ),
        ],
      ),
    );
    if (drop == true && mounted) _pop();
  }

  @override
  Widget build(BuildContext context) {
    // A phone held sideways with large text: a standing preview would leave no room for the choices.
    final bool low = MediaQuery.sizeOf(context).height < 520;
    return PopScope<Object?>(
      canPop: _leaving || !_changed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmDiscard());
      },
      child: Scaffold(
        // #V2
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.close_rounded),
            tooltip: 'Zamknij',
            onPressed: () => unawaited(Navigator.of(context).maybePop()),
          ),
          title: const BarTitle('Awatar'),
        ),
        body: SafeArea(
          top: false,
          child: hasTwoColumns(context)
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 2,
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [_preview(context), _saveBar(context)],
                        ),
                      ),
                    ),
                    Expanded(flex: 3, child: _choices(context)),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!low) _preview(context),
                    Expanded(child: _choices(context, withPreview: low)),
                    _saveBar(context, line: true),
                  ],
                ),
        ),
      ),
    );
  }

  /// #V3: the disc as in the lists, the whole figure, "Obróć".
  Widget _preview(BuildContext context, {bool inList = false}) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(inList ? 0 : 16, 0, inList ? 0 : 16, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.avatarBackground,
          borderRadius: const BorderRadius.all(Radius.circular(20)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: p.background,
                  shape: BoxShape.circle,
                ),
                child: AvatarDisc(look: _look, size: 56),
              ),
              Expanded(
                child: Center(
                  child: Semantics(
                    image: true,
                    label: 'Podgląd awatara: ${widget.fullName.trim()}',
                    child: AnimatedBuilder(
                      animation: _walk,
                      builder: (context, _) => FigureView(
                        look: _look,
                        height: 136,
                        facing: _facing,
                        frame: _walk.isAnimating
                            ? 1 +
                                  (_walk.value * walkFrames).floor() %
                                      walkFrames
                            : 0,
                      ),
                    ),
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: p.text,
                  minimumSize: const Size(64, 56),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                ),
                onPressed: _turn,
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.rotate_right_rounded, size: 28),
                    Text('Obróć'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// #V4, and #V6 at the end.
  Widget _choices(BuildContext context, {bool withPreview = false}) {
    final Shape s = _look.shape;
    final Colours c = _look.colours;
    // A hat would hide most of the difference between two hairstyles.
    final AvatarLook bare = _look.copyWith(hat: Hat.none);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        if (withPreview) _preview(context, inList: true),
        _header(context, 'Fryzura', first: true),
        _tiles(
          _hairWords,
          s.hair,
          (v) => AvatarDisc(look: bare.copyWith(hair: v), size: 56),
          (v) => _look.copyWith(hair: v),
        ),
        if (s.hair != Hair.bald) ..._hairColour(context, 'Kolor włosów'),
        _header(context, 'Skóra'),
        _colours(skins, _skinWords, c.skin, (i) => _look.copyWith(skin: i)),
        _header(context, 'Zarost'),
        _tiles(
          _beardWords,
          s.beard,
          (v) => AvatarDisc(look: _look.copyWith(beard: v), size: 56),
          (v) => _look.copyWith(beard: v),
        ),
        // Under the beard, not over it: the tile just tapped stays under the finger.
        if (s.hair == Hair.bald && s.beard != Beard.none)
          ..._hairColour(context, 'Kolor zarostu'),
        _header(context, 'Okulary'),
        _tiles(
          _glassesWords,
          s.glasses,
          (v) => AvatarDisc(look: _look.copyWith(glasses: v), size: 56),
          (v) => _look.copyWith(glasses: v),
        ),
        _header(context, 'Nakrycie głowy'),
        _tiles(
          _hatWords,
          s.hat,
          (v) => AvatarDisc(look: _look.copyWith(hat: v), size: 56),
          (v) => _look.copyWith(hat: v),
        ),
        if (s.hat != Hat.none) ...[
          _header(context, 'Kolor nakrycia głowy'),
          _colours(
            cloths,
            _clothWords,
            c.hat,
            (i) => _look.copyWith(hatColour: i),
          ),
        ],
        _header(context, 'Strój'),
        _tiles(
          _outfitWords,
          s.outfit,
          (v) => _standing(context, _look.copyWith(outfit: v)),
          (v) => _look.copyWith(outfit: v),
        ),
        _header(context, 'Kolor stroju'),
        _colours(
          cloths,
          _clothWords,
          c.cloth,
          (i) => _look.copyWith(outfitColour: i),
        ),
        if (s.outfit != Outfit.dress) ...[
          _header(context, 'Spodnie'),
          _colours(
            trousers,
            _trousersWords,
            c.trousers,
            (i) => _look.copyWith(trousers: i),
          ),
        ],
        _header(context, 'Wzrost'),
        _tiles(
          _heightWords,
          s.height,
          (v) => _standing(context, _look.copyWith(height: v)),
          (v) => _look.copyWith(height: v),
        ),
        _header(context, 'Sylwetka'),
        _tiles(
          _buildWords,
          s.build,
          (v) => _standing(context, _look.copyWith(build: v)),
          (v) => _look.copyWith(build: v),
        ),
        if (!_new)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _busy ? null : () => unawaited(_delete()),
                icon: const Icon(Icons.delete_rounded, size: 20),
                label: const Text('Usuń awatar'),
              ),
            ),
          ),
      ],
    );
  }

  /// Hair and beard share one colour.
  List<Widget> _hairColour(BuildContext context, String header) => [
    _header(context, header),
    _colours(
      hairs,
      _hairColourWords,
      _look.colours.hair,
      (i) => _look.copyWith(hairColour: i),
    ),
  ];

  /// The whole figure of a tile, on the avatar's own ground: black hair must show on a dark tile, a white shirt on
  /// a white one.
  Widget _standing(BuildContext context, AvatarLook look) => Container(
    width: 56,
    padding: const EdgeInsets.symmetric(vertical: 4),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: FriendsheetPalette.of(context).avatarBackground,
      borderRadius: const BorderRadius.all(Radius.circular(10)),
    ),
    child: FigureView(look: look, height: 72),
  );

  Widget _header(BuildContext context, String text, {bool first = false}) =>
      Padding(
        padding: EdgeInsets.only(top: first ? 8 : 18, bottom: 8),
        child: Semantics(
          header: true,
          child: Text(text, style: Theme.of(context).textTheme.titleMedium),
        ),
      );

  Widget _tiles<T>(
    Map<T, String> words,
    T chosen,
    Widget Function(T) picture,
    AvatarLook Function(T) with_,
  ) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final MapEntry<T, String> word in words.entries)
        ChoiceTile(
          label: word.value,
          selected: word.key == chosen,
          picture: picture(word.key),
          onTap: () => _choose(with_(word.key)),
        ),
    ],
  );

  Widget _colours(
    List<Ramp> ramps,
    List<String> words,
    int chosen,
    AvatarLook Function(int) with_,
  ) => Wrap(
    children: [
      for (int i = 0; i < ramps.length; i++)
        _ColourDot(
          colour: Color(0xFF000000 | ramps[i].$2),
          name: words[i],
          selected: i == chosen,
          onTap: () => _choose(with_(i)),
        ),
    ],
  );

  /// #V5
  Widget _saveBar(BuildContext context, {bool line = false}) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    final bool same = !_new && !_changed;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.background,
        border: line
            ? Border(top: BorderSide(color: p.divider, width: 2))
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_failure != null) ...[
              WarningBox([_failure!]),
              const SizedBox(height: 8),
            ],
            // The line keeps its place after the first change, so the choices do not slide under the finger.
            if (!_new)
              Visibility(
                visible: same,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 6, left: 2),
                  child: ExcludeSemantics(
                    child: Text(
                      'Bez zmian.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: p.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            LipButton.filled(
              label: 'Zapisz awatar',
              semanticsLabel: same ? 'Zapisz awatar. Bez zmian.' : null,
              onPressed: same || _busy ? null : () => unawaited(_save()),
            ),
          ],
        ),
      ),
    );
  }
}

/// The ✓ on a disc of [colour]: at least 3:1 on every colour of the figure (WCAG 1.4.11).
@visibleForTesting
Color tickOn(Color colour) =>
    colour.computeLuminance() > 0.30 ? Colors.black : Colors.white;

/// A colour to choose: a disc in a 48 dp button; the chosen one in the "chosen" ring with a ✓. Its name is for the
/// screen reader and on a long press.
class _ColourDot extends StatelessWidget {
  const _ColourDot({
    required this.colour,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final Color colour;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final FriendsheetPalette p = FriendsheetPalette.of(context);
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        child: IconButton(
          tooltip: name,
          onPressed: onTap,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          icon: Container(
            width: 40,
            height: 40,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: selected
                  ? Border.all(color: p.selectedBorder, width: 3)
                  : null,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colour,
                shape: BoxShape.circle,
                // A dark colour on the dark background, a white one on the white.
                border: Border.all(color: p.outline),
              ),
              child: selected
                  ? Icon(Icons.check_rounded, size: 20, color: tickOn(colour))
                  : const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
  }
}
