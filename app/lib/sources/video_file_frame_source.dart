import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_vision/sudoku_vision.dart';

import 'decoded_frame.dart';
import 'preview_frame_source.dart';

/// The OpenCV rotate code that turns a frame upright when a video's metadata
/// says it is to be shown rotated clockwise by [degrees], or null for none.
int? videoRotateCode(double degrees) {
  if (!degrees.isFinite) return null;
  return switch ((degrees.round() % 360 + 360) % 360) {
    90 => cv.ROTATE_90_CLOCKWISE,
    180 => cv.ROTATE_180,
    270 => cv.ROTATE_90_COUNTERCLOCKWISE,
    _ => null,
  };
}

/// Reads the clockwise rotation, in degrees, stored in a video's metadata.
typedef VideoRotationReader = Future<int?> Function(String path);

const _mediaChannel = MethodChannel('sudoku_ar/media');

Future<int?> _androidVideoRotation(String path) {
  return _mediaChannel.invokeMethod<int>('videoRotation', path);
}

/// Plays a video file as if it were a camera.
///
/// Decoding goes through OpenCV `videoio`, which uses the system decoders:
/// AVFoundation on macOS and the NDK media codecs on Android.
class VideoFileFrameSource implements PreviewFrameSource {
  VideoFileFrameSource(
    this.path, {
    String? label,
    this.loop = true,
    this.realTime = true,
    this.maxDimension = defaultMaxFrameDimension,
    this.deleteOnDispose = false,
    VideoRotationReader? metadataRotation,
  }) : label = label ?? _baseName(path),
       _readRotation =
           metadataRotation ??
           (defaultTargetPlatform == TargetPlatform.android
               ? _androidVideoRotation
               : null);

  final String path;

  @override
  final String label;

  /// Start again from the first frame when the video ends. When false the
  /// source goes idle after the last frame.
  final bool loop;

  /// Emit frames at the video's own frame rate. When false every frame is
  /// emitted as soon as it is decoded, which is what batch tests want.
  final bool realTime;

  final int maxDimension;

  /// Delete the file when the source is disposed, for a temporary copy that
  /// nothing else refers to.
  final bool deleteOnDispose;

  /// Set on Android, where the OpenCV decoder is built for an API level that
  /// cannot read the rotation tag, so the platform is asked instead.
  final VideoRotationReader? _readRotation;

  final StreamController<GrayFrame> _frames =
      StreamController<GrayFrame>.broadcast();
  final ValueNotifier<SourceState> _state = ValueNotifier<SourceState>(
    const SourceState.idle(),
  );
  final ValueNotifier<Size?> _frameSize = ValueNotifier<Size?>(null);
  final PreviewImage _preview = PreviewImage();

  bool _disposed = false;
  int _session = 0;
  Future<void>? _playback;
  double _fps = 0;

  /// OpenCV rotate code to apply to each decoded frame, when the decoder
  /// leaves the rotation stored in the file's metadata to the caller.
  int? _rotateCode;

  @override
  Stream<GrayFrame> get frames => _frames.stream;

  @override
  ValueListenable<SourceState> get state => _state;

  @override
  ValueListenable<Size?> get frameSize => _frameSize;

  /// Frame rate reported by the file, or 0 before it has been opened.
  double get nominalFps => _fps;

  @override
  Future<void> start() async {
    if (_disposed) return;
    final phase = _state.value.phase;
    if (phase == SourcePhase.running || phase == SourcePhase.starting) return;
    final session = ++_session;
    _state.value = const SourceState.starting();

    cv.VideoCapture? capture;
    try {
      capture = await _open();
      final first = await _read(capture);
      if (first == null) {
        throw const FormatException('The video has no readable frames');
      }
      if (_disposed || session != _session) {
        capture.dispose();
        return;
      }
      final fps = capture.get(cv.CAP_PROP_FPS);
      _fps = fps.isFinite && fps >= 1 && fps <= 240 ? fps : 30;
      _state.value = const SourceState.running();
      _playback = _play(session, capture, first);
    } on Object catch (error) {
      capture?.dispose();
      if (_disposed || session != _session) return;
      _state.value = SourceState.failed(
        SourceError(SourceErrorKind.unreadableFile, '$error'),
      );
    }
  }

  Future<cv.VideoCapture> _open() async {
    if (!File(path).existsSync()) {
      throw FileSystemException('No such file', path);
    }
    final capture = await cv.VideoCaptureAsync.fromFileAsync(path);
    if (!capture.isOpened) {
      capture.dispose();
      throw const FormatException('Not a readable video');
    }
    // Phones record portrait video as landscape pixels plus a rotation tag.
    final reader = _readRotation;
    if (reader != null) {
      try {
        final degrees = await reader(path);
        if (degrees != null) {
          capture.set(cv.CAP_PROP_ORIENTATION_AUTO, 0);
          _rotateCode = videoRotateCode(degrees.toDouble());
          return capture;
        }
      } on Object {
        // Fall back to what the decoder knows.
      }
    }
    // Some decoders apply the tag when asked; AVFoundation only reports it.
    capture.set(cv.CAP_PROP_ORIENTATION_AUTO, 1);
    _rotateCode = capture.get(cv.CAP_PROP_ORIENTATION_AUTO) == 1
        ? null
        : videoRotateCode(capture.get(cv.CAP_PROP_ORIENTATION_META));
    return capture;
  }

  /// Decodes the next frame, or returns null at the end of the video.
  Future<DecodedFrame?> _read(cv.VideoCapture capture) async {
    final (ok, mat) = await capture.readAsync();
    try {
      if (!ok || mat.isEmpty) return null;
      final code = _rotateCode;
      if (code == null) return decodeMat(mat, maxDimension: maxDimension);
      final upright = cv.rotate(mat, code);
      try {
        return decodeMat(upright, maxDimension: maxDimension);
      } finally {
        upright.dispose();
      }
    } finally {
      mat.dispose();
    }
  }

  Future<void> _play(
    int session,
    cv.VideoCapture initial,
    DecodedFrame first,
  ) async {
    var capture = initial;
    final frameMicros = (Duration.microsecondsPerSecond / _fps).round();
    final clock = Stopwatch()..start();
    var index = 0;
    DecodedFrame? frame = first;
    bool live() => !_disposed && session == _session;

    try {
      while (live()) {
        if (frame == null) {
          if (!loop) break;
          capture.dispose();
          capture = await _open();
          frame = await _read(capture);
          if (frame == null) break;
          clock.reset();
          index = 0;
          if (!live()) break;
        }

        _frameSize.value = Size(
          frame.width.toDouble(),
          frame.height.toDouble(),
        );
        if (_frames.hasListener) _frames.add(frame.gray);
        unawaited(_preview.show(frame));
        index++;

        if (realTime) {
          final wait = index * frameMicros - clock.elapsedMicroseconds;
          if (wait > 0) {
            await Future<void>.delayed(Duration(microseconds: wait));
          } else {
            if (wait < -10 * frameMicros) {
              // Decoding cannot keep up: play slower rather than rush to
              // catch up later.
              clock.reset();
              index = 0;
            }
            await Future<void>.delayed(Duration.zero);
          }
        } else {
          // Let listeners and the UI run between frames.
          await Future<void>.delayed(Duration.zero);
        }
        if (!live()) break;
        frame = await _read(capture);
      }
      if (live()) _state.value = const SourceState.idle();
    } on Object catch (error) {
      if (live()) {
        _state.value = SourceState.failed(
          SourceError(SourceErrorKind.unreadableFile, '$error'),
        );
      }
    } finally {
      capture.dispose();
    }
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _session++;
    final playback = _playback;
    _playback = null;
    _state.value = const SourceState.idle();
    await playback;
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
    if (deleteOnDispose) deleteTemporaryCopy(path);
  }
}

String _baseName(String path) {
  final cut = path.lastIndexOf(RegExp(r'[/\\]'));
  return cut < 0 ? path : path.substring(cut + 1);
}
