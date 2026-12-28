import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_vision/sudoku_vision.dart';

void main() {
  test('opencv core, imgproc and dnn are linked', () {
    final m = cv.Mat.zeros(warpedSize, warpedSize, cv.MatType.CV_8UC1);
    final blob = cv.blobFromImage(m, scalefactor: 1 / 255.0, size: (28, 28));
    expect(blob.size, [1, 1, 28, 28]);
  });
}
