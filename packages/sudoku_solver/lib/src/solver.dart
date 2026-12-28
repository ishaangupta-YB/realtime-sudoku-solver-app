import 'dart:typed_data';

const int _all = 0x1ff;

/// Row, column and box index of each cell, and the 27 units as cell lists.
final Uint8List _rowOf = Uint8List.fromList([
  for (var i = 0; i < 81; i++) i ~/ 9,
]);
final Uint8List _colOf = Uint8List.fromList([
  for (var i = 0; i < 81; i++) i % 9,
]);
final Uint8List _boxOf = Uint8List.fromList([
  for (var i = 0; i < 81; i++) (i ~/ 27) * 3 + (i % 9) ~/ 3,
]);
final Uint8List _unitCells = _buildUnits();
final Uint8List _popCount = Uint8List.fromList([
  for (var m = 0; m < 512; m++) m.toRadixString(2).replaceAll('0', '').length,
]);

Uint8List _buildUnits() {
  final units = Uint8List(27 * 9);
  final fill = Uint8List(27);
  for (var i = 0; i < 81; i++) {
    for (final u in [_rowOf[i], 9 + _colOf[i], 18 + _boxOf[i]]) {
      units[u * 9 + fill[u]++] = i;
    }
  }
  return units;
}

/// Result of [Search.run].
enum SearchOutcome { invalid, none, unique, multiple }

/// Depth-first search over bitmask state with naked-single and hidden-single
/// propagation, branching on the cell with the fewest candidates.
///
/// Each depth owns a slice of preallocated buffers, so nothing is allocated
/// while searching.
class Search {
  static const int _levels = 82;

  final Uint8List _grid = Uint8List(_levels * 81);

  /// Per level: 9 row masks, 9 column masks, 9 box masks of used digits.
  final Uint16List _used = Uint16List(_levels * 27);

  final Uint8List solution = Uint8List(81);
  int _found = 0;

  SearchOutcome run(Uint8List cells) {
    if (cells.length != 81) return SearchOutcome.invalid;
    _used.fillRange(0, 27, 0);
    for (var i = 0; i < 81; i++) {
      final v = cells[i];
      _grid[i] = 0;
      if (v == 0) continue;
      if (v > 9 || !_place(0, i, v)) return SearchOutcome.invalid;
    }
    _found = 0;
    _search(0);
    return switch (_found) {
      0 => SearchOutcome.none,
      1 => SearchOutcome.unique,
      _ => SearchOutcome.multiple,
    };
  }

  /// Puts [digit] in [cell] at [level]; false if a peer already holds it.
  bool _place(int level, int cell, int digit) {
    final bit = 1 << (digit - 1);
    final u = level * 27;
    final r = u + _rowOf[cell];
    final c = u + 9 + _colOf[cell];
    final b = u + 18 + _boxOf[cell];
    if ((_used[r] | _used[c] | _used[b]) & bit != 0) return false;
    _used[r] |= bit;
    _used[c] |= bit;
    _used[b] |= bit;
    _grid[level * 81 + cell] = digit;
    return true;
  }

  void _search(int level) {
    final g = level * 81;
    final u = level * 27;
    var branchCell = -1;
    var branchMask = 0;

    var changed = true;
    while (changed) {
      changed = false;
      branchCell = -1;
      var fewest = 10;

      // Naked singles, dead ends, and the most constrained open cell.
      for (var i = 0; i < 81; i++) {
        if (_grid[g + i] != 0) continue;
        final cand =
            _all &
            ~(_used[u + _rowOf[i]] |
                _used[u + 9 + _colOf[i]] |
                _used[u + 18 + _boxOf[i]]);
        if (cand == 0) return;
        if (cand & (cand - 1) == 0) {
          _place(level, i, cand.bitLength);
          changed = true;
          continue;
        }
        final n = _popCount[cand];
        if (n < fewest) {
          fewest = n;
          branchCell = i;
          branchMask = cand;
        }
      }
      if (changed) continue;
      if (branchCell < 0) break;

      // Hidden singles: a digit with exactly one home left in a unit.
      for (var unit = 0; unit < 27; unit++) {
        final base = unit * 9;
        var once = 0;
        var twice = 0;
        for (var k = 0; k < 9; k++) {
          final i = _unitCells[base + k];
          if (_grid[g + i] != 0) continue;
          final cand =
              _all &
              ~(_used[u + _rowOf[i]] |
                  _used[u + 9 + _colOf[i]] |
                  _used[u + 18 + _boxOf[i]]);
          twice |= once & cand;
          once |= cand;
        }
        // A digit missing from the unit with no home left is a dead end.
        if ((once | _used[u + unit]) != _all) return;
        var single = once & ~twice;
        while (single != 0) {
          final bit = single & -single;
          single ^= bit;
          for (var k = 0; k < 9; k++) {
            final i = _unitCells[base + k];
            if (_grid[g + i] != 0) continue;
            final blocked =
                _used[u + _rowOf[i]] |
                _used[u + 9 + _colOf[i]] |
                _used[u + 18 + _boxOf[i]];
            if (blocked & bit == 0) {
              _place(level, i, bit.bitLength);
              changed = true;
              break;
            }
          }
        }
      }
    }

    if (branchCell < 0) {
      if (_found == 0) solution.setRange(0, 81, _grid, g);
      _found++;
      return;
    }

    final next = level + 1;
    while (branchMask != 0) {
      final bit = branchMask & -branchMask;
      branchMask ^= bit;
      _grid.setRange(next * 81, next * 81 + 81, _grid, g);
      _used.setRange(next * 27, next * 27 + 27, _used, u);
      _place(next, branchCell, bit.bitLength);
      _search(next);
      if (_found > 1) return;
    }
  }
}
