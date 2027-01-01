// Sudokus as they look on a screen or in a plainly set book, drawn with the
// Roboto that comes with Flutter: hairlines in pale gray, dark mode, shaded
// cells. The fixture photos have none of these.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import 'fixtures.dart';

class PageStyle {
  const PageStyle(
    this.name, {
    this.paper = 0xFFFFFFFF,
    this.ink = 0xFF111111,
    this.hairline = 0xFF111111,
    this.hairlineWidth = 2,
    this.border = 0xFF111111,
    this.borderWidth = 5,
    this.weight = 'Regular',
    this.size = 0.62,
    this.shade,
  });

  final String name;
  final int paper;
  final int ink;
  final int hairline;
  final double hairlineWidth;
  final int border;
  final double borderWidth;
  final String weight;

  /// Font size as a share of the cell.
  final double size;

  /// Background of every other box.
  final int? shade;
}

const pageStyles = [
  PageStyle('book'),
  PageStyle(
    'website',
    ink: 0xFF344861,
    hairline: 0xFFBEC6D4,
    border: 0xFF344861,
    borderWidth: 4,
  ),
  PageStyle(
    'pale app',
    ink: 0xFF333333,
    hairline: 0xFFCCCCCC,
    hairlineWidth: 2,
    border: 0xFF888888,
    borderWidth: 3,
    weight: 'Light',
  ),
  PageStyle(
    'dark mode',
    paper: 0xFF16181D,
    ink: 0xFFE6E8EC,
    hairline: 0xFF4A4F5A,
    border: 0xFFA9AFBC,
    borderWidth: 4,
  ),
  PageStyle(
    'shaded boxes',
    hairline: 0xFF777777,
    weight: 'Bold',
    size: 0.7,
    shade: 0xFFDDE3EE,
  ),
];

/// Each has exactly one solution.
const pagePuzzles = [
  '530070000600195000098000060800060003400803001700020006060000280000419005000080079',
  '607009000580104003000003875000200006051000004000941300000012038005300120000800000',
  '000260701680070090190004500820100040004602900050003028009300074040050036703018000',
  '020608000580009700000040000370000500600000004008000013000020000009800036000306090',
];

/// Every puzzle in every style, as image files in [directory].
Future<List<Fixture>> renderPages(Directory directory) async {
  final fonts =
      '${Platform.environment['FLUTTER_ROOT']}'
      '/bin/cache/artifacts/material_fonts';
  for (final weight in {for (final s in pageStyles) s.weight}) {
    final bytes = File('$fonts/Roboto-$weight.ttf').readAsBytesSync();
    await (FontLoader(
      'page-$weight',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
  final pages = <Fixture>[];
  for (final style in pageStyles) {
    for (var n = 0; n < pagePuzzles.length; n++) {
      final cells = Uint8List.fromList([
        for (final c in pagePuzzles[n].codeUnits) c - 48,
      ]);
      final path = '${directory.path}/${style.name.replaceAll(' ', '_')}$n.png';
      File(path).writeAsBytesSync(await _render(style, cells));
      pages.add(
        Fixture('${style.name} $n', path, cells, const [
          Point2(_left, _top),
          Point2(_left + _grid, _top),
          Point2(_left + _grid, _top + _grid),
          Point2(_left, _top + _grid),
        ]),
      );
    }
  }
  return pages;
}

const double _left = 150, _top = 250, _grid = 720;

Future<Uint8List> _render(PageStyle style, Uint8List cells) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawColor(ui.Color(style.paper), ui.BlendMode.src);
  const cell = _grid / 9;
  void text(String s, double x, double y, double size) {
    final builder =
        ui.ParagraphBuilder(
            ui.ParagraphStyle(
              fontFamily: 'page-${style.weight}',
              fontSize: size,
              height: 1,
            ),
          )
          ..pushStyle(ui.TextStyle(color: ui.Color(style.ink)))
          ..addText(s);
    final p = builder.build()
      ..layout(const ui.ParagraphConstraints(width: 900));
    canvas.drawParagraph(
      p,
      ui.Offset(x - p.maxIntrinsicWidth / 2, y - p.height / 2),
    );
  }

  text('Sudoku puzzle of the day', 510, 120, 48);
  text('New game    Undo    Erase    Hint', 510, 1080, 36);
  final shade = style.shade;
  if (shade != null) {
    for (var box = 0; box < 9; box += 2) {
      canvas.drawRect(
        ui.Rect.fromLTWH(
          _left + box % 3 * 3 * cell,
          _top + box ~/ 3 * 3 * cell,
          3 * cell,
          3 * cell,
        ),
        ui.Paint()..color = ui.Color(shade),
      );
    }
  }
  for (final thick in const [false, true]) {
    final paint = ui.Paint()
      ..color = ui.Color(thick ? style.border : style.hairline)
      ..strokeWidth = thick ? style.borderWidth : style.hairlineWidth
      ..strokeCap = ui.StrokeCap.square;
    for (var k = 0; k < 10; k++) {
      if ((k % 3 == 0) != thick) continue;
      final at = k * cell;
      canvas
        ..drawLine(
          ui.Offset(_left + at, _top),
          ui.Offset(_left + at, _top + _grid),
          paint,
        )
        ..drawLine(
          ui.Offset(_left, _top + at),
          ui.Offset(_left + _grid, _top + at),
          paint,
        );
    }
  }
  for (var i = 0; i < 81; i++) {
    if (cells[i] == 0) continue;
    text(
      '${cells[i]}',
      _left + (i % 9 + 0.5) * cell,
      _top + (i ~/ 9 + 0.5) * cell,
      style.size * cell,
    );
  }
  final image = await recorder.endRecording().toImage(1020, 1200);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}
