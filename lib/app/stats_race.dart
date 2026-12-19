import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'polish.dart';

// The ranking that drives to its new order (ISSUE-016; vault 05_DESIGN/statystyki.md → Ruch, R-a — the author at stop #2:
// "liczby się zmieniają, a ludzie się mijają", as in the first version's chart).
//
// One clock drives everything and a drive only repaints: the rows move in [RaceColumn]'s paint, a bar ([RaceTrack] in
// the row's bar) and a number ([RaceNumber]) follow the same clock in their own paint, and rows off the screen are not
// painted until the rows stand. Nothing is built or laid out again while the rows move — with about 150 rows of a
// year, building and laying them out on every frame took 30–36 ms a frame on the emulator (round 2 of qa).

/// How long a ranking takes to its new order: 1 s with a gentle start and end, as the first version's
/// `chartAnimationDuration` (1000 ms, `easeInOut`). The rows, their bars and their numbers take the same time.
const Duration raceDuration = Duration(milliseconds: 1000);
const Curve raceCurve = Curves.easeInOut;

/// The rows of a ranking one under the other, across the whole width, that drive to their new places when [round]
/// changes — the year, the mode or the group (R-a). **Every child needs a key**, the same from one order to the next
/// (a person's or an activity's id), so a row moves instead of being built anew. A row new to the list comes up from
/// under its end; a row gone from it is gone at once and the rest close the gap. A change during a drive starts from
/// where the rows are, without a jump. With the phone's animations off the rows stand in their places at once.
class RaceColumn extends StatefulWidget {
  const RaceColumn({super.key, required this.round, required this.children});

  /// What the order is of; a different value drives the rows to their new places.
  final Object round;
  final List<Widget> children;

  @override
  State<RaceColumn> createState() => _RaceColumnState();
}

class _RaceColumnState extends State<RaceColumn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drive = AnimationController(
    vsync: this,
    duration: raceDuration,
    value: 1,
  );
  late final CurvedAnimation _shown = CurvedAnimation(
    parent: _drive,
    curve: raceCurve,
  );

  /// Counts the drives; the layout starts a new one when it changes.
  int _start = 0;

  /// How far the last drive had gone when this one started: the rows set off from there.
  double _at = 1;
  bool _still = false;

  @override
  void didUpdateWidget(RaceColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.round == oldWidget.round) return;
    _at = _shown.value;
    _start++;
    if (_still) {
      _drive.value = 1;
    } else {
      _drive.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    _drive.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _still = MediaQuery.disableAnimationsOf(context);
    // The screen reader goes down the ranking by its order, not by where the rows stood when they set off: the rows
    // have a node of their own and each row its place in it.
    return RaceScope(
      shown: _shown,
      start: _start,
      at: _at,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: _RaceLayout(
          shown: _shown,
          start: _start,
          at: _at,
          scroll: Scrollable.maybeOf(context)?.position,
          children: [
            for (final (int i, Widget row) in widget.children.indexed)
              // A row passing others repaints only its own layer's place.
              RepaintBoundary(
                key: row.key,
                child: Semantics(
                  container: true,
                  sortKey: OrdinalSortKey(i.toDouble()),
                  child: row,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the rows of a [RaceColumn] follow: its clock, the number of its drive and where the last drive had got to when
/// this one started.
class RaceScope extends InheritedWidget {
  const RaceScope({
    super.key,
    required this.shown,
    required this.start,
    required this.at,
    required super.child,
  });

  final Animation<double> shown;
  final int start;
  final double at;

  static RaceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RaceScope>();

  @override
  bool updateShouldNotify(RaceScope oldWidget) =>
      start != oldWidget.start || shown != oldWidget.shown;
}

/// A row's value through the drives of its [RaceColumn]: in a new drive it sets off from where it is shown; otherwise,
/// outside a ranking or with the phone's animations off, it stands at once.
class RaceTrack {
  double? _from;
  double _to = 0;
  int? _start;

  double get from => _from ?? _to;
  double get to => _to;

  void follow(double target, RaceScope? scope, {required bool still}) {
    final int? start = _start;
    if (scope == null || still || start == null) {
      _from = target;
      _to = target;
    } else if (scope.start != start) {
      _from = lerpDouble(from, _to, scope.at);
      _to = target;
    } else if (target != _to) {
      _from = target;
      _to = target;
    }
    _start = scope?.start;
  }

  /// The value shown now: between [from] and [to] by the clock.
  double at(Animation<double>? shown) =>
      shown == null ? _to : lerpDouble(from, _to, shown.value)!;
}

/// The value of a row (#ST8): it counts to its new number while the row drives to its place, in the row's paint (R-a);
/// at once with the phone's animations off. A row new to the list shows its number at once. Every row of a list keeps
/// the width of the list's [widest] number: the names and the bars' track stand still while the numbers count, and a
/// bar's length means the same in every row.
class RaceNumber extends StatefulWidget {
  const RaceNumber({
    super.key,
    required this.value,
    required this.widest,
    required this.style,
  });

  final int value;
  final int widest;
  final TextStyle style;

  @override
  State<RaceNumber> createState() => _RaceNumberState();
}

class _RaceNumberState extends State<RaceNumber> {
  final RaceTrack _track = RaceTrack();

  @override
  Widget build(BuildContext context) {
    final RaceScope? scope = RaceScope.maybeOf(context);
    _track.follow(
      widget.value.toDouble(),
      scope,
      still: MediaQuery.disableAnimationsOf(context),
    );
    return _RaceNumberBox(
      from: _track.from,
      to: _track.to,
      widest: widget.widest.toDouble(),
      shown: scope?.shown,
      style: DefaultTextStyle.of(context).style.merge(widget.style),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
    );
  }
}

class _RaceNumberBox extends LeafRenderObjectWidget {
  const _RaceNumberBox({
    required this.from,
    required this.to,
    required this.widest,
    required this.shown,
    required this.style,
    required this.textScaler,
    required this.textDirection,
  });

  final double from;
  final double to;
  final double widest;
  final Animation<double>? shown;
  final TextStyle style;
  final TextScaler textScaler;
  final TextDirection textDirection;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderRaceNumber(
    from: from,
    to: to,
    widest: widest,
    shown: shown,
    style: style,
    textScaler: textScaler,
    textDirection: textDirection,
  );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderRaceNumber renderObject,
  ) {
    renderObject
      ..shown = shown
      ..from = from
      ..to = to
      ..widest = widest
      ..style = style
      ..textScaler = textScaler
      ..textDirection = textDirection;
  }
}

class _RenderRaceNumber extends RenderBox {
  _RenderRaceNumber({
    required double from,
    required double to,
    required double widest,
    required Animation<double>? shown,
    required TextStyle style,
    required TextScaler textScaler,
    required TextDirection textDirection,
  }) : _from = from,
       _to = to,
       _widest = widest,
       _shown = shown,
       _style = style,
       _textScaler = textScaler,
       _textDirection = textDirection;

  double _from;
  set from(double value) {
    if (value == _from) return;
    _from = value;
    markNeedsLayout();
  }

  double _to;
  set to(double value) {
    if (value == _to) return;
    _to = value;
    markNeedsLayout();
  }

  double _widest;
  set widest(double value) {
    if (value == _widest) return;
    _widest = value;
    markNeedsLayout();
  }

  Animation<double>? _shown;
  set shown(Animation<double>? value) {
    if (value == _shown) return;
    if (attached) _unlisten();
    _shown = value;
    if (attached) _listen();
    markNeedsLayout();
  }

  TextStyle _style;
  set style(TextStyle value) {
    if (value == _style) return;
    _style = value;
    _shownText = null;
    markNeedsLayout();
  }

  TextScaler _textScaler;
  set textScaler(TextScaler value) {
    if (value == _textScaler) return;
    _textScaler = value;
    _shownText = null;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    _shownText = null;
    markNeedsLayout();
  }

  final TextPainter _painter = TextPainter(maxLines: 1);
  String? _shownText;

  bool get _driving => _shown != null && _shown!.value < 1;

  void _listen() {
    _shown?.addListener(markNeedsPaint);
    _shown?.addStatusListener(_status);
  }

  void _unlisten() {
    _shown?.removeListener(markNeedsPaint);
    _shown?.removeStatusListener(_status);
  }

  // Standing again: the width of the number it shows.
  void _status(AnimationStatus status) {
    if (status.isCompleted) markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen();
  }

  @override
  void detach() {
    _unlisten();
    super.detach();
  }

  @override
  void dispose() {
    _painter.dispose();
    super.dispose();
  }

  /// The sizes measured, shared by every number: the rows of a list measure the same widest number.
  static final Map<(String, TextStyle, TextScaler, TextDirection), Size>
  _measured = {};

  Size _measure(double value) {
    final String text = groupedNumber(value.round());
    final (String, TextStyle, TextScaler, TextDirection) key = (
      text,
      _style,
      _textScaler,
      _textDirection,
    );
    final Size? known = _measured[key];
    if (known != null) return known;
    final TextPainter p = TextPainter(
      text: TextSpan(text: text, style: _style),
      textDirection: _textDirection,
      textScaler: _textScaler,
      maxLines: 1,
    )..layout();
    final Size size = p.size;
    p.dispose();
    if (_measured.length > 256) _measured.clear();
    return _measured[key] = size;
  }

  // Tabular figures: the biggest number is the widest.
  Size _size(BoxConstraints constraints) => constraints.constrain(
    _measure(math.max(math.max(_to, _widest), _driving ? _from : 0)),
  );

  @override
  Size computeDryLayout(BoxConstraints constraints) => _size(constraints);

  @override
  double computeMinIntrinsicWidth(double height) =>
      _size(const BoxConstraints()).width;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _size(const BoxConstraints()).width;

  @override
  double computeMinIntrinsicHeight(double width) =>
      _size(const BoxConstraints()).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _size(const BoxConstraints()).height;

  @override
  void performLayout() {
    size = _size(constraints);
  }

  /// The number as painted now (for tests: `shown` in the diagnostics).
  String get _now {
    final Animation<double>? shown = _shown;
    final double value = shown == null
        ? _to
        : lerpDouble(_from, _to, shown.value)!;
    return groupedNumber(value.round());
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty('shown', _now));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final Animation<double>? shown = _shown;
    final double value = shown == null
        ? _to
        : lerpDouble(_from, _to, shown.value)!;
    final String text = groupedNumber(value.round());
    if (text != _shownText) {
      _painter
        ..text = TextSpan(text: text, style: _style)
        ..textDirection = _textDirection
        ..textScaler = _textScaler
        ..layout();
      _shownText = text;
    }
    _painter.paint(
      context.canvas,
      offset +
          Offset(
            size.width - _painter.width,
            (size.height - _painter.height) / 2,
          ),
    );
  }
}

class _RaceLayout extends MultiChildRenderObjectWidget {
  const _RaceLayout({
    required this.shown,
    required this.start,
    required this.at,
    required this.scroll,
    super.children,
  });

  final Animation<double> shown;
  final int start;
  final double at;
  final Listenable? scroll;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderRace(shown: shown, start: start, at: at, scroll: scroll);

  @override
  void updateRenderObject(BuildContext context, _RenderRace renderObject) {
    renderObject
      ..shown = shown
      ..scroll = scroll
      ..at = at
      ..start = start;
  }
}

class _RaceParentData extends ContainerBoxParentData<RenderBox> {
  /// Where the row sets off from in this drive; null until its first layout.
  double? from;

  /// Its place in the present order.
  double to = 0;
}

class _RenderRace extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _RaceParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _RaceParentData> {
  _RenderRace({
    required Animation<double> shown,
    required int start,
    required this.at,
    required Listenable? scroll,
  }) : _shown = shown,
       _start = start,
       _scroll = scroll;

  /// The scrolling of the list: rows coming onto the screen get painted.
  Listenable? _scroll;
  set scroll(Listenable? value) {
    if (value == _scroll) return;
    if (attached) _scroll?.removeListener(_scrolled);
    _scroll = value;
    if (attached) _scroll?.addListener(_scrolled);
    markNeedsPaint();
  }

  /// The part painted last time; null when every row was.
  (double, double)? _painted;

  void _scrolled() {
    final (double, double)? painted = _painted;
    final (double, double)? seen = _onScreen(margin: 0);
    if (painted == null || seen == null) return;
    if (seen.$1 < painted.$1 || seen.$2 > painted.$2) markNeedsPaint();
  }

  Animation<double> _shown;
  set shown(Animation<double> value) {
    if (value == _shown) return;
    if (attached) _unlisten();
    _shown = value;
    if (attached) _listen();
    markNeedsPaint();
  }

  int _start;
  set start(int value) {
    if (value == _start) return;
    _start = value;
    _restart = true;
    markNeedsLayout();
  }

  double at;

  bool _first = true;
  bool _restart = false;

  /// The height of the last order: a new row comes up from there.
  double _extent = 0;

  final LayerHandle<ClipRectLayer> _clip = LayerHandle<ClipRectLayer>();

  @override
  bool get isRepaintBoundary => true;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _RaceParentData) {
      child.parentData = _RaceParentData();
    }
  }

  void _listen() {
    _shown.addListener(markNeedsPaint);
    _shown.addStatusListener(_status);
  }

  void _unlisten() {
    _shown.removeListener(markNeedsPaint);
    _shown.removeStatusListener(_status);
  }

  // The screen reader's rectangles follow the rows once they stand.
  void _status(AnimationStatus status) {
    if (status.isCompleted) markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen();
    _scroll?.addListener(_scrolled);
  }

  @override
  void detach() {
    _scroll?.removeListener(_scrolled);
    _unlisten();
    super.detach();
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  double _y(_RaceParentData data) {
    final double? from = data.from;
    return from == null ? data.to : lerpDouble(from, data.to, _shown.value)!;
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final BoxConstraints row = BoxConstraints.tightFor(
      width: constraints.maxWidth,
    );
    double height = 0;
    RenderBox? child = firstChild;
    while (child != null) {
      height += child.getDryLayout(row).height;
      child = childAfter(child);
    }
    return constraints.constrain(Size(constraints.maxWidth, height));
  }

  @override
  void performLayout() {
    final BoxConstraints row = BoxConstraints.tightFor(
      width: constraints.maxWidth,
    );
    double y = 0;
    RenderBox? child = firstChild;
    while (child != null) {
      child.layout(row, parentUsesSize: true);
      final _RaceParentData data = child.parentData! as _RaceParentData;
      final double? from = data.from;
      if (_first) {
        data.from = y;
      } else if (_restart) {
        // Off from where the row is now — or, new to the list, from under its end.
        data.from = from == null ? _extent : lerpDouble(from, data.to, at)!;
      } else {
        data.from = from ?? y;
      }
      data.to = y;
      data.offset = Offset(0, y);
      y += child.size.height;
      child = data.nextSibling;
    }
    _first = false;
    _restart = false;
    _extent = y;
    size = constraints.constrain(Size(constraints.maxWidth, y));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_shown.value < 1) {
      // A row coming up from under the end stays inside the list until it gets there.
      _clip.layer = context.pushClipRect(
        needsCompositing,
        offset,
        Offset.zero & size,
        _paintRows,
        oldLayer: _clip.layer,
      );
    } else {
      _clip.layer = null;
      _paintRows(context, offset);
    }
  }

  void _paintRows(PaintingContext context, Offset offset) {
    // Only the rows on the screen, and a screen above and below it, are painted; scrolling paints the next ones.
    final (double, double)? seen = _onScreen(margin: 1);
    _painted = seen;
    RenderBox? child = firstChild;
    while (child != null) {
      final _RaceParentData data = child.parentData! as _RaceParentData;
      final double y = _y(data);
      if (seen == null || (y + child.size.height >= seen.$1 && y <= seen.$2)) {
        context.paintChild(child, offset + Offset(0, y));
      }
      child = data.nextSibling;
    }
  }

  /// From where to where the rows are on the screen, with [margin] screens more both ways; null outside a scrolling
  /// view.
  (double, double)? _onScreen({required double margin}) {
    final RenderAbstractViewport? viewport = RenderAbstractViewport.maybeOf(
      this,
    );
    if (viewport is! RenderBox) return null;
    final RenderBox box = viewport as RenderBox;
    final double top = MatrixUtils.transformPoint(
      getTransformTo(box),
      Offset.zero,
    ).dy;
    final double height = box.size.height;
    return (-top - margin * height, -top + (1 + margin) * height);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    RenderBox? child = lastChild;
    while (child != null) {
      final RenderBox row = child;
      final _RaceParentData data = row.parentData! as _RaceParentData;
      final bool hit = result.addWithPaintOffset(
        offset: Offset(0, _y(data)),
        position: position,
        hitTest: (result, transformed) =>
            row.hitTest(result, position: transformed),
      );
      if (hit) return true;
      child = data.previousSibling;
    }
    return false;
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(
      0,
      _y(child.parentData! as _RaceParentData),
      0,
      1,
    );
  }
}
