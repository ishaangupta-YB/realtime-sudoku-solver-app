import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sudoku_ar/main.dart';
import 'package:sudoku_ar/ui/scanner_screen.dart';
import 'package:sudoku_ar/sources/preview_frame_source.dart';
import 'package:sudoku_ar/ui/source_library.dart';

import '../support/fake_source.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

Future<FakeLibrary> _pumpApp(
  WidgetTester tester, {
  FakeLibrary? library,
  Size size = _desktop,
  ThemeMode themeMode = ThemeMode.light,
  ScannerOverlayBuilder? overlayBuilder,
  SourceChangedCallback? onSourceChanged,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final fakes = library ?? FakeLibrary();
  await tester.pumpWidget(
    SudokuArApp(
      library: fakes,
      createPipeline: null,
      initialThemeMode: themeMode,
      overlayBuilder: overlayBuilder,
      onSourceChanged: onSourceChanged,
    ),
  );
  await tester.pump();
  return fakes;
}

String _status(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('status'))).data!;

Brightness _brightness(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(Scaffold))).brightness;

void main() {
  testWidgets('starts the camera and shows its preview', (tester) async {
    final library = await _pumpApp(tester);
    expect(library.opened.single.$1, SourceKind.camera);
    expect(library.last.starts, 1);
    expect(find.text('Waiting for the first frame…'), findsOneWidget);

    library.last.emitFrame();
    await tester.pump();
    expect(find.byKey(const ValueKey('fake-preview-Camera')), findsOneWidget);
    expect(find.text('Waiting for the first frame…'), findsNothing);
    expect(_status(tester), 'Camera  ·  640 × 480');
  });

  testWidgets('the preview keeps the aspect ratio of the frames', (
    tester,
  ) async {
    for (final size in [_desktop, _phone]) {
      final library = await _pumpApp(tester, size: size);
      library.last.emitFrame();
      await tester.pump();
      final shown = tester.getSize(
        find.byKey(const ValueKey('fake-preview-Camera')),
      );
      // Laid out in frame pixels; FittedBox scales it to the stage.
      expect(shown, const Size(640, 480));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('counts frames per second', (tester) async {
    final library = await _pumpApp(tester);
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 24; i++) {
      library.last.emitFrame();
    }
    await tester.pump(const Duration(seconds: 1));
    expect(_status(tester), 'Camera  ·  640 × 480  ·  24 fps');
  });

  testWidgets('switches to a video and releases the camera', (tester) async {
    final library = await _pumpApp(tester);
    final camera = library.last;

    await tester.tap(find.text('Video'));
    await tester.pumpAndSettle();
    expect(library.opened.last.$1, SourceKind.video);
    expect(camera.stops, 1);
    expect(camera.disposed, isTrue);
    expect(library.last.starts, 1);
    expect(_status(tester), startsWith('clip.mp4'));

    await tester.tap(find.text('Image'));
    await tester.pumpAndSettle();
    expect(library.opened.last.$1, SourceKind.image);
    expect(_status(tester), startsWith('photo.jpg'));
  });

  testWidgets('tapping the current source again picks another file', (
    tester,
  ) async {
    final library = await _pumpApp(tester);
    await tester.tap(find.text('Video'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Video'));
    await tester.pumpAndSettle();
    expect(library.opened.map((entry) => entry.$1), [
      SourceKind.camera,
      SourceKind.video,
      SourceKind.video,
    ]);
    expect(library.opened[1].$2.disposed, isTrue);
  });

  testWidgets('cancelling the file dialog keeps the current source', (
    tester,
  ) async {
    final library = await _pumpApp(tester);
    library.last.emitFrame();
    await tester.pump();
    library.cancelled.add(SourceKind.image);
    await tester.tap(find.text('Image'));
    await tester.pumpAndSettle();
    expect(library.opened, hasLength(1));
    expect(library.last.disposed, isFalse);
    expect(library.last.stops, 0);
    expect(_status(tester), startsWith('Camera'));
  });

  testWidgets('offers the bundled samples', (tester) async {
    final library = await _pumpApp(tester);
    library.last.emitFrame();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('samples')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sample image'));
    await tester.pumpAndSettle();
    expect(library.opened.last.$1, SourceKind.sampleImage);
    expect(_status(tester), startsWith('Sample image'));
  });

  testWidgets('explains a refused camera permission and retries', (
    tester,
  ) async {
    final library = FakeLibrary()
      ..failures[SourceKind.camera] = const SourceError(
        SourceErrorKind.permissionDenied,
        'CameraAccessDenied',
      );
    await _pumpApp(tester, library: library);
    expect(find.text('Camera access is off'), findsOneWidget);
    expect(find.text('CameraAccessDenied'), findsOneWidget);

    library.last.failWith = null;
    await tester.tap(find.byKey(const ValueKey('retry')));
    await tester.pump();
    expect(library.last.starts, 2);
    expect(find.text('Camera access is off'), findsNothing);
  });

  testWidgets('with no camera, offers the sample video', (tester) async {
    final library = FakeLibrary()
      ..failures[SourceKind.camera] = const SourceError(
        SourceErrorKind.noCamera,
      );
    await _pumpApp(tester, library: library, size: _phone);
    expect(find.text('No camera found'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('use-sample')));
    await tester.pumpAndSettle();
    expect(library.opened.last.$1, SourceKind.sampleVideo);
    expect(find.text('No camera found'), findsNothing);
  });

  testWidgets('explains an unreadable file', (tester) async {
    final library = await _pumpApp(tester);
    library.failures[SourceKind.video] = const SourceError(
      SourceErrorKind.unreadableFile,
    );
    await tester.tap(find.text('Video'));
    await tester.pumpAndSettle();
    expect(find.text('This file could not be read'), findsOneWidget);
    expect(find.byKey(const ValueKey('use-sample')), findsNothing);

    // Retrying asks for another file instead of reading the same one.
    final before = library.opened.length;
    expect(find.text('Choose another'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('retry')));
    await tester.pumpAndSettle();
    expect(library.opened, hasLength(before + 1));
    expect(library.opened.last.$1, SourceKind.video);
  });

  testWidgets('shows a source that cannot be opened at all', (tester) async {
    final library = FakeLibrary()..broken.add(SourceKind.camera);
    await _pumpApp(tester, library: library);
    expect(find.text('Something went wrong'), findsOneWidget);

    library.broken.clear();
    await tester.tap(find.byKey(const ValueKey('retry')));
    await tester.pump();
    await tester.pump();
    expect(library.last.starts, 1);
    expect(find.text('Something went wrong'), findsNothing);
  });

  testWidgets('a stopped source can be played again', (tester) async {
    final library = await _pumpApp(tester);
    library.last.emitFrame();
    await library.last.stop();
    await tester.pump();
    expect(_status(tester), endsWith('stopped'));

    await tester.tap(find.byKey(const ValueKey('resume')));
    await tester.pump();
    expect(library.last.starts, 2);
    expect(find.byKey(const ValueKey('resume')), findsNothing);
  });

  testWidgets('lets go of the source in the background', (tester) async {
    final library = await _pumpApp(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(library.last.stops, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(library.last.starts, 2);
  });

  testWidgets('follows the theme and toggles it', (tester) async {
    final library = await _pumpApp(tester, themeMode: ThemeMode.dark);
    library.last.emitFrame();
    await tester.pump();
    expect(_brightness(tester), Brightness.dark);

    await tester.tap(find.byKey(const ValueKey('toggle-theme')));
    await tester.pumpAndSettle();
    expect(_brightness(tester), Brightness.light);

    await tester.tap(find.byKey(const ValueKey('toggle-theme')));
    await tester.pumpAndSettle();
    expect(_brightness(tester), Brightness.dark);
  });

  testWidgets('uses the system brightness by default', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await _pumpApp(tester, themeMode: ThemeMode.system);
    expect(_brightness(tester), Brightness.dark);
  });

  testWidgets('lays out without overflow on phone and desktop, both themes', (
    tester,
  ) async {
    for (final size in [_phone, const Size(844, 390), _desktop]) {
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final library = await _pumpApp(tester, size: size, themeMode: mode);
        library.last.emitFrame();
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$size $mode');
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('gives the pipeline the source and an overlay in frame '
      'coordinates', (tester) async {
    final seen = <PreviewFrameSource?>[];
    final library = await _pumpApp(
      tester,
      onSourceChanged: seen.add,
      overlayBuilder: (context, source) =>
          SizedBox.expand(key: ValueKey('overlay-${source.label}')),
    );
    expect(seen, [library.last]);

    library.last.emitFrame();
    await tester.pump();
    expect(
      tester.getSize(find.byKey(const ValueKey('overlay-Camera'))),
      const Size(640, 480),
    );

    await tester.tap(find.text('Video'));
    await tester.pumpAndSettle();
    expect(seen.last, library.last);
    expect(seen, hasLength(2));

    await tester.pumpWidget(const SizedBox());
    expect(seen.last, isNull);
  });
}
