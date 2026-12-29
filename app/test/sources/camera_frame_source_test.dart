import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_ar/sources/camera_frame_source.dart';
import 'package:sudoku_ar/sources/preview_frame_source.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../support/fake_camera_platform.dart';

void main() {
  test('only a phone front camera preview is un-mirrored', () {
    expect(
      previewIsMirrored(TargetPlatform.iOS, CameraLensDirection.front),
      isTrue,
    );
    expect(
      previewIsMirrored(TargetPlatform.iOS, CameraLensDirection.back),
      isFalse,
    );
    expect(
      previewIsMirrored(TargetPlatform.android, CameraLensDirection.front),
      isTrue,
    );
    expect(
      previewIsMirrored(TargetPlatform.android, CameraLensDirection.back),
      isFalse,
    );
    expect(
      previewIsMirrored(TargetPlatform.macOS, CameraLensDirection.front),
      isFalse,
    );
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  group('cameraFrameRotation', () {
    int rotation(
      int sensor,
      int display, [
      CameraLensDirection lens = CameraLensDirection.back,
    ]) => cameraFrameRotation(
      sensorOrientation: sensor,
      displayRotation: display,
      lensDirection: lens,
    );

    test('a webcam needs no rotation', () {
      expect(rotation(0, 0, CameraLensDirection.external), 0);
    });

    test('a phone back camera turns against the display', () {
      expect(rotation(90, 0), 90);
      expect(rotation(90, 90), 0);
      expect(rotation(90, 180), 270);
      expect(rotation(90, 270), 180);
    });

    test('a phone front camera turns with the display', () {
      const front = CameraLensDirection.front;
      expect(rotation(270, 0, front), 270);
      expect(rotation(270, 90, front), 0);
      expect(rotation(270, 180, front), 90);
      expect(rotation(270, 270, front), 180);
    });

    test('a landscape tablet at rest needs no rotation', () {
      expect(rotation(0, 0), 0);
      expect(rotation(0, 90), 270);
    });
  });

  test('portraitDeviceDisplayRotation follows the device orientation', () {
    expect(portraitDeviceDisplayRotation(DeviceOrientation.portraitUp), 0);
    expect(portraitDeviceDisplayRotation(DeviceOrientation.landscapeLeft), 90);
    expect(portraitDeviceDisplayRotation(DeviceOrientation.portraitDown), 180);
    expect(
      portraitDeviceDisplayRotation(DeviceOrientation.landscapeRight),
      270,
    );
  });

  group('grayFrameFromCameraImage', () {
    CameraImage image(ImageFormatGroup group, List<int> bytes, int stride) =>
        CameraImage.fromPlatformInterface(
          CameraImageData(
            format: CameraImageFormat(group, raw: 0),
            width: 2,
            height: 1,
            planes: [
              CameraImagePlane(
                bytes: Uint8List.fromList(bytes),
                bytesPerRow: stride,
              ),
            ],
          ),
        );

    test('takes the luma plane of YUV420 and NV21', () {
      for (final group in [ImageFormatGroup.yuv420, ImageFormatGroup.nv21]) {
        final frame = grayFrameFromCameraImage(image(group, [7, 9, 0], 3), 0)!;
        expect((frame.width, frame.height, frame.rowStride), (2, 1, 2));
        expect(frame.luma, [7, 9]);
      }
    });

    test('converts BGRA', () {
      final frame = grayFrameFromCameraImage(
        image(ImageFormatGroup.bgra8888, [
          255, 255, 255, 255, 0, 0, 0, 255, //
        ], 8),
        0,
      )!;
      expect(frame.luma, [255, 0]);
    });

    test('applies the rotation', () {
      final frame = grayFrameFromCameraImage(
        image(ImageFormatGroup.yuv420, [7, 9], 2),
        90,
      )!;
      expect((frame.width, frame.height), (1, 2));
      expect(frame.luma, [7, 9]);
    });

    test('ignores formats it cannot read', () {
      expect(
        grayFrameFromCameraImage(image(ImageFormatGroup.jpeg, [1, 2], 2), 0),
        isNull,
      );
    });
  });

  group('CameraFrameSource', () {
    late FakeCameraPlatform platform;
    late CameraFrameSource source;

    setUp(() {
      platform = FakeCameraPlatform();
      CameraPlatform.instance = platform;
      source = CameraFrameSource();
      addTearDown(source.dispose);
    });

    test('opens the back camera and asks for YUV420', () async {
      platform.cameras = const [
        FakeCameraPlatform.frontCamera,
        FakeCameraPlatform.backCamera,
      ];
      await source.start();
      expect(source.state.value.phase, SourcePhase.running);
      expect(source.camera, FakeCameraPlatform.backCamera);
      expect(source.cameraCount.value, 2);
      expect(platform.requestedFormat, ImageFormatGroup.yuv420);
      expect(platform.isStreaming, isTrue);
    });

    test('emits upright frames, rotated for the sensor', () async {
      await source.start();
      final frames = <GrayFrame>[];
      final subscription = source.frames.listen(frames.add);
      addTearDown(subscription.cancel);

      // 3x2 with one byte of row padding; the sensor is mounted at 90.
      platform.emitLuma([1, 2, 3, 0, 4, 5, 6, 0], width: 3, height: 2);
      await pumpEventQueue();
      expect(frames, hasLength(1));
      expect((frames[0].width, frames[0].height), (2, 3));
      expect(frames[0].rowStride, 2);
      expect(frames[0].luma, [4, 1, 5, 2, 6, 3]);
      expect(source.frameSize.value, const Size(2, 3));

      platform.rotateDevice(DeviceOrientation.landscapeLeft);
      await pumpEventQueue();
      platform.emitLuma([1, 2, 3, 0, 4, 5, 6, 0], width: 3, height: 2);
      await pumpEventQueue();
      expect(frames[1].luma, [1, 2, 3, 4, 5, 6]);
      expect(source.frameSize.value, const Size(3, 2));
    });

    test('uses the display rotation Android reports', () async {
      // A tablet that is naturally landscape: the plugin reports
      // landscapeLeft while the display is not rotated, and the sensor is
      // mounted at 0.
      var displayRotation = 0;
      platform.cameras = const [FakeCameraPlatform.webcam];
      final tablet = CameraFrameSource(
        displayRotation: () async => displayRotation,
      );
      addTearDown(tablet.dispose);
      await tablet.start();
      final frames = <GrayFrame>[];
      final subscription = tablet.frames.listen(frames.add);
      addTearDown(subscription.cancel);

      platform.rotateDevice(DeviceOrientation.landscapeLeft);
      await pumpEventQueue();
      platform.emitLuma([1, 2, 3, 4, 5, 6], width: 3, height: 2);
      await pumpEventQueue();
      expect(frames[0].luma, [1, 2, 3, 4, 5, 6]);
      expect(tablet.frameSize.value, const Size(3, 2));

      displayRotation = 90;
      platform.rotateDevice(DeviceOrientation.portraitUp);
      await pumpEventQueue();
      platform.emitLuma([1, 2, 3, 4, 5, 6], width: 3, height: 2);
      await pumpEventQueue();
      expect(frames[1].luma, [3, 6, 2, 5, 1, 4]);
      expect(tablet.frameSize.value, const Size(2, 3));
    });

    for (final (camera, luma) in const [
      (FakeCameraPlatform.backCamera, [1, 2, 3, 4, 5, 6]),
      (FakeCameraPlatform.frontCamera, [3, 2, 1, 6, 5, 4]),
    ]) {
      test('emits iOS ${camera.name} camera frames upright and '
          'un-mirrored', () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        platform.cameras = [camera];
        final phone = CameraFrameSource();
        addTearDown(phone.dispose);
        await phone.start();
        final frames = <GrayFrame>[];
        final subscription = phone.frames.listen(frames.add);
        addTearDown(subscription.cancel);

        platform.emitLuma([1, 2, 3, 0, 4, 5, 6, 0], width: 3, height: 2);
        await pumpEventQueue();
        expect(frames.single.luma, luma);
        expect(phone.frameSize.value, const Size(3, 2));
        debugDefaultTargetPlatformOverride = null;
      });
    }

    test('does not rotate desktop camera frames', () async {
      // camera_desktop always reports landscapeLeft.
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      platform.cameras = const [FakeCameraPlatform.webcam];
      final desktop = CameraFrameSource();
      addTearDown(desktop.dispose);
      await desktop.start();
      final frames = <GrayFrame>[];
      final subscription = desktop.frames.listen(frames.add);
      addTearDown(subscription.cancel);

      platform.rotateDevice(DeviceOrientation.landscapeLeft);
      await pumpEventQueue();
      platform.emitLuma([1, 2, 3, 4, 5, 6], width: 3, height: 2);
      await pumpEventQueue();
      expect(frames[0].luma, [1, 2, 3, 4, 5, 6]);
      expect(desktop.frameSize.value, const Size(3, 2));
      debugDefaultTargetPlatformOverride = null;
    });

    test('drops frames nobody listens for and malformed ones', () async {
      await source.start();
      platform.emitLuma([1, 2, 3, 4], width: 2, height: 2);
      await pumpEventQueue();

      final frames = <GrayFrame>[];
      final subscription = source.frames.listen(frames.add);
      addTearDown(subscription.cancel);
      await pumpEventQueue();
      expect(frames, isEmpty);

      platform.emitLuma([1, 2], width: 2, height: 2); // Too short.
      platform.emitLuma([5, 6, 7, 8], width: 2, height: 2);
      await pumpEventQueue();
      expect(frames, hasLength(1));
      expect(frames[0].luma, [7, 5, 8, 6]);
    });

    test('stop releases the camera and start opens it again', () async {
      await source.start();
      await source.stop();
      expect(source.state.value.phase, SourcePhase.idle);
      expect(platform.disposed, [1]);
      expect(platform.isStreaming, isFalse);

      await source.start();
      expect(source.state.value.phase, SourcePhase.running);
      expect(platform.created, hasLength(2));
    });

    test('start twice opens one camera', () async {
      await Future.wait([source.start(), source.start()]);
      expect(platform.created, hasLength(1));
    });

    test('switchCamera cycles through the cameras', () async {
      platform.cameras = const [
        FakeCameraPlatform.backCamera,
        FakeCameraPlatform.frontCamera,
      ];
      await source.start();
      await source.switchCamera();
      expect(source.camera, FakeCameraPlatform.frontCamera);
      expect(source.state.value.phase, SourcePhase.running);
      expect(platform.disposed, [1]);
      await source.switchCamera();
      expect(source.camera, FakeCameraPlatform.backCamera);
    });

    test('reports that there is no camera', () async {
      platform.cameras = const [];
      await source.start();
      expect(source.state.value.phase, SourcePhase.failed);
      expect(source.state.value.error!.kind, SourceErrorKind.noCamera);
    });

    test('reports a refused permission and recovers on retry', () async {
      platform.initializeError = PlatformException(
        code: 'CameraAccessDenied',
        message: 'User denied camera access',
      );
      await source.start();
      expect(source.state.value.phase, SourcePhase.failed);
      expect(source.state.value.error!.kind, SourceErrorKind.permissionDenied);
      expect(platform.disposed, [1]);

      platform.initializeError = null;
      await source.start();
      expect(source.state.value.phase, SourcePhase.running);
    });

    test('reports other camera failures', () async {
      platform.initializeError = PlatformException(code: 'boom');
      await source.start();
      expect(source.state.value.error!.kind, SourceErrorKind.other);
    });
  });
}
