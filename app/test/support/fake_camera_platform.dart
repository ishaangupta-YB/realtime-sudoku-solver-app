import 'dart:async';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// A camera plugin that needs no device: tests push frames through it.
class FakeCameraPlatform extends CameraPlatform
    with MockPlatformInterfaceMixin {
  FakeCameraPlatform({this.cameras = const [backCamera]});

  static const backCamera = CameraDescription(
    name: 'back',
    lensDirection: CameraLensDirection.back,
    sensorOrientation: 90,
  );
  static const frontCamera = CameraDescription(
    name: 'front',
    lensDirection: CameraLensDirection.front,
    sensorOrientation: 270,
  );
  static const webcam = CameraDescription(
    name: 'webcam',
    lensDirection: CameraLensDirection.external,
    sensorOrientation: 0,
  );

  List<CameraDescription> cameras;

  /// Thrown by `initializeCamera` when set.
  PlatformException? initializeError;

  final created = <CameraDescription>[];
  final disposed = <int>[];
  ImageFormatGroup? requestedFormat;

  final _orientation =
      StreamController<DeviceOrientationChangedEvent>.broadcast();
  final _initialized = StreamController<CameraInitializedEvent>.broadcast();
  StreamController<CameraImageData>? _images;

  bool get isStreaming => _images?.hasListener ?? false;

  void rotateDevice(DeviceOrientation orientation) =>
      _orientation.add(DeviceOrientationChangedEvent(orientation));

  /// Delivers a single-plane luma frame, as YUV420 starts with.
  void emitLuma(List<int> luma, {required int width, required int height}) {
    _images!.add(
      CameraImageData(
        format: const CameraImageFormat(ImageFormatGroup.yuv420, raw: 35),
        width: width,
        height: height,
        planes: [
          CameraImagePlane(
            bytes: Uint8List.fromList(luma),
            bytesPerRow: luma.length ~/ height,
          ),
        ],
      ),
    );
  }

  void emit(CameraImageData image) => _images!.add(image);

  @override
  Future<List<CameraDescription>> availableCameras() async => cameras;

  @override
  Future<int> createCameraWithSettings(
    CameraDescription cameraDescription,
    MediaSettings? mediaSettings,
  ) async {
    created.add(cameraDescription);
    return created.length;
  }

  @override
  Future<void> initializeCamera(
    int cameraId, {
    ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown,
  }) async {
    final error = initializeError;
    if (error != null) throw error;
    requestedFormat = imageFormatGroup;
    _initialized.add(
      CameraInitializedEvent(
        cameraId,
        1280,
        720,
        ExposureMode.auto,
        false,
        FocusMode.auto,
        false,
      ),
    );
  }

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      _initialized.stream.where((event) => event.cameraId == cameraId);

  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) =>
      StreamController<CameraErrorEvent>().stream; // Never fires.

  @override
  Stream<CameraClosingEvent> onCameraClosing(int cameraId) =>
      const Stream.empty();

  @override
  Stream<CameraResolutionChangedEvent> onCameraResolutionChanged(
    int cameraId,
  ) => const Stream.empty();

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      _orientation.stream;

  @override
  bool supportsImageStreaming() => true;

  @override
  Stream<CameraImageData> onStreamedFrameAvailable(
    int cameraId, {
    CameraImageStreamOptions? options,
  }) {
    final images = StreamController<CameraImageData>(sync: true);
    _images = images;
    return images.stream;
  }

  @override
  Widget buildPreview(int cameraId) =>
      SizedBox.expand(key: ValueKey('camera-texture-$cameraId'));

  @override
  Future<void> dispose(int cameraId) async => disposed.add(cameraId);
}
