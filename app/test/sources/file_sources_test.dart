import 'dart:async';
import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_ar/sources/preview_frame_source.dart';
import 'package:sudoku_ar/sources/still_image_frame_source.dart';
import 'package:sudoku_ar/sources/video_file_frame_source.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

const _image = 'assets/samples/sudoku.jpg';
const _video = 'assets/samples/sudoku.mp4';

void _expectValid(GrayFrame frame, int width, int height) {
  expect((frame.width, frame.height), (width, height));
  expect(frame.rowStride, width);
  expect(frame.luma.length, width * height);
}

/// Mean brightness of the page area, which separates paper from background.
double _mean(GrayFrame frame) {
  var sum = 0;
  for (final byte in frame.luma) {
    sum += byte;
  }
  return sum / frame.luma.length;
}

void main() {
  group('StillImageFrameSource', () {
    test('emits the same upright gray frame repeatedly', () async {
      final source = StillImageFrameSource.file(
        _image,
        interval: const Duration(milliseconds: 5),
      );
      addTearDown(source.dispose);
      expect(source.label, 'sudoku.jpg');
      expect(source.state.value.phase, SourcePhase.idle);

      final frames = source.frames.take(3).toList();
      await source.start();
      expect(source.state.value.phase, SourcePhase.running);
      expect(source.frameSize.value, const Size(1280, 960));

      final received = await frames;
      for (final frame in received) {
        _expectValid(frame, 1280, 960);
      }
      expect(received[2].luma, received[0].luma);
      // A photo of a page on a desk is neither black nor white.
      expect(_mean(received[0]), inInclusiveRange(40, 230));
    });

    test('decodes from memory', () async {
      final source = StillImageFrameSource.bytes(
        File(_image).readAsBytesSync(),
        label: 'Sample',
        interval: const Duration(milliseconds: 5),
      );
      addTearDown(source.dispose);
      final first = source.frames.first;
      await source.start();
      _expectValid(await first, 1280, 960);
    });

    test('scales large images down', () async {
      final source = StillImageFrameSource.file(
        _image,
        maxDimension: 640,
        interval: const Duration(milliseconds: 5),
      );
      addTearDown(source.dispose);
      final first = source.frames.first;
      await source.start();
      _expectValid(await first, 640, 480);
    });

    test('stops emitting after stop and can start again', () async {
      final source = StillImageFrameSource.file(
        _image,
        interval: const Duration(milliseconds: 5),
      );
      addTearDown(source.dispose);
      var count = 0;
      final subscription = source.frames.listen((_) => count++);
      addTearDown(subscription.cancel);

      await source.start();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await source.stop();
      expect(source.state.value.phase, SourcePhase.idle);
      expect(count, greaterThan(0));
      final atStop = count;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(count, atStop);

      await source.start();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(count, greaterThan(atStop));
    });

    test('reports a missing file', () async {
      final source = StillImageFrameSource.file('no/such/file.jpg');
      addTearDown(source.dispose);
      await source.start();
      expect(source.state.value.phase, SourcePhase.failed);
      expect(source.state.value.error!.kind, SourceErrorKind.unreadableFile);
    });

    test('reports a file that is not an image', () async {
      final source = StillImageFrameSource.file('pubspec.yaml');
      addTearDown(source.dispose);
      await source.start();
      expect(source.state.value.error?.kind, SourceErrorKind.unreadableFile);
    });

    test('start after dispose does nothing', () async {
      final source = StillImageFrameSource.file(_image);
      await source.dispose();
      await source.start();
      await source.stop();
    });
  });

  group('VideoFileFrameSource', () {
    test('plays every frame once when not looping', () async {
      final source = VideoFileFrameSource(_video, loop: false, realTime: false);
      addTearDown(source.dispose);
      final frames = <GrayFrame>[];
      final subscription = source.frames.listen(frames.add);
      addTearDown(subscription.cancel);
      final ended = _nextPhase(source, SourcePhase.idle);

      await source.start();
      expect(source.state.value.phase, SourcePhase.running);
      expect(source.nominalFps, closeTo(30, 0.01));
      await ended;

      expect(frames, hasLength(150));
      for (final frame in frames) {
        _expectValid(frame, 1280, 720);
      }
      expect(source.frameSize.value, const Size(1280, 720));
      // The page moves, so frames differ.
      expect(frames.first.luma, isNot(frames.last.luma));
    });

    test('turns a video with rotation metadata upright', () async {
      // 160 x 120 pixels, white on the left and black on the right, tagged
      // to be shown rotated a quarter turn clockwise: white ends up on top.
      final source = VideoFileFrameSource(
        'test/fixtures/rotated_90.mp4',
        loop: false,
        realTime: false,
      );
      addTearDown(source.dispose);
      final frames = <GrayFrame>[];
      final subscription = source.frames.listen(frames.add);
      addTearDown(subscription.cancel);
      final ended = _nextPhase(source, SourcePhase.idle);

      await source.start();
      await ended;

      expect(frames, hasLength(10));
      final frame = frames.first;
      _expectValid(frame, 120, 160);
      expect(source.frameSize.value, const Size(120, 160));
      expect(frame.luma[20 * 120 + 60], greaterThan(200));
      expect(frame.luma[140 * 120 + 60], lessThan(50));
    });

    test('uses the rotation the platform reports, once', () async {
      for (final (path, size) in [
        ('test/fixtures/rotated_90.mp4', const Size(120, 160)),
        (_video, null),
      ]) {
        final plain = VideoFileFrameSource(
          path,
          loop: false,
          realTime: false,
          metadataRotation: (_) async => 0,
        );
        addTearDown(plain.dispose);
        final source = VideoFileFrameSource(
          path,
          loop: false,
          realTime: false,
          metadataRotation: (_) async => 90,
        );
        addTearDown(source.dispose);
        await plain.start();
        await source.start();
        final unrotated = plain.frameSize.value!;
        expect(
          source.frameSize.value,
          size ?? Size(unrotated.height, unrotated.width),
        );
      }
    });

    test('falls back to the decoder when the platform cannot say', () async {
      for (final VideoRotationReader reader in [
        (_) async => null,
        (_) async => throw StateError('no channel'),
      ]) {
        final source = VideoFileFrameSource(
          'test/fixtures/rotated_90.mp4',
          loop: false,
          realTime: false,
          metadataRotation: reader,
        );
        addTearDown(source.dispose);
        await source.start();
        expect(source.frameSize.value, const Size(120, 160));
      }
    });

    test('deletes a temporary copy when disposed', () async {
      final directory = Directory.systemTemp.createTempSync('sudoku_ar_test');
      addTearDown(() {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      });
      Directory('${directory.path}/picked').createSync();
      final video = File(_video).copySync('${directory.path}/picked/a.mp4');
      final image = File(_image).copySync('${directory.path}/picked/b.jpg');

      final videoSource = VideoFileFrameSource(
        video.path,
        deleteOnDispose: true,
      );
      await videoSource.start();
      await videoSource.dispose();
      expect(video.existsSync(), isFalse);
      expect(image.existsSync(), isTrue);

      final imageSource = StillImageFrameSource.file(
        image.path,
        deleteOnDispose: true,
      );
      await imageSource.start();
      await imageSource.dispose();
      expect(image.parent.existsSync(), isFalse);
      expect(File(_video).existsSync(), isTrue);
    });

    test('maps rotation metadata to a rotate code', () {
      expect(videoRotateCode(0), isNull);
      expect(videoRotateCode(90), cv.ROTATE_90_CLOCKWISE);
      expect(videoRotateCode(180), cv.ROTATE_180);
      expect(videoRotateCode(-180), cv.ROTATE_180);
      expect(videoRotateCode(270), cv.ROTATE_90_COUNTERCLOCKWISE);
      expect(videoRotateCode(-90), cv.ROTATE_90_COUNTERCLOCKWISE);
      expect(videoRotateCode(double.nan), isNull);
    });

    test('loops back to the first frame', () async {
      final source = VideoFileFrameSource(_video, realTime: false);
      addTearDown(source.dispose);
      final frames = source.frames.take(152).toList();
      await source.start();
      final received = await frames;
      expect(received[150].luma, received[0].luma);
      expect(received[151].luma, received[1].luma);
      expect(source.state.value.phase, SourcePhase.running);
    });

    test('paces frames at the frame rate of the file', () async {
      final source = VideoFileFrameSource(_video);
      addTearDown(source.dispose);
      final clock = Stopwatch();
      final frames = source.frames.take(16).toList();
      await source.start();
      clock.start();
      await frames;
      // 15 frame intervals at 30 fps are 500 ms.
      expect(clock.elapsedMilliseconds, inInclusiveRange(350, 1500));
    });

    test('stop ends playback and start plays from the beginning', () async {
      final source = VideoFileFrameSource(_video, realTime: false);
      addTearDown(source.dispose);
      final frames = <GrayFrame>[];
      final subscription = source.frames.listen(frames.add);
      addTearDown(subscription.cancel);

      await source.start();
      await source.frames.first;
      await source.stop();
      expect(source.state.value.phase, SourcePhase.idle);
      final first = frames.first;
      final atStop = frames.length;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(frames, hasLength(atStop));

      await source.start();
      await source.frames.first;
      expect(frames[atStop].luma, first.luma);
    });

    test('reports a missing file', () async {
      final source = VideoFileFrameSource('no/such/file.mp4');
      addTearDown(source.dispose);
      await source.start();
      expect(source.state.value.phase, SourcePhase.failed);
      expect(source.state.value.error!.kind, SourceErrorKind.unreadableFile);
    });

    test('reports a file that is not a video', () async {
      final source = VideoFileFrameSource('pubspec.yaml');
      addTearDown(source.dispose);
      await source.start();
      expect(source.state.value.error?.kind, SourceErrorKind.unreadableFile);
    });

    test('dispose during playback is clean', () async {
      final source = VideoFileFrameSource(_video, realTime: false);
      await source.start();
      await source.frames.first;
      await source.dispose();
      await source.start();
    });
  });
}

Future<void> _nextPhase(PreviewFrameSource source, SourcePhase phase) {
  final completer = Completer<void>();
  var seenRunning = false;
  void listener() {
    final current = source.state.value.phase;
    if (current == SourcePhase.running) seenRunning = true;
    if (seenRunning && current == phase && !completer.isCompleted) {
      completer.complete();
    }
  }

  source.state.addListener(listener);
  return completer.future.whenComplete(
    () => source.state.removeListener(listener),
  );
}
