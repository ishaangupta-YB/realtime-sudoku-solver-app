// A hand-held camera, simulated: films a labelled fixture photo with a
// moving virtual phone camera, so that time to solution and the alignment of
// the overlay can be measured against a known grid position.
//
// The phone is a pinhole camera of 720 x 1280 pixels (the app's stream),
// the photo a flat page. Motion blur is the average of several exposures
// along the path. Everything is derived from a seed, so runs repeat.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_vision/sudoku_vision.dart';

import 'fixtures.dart';

const int frameWidth = 720;
const int frameHeight = 1280;
const double _focal = 1000;

/// How the page is held and lit. Lengths are in grid sides, angles in
/// degrees, times in seconds.
class Scene {
  const Scene(
    this.name, {
    this.gridPixels = 560,
    this.tilt = 0,
    this.roll = 0,
    this.sway = 0.01,
    this.swayDegrees = 0.5,
    this.swayHz = 1.3,
    this.exposure = 0.008,
    this.contrast = 1,
    this.brightness = 0,
    this.noise = 2,
    this.shade = 0,
    this.arrive = 0,
  });

  final String name;

  /// Side of the grid in the frame when it faces the camera.
  final double gridPixels;
  final double tilt;
  final double roll;

  /// Amplitude of the hand's movement along the page and of its turning.
  final double sway;
  final double swayDegrees;
  final double swayHz;

  /// Shutter time: what moves during it is smeared.
  final double exposure;
  final double contrast;
  final double brightness;

  /// Standard deviation of the sensor noise, in gray levels.
  final double noise;

  /// Share of the light lost across the frame, as under a shadow.
  final double shade;

  /// Time the camera takes to swing onto the page at the start.
  final double arrive;
}

const scenes = [
  Scene('steady'),
  Scene('tremor', sway: 0.03, swayDegrees: 1.5, swayHz: 2),
  Scene('moving', sway: 0.12, swayDegrees: 4, swayHz: 1.0, exposure: 0.012),
  Scene('tilt 30', tilt: 30, sway: 0.03, swayDegrees: 1.5),
  Scene('tilt 45', tilt: 45, sway: 0.03, swayDegrees: 1.5),
  Scene('roll 35', roll: 35, gridPixels: 470, sway: 0.03, swayDegrees: 1.5),
  Scene('far', gridPixels: 330, sway: 0.03, swayDegrees: 1.5),
  Scene('very far', gridPixels: 240, sway: 0.03, swayDegrees: 1.5),
  Scene(
    'dim',
    contrast: 0.35,
    brightness: 10,
    noise: 5,
    sway: 0.03,
    swayDegrees: 1.5,
    exposure: 0.016,
  ),
  Scene('shadow', shade: 0.65, sway: 0.03, swayDegrees: 1.5),
  Scene('arriving', arrive: 0.5, sway: 0.03, swayDegrees: 1.5),
];

/// One filmed page. Frames can be asked for at any time.
class HandheldShot {
  HandheldShot(Fixture fixture, this.scene, int seed)
    : _random = math.Random(seed) {
    final photo = fixture.load();
    final c = fixture.corners;
    _centreX = (c[0].x + c[1].x + c[2].x + c[3].x) / 4;
    _centreY = (c[0].y + c[1].y + c[2].y + c[3].y) / 4;
    for (var i = 0; i < 4; i++) {
      final a = c[i], b = c[(i + 1) & 3];
      _side += math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2)) / 4;
    }
    _corners = c;
    _photo = cv.Mat.fromList(
      photo.height,
      photo.width,
      cv.MatType.CV_8UC1,
      photo.luma,
    );
    _phase = [for (var i = 0; i < 12; i++) _random.nextDouble() * 2 * math.pi];
    _tiltAxis = _random.nextDouble() * 2 * math.pi;
    _noise = Float32List(1 << 16);
    for (var i = 0; i < _noise.length; i++) {
      final u = 1 - _random.nextDouble(), v = _random.nextDouble();
      _noise[i] =
          scene.noise * math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * v);
    }
  }

  final Scene scene;
  final math.Random _random;
  late final cv.Mat _photo;
  late final List<Point2> _corners;
  late final List<double> _phase;
  late final double _tiltAxis;
  late final Float32List _noise;
  double _centreX = 0, _centreY = 0, _side = 0;

  /// Two sines per axis, so that the movement does not repeat too neatly.
  double _wave(int axis, double t) {
    final w = 2 * math.pi * scene.swayHz * t;
    return 0.7 * math.sin(w + _phase[2 * axis]) +
        0.3 * math.sin(2.3 * w + _phase[2 * axis + 1]);
  }

  /// Photo pixels to frame pixels at time [t], row-major.
  List<double> _homography(double t) {
    const deg = math.pi / 180;
    final swing = scene.arrive == 0
        ? 0.0
        : math.pow(1 - (t / scene.arrive).clamp(0.0, 1.0), 2).toDouble();
    final rx =
        deg *
        (scene.tilt * math.cos(_tiltAxis) + scene.swayDegrees * _wave(0, t));
    final ry =
        deg *
        (scene.tilt * math.sin(_tiltAxis) + scene.swayDegrees * _wave(1, t));
    final rz = deg * (scene.roll + scene.swayDegrees * _wave(2, t));
    final cx = math.cos(rx), sx = math.sin(rx);
    final cy = math.cos(ry), sy = math.sin(ry);
    final cz = math.cos(rz), sz = math.sin(rz);
    // First two columns of Rx * Ry * Rz.
    final r1 = [cy * cz, cx * sz + sx * sy * cz, sx * sz - cx * sy * cz];
    final r2 = [-cy * sz, cx * cz - sx * sy * sz, sx * cz + cx * sy * sz];
    final depth = _focal / scene.gridPixels * (1 + scene.sway * _wave(3, t));
    final tx = scene.sway * _wave(4, t) + 1.3 * swing;
    final ty = scene.sway * _wave(5, t) + 0.6 * swing;
    List<double> row(double a, double b, double c) => [
      a / _side,
      b / _side,
      c - (a * _centreX + b * _centreY) / _side,
    ];
    const px = frameWidth / 2, py = frameHeight / 2;
    return [
      ...row(
        _focal * r1[0] + px * r1[2],
        _focal * r2[0] + px * r2[2],
        _focal * tx + px * depth,
      ),
      ...row(
        _focal * r1[1] + py * r1[2],
        _focal * r2[1] + py * r2[2],
        _focal * ty + py * depth,
      ),
      ...row(r1[2], r2[2], depth),
    ];
  }

  /// Where the grid's corners are at time [t], in the order of the photo.
  List<Point2> corners(double t) {
    final h = _homography(t);
    return [
      for (final p in _corners)
        () {
          final w = h[6] * p.x + h[7] * p.y + h[8];
          return Point2(
            (h[0] * p.x + h[1] * p.y + h[2]) / w,
            (h[3] * p.x + h[4] * p.y + h[5]) / w,
          );
        }(),
    ];
  }

  /// Whether the whole grid is in the frame at [t], so that it can be read.
  bool inView(double t) => corners(t).every(
    (p) => p.x > 3 && p.y > 3 && p.x < frameWidth - 4 && p.y < frameHeight - 4,
  );

  /// The frame whose exposure is centred on [t].
  GrayFrame frame(double t) {
    const exposures = 7;
    cv.Mat? sum;
    for (var k = 0; k < exposures; k++) {
      final at = t + scene.exposure * (k / (exposures - 1) - 0.5);
      final m = cv.Mat.fromList(
        3,
        3,
        cv.MatType.CV_64FC1,
        Float64List.fromList(_homography(at)),
      );
      final one = cv.warpPerspective(
        _photo,
        m,
        (frameWidth, frameHeight),
        borderMode: cv.BORDER_CONSTANT,
        borderValue: cv.Scalar.all(96),
      );
      m.dispose();
      final before = sum;
      if (before == null) {
        sum = one;
      } else {
        sum = cv.addWeighted(before, k / (k + 1), one, 1 / (k + 1), 0);
        before.dispose();
        one.dispose();
      }
    }
    final clean = sum!.data;
    final luma = Uint8List(frameWidth * frameHeight);
    final offset = _random.nextInt(1 << 16);
    for (var y = 0, i = 0; y < frameHeight; y++) {
      final row = y * 7919 + offset;
      for (var x = 0; x < frameWidth; x++, i++) {
        final light = 1 - scene.shade * ((x + y) / (frameWidth + frameHeight));
        final v =
            (clean[i] * scene.contrast + scene.brightness) * light +
            _noise[(row + x * 31) & 0xffff];
        luma[i] = v < 0 ? 0 : (v > 255 ? 255 : v.round());
      }
    }
    sum.dispose();
    return GrayFrame(
      luma: luma,
      width: frameWidth,
      height: frameHeight,
      rowStride: frameWidth,
    );
  }

  void dispose() => _photo.dispose();
}
