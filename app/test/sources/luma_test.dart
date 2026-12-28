import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_ar/sources/luma.dart';

void main() {
  // A 3x2 image with two bytes of row padding:
  //   1 2 3
  //   4 5 6
  final padded = Uint8List.fromList([1, 2, 3, 99, 99, 4, 5, 6, 99, 99]);

  group('uprightGrayFrame', () {
    test('strips row padding', () {
      final frame = uprightGrayFrame(
        luma: padded,
        width: 3,
        height: 2,
        rowStride: 5,
      );
      expect((frame.width, frame.height, frame.rowStride), (3, 2, 3));
      expect(frame.luma, [1, 2, 3, 4, 5, 6]);
    });

    test('accepts a last row without trailing padding', () {
      final frame = uprightGrayFrame(
        luma: Uint8List.sublistView(padded, 0, 8),
        width: 3,
        height: 2,
        rowStride: 5,
      );
      expect(frame.luma, [1, 2, 3, 4, 5, 6]);
    });

    test('copies, so the camera can reuse its buffer', () {
      final source = Uint8List.fromList([1, 2, 3, 4]);
      final frame = uprightGrayFrame(
        luma: source,
        width: 2,
        height: 2,
        rowStride: 2,
      );
      source[0] = 200;
      expect(frame.luma[0], 1);
    });

    test('rotates 90 degrees clockwise', () {
      final frame = uprightGrayFrame(
        luma: padded,
        width: 3,
        height: 2,
        rowStride: 5,
        rotationDegrees: 90,
      );
      expect((frame.width, frame.height), (2, 3));
      expect(frame.luma, [4, 1, 5, 2, 6, 3]);
    });

    test('rotates 180 degrees', () {
      final frame = uprightGrayFrame(
        luma: padded,
        width: 3,
        height: 2,
        rowStride: 5,
        rotationDegrees: 180,
      );
      expect((frame.width, frame.height), (3, 2));
      expect(frame.luma, [6, 5, 4, 3, 2, 1]);
    });

    test('rotates 270 degrees clockwise', () {
      final frame = uprightGrayFrame(
        luma: padded,
        width: 3,
        height: 2,
        rowStride: 5,
        rotationDegrees: 270,
      );
      expect((frame.width, frame.height), (2, 3));
      expect(frame.luma, [3, 6, 2, 5, 1, 4]);
    });

    test('rejects bad input', () {
      GrayFrameCall call({
        int width = 3,
        int height = 2,
        int rowStride = 5,
        int rotation = 0,
        Uint8List? luma,
      }) =>
          () => uprightGrayFrame(
            luma: luma ?? padded,
            width: width,
            height: height,
            rowStride: rowStride,
            rotationDegrees: rotation,
          );
      expect(call(width: 0), throwsArgumentError);
      expect(call(rowStride: 2), throwsArgumentError);
      expect(call(height: 3), throwsArgumentError);
      expect(call(rotation: 45), throwsArgumentError);
    });
  });

  group('grayFrameFromBgra', () {
    test('weights blue, green and red as BT.601 does', () {
      final pixels = Uint8List.fromList([
        255, 0, 0, 255, // blue
        0, 255, 0, 255, // green
        0, 0, 255, 255, // red
        255, 255, 255, 255, // white
        0, 0, 0, 255, // black
        100, 100, 100, 0, // gray
      ]);
      final frame = grayFrameFromBgra(
        pixels: pixels,
        width: 6,
        height: 1,
        rowStride: 24,
      );
      expect(frame.luma, [29, 150, 76, 255, 0, 100]);
    });

    test('reads RGBA when asked', () {
      final frame = grayFrameFromBgra(
        pixels: Uint8List.fromList([255, 0, 0, 255]),
        width: 1,
        height: 1,
        rowStride: 4,
        rgbaOrder: true,
      );
      expect(frame.luma, [76]);
    });

    test('handles padding and rotation together', () {
      // 2x1 image, white then black, with 4 bytes of padding.
      final pixels = Uint8List.fromList([
        255, 255, 255, 255, 0, 0, 0, 255, 9, 9, 9, 9, //
      ]);
      final frame = grayFrameFromBgra(
        pixels: pixels,
        width: 2,
        height: 1,
        rowStride: 12,
        rotationDegrees: 90,
      );
      expect((frame.width, frame.height), (1, 2));
      expect(frame.luma, [255, 0]);
    });
  });
}

typedef GrayFrameCall = Object Function();
