import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_vision/sudoku_vision.dart';

import 'decoded_frame.dart';
import 'preview_frame_source.dart';

/// Emits one still image over and over, so the pipeline sees it exactly as
/// it would see a camera held perfectly still.
class StillImageFrameSource implements PreviewFrameSource {
  /// Reads the image from [path] when started.
  StillImageFrameSource.file(
    String path, {
    String? label,
    this.interval = const Duration(milliseconds: 100),
    this.maxDimension = defaultMaxFrameDimension,
    this.deleteOnDispose = false,
  }) : _path = path,
       _bytes = null,
       label = label ?? _baseName(path);

  /// Decodes an encoded image (JPEG, PNG, ...) held in memory.
  StillImageFrameSource.bytes(
    Uint8List bytes, {
    required this.label,
    this.interval = const Duration(milliseconds: 100),
    this.maxDimension = defaultMaxFrameDimension,
  }) : _path = null,
       _bytes = bytes,
       deleteOnDispose = false;

  final String? _path;
  final Uint8List? _bytes;

  @override
  final String label;

  /// Time between repeats of the frame.
  final Duration interval;

  final int maxDimension;

  /// Delete the file when the source is disposed, for a temporary copy that
  /// nothing else refers to.
  final bool deleteOnDispose;

  final StreamController<GrayFrame> _frames =
      StreamController<GrayFrame>.broadcast();
  final ValueNotifier<SourceState> _state = ValueNotifier<SourceState>(
    const SourceState.idle(),
  );
  final ValueNotifier<Size?> _frameSize = ValueNotifier<Size?>(null);
  final PreviewImage _preview = PreviewImage();

  DecodedFrame? _decoded;
  Timer? _timer;
  bool _disposed = false;
  int _session = 0;

  @override
  Stream<GrayFrame> get frames => _frames.stream;

  @override
  ValueListenable<SourceState> get state => _state;

  @override
  ValueListenable<Size?> get frameSize => _frameSize;

  @override
  Future<void> start() async {
    if (_disposed || _state.value.phase == SourcePhase.running) return;
    final session = ++_session;
    _state.value = const SourceState.starting();
    try {
      final decoded = _decoded ??= await _decode();
      if (_disposed || session != _session) return;
      _frameSize.value = Size(
        decoded.width.toDouble(),
        decoded.height.toDouble(),
      );
      await _preview.show(decoded);
      if (_disposed || session != _session) return;
      _state.value = const SourceState.running();
      _emit();
      _timer = Timer.periodic(interval, (_) => _emit());
    } on Object catch (error) {
      if (_disposed || session != _session) return;
      _state.value = SourceState.failed(
        SourceError(SourceErrorKind.unreadableFile, '$error'),
      );
    }
  }

  Future<DecodedFrame> _decode() async {
    final bytes = _bytes ?? await File(_path!).readAsBytes();
    final mat = await cv.imdecodeAsync(bytes, cv.IMREAD_COLOR);
    try {
      if (mat.isEmpty) {
        throw const FormatException('Not a readable image');
      }
      return decodeMat(mat, maxDimension: maxDimension);
    } finally {
      mat.dispose();
    }
  }

  void _emit() {
    final decoded = _decoded;
    if (decoded != null && _frames.hasListener && !_frames.isClosed) {
      _frames.add(decoded.gray);
    }
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _session++;
    _timer?.cancel();
    _timer = null;
    _state.value = const SourceState.idle();
  }

  @override
  Widget buildPreview(BuildContext context) => _preview.build(context);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    await stop();
    _disposed = true;
    _preview.dispose();
    await _frames.close();
    _state.dispose();
    _frameSize.dispose();
    final path = _path;
    if (deleteOnDispose && path != null) deleteTemporaryCopy(path);
  }
}

String _baseName(String path) {
  final cut = path.lastIndexOf(RegExp(r'[/\\]'));
  return cut < 0 ? path : path.substring(cut + 1);
}
