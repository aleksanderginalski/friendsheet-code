// dart format width=120
/// The friends' figures (D-013): our own pixel art, drawn to the size measured on Settlers II settlers — about 11 x 18
/// pixels, flat colours, no outline, one big patch of the shirt's colour, a head of a third of the height.
///
/// A figure is a grid of characters; a character is a role ("the light side of the shirt"), not a colour, so one drawing
/// serves every palette. The body is put together from a few rules (build, height, step); heads, hair and accessories
/// are drawn by hand below, one drawing per facing. To redraw anything, change it here: no screen knows about pixels.
///
/// Roles: skin s S k (light, base, shadow), u (stubble), m mouth, E eye · hair h H d, b (cropped) · shirt A B C D · trousers P Q R ·
/// shoes F G · hat x X y, w v (its white) · glasses g l n.
library;

/// Five facings are drawn; the other three are their mirror images.
enum Facing { south, southEast, east, northEast, north, northWest, west, southWest }

enum FigureHeight { low, medium, tall }

enum FigureBuild { slim, medium, broad, round }

enum Outfit { shortSleeve, longSleeve, dress }

enum Hair { bald, buzz, short, quiff, balding, curly, bob, shoulder, long, ponytail, bun }

enum Beard { none, stubble, moustache, full }

enum Glasses { none, clear, dark }

enum Hat { none, cap, beanie, brim }

/// The drawing's cell; feet stand on the last row, the figure's middle is [middle].
const int cellWidth = 19;
const int cellHeight = 24;
const int middle = 9;

/// Steps of the walk; frame 0 stands, frames 1–8 walk.
const int walkFrames = 8;

/// The choices that change the drawing (the colours do not).
class Shape {
  const Shape({
    this.height = FigureHeight.medium,
    this.build = FigureBuild.medium,
    this.outfit = Outfit.shortSleeve,
    this.hair = Hair.short,
    this.beard = Beard.none,
    this.glasses = Glasses.none,
    this.hat = Hat.none,
  });

  final FigureHeight height;
  final FigureBuild build;
  final Outfit outfit;
  final Hair hair;
  final Beard beard;
  final Glasses glasses;
  final Hat hat;
}

/// The figure as [cellHeight] rows of [cellWidth] characters; '.' is empty.
List<String> drawFigure(Shape shape, Facing facing, [int frame = 0]) {
  final Facing drawn = switch (facing) {
    Facing.west => Facing.east,
    Facing.southWest => Facing.southEast,
    Facing.northWest => Facing.northEast,
    _ => facing,
  };
  final _Grid grid = _Grid();
  final int headTop = _Body(grid, shape, drawn, frame).draw();
  _drawHead(grid, shape, drawn, headTop);
  return drawn == facing ? grid.rows : grid.mirrored;
}

/// The first row with anything on it, so a bust can be cut from the top of the figure.
/// The first row of a standing [shape]'s head, without the hair over it — the bust on a disc is counted from here, so a
/// bun or a hat never moves the face.
int headTopOf(Shape shape) => cellHeight - 1 - (4 + shape.height.index) * 2 - 7;

int topOf(List<String> rows) => rows.indexWhere((r) => r.contains(RegExp(r'[^.]')));

class _Grid {
  final List<List<String>> _cells = List.generate(cellHeight, (_) => List.filled(cellWidth, '.'));

  /// [x] counts from the figure's middle.
  void put(int x, int y, String c) {
    if (c == '.') return;
    final int at = x + middle;
    // Nothing may stick out of the cell: a figure cut off at its edge is a mistake in the drawing.
    assert(at >= 0 && at < cellWidth && y >= 0 && y < cellHeight, 'outside the cell: $x, $y');
    _cells[y][at] = c;
  }

  void clear(int x, int y) {
    final int at = x + middle;
    if (at >= 0 && at < cellWidth && y >= 0 && y < cellHeight) _cells[y][at] = '.';
  }

  /// A hand drawing: rows 11 wide, its middle on the figure's, the first row at [y].
  void art(List<String> rows, int y) {
    for (final (int dy, String row) in rows.indexed) {
      for (int i = 0; i < row.length; i++) {
        put(i - 5, y + dy, row[i]);
      }
    }
  }

  List<String> get rows => [for (final List<String> r in _cells) r.join()];

  List<String> get mirrored => [for (final List<String> r in _cells) r.reversed.join()];
}

/// One leg at one moment: how far ahead (-2…2) and whether it is off the ground.
typedef _Step = ({int swing, bool lifted});

const _Step _stand = (swing: 0, lifted: false);

/// The near leg through the eight steps; the far one is half a cycle behind. The arm goes against its leg.
const List<_Step> _walk = [
  (swing: 2, lifted: false),
  (swing: 1, lifted: false),
  (swing: 0, lifted: false),
  (swing: -1, lifted: false),
  (swing: -2, lifted: false),
  (swing: -1, lifted: false),
  (swing: -1, lifted: true),
  (swing: 1, lifted: true),
];

class _Body {
  _Body(this.g, this.shape, this.facing, int frame)
    : near = frame == 0 ? _stand : _walk[(frame - 1) % 8],
      far = frame == 0 ? _stand : _walk[(frame + 3) % 8],
      // The body sinks a pixel when the weight comes onto the foot.
      sink = frame == 2 || frame == 6 ? 1 : 0;

  final _Grid g;
  final Shape shape;
  final Facing facing;
  final _Step near;
  final _Step far;
  final int sink;

  static const int ground = cellHeight - 1;

  /// Rows from the hips to the ground, and of the trunk.
  int get legs => 4 + shape.height.index;
  int get trunk => 4 + shape.height.index;
  int get hip => ground - legs;
  int get top => hip - trunk + sink;

  bool get dress => shape.outfit == Outfit.dress;
  bool get bare => shape.outfit != Outfit.longSleeve;

  /// Trousers, or skin under a dress.
  String get p => dress ? 's' : 'P';
  String get q => dress ? 'S' : 'Q';
  String get r => dress ? 'k' : 'R';

  /// Draws the body and returns the row of the head's top.
  int draw() {
    switch (facing) {
      case Facing.east:
        _side();
      case Facing.southEast || Facing.northEast:
        _slant();
      default:
        _facing();
    }
    return top - 7;
  }

  /// Half the trunk's width on row [i] of [trunk], seen from the front.
  int _half(int i) => switch (shape.build) {
    FigureBuild.slim => 2,
    FigureBuild.medium => 3,
    FigureBuild.broad => i < trunk - 2 ? 4 : 3,
    FigureBuild.round => i == 0 ? 3 : 4,
  };

  int get _hipHalf => switch (shape.build) {
    FigureBuild.slim => 2,
    FigureBuild.medium || FigureBuild.broad => 3,
    FigureBuild.round => 4,
  };

  /// How far the foot stands up the screen: ahead is down from the front, up from the back — and a lifted foot is up.
  int _up(_Step step, bool back) => step.lifted ? 2 : (step.swing == (back ? 2 : -2) ? 1 : 0);

  // ---- from the front and from the back ----

  void _facing() {
    final bool back = facing == Facing.north;
    final int h = _hipHalf;
    void leg(int side, _Step step) {
      final int up = _up(step, back);
      final int from = side < 0 ? -h : 1, to = side < 0 ? -1 : h;
      final int foot = ground - up;
      for (int y = hip; y < foot - 1; y++) {
        for (int x = from; x <= to; x++) {
          g.put(x, y, x == from && side < 0 ? p : (x == to && side > 0 || up > 0 && x == to ? r : q));
        }
      }
      for (int x = from; x <= to; x++) {
        g.put(x, foot - 1, side > 0 && x == to ? 'G' : 'F');
        g.put(x, foot, x == to || up > 0 ? 'G' : 'F');
      }
      g.put(side < 0 ? from - 1 : to + 1, foot, side < 0 ? 'F' : 'G');
    }

    leg(-1, near);
    leg(1, far);
    for (int x = -h; x <= h; x++) {
      g.put(x, hip, x == -h ? p : (x == h ? r : q));
    }

    for (int i = 0; i < trunk; i++) {
      final int w = _half(i), y = top + i;
      for (int x = -w; x <= w; x++) {
        g.put(x, y, i == trunk - 1 ? 'C' : (x == -w ? 'A' : (x == w ? 'C' : 'B')));
      }
    }
    // The arm goes against the leg of its side.
    _armFacing(-1, -near.swing, back);
    _armFacing(1, -far.swing, back);
    if (dress) _skirt(h, h + (legs > 4 ? 2 : 1));
  }

  void _armFacing(int side, int swing, bool back) {
    final int w = _half(1);
    // An arm swung away from the viewer looks shorter.
    final int short = swing != 0 && (swing > 0) == back ? 1 : 0;
    final String light = side < 0 ? 'A' : 'C', dark = side < 0 ? 'A' : 'C';
    g.put(side * (_half(0) + 1), top, light);
    final int last = trunk - 1 - short;
    for (int i = 1; i <= last; i++) {
      final int y = top + i;
      final bool hand = i == last;
      final bool sleeve = i == 1 || (trunk == 6 && i == 2) || !bare && !hand;
      final int inner = side * (w + 1), outer = side * (w + 2);
      if (hand) {
        g.put(inner, y, 'S');
        g.put(outer, y, 'k');
      } else if (sleeve) {
        g.put(inner, y, light);
        g.put(outer, y, dark);
      } else {
        g.put(inner, y, side < 0 ? 'S' : 'k');
        g.put(outer, y, side < 0 ? 's' : 'k');
      }
    }
  }

  void _skirt(int hipHalf, int hemHalf, {int shift = 0}) {
    final int rows = legs - 2;
    for (int i = 0; i < rows; i++) {
      final int w = rows == 1 ? hemHalf - 1 : hipHalf + ((hemHalf - hipHalf) * i / (rows - 1)).round();
      for (int x = -w; x <= w; x++) {
        g.put(x + shift, hip + i, i == rows - 1 ? 'C' : (x == -w ? 'A' : (x >= w - 1 ? 'C' : 'B')));
      }
    }
  }

  // ---- from the side, going right ----

  ({int back, int front}) _depth(int i) => switch (shape.build) {
    FigureBuild.slim => (back: 1, front: 2),
    FigureBuild.medium => (back: 2, front: 2),
    FigureBuild.broad => (back: 2, front: i < trunk - 2 ? 3 : 2),
    FigureBuild.round => (back: 2, front: i == 0 ? 2 : (i == 1 || i == trunk - 1 ? 3 : 4)),
  };

  void _side() {
    _armSide(-far.swing, false);
    _legSide(far, false);
    for (int i = 0; i < trunk; i++) {
      final (back: int b, front: int f) = _depth(i);
      for (int x = -b; x <= f; x++) {
        g.put(x, top + i, i == trunk - 1 ? 'C' : (x == -b ? 'A' : (x == f ? 'C' : 'B')));
      }
    }
    final (back: int b, front: int f) = _depth(trunk - 1);
    for (int x = -b; x <= f - 1; x++) {
      g.put(x, hip, x == f - 1 ? r : q);
    }
    _legSide(near, true);
    if (dress) _skirt(b, b + (legs > 4 ? 2 : 1));
    _armSide(-near.swing, true);
  }

  void _legSide(_Step step, bool isNear) {
    // Both legs hang from the middle; at rest the far one shows a pixel ahead of the near one.
    final int hipX = (step.swing > 0 ? 0 : -1) + (step.swing == 0 && !isNear ? 1 : 0);
    final int reach = step.swing;
    final int foot = step.lifted ? ground - 1 : ground;
    final int wide = shape.build == FigureBuild.round ? 2 : 1;
    int x = hipX;
    for (int y = hip; y < foot; y++) {
      x = hipX + (reach * (y - hip) / (legs - 1)).round();
      g.put(x, y, isNear ? q : r);
      if (y < foot - 1 || step.lifted) {
        for (int k = 1; k <= wide; k++) {
          g.put(x + k, y, isNear ? (k == wide ? p : q) : r);
        }
      }
    }
    final int heel = reach < 0 && !step.lifted ? x - 1 : x;
    for (int k = 0; k < (step.lifted ? 2 : 3); k++) {
      g.put(heel + k, foot, isNear && k < 2 ? 'F' : 'G');
    }
  }

  void _armSide(int swing, bool isNear) {
    // Shoulder, then down to the hand, leaning by the swing.
    final int hand = trunk - 1;
    for (int i = 0; i <= hand; i++) {
      final int x = (swing * 1.5 * i / hand).round();
      final int y = top + i;
      final bool sleeve = i < 2 || (trunk == 6 && i == 2) || !bare && i < hand;
      if (i == hand) {
        g.put(x, y, 'k');
      } else if (sleeve) {
        g.put(x, y, isNear ? 'A' : 'D');
      } else {
        g.put(x, y, isNear ? 'S' : 'k');
      }
    }
  }

  // ---- between the front (or the back) and the side, going right ----

  void _slant() {
    final bool back = facing == Facing.northEast;
    // The trunk is a pixel narrower than from the front; the far arm peeps out behind it.
    int left(int i) => switch (shape.build) {
      FigureBuild.slim => -2,
      FigureBuild.medium => -3,
      FigureBuild.broad => i < trunk - 2 ? -3 : -2,
      FigureBuild.round => i == 0 ? -2 : -3,
    };
    int right(int i) => switch (shape.build) {
      FigureBuild.slim => 2,
      FigureBuild.medium => 2,
      FigureBuild.broad => i < trunk - 2 ? 4 : 3,
      FigureBuild.round => i == 0 ? 3 : 4,
    };

    void leg(_Step step, bool isNear) {
      final int wide = isNear ? (shape.build == FigureBuild.slim ? 2 : 3) : (shape.build == FigureBuild.round ? 3 : 2);
      final int hipX = isNear ? left(trunk - 1) : right(trunk - 1) - wide + 1;
      // The feet cross as they do from the side: the one ahead lands to the right, the one behind to the left.
      final int reach = switch (step.swing) {
        2 => isNear ? 3 : 1,
        1 => isNear ? 2 : 1,
        0 => 0,
        -1 => isNear ? 0 : -2,
        _ => isNear ? -1 : -3,
      };
      final int up = _up(step, back);
      final int foot = ground - up;
      int x = hipX;
      for (int y = hip; y < foot; y++) {
        x = hipX + (reach * (y - hip) / (legs - 1)).round();
        if (y == foot - 1) break;
        for (int k = 0; k < wide; k++) {
          g.put(x + k, y, isNear ? (k == 0 ? p : q) : (k == wide - 1 ? r : q));
        }
      }
      for (int k = 0; k < wide; k++) {
        g.put(x + k, foot - 1, isNear && k < wide - 1 ? 'F' : 'G');
      }
      for (int k = 0; k <= wide; k++) {
        g.put(x + k, foot, isNear && k < wide ? 'F' : 'G');
      }
    }

    void arm(bool isNear, int swing) {
      final int hand = trunk - 1 - (swing != 0 && (swing > 0) == back ? 1 : 0);
      for (int i = isNear ? 0 : 1; i <= hand; i++) {
        final int edge = isNear ? left(i == 0 ? 0 : 1) - 1 : right(1) + 1;
        final int x = edge + (swing * 0.5 * i / hand).round();
        final int y = top + i;
        final bool sleeve = i < 2 || (trunk == 6 && i == 2) || !bare && i < hand;
        if (i == hand) {
          g.put(x, y, isNear ? 'S' : 'k');
          if (isNear) g.put(x - 1, y, 'k');
        } else if (sleeve) {
          g.put(x, y, isNear ? 'A' : 'D');
          if (isNear && i > 0) g.put(x - 1, y, 'A');
        } else {
          g.put(x, y, isNear ? 'S' : 'k');
          if (isNear) g.put(x - 1, y, 's');
        }
      }
    }

    arm(false, -far.swing);
    if (back) {
      leg(near, true);
      leg(far, false);
    } else {
      leg(far, false);
      leg(near, true);
    }
    for (int x = left(trunk - 1); x <= right(trunk - 1); x++) {
      g.put(x, hip, x == left(trunk - 1) ? p : (x == right(trunk - 1) ? r : q));
    }
    for (int i = 0; i < trunk; i++) {
      for (int x = left(i); x <= right(i); x++) {
        g.put(x, top + i, i == trunk - 1 ? 'C' : (x == left(i) ? 'A' : (x == right(i) ? 'C' : 'B')));
      }
    }
    if (dress) _skirt(_hipHalf, _hipHalf + 1);
    arm(true, -near.swing);
  }
}

void _drawHead(_Grid g, Shape shape, Facing facing, int top) {
  final int at = facing.index;
  g.art(_head[at], top);
  final (int, List<String>)? hair = _hair[shape.hair]?[at];
  if (hair != null) g.art(hair.$2, top + hair.$1);
  final (int, List<String>)? beard = _beard[shape.beard]?[at];
  if (beard != null) g.art(beard.$2, top + beard.$1);
  final (int, List<String>)? glasses = _glasses[shape.glasses]?[at];
  if (glasses != null) g.art(glasses.$2, top + glasses.$1);
  final (int, List<String>)? hat = _hat[shape.hat]?[at];
  if (hat != null) {
    // Hair does not grow through a hat: everything above its lowest row goes.
    final int brim = top + hat.$1 + hat.$2.length - 1;
    for (int y = 0; y < brim; y++) {
      for (int x = -middle; x <= middle; x++) {
        g.clear(x, y);
      }
    }
    g.art(hat.$2, top + hat.$1);
  }
}

// ---- Drawings: south, south-east, east, north-east, north. Rows are 11 wide, the sixth is the middle. ----

const List<List<String>> _head = [
  [
    '...sSSSk...', //
    '..sSSSSSk..',
    '..SSSSSSk..',
    '..SSESESk..',
    '..kSSSSSk..',
    '...kSSSk...',
    '....kSk....',
  ],
  [
    '...sSSSk...', //
    '..sSSSSSk..',
    '..SSSSSSS..',
    '..kSSESES..',
    '..kSSSSSS..',
    '...kSSSk...',
    '....kSk....',
  ],
  [
    '...sSSk....', //
    '..sSSSSk...',
    '..SSSSSS...',
    '..SSkSES...',
    '..kSSSSSS..',
    '...kSSSk...',
    '....kSk....',
  ],
  [
    '...sSSSk...', //
    '..sSSSSSk..',
    '..SSSSSSk..',
    '..SSSSkSk..',
    '..kSSSSSk..',
    '...kSSk....',
    '....kSk....',
  ],
  [
    '...sSSSk...', //
    '..sSSSSSk..',
    '..SSSSSSk..',
    '..SSSSSSk..',
    '..kSSSSSk..',
    '...kSSSk...',
    '....kkk....',
  ],
];

/// The first number: the drawing's first row, counted from the top of the head.
const Map<Hair, List<(int, List<String>)>> _hair = {
  Hair.buzz: [
    (0, ['...bbbbb...', '..bbbbbbb..', '..b.....b..']),
    (0, ['...bbbbb...', '..bbbbbbb..', '..bbb...b..', '..b........']),
    (0, ['...bbbb....', '..bbbbbb...', '..bbbb.....', '..bb.......', '..b........']),
    (0, ['...bbbbb...', '..bbbbbbb..', '..bbbbbbb..', '..bbbb.....', '..bbb......']),
    (0, ['...bbbbb...', '..bbbbbbb..', '..bbbbbbb..', '..bbbbbbb..', '..bbbbbbb..']),
  ],
  Hair.short: [
    (-1, ['....hHH....', '..hhHHHHd..', '..HHHHHHd..', '..HH...Hd..', '..H.....d..']),
    (-1, ['....hHHH...', '..hhHHHHd..', '..HHHHHHd..', '..HHHH..d..', '..dH.......', '..d........']),
    (-1, ['....hHH....', '..hhHHHd...', '..HHHHHd...', '..HHHHH....', '..dH.......', '..d........']),
    (-1, ['....hHH....', '..hhHHHHd..', '..HHHHHHd..', '..HHHHHHd..', '..HHHH..d..', '..dHHd.....']),
    (-1, ['....hHH....', '..hhHHHHd..', '..HHHHHHd..', '..HHHHHHd..', '..HHHHHHd..', '..dHHHHdd..']),
  ],
  Hair.quiff: [
    (-2, ['....hhHd...', '..hhHHHHd..', '..HHHHHHd..', '..HHHHHHd..', '..d.....d..']),
    (-2, ['.....hhHd..', '..hhHHHHHd.', '..HHHHHHHd.', '..HHHH..d..', '..dH.......']),
    (-2, ['.....hhHd..', '...hHHHHHd.', '..hHHHHHd..', '..HHHH.....', '..dH.......', '..d........']),
    (-2, ['.....hHd...', '..hhHHHHd..', '..HHHHHHd..', '..HHHHHHd..', '..HHHHHHd..', '..dHHd.....']),
    (-2, ['....hHHd...', '..hhHHHHd..', '..HHHHHHd..', '..HHHHHHd..', '..HHHHHHd..', '..dHHHHdd..']),
  ],
  Hair.balding: [
    (1, ['..H.....d..', '..H.....d..', '..H.....d..']),
    (1, ['..H........', '..HH.......', '..dH.......', '..d........']),
    (1, ['..H........', '..HHH......', '..dH.......', '..d........']),
    (2, ['..HHHHH....', '..HHHH.....', '..dHHd.....']),
    (2, ['..HHHHHHd..', '..HHHHHHd..', '..dHHHHdd..']),
  ],
  Hair.curly: [
    (-2, ['...hHhHd...', '..hHHHhHd..', '.hHhHHHHHd.', '.HHHHhHHdd.', '.HHH...HHd.', '.HH.....dd.', '.dd.....dd.']),
    (-2, ['...hHhHd...', '..hHHHhHd..', '.hHhHHHHHd.', '.HHHHhHHHd.', '.HhHHH..Hd.', '.HHHd......', '.dHHd......']),
    (
      -2,
      [
        '...hHhd....',
        '..hHHHhd...',
        '.hHhHHHHd..',
        '.HHHHhHHd..',
        '.HhHHHH....',
        '.HHHH......',
        '.dHHd......',
        '..dd.......',
      ],
    ),
    (
      -2,
      [
        '...hHhHd...',
        '..hHHHhHd..',
        '.hHhHHHHHd.',
        '.HHHHhHHHd.',
        '.HhHHHhHHd.',
        '.HHHhHHHd..',
        '.dHHHHHd...',
        '..dddd.....',
      ],
    ),
    (
      -2,
      [
        '...hHhHd...',
        '..hHHHhHd..',
        '.hHhHHHHHd.',
        '.HHHHhHHHd.',
        '.HhHHHhHHd.',
        '.HHHhHHHdd.',
        '.dHHHHHHdd.',
        '..ddddddd..',
      ],
    ),
  ],
  Hair.bob: [
    (0, ['...hHHHd...', '..hHHHHHd..', '.hHHHHHHHd.', '.HH.....dd.', '.HH.....dd.', '.dd.....dd.']),
    (0, ['...hHHHd...', '..hHHHHHd..', '.hHHHHHHHd.', '.HHHd....d.', '.HHH.....d.', '.ddd.......']),
    (0, ['...hHHd....', '..hHHHHd...', '.hHHHHHH...', '.HHHHd.....', '.HHHHd.....', '.dddd......']),
    (0, ['...hHHHd...', '..hHHHHHd..', '.hHHHHHHHd.', '.HHHHHHHHd.', '.HHHHHHHdd.', '.dddddddd..']),
    (0, ['...hHHHd...', '..hHHHHHd..', '.hHHHHHHHd.', '.HHHHHHHHd.', '.HHHHHHHdd.', '.ddddddddd.']),
  ],
  Hair.shoulder: [
    (0, ['...hHhHd...', '..hHHhHHd..', '.hHH...Hdd.', '.HH.....dd.', '.HH.....dd.', '.HHd...ddd.', '.dHd...ddd.']),
    (0, ['...hHHhd...', '..hHHHhHd..', '.hHHHH..Hd.', '.HHHd....d.', '.HHH.....d.', '.HHHd...dd.', '.dHHd..dd..']),
    (0, ['...hHHd....', '..hHHHHd...', '.hHHHHH....', '.HHHHd.....', '.HHHH......', '.HHHd......', '.dHd.......']),
    (0, ['...hHHHd...', '..hHHHHHd..', '.hHHHHHHHd.', '.HHHHHHHHd.', '.HHHHHHHdd.', '.HHHHHHHd..', '.dHHHHHd...']),
    (0, ['...hHHHd...', '..hHHHHHd..', '.hHHHHHHHd.', '.HHHHHHHHd.', '.HHHHHHHHd.', '.HHHHHHHdd.', '.dHHHHHHdd.']),
  ],
  Hair.long: [
    (
      0,
      [
        '...hHhHd...',
        '..hHHhHHd..',
        '.hHH...Hdd.',
        '.HH.....dd.',
        '.HH.....dd.',
        '.HHd...ddd.',
        '.HHd...ddd.',
        '.HH.....dd.',
        '.dH.....dd.',
        '..d.....d..',
      ],
    ),
    (
      0,
      [
        '...hHHhd...',
        '..hHHHhHd..',
        '.hHHHH..Hd.',
        '.HHHd....d.',
        '.HHH.....d.',
        '.HHHd...dd.',
        '.HHHd..ddd.',
        '.HHH....d..',
        '.dHH.......',
        '..dd.......',
      ],
    ),
    (
      0,
      [
        '...hHHd....',
        '..hHHHHd...',
        '.hHHHHH....',
        '.HHHHd.....',
        '.HHHH......',
        '.HHHd......',
        '.HHH.......',
        '.HHd.......',
        '.dHd.......',
        '..d........',
      ],
    ),
    (
      0,
      [
        '...hHHHd...',
        '..hHHHHHd..',
        '.hHHHHHHHd.',
        '.HHHHHHHHd.',
        '.HHHHHHHdd.',
        '.HHHHHHHd..',
        '.HHHHHHd...',
        '.HHHHHHd...',
        '.dHHHHd....',
        '..dHHd.....',
      ],
    ),
    (
      0,
      [
        '...hHHHd...',
        '..hHHHHHd..',
        '.hHHHHHHHd.',
        '.HHHHHHHHd.',
        '.HHHHHHHHd.',
        '.HHHHHHHdd.',
        '.HHHHHHHdd.',
        '.HHHHHHHdd.',
        '..HHHHHHd..',
        '...dHHHd...',
      ],
    ),
  ],
  Hair.ponytail: [
    (
      0,
      [
        '...hHHHd...',
        '..hHHHHHd..',
        '..H.....dd.',
        '........dHd',
        '........HHd',
        '.......dHHd',
        '.......dHH.',
        '.......HHd.',
        '.......dd..',
      ],
    ),
    (0, ['...hHHHd...', '.hhHHHHHd..', 'hH.HHH.....', 'HH.........', 'Hd.........', 'd..........']),
    (0, ['...hHHd....', '.hhHHHHd...', 'hHdHHHH....', 'HH.........', 'Hd.........', 'Hd.........', 'd..........']),
    (
      0,
      [
        '...hHHHd...',
        '..hHHHHHd..',
        '..HHhhHHd..',
        '..HhHHd.d..',
        '...HHd.....',
        '...HHd.....',
        '...HHd.....',
        '...Hd......',
        '...d.......',
      ],
    ),
    (
      0,
      [
        '...hHHHd...',
        '..hHHHHHd..',
        '..HHhhHHd..',
        '..HHHHdHd..',
        '...dHHdd...',
        '....HHd....',
        '....HHd....',
        '....HHd....',
        '.....d.....',
      ],
    ),
  ],
  Hair.bun: [
    (-3, ['...hHHHd...', '...HHHHd...', '....ddd....', '...hHHHd...', '..hHHHHHd..', '..H.....d..']),
    (-3, ['..hHHHd....', '..HHHHd....', '...ddd.....', '...hHHHd...', '..hHHHHHd..', '..HHH...d..', '..d........']),
    (-3, ['.hHHd......', '.HHHd......', '..dd.......', '...hHHd....', '..hHHHHd...', '..HHHHH....', '..dH.......']),
    (-3, ['...hHHHd...', '...HHHHd...', '....ddd....', '...hHHHd...', '..hHHHHHd..', '..HHHHHHd..', '..dHHH.....']),
    (-3, ['...hHHHd...', '...HHHHd...', '....ddd....', '...hHHHd...', '..hHHHHHd..', '..HHHHHHd..', '..dHHHHdd..']),
  ],
};

const (int, List<String>) _nothing = (0, []);

const Map<Beard, List<(int, List<String>)>> _beard = {
  Beard.stubble: [
    (4, ['..u.....u..', '...uuuuu...']),
    (4, ['...u....u..', '...uuuuu...']),
    (4, ['...uu......', '...uuuuu...']),
    _nothing,
    _nothing,
  ],
  Beard.moustache: [
    (4, ['...HHHHd...', '.....m.....']),
    (4, ['....HHHHd..', '......m....']),
    (4, ['.....HHHd..', '.......m...']),
    _nothing,
    _nothing,
  ],
  Beard.full: [
    (4, ['..H.HHH.d..', '...HHmHd...', '....HHd....']),
    (4, ['..HH.HHH...', '...HHHmHd..', '....HHHd...']),
    (4, ['...HH.HH...', '...HHHHm...', '....HHHd...']),
    (4, ['......H....', '....HHd....']),
    _nothing,
  ],
};

const Map<Glasses, List<(int, List<String>)>> _glasses = {
  Glasses.clear: [
    (3, ['..gl.g.lg..', '...gg.gg...']),
    (3, ['..ggl.g.l..', '....gg.gg..']),
    (3, ['..gggl.g...', '.....gg....']),
    (3, ['......gg...']),
    _nothing,
  ],
  Glasses.dark: [
    (3, ['..nngnngn..', '...nn.nn...']),
    (3, ['..nnngnng..', '....nn.nn..']),
    (3, ['..nnnngn...', '.....nn....']),
    (3, ['......nn...']),
    _nothing,
  ],
};

const Map<Hat, List<(int, List<String>)>> _hat = {
  Hat.cap: [
    (-1, ['...xXXXy...', '..xXwwXXy..', '..XXwwXXy..', '..Xyyyyyyyy']),
    (-1, ['...xXXXy...', '..xXXwwXy..', '..XXXwwXy..', '..XXyyyyyyy']),
    (-1, ['...xXXy....', '..xXXXwy...', '..XXXXwy...', '..XXyyyyyyy']),
    (-1, ['...xXXXy...', '..xXXXXXy..', '..XXXXXXy..', '..XXXXXXyyy']),
    (-1, ['...xXXXy...', '..xXXXXXy..', '..XXXXXXy..', '..XXyyyXy..']),
  ],
  Hat.beanie: [
    (-3, ['....wwv....', '....wwv....', '...xXXXy...', '..xXXXXXy..', '..XXXXXXy..', '..wwwwwwv..']),
    (-3, ['....wwv....', '....wwv....', '...xXXXy...', '..xXXXXXy..', '..XXXXXXy..', '..wwwwwwv..']),
    (-3, ['...wwv.....', '...wwv.....', '...xXXy....', '..xXXXXy...', '..XXXXXy...', '..wwwwwv...']),
    (-3, ['....wwv....', '....wwv....', '...xXXXy...', '..xXXXXXy..', '..XXXXXXy..', '..wwwwwwv..']),
    (-3, ['....wwv....', '....wwv....', '...xXXXy...', '..xXXXXXy..', '..XXXXXXy..', '..wwwwwwv..']),
  ],
  Hat.brim: [
    (-2, ['...xXXXy...', '..xXXXXXy..', '..yyyyyyy..', 'xXXXXXXXXXy']),
    (-2, ['...xXXXy...', '..xXXXXXy..', '..yyyyyyy..', 'xXXXXXXXXXy']),
    (-2, ['...xXXy....', '..xXXXXy...', '..yyyyyy...', 'xXXXXXXXXy.']),
    (-2, ['...xXXXy...', '..xXXXXXy..', '..yyyyyyy..', 'xXXXXXXXXXy']),
    (-2, ['...xXXXy...', '..xXXXXXy..', '..yyyyyyy..', 'xXXXXXXXXXy']),
  ],
};

// ---- Colours ----

/// Three tones: light, base, shadow.
typedef Ramp = (int, int, int);

const List<Ramp> skins = [
  (0xFCE4D2, 0xF2C8AC, 0xCC957A),
  (0xF4D0B0, 0xE0A884, 0xB87A58),
  (0xE4B88C, 0xCB9466, 0x9C6A44),
  (0xC8946A, 0xA87248, 0x7C5030),
  (0xA8744E, 0x8A5A3A, 0x643E26),
  (0x8C6048, 0x6E4834, 0x4C3022),
];

const List<Ramp> hairs = [
  (0x44403E, 0x2A2726, 0x161414),
  (0x6E4A30, 0x4A2F1E, 0x2E1B10),
  (0xA06A38, 0x7A4C24, 0x52301A),
  (0xD88A48, 0xB8622A, 0x84401A),
  (0xE8C070, 0xC89A48, 0x94692C),
  (0xF8E4A8, 0xE4C478, 0xB4904C),
  (0xC0C0C4, 0x96969C, 0x68686E),
  (0xF4F4F6, 0xD8D8DE, 0xA6A6B0),
  (0xF49AC0, 0xD85E94, 0x9C3A68),
  (0x7CC0F0, 0x3E8CD0, 0x265E98),
];

/// Shirts and hats: light, base, shadow; the far sleeve's shadow is worked out from the last.
const List<Ramp> cloths = [
  (0xF07A6E, 0xD8443C, 0xA02A28),
  (0xF8A860, 0xE07A28, 0xA85214),
  (0xF8DC70, 0xE4B830, 0xB08418),
  (0x9CD868, 0x5CA83C, 0x3A7826),
  (0x68CCB4, 0x2C9A84, 0x1C6C5E),
  (0x78C0FF, 0x3C8CE8, 0x2462B8),
  (0x6C84D8, 0x3C52A8, 0x283878),
  (0xBC94E8, 0x8A5CC8, 0x5E3A94),
  (0xF4A0C8, 0xDC6098, 0xA43C6C),
  (0xB08868, 0x845E40, 0x5A3E28),
  (0xF8F8F4, 0xDCDCD8, 0xA8A8AC),
  (0x64666E, 0x42444C, 0x2A2C32),
];

const List<Ramp> trousers = [
  (0x8C8C9C, 0x6A6A7A, 0x4A4A58),
  (0x6E94C8, 0x4A6CA0, 0x324C78),
  (0x50525C, 0x363842, 0x22242C),
  (0xC8AC84, 0xA48860, 0x786040),
  (0x84A070, 0x5E7A4C, 0x425834),
  (0xA05858, 0x7C3C40, 0x56282C),
];

/// Which colour each part has: places in the lists above.
class Colours {
  const Colours({this.skin = 1, this.hair = 2, this.cloth = 5, this.trousers = 0, this.hat = 0});

  final int skin;
  final int hair;
  final int cloth;
  final int trousers;
  final int hat;

  /// 0xRRGGBB of every role.
  Map<String, int> get roles {
    final Ramp s = skins[skin],
        h = _hairOn(s, hairs[hair]),
        c = cloths[cloth],
        p = _trousersOf(trousers),
        x = cloths[hat];
    return {
      's': s.$1,
      'S': s.$2,
      'k': s.$3,
      'u': _mix(s.$3, h.$2, 0.35),
      'E': 0x1A100C,
      'm': _mix(s.$3, 0x7A1E1E, 0.7),
      'b': _mix(s.$2, h.$2, 0.55), //
      'h': h.$1, 'H': h.$2, 'd': h.$3,
      'A': c.$1, 'B': c.$2, 'C': c.$3, 'D': _mix(c.$3, 0x101020, 0.3),
      'P': p.$1, 'Q': p.$2, 'R': p.$3,
      'F': 0x5A3A22, 'G': 0x3A2616,
      'x': x.$1, 'X': x.$2, 'y': x.$3,
      'g': 0x5E7FB8, 'l': 0xCFE3F0, 'w': 0xFAFAF6, 'v': 0xBCC2C6, 'n': 0x20222A,
    };
  }
}

Ramp _trousersOf(int i) => trousers[i];

/// Hair of nearly the skin's colour hides the beard and the face's edge (blind test 3): dark hair goes darker there,
/// fair hair lighter.
Ramp _hairOn(Ramp skin, Ramp hair) {
  int part(int c, int shift) => c >> shift & 0xFF;
  int far = 0;
  for (final int shift in const [16, 8, 0]) {
    final int d = part(skin.$2, shift) - part(hair.$2, shift);
    far += d * d;
  }
  if (far >= 35 * 35) return hair;
  final bool fair = part(hair.$2, 8) > 120;
  int move(int c) => fair ? _mix(c, 0xFFF6E0, 0.4) : _mix(c, 0x100806, 0.5);
  return (move(hair.$1), move(hair.$2), move(hair.$3));
}

int _mix(int a, int b, double t) {
  int part(int shift) {
    final int x = a >> shift & 0xFF, y = b >> shift & 0xFF;
    return (x + (y - x) * t).round() << shift;
  }

  return part(16) | part(8) | part(0);
}
