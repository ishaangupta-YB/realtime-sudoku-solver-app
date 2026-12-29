import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../sources/camera_frame_source.dart';
import '../sources/preview_frame_source.dart';
import '../sources/still_image_frame_source.dart';
import '../sources/video_file_frame_source.dart';

/// The inputs the user can choose between.
enum SourceKind { camera, video, image, sampleVideo, sampleImage }

/// Opens sources for the scanner screen. Tests substitute a fake.
abstract class SourceLibrary {
  /// Returns an unstarted source, or null when the user cancelled.
  Future<PreviewFrameSource?> open(SourceKind kind);
}

/// The real thing: the device camera, the system file dialog and the
/// samples bundled with the app.
class DeviceSourceLibrary implements SourceLibrary {
  const DeviceSourceLibrary();

  static const sampleImageAsset = 'assets/samples/sudoku.jpg';
  static const sampleVideoAsset = 'assets/samples/sudoku.mp4';

  static const _videos = XTypeGroup(
    label: 'Videos',
    extensions: ['mp4', 'mov', 'm4v', 'mkv', 'webm', 'avi'],
    mimeTypes: ['video/*'],
    uniformTypeIdentifiers: ['public.movie'],
  );
  static const _images = XTypeGroup(
    label: 'Images',
    extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp'],
    mimeTypes: ['image/*'],
    uniformTypeIdentifiers: ['public.image'],
  );

  static final _usesPhotoPicker = Platform.isAndroid || Platform.isIOS;

  // On Android `file_selector` reads the whole file into memory, which a
  // long video does not survive; `image_picker` copies it to the cache
  // directory instead, and the source deletes that copy when disposed. On
  // iOS it opens the photo library, where pictures live.
  @override
  Future<PreviewFrameSource?> open(SourceKind kind) async {
    switch (kind) {
      case SourceKind.camera:
        return CameraFrameSource();
      case SourceKind.video:
        final file = _usesPhotoPicker
            ? await ImagePicker().pickVideo(source: ImageSource.gallery)
            : await openFile(acceptedTypeGroups: const [_videos]);
        if (file == null) return null;
        return VideoFileFrameSource(
          file.path,
          label: file.name,
          deleteOnDispose: _usesPhotoPicker,
        );
      case SourceKind.image:
        final file = _usesPhotoPicker
            ? await ImagePicker().pickImage(source: ImageSource.gallery)
            : await openFile(acceptedTypeGroups: const [_images]);
        if (file == null) return null;
        return StillImageFrameSource.file(
          file.path,
          label: file.name,
          deleteOnDispose: _usesPhotoPicker,
        );
      case SourceKind.sampleImage:
        final data = await rootBundle.load(sampleImageAsset);
        return StillImageFrameSource.bytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          label: 'Sample image',
        );
      case SourceKind.sampleVideo:
        // The video decoder needs a real file, so the asset is copied out.
        final data = await rootBundle.load(sampleVideoAsset);
        final file = File('${Directory.systemTemp.path}/sudoku_ar_sample.mp4');
        await file.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          flush: true,
        );
        return VideoFileFrameSource(file.path, label: 'Sample video');
    }
  }
}
