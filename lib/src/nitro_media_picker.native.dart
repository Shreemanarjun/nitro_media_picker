import 'package:nitro/nitro.dart';

part 'nitro_media_picker.g.dart';

/// Native-only spec. Web is implemented in `backend_web.dart`. The conditional
/// export in the barrel keeps this library off Web.

@HybridEnum()
enum NativeMediaKind { image, video }

@HybridEnum()
enum NativeOutputFormat { original, jpeg, png, heic, webp }

@HybridEnum()
enum NativeCameraDevice { back, front }

@HybridEnum()
enum NativeGalleryPermission {
  notDetermined,
  denied,
  restricted,
  limited,
  granted,
}

@HybridRecord()
class NativeGalleryAlbum {
  final String id;
  final String name;
  final int assetCount;
  final String coverAssetId;

  const NativeGalleryAlbum({
    required this.id,
    required this.name,
    required this.assetCount,
    required this.coverAssetId,
  });
}

@HybridRecord()
class NativeGalleryAsset {
  final String id;
  final NativeMediaKind kind;
  final String fileName;
  final String mimeType;
  final int width;
  final int height;
  final int durationMs;
  final int sizeBytes;
  final int createdAtMs;

  const NativeGalleryAsset({
    required this.id,
    required this.kind,
    required this.fileName,
    required this.mimeType,
    required this.width,
    required this.height,
    required this.durationMs,
    required this.sizeBytes,
    required this.createdAtMs,
  });
}

/// Flat capability record. Every native backend reports the truth about
/// itself so the Dart layer never guesses from the platform name.
@HybridRecord()
class NativeCapabilities {
  final bool canPick;
  final bool canCapture;
  final bool supportsVideo;
  final bool supportsMultiSelect;
  final bool supportsOrderedSelection;
  final bool supportsHeicOutput;
  final bool supportsWebpOutput;
  final bool supportsVideoThumbnails;
  final bool supportsVideoTrimming;
  final bool supportsPendingResult;
  final bool supportsExif;
  final bool supportsExifWrite;
  final bool supportsSaveToGallery;
  final bool supportsGallery;
  final bool supportsAlbums;
  final bool supportsGallerySave;
  final bool supportsGalleryDelete;
  final bool supportsLimitedAccess;

  const NativeCapabilities({
    required this.canPick,
    required this.canCapture,
    required this.supportsVideo,
    required this.supportsMultiSelect,
    required this.supportsOrderedSelection,
    required this.supportsHeicOutput,
    required this.supportsWebpOutput,
    required this.supportsVideoThumbnails,
    required this.supportsVideoTrimming,
    required this.supportsPendingResult,
    required this.supportsExif,
    required this.supportsExifWrite,
    required this.supportsSaveToGallery,
    required this.supportsGallery,
    required this.supportsAlbums,
    required this.supportsGallerySave,
    required this.supportsGalleryDelete,
    required this.supportsLimitedAccess,
  });
}

/// Flat options record understood by every native backend.
///
/// [allowImages] and [allowVideos] encode the requested media kinds as
/// booleans, so the record holds only primitive scalars and one enum. `0`
/// means no limit for [selectionLimit], [maxWidth], [maxHeight], and
/// [maxDurationSeconds]. The Dart layer converts `null` to `0`.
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

  /// Trim picked or processed videos to at most this many milliseconds. `0`
  /// keeps the full duration.
  final int maxVideoDurationMs;

  /// `0` contain, `1` cover.
  final int fitMode;

  /// Center-crop to this width divided by height. `0` means no aspect crop.
  final double aspectRatio;

  /// Normalized crop rectangle; ignored when [hasCrop] is false.
  final bool hasCrop;
  final double cropLeft;
  final double cropTop;
  final double cropRight;
  final double cropBottom;

  /// Re-encode instead of copying source bytes, dropping embedded metadata.
  final bool stripMetadata;

  /// Reject transforms that would flatten animated sources.
  final bool preserveAnimation;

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
    required this.maxVideoDurationMs,
    required this.fitMode,
    required this.aspectRatio,
    required this.hasCrop,
    required this.cropLeft,
    required this.cropTop,
    required this.cropRight,
    required this.cropBottom,
    required this.stripMetadata,
    required this.preserveAnimation,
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

  /// Trim the captured video to at most this many milliseconds. `0` keeps the
  /// full duration.
  final int maxVideoDurationMs;

  /// `0` contain, `1` cover.
  final int fitMode;
  final double aspectRatio;
  final bool hasCrop;
  final double cropLeft;
  final double cropTop;
  final double cropRight;
  final double cropBottom;
  final bool stripMetadata;
  final bool preserveAnimation;

  const NativeCaptureOptions({
    required this.kind,
    required this.camera,
    required this.maxDurationSeconds,
    required this.maxWidth,
    required this.maxHeight,
    required this.quality,
    required this.format,
    required this.includeExif,
    required this.maxVideoDurationMs,
    required this.fitMode,
    required this.aspectRatio,
    required this.hasCrop,
    required this.cropLeft,
    required this.cropTop,
    required this.cropRight,
    required this.cropBottom,
    required this.stripMetadata,
    required this.preserveAnimation,
  });
}

/// Result of pruning the package cache.
@HybridRecord()
class NativeCachePruneResult {
  final int removedFiles;
  final int freedBytes;

  const NativeCachePruneResult({
    required this.removedFiles,
    required this.freedBytes,
  });
}

/// Progress event emitted while a pick or capture runs.
///
/// [stage] is 0 for opening, 1 for processing, 2 for completed, 3 for
/// canceled, and 4 for failed. [completed] and [total] count processed assets
/// during processing.
@HybridRecord()
class NativeProgress {
  final int stage;
  final int completed;
  final int total;

  const NativeProgress({
    required this.stage,
    required this.completed,
    required this.total,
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

  /// What this platform can actually do. The record holds thirteen booleans.
  @nitroNativeAsync
  Future<NativeCapabilities> capabilities();

  /// Opens the system photo picker. Completes with an empty list when the user
  /// cancels. Throws `E_CODE: message` on failure.
  @nitroNativeAsync
  Future<List<PickedMedia>> pickMedia(NativePickerOptions options);

  /// Opens the system camera (or camera app) to capture one photo or video.
  @nitroNativeAsync
  Future<List<PickedMedia>> captureMedia(NativeCaptureOptions options);

  /// Android only: whether a pick or capture is still open or a result is
  /// waiting after the app process was killed. Synchronous and non-blocking.
  bool hasPendingRequest();

  /// Android only: a pick or capture whose result survived process death.
  ///
  /// [timeoutMs] of 0 returns immediately. A positive value waits up to that
  /// long for an in-flight result. Empty when there is nothing to return.
  @nitroNativeAsync
  Future<List<PickedMedia>> getPendingResult(int timeoutMs);

  /// Deletes every file this package wrote to the cache folder and returns the
  /// number of files removed.
  @nitroNativeAsync
  Future<int> clearCache();

  /// Absolute path of the cache folder used for picked and processed files.
  @nitroNativeAsync
  Future<String> cacheDirectory();

  /// Removes cached files older than [maxAgeMs] and then the oldest remaining
  /// files until the cache is at most [maxBytes] bytes. Pass 0 to skip a limit.
  @nitroNativeAsync
  Future<NativeCachePruneResult> pruneCache(int maxAgeMs, int maxBytes);

  /// Saves the file at [path] into the system gallery or photo library.
  @nitroNativeAsync
  Future<bool> saveToGallery(String path);

  /// Dismisses the picker or camera opened by this package in this process.
  /// Returns true when an active picker was asked to close.
  @nitroNativeAsync
  Future<bool> cancelActivePicker();

  /// Emits progress for the current or last pick or capture.
  @NitroStream(backpressure: Backpressure.dropLatest)
  Stream<NativeProgress> onProgress();

  /// Emits each processed asset as soon as a pick or capture produces it.
  @NitroStream(backpressure: Backpressure.dropLatest)
  Stream<PickedMedia> onPickedAsset();

  /// Writes a JPEG thumbnail of the video at [path] at [timeMs]. The timestamp
  /// is clamped to the video duration. The thumbnail is at most [maxDimension]
  /// pixels on its longest side and is returned as a cached [PickedMedia]
  /// image record.
  @nitroNativeAsync
  Future<PickedMedia> videoThumbnail(String path, int timeMs, int maxDimension);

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
  Future<PickedMedia> processFile(String path, NativePickerOptions options);

  /// Current photo-library permission, optionally showing the system prompt.
  @nitroNativeAsync
  Future<NativeGalleryPermission> galleryPermission(bool request);

  /// Albums in the photo library. The first album is the all-assets album with
  /// an empty [NativeGalleryAlbum.id].
  @nitroNativeAsync
  Future<List<NativeGalleryAlbum>> galleryAlbums();

  /// One newest-first page of photo-library assets.
  @nitroNativeAsync
  Future<List<NativeGalleryAsset>> galleryAssets(
    String albumId,
    int offset,
    int limit,
    bool allowImages,
    bool allowVideos,
  );

  /// Small cached JPEG thumbnail for a gallery asset.
  @nitroNativeAsync
  Future<PickedMedia> galleryThumbnail(
    String assetId,
    int maxDimension,
    double quality,
  );

  /// Loads a gallery asset's original into the cache and processes it.
  @nitroNativeAsync
  Future<PickedMedia> galleryFile(String assetId, NativePickerOptions options);

  /// Saves encoded bytes into the photo library and returns the new asset id.
  @nitroNativeAsync
  Future<String> gallerySave(
    Uint8List data,
    String fileExtension,
    String fileName,
    String albumName,
  );

  /// Deletes gallery assets and returns the ids actually deleted.
  @nitroNativeAsync
  Future<List<String>> galleryDelete(List<String> assetIds);
}
