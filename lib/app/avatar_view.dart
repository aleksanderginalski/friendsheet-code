import 'dart:async';

import 'package:drift/drift.dart' show TableUpdate, TableUpdateQuery;
import 'package:flutter/material.dart';

import '../avatar/avatar_look.dart';
import '../avatar/avatar_store.dart';
import '../avatar/figure.dart';
import '../data/database.dart';
import 'theme.dart';

// Friends' figures on the screen (ISSUE-033; vault 05_DESIGN/awatar.md, brand/awatary.md → Base). The drawing comes from
// lib/avatar/figure.dart as rows of characters; here each becomes a square of a whole number of the screen's own pixels,
// so nothing is ever blurred.

/// Every avatar of the journal, over all the screens: [InitialDisc] looks a person up here. Without it (tests of single
/// screens) nobody has an avatar.
class AvatarBook extends InheritedWidget {
  const AvatarBook({super.key, required this.looks, required super.child});

  /// By the person's id.
  final Map<int, AvatarLook> looks;

  static Map<int, AvatarLook> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AvatarBook>()?.looks ??
      const {};

  @override
  bool updateShouldNotify(AvatarBook oldWidget) =>
      !identical(looks, oldWidget.looks);
}

/// Reads the avatars of [database] and again after every change of them, for the [AvatarBook] over [child].
class AvatarBookKeeper extends StatefulWidget {
  const AvatarBookKeeper({
    super.key,
    required this.database,
    required this.child,
  });

  final FriendsheetDatabase database;
  final Widget child;

  @override
  State<AvatarBookKeeper> createState() => _AvatarBookKeeperState();
}

class _AvatarBookKeeperState extends State<AvatarBookKeeper> {
  Map<int, AvatarLook> _looks = const {};
  late StreamSubscription<Set<TableUpdate>> _changes;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  /// Another journal in the same place (today the app builds everything anew then, by its key).
  @override
  void didUpdateWidget(AvatarBookKeeper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.database, widget.database)) return;
    unawaited(_changes.cancel());
    _follow();
  }

  void _follow() {
    _changes = widget.database
        .tableUpdates(TableUpdateQuery.onTable(widget.database.avatars))
        .listen((_) => unawaited(_read()));
    unawaited(_read());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  Future<void> _read() async {
    final FriendsheetDatabase db = widget.database;
    try {
      final Map<int, AvatarLook> looks = await readAvatars(db);
      if (mounted && identical(db, widget.database)) {
        setState(() => _looks = looks);
      }
    } on Object {
      // A closed or replaced journal: the initials stand in.
    }
  }

  @override
  Widget build(BuildContext context) =>
      AvatarBook(looks: _looks, child: widget.child);
}

/// The person's head and shoulders on a disc — where the initial stood.
class AvatarDisc extends StatelessWidget {
  const AvatarDisc({super.key, required this.look, this.size = 28});

  final AvatarLook look;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _FigurePainter(
      look: look,
      bust: true,
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
      background: FriendsheetPalette.of(context).avatarBackground,
    ),
  );
}

/// The whole figure, [height] high, turned to [facing]; [frame] 0 stands, 1–8 are the steps of the walk.
class FigureView extends StatelessWidget {
  const FigureView({
    super.key,
    required this.look,
    required this.height,
    this.facing = Facing.south,
    this.frame = 0,
  });

  final AvatarLook look;
  final double height;
  final Facing facing;
  final int frame;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(height * cellWidth / cellHeight, height),
    painter: _FigurePainter(
      look: look,
      facing: facing,
      frame: frame,
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
    ),
  );
}

/// The rows of the bust: from three above the head — a bun and a pompom reach that far — to the chest.
const int bustRows = 14;

/// A run of one colour in a row.
typedef _Run = ({int x, int y, int width, Color color});

/// Drawings already worked out; a list of people asks for the same ones on every frame of a scroll.
final Map<String, List<_Run>> _drawn = {};

List<_Run> _runs(AvatarLook look, Facing facing, int frame) {
  final String key = '${facing.index} $frame ${look.text}';
  final List<_Run>? known = _drawn[key];
  if (known != null) return known;
  final Map<String, int> roles = look.colours.roles;
  final List<String> rows = drawFigure(look.shape, facing, frame);
  final List<_Run> runs = [];
  for (int y = 0; y < rows.length; y++) {
    int x = 0;
    while (x < rows[y].length) {
      final String role = rows[y][x];
      int end = x + 1;
      while (end < rows[y].length && rows[y][end] == role) {
        end++;
      }
      if (roles[role] case final int rgb) {
        runs.add((x: x, y: y, width: end - x, color: Color(0xFF000000 | rgb)));
      }
      x = end;
    }
  }
  if (_drawn.length >= 600) _drawn.clear();
  return _drawn[key] = runs;
}

class _FigurePainter extends CustomPainter {
  const _FigurePainter({
    required this.look,
    required this.pixelRatio,
    this.facing = Facing.south,
    this.frame = 0,
    this.bust = false,
    this.background,
  });

  final AvatarLook look;
  final Facing facing;
  final int frame;
  final bool bust;
  final Color? background;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final int rows = bust ? bustRows : cellHeight;
    // A square of the drawing is a whole number of the screen's pixels.
    final int whole = (size.height * pixelRatio / rows).floor();
    final double cell = (whole < 1 ? 1 : whole) / pixelRatio;
    final int first = bust ? headTopOf(look.shape) - 3 : 0;
    final double top =
        ((size.height - rows * cell) * pixelRatio).round() / pixelRatio;
    final double left =
        ((size.width / 2 - (middle + 0.5) * cell) * pixelRatio).round() /
        pixelRatio;
    canvas.save();
    if (background case final Color colour) {
      final Rect disc = Offset.zero & size;
      canvas.drawOval(disc, Paint()..color = colour);
      canvas.clipPath(Path()..addOval(disc));
    }
    final Paint paint = Paint()..isAntiAlias = false;
    for (final _Run r in _runs(look, facing, frame)) {
      final int y = r.y - first;
      if (y < 0 || y >= rows) continue;
      canvas.drawRect(
        Rect.fromLTWH(left + r.x * cell, top + y * cell, r.width * cell, cell),
        paint..color = r.color,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FigurePainter old) =>
      !identical(old.look, look) && old.look != look ||
      old.facing != facing ||
      old.frame != frame ||
      old.bust != bust ||
      old.background != background ||
      old.pixelRatio != pixelRatio;
}
