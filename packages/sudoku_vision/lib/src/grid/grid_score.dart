import 'dart:typed_data';

/// Evidence for a 9x9 grid in a rectified binary image.
///
/// The image is square with side `n + 1` where the outer border is expected on
/// rows and columns 0 and n, and ink is non-zero.
class GridScore {
  const GridScore(this.onLines, this.betweenLines, this.density);

  /// How many of the 180 cell-length segments of the 20 expected grid lines
  /// carry a line.
  final int onLines;

  /// How many of the 162 cell-length segments half-way between grid lines
  /// carry a line. High values mean a finer grid than 9x9.
  final int betweenLines;

  /// Fraction of ink pixels.
  final double density;
}

/// A segment counts as a line when some row or column inside the tolerance
/// band is inked along this fraction of the segment. Between grid lines the
/// bar is higher than any digit stroke is tall, so that givens are not
/// mistaken for the lines of a finer grid.
const double _onLineFill = 0.6;
const double _betweenFill = 0.85;

GridScore scoreGrid(Uint8List bin, int side) {
  final n = side - 1;
  final cell = n / 9.0;
  var ink = 0;
  for (var i = 0; i < side * side; i++) {
    if (bin[i] > 127) ink++;
  }

  // The image and its transpose as 0/1 so both directions share one loop.
  final horiz = Uint8List(side * side);
  final vert = Uint8List(side * side);
  for (var y = 0; y < side; y++) {
    for (var x = 0; x < side; x++) {
      final v = bin[y * side + x] > 127 ? 1 : 0;
      vert[y * side + x] = v;
      horiz[x * side + y] = v;
    }
  }

  int count(
    Uint8List img,
    double Function(int k) centre,
    int lines,
    int tol,
    double fill,
  ) {
    var total = 0;
    for (var k = 0; k < lines; k++) {
      final c = centre(k).round();
      final lo = c - tol < 0 ? 0 : c - tol;
      final hi = c + tol + 1 > side ? side : c + tol + 1;
      for (var s = 0; s < 9; s++) {
        final r0 = (s * cell).round(), r1 = ((s + 1) * cell).round();
        final need = fill * (r1 - r0);
        for (var x = lo; x < hi; x++) {
          var sum = 0;
          for (var y = r0; y < r1; y++) {
            sum += img[y * side + x];
          }
          if (sum >= need) {
            total++;
            break;
          }
        }
      }
    }
    return total;
  }

  final onTol = (cell * 0.15).round();
  final betweenTol = (cell * 0.30).round();
  var on = 0, between = 0;
  for (final img in [vert, horiz]) {
    on += count(img, (k) => k * cell, 10, onTol, _onLineFill);
    between += count(img, (k) => (k + 0.5) * cell, 9, betweenTol, _betweenFill);
  }
  return GridScore(on, between, ink / (side * side));
}
