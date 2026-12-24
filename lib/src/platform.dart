import 'dart:typed_data';

import 'models.dart';

/// The backend contract behind `MediaPicker`.
///
/// Implement this to fake the picker in tests (pass it to `MediaPicker()` or
/// `debugSetMediaPickerPlatform`), or wrap another platform to add logging.
/// The production implementations are `backend_native.dart` for Nitro FFI and
/// `backend_web.dart` for browser APIs. `package:nitro_media_picker/testing.dart`
/// provides a ready-made fake.
abstract interface class MediaPickerPlatform {
  /// What this backend can do. Cheap enough to call repeatedly. `MediaPicker`
  /// caches it.
  Future<MediaPickerCapabilities> capabilities();

  /// Opens the system picker. Must resolve with `PickResult.canceled()` when
  /// the user dismisses it.
  Future<PickResult> pickMedia(PickMediaOptions options);

  /// Opens the camera UI for one photo or video.
  Future<PickResult> captureMedia(CaptureMediaOptions options);

  /// Whether a pick or capture survived process death and is available now, or
  /// is still in flight in a fresh process. Always `false` where unsupported.
  bool get hasPendingPick;

  /// Takes a pending pick. Returns `null` when there is nothing to take, such as
  /// when [timeout] expires while the picker is still open. Returns
  /// `PickResult.canceled()` when the user canceled a pick that survived
  /// process death.
  Future<PickResult?> takePendingResult(Duration timeout);

  /// Deletes every file this package wrote and returns how many were removed.
  Future<int> clearCache();

  /// Removes cached files older than [maxAge], then the oldest remaining files
  /// until the cache is at most [maxBytes] bytes. At least one limit is
  /// required.
  Future<CachePruneResult> pruneCache({Duration? maxAge, int? maxBytes});

  /// Deletes one asset written by this package. Assets already handed out
  /// become unreadable. Deleting an asset twice is a no-op.
  Future<void> deleteAsset(PickedAsset asset);

  /// Copies [asset] into the system gallery or photo library. Returns true when
  /// the platform saved it. Available only where
  /// [MediaPickerCapabilities.supportsSaveToGallery] is true.
  Future<bool> saveToGallery(PickedAsset asset);

  /// Dismisses the picker or camera opened by this package in this process.
  /// Returns true when an active picker was asked to close.
  Future<bool> cancelActivePicker();

  /// Progress events for the current or last pick or capture.
  Stream<PickProgress> get progress;

  /// Saves a copy of [asset]. Native platforms copy it to the required [path].
  /// Web triggers a browser download named after the asset.
  Future<void> saveAsset(PickedAsset asset, {String? path});

  /// Runs a copy of an image or video file through the processing pipeline.
  Future<PickedAsset> processFile(String path, MediaProcessingOptions options);

  /// Runs the resource at [uri] through the processing pipeline. Native
  /// platforms accept `file://` URIs and bare paths. Web fetches the URL. Blob
  /// URLs and HTTP or HTTPS URLs with CORS work. `file:` URLs are not
  /// fetchable.
  Future<PickedAsset> processUri(String uri, MediaProcessingOptions options);

  /// Runs encoded image bytes through the processing pipeline.
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension,
    MediaProcessingOptions options,
  );

  /// Writes a JPEG thumbnail of a video asset at [timeMs], at most
  /// [maxDimension] pixels on its longest side, and returns its bytes.
  Future<Uint8List> videoThumbnail(
    PickedAsset asset, {
    required int maxDimension,
    required int timeMs,
  });
}

/// Optional capability for platforms that accept extra [MediaSource] types
/// beyond [PathMediaSource], [UriMediaSource], [BytesMediaSource], and
/// [ClipboardMediaSource].
abstract interface class MediaSourceProcessor {
  Future<PickedAsset> processMediaSource(
    MediaSource source,
    MediaProcessingOptions options,
  );
}

/// Optional capability for re-opening a serialized [PickedAssetHandle] without
/// keeping the original Dart object alive.
abstract interface class AssetHandleResolver {
  Future<PickedAsset> openAssetHandle(PickedAssetHandle handle);
}

/// Optional capability for inspecting the package cache without deleting it.
abstract interface class CacheInspector {
  Future<MediaCacheInfo> cacheInfo();
  Future<List<CachedAssetInfo>> listCachedAssets();
}

/// Optional capability for streaming an asset to disk with progress and
/// cancellation. Native platforms implement a chunked file copy; Web reports
/// progress around the browser download anchor.
abstract interface class StreamingAssetSaver {
  Future<void> saveAssetStream(
    PickedAsset asset, {
    String? path,
    required int chunkSize,
    required void Function(int completed, int total) onProgress,
    required PickCancelToken cancelToken,
  });
}

/// Optional capability for platforms that emit processed assets as soon as
/// each pick or capture item finishes, before the full result is returned.
abstract interface class PickedAssetStreamer {
  Stream<PickedAsset> get pickedAssets;
}

/// Optional capability for platforms that expose a permission-gated photo
/// library for building a custom picker UI. Implemented by Android and iOS.
abstract interface class GalleryPlatform {
  Future<GalleryPermission> galleryPermission({bool request = false});
  Future<List<GalleryAlbum>> galleryAlbums();
  Future<List<GalleryAsset>> galleryAssets({
    String? albumId,
    required int offset,
    required int limit,
    required bool allowImages,
    required bool allowVideos,
  });
  Future<PickedAsset> galleryThumbnail(
    String assetId, {
    required int maxDimension,
    required double quality,
  });
  Future<PickedAsset> galleryFile(
    String assetId,
    MediaProcessingOptions options,
  );
  Future<String> gallerySave({
    required Uint8List bytes,
    required String fileExtension,
    required String fileName,
    String? albumName,
  });
  Future<List<String>> galleryDelete(List<String> assetIds);
}

/// Optional capability for reading a media source from the system clipboard.
abstract interface class MediaClipboardReader {
  Future<MediaSource?> readClipboardMedia({String? fileName, MediaKind? kind});
}

/// Optional capability for resolving an asset release callback from a platform
/// that tracks cache ownership separately from bytes. The built-in backends
/// attach release callbacks to assets directly.
abstract interface class AssetReleaser {
  Future<void> releaseAsset(PickedAsset asset);
}
