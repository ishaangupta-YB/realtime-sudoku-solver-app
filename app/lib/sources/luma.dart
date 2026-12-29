import 'dart:typed_data';

import 'package:sudoku_vision/sudoku_vision.dart';

/// Copies a luma plane into a tightly packed, upright [GrayFrame].
///
/// [luma] holds [height] rows of [rowStride] bytes, of which the first
/// [width] are pixels. [rotationDegrees] is the clockwise rotation that makes
/// the image upright: 0, 90, 180 or 270. The result always owns its bytes, so
/// the caller may reuse [luma] afterwards.
GrayFrame uprightGrayFrame({
  required Uint8List luma,
  required int width,
  required int height,
  required int rowStride,
  int rotationDegrees = 0,
}) {
  if (width <= 0 || height <= 0) {
    throw ArgumentError('Frame size must be positive: ${width}x$height');
  }
  if (rowStride < width) {
    throw ArgumentError('rowStride $rowStride is smaller than width $width');
  }
  // The last row may stop at the last pixel instead of being padded.
  final needed = rowStride * (height - 1) + width;
  if (luma.length < needed) {
    throw ArgumentError('Luma plane has ${luma.length} bytes, needs $needed');
  }

  final rotation = rotationDegrees % 360;
  switch (rotation) {
    case 0:
      final out = Uint8List(width * height);
      if (rowStride == width) {
        out.setRange(0, out.length, luma);
      } else {
        for (var y = 0; y < height; y++) {
          final src = y * rowStride;
          out.setRange(y * width, (y + 1) * width, luma, src);
        }
      }
      return GrayFrame(
        luma: out,
        width: width,
        height: height,
        rowStride: width,
      );
    case 180:
      final out = Uint8List(width * height);
      var dst = out.length - 1;
      for (var y = 0; y < height; y++) {
        final src = y * rowStride;
        for (var x = 0; x < width; x++) {
          out[dst--] = luma[src + x];
        }
      }
      return GrayFrame(
        luma: out,
        width: width,
        height: height,
        rowStride: width,
      );
    case 90:
      // Source (x, y) lands at (height - 1 - y, x).
      final outW = height;
      final out = Uint8List(width * height);
      for (var y = 0; y < height; y++) {
        final src = y * rowStride;
        final dstX = height - 1 - y;
        for (var x = 0; x < width; x++) {
          out[x * outW + dstX] = luma[src + x];
        }
      }
      return GrayFrame(luma: out, width: outW, height: width, rowStride: outW);
    case 270:
      // Source (x, y) lands at (y, width - 1 - x).
      final outW = height;
      final out = Uint8List(width * height);
      for (var y = 0; y < height; y++) {
        final src = y * rowStride;
        for (var x = 0; x < width; x++) {
          out[(width - 1 - x) * outW + y] = luma[src + x];
        }
      }
      return GrayFrame(luma: out, width: outW, height: width, rowStride: outW);
    default:
      throw ArgumentError(
        'rotationDegrees must be a multiple of 90, got $rotationDegrees',
      );
  }
}

/// Converts packed 4-byte pixels (BGRA or RGBA) to an upright [GrayFrame]
/// with the BT.601 weights OpenCV uses.
GrayFrame grayFrameFromBgra({
  required Uint8List pixels,
  required int width,
  required int height,
  required int rowStride,
  bool rgbaOrder = false,
  int rotationDegrees = 0,
}) {
  if (width <= 0 || height <= 0) {
    throw ArgumentError('Frame size must be positive: ${width}x$height');
  }
  if (rowStride < width * 4) {
    throw ArgumentError('rowStride $rowStride is smaller than ${width * 4}');
  }
  final needed = rowStride * (height - 1) + width * 4;
  if (pixels.length < needed) {
    throw ArgumentError('Plane has ${pixels.length} bytes, needs $needed');
  }
  final gray = Uint8List(width * height);
  final first = rgbaOrder ? 2 : 0; // Offset of blue.
  final third = rgbaOrder ? 0 : 2; // Offset of red.
  var dst = 0;
  for (var y = 0; y < height; y++) {
    var src = y * rowStride;
    for (var x = 0; x < width; x++) {
      final b = pixels[src + first];
      final g = pixels[src + 1];
      final r = pixels[src + third];
      // 0.299 R + 0.587 G + 0.114 B in 15-bit fixed point, rounded.
      gray[dst++] = (r * 9798 + g * 19235 + b * 3735 + 16384) >> 15;
      src += 4;
    }
  }
  if (rotationDegrees % 360 == 0) {
    return GrayFrame(
      luma: gray,
      width: width,
      height: height,
      rowStride: width,
    );
  }
  return uprightGrayFrame(
    luma: gray,
    width: width,
    height: height,
    rowStride: width,
    rotationDegrees: rotationDegrees,
  );
}

/// Flips [frame] left to right in place. The rows must be tightly packed, as
/// [uprightGrayFrame] and [grayFrameFromBgra] make them.
void mirrorTightFrame(GrayFrame frame) {
  final luma = frame.luma;
  for (var y = 0; y < frame.height; y++) {
    var left = y * frame.rowStride;
    var right = left + frame.width - 1;
    while (left < right) {
      final pixel = luma[left];
      luma[left++] = luma[right];
      luma[right--] = pixel;
    }
  }
}
