import 'dart:typed_data';

const int _all = 0x1ff;

final Uint8List _popCount = Uint8List.fromList([
  for (var m = 0; m < 512; m++) m.toRadixString(2).replaceAll('0', '').length,
]);

int _row(int cell) => cell ~/ 9;
int _col(int cell) => cell % 9;
int _box(int cell) => (cell ~/ 27) * 3 + (cell % 9) ~/ 3;

/// The 27 units (9 rows, 9 columns, 9 boxes), 9 cells each.
final Uint8List _unitCells = Uint8List.fromList([
  for (var u = 0; u < 9; u++)
    for (var i = 0; i < 81; i++)
      if (_row(i) == u) i,
  for (var u = 0; u < 9; u++)
    for (var i = 0; i < 81; i++)
      if (_col(i) == u) i,
  for (var u = 0; u < 9; u++)
    for (var i = 0; i < 81; i++)
      if (_box(i) == u) i,
]);

/// The 20 cells sharing a unit with each cell.
final Uint8List _peers = Uint8List.fromList([
  for (var i = 0; i < 81; i++)
    for (var j = 0; j < 81; j++)
      if (j != i &&
          (_row(i) == _row(j) || _col(i) == _col(j) || _box(i) == _box(j)))
        j,
]);

/// Cells of the 54 segments: 0..26 are row segments (row * 3 + box column),
/// 27..53 are column segments (27 + column * 3 + box row).
final Uint8List _segmentCells = Uint8List.fromList([
  for (var r = 0; r < 9; r++)
    for (var bc = 0; bc < 3; bc++)
      for (var k = 0; k < 3; k++) r * 9 + bc * 3 + k,
  for (var c = 0; c < 9; c++)
    for (var br = 0; br < 3; br++)
      for (var k = 0; k < 3; k++) (br * 3 + k) * 9 + c,
]);

/// For each segment: the two other segments on its line, then the two other
/// parallel segments in its box.
final Uint8List _segmentNeighbours = Uint8List.fromList([
  for (var kind = 0; kind < 54; kind += 27)
    for (var line = 0; line < 9; line++)
      for (var part = 0; part < 3; part++) ...[
        kind + line * 3 + (part + 1) % 3,
        kind + line * 3 + (part + 2) % 3,
        kind + (line - line % 3 + (line + 1) % 3) * 3 + part,
        kind + (line - line % 3 + (line + 2) % 3) * 3 + part,
      ],
]);

/// Result of [Search.run].
enum SearchOutcome { invalid, none, unique, multiple }

/// Depth-first search with naked-single, hidden-single and locked-candidate
/// propagation, branching on the cell with the fewest candidates.
///
/// Each depth owns a slice of preallocated buffers, so nothing is allocated
/// while searching.
class Search {
  /// Every branch fills at least one cell, so depth never exceeds 81.
  static const int _levels = 82;

  /// Per level and cell: bitmask of digits still possible, 0 once filled.
  final Uint16List _cand = Uint16List(_levels * 81);

  /// Per level and cell: the digit placed as a one-bit mask, 0 while empty.
  final Uint16List _placed = Uint16List(_levels * 81);

  final Uint8List solution = Uint8List(81);
  int _found = 0;

  SearchOutcome run(Uint8List cells) {
    if (cells.length != 81) return SearchOutcome.invalid;
    _cand.fillRange(0, 81, _all);
    _placed.fillRange(0, 81, 0);
    for (var i = 0; i < 81; i++) {
      final v = cells[i];
      if (v == 0) continue;
      if (v > 9) return SearchOutcome.invalid;
      final bit = 1 << (v - 1);
      // A peer holding the same digit has already removed this candidate.
      if (_cand[i] & bit == 0 && _placed[i] == 0) {
        if (_clashes(i, bit)) return SearchOutcome.invalid;
      }
      _place(0, i, bit);
    }
    _found = 0;
    _search(0);
    return switch (_found) {
      0 => SearchOutcome.none,
      1 => SearchOutcome.unique,
      _ => SearchOutcome.multiple,
    };
  }

  bool _clashes(int cell, int bit) {
    final p = cell * 20;
    for (var k = 0; k < 20; k++) {
      if (_placed[_peers[p + k]] == bit) return true;
    }
    return false;
  }

  void _place(int level, int cell, int bit) {
    final base = level * 81;
    _cand[base + cell] = 0;
    _placed[base + cell] = bit;
    final p = cell * 20;
    final keep = ~bit;
    for (var k = 0; k < 20; k++) {
      _cand[base + _peers[p + k]] &= keep;
    }
  }

  /// Candidate masks of the 27 row segments and 27 column segments (three
  /// cells of one box in one line), refreshed by [_lockedCandidates].
  final Uint16List _segments = Uint16List(54);

  /// Removes candidates ruled out by box-line interactions: a digit confined
  /// to one segment of a box cannot be elsewhere on that line, and a digit
  /// confined to one segment of a line cannot be elsewhere in that box.
  bool _lockedCandidates(int base) {
    final seg = _segments;
    for (var s = 0; s < 54; s++) {
      final t = s * 3;
      seg[s] =
          _cand[base + _segmentCells[t]] |
          _cand[base + _segmentCells[t + 1]] |
          _cand[base + _segmentCells[t + 2]];
    }
    var changed = false;
    for (var s = 0; s < 54; s++) {
      final mask = seg[s];
      if (mask == 0) continue;
      final n = s * 4;
      final a = _segmentNeighbours[n];
      final b = _segmentNeighbours[n + 1];
      final c = _segmentNeighbours[n + 2];
      final d = _segmentNeighbours[n + 3];
      final lineRest = seg[a] | seg[b];
      final boxRest = seg[c] | seg[d];
      final onlyHereInBox = mask & ~boxRest & lineRest;
      if (onlyHereInBox != 0) {
        _strip(base, a, onlyHereInBox);
        _strip(base, b, onlyHereInBox);
        changed = true;
      }
      final onlyHereInLine = mask & ~lineRest & boxRest;
      if (onlyHereInLine != 0) {
        _strip(base, c, onlyHereInLine);
        _strip(base, d, onlyHereInLine);
        changed = true;
      }
    }
    return changed;
  }

  void _strip(int base, int segment, int digits) {
    final keep = ~digits;
    final t = segment * 3;
    _cand[base + _segmentCells[t]] &= keep;
    _cand[base + _segmentCells[t + 1]] &= keep;
    _cand[base + _segmentCells[t + 2]] &= keep;
    _segments[segment] &= keep;
  }

  void _search(int level) {
    final base = level * 81;
    var branchCell = -1;

    var changed = true;
    while (changed) {
      changed = false;
      branchCell = -1;
      var fewest = 10;

      // Naked singles, dead ends, and the most constrained open cell.
      for (var i = 0; i < 81; i++) {
        final cand = _cand[base + i];
        if (cand == 0) {
          if (_placed[base + i] == 0) return;
          continue;
        }
        if (cand & (cand - 1) == 0) {
          _place(level, i, cand);
          changed = true;
          continue;
        }
        final n = _popCount[cand];
        if (n < fewest) {
          fewest = n;
          branchCell = i;
        }
      }
      if (changed) continue;
      if (branchCell < 0) break;

      // Hidden singles: a digit with exactly one home left in a unit.
      for (var unit = 0; unit < 27 * 9; unit += 9) {
        var once = 0;
        var twice = 0;
        var used = 0;
        for (var k = 0; k < 9; k++) {
          final i = base + _unitCells[unit + k];
          final cand = _cand[i];
          twice |= once & cand;
          once |= cand;
          used |= _placed[i];
        }
        // A digit missing from the unit with no home left is a dead end.
        if ((once | used) != _all) return;
        var single = once & ~twice;
        while (single != 0) {
          final bit = single & -single;
          single ^= bit;
          for (var k = 0; k < 9; k++) {
            final i = _unitCells[unit + k];
            if (_cand[base + i] & bit != 0) {
              _place(level, i, bit);
              changed = true;
              break;
            }
          }
        }
      }
      if (changed) continue;
      changed = _lockedCandidates(base);
    }

    if (branchCell < 0) {
      if (_found == 0) {
        for (var i = 0; i < 81; i++) {
          solution[i] = _placed[base + i].bitLength;
        }
      }
      _found++;
      return;
    }

    final next = base + 81;
    var options = _cand[base + branchCell];
    while (options != 0) {
      final bit = options & -options;
      options ^= bit;
      _cand.setRange(next, next + 81, _cand, base);
      _placed.setRange(next, next + 81, _placed, base);
      _place(level + 1, branchCell, bit);
      _search(level + 1);
      if (_found > 1) return;
    }
  }
}
