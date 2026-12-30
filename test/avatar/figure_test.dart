import 'package:flutter_test/flutter_test.dart';
import 'package:friendsheet/avatar/figure.dart';

// ISSUE-032, ISSUE-033: the drawing itself. The whole of it — 855 360 pictures — was checked once with the prototype's
// check.dart; here every shape stands in the five drawn facings and every body walks.

const List<Facing> _drawn = [
  Facing.south,
  Facing.southEast,
  Facing.east,
  Facing.northEast,
  Facing.north,
];

List<String> _of(Shape s, Facing f, [int frame = 0]) {
  final List<String> rows = drawFigure(s, f, frame);
  expect(rows, hasLength(cellHeight));
  for (final String r in rows) {
    expect(r, hasLength(cellWidth));
  }
  expect(
    rows.last.contains(RegExp('[^.]')),
    isTrue,
    reason: 'somebody stands on the ground',
  );
  return rows;
}

void main() {
  // `put` asserts that nothing leaves the cell.
  test('every head on every facing', () {
    for (final Hair hair in Hair.values) {
      for (final Beard beard in Beard.values) {
        for (final Glasses glasses in Glasses.values) {
          for (final Hat hat in Hat.values) {
            for (final FigureHeight height in FigureHeight.values) {
              for (final Facing f in _drawn) {
                _of(
                  Shape(
                    hair: hair,
                    beard: beard,
                    glasses: glasses,
                    hat: hat,
                    height: height,
                  ),
                  f,
                );
              }
            }
          }
        }
      }
    }
  });

  test('every body on every facing, standing and walking', () {
    for (final FigureHeight height in FigureHeight.values) {
      for (final FigureBuild build in FigureBuild.values) {
        for (final Outfit outfit in Outfit.values) {
          for (final Facing f in Facing.values) {
            for (int frame = 0; frame <= walkFrames; frame++) {
              _of(
                Shape(height: height, build: build, outfit: outfit),
                f,
                frame,
              );
            }
          }
        }
      }
    }
  });

  test('every choice draws something else, and the steps differ', () {
    String front(Shape s) => _of(s, Facing.south).join('\n');
    void differ(List<Shape> shapes) => expect({
      for (final Shape s in shapes) front(s),
    }, hasLength(shapes.length));
    differ([for (final v in Hair.values) Shape(hair: v)]);
    differ([for (final v in Beard.values) Shape(beard: v)]);
    differ([for (final v in Glasses.values) Shape(glasses: v)]);
    differ([for (final v in Hat.values) Shape(hat: v)]);
    differ([for (final v in Outfit.values) Shape(outfit: v)]);
    differ([for (final v in FigureHeight.values) Shape(height: v)]);
    differ([for (final v in FigureBuild.values) Shape(build: v)]);
    expect({
      for (int i = 0; i <= walkFrames; i++)
        _of(const Shape(), Facing.east, i).join('\n'),
    }, hasLength(walkFrames + 1));
  });

  test('the head starts where headTopOf says, whatever is on it', () {
    for (final FigureHeight h in FigureHeight.values) {
      final List<String> bald = _of(
        Shape(height: h, hair: Hair.bald),
        Facing.south,
      );
      expect(topOf(bald), headTopOf(Shape(height: h)));
      // A bun or a pompom reaches three rows higher at most — the bust shows them whole.
      for (final Hair hair in Hair.values) {
        for (final Hat hat in Hat.values) {
          expect(
            topOf(_of(Shape(height: h, hair: hair, hat: hat), Facing.south)),
            greaterThanOrEqualTo(headTopOf(Shape(height: h)) - 3),
          );
        }
      }
    }
  });
}
