import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../frame_source.dart';
import 'pipeline_worker.dart';
import 'puzzle_tracker.dart';

export 'puzzle_tracker.dart' show ScanPhase, ScanSnapshot, TrackerConfig;

const String digitModelAsset = 'packages/sudoku_vision/assets/digits.onnx';

Future<Uint8List> _bundledModel() async {
  final data = await rootBundle.load(digitModelAsset);
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

/// Throughput of the pipeline over the last second or so.
@immutable
class PipelineStats {
  const PipelineStats({
    this.processedPerSecond = 0,
    this.droppedPerSecond = 0,
    this.latencyMillis = 0,
    this.workMillis = 0,
  });

  final int processedPerSecond;
  final int droppedPerSecond;

  /// Median time from a frame arriving from its source to its result being
  /// ready to draw.
  final double latencyMillis;

  /// Median time the worker spent on a frame.
  final double workMillis;
}

/// Owns the background isolate and feeds it frames.
///
/// All vision and solving happens in that isolate. At most one frame is in
/// flight; a frame that arrives while the worker is busy is dropped, so
/// nothing ever queues up behind a slow frame.
class SudokuPipeline {
  SudokuPipeline({
    Future<Uint8List> Function() loadModel = _bundledModel,
    TrackerConfig config = const TrackerConfig(),
  }) {
    _ready = _spawn(loadModel, config);
    // Reported through [error]; frames are dropped until it is fixed.
    _ready.catchError((Object e) {
      _error.value = '$e';
    });
  }

  final ValueNotifier<ScanSnapshot> _snapshot = ValueNotifier(
    const ScanSnapshot.searching(),
  );
  final ValueNotifier<PipelineStats> _stats = ValueNotifier(
    const PipelineStats(),
  );
  final ValueNotifier<String?> _error = ValueNotifier(null);

  final ValueNotifier<int> _frameTime = ValueNotifier(0);

  late final Future<void> _ready;
  final ReceivePort _replies = ReceivePort();
  final Stopwatch _clock = Stopwatch()..start();
  SendPort? _worker;
  StreamSubscription<GrayFrame>? _frames;
  Timer? _statsTimer;
  bool _disposed = false;

  int _nextId = 0;
  int _firstLiveId = 0;
  int? _inFlight;
  int _sentAt = 0;
  Completer<ScanSnapshot>? _waiter;

  int _processed = 0;
  int _dropped = 0;
  final List<int> _latencies = [];
  final List<int> _works = [];

  /// What to draw now.
  ValueListenable<ScanSnapshot> get snapshot => _snapshot;
  ValueListenable<PipelineStats> get stats => _stats;

  /// When the newest frame came in, whether it was processed or dropped. It
  /// is the one the preview shows, so the overlay is drawn for this time:
  /// see [ScanSnapshot.cornersAt].
  ValueListenable<int> get frameTime => _frameTime;

  /// Why the pipeline is not running, if it is not.
  ValueListenable<String?> get error => _error;

  /// Total frames processed and dropped since the start.
  int processedFrames = 0;
  int droppedFrames = 0;

  /// Every latency sample in microseconds, when [recordSamples] is set.
  bool recordSamples = false;
  final List<int> latencySamples = [];
  final List<int> workSamples = [];

  /// Completes when the worker can take frames.
  Future<void> get ready => _ready;

  Future<void> _spawn(
    Future<Uint8List> Function() loadModel,
    TrackerConfig config,
  ) async {
    final model = await loadModel();
    final started = Completer<SendPort>();
    _replies.listen((message) {
      if (message is SendPort) {
        started.complete(message);
      } else if (message is FrameReply) {
        _onReply(message);
      }
    });
    final isolate = await Isolate.spawn(
      pipelineWorkerMain,
      WorkerInit(
        _replies.sendPort,
        TransferableTypedData.fromList([model]),
        config,
      ),
      debugName: 'sudoku-pipeline',
    );
    final worker = await started.future;
    if (_disposed) {
      worker.send(null);
      isolate.kill();
      return;
    }
    _worker = worker;
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) => _report());
  }

  /// Follows [source], or nothing when null. Whatever was learned from the
  /// previous source is forgotten.
  void attach(FrameSource? source) {
    unawaited(_frames?.cancel());
    _frames = null;
    reset();
    if (source != null && !_disposed) _frames = source.frames.listen(submit);
  }

  /// Forgets the current puzzle and clears the overlay.
  void reset() {
    _firstLiveId = _nextId;
    _worker?.send(const ResetRequest());
    if (!_disposed) _snapshot.value = const ScanSnapshot.searching();
  }

  /// Hands [frame] to the worker, or drops it when the worker is busy or
  /// not running. Returns whether the frame was taken.
  bool submit(GrayFrame frame, {int? timeMicros}) {
    final now = timeMicros ?? _clock.elapsedMicroseconds;
    if (!_disposed) _frameTime.value = now;
    final worker = _worker;
    if (_disposed || worker == null || _inFlight != null) {
      _dropped++;
      droppedFrames++;
      return false;
    }
    final id = _nextId++;
    _inFlight = id;
    _sentAt = _clock.elapsedMicroseconds;
    worker.send(
      FrameRequest(
        id,
        TransferableTypedData.fromList([frame.luma]),
        frame.width,
        frame.height,
        frame.rowStride,
        now,
      ),
    );
    return true;
  }

  /// Processes [frame] and returns its result, waiting for the worker
  /// instead of dropping. For tests and batch runs, which pass their own
  /// clock; not for live frames.
  Future<ScanSnapshot> process(GrayFrame frame, {int? timeMicros}) async {
    await _ready;
    while (_inFlight != null) {
      await (_idle ??= Completer<void>()).future;
    }
    final waiter = _waiter = Completer<ScanSnapshot>();
    submit(frame, timeMicros: timeMicros);
    return waiter.future;
  }

  Completer<void>? _idle;

  void _onReply(FrameReply reply) {
    if (reply.id != _inFlight) return;
    _inFlight = null;
    if (_disposed) return;
    final latency = _clock.elapsedMicroseconds - _sentAt;
    _processed++;
    processedFrames++;
    _latencies.add(latency);
    _works.add(reply.workMicros);
    if (recordSamples) {
      latencySamples.add(latency);
      workSamples.add(reply.workMicros);
    }
    if (reply.error != null) debugPrint('pipeline: ${reply.error}');

    // Results from before a reset describe the previous source.
    if (reply.id >= _firstLiveId) _snapshot.value = reply.snapshot;
    final waiter = _waiter;
    if (waiter != null) {
      _waiter = null;
      waiter.complete(reply.snapshot);
    }
    final idle = _idle;
    if (idle != null) {
      _idle = null;
      idle.complete();
    }
  }

  void _report() {
    _stats.value = PipelineStats(
      processedPerSecond: _processed,
      droppedPerSecond: _dropped,
      latencyMillis: _median(_latencies) / 1000,
      workMillis: _median(_works) / 1000,
    );
    _processed = 0;
    _dropped = 0;
    _latencies.clear();
    _works.clear();
  }

  static double _median(List<int> values) {
    if (values.isEmpty) return 0;
    final sorted = [...values]..sort();
    return sorted[sorted.length ~/ 2].toDouble();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _statsTimer?.cancel();
    await _frames?.cancel();
    _worker?.send(null);
    _worker = null;
    _replies.close();
    _waiter?.complete(const ScanSnapshot.searching());
    _snapshot.dispose();
    _stats.dispose();
    _frameTime.dispose();
    _error.dispose();
  }
}
