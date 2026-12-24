/// Test helpers for `nitro_media_picker`.
///
/// Import this instead of the main barrel when you want
/// [FakeMediaPickerPlatform] to swap in via `MediaPicker(platform: ...)` or
/// `debugSetMediaPickerPlatform`.
library;

import 'dart:async';
import 'dart:typed_data';

import 'src/models.dart';
import 'src/platform.dart';

export 'src/models.dart';
export 'src/platform.dart' show MediaPickerPlatform;

/// In-memory [MediaPickerPlatform] that records every call and returns
/// configurable results.
///
/// Every capability flag defaults to `false`. Pass a
/// [MediaPickerCapabilities] with the flags the test needs. Mutate the fields
/// between calls to change behavior.
class FakeMediaPickerPlatform
    implements
        MediaPickerPlatform,
        AssetHandleResolver,
        CacheInspector,
        StreamingAssetSaver,
        MediaClipboardReader,
        PickedAssetStreamer {
  FakeMediaPickerPlatform({
    this.capabilitiesValue = MediaPickerCapabilities.none,
    this.pickResult = const PickResult.canceled(),
    this.captureResult = const PickResult.canceled(),
    this.pendingResult,
    this.hasPendingPickValue = false,
    this.thumbnailResult,
    this.clearCacheResult = 0,
    this.pruneResult = const CachePruneResult(removedFiles: 0, freedBytes: 0),
    this.saveToGalleryResult = true,
    this.cancelResult = true,
    this.processedAsset,
    this.uriError,
    this.resolvedAsset,
    this.cacheInfoValue = MediaCacheInfo.empty,
    this.cachedAssetsValue = const <CachedAssetInfo>[],
    this.clipboardMedia,
  });

  /// Returned by [capabilities].
  MediaPickerCapabilities capabilitiesValue;

  /// Returned by [pickMedia].
  PickResult pickResult;

  /// Returned by [captureMedia].
  PickResult captureResult;

  /// Returned by [takePendingResult].
  PickResult? pendingResult;

  /// Returned by [hasPendingPick].
  bool hasPendingPickValue;

  /// Returned by [videoThumbnail]. Defaults to a 3-byte stub.
  Uint8List? thumbnailResult;

  /// Returned by [clearCache].
  int clearCacheResult;

  /// Returned by [pruneCache].
  CachePruneResult pruneResult;

  /// Returned by [saveToGallery].
  bool saveToGalleryResult;

  /// Returned by [cancelActivePicker].
  bool cancelResult;

  /// Overrides the asset returned by [processFile], [processUri], or
  /// [processBytes].
  PickedAsset? processedAsset;

  /// When set, [processUri] throws this instead of returning an asset.
  Object? uriError;

  /// Returned by [openAssetHandle]. Defaults to a fake asset.
  PickedAsset? resolvedAsset;

  /// Returned by [cacheInfo].
  MediaCacheInfo cacheInfoValue;

  /// Returned by [listCachedAssets].
  List<CachedAssetInfo> cachedAssetsValue;

  /// Returned by [readClipboardMedia].
  MediaSource? clipboardMedia;

  // ── Recorded calls ──────────────────────────────────────────────────────

  int capabilitiesCalls = 0;
  PickMediaOptions? lastPickOptions;
  CaptureMediaOptions? lastCaptureOptions;
  Duration? lastPendingTimeout;
  MediaProcessingOptions? lastProcessingOptions;
  String? lastProcessFile;
  String? lastProcessUri;
  Uint8List? lastProcessedBytes;
  String? lastProcessedExtension;
  String? lastSavedPath;
  final List<PickedAsset> deletedAssets = [];
  final List<PickedAsset> galleryAssets = [];
  final List<PickedAsset> savedAssets = [];
  final List<PickedAsset> thumbnailAssets = [];
  int? lastThumbnailMaxDimension;
  int? lastThumbnailTimeMs;
  Duration? lastPruneMaxAge;
  int? lastPruneMaxBytes;
  int cancelActivePickerCalls = 0;
  final StreamController<PickProgress> _progressController =
      StreamController<PickProgress>.broadcast();
  final StreamController<PickedAsset> _pickedAssetController =
      StreamController<PickedAsset>.broadcast();

  /// Pushes a progress event to [progress] listeners.
  void emitProgress(PickProgress event) => _progressController.add(event);

  /// Pushes a live picked-asset event to [pickedAssets] listeners.
  void emitPickedAsset(PickedAsset asset) => _pickedAssetController.add(asset);

  @override
  Stream<PickedAsset> get pickedAssets => _pickedAssetController.stream;

  /// A ready-made image asset backed by a byte reader.
  static PickedAsset fakeAsset({
    String fileName = 'fake.jpg',
    MediaKind kind = MediaKind.image,
    String? path = '/tmp/fake.jpg',
    String? uri,
    String mimeType = 'image/jpeg',
    int width = 100,
    int height = 100,
    int durationMs = 0,
    Uint8List? bytes,
    Future<void> Function()? release,
  }) {
    final data = bytes ?? Uint8List.fromList([1, 2, 3]);
    return PickedAsset(
      path: path,
      uri: uri ?? (path != null ? 'file://$path' : 'blob:fake'),
      kind: kind,
      mimeType: mimeType,
      width: width,
      height: height,
      fileSize: data.length,
      fileName: fileName,
      durationMs: durationMs,
      readBytes: () async => data,
      release: release,
    );
  }

  @override
  Future<MediaPickerCapabilities> capabilities() async {
    capabilitiesCalls += 1;
    return capabilitiesValue;
  }

  @override
  Future<PickResult> pickMedia(PickMediaOptions options) async {
    lastPickOptions = options;
    return pickResult;
  }

  @override
  Future<PickResult> captureMedia(CaptureMediaOptions options) async {
    lastCaptureOptions = options;
    return captureResult;
  }

  @override
  bool get hasPendingPick => hasPendingPickValue;

  @override
  Future<PickResult?> takePendingResult(Duration timeout) async {
    lastPendingTimeout = timeout;
    final result = pendingResult;
    pendingResult = null;
    return result;
  }

  @override
  Future<int> clearCache() async => clearCacheResult;

  @override
  Future<CachePruneResult> pruneCache({Duration? maxAge, int? maxBytes}) async {
    lastPruneMaxAge = maxAge;
    lastPruneMaxBytes = maxBytes;
    return pruneResult;
  }

  @override
  Stream<PickProgress> get progress => _progressController.stream;

  @override
  Future<bool> saveToGallery(PickedAsset asset) async {
    galleryAssets.add(asset);
    return saveToGalleryResult;
  }

  @override
  Future<bool> cancelActivePicker() async {
    cancelActivePickerCalls += 1;
    return cancelResult;
  }

  @override
  Future<void> deleteAsset(PickedAsset asset) async {
    deletedAssets.add(asset);
  }

  @override
  Future<void> saveAsset(PickedAsset asset, {String? path}) async {
    savedAssets.add(asset);
    lastSavedPath = path;
  }

  @override
  Future<PickedAsset> processFile(
    String path,
    MediaProcessingOptions options,
  ) async {
    lastProcessFile = path;
    lastProcessingOptions = options;
    return processedAsset ?? fakeAsset(fileName: 'processed.jpg');
  }

  @override
  Future<PickedAsset> processUri(
    String uri,
    MediaProcessingOptions options,
  ) async {
    lastProcessUri = uri;
    lastProcessingOptions = options;
    final error = uriError;
    if (error != null) throw error;
    return processedAsset ?? fakeAsset(fileName: 'processed-uri.jpg');
  }

  @override
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension,
    MediaProcessingOptions options,
  ) async {
    lastProcessedBytes = data;
    lastProcessedExtension = fileExtension;
    lastProcessingOptions = options;
    return processedAsset ?? fakeAsset(fileName: 'processed.$fileExtension');
  }

  @override
  Future<Uint8List> videoThumbnail(
    PickedAsset asset, {
    required int maxDimension,
    required int timeMs,
  }) async {
    thumbnailAssets.add(asset);
    lastThumbnailMaxDimension = maxDimension;
    lastThumbnailTimeMs = timeMs;
    return thumbnailResult ?? Uint8List.fromList([0xFF, 0xD8, 0xFF]);
  }

  @override
  Future<PickedAsset> openAssetHandle(PickedAssetHandle handle) async {
    return resolvedAsset ?? fakeAsset(fileName: handle.fileName);
  }

  @override
  Future<MediaCacheInfo> cacheInfo() async => cacheInfoValue;

  @override
  Future<List<CachedAssetInfo>> listCachedAssets() async => cachedAssetsValue;

  @override
  Future<void> saveAssetStream(
    PickedAsset asset, {
    String? path,
    required int chunkSize,
    required void Function(int completed, int total) onProgress,
    required PickCancelToken cancelToken,
  }) async {
    if (cancelToken.isCanceled) {
      throw const MediaPickerException(
        MediaPickerErrorCode.canceled,
        'The save was canceled',
      );
    }
    onProgress(0, asset.fileSize);
    await saveAsset(asset, path: path);
    if (cancelToken.isCanceled) {
      throw const MediaPickerException(
        MediaPickerErrorCode.canceled,
        'The save was canceled',
      );
    }
    onProgress(asset.fileSize, asset.fileSize);
  }

  @override
  Future<MediaSource?> readClipboardMedia({
    String? fileName,
    MediaKind? kind,
  }) async => clipboardMedia;
}

/// [FakeMediaPickerPlatform] wrapper that also implements [GalleryPlatform].
///
/// Kept separate because [FakeMediaPickerPlatform] already records
/// save-to-gallery calls in a `galleryAssets` list, which would collide with
/// the `galleryAssets` method name.
class FakeGalleryMediaPickerPlatform
    implements MediaPickerPlatform, GalleryPlatform {
  FakeGalleryMediaPickerPlatform({
    FakeMediaPickerPlatform? base,
    this.galleryPermissionValue = GalleryPermission.notDetermined,
    this.galleryAlbumsValue = const <GalleryAlbum>[],
    this.galleryAssetsValue = const <GalleryAsset>[],
    this.gallerySavedId = 'gallery-saved-id',
    this.galleryDeleteResult = const <String>[],
    this.galleryThumbnailValue,
    this.galleryFileValue,
  }) : base = base ?? FakeMediaPickerPlatform();

  final FakeMediaPickerPlatform base;
  GalleryPermission galleryPermissionValue;
  List<GalleryAlbum> galleryAlbumsValue;
  List<GalleryAsset> galleryAssetsValue;
  String gallerySavedId;
  List<String> galleryDeleteResult;
  PickedAsset? galleryThumbnailValue;
  PickedAsset? galleryFileValue;

  bool lastGalleryPermissionRequest = false;
  String? lastGalleryAlbumId;
  int? lastGalleryOffset;
  int? lastGalleryLimit;
  bool? lastGalleryAllowImages;
  bool? lastGalleryAllowVideos;
  String? lastGalleryThumbnailAssetId;
  int? lastGalleryThumbnailMaxDimension;
  double? lastGalleryThumbnailQuality;
  String? lastGalleryFileAssetId;
  MediaProcessingOptions? lastGalleryFileOptions;
  Uint8List? lastGallerySavedBytes;
  String? lastGallerySavedExtension;
  String? lastGallerySavedFileName;
  String? lastGallerySavedAlbumName;
  List<String>? lastGalleryDeleteIds;

  @override
  Future<MediaPickerCapabilities> capabilities() => base.capabilities();

  @override
  Future<PickResult> pickMedia(PickMediaOptions options) =>
      base.pickMedia(options);

  @override
  Future<PickResult> captureMedia(CaptureMediaOptions options) =>
      base.captureMedia(options);

  @override
  bool get hasPendingPick => base.hasPendingPick;

  @override
  Future<PickResult?> takePendingResult(Duration timeout) =>
      base.takePendingResult(timeout);

  @override
  Future<int> clearCache() => base.clearCache();

  @override
  Future<CachePruneResult> pruneCache({Duration? maxAge, int? maxBytes}) =>
      base.pruneCache(maxAge: maxAge, maxBytes: maxBytes);

  @override
  Future<void> deleteAsset(PickedAsset asset) => base.deleteAsset(asset);

  @override
  Future<bool> saveToGallery(PickedAsset asset) => base.saveToGallery(asset);

  @override
  Future<bool> cancelActivePicker() => base.cancelActivePicker();

  @override
  Stream<PickProgress> get progress => base.progress;

  @override
  Future<void> saveAsset(PickedAsset asset, {String? path}) =>
      base.saveAsset(asset, path: path);

  @override
  Future<PickedAsset> processFile(
    String path,
    MediaProcessingOptions options,
  ) => base.processFile(path, options);

  @override
  Future<PickedAsset> processUri(String uri, MediaProcessingOptions options) =>
      base.processUri(uri, options);

  @override
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension,
    MediaProcessingOptions options,
  ) => base.processBytes(data, fileExtension, options);

  @override
  Future<Uint8List> videoThumbnail(
    PickedAsset asset, {
    required int maxDimension,
    required int timeMs,
  }) => base.videoThumbnail(asset, maxDimension: maxDimension, timeMs: timeMs);

  @override
  Future<GalleryPermission> galleryPermission({bool request = false}) async {
    lastGalleryPermissionRequest = request;
    return galleryPermissionValue;
  }

  @override
  Future<List<GalleryAlbum>> galleryAlbums() async => galleryAlbumsValue;

  @override
  Future<List<GalleryAsset>> galleryAssets({
    String? albumId,
    required int offset,
    required int limit,
    required bool allowImages,
    required bool allowVideos,
  }) async {
    lastGalleryAlbumId = albumId;
    lastGalleryOffset = offset;
    lastGalleryLimit = limit;
    lastGalleryAllowImages = allowImages;
    lastGalleryAllowVideos = allowVideos;
    final filtered =
        galleryAssetsValue.where((a) {
          if (a.kind == MediaKind.image) return allowImages;
          return allowVideos;
        }).toList();
    if (offset >= filtered.length) return const <GalleryAsset>[];
    final end = (offset + limit).clamp(0, filtered.length);
    return filtered.sublist(offset, end);
  }

  @override
  Future<PickedAsset> galleryThumbnail(
    String assetId, {
    required int maxDimension,
    required double quality,
  }) async {
    lastGalleryThumbnailAssetId = assetId;
    lastGalleryThumbnailMaxDimension = maxDimension;
    lastGalleryThumbnailQuality = quality;
    return galleryThumbnailValue ??
        FakeMediaPickerPlatform.fakeAsset(fileName: 'thumb.jpg');
  }

  @override
  Future<PickedAsset> galleryFile(
    String assetId,
    MediaProcessingOptions options,
  ) async {
    lastGalleryFileAssetId = assetId;
    lastGalleryFileOptions = options;
    return galleryFileValue ??
        base.processedAsset ??
        FakeMediaPickerPlatform.fakeAsset(fileName: 'gallery.jpg');
  }

  @override
  Future<String> gallerySave({
    required Uint8List bytes,
    required String fileExtension,
    required String fileName,
    String? albumName,
  }) async {
    lastGallerySavedBytes = bytes;
    lastGallerySavedExtension = fileExtension;
    lastGallerySavedFileName = fileName;
    lastGallerySavedAlbumName = albumName;
    return gallerySavedId;
  }

  @override
  Future<List<String>> galleryDelete(List<String> assetIds) async {
    lastGalleryDeleteIds = List.of(assetIds);
    return galleryDeleteResult;
  }
}
