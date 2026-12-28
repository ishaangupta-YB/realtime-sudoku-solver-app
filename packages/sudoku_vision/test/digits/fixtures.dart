import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;

const _directory = 'test/digits/fixtures';

/// One synthetic rectified grid written by `ml/make_test_grids.py`.
class GridFixture {
  GridFixture(this.name, this.kind, this.digits, this.hasInk);

  final String name;

  /// `printed` or `handwritten`.
  final String kind;

  /// The true digit of each cell, 0 for empty.
  final List<int> digits;

  /// Whether the Python reference found ink in each cell.
  final List<bool> hasInk;

  /// The 450x450 rectified grid.
  Uint8List get warped => _gray('$_directory/$name.png');

  /// The reference crops as a 9x9 mosaic of 28x28 tiles.
  Uint8List get cellMosaic => _gray('$_directory/${name}_cells.png');
}

List<GridFixture> loadFixtures() {
  final index =
      jsonDecode(File('$_directory/index.json').readAsStringSync()) as List;
  return [
    for (final entry in index.cast<Map<String, dynamic>>())
      GridFixture(
        entry['name'] as String,
        entry['kind'] as String,
        [for (final c in (entry['digits'] as String).split('')) int.parse(c)],
        [for (final c in (entry['has_ink'] as String).split('')) c == '1'],
      ),
  ];
}

/// [grid] turned counter-clockwise by [turns] quarter turns.
List<T> turned<T>(List<T> grid, int turns) {
  var out = grid;
  for (var t = 0; t < turns; t++) {
    out = [
      for (var row = 0; row < 9; row++)
        for (var col = 0; col < 9; col++) out[col * 9 + 8 - row],
    ];
  }
  return out;
}

Uint8List loadModel() => File('assets/digits.onnx').readAsBytesSync();

Uint8List _gray(String path) {
  final image = cv.imread(path, flags: cv.IMREAD_GRAYSCALE);
  final bytes = Uint8List.fromList(image.data);
  image.dispose();
  return bytes;
}
