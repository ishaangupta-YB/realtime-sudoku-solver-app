import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../frame_source.dart';

/// Why a source could not deliver frames.
enum SourceErrorKind {
  /// The user or the system refused camera access.
  permissionDenied,

  /// The device has no camera.
  noCamera,

  /// The file is missing, unreadable or in a format that cannot be decoded.
  unreadableFile,

  /// Anything else; see [SourceError.detail].
  other,
}

@immutable
class SourceError {
  const SourceError(this.kind, [this.detail]);

  final SourceErrorKind kind;

  /// Technical detail for logs and the error panel; may be null.
  final String? detail;

  @override
  String toString() => 'SourceError(${kind.name}, $detail)';
}

enum SourcePhase { idle, starting, running, failed }

@immutable
class SourceState {
  const SourceState.idle() : phase = SourcePhase.idle, error = null;
  const SourceState.starting() : phase = SourcePhase.starting, error = null;
  const SourceState.running() : phase = SourcePhase.running, error = null;
  const SourceState.failed(SourceError this.error) : phase = SourcePhase.failed;

  final SourcePhase phase;

  /// Set only when [phase] is [SourcePhase.failed].
  final SourceError? error;

  @override
  bool operator ==(Object other) =>
      other is SourceState && other.phase == phase && other.error == error;

  @override
  int get hashCode => Object.hash(phase, error);

  @override
  String toString() => 'SourceState(${phase.name}, $error)';
}

/// A [FrameSource] the app shell can show on screen.
///
/// [frames] is a broadcast stream: a frame nobody is listening for is
/// discarded, and nothing is queued for late or slow listeners. Every frame
/// is tightly packed (`rowStride == width`), upright, and owns its bytes.
///
/// [start] never throws; failures are reported through [state].
abstract class PreviewFrameSource implements FrameSource {
  /// Short human-readable name, e.g. the file name.
  String get label;

  ValueListenable<SourceState> get state;

  /// Size in pixels of the frames being emitted, or null before the first
  /// one. The preview and anything drawn over it share this coordinate
  /// space.
  ValueListenable<Size?> get frameSize;

  /// A widget showing what the source sees. It is laid out at exactly
  /// [frameSize], so one preview pixel is one frame pixel.
  Widget buildPreview(BuildContext context);

  /// Stops the source and releases everything. The source cannot be used
  /// afterwards.
  Future<void> dispose();
}

/// Deletes a temporary copy of a picked file, and the directory made for it
/// if that is left empty. Failures are ignored: the copy is in a cache.
void deleteTemporaryCopy(String path) {
  try {
    final file = File(path);
    if (file.existsSync()) file.deleteSync();
    final parent = file.parent;
    if (parent.existsSync() && parent.listSync().isEmpty) parent.deleteSync();
  } on FileSystemException {
    // Nothing to do.
  }
}
