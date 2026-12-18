import 'package:nitro/nitro.dart';

part 'nitro_media_picker.g.dart';

/// Native-only spec. Web is implemented in Dart (see `backend_web.dart`) and
/// never loads this library because of the conditional export in the barrel.

@HybridEnum()
enum NativeMediaKind { image, video }

@HybridEnum()
enum NativeOutputFormat { original, jpeg, png, heic }

@HybridEnum()
enum NativeCameraDevice { back, front }

/// Flat options record understood by every native backend.
///
/// [allowImages]/[allowVideos] encode the requested media kinds as booleans so
/// the record holds only primitive scalars and one enum.
@HybridRecord()
class NativePickerOptions {
  final bool allowImages;
  final bool allowVideos;
  final int selectionLimit;
  final bool orderedSelection;
  final int maxWidth;
  final int maxHeight;
  final double quality;
  final NativeOutputFormat format;
  final bool includeExif;

  const NativePickerOptions({
    required this.allowImages,
    required this.allowVideos,
    required this.selectionLimit,
    required this.orderedSelection,
    required this.maxWidth,
    required this.maxHeight,
    required this.quality,
    required this.format,
    required this.includeExif,
  });
}

@HybridRecord()
class NativeCaptureOptions {
  final NativeMediaKind kind;
  final NativeCameraDevice camera;
  final int maxDurationSeconds;
  final int maxWidth;
  final int maxHeight;
  final double quality;
  final NativeOutputFormat format;
  final bool includeExif;

  const NativeCaptureOptions({
    required this.kind,
    required this.camera,
    required this.maxDurationSeconds,
    required this.maxWidth,
    required this.maxHeight,
    required this.quality,
    required this.format,
    required this.includeExif,
  });
}

/// One picked asset, always written to the app's cache folder.
///
/// Empty strings stand for absent optional values ([assetId], [exifJson]) so
/// every platform shares one plain record layout.
@HybridRecord()
class PickedMedia {
  final String path;
  final String uri;
  final NativeMediaKind kind;
  final String mimeType;
  final int width;
  final int height;
  final int fileSize;
  final String fileName;
  final int durationMs;
  final String assetId;
  final String exifJson;

  const PickedMedia({
    required this.path,
    required this.uri,
    required this.kind,
    required this.mimeType,
    required this.width,
    required this.height,
    required this.fileSize,
    required this.fileName,
    required this.durationMs,
    required this.assetId,
    required this.exifJson,
  });
}

@NitroModule(
  ios: NativeImpl.swift,
  android: NativeImpl.kotlin,
  macos: NativeImpl.swift,
  windows: WindowsNativeImpl.cpp,
  linux: LinuxNativeImpl.cpp,
)
abstract class NitroMediaPicker extends HybridObject {
  static final NitroMediaPicker instance = _NitroMediaPickerImpl();

  /// Whether the device has a camera the host OS can capture with.
  bool isCameraAvailable();

  /// Opens the system photo picker. Completes with an empty list when the
  /// user cancels. Throws `E_CODE: message` on failure.
  @nitroNativeAsync
  Future<List<PickedMedia>> pickMedia(NativePickerOptions options);

  /// Opens the system camera (or camera app) to capture one photo or video.
  @nitroNativeAsync
  Future<List<PickedMedia>> captureMedia(NativeCaptureOptions options);

  /// Android only: a pick/capture whose result survived process death or is
  /// still waiting in the background. Empty when there is none.
  @nitroNativeAsync
  Future<List<PickedMedia>> getPendingResult();

  /// Deletes every file this package wrote to the cache folder and returns the
  /// number of files removed.
  @nitroNativeAsync
  Future<int> clearCache();

  /// Runs encoded image bytes through the same processing pipeline as a picked
  /// image. Used by tests and by apps that already hold encoded bytes.
  @nitroNativeAsync
  Future<PickedMedia> processEncodedImage(
    Uint8List data,
    String fileExtension,
    NativePickerOptions options,
  );

  /// Copies an image file and runs the copy through the same processing
  /// pipeline as a picked image. The original file is never modified.
  @nitroNativeAsync
  Future<PickedMedia> processFile(
    String path,
    NativePickerOptions options,
  );
}
