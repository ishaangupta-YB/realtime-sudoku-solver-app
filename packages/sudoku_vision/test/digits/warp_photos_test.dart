// Not a test of anything: `ml/make_real_dataset.py` runs this to rectify
// training photos with the real GridDetector, so that the model trains on
// exactly the warps it will see. Skipped unless WARP_LIST and WARP_OUT are
// set.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opencv_dart/opencv_dart.dart' as cv;
import 'package:sudoku_vision/sudoku_vision.dart';

void main() {
  final list = Platform.environment['WARP_LIST'];
  final out = Platform.environment['WARP_OUT'];

  test(
    'rectify the photos listed in WARP_LIST into WARP_OUT',
    () {
      final detector = GridDetector();
      final corners = <String, List<List<double>>?>{};
      for (final path in File(list!).readAsLinesSync()) {
        if (path.trim().isEmpty) continue;
        final name = path.split('/').last.split('.').first;
        final image = cv.imread(path, flags: cv.IMREAD_GRAYSCALE);
        final detection = detector.detect(
          GrayFrame(
            luma: Uint8List.fromList(image.data),
            width: image.cols,
            height: image.rows,
            rowStride: image.cols,
          ),
        );
        image.dispose();
        corners[name] = detection?.corners.map((p) => [p.x, p.y]).toList();
        if (detection == null) continue;
        final warped = cv.Mat.fromList(
          warpedSize,
          warpedSize,
          cv.MatType.CV_8UC1,
          detection.warped,
        );
        cv.imwrite('$out/$name.png', warped);
        warped.dispose();
      }
      detector.dispose();
      File('$out/corners.json').writeAsStringSync(jsonEncode(corners));
    },
    skip: list == null || out == null ? 'WARP_LIST and WARP_OUT not set' : null,
    timeout: Timeout.none,
  );
}
