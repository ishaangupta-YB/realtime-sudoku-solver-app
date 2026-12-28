import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_vision/sudoku_vision.dart';

/// One labelled photo from `fixtures/images/`.
class Fixture {
  Fixture(this.name, this.imagePath, this.cells, this.corners);

  final String name;
  final String imagePath;

  /// The printed digits, 0 for blank.
  final Uint8List cells;
  final List<Point2> corners;

  GrayFrame load() => loadGray(imagePath);
}

Uint8List loadModel() =>
    File('../packages/sudoku_vision/assets/digits.onnx').readAsBytesSync();

GrayFrame loadGray(String path) {
  final mat = cv.imread(path, flags: cv.IMREAD_GRAYSCALE);
  try {
    return GrayFrame(
      luma: Uint8List.fromList(mat.data),
      width: mat.cols,
      height: mat.rows,
      rowStride: mat.cols,
    );
  } finally {
    mat.dispose();
  }
}

List<Fixture> loadFixtures() {
  final files =
      Directory('../fixtures/images')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  return [
    for (final f in files)
      () {
        final json = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        final base = f.path.substring(0, f.path.length - 5);
        return Fixture(
          base.split('/').last,
          '$base.jpg',
          Uint8List.fromList((json['cells'] as List).cast<int>()),
          [
            for (final c in json['corners'] as List)
              Point2(
                ((c as List)[0] as num).toDouble(),
                (c[1] as num).toDouble(),
              ),
          ],
        );
      }(),
  ];
}
