import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sudoku_ar/sources/preview_frame_source.dart';
import 'package:sudoku_ar/ui/source_library.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

/// A source driven by the test.
class FakeSource implements PreviewFrameSource {
  FakeSource(
    this.label, {
    this.failWith,
    this.size = const Size(640, 480),
    this.emitOnStart = false,
  });

  @override
  final String label;

  /// When set, [start] fails with it instead of running.
  SourceError? failWith;

  final Size size;

  /// Deliver a first frame as soon as the source runs.
  final bool emitOnStart;

  final _frames = StreamController<GrayFrame>.broadcast();
  final _state = ValueNotifier<SourceState>(const SourceState.idle());
  final _frameSize = ValueNotifier<Size?>(null);

  int starts = 0;
  int stops = 0;
  bool disposed = false;

  @override
  Stream<GrayFrame> get frames => _frames.stream;

  @override
  ValueListenable<SourceState> get state => _state;

  @override
  ValueListenable<Size?> get frameSize => _frameSize;

  void emitFrame([GrayFrame? frame]) {
    final width = size.width.round();
    final height = size.height.round();
    _frameSize.value = frame == null
        ? size
        : Size(frame.width.toDouble(), frame.height.toDouble());
    _frames.add(
      frame ??
          GrayFrame(
            luma: Uint8List(width * height),
            width: width,
            height: height,
            rowStride: width,
          ),
    );
  }

  @override
  Future<void> start() async {
    starts++;
    final error = failWith;
    _state.value = error == null
        ? const SourceState.running()
        : SourceState.failed(error);
    if (error == null && emitOnStart) emitFrame();
  }

  @override
  Future<void> stop() async {
    stops++;
    _state.value = const SourceState.idle();
  }

  @override
  Widget buildPreview(BuildContext context) => ColoredBox(
    key: ValueKey('fake-preview-$label'),
    color: const Color(0xFF808080),
  );

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

/// Hands out [FakeSource]s and remembers them.
class FakeLibrary implements SourceLibrary {
  /// Kinds for which the user "cancels the file dialog".
  final cancelled = <SourceKind>{};

  /// Errors the next source of a kind starts with.
  final failures = <SourceKind, SourceError>{};

  /// Kinds that cannot even be opened.
  final broken = <SourceKind>{};

  final opened = <(SourceKind, FakeSource)>[];

  FakeSource get last => opened.last.$2;

  @override
  Future<PreviewFrameSource?> open(SourceKind kind) async {
    if (cancelled.contains(kind)) return null;
    if (broken.contains(kind)) throw StateError('cannot open ${kind.name}');
    final source = FakeSource(
      switch (kind) {
        SourceKind.camera => 'Camera',
        SourceKind.video => 'clip.mp4',
        SourceKind.image => 'photo.jpg',
        SourceKind.sampleVideo => 'Sample video',
        SourceKind.sampleImage => 'Sample image',
      },
      failWith: failures[kind],
      emitOnStart: kind != SourceKind.camera,
    );
    opened.add((kind, source));
    return source;
  }
}
