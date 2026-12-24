import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:nitro/nitro.dart' show HybridException;

import 'models.dart';
import 'nitro_media_picker.native.dart';
import 'platform.dart';

/// Creates the Nitro FFI backend. Used on Android, iOS, macOS, Windows, Linux.
MediaPickerPlatform createPlatform() => const NativeMediaPickerPlatform();

NativeMediaKind _kind(MediaKind k) =>
    k == MediaKind.video ? NativeMediaKind.video : NativeMediaKind.image;

NativeOutputFormat _format(OutputFormat f) => switch (f) {
  OutputFormat.jpeg => NativeOutputFormat.jpeg,
  OutputFormat.png => NativeOutputFormat.png,
  OutputFormat.heic => NativeOutputFormat.heic,
  OutputFormat.webp => NativeOutputFormat.webp,
  OutputFormat.original => NativeOutputFormat.original,
};

NativeCameraDevice _camera(CameraDevice c) =>
    c == CameraDevice.front
        ? NativeCameraDevice.front
        : NativeCameraDevice.back;

NativePickerOptions _pickerOptions(PickMediaOptions o) {
  final p = o.processing;
  return NativePickerOptions(
    allowImages: o.allowsImages,
    allowVideos: o.allowsVideos,
    selectionLimit: o.selectionLimit ?? 0,
    orderedSelection: o.orderedSelection,
    maxWidth: p.effectiveMaxWidth ?? 0,
    maxHeight: p.effectiveMaxHeight ?? 0,
    quality: p.quality,
    format: _format(p.format),
    includeExif: p.includeExif,
    maxVideoDurationMs: p.maxVideoDuration?.inMilliseconds ?? 0,
    fitMode: p.fit == ImageFit.cover ? 1 : 0,
    aspectRatio: p.aspectRatio ?? 0,
    hasCrop: p.crop != null,
    cropLeft: p.crop?.left ?? 0,
    cropTop: p.crop?.top ?? 0,
    cropRight: p.crop?.right ?? 1,
    cropBottom: p.crop?.bottom ?? 1,
    stripMetadata: p.stripMetadata,
    preserveAnimation: p.preserveAnimation,
  );
}

NativePickerOptions _processingOptions(
  MediaProcessingOptions p,
  MediaKind kind,
) => NativePickerOptions(
  allowImages: kind == MediaKind.image,
  allowVideos: kind == MediaKind.video,
  selectionLimit: 1,
  orderedSelection: false,
  maxWidth: p.effectiveMaxWidth ?? 0,
  maxHeight: p.effectiveMaxHeight ?? 0,
  quality: p.quality,
  format: _format(p.format),
  includeExif: p.includeExif,
  maxVideoDurationMs: p.maxVideoDuration?.inMilliseconds ?? 0,
  fitMode: p.fit == ImageFit.cover ? 1 : 0,
  aspectRatio: p.aspectRatio ?? 0,
  hasCrop: p.crop != null,
  cropLeft: p.crop?.left ?? 0,
  cropTop: p.crop?.top ?? 0,
  cropRight: p.crop?.right ?? 1,
  cropBottom: p.crop?.bottom ?? 1,
  stripMetadata: p.stripMetadata,
  preserveAnimation: p.preserveAnimation,
);

NativePickerOptions _galleryOptions(MediaProcessingOptions p) =>
    NativePickerOptions(
      allowImages: true,
      allowVideos: true,
      selectionLimit: 1,
      orderedSelection: false,
      maxWidth: p.effectiveMaxWidth ?? 0,
      maxHeight: p.effectiveMaxHeight ?? 0,
      quality: p.quality,
      format: _format(p.format),
      includeExif: p.includeExif,
      maxVideoDurationMs: p.maxVideoDuration?.inMilliseconds ?? 0,
      fitMode: p.fit == ImageFit.cover ? 1 : 0,
      aspectRatio: p.aspectRatio ?? 0,
      hasCrop: p.crop != null,
      cropLeft: p.crop?.left ?? 0,
      cropTop: p.crop?.top ?? 0,
      cropRight: p.crop?.right ?? 1,
      cropBottom: p.crop?.bottom ?? 1,
      stripMetadata: p.stripMetadata,
      preserveAnimation: p.preserveAnimation,
    );

NativeCaptureOptions _captureOptions(CaptureMediaOptions o) {
  final p = o.processing;
  return NativeCaptureOptions(
    kind: _kind(o.kind),
    camera: _camera(o.camera),
    maxDurationSeconds: o.maxDuration?.inSeconds ?? 0,
    maxWidth: p.effectiveMaxWidth ?? 0,
    maxHeight: p.effectiveMaxHeight ?? 0,
    quality: p.quality,
    format: _format(p.format),
    includeExif: p.includeExif,
    maxVideoDurationMs: p.maxVideoDuration?.inMilliseconds ?? 0,
    fitMode: p.fit == ImageFit.cover ? 1 : 0,
    aspectRatio: p.aspectRatio ?? 0,
    hasCrop: p.crop != null,
    cropLeft: p.crop?.left ?? 0,
    cropTop: p.crop?.top ?? 0,
    cropRight: p.crop?.right ?? 1,
    cropBottom: p.crop?.bottom ?? 1,
    stripMetadata: p.stripMetadata,
    preserveAnimation: p.preserveAnimation,
  );
}

MediaKind _publicKind(NativeMediaKind k) =>
    k == NativeMediaKind.video ? MediaKind.video : MediaKind.image;

final _codePrefix = RegExp(r'^\s*(E_[A-Z_]+)\s*:\s*');
final _codeInMessage = RegExp(r'\b(E_[A-Z_]+)\s*:\s*([\s\S]*)$');
final _exactCode = RegExp(r'^E_[A-Z_]+$');

MediaPickerException _mapError(Object error) {
  if (error is MediaPickerException) return error;
  if (error is HybridException) {
    final name = error.name;
    final message = error.message;
    if (_exactCode.hasMatch(name)) {
      return MediaPickerException(
        name,
        message.replaceFirst(_codePrefix, ''),
        cause: error,
      );
    }
    final match =
        _codeInMessage.firstMatch(message) ??
        _codeInMessage.firstMatch('$name: $message');
    if (match != null) {
      return MediaPickerException(
        match.group(1)!,
        match.group(2)!.trim(),
        cause: error,
      );
    }
    return MediaPickerException(
      MediaPickerErrorCode.unknown,
      message.isEmpty ? error.toString() : message,
      cause: error,
    );
  }
  final text = error.toString();
  final match = _codeInMessage.firstMatch(text);
  if (match != null) {
    return MediaPickerException(
      match.group(1)!,
      match.group(2)!.trim(),
      cause: error,
    );
  }
  return MediaPickerException(MediaPickerErrorCode.unknown, text, cause: error);
}

PickedAsset _asset(PickedMedia m) {
  ExifMetadata? exif;
  if (m.exifJson.isNotEmpty) {
    try {
      final decoded = jsonDecode(m.exifJson);
      if (decoded is Map) {
        exif = ExifMetadata.fromMap(decoded.cast<String, dynamic>());
      }
    } catch (_) {
      // Malformed metadata is never fatal for a pick.
    }
  }
  final file = m.path.isEmpty ? null : File(m.path);
  return PickedAsset(
    path: file?.path,
    uri: m.uri,
    kind: _publicKind(m.kind),
    mimeType: m.mimeType,
    width: m.width,
    height: m.height,
    fileSize: m.fileSize,
    fileName: m.fileName,
    durationMs: m.durationMs,
    assetId: m.assetId.isEmpty ? null : m.assetId,
    exif: exif,
    readBytes: file?.readAsBytes,
    openRead:
        file == null
            ? null
            : ({int? start, int? end, required int chunkSize}) =>
                _fileChunks(file, start: start, end: end),
    release:
        file == null
            ? null
            : () async {
              try {
                if (await file.exists()) await file.delete();
              } on FileSystemException {
                // Releasing an already-deleted asset is a no-op.
              }
            },
  );
}

Stream<Uint8List> _fileChunks(File file, {int? start, int? end}) async* {
  await for (final chunk in file.openRead(start, end)) {
    yield chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
  }
}

PickResult _result(List<PickedMedia> media) =>
    media.isEmpty
        ? const PickResult.canceled()
        : PickResult.picked(media.map(_asset).toList(growable: false));

GalleryPermission _galleryPermission(NativeGalleryPermission permission) =>
    switch (permission) {
      NativeGalleryPermission.notDetermined => GalleryPermission.notDetermined,
      NativeGalleryPermission.denied => GalleryPermission.denied,
      NativeGalleryPermission.restricted => GalleryPermission.restricted,
      NativeGalleryPermission.limited => GalleryPermission.limited,
      NativeGalleryPermission.granted => GalleryPermission.granted,
    };

GalleryAlbum _galleryAlbum(NativeGalleryAlbum album) => GalleryAlbum(
  id: album.id.isEmpty ? null : album.id,
  name: album.name,
  assetCount: album.assetCount,
  coverAssetId: album.coverAssetId.isEmpty ? null : album.coverAssetId,
);

GalleryAsset _galleryAsset(NativeGalleryAsset asset) => GalleryAsset(
  id: asset.id,
  kind: _publicKind(asset.kind),
  fileName: asset.fileName,
  mimeType: asset.mimeType,
  width: asset.width,
  height: asset.height,
  durationMs: asset.durationMs,
  sizeBytes: asset.sizeBytes,
  createdAt:
      asset.createdAtMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(asset.createdAtMs)
          : null,
);

Future<T> _guard<T>(Future<T> Function() run) async {
  try {
    return await run();
  } catch (e) {
    throw _mapError(e);
  }
}

String _pathFromUri(String uri) {
  final parsed = Uri.tryParse(uri);
  if (parsed == null) {
    throw MediaPickerException(
      MediaPickerErrorCode.unsupportedOperation,
      'Invalid URI: $uri',
    );
  }
  if (parsed.scheme == 'file') return parsed.toFilePath();
  if (parsed.scheme.isEmpty) return uri;
  throw MediaPickerException(
    MediaPickerErrorCode.unsupportedOperation,
    'Unsupported URI scheme "${parsed.scheme}" on native platforms; '
    'pass a file path or file:// URI',
  );
}

class NativeMediaPickerPlatform
    implements
        MediaPickerPlatform,
        AssetHandleResolver,
        CacheInspector,
        StreamingAssetSaver,
        PickedAssetStreamer,
        GalleryPlatform {
  const NativeMediaPickerPlatform();

  @override
  Future<MediaPickerCapabilities> capabilities() => _guard(() async {
    final c = await NitroMediaPicker.instance.capabilities();
    return MediaPickerCapabilities(
      platform: Platform.operatingSystem,
      canPick: c.canPick,
      canCapture: c.canCapture,
      supportsVideo: c.supportsVideo,
      supportsMultiSelect: c.supportsMultiSelect,
      supportsOrderedSelection: c.supportsOrderedSelection,
      supportsHeicOutput: c.supportsHeicOutput,
      supportsWebpOutput: c.supportsWebpOutput,
      supportsVideoThumbnails: c.supportsVideoThumbnails,
      supportsVideoTrimming: c.supportsVideoTrimming,
      supportsPendingResult: c.supportsPendingResult,
      supportsExif: c.supportsExif,
      supportsExifWrite: c.supportsExifWrite,
      supportsSaveToGallery: c.supportsSaveToGallery,
      supportsGallery: c.supportsGallery,
      supportsAlbums: c.supportsAlbums,
      supportsGallerySave: c.supportsGallerySave,
      supportsGalleryDelete: c.supportsGalleryDelete,
      supportsLimitedAccess: c.supportsLimitedAccess,
    );
  });

  @override
  Future<PickResult> pickMedia(PickMediaOptions options) => _guard(() async {
    final result = await NitroMediaPicker.instance.pickMedia(
      _pickerOptions(options),
    );
    return _result(result);
  });

  @override
  Future<PickResult> captureMedia(CaptureMediaOptions options) =>
      _guard(() async {
        final result = await NitroMediaPicker.instance.captureMedia(
          _captureOptions(options),
        );
        return _result(result);
      });

  @override
  bool get hasPendingPick {
    try {
      return NitroMediaPicker.instance.hasPendingRequest();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<PickResult?> takePendingResult(Duration timeout) => _guard(() async {
    final media = await NitroMediaPicker.instance.getPendingResult(
      timeout.inMilliseconds,
    );
    if (media.isNotEmpty) return _result(media);
    // Nothing came back. If the request is still persisted the picker is
    // open (timeout expired); otherwise the user canceled it.
    return hasPendingPick ? null : const PickResult.canceled();
  });

  @override
  Future<int> clearCache() =>
      _guard(() => NitroMediaPicker.instance.clearCache());

  @override
  Future<MediaCacheInfo> cacheInfo() async {
    final assets = await listCachedAssets();
    if (assets.isEmpty) return MediaCacheInfo.empty;
    return MediaCacheInfo(
      fileCount: assets.length,
      totalBytes: assets.fold<int>(0, (sum, a) => sum + a.sizeBytes),
      oldest: assets.first.modified,
      newest: assets.last.modified,
    );
  }

  @override
  Future<List<CachedAssetInfo>> listCachedAssets() => _guard(() async {
    final dirPath = await NitroMediaPicker.instance.cacheDirectory();
    if (dirPath.isEmpty) return const <CachedAssetInfo>[];
    final dir = Directory(dirPath);
    if (!await dir.exists()) return const <CachedAssetInfo>[];
    final out = <CachedAssetInfo>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      try {
        final stat = await entity.stat();
        final path = entity.path;
        out.add(
          CachedAssetInfo(
            path: path,
            uri: Uri.file(path).toString(),
            fileName: path.split(Platform.pathSeparator).last,
            sizeBytes: stat.size,
            created: stat.modified,
            modified: stat.modified,
          ),
        );
      } on FileSystemException {
        // A file pruned while listing is skipped.
      }
    }
    out.sort((a, b) => a.modified.compareTo(b.modified));
    return out;
  });

  @override
  Future<PickedAsset> openAssetHandle(PickedAssetHandle handle) =>
      _guard(() async {
        final path = handle.path;
        if (path == null || path.isEmpty) {
          throw MediaPickerException(
            MediaPickerErrorCode.unsupportedOperation,
            'Native asset handles need a cached file path',
            operation: MediaPickerErrorOperation.openHandle,
            details: {'uri': handle.uri},
          );
        }
        final file = File(path);
        if (!await file.exists()) {
          throw MediaPickerException(
            MediaPickerErrorCode.processingFailed,
            'The cached asset file no longer exists',
            operation: MediaPickerErrorOperation.openHandle,
            details: {'path': path},
          );
        }
        return PickedAsset(
          path: path,
          uri: handle.uri,
          kind: handle.kind,
          mimeType: handle.mimeType,
          width: handle.width,
          height: handle.height,
          fileSize: handle.fileSize,
          fileName: handle.fileName,
          durationMs: handle.durationMs,
          assetId: handle.assetId,
          readBytes: file.readAsBytes,
          openRead:
              ({int? start, int? end, required int chunkSize}) =>
                  _fileChunks(file, start: start, end: end),
          release: () async {
            try {
              if (await file.exists()) await file.delete();
            } on FileSystemException {
              // Already gone.
            }
          },
        );
      });

  @override
  Future<CachePruneResult> pruneCache({Duration? maxAge, int? maxBytes}) =>
      _guard(() async {
        final result = await NitroMediaPicker.instance.pruneCache(
          maxAge?.inMilliseconds ?? 0,
          // Native uses -1 for "no byte limit"; 0 is a real cap (remove all).
          maxBytes ?? -1,
        );
        return CachePruneResult(
          removedFiles: result.removedFiles,
          freedBytes: result.freedBytes,
        );
      });

  @override
  Future<bool> saveToGallery(PickedAsset asset) => _guard(() async {
    final path = asset.path;
    if (path == null) {
      throw const MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'This asset has no local file path',
      );
    }
    return NitroMediaPicker.instance.saveToGallery(path);
  });

  @override
  Future<bool> cancelActivePicker() =>
      _guard(() => NitroMediaPicker.instance.cancelActivePicker());

  @override
  Stream<PickProgress> get progress =>
      NitroMediaPicker.instance.onProgress().map(
        (p) => PickProgress(
          stage: PickStage.fromRaw(p.stage.toInt()),
          completed: p.completed.toInt(),
          total: p.total.toInt(),
        ),
      );

  @override
  Stream<PickedAsset> get pickedAssets =>
      NitroMediaPicker.instance.onPickedAsset().map(_asset);

  @override
  Future<void> deleteAsset(PickedAsset asset) async {
    final path = asset.path;
    if (path == null) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Already gone or not deletable; deletion is best effort.
    }
  }

  @override
  Future<void> saveAsset(PickedAsset asset, {String? path}) async {
    if (path == null || path.isEmpty) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'path is required to save an asset on native platforms',
      );
    }
    final source = asset.path;
    if (source == null) {
      throw const MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'This asset has no local file path',
      );
    }
    final src = File(source);
    if (!await src.exists()) {
      throw const MediaPickerException(
        MediaPickerErrorCode.processingFailed,
        'The asset file no longer exists',
      );
    }
    final dest = File(path);
    if (src.absolute.path == dest.absolute.path) return;
    await dest.parent.create(recursive: true);
    await src.copy(path);
  }

  @override
  Future<void> saveAssetStream(
    PickedAsset asset, {
    String? path,
    required int chunkSize,
    required void Function(int completed, int total) onProgress,
    required PickCancelToken cancelToken,
  }) async {
    if (path == null || path.isEmpty) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'path is required to save an asset on native platforms',
        operation: MediaPickerErrorOperation.saveAsset,
      );
    }
    if (chunkSize <= 0) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'chunkSize must be greater than zero',
        operation: MediaPickerErrorOperation.saveAsset,
      );
    }
    if (cancelToken.isCanceled) {
      throw const MediaPickerException(
        MediaPickerErrorCode.canceled,
        'The save was canceled before it started',
        operation: MediaPickerErrorOperation.saveAsset,
      );
    }
    final dest = File(path);
    final source = asset.path;
    if (source != null && File(source).absolute.path == dest.absolute.path) {
      onProgress(asset.fileSize, asset.fileSize);
      return;
    }
    await dest.parent.create(recursive: true);
    final temp = File(
      '$path.part.$pid.${DateTime.now().microsecondsSinceEpoch}',
    );
    final raf = await temp.open(mode: FileMode.writeOnly);
    var written = 0;
    final total = asset.fileSize;
    try {
      onProgress(0, total);
      await for (final chunk in asset.openRead(chunkSize: chunkSize)) {
        if (cancelToken.isCanceled) {
          throw const MediaPickerException(
            MediaPickerErrorCode.canceled,
            'The save was canceled',
            operation: MediaPickerErrorOperation.saveAsset,
          );
        }
        await raf.writeFrom(chunk);
        written += chunk.length;
        onProgress(written, total);
      }
      await raf.flush();
      await raf.close();
      if (cancelToken.isCanceled) {
        throw const MediaPickerException(
          MediaPickerErrorCode.canceled,
          'The save was canceled',
          operation: MediaPickerErrorOperation.saveAsset,
        );
      }
      if (await dest.exists()) await dest.delete();
      await temp.rename(dest.path);
    } catch (e) {
      try {
        await raf.close();
      } catch (_) {}
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      if (e is MediaPickerException) rethrow;
      throw MediaPickerException(
        MediaPickerErrorCode.processingFailed,
        'Could not save asset: $e',
        cause: e,
        operation: MediaPickerErrorOperation.saveAsset,
        details: {'path': path},
      );
    }
  }

  @override
  Future<PickedAsset> processFile(
    String path,
    MediaProcessingOptions options,
  ) => _guard(() async {
    final asset = await NitroMediaPicker.instance.processFile(
      path,
      _processingOptions(options, MediaKind.image),
    );
    return _asset(asset);
  });

  @override
  Future<PickedAsset> processUri(String uri, MediaProcessingOptions options) =>
      processFile(_pathFromUri(uri), options);

  @override
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension,
    MediaProcessingOptions options,
  ) => _guard(() async {
    final asset = await NitroMediaPicker.instance.processEncodedImage(
      data,
      fileExtension,
      _processingOptions(options, MediaKind.image),
    );
    return _asset(asset);
  });

  @override
  Future<Uint8List> videoThumbnail(
    PickedAsset asset, {
    required int maxDimension,
    required int timeMs,
  }) => _guard(() async {
    final path = asset.path;
    if (path == null) {
      throw const MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'This video asset has no local file path',
      );
    }
    final thumb = await NitroMediaPicker.instance.videoThumbnail(
      path,
      timeMs,
      maxDimension,
    );
    final file = File(thumb.path);
    try {
      return await file.readAsBytes();
    } finally {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // Thumbnail cleanup is best effort.
      }
    }
  });

  @override
  Future<GalleryPermission> galleryPermission({bool request = false}) =>
      _guard(() async {
        final permission = await NitroMediaPicker.instance.galleryPermission(
          request,
        );
        return _galleryPermission(permission);
      });

  @override
  Future<List<GalleryAlbum>> galleryAlbums() => _guard(() async {
    final albums = await NitroMediaPicker.instance.galleryAlbums();
    return albums.map(_galleryAlbum).toList(growable: false);
  });

  @override
  Future<List<GalleryAsset>> galleryAssets({
    String? albumId,
    required int offset,
    required int limit,
    required bool allowImages,
    required bool allowVideos,
  }) => _guard(() async {
    final assets = await NitroMediaPicker.instance.galleryAssets(
      albumId ?? '',
      offset,
      limit,
      allowImages,
      allowVideos,
    );
    return assets.map(_galleryAsset).toList(growable: false);
  });

  @override
  Future<PickedAsset> galleryThumbnail(
    String assetId, {
    required int maxDimension,
    required double quality,
  }) => _guard(() async {
    final asset = await NitroMediaPicker.instance.galleryThumbnail(
      assetId,
      maxDimension,
      quality,
    );
    return _asset(asset);
  });

  @override
  Future<PickedAsset> galleryFile(
    String assetId,
    MediaProcessingOptions options,
  ) => _guard(() async {
    final asset = await NitroMediaPicker.instance.galleryFile(
      assetId,
      _galleryOptions(options),
    );
    return _asset(asset);
  });

  @override
  Future<String> gallerySave({
    required Uint8List bytes,
    required String fileExtension,
    required String fileName,
    String? albumName,
  }) => _guard(
    () => NitroMediaPicker.instance.gallerySave(
      bytes,
      fileExtension,
      fileName,
      albumName ?? '',
    ),
  );

  @override
  Future<List<String>> galleryDelete(List<String> assetIds) =>
      _guard(() => NitroMediaPicker.instance.galleryDelete(assetIds));
}
