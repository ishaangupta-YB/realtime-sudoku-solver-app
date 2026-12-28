import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sudoku_ar/pipeline/sudoku_pipeline.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../support/fake_source.dart';
import '../support/fixtures.dart';

GrayFrame _blank() => GrayFrame(
  luma: Uint8List(640 * 480),
  width: 640,
  height: 480,
  rowStride: 640,
);

void main() {
  late SudokuPipeline pipeline;
  final sample = loadGray('assets/samples/sudoku.jpg');

  setUp(() async {
    pipeline = SudokuPipeline(loadModel: () async => loadModel());
    await pipeline.ready;
  });

  tearDown(() => pipeline.dispose());

  test('frames that arrive while one is in flight are dropped', () async {
    expect(pipeline.submit(sample), isTrue);
    for (var i = 0; i < 20; i++) {
      expect(pipeline.submit(sample), isFalse);
    }
    expect(pipeline.droppedFrames, 20);
    // The worker got one frame, so one reply comes back and the next
    // frame is taken again.
    await pipeline.process(_blank());
    expect(pipeline.processedFrames, 2);
    expect(pipeline.submit(sample), isTrue);
  });

  test('frames are dropped until the worker is up', () async {
    final gate = Completer<Uint8List>();
    final slow = SudokuPipeline(loadModel: () => gate.future);
    expect(slow.submit(sample), isFalse);
    gate.complete(loadModel());
    await slow.ready;
    expect(slow.submit(sample), isTrue);
    await slow.dispose();
  });

  test('a model that cannot be loaded is reported, not thrown', () async {
    final broken = SudokuPipeline(loadModel: () async => throw 'missing');
    await expectLater(broken.ready, throwsA('missing'));
    await pumpEventQueue();
    expect(broken.error.value, 'missing');
    expect(broken.submit(sample), isFalse);
    expect(broken.snapshot.value.phase, ScanPhase.searching);
    await broken.dispose();
  });

  test('the worker is not the calling isolate', () async {
    // A frame takes milliseconds of vision work. If that ran here, this
    // timer could not fire before the result.
    var ticks = 0;
    final timer = Timer.periodic(const Duration(microseconds: 200), (_) {
      ticks++;
    });
    for (var i = 0; i < 20; i++) {
      await pipeline.process(sample, timeMicros: i * 33000);
    }
    timer.cancel();
    expect(ticks, greaterThan(20));
  });

  test('follows the attached source and forgets it on change', () async {
    final first = FakeSource('first');
    final second = FakeSource('second');
    pipeline.attach(first);
    for (var i = 0; i < 12; i++) {
      first.emitFrame(sample);
      await pumpEventQueue();
      await pipeline.process(_blank());
      // The blank frame is a miss; the overlay holds through it.
    }
    expect(pipeline.snapshot.value.phase, ScanPhase.solved);

    pipeline.attach(second);
    expect(pipeline.snapshot.value.phase, ScanPhase.searching);
    first.emitFrame(sample);
    await pumpEventQueue();
    await pipeline.process(_blank());
    expect(pipeline.snapshot.value.phase, ScanPhase.searching);
    second.emitFrame(sample);
    await pumpEventQueue();
    await pipeline.process(_blank());
    expect(pipeline.snapshot.value.phase, isNot(ScanPhase.solved));

    pipeline.attach(null);
    await first.dispose();
    await second.dispose();
  });
}
