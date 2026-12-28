import 'dart:isolate';
import 'dart:typed_data';

import 'package:sudoku_vision/sudoku_vision.dart';

import 'frame_analyzer.dart';
import 'puzzle_tracker.dart';

/// Detect, read, vote, solve and verify for one stream of frames. Runs
/// wherever it is created; [pipelineWorkerMain] runs it in an isolate.
class FrameProcessor {
  FrameProcessor(
    Uint8List modelBytes, {
    TrackerConfig config = const TrackerConfig(),
  }) : _analyzer = FrameAnalyzer(modelBytes),
       tracker = PuzzleTracker(config: config);

  final FrameAnalyzer _analyzer;
  final PuzzleTracker tracker;

  ScanSnapshot process(GrayFrame frame, int timeMicros) {
    final detection = _analyzer.detect(frame);
    if (detection == null) return tracker.update(null, timeMicros);
    final reading = _analyzer.read(
      frame,
      detection,
      look: tracker.nextLook,
      quarterTurns: tracker.turnsFor(detection.corners, timeMicros),
      trustOrientation: tracker.trustOrientation(timeMicros),
    );
    return tracker.update(reading, timeMicros);
  }

  void reset() => tracker.reset();

  void dispose() => _analyzer.dispose();
}

class WorkerInit {
  const WorkerInit(this.replies, this.modelBytes, this.config);
  final SendPort replies;
  final TransferableTypedData modelBytes;
  final TrackerConfig config;
}

class FrameRequest {
  const FrameRequest(
    this.id,
    this.luma,
    this.width,
    this.height,
    this.rowStride,
    this.timeMicros,
  );
  final int id;
  final TransferableTypedData luma;
  final int width;
  final int height;
  final int rowStride;
  final int timeMicros;
}

class ResetRequest {
  const ResetRequest();
}

class FrameReply {
  const FrameReply(this.id, this.snapshot, this.workMicros, this.error);
  final int id;
  final ScanSnapshot snapshot;

  /// Time spent on the frame inside the worker.
  final int workMicros;
  final String? error;
}

/// Entry point of the background isolate. Replies first with its own
/// [SendPort], then with one [FrameReply] per [FrameRequest].
void pipelineWorkerMain(WorkerInit init) {
  final processor = FrameProcessor(
    init.modelBytes.materialize().asUint8List(),
    config: init.config,
  );
  final inbox = ReceivePort();
  init.replies.send(inbox.sendPort);
  final clock = Stopwatch();
  inbox.listen((message) {
    if (message is FrameRequest) {
      clock
        ..reset()
        ..start();
      ScanSnapshot snapshot;
      String? error;
      try {
        snapshot = processor.process(
          GrayFrame(
            luma: message.luma.materialize().asUint8List(),
            width: message.width,
            height: message.height,
            rowStride: message.rowStride,
          ),
          message.timeMicros,
        );
      } on Object catch (e) {
        // A frame that cannot be processed shows nothing.
        snapshot = const ScanSnapshot.searching();
        error = '$e';
      }
      init.replies.send(
        FrameReply(message.id, snapshot, clock.elapsedMicroseconds, error),
      );
    } else if (message is ResetRequest) {
      processor.reset();
    } else {
      processor.dispose();
      inbox.close();
    }
  });
}
