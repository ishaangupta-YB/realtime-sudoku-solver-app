import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_vision/src/digits/cell_extractor.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import 'fixtures.dart';

void main() {
  late CellExtractor extractor;

  setUp(() => extractor = CellExtractor());
  tearDown(() => extractor.dispose());

  final fixtures = loadFixtures();

  test('fixtures cover printed and handwritten grids', () {
    expect(fixtures.where((f) => f.kind == 'printed'), hasLength(12));
    expect(fixtures.where((f) => f.kind == 'handwritten'), hasLength(4));
  });

  for (final fixture in fixtures) {
    test('${fixture.name} matches the Python reference crops', () {
      final cells = extractor.extract(fixture.warped);
      expect(cells.hasInk, fixture.hasInk);

      final mosaic = fixture.cellMosaic;
      const side = 9 * cellInputSize;
      expect(mosaic, hasLength(side * side));
      final expected = Uint8List(cells.crops.length);
      for (var cell = 0; cell < 81; cell++) {
        final row = cell ~/ 9;
        final col = cell % 9;
        for (var y = 0; y < cellInputSize; y++) {
          final from = (row * cellInputSize + y) * side + col * cellInputSize;
          final to = (cell * cellInputSize + y) * cellInputSize;
          expected.setRange(to, to + cellInputSize, mosaic, from);
        }
      }
      expect(cells.crops, expected);
    });
  }

  test('a blank page has no ink', () {
    final blank = Uint8List(warpedSize * warpedSize)..fillRange(0, 202500, 200);
    final cells = extractor.extract(blank);
    expect(cells.hasInk, everyElement(isFalse));
    expect(cells.crops, everyElement(0));
  });

  test('grid lines alone leave every cell empty', () {
    final grid = Uint8List(warpedSize * warpedSize)..fillRange(0, 202500, 230);
    for (var line = 0; line <= 9; line++) {
      final thickness = line % 3 == 0 ? 4 : 2;
      final start = (line * 50 - thickness ~/ 2).clamp(0, 450 - thickness);
      for (var t = start; t < start + thickness; t++) {
        for (var i = 0; i < warpedSize; i++) {
          grid[t * warpedSize + i] = 30;
          grid[i * warpedSize + t] = 30;
        }
      }
    }
    expect(extractor.extract(grid).hasInk, everyElement(isFalse));
  });

  test('rejects input that is not 450x450', () {
    expect(() => extractor.extract(Uint8List(100)), throwsArgumentError);
  });
}
