import 'dart:isolate';
import 'dart:typed_data';

import 'package:sudoku_vision/sudoku_vision.dart';

import 'frame_analyzer.dart';
import 'grid_follower.dart';
import 'puzzle_tracker.dart';

/// Detect, follow, read, vote, solve and verify for one stream of frames.
/// Runs wherever it is created; [pipelineWorkerMain] runs it in an isolate.
///
/// Once a grid has been found it is followed by optical flow, and the
/// detector only looks around where it should be. When the detector then
/// misses it, in a blurred frame or behind a hand, the followed position
/// serves for up to [_coastMicros].
class FrameProcessor {
  FrameProcessor(
    Uint8List modelBytes, {
    TrackerConfig config = const TrackerConfig(),
  }) : _analyzer = FrameAnalyzer(modelBytes),
       tracker = PuzzleTracker(config: config);

  final FrameAnalyzer _analyzer;
  final GridFollower _follower = GridFollower();
  final PuzzleTracker tracker;

  static const int _coastMicros = 1000000;

  /// While nothing is found, one frame in this many is searched for light
  /// lines on a dark page, as on a screen in dark mode.
  static const int _darkEvery = 4;

  /// A settled puzzle is checked against the page on every this-many-th
  /// frame.
  static const int _readEvery = 3;

  int _sinceRead = 0;
  int _seenTime = 0;
  int _misses = 0;
  bool _dark = false;

  ScanSnapshot process(GrayFrame frame, int timeMicros) {
    final following = _follower.corners != null;
    if (!following) _dark = _misses % _darkEvery == _darkEvery - 1;
    if (_dark) frame = _negative(frame);
    var detection = _locate(frame, timeMicros);
    if (detection != null &&
        !tracker.hasSolution &&
        inkIsLighter(detection.warped)) {
      // The lines were found, but as the light between dark ones or the
      // other way round. Digits can only be read the right way.
      _dark = !_dark;
      frame = _negative(frame);
      detection = _analyzer.rectify(frame, detection.corners);
    }
    if (detection == null) {
      _misses++;
      return tracker.update(null, timeMicros);
    }
    _misses = 0;
    // Once the answer is settled, following the page matters more than
    // reading it again and again.
    if (tracker.settled(timeMicros) && ++_sinceRead < _readEvery) {
      return tracker.track(detection.corners, timeMicros);
    }
    _sinceRead = 0;
    final reading = _analyzer.read(
      frame,
      detection,
      look: tracker.nextLook,
      quarterTurns: tracker.turnsFor(detection.corners, timeMicros),
      trustOrientation: tracker.trustOrientation(timeMicros),
    );
    return tracker.update(reading, timeMicros);
  }

  GridDetection? _locate(GrayFrame frame, int timeMicros) {
    final followed = _follower.follow(frame);
    final found = followed == null
        ? _analyzer.detect(frame)
        : _analyzer.detectNear(
            frame,
            followed,
            // What is followed may not be the grid at all until it has been
            // solved.
            anywhere: !tracker.hasSolution,
          );
    if (found != null) {
      _seenTime = timeMicros;
      _follower.moveTo(found.corners);
      return found;
    }
    if (followed == null) return null;
    if (timeMicros - _seenTime > _coastMicros) {
      _follower.lose();
      return null;
    }
    return _analyzer.rectify(frame, followed);
  }

  static GrayFrame _negative(GrayFrame frame) {
    final luma = Uint8List(frame.luma.length);
    for (var i = 0; i < luma.length; i++) {
      luma[i] = 255 - frame.luma[i];
    }
    return GrayFrame(
      luma: luma,
      width: frame.width,
      height: frame.height,
      rowStride: frame.rowStride,
    );
  }

  void reset() {
    tracker.reset();
    _follower.lose();
    _misses = 0;
  }

  void dispose() {
    _analyzer.dispose();
    _follower.dispose();
  }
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
