import 'dart:typed_data';

/// Side length in pixels of the rectified grid image.
const int warpedSize = 450;

/// An 8-bit grayscale frame. Plain data so it can cross isolates.
class GrayFrame {
  const GrayFrame({
    required this.luma,
    required this.width,
    required this.height,
    required this.rowStride,
  });

  /// Upright image, [rowStride] bytes per row, [height] rows.
  final Uint8List luma;
  final int width;
  final int height;
  final int rowStride;
}

class Point2 {
  const Point2(this.x, this.y);
  final double x;
  final double y;
}

class GridDetection {
  const GridDetection({required this.corners, required this.warped});

  /// Outer grid corners in frame pixels: top-left, top-right, bottom-right,
  /// bottom-left.
  final List<Point2> corners;

  /// Rectified grid, [warpedSize] x [warpedSize], 8-bit gray, no padding.
  final Uint8List warped;
}

class CellReading {
  const CellReading(this.digit, this.confidence);

  /// 0 for an empty cell, otherwise 1..9.
  final int digit;

  /// 0..1.
  final double confidence;
}
