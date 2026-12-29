import 'dart:async';

import 'package:camera/camera.dart';
import 'package:camera_desktop/camera_desktop.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import 'luma.dart';
import 'preview_frame_source.dart';

/// Reads how far the display is turned from the device's natural
/// orientation, in degrees: 0, 90, 180 or 270.
typedef DisplayRotationReader = Future<int> Function();

/// Clockwise rotation, in degrees, that makes a camera frame upright.
///
/// [sensorOrientation] is the angle the sensor is mounted at and
/// [displayRotation] how far the display is turned from the device's natural
/// orientation. A back camera's image turns against the display; a front
/// camera's turns with it.
int cameraFrameRotation({
  required int sensorOrientation,
  required int displayRotation,
  required CameraLensDirection lensDirection,
}) {
  final rotation = lensDirection == CameraLensDirection.front
      ? sensorOrientation + displayRotation
      : sensorOrientation - displayRotation;
  return (rotation % 360 + 360) % 360;
}

/// The display rotation of a device whose natural orientation is portrait.
///
/// Only a fallback: a tablet that is naturally landscape reports
/// [DeviceOrientation.landscapeLeft] with its display not rotated at all.
int portraitDeviceDisplayRotation(DeviceOrientation orientation) {
  return switch (orientation) {
    DeviceOrientation.portraitUp => 0,
    DeviceOrientation.landscapeLeft => 90,
    DeviceOrientation.portraitDown => 180,
    DeviceOrientation.landscapeRight => 270,
  };
}

const _displayChannel = MethodChannel('sudoku_ar/display');

Future<int> _androidDisplayRotation() async {
  final quarterTurns = await _displayChannel.invokeMethod<int>('rotation');
  if (quarterTurns == null) throw StateError('No display rotation');
  return quarterTurns * 90;
}

/// Converts a camera frame to an upright [GrayFrame], or returns null when
/// the pixel format is not one the app asks for.
GrayFrame? grayFrameFromCameraImage(CameraImage image, int rotationDegrees) {
  if (image.planes.isEmpty) return null;
  final plane = image.planes.first;
  switch (image.format.group) {
    case ImageFormatGroup.yuv420:
    case ImageFormatGroup.nv21:
      // Both start with a full-resolution luma plane.
      return uprightGrayFrame(
        luma: plane.bytes,
        width: image.width,
        height: image.height,
        rowStride: plane.bytesPerRow,
        rotationDegrees: rotationDegrees,
      );
    case ImageFormatGroup.bgra8888:
      return grayFrameFromBgra(
        pixels: plane.bytes,
        width: image.width,
        height: image.height,
        rowStride: plane.bytesPerRow,
        rotationDegrees: rotationDegrees,
      );
    case ImageFormatGroup.jpeg:
    case ImageFormatGroup.unknown:
      return null;
  }
}

/// The live camera, through the `camera` plugin: CameraX on Android,
/// AVFoundation on iOS and (via `camera_desktop`) on macOS.
class CameraFrameSource implements PreviewFrameSource {
  /// [displayRotation] defaults to asking Android for it. iOS and desktop
  /// cameras deliver upright frames, so nothing is asked there.
  CameraFrameSource({
    this.resolution = ResolutionPreset.high,
    DisplayRotationReader? displayRotation,
  }) : _readDisplayRotation =
           displayRotation ??
           (defaultTargetPlatform == TargetPlatform.android
               ? _androidDisplayRotation
               : null);

  final DisplayRotationReader? _readDisplayRotation;
  int _displayRotation = 0;
  DeviceOrientation? _orientation;

  /// 720p by default: enough to read a sudoku and cheap to process.
  final ResolutionPreset resolution;

  final StreamController<GrayFrame> _frames =
      StreamController<GrayFrame>.broadcast();
  final ValueNotifier<SourceState> _state = ValueNotifier<SourceState>(
    const SourceState.idle(),
  );
  final ValueNotifier<Size?> _frameSize = ValueNotifier<Size?>(null);
  final ValueNotifier<CameraController?> _controller =
      ValueNotifier<CameraController?>(null);
  final ValueNotifier<int> _cameraCount = ValueNotifier<int>(0);

  List<CameraDescription> _cameras = const [];
  CameraDescription? _selected;
  bool _disposed = false;

  /// Serialises start, stop and camera switches: the plugin does not allow
  /// them to overlap.
  Future<void> _queue = Future<void>.value();

  @override
  String get label => 'Camera';

  @override
  Stream<GrayFrame> get frames => _frames.stream;

  @override
  ValueListenable<SourceState> get state => _state;

  @override
  ValueListenable<Size?> get frameSize => _frameSize;

  /// Number of cameras found by the last [start].
  ValueListenable<int> get cameraCount => _cameraCount;

  /// The camera in use, or null when none is open.
  CameraDescription? get camera => _selected;

  @override
  Future<void> start() => _enqueue(_start);

  @override
  Future<void> stop() => _enqueue(() async {
    await _close();
    if (!_disposed) _state.value = const SourceState.idle();
  });

  /// Switches to the next camera, if the device has more than one.
  Future<void> switchCamera() => _enqueue(() async {
    if (_cameras.length < 2) return;
    final current = _selected == null ? -1 : _cameras.indexOf(_selected!);
    _selected = _cameras[(current + 1) % _cameras.length];
    await _close();
    await _start();
  });

  Future<void> _enqueue(Future<void> Function() action) {
    final next = _queue.then((_) async {
      if (_disposed) return;
      await action();
    });
    _queue = next.catchError((Object _) {});
    return next;
  }

  Future<void> _start() async {
    if (_controller.value != null) return;
    _state.value = const SourceState.starting();
    CameraController? controller;
    try {
      _cameras = await availableCameras();
      _cameraCount.value = _cameras.length;
      if (_cameras.isEmpty) {
        _selected = null;
        _state.value = const SourceState.failed(
          SourceError(SourceErrorKind.noCamera),
        );
        return;
      }
      final camera = _pick(_cameras, _selected);
      _selected = camera;

      final platform = CameraPlatform.instance;
      if (platform is CameraDesktopPlugin) {
        // Desktop frames are mirrored like a selfie by default, which would
        // flip every digit. Full range gives luma 0..255 like a gray image.
        platform.setCameraSettings(
          camera,
          const CameraDesktopSettings(
            mirror: false,
            yuv420Range: CameraDesktopYuvRange.full,
          ),
        );
      }

      controller = CameraController(
        camera,
        resolution,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      final active = controller;
      await _updateDisplayRotation(active);
      active.addListener(() {
        if (active.value.deviceOrientation != _orientation) {
          unawaited(_updateDisplayRotation(active));
        }
      });
      await controller.startImageStream((image) => _onImage(active, image));
      _controller.value = controller;
      _state.value = const SourceState.running();
    } on CameraException catch (error) {
      await _discard(controller);
      _state.value = SourceState.failed(_describe(error));
    } on Object catch (error) {
      await _discard(controller);
      _state.value = SourceState.failed(
        SourceError(SourceErrorKind.other, '$error'),
      );
    }
  }

  Future<void> _updateDisplayRotation(CameraController controller) async {
    final read = _readDisplayRotation;
    if (read == null) return;
    final orientation = controller.value.deviceOrientation;
    _orientation = orientation;
    int rotation;
    try {
      rotation = await read();
    } on Object {
      rotation = portraitDeviceDisplayRotation(orientation);
    }
    // A newer orientation may have arrived while this one was being read.
    if (_orientation == orientation) _displayRotation = rotation;
  }

  void _onImage(CameraController controller, CameraImage image) {
    if (_disposed || !identical(controller, _controller.value)) return;
    final lens = controller.description.lensDirection;
    // iOS reports how the sensor is mounted but turns the frames itself.
    final rotation = defaultTargetPlatform == TargetPlatform.iOS
        ? 0
        : cameraFrameRotation(
            sensorOrientation: controller.description.sensorOrientation,
            displayRotation: _displayRotation,
            lensDirection: lens,
          );
    final GrayFrame? frame;
    try {
      frame = grayFrameFromCameraImage(image, rotation);
      if (frame != null && framesAreMirrored(defaultTargetPlatform, lens)) {
        mirrorTightFrame(frame);
      }
    } on ArgumentError {
      return; // A malformed frame is dropped; the next one will do.
    }
    if (frame == null) return;
    final size = _frameSize.value;
    if (size == null ||
        size.width != frame.width ||
        size.height != frame.height) {
      _frameSize.value = Size(frame.width.toDouble(), frame.height.toDouble());
    }
    if (_frames.hasListener) _frames.add(frame);
  }

  Future<void> _close() async {
    final controller = _controller.value;
    if (controller == null) return;
    _controller.value = null;
    await _discard(controller);
  }

  Future<void> _discard(CameraController? controller) async {
    if (controller == null) return;
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } on Object {
      // Disposing below releases the camera regardless.
    }
    try {
      await controller.dispose();
    } on Object {
      // Nothing more can be done with a camera that fails to close.
    }
  }

  @override
  Widget buildPreview(BuildContext context) {
    return ValueListenableBuilder<CameraController?>(
      valueListenable: _controller,
      builder: (context, controller, _) {
        if (controller == null || !controller.value.isInitialized) {
          return const SizedBox.expand();
        }
        final preview = CameraPreview(controller);
        // Emitted frames are not mirrored, so the preview must not be either, or
        // the overlay would land on the wrong cells.
        return previewIsMirrored(
              defaultTargetPlatform,
              controller.description.lensDirection,
            )
            ? Transform.flip(flipX: true, child: preview)
            : preview;
      },
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    await _enqueue(_close);
    _disposed = true;
    await _frames.close();
    _state.dispose();
    _frameSize.dispose();
    _controller.dispose();
    _cameraCount.dispose();
  }
}

/// Whether the camera plugin shows this camera's preview like a mirror.
/// Android and iOS do so for a front camera.
@visibleForTesting
bool previewIsMirrored(
  TargetPlatform platform,
  CameraLensDirection lensDirection,
) =>
    (platform == TargetPlatform.android || platform == TargetPlatform.iOS) &&
    lensDirection == CameraLensDirection.front;

/// Whether the frames the plugin streams are mirrored too, which would flip
/// every digit. Only iOS does so, for a front camera.
@visibleForTesting
bool framesAreMirrored(
  TargetPlatform platform,
  CameraLensDirection lensDirection,
) =>
    platform == TargetPlatform.iOS &&
    lensDirection == CameraLensDirection.front;

/// Keeps [preferred] when it is still attached, else takes the back camera,
/// else the first one.
CameraDescription _pick(
  List<CameraDescription> cameras,
  CameraDescription? preferred,
) {
  if (preferred != null) {
    for (final camera in cameras) {
      if (camera.name == preferred.name) return camera;
    }
  }
  for (final camera in cameras) {
    if (camera.lensDirection == CameraLensDirection.back) return camera;
  }
  return cameras.first;
}

const _deniedCodes = {
  'CameraAccessDenied',
  'CameraAccessDeniedWithoutPrompt',
  'CameraAccessRestricted',
  'permission_denied',
};

const _noCameraCodes = {'no_camera', 'camera_not_found'};

SourceError _describe(CameraException error) {
  final detail = error.description == null
      ? error.code
      : '${error.code}: ${error.description}';
  if (_deniedCodes.contains(error.code)) {
    return SourceError(SourceErrorKind.permissionDenied, detail);
  }
  if (_noCameraCodes.contains(error.code)) {
    return SourceError(SourceErrorKind.noCamera, detail);
  }
  return SourceError(SourceErrorKind.other, detail);
}
