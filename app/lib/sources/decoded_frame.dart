import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_vision/sudoku_vision.dart';

/// Longest side, in pixels, of frames produced from files. Larger images and
/// videos are scaled down to this: a 4K frame costs four times as much to
/// process as a 1080p one and adds nothing to reading a sudoku.
const int defaultMaxFrameDimension = 1920;

/// One decoded picture in the two forms the app needs: gray for the
/// pipeline and BGRA for the preview. Both have the same size.
class DecodedFrame {
  const DecodedFrame({required this.gray, required this.bgra});

  final GrayFrame gray;

  /// Tightly packed B, G, R, A bytes, `width * height * 4` long.
  final Uint8List bgra;

  int get width => gray.width;
  int get height => gray.height;
}

/// Converts an 8-bit OpenCV image with 1, 3 (BGR) or 4 (BGRA) channels.
/// Does not dispose [source].
DecodedFrame decodeMat(
  cv.Mat source, {
  int maxDimension = defaultMaxFrameDimension,
}) {
  if (source.isEmpty) {
    throw ArgumentError('Image is empty');
  }
  final channels = source.channels;
  if (source.type.depth != cv.MatType.CV_8U ||
      (channels != 1 && channels != 3 && channels != 4)) {
    throw ArgumentError('Unsupported image type ${source.type}');
  }

  final owned = <cv.Mat>[];
  try {
    var image = source;
    final longest = image.cols > image.rows ? image.cols : image.rows;
    if (longest > maxDimension) {
      final scale = maxDimension / longest;
      final w = (image.cols * scale).round().clamp(1, maxDimension);
      final h = (image.rows * scale).round().clamp(1, maxDimension);
      image = cv.resize(image, (w, h), interpolation: cv.INTER_AREA);
      owned.add(image);
    }

    final cv.Mat gray;
    final cv.Mat bgra;
    switch (channels) {
      case 1:
        gray = image;
        bgra = cv.cvtColor(image, cv.COLOR_GRAY2BGRA);
        owned.add(bgra);
      case 3:
        gray = cv.cvtColor(image, cv.COLOR_BGR2GRAY);
        bgra = cv.cvtColor(image, cv.COLOR_BGR2BGRA);
        owned
          ..add(gray)
          ..add(bgra);
      default:
        gray = cv.cvtColor(image, cv.COLOR_BGRA2GRAY);
        bgra = image;
        owned.add(gray);
    }

    final width = image.cols;
    final height = image.rows;
    return DecodedFrame(
      gray: GrayFrame(
        luma: _packedBytes(gray, width, height, 1),
        width: width,
        height: height,
        rowStride: width,
      ),
      bgra: _packedBytes(bgra, width, height, 4),
    );
  } finally {
    for (final mat in owned) {
      mat.dispose();
    }
  }
}

/// Copies the pixels out of [mat] without row padding.
Uint8List _packedBytes(cv.Mat mat, int width, int height, int channels) {
  final length = width * height * channels;
  if (mat.isContinuous) {
    return Uint8List.fromList(Uint8List.sublistView(mat.data, 0, length));
  }
  // A clone is always continuous.
  final packed = mat.clone();
  try {
    return Uint8List.fromList(Uint8List.sublistView(packed.data, 0, length));
  } finally {
    packed.dispose();
  }
}

/// Uploads tightly packed BGRA bytes as an image the UI can draw.
Future<ui.Image> imageFromBgra(Uint8List bgra, int width, int height) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bgra);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: width,
    height: height,
    pixelFormat: ui.PixelFormat.bgra8888,
  );
  final codec = await descriptor.instantiateCodec();
  try {
    final frame = await codec.getNextFrame();
    return frame.image;
  } finally {
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
  }
}

/// Holds the picture a file-backed source is currently showing.
class PreviewImage {
  final ValueNotifier<ui.Image?> _image = ValueNotifier<ui.Image?>(null);
  bool _disposed = false;
  int _generation = 0;
  bool _uploading = false;

  ValueListenable<ui.Image?> get listenable => _image;

  /// Shows [frame]. While an earlier upload is still running the new frame
  /// is skipped, so a slow GPU upload drops preview frames instead of
  /// queueing them.
  Future<void> show(DecodedFrame frame) async {
    if (_disposed || _uploading) return;
    _uploading = true;
    final generation = _generation;
    try {
      final image = await imageFromBgra(frame.bgra, frame.width, frame.height);
      if (_disposed || generation != _generation) {
        image.dispose();
        return;
      }
      _replace(image);
    } finally {
      _uploading = false;
    }
  }

  void clear() {
    _generation++;
    if (!_disposed) _replace(null);
  }

  void _replace(ui.Image? next) {
    final previous = _image.value;
    _image.value = next;
    // RawImage keeps its own clone, so the old handle can go now.
    previous?.dispose();
  }

  void dispose() {
    if (_disposed) return;
    _generation++;
    final previous = _image.value;
    _image.value = null;
    previous?.dispose();
    _disposed = true;
    _image.dispose();
  }

  Widget build(BuildContext context) {
    return ValueListenableBuilder<ui.Image?>(
      valueListenable: _image,
      builder: (context, image, _) {
        if (image == null) return const SizedBox.expand();
        return RawImage(
          image: image,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.medium,
        );
      },
    );
  }
}
