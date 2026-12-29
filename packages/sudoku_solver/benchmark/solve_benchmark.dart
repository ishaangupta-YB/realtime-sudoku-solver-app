// Measures solveSudoku. Run AOT-compiled for numbers that match the app:
//
//   dart compile exe benchmark/solve_benchmark.dart -o build/bench
//   ./build/bench [file with one 81-character puzzle per line]
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:sudoku_solver/sudoku_solver.dart';

import '../test/support/puzzles.dart';

/// Per-puzzle time in microseconds: best of [rounds] timings, each averaged
/// over enough repeats to run for at least [minMicros].
double timeOne(Uint8List puzzle, {int rounds = 5, int minMicros = 1000}) {
  final watch = Stopwatch();
  final minTicks = minMicros * watch.frequency ~/ 1000000;
  var best = double.infinity;
  for (var r = 0; r < rounds; r++) {
    var repeats = 0;
    watch
      ..reset()
      ..start();
    do {
      solveSudoku(puzzle);
      repeats++;
    } while (watch.elapsedTicks < minTicks);
    watch.stop();
    best = min(best, watch.elapsedTicks * 1e6 / watch.frequency / repeats);
  }
  return best;
}

void report(String name, List<Uint8List> puzzles) {
  if (puzzles.isEmpty) return;
  final statuses = <SolveStatus, int>{};
  for (final p in puzzles) {
    final result = solveSudoku(p);
    statuses[result.status] = (statuses[result.status] ?? 0) + 1;
    if (result.status == SolveStatus.solved &&
        !verifySolution(p, result.solution!)) {
      throw StateError('solver returned a wrong solution');
    }
  }
  // Large sets are timed one call at a time to keep the run short.
  final minMicros = puzzles.length > 2000 ? 0 : 1000;
  final times = [for (final p in puzzles) timeOne(p, minMicros: minMicros)]
    ..sort();
  double at(double q) => times[((times.length - 1) * q).round()];
  final mean = times.reduce((a, b) => a + b) / times.length;
  String f(double v) => v.toStringAsFixed(1).padLeft(8);
  final counts = statuses.entries
      .map((e) => '${e.key.name}=${e.value}')
      .join(' ');
  print(
    '${name.padRight(48)} n=${puzzles.length.toString().padLeft(5)} '
    'mean${f(mean)} p50${f(at(0.5))} p99${f(at(0.99))} '
    'max${f(times.last)}  $counts',
  );
}

void main(List<String> args) {
  // Warm up.
  for (var i = 0; i < 2000; i++) {
    for (final text in uniquePuzzles.values) {
      solveSudoku(parse(text));
    }
  }

  print('times in microseconds per solveSudoku call');
  for (final entry in uniquePuzzles.entries) {
    report(entry.key, [parse(entry.value)]);
  }
  report('all known puzzles', [
    for (final text in uniquePuzzles.values) parse(text),
  ]);

  final random = Random(2026);
  final minimal = [
    for (var i = 0; i < 1000; i++)
      randomMinimalPuzzle(
        random,
        (p) => solveSudoku(p).status == SolveStatus.solved,
      ),
  ];
  final clues = minimal.map((p) => p.where((v) => v != 0).length).toList()
    ..sort();
  print('generated minimal puzzles: ${clues.first}..${clues.last} clues');
  report('generated minimal (unique)', minimal);

  reportMisreads('minimal', minimal, random);
  report('empty grid', [Uint8List(81)]);

  final line = RegExp(r'^[0-9.]{81}');
  for (final path in args) {
    final puzzles = [
      for (final text in File(path).readAsLinesSync())
        if (line.hasMatch(text)) parse(text.substring(0, 81)),
    ];
    final name = path.split('/').last;
    report(name, puzzles);
    reportMisreads(name, puzzles, random);
  }
}

/// What misreads look like: one clue dropped, or one clue changed.
void reportMisreads(String name, List<Uint8List> puzzles, Random random) {
  final dropped = <Uint8List>[];
  final changed = <Uint8List>[];
  for (final p in puzzles) {
    final given = [
      for (var i = 0; i < 81; i++)
        if (p[i] != 0) i,
    ];
    dropped.add(
      Uint8List.fromList(p)..[given[random.nextInt(given.length)]] = 0,
    );
    final cell = given[random.nextInt(given.length)];
    changed.add(
      Uint8List.fromList(p)..[cell] = (p[cell] + random.nextInt(8)) % 9 + 1,
    );
  }
  report('$name, one clue dropped', dropped);
  report('$name, one clue changed', changed);
}
