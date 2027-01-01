import 'dart:math' as math;
import 'dart:typed_data';

import 'package:sudoku_solver/sudoku_solver.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import 'frame_analyzer.dart';

enum ScanPhase {
  /// No grid in view.
  searching,

  /// A grid is in view and its cells are being read.
  reading,

  /// A verified solution is being shown.
  solved,
}

/// What the overlay shows for one frame. Plain data; crosses isolates.
class ScanSnapshot {
  const ScanSnapshot({
    required this.phase,
    this.corners,
    this.givens,
    this.solution,
    this.looks = 0,
    this.timeMicros = 0,
    this.velocity,
  });

  const ScanSnapshot.searching() : this(phase: ScanPhase.searching);

  final ScanPhase phase;

  /// Where the grid is in frame pixels, first the puzzle's top-left corner,
  /// then clockwise. Null when no grid is in view.
  final List<Point2>? corners;

  /// When the frame was taken that [corners] were found in.
  final int timeMicros;

  /// How each of [corners] is moving, in pixels per second. Null when it is
  /// not known to move.
  final List<Point2>? velocity;

  /// The furthest ahead a position is predicted. Later than this the hand
  /// may have turned round.
  static const int _maxPredictMicros = 80000;

  /// Where the grid is in the frame taken at [time]: the analysis of a frame
  /// is ready only when a later one is already on screen.
  List<Point2>? cornersAt(int time) {
    final c = corners, v = velocity;
    final ahead = time - timeMicros;
    if (c == null || v == null || ahead <= 0) return c;
    final dt = math.min(ahead, _maxPredictMicros) / 1e6;
    return [
      for (var i = 0; i < 4; i++)
        Point2(c[i].x + v[i].x * dt, c[i].y + v[i].y * dt),
    ];
  }

  /// The printed digits, 0 where the cell is blank. Set only when [phase]
  /// is [ScanPhase.solved].
  final Uint8List? givens;

  /// The full solution. Set only when [phase] is [ScanPhase.solved], and
  /// only ever a grid for which `verifySolution` returned true.
  final Uint8List? solution;

  /// Looks at the grid collected so far while [phase] is reading.
  final int looks;

  /// The digit drawn in each cell: the solution where the print is blank,
  /// 0 elsewhere and whenever nothing is shown.
  Uint8List get displayedDigits {
    final out = Uint8List(81);
    final g = givens, s = solution;
    if (phase != ScanPhase.solved || g == null || s == null) return out;
    for (var i = 0; i < 81; i++) {
      if (g[i] == 0) out[i] = s[i];
    }
    return out;
  }
}

class TrackerConfig {
  const TrackerConfig({
    this.window = 12,
    this.clearLooks = 2,
    this.minLooks = 6,
    this.stableShare = 0.75,
    this.fadedShare = 0.4,
    this.minConfidence = 0.9,
    this.maxUnsureCells = 6,
    this.minGivens = 17,
    this.maxLookAgeMicros = 2000000,
    this.holdMicros = 300000,
    this.unreadHoldMicros = 1000000,
    this.forgetMicros = 3000000,
    this.maxConflicts = 6,
    this.conflictFramesToUnlock = 3,
    this.turnFramesToSwitch = 3,
    this.orientationLockFrames = 3,
    this.orientationCheckEvery = 15,
  });

  /// Looks kept for voting.
  final int window;

  /// Looks in a row that are enough when they leave no doubt: every one
  /// reads the same in all 81 cells and is sure of every digit.
  final int clearLooks;

  /// Looks needed before a puzzle can be accepted when they differ, or are
  /// not sure, somewhere.
  final int minLooks;

  /// Share of the looks one value needs for a cell to count as read.
  final double stableShare;

  /// Share of the looks that is enough for a digit when all others saw an
  /// empty cell, not another digit.
  final double fadedShare;

  /// Mean confidence the looks that agree on a digit need for the cell to
  /// count as read.
  final double minConfidence;

  /// More cells than this that show something the looks cannot read, and
  /// the picture is too poor to attempt.
  final int maxUnsureCells;

  final int minGivens;
  final int maxLookAgeMicros;

  /// How long the overlay stays where it was when frames are missed.
  final int holdMicros;

  /// How long it stays on a grid that is followed but, blurred or covered,
  /// cannot be read.
  final int unreadHoldMicros;

  /// How long an accepted puzzle is remembered while out of view.
  final int forgetMicros;

  /// Cells of a frame that may contradict the accepted puzzle before the
  /// frame counts as showing a different one.
  final int maxConflicts;
  final int conflictFramesToUnlock;

  /// Frames in a row on which the recognizer must see the page turned the
  /// same way before the order carried over from earlier frames is changed.
  final int turnFramesToSwitch;

  /// Frames in a row on which the recognizer, searching all four
  /// orientations, must find the page upright in the carried order before
  /// it is told the orientation instead of asked.
  final int orientationLockFrames;

  /// While the orientation is locked, the recognizer is still asked on
  /// every this-many-th frame, so a lock that has gone wrong is noticed.
  final int orientationCheckEvery;
}

class _Look {
  _Look(this.digits, this.confidences, this.time, {required this.upright});
  final Uint8List digits;
  final Float32List confidences;
  final int time;

  /// Whether the recognizer agrees with the order of the cells. If not, the
  /// digits may be right and the page still be numbered from a wrong corner.
  final bool upright;
}

class _Accepted {
  _Accepted(this.puzzle, this.givens, this.solution, this.open);
  final Uint8List puzzle;
  final Uint8List givens;
  final Uint8List solution;
  final Set<int> open;

  /// This puzzle with the cells [later] sees printed counted as givens, and
  /// those that only now turn out to be blank no longer held back.
  _Accepted withGivensOf(_Accepted later) {
    final merged = Uint8List.fromList(givens);
    final stillOpen = <int>{};
    for (var i = 0; i < 81; i++) {
      if (merged[i] == 0 && later.givens[i] != 0) merged[i] = solution[i];
      if (!open.contains(i)) continue;
      if (later.open.contains(i)) {
        stillOpen.add(i);
      } else if (later.givens[i] == 0) {
        merged[i] = 0;
      }
    }
    return _Accepted(puzzle, merged, solution, stillOpen);
  }

  /// This puzzle with [cells], which now show something, never drawn over.
  _Accepted withPrinted(Set<int> cells) {
    if (cells.every((i) => givens[i] != 0)) return this;
    final merged = Uint8List.fromList(givens);
    for (final i in cells) {
      if (merged[i] == 0) merged[i] = solution[i];
    }
    return _Accepted(puzzle, merged, solution, open);
  }
}

/// Turns per-frame readings into what may be shown.
///
/// A single reading is often wrong, and a wrong reading can still be a
/// valid puzzle with one solution. So a puzzle is accepted only when:
///
/// * several looks agree on the digits used, with high confidence; cells
///   they do not are left out of the puzzle, never guessed;
/// * `solveSudoku` reports exactly one solution; and
/// * `verifySolution` passes.
///
/// Once accepted, the puzzle stays until frames show a different grid, so
/// a missed or misread frame does not blank the overlay.
///
/// Deterministic: time comes in through [update].
class PuzzleTracker {
  PuzzleTracker({this.config = const TrackerConfig()});

  final TrackerConfig config;

  final List<_Look> _looks = [];
  _Accepted? _accepted;

  /// Cells the looks of the last vote agree are not blank, whatever they
  /// read there. Null if the vote could not tell.
  Set<int>? _printed;
  List<Point2>? _pose;
  List<Point2>? _speed;
  List<Point2>? _velocity;
  int _poseTime = 0;
  int _lastSupport = 0;
  int _turnWanted = 0;
  int _turnRun = 0;
  int _uprightRun = 0;
  int _sinceOrientationCheck = 0;
  int _conflictRun = 0;
  int _lookCounter = 0;
  String? _lastAttempt;

  /// Number of solver runs so far, for tests.
  int solveCalls = 0;

  /// Which corner shift the next frame should be read with.
  int get nextLook => _lookCounter;

  void reset() {
    _looks.clear();
    _accepted = null;
    _pose = null;
    _speed = null;
    _velocity = null;
    _lastSupport = 0;
    _turnRun = 0;
    _uprightRun = 0;
    _sinceOrientationCheck = 0;
    _conflictRun = 0;
    _lookCounter = 0;
    _lastAttempt = null;
  }

  /// The orientation to read freshly detected [corners] in so that they
  /// continue the order of the previous frame: the number of quarter turns
  /// from the detector's first corner to the page's top-left one. The
  /// detector calls the corner nearest the frame's top-left the first one,
  /// which changes as the page turns past 45 degrees.
  ///
  /// Which way up the page is comes from the recognizer alone: see
  /// [update]. This only carries its answer from one frame to the next.
  int turnsFor(List<Point2> corners, int timeMicros) {
    final pose = _pose;
    if (pose == null || timeMicros - _poseTime > config.forgetMicros) return 0;
    var best = 0;
    var bestCost = double.infinity;
    for (var turns = 0; turns < 4; turns++) {
      var cost = 0.0;
      for (var i = 0; i < 4; i++) {
        final a = corners[(i + turns) & 3], b = pose[i];
        cost += (a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y);
      }
      if (cost < bestCost) {
        bestCost = cost;
        best = turns;
      }
    }
    return best;
  }

  /// Whether the next frame may be read in the carried order without the
  /// recognizer searching the four orientations again.
  ///
  /// Only while the grid is followed from frame to frame, the recognizer
  /// has confirmed the order on the last few frames it was asked, nothing
  /// contradicts the accepted puzzle, and the periodic re-check is not due.
  bool trustOrientation(int timeMicros) =>
      _pose != null &&
      timeMicros - _poseTime <= _followMicros &&
      _uprightRun >= config.orientationLockFrames &&
      _sinceOrientationCheck < config.orientationCheckEvery - 1 &&
      _conflictRun == 0;

  /// Whether a puzzle has been accepted and not given up since.
  bool get hasSolution => _accepted != null;

  /// Whether the accepted puzzle has been confirmed often and lately enough
  /// that the next frame need not be read.
  bool settled(int timeMicros) {
    final accepted = _accepted;
    return accepted != null &&
        accepted.open.isEmpty &&
        _conflictRun == 0 &&
        _looks.length >= config.minLooks &&
        timeMicros - _lastSupport <= _followMicros;
  }

  /// Moves the overlay to freshly detected [corners] without a reading. Only
  /// while [settled].
  ScanSnapshot track(List<Point2> corners, int timeMicros) {
    final turns = turnsFor(corners, timeMicros);
    return _solved(
      _smooth([
        for (var i = 0; i < 4; i++) corners[(i + turns) & 3],
      ], timeMicros),
    );
  }

  /// Two frames further apart than this are not the grid being followed.
  static const int _followMicros = 150000;

  ScanSnapshot update(FrameReading? reading, int timeMicros) {
    _looks.removeWhere((l) => timeMicros - l.time > config.maxLookAgeMicros);
    final accepted = _accepted;
    if (accepted != null && timeMicros - _lastSupport > config.forgetMicros) {
      _accepted = null;
      _lastAttempt = null;
    }

    if (reading == null) {
      _uprightRun = 0;
      if (_accepted != null &&
          timeMicros - _lastSupport <= config.holdMicros &&
          _conflictRun == 0) {
        return _solved(_pose!);
      }
      return const ScanSnapshot.searching();
    }

    // Agreement from before a gap says nothing about the grid seen now.
    if (_pose == null || timeMicros - _poseTime > _followMicros) {
      _uprightRun = 0;
    }
    reading = _upright(reading, timeMicros);
    _lookCounter++;
    _looks.add(
      _Look(
        reading.digits,
        reading.confidences,
        timeMicros,
        upright: reading.quarterTurns == 0,
      ),
    );
    if (_looks.length > config.window) _looks.removeAt(0);
    final corners = _smooth(reading.corners, timeMicros);

    var current = _accepted;
    if (current != null) {
      switch (_compare(current, reading)) {
        case _Evidence.support:
          _conflictRun = 0;
          _lastSupport = timeMicros;
        case _Evidence.conflict:
          _conflictRun++;
          if (_conflictRun >= config.conflictFramesToUnlock) {
            // A different grid. Votes from before it appeared are void.
            _looks.removeRange(0, math.max(0, _looks.length - _conflictRun));
            _accepted = current = null;
            _lastAttempt = null;
            _conflictRun = 0;
          }
        case _Evidence.neutral:
          break;
      }
    }

    final enough = _looks.length >= config.minLooks;
    if (current == null
        ? enough || _clear()
        : _looks.length >= config.window ||
              (enough && current.open.isNotEmpty)) {
      final fresh = current == null && _clear()
          ? _attempt(_looks.sublist(_looks.length - config.clearLooks)) ??
                (enough ? _attempt(_looks) : null)
          : _attempt(_looks);
      if (fresh != null) {
        if (current == null || !_same(fresh.solution, current.solution)) {
          _accepted = current = fresh;
          _conflictRun = 0;
          _lastSupport = timeMicros;
        } else {
          // Same solution: cells filled in since are no longer drawn over.
          _accepted = current = current.withGivensOf(fresh);
        }
      } else if (current != null && _printed != null) {
        // Something written in since, even a wrong digit that leaves the
        // page unsolvable, is not drawn over.
        _accepted = current = current.withPrinted(_printed!);
      }
    }

    if (current != null && _conflictRun == 0) {
      if (_lastSupport == timeMicros) return _solved(corners);
      // Not enough of this frame could be read to tell: keep the overlay
      // on the grid for a moment.
      if (timeMicros - _lastSupport <= config.unreadHoldMicros) {
        return _solved(corners);
      }
    }
    return ScanSnapshot(
      phase: ScanPhase.reading,
      corners: corners,
      looks: _looks.length,
      timeMicros: _poseTime,
      velocity: _velocity,
    );
  }

  /// Puts [reading] in the order of the page as the recognizer sees it.
  ///
  /// The first look at a grid is turned as the recognizer says. After
  /// that the order is carried over from the previous frame, and the
  /// recognizer has to disagree on [TrackerConfig.turnFramesToSwitch]
  /// frames in a row, the same way each time, to change it: its judgement
  /// of one frame can be wrong, most easily on a grid with few digits.
  FrameReading _upright(FrameReading reading, int timeMicros) {
    final turns = reading.quarterTurns & 3;
    if (reading.orientationChecked) {
      _sinceOrientationCheck = 0;
      _uprightRun = turns == 0 ? _uprightRun + 1 : 0;
    } else {
      _sinceOrientationCheck++;
    }
    if (turns == 0) {
      _turnRun = 0;
      return reading;
    }
    final carried =
        _pose != null && timeMicros - _poseTime <= config.forgetMicros;
    if (carried) {
      _turnRun = turns == _turnWanted ? _turnRun + 1 : 1;
      _turnWanted = turns;
      if (_turnRun < config.turnFramesToSwitch) return reading;
    }
    _turnRun = 0;
    // Votes cast in the old order say nothing about the cells of the new.
    if (carried) _looks.clear();
    return reading.turned(turns);
  }

  ScanSnapshot _solved(List<Point2> corners) {
    final a = _accepted!;
    return ScanSnapshot(
      phase: ScanPhase.solved,
      corners: corners,
      givens: a.givens,
      solution: a.solution,
      timeMicros: _poseTime,
      velocity: _velocity,
    );
  }

  /// Follows the grid exactly when it moves and averages out detector
  /// noise when it does not.
  List<Point2> _smooth(List<Point2> corners, int timeMicros) {
    final previous = _pose;
    var out = corners;
    List<Point2>? speed, velocity;
    if (previous != null && timeMicros - _poseTime <= _followMicros) {
      final side = math.sqrt(
        math.pow(corners[1].x - corners[0].x, 2) +
            math.pow(corners[1].y - corners[0].y, 2),
      );
      var moved = 0.0;
      for (var i = 0; i < 4; i++) {
        moved = math.max(
          moved,
          math.sqrt(
            math.pow(corners[i].x - previous[i].x, 2) +
                math.pow(corners[i].y - previous[i].y, 2),
          ),
        );
      }
      final relative = side > 0 ? moved / side : 1.0;
      const still = 0.0015, moving = 0.006;
      final t = ((relative - still) / (moving - still)).clamp(0.0, 1.0);
      final alpha = 0.3 + 0.7 * t;
      if (alpha < 1) {
        out = [
          for (var i = 0; i < 4; i++)
            Point2(
              previous[i].x + alpha * (corners[i].x - previous[i].x),
              previous[i].y + alpha * (corners[i].y - previous[i].y),
            ),
        ];
      }
      final dt = (timeMicros - _poseTime) / 1e6;
      if (t > 0 && dt > 0) {
        speed = [
          for (var i = 0; i < 4; i++)
            Point2(
              t * (out[i].x - previous[i].x) / dt,
              t * (out[i].y - previous[i].y) / dt,
            ),
        ];
        // A hand speeds up and slows down all the time. Half of the last
        // change is what predicted the next frame best with hand-held
        // movement and detector noise; all of it amplifies the noise.
        final last = _speed ?? speed;
        velocity = [
          for (var i = 0; i < 4; i++)
            Point2(
              speed[i].x + 0.5 * (speed[i].x - last[i].x),
              speed[i].y + 0.5 * (speed[i].y - last[i].y),
            ),
        ];
      }
    }
    _speed = speed;
    _velocity = velocity;
    _pose = out;
    _poseTime = timeMicros;
    return out;
  }

  /// Whether the last few looks leave no doubt about any cell. What came
  /// before, while the camera was still moving in, does not matter then.
  bool _clear() {
    if (_looks.length < config.clearLooks) return false;
    final first = _looks.last;
    for (final look in _looks.skip(_looks.length - config.clearLooks)) {
      if (!look.upright) return false;
      for (var cell = 0; cell < 81; cell++) {
        final digit = look.digits[cell];
        if (digit != first.digits[cell]) return false;
        if (digit != 0 && look.confidences[cell] < config.minConfidence) {
          return false;
        }
      }
    }
    return true;
  }

  _Evidence _compare(_Accepted a, FrameReading r) {
    var conflicts = 0, matched = 0, givens = 0;
    for (var i = 0; i < 81; i++) {
      if (a.open.contains(i)) continue;
      final expected = a.puzzle[i];
      final seen = r.digits[i];
      if (expected != 0) {
        givens++;
        if (seen == expected) matched++;
      }
      if (seen != 0 && seen != expected && r.confidences[i] >= 0.5) {
        conflicts++;
      }
    }
    if (conflicts > config.maxConflicts) return _Evidence.conflict;
    if (matched >= math.max(6, givens ~/ 2)) return _Evidence.support;
    return _Evidence.neutral;
  }

  /// Votes, solves and verifies. Null unless everything holds.
  ///
  /// A cell counts as read when the looks agree on it and, for a digit,
  /// are sure of it. Every other cell is left for the solver to fill, as
  /// if it were blank: what the looks saw there is not used at all, since
  /// the true digit may be none of the values seen. If the cells that were
  /// read are right, a unique solution of that puzzle is the solution of
  /// the printed one.
  _Accepted? _attempt(List<_Look> looks) {
    _printed = null;
    final n = looks.length;
    final puzzle = Uint8List(81);
    final givens = Uint8List(81);
    final unsure = <int>{};
    final occupied = <int>{};
    final counts = Uint8List(10);
    final sure = Float64List(10);
    var clues = 0;
    for (var cell = 0; cell < 81; cell++) {
      counts.fillRange(0, 10, 0);
      sure.fillRange(0, 10, 0);
      for (final look in looks) {
        final v = look.digits[cell];
        counts[v]++;
        sure[v] += look.confidences[cell];
      }
      var best = 0;
      for (var v = 1; v < 10; v++) {
        if (counts[v] > counts[best]) best = v;
      }
      if (n - counts[0] >= config.stableShare * n) occupied.add(cell);
      // A digit is missed more easily than one is seen where there is none:
      // blur or a shadow wipes it out of some looks, and the rest still
      // agree on it.
      if (best == 0 && counts[0] < n) {
        var seen = 0;
        for (var v = 1; v < 10; v++) {
          if (counts[v] == n - counts[0]) seen = v;
        }
        if (seen != 0 && counts[seen] >= config.fadedShare * n) {
          best = seen;
        }
      }
      final agreed =
          counts[best] >= config.stableShare * n ||
          best != 0 &&
              counts[best] + counts[0] == n &&
              counts[best] >= config.fadedShare * n;
      if (agreed && best == 0) continue;
      if (agreed && sure[best] >= config.minConfidence * counts[best]) {
        puzzle[cell] = best;
        givens[cell] = best;
        clues++;
        continue;
      }
      if (unsure.length == config.maxUnsureCells) return null;
      unsure.add(cell);
      // Something is printed here: never drawn over.
      givens[cell] = 10;
    }
    if (clues < config.minGivens) return null;
    _printed = occupied;

    final key = '${String.fromCharCodes(puzzle)}|$unsure';
    if (key == _lastAttempt) return null;
    _lastAttempt = key;

    solveCalls++;
    final result = solveSudoku(puzzle);
    if (result.status != SolveStatus.solved) return null;
    final solution = result.solution!;
    if (!verifySolution(puzzle, solution)) return null;
    for (final cell in unsure) {
      givens[cell] = solution[cell];
    }
    return _Accepted(puzzle, givens, solution, unsure);
  }

  static bool _same(Uint8List a, Uint8List b) {
    for (var i = 0; i < 81; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

enum _Evidence { support, conflict, neutral }
