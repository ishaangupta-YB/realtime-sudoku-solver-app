import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../pipeline/sudoku_pipeline.dart';

/// What the scanner tells the user it is doing.
enum ScanStatus {
  /// No grid in view.
  searching,

  /// A grid is in view and is being read.
  reading,

  /// A verified solution is on screen.
  solved,

  /// A grid has been in view for a while and no solution was accepted:
  /// digits cannot be read surely, or the puzzle as read has no single
  /// solution.
  stuck,

  /// The pipeline is not running.
  unavailable,
}

/// The colours of the scan states, shared by the banner and the overlay.
abstract final class ScanColors {
  static const searching = Color(0xFFB8C0CC);
  static const reading = Color(0xFFFFB300);
  static const solved = Color(0xFF00C853);
  static const stuck = Color(0xFFFF7043);
  static const unavailable = Color(0xFFFF5252);

  /// The solved digits. Blue, like ballpoint on a printed puzzle.
  static const digit = Color(0xFF1746FF);

  static Color of(ScanStatus status) => switch (status) {
    ScanStatus.searching => searching,
    ScanStatus.reading => reading,
    ScanStatus.solved => solved,
    ScanStatus.stuck => stuck,
    ScanStatus.unavailable => unavailable,
  };
}

/// Turns the pipeline's snapshots into a [ScanStatus].
///
/// The pipeline only knows searching, reading and solved. A grid that
/// stays in view for [stuckAfter] without a solution is reported as
/// [ScanStatus.stuck], until it is solved or has been out of view for
/// [lostAfter].
class ScanStatusNotifier extends ValueNotifier<ScanStatus> {
  ScanStatusNotifier({
    required this.snapshot,
    required this.error,
    this.stuckAfter = const Duration(seconds: 4),
    this.lostAfter = const Duration(seconds: 1),
  }) : super(ScanStatus.searching) {
    snapshot.addListener(_update);
    error.addListener(_update);
    _update();
  }

  final ValueListenable<ScanSnapshot> snapshot;
  final ValueListenable<String?> error;
  final Duration stuckAfter;
  final Duration lostAfter;

  Timer? _stuckTimer;
  Timer? _lostTimer;
  bool _stuck = false;

  void _forget() {
    _stuckTimer?.cancel();
    _stuckTimer = null;
    _lostTimer?.cancel();
    _lostTimer = null;
    _stuck = false;
  }

  void _update() {
    if (error.value != null) {
      _forget();
      value = ScanStatus.unavailable;
      return;
    }
    switch (snapshot.value.phase) {
      case ScanPhase.solved:
        _forget();
        value = ScanStatus.solved;
      case ScanPhase.reading:
        _lostTimer?.cancel();
        _lostTimer = null;
        if (!_stuck) {
          _stuckTimer ??= Timer(stuckAfter, () {
            _stuckTimer = null;
            _stuck = true;
            _update();
          });
        }
        value = _stuck ? ScanStatus.stuck : ScanStatus.reading;
      case ScanPhase.searching:
        if (_stuck || _stuckTimer != null) {
          // A missed frame or two does not start the count again.
          _lostTimer ??= Timer(lostAfter, () {
            _forget();
            _update();
          });
        }
        value = _stuck ? ScanStatus.stuck : ScanStatus.searching;
    }
  }

  @override
  void dispose() {
    snapshot.removeListener(_update);
    error.removeListener(_update);
    _forget();
    super.dispose();
  }
}

/// Says what the scanner is doing and what the user can do about it.
class ScanBanner extends StatelessWidget {
  const ScanBanner({
    super.key,
    required this.status,
    required this.snapshot,
    this.error,
    this.minLooks = 6,
  });

  final ValueListenable<ScanStatus> status;
  final ValueListenable<ScanSnapshot> snapshot;
  final ValueListenable<String?>? error;

  /// Looks the pipeline needs before it accepts a puzzle; the reading
  /// progress runs up to it.
  final int minLooks;

  static (IconData, String, String) describe(
    ScanStatus status,
    ScanSnapshot snapshot,
  ) => switch (status) {
    ScanStatus.searching => (
      Icons.center_focus_weak_rounded,
      'Looking for a sudoku',
      'Fit the whole grid in view',
    ),
    ScanStatus.reading => (
      Icons.document_scanner_outlined,
      'Reading the grid',
      'Hold steady',
    ),
    ScanStatus.solved => (
      Icons.check_rounded,
      'Solved',
      _filled(snapshot.displayedDigits.where((d) => d != 0).length),
    ),
    ScanStatus.stuck => (
      Icons.priority_high_rounded,
      'Can’t solve this one yet',
      'Move closer, flatten the page and avoid glare',
    ),
    ScanStatus.unavailable => (
      Icons.error_outline_rounded,
      'Scanner unavailable',
      'The digit reader could not be started',
    ),
  };

  static String _filled(int count) =>
      count == 1 ? '1 digit filled in' : '$count digits filled in';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([status, snapshot, error]),
      builder: (context, _) {
        final now = status.value;
        final s = snapshot.value;
        final (icon, title, hint) = describe(now, s);
        final color = ScanColors.of(now);
        final progress = now == ScanStatus.reading
            ? (s.looks / minLooks).clamp(0.0, 1.0)
            : null;
        return Semantics(
          container: true,
          liveRegion: true,
          label: '$title. $hint',
          child: ExcludeSemantics(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              decoration: BoxDecoration(
                color: const Color(0xE6101218),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: color.withValues(alpha: 0.55)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x40000000),
                    blurRadius: 18,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(8, 8, 18, 8),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOut,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: 0.94,
                        end: 1,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.center,
                    children: [...previous, ?current],
                  ),
                  child: Row(
                    key: ValueKey(now),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _Badge(icon: icon, color: color, progress: progress),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              key: const ValueKey('scan-status'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                height: 1.25,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              hint,
                              key: const ValueKey('scan-hint'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xB3FFFFFF),
                                fontSize: 12,
                                height: 1.3,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.color, this.progress});

  final IconData icon;
  final Color color;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 34,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          if (progress != null)
            TweenAnimationBuilder<double>(
              tween: Tween(end: progress),
              duration: const Duration(milliseconds: 200),
              builder: (context, value, _) => CircularProgressIndicator(
                key: const ValueKey('scan-progress'),
                value: value,
                strokeWidth: 2.5,
                color: color,
                backgroundColor: Colors.transparent,
              ),
            ),
        ],
      ),
    );
  }
}

/// How fast the pipeline is running, for the corner of the stage.
class ScanStatsChip extends StatelessWidget {
  const ScanStatsChip({super.key, required this.stats});

  final ValueListenable<PipelineStats> stats;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PipelineStats>(
      valueListenable: stats,
      builder: (context, rate, _) {
        final running = rate.processedPerSecond > 0;
        return AnimatedOpacity(
          opacity: running ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: Tooltip(
            message:
                'Frames analysed per second, and the median time from a '
                'frame arriving to its result',
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0x99101218),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                child: Text(
                  running
                      ? '${rate.processedPerSecond} scans/s  ·  '
                            '${rate.latencyMillis.toStringAsFixed(0)} ms'
                      : '',
                  key: const ValueKey('scan-stats'),
                  style: const TextStyle(
                    color: Color(0xD9FFFFFF),
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The banner and the statistics for [pipeline], laid over the whole stage
/// in screen pixels.
class ScannerHud extends StatefulWidget {
  const ScannerHud({super.key, required this.pipeline});

  final SudokuPipeline pipeline;

  @override
  State<ScannerHud> createState() => _ScannerHudState();
}

class _ScannerHudState extends State<ScannerHud> {
  late ScanStatusNotifier _status = _make();

  ScanStatusNotifier _make() => ScanStatusNotifier(
    snapshot: widget.pipeline.snapshot,
    error: widget.pipeline.error,
  );

  @override
  void didUpdateWidget(ScannerHud old) {
    super.didUpdateWidget(old);
    if (old.pipeline != widget.pipeline) {
      _status.dispose();
      _status = _make();
    }
  }

  @override
  void dispose() {
    _status.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pipeline = widget.pipeline;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: Alignment.topRight,
            child: ScanStatsChip(stats: pipeline.stats),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: ScanBanner(
              status: _status,
              snapshot: pipeline.snapshot,
              error: pipeline.error,
            ),
          ),
        ],
      ),
    );
  }
}
