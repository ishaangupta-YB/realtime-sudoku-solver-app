import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sudoku_vision/sudoku_vision.dart';

import '../sources/camera_frame_source.dart';
import '../sources/preview_frame_source.dart';
import 'source_library.dart';

/// Builds what is drawn over the preview. The widget is laid out at the
/// source's frame size, so it can paint in frame pixel coordinates.
typedef ScannerOverlayBuilder = Widget Function(
  BuildContext context,
  PreviewFrameSource source,
);

/// Called with the new source just before it starts, and with null when
/// there is none. The previous source is already stopped by then.
typedef SourceChangedCallback = void Function(PreviewFrameSource? source);

/// The one screen of the app: what the source sees, a way to choose the
/// source, and room for the solution overlay.
class ScannerScreen extends StatefulWidget {
  const ScannerScreen({
    super.key,
    required this.library,
    this.initialSource = SourceKind.camera,
    this.themeMode = ThemeMode.system,
    this.onThemeModeChanged,
    this.overlayBuilder,
    this.hudBuilder,
    this.onSourceChanged,
  });

  final SourceLibrary library;
  final SourceKind initialSource;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeModeChanged;

  /// Where the recognition pipeline draws the solution.
  final ScannerOverlayBuilder? overlayBuilder;

  /// Drawn over the whole stage, in screen pixels, while a source is
  /// showing: the place for status that must stay readable at any zoom.
  final ScannerOverlayBuilder? hudBuilder;

  /// Where the recognition pipeline attaches to `source.frames`.
  final SourceChangedCallback? onSourceChanged;

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

/// Height of the macOS title bar the content is drawn under.
const double macTitleBarHeight = 20;

class _ScannerScreenState extends State<ScannerScreen>
    with WidgetsBindingObserver {
  PreviewFrameSource? _source;
  SourceKind? _kind;
  SourceError? _openError;
  int _generation = 0;
  bool _suspended = false;

  StreamSubscription<GrayFrame>? _frames;
  Timer? _fpsTimer;
  int _frameCount = 0;
  final ValueNotifier<int?> _fps = ValueNotifier<int?>(null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fpsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _fps.value = _frames == null ? null : _frameCount;
      _frameCount = 0;
    });
    unawaited(_select(widget.initialSource));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    _fpsTimer?.cancel();
    unawaited(_frames?.cancel());
    widget.onSourceChanged?.call(null);
    unawaited(_source?.dispose());
    _fps.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Another app cannot use the camera while this one holds it, so let go
    // in the background. Only phones report `paused`.
    final source = _source;
    if (source == null) return;
    if (state == AppLifecycleState.paused &&
        source.state.value.phase != SourcePhase.idle) {
      _suspended = true;
      unawaited(source.stop());
    } else if (state == AppLifecycleState.resumed && _suspended) {
      _suspended = false;
      unawaited(source.start());
    }
  }

  Future<void> _select(SourceKind kind) async {
    final generation = ++_generation;
    PreviewFrameSource? next;
    SourceError? error;
    try {
      next = await widget.library.open(kind);
      if (next == null) return; // Cancelled: keep what is showing.
    } on Object catch (e) {
      error = SourceError(SourceErrorKind.other, '$e');
    }
    if (!mounted || generation != _generation) {
      unawaited(next?.dispose());
      return;
    }

    final previous = _source;
    unawaited(_frames?.cancel());
    _frames = null;
    _frameCount = 0;
    _fps.value = null;
    await previous?.stop();
    if (!mounted || generation != _generation) {
      unawaited(next?.dispose());
      return;
    }
    setState(() {
      _source = next;
      _kind = kind;
      _openError = error;
      _suspended = false;
    });
    unawaited(previous?.dispose());
    widget.onSourceChanged?.call(next);
    if (next == null) return;
    _frames = next.frames.listen((_) => _frameCount++);
    await next.start();
  }

  Future<void> _retry() async {
    final source = _source;
    if (source == null) {
      await _select(_kind ?? widget.initialSource);
    } else if (source.state.value.error?.kind ==
        SourceErrorKind.unreadableFile) {
      // The same file would fail again: let the user pick another.
      await _select(_kind ?? widget.initialSource);
    } else {
      await source.start();
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    // The macOS window draws its content under a transparent title bar.
    final titleBar = defaultTargetPlatform == TargetPlatform.macOS
        ? macTitleBarHeight
        : 0.0;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 12 + titleBar, 12, 12),
          child: Column(
            children: [
              _TopBar(
                themeMode: widget.themeMode,
                onThemeModeChanged: widget.onThemeModeChanged,
                source: source,
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _Stage(
                  source: source,
                  openError: _openError,
                  overlayBuilder: widget.overlayBuilder,
                  hudBuilder: widget.hudBuilder,
                  onRetry: _retry,
                  onUseSample: () => _select(SourceKind.sampleVideo),
                ),
              ),
              const SizedBox(height: 12),
              _ControlPanel(
                kind: _kind,
                source: source,
                fps: _fps,
                onSelect: _select,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.source,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeModeChanged;
  final PreviewFrameSource? source;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = this.source;
    final dark = theme.brightness == Brightness.dark;
    return Row(
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.primary,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(
              Icons.grid_on_rounded,
              size: 20,
              color: theme.colorScheme.onPrimary,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          'Sudoku AR',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
        ),
        const Spacer(),
        if (source is CameraFrameSource)
          ValueListenableBuilder<int>(
            valueListenable: source.cameraCount,
            builder: (context, count, _) {
              if (count < 2) return const SizedBox.shrink();
              return IconButton(
                key: const ValueKey('switch-camera'),
                tooltip: 'Switch camera',
                onPressed: source.switchCamera,
                icon: const Icon(Icons.cameraswitch_outlined),
              );
            },
          ),
        IconButton(
          key: const ValueKey('toggle-theme'),
          tooltip: dark ? 'Use light theme' : 'Use dark theme',
          onPressed: onThemeModeChanged == null
              ? null
              : () => onThemeModeChanged!(
                  dark ? ThemeMode.light : ThemeMode.dark,
                ),
          icon: Icon(
            dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
          ),
        ),
      ],
    );
  }
}

/// The area that shows the preview, or why there is none.
class _Stage extends StatelessWidget {
  const _Stage({
    required this.source,
    required this.openError,
    required this.overlayBuilder,
    required this.hudBuilder,
    required this.onRetry,
    required this.onUseSample,
  });

  final PreviewFrameSource? source;
  final SourceError? openError;
  final ScannerOverlayBuilder? overlayBuilder;
  final ScannerOverlayBuilder? hudBuilder;
  final VoidCallback onRetry;
  final VoidCallback onUseSample;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final source = this.source;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(21),
        child: SizedBox.expand(
          child: source == null
              ? (openError == null
                    ? const _Busy(message: 'Opening…')
                    : _Problem(
                        error: openError!,
                        onRetry: onRetry,
                        onUseSample: onUseSample,
                      ))
              : ValueListenableBuilder<SourceState>(
                  valueListenable: source.state,
                  builder: (context, state, _) => switch (state.phase) {
                    SourcePhase.failed => _Problem(
                      error: state.error!,
                      onRetry: onRetry,
                      onUseSample: onUseSample,
                    ),
                    SourcePhase.starting => _Busy(
                      message: 'Starting ${source.label}…',
                    ),
                    SourcePhase.idle || SourcePhase.running => _Preview(
                      source: source,
                      overlayBuilder: overlayBuilder,
                      hudBuilder: hudBuilder,
                      paused: state.phase == SourcePhase.idle,
                      onResume: onRetry,
                    ),
                  },
                ),
        ),
      ),
    );
  }
}

const double _bannerReserve = 72;

class _Preview extends StatelessWidget {
  const _Preview({
    required this.source,
    required this.overlayBuilder,
    required this.hudBuilder,
    required this.paused,
    required this.onResume,
  });

  final PreviewFrameSource source;
  final ScannerOverlayBuilder? overlayBuilder;
  final ScannerOverlayBuilder? hudBuilder;
  final bool paused;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Size?>(
      valueListenable: source.frameSize,
      builder: (context, size, _) {
        return Stack(
          fit: StackFit.expand,
          children: [
            if (size != null)
              Padding(
                // Keeps the picture clear of the status banner, which would
                // otherwise cover the grid's bottom row in a small window.
                padding: EdgeInsets.only(
                  bottom: hudBuilder == null ? 0 : _bannerReserve,
                ),
                child: FittedBox(
                  key: const ValueKey('preview'),
                  child: SizedBox.fromSize(
                    size: size,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        source.buildPreview(context),
                        if (overlayBuilder != null)
                          overlayBuilder!(context, source),
                      ],
                    ),
                  ),
                ),
              ),
            if (size != null && !paused && hudBuilder != null)
              KeyedSubtree(
                // A new source starts with a clean slate.
                key: ObjectKey(source),
                child: hudBuilder!(context, source),
              ),
            if (paused)
              Center(
                child: FilledButton.tonalIcon(
                  key: const ValueKey('resume'),
                  onPressed: onResume,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(size == null ? 'Start' : 'Play again'),
                ),
              )
            else if (size == null)
              const _Busy(message: 'Waiting for the first frame…'),
          ],
        );
      },
    );
  }
}

class _Busy extends StatelessWidget {
  const _Busy({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox.square(
            dimension: 28,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
          const SizedBox(height: 16),
          Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem({
    required this.error,
    required this.onRetry,
    required this.onUseSample,
  });

  final SourceError error;
  final VoidCallback onRetry;
  final VoidCallback onUseSample;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, title, advice) = switch (error.kind) {
      SourceErrorKind.permissionDenied => (
        Icons.no_photography_outlined,
        'Camera access is off',
        'Allow Sudoku AR to use the camera in the system settings, then try '
            'again.',
      ),
      SourceErrorKind.noCamera => (
        Icons.videocam_off_outlined,
        'No camera found',
        'Connect a camera, or open a video or an image instead.',
      ),
      SourceErrorKind.unreadableFile => (
        Icons.broken_image_outlined,
        'This file could not be read',
        'Choose another video or image.',
      ),
      SourceErrorKind.other => (
        Icons.error_outline_rounded,
        'Something went wrong',
        'Try again, or choose another source.',
      ),
    };
    final showSample = error.kind != SourceErrorKind.unreadableFile;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  shape: BoxShape.circle,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Icon(
                    icon,
                    size: 36,
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                advice,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (error.detail != null) ...[
                const SizedBox(height: 8),
                Text(
                  error.detail!.replaceFirst(
                    RegExp(r'^\w*(Exception|Error):\s*'),
                    '',
                  ),
                  key: const ValueKey('error-detail'),
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    key: const ValueKey('retry'),
                    onPressed: onRetry,
                    icon: Icon(
                      showSample
                          ? Icons.refresh_rounded
                          : Icons.folder_open_rounded,
                    ),
                    label: Text(showSample ? 'Try again' : 'Choose another'),
                  ),
                  if (showSample)
                    OutlinedButton.icon(
                      key: const ValueKey('use-sample'),
                      onPressed: onUseSample,
                      icon: const Icon(Icons.play_circle_outline_rounded),
                      label: const Text('Play the sample video'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The source chooser and a line saying what is playing.
class _ControlPanel extends StatelessWidget {
  const _ControlPanel({
    required this.kind,
    required this.source,
    required this.fps,
    required this.onSelect,
  });

  final SourceKind? kind;
  final PreviewFrameSource? source;
  final ValueListenable<int?> fps;
  final ValueChanged<SourceKind> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final segment = switch (kind) {
      SourceKind.camera => SourceKind.camera,
      SourceKind.video || SourceKind.sampleVideo => SourceKind.video,
      SourceKind.image || SourceKind.sampleImage => SourceKind.image,
      null => null,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // A phone in portrait has no room for icons next to the labels.
            final compact = constraints.maxWidth < 440;
            ButtonSegment<SourceKind> segmentFor(
              SourceKind value,
              IconData icon,
              String label,
            ) => ButtonSegment(
              value: value,
              icon: compact ? null : Icon(icon),
              label: Text(label, softWrap: false),
            );
            return Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 10,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SegmentedButton<SourceKind>(
                          showSelectedIcon: false,
                          emptySelectionAllowed: true,
                          style: compact
                              ? const ButtonStyle(
                                  visualDensity: VisualDensity.compact,
                                )
                              : null,
                          segments: [
                            segmentFor(
                              SourceKind.camera,
                              Icons.videocam_outlined,
                              'Camera',
                            ),
                            segmentFor(
                              SourceKind.video,
                              Icons.movie_outlined,
                              'Video',
                            ),
                            segmentFor(
                              SourceKind.image,
                              Icons.image_outlined,
                              'Image',
                            ),
                          ],
                          selected: {?segment},
                          onSelectionChanged: (selection) {
                            // Tapping the selected segment again reopens it,
                            // which is how another file is chosen.
                            final chosen = selection.isEmpty
                                ? segment
                                : selection.first;
                            if (chosen != null) onSelect(chosen);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    PopupMenuButton<SourceKind>(
                      key: const ValueKey('samples'),
                      tooltip: 'Try a bundled sample',
                      icon: const Icon(Icons.auto_awesome_outlined),
                      onSelected: onSelect,
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: SourceKind.sampleVideo,
                          child: Text('Sample video'),
                        ),
                        PopupMenuItem(
                          value: SourceKind.sampleImage,
                          child: Text('Sample image'),
                        ),
                      ],
                    ),
                  ],
                ),
                if (source != null)
                  _Status(source: source!, fps: fps)
                else
                  Text('No source', style: theme.textTheme.bodyMedium),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.source, required this.fps});

  final PreviewFrameSource source;
  final ValueListenable<int?> fps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([source.state, source.frameSize, fps]),
      builder: (context, _) {
        final phase = source.state.value.phase;
        final size = source.frameSize.value;
        final rate = fps.value;
        final running = phase == SourcePhase.running;
        final color = switch (phase) {
          SourcePhase.running => Colors.green,
          SourcePhase.starting => Colors.amber,
          SourcePhase.failed => theme.colorScheme.error,
          SourcePhase.idle => theme.colorScheme.outline,
        };
        final details = [
          source.label,
          if (size != null) '${size.width.round()} × ${size.height.round()}',
          if (running && rate != null) '$rate fps',
          if (phase == SourcePhase.idle) 'stopped',
        ];
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                details.join('  ·  '),
                key: const ValueKey('status'),
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
