import 'dart:typed_data';

import 'media_picker.dart';
import 'platform.dart';

/// Photo-library gallery API. Import `package:nitro_media_picker/gallery.dart`.
extension GalleryMediaPicker on MediaPicker {
  /// Returns the current photo-library permission state. Pass `request: true`
  /// to show the system permission dialog when the state is
  /// [GalleryPermission.notDetermined].
  Future<GalleryPermission> galleryPermission({bool request = false}) =>
      _galleryCall(MediaPickerErrorCode.galleryUnavailable, () async {
        await _requireGallery();
        final gallery = _galleryPlatform(platform);
        if (gallery == null) {
          throw const MediaPickerException(
            MediaPickerErrorCode.galleryUnavailable,
            'Photo library gallery access is not implemented by this backend',
          );
        }
        return gallery.galleryPermission(request: request);
      });

  /// Lists albums with asset counts and cover identifiers. The first album is
  /// the synthetic all-assets album (`id == null`).
  Future<List<GalleryAlbum>> galleryAlbums() =>
      _galleryCall(MediaPickerErrorCode.galleryUnavailable, () async {
        final caps = await _requireGallery();
        if (!caps.supportsAlbums) {
          throw MediaPickerException(
            MediaPickerErrorCode.unsupportedOperation,
            'Gallery albums are not supported on ${caps.platform}',
          );
        }
        return _galleryPlatform(platform)!.galleryAlbums();
      });

  /// Reads one page of assets, newest first.
  ///
  /// [offset] is zero-based, [limit] is the page size, and [kinds] filters to
  /// images, videos or both (default). [albumId] limits the page to one album
  /// from [galleryAlbums]; `null` reads all assets.
  Future<List<GalleryAsset>> galleryAssets({
    String? albumId,
    int offset = 0,
    int limit = 60,
    List<MediaKind>? kinds,
  }) => _galleryCall(MediaPickerErrorCode.galleryUnavailable, () async {
    if (offset < 0) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'offset must be zero or greater',
      );
    }
    if (limit < 1) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'limit must be at least 1',
      );
    }
    if (kinds != null && kinds.isEmpty) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'kinds must contain at least one kind when provided',
      );
    }
    await _requireGallery();
    final allowImages = kinds == null || kinds.contains(MediaKind.image);
    final allowVideos = kinds == null || kinds.contains(MediaKind.video);
    final normalizedAlbum =
        (albumId == null || albumId.isEmpty) ? null : albumId;
    return _galleryPlatform(platform)!.galleryAssets(
      albumId: normalizedAlbum,
      offset: offset,
      limit: limit,
      allowImages: allowImages,
      allowVideos: allowVideos,
    );
  });

  /// Generates a small JPEG thumbnail for [assetId] at most [maxDimension]
  /// pixels on its longest side and returns a cached [PickedAsset].
  ///
  /// Its [PickedAsset.path] is ready for `Image.file`, and its
  /// [PickedAsset.fileSize] is small enough for a grid.
  Future<PickedAsset> galleryThumbnail(
    String assetId, {
    int maxDimension = 256,
    double quality = 0.8,
  }) => _galleryCall(MediaPickerErrorCode.galleryUnavailable, () async {
    if (assetId.isEmpty) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'assetId must not be empty',
      );
    }
    if (maxDimension < 1) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'maxDimension must be at least 1',
      );
    }
    if (quality.isNaN || quality < 0 || quality > 1) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'quality must be between 0 and 1',
      );
    }
    await _requireGallery();
    return _galleryPlatform(
      platform,
    )!.galleryThumbnail(assetId, maxDimension: maxDimension, quality: quality);
  });

  /// Fetches the original bytes for [assetId] into the cache and runs them
  /// through [options]. On iOS this downloads iCloud-hosted originals.
  Future<PickedAsset> galleryFile(
    String assetId, [
    MediaProcessingOptions options = MediaProcessingOptions.none,
  ]) => _galleryCall(MediaPickerErrorCode.galleryUnavailable, () async {
    if (assetId.isEmpty) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'assetId must not be empty',
      );
    }
    final validated = validateProcessingOptions(options);
    final caps = await _requireGallery();
    _requireFormat(caps, validated.format);
    _requireVideoTrimming(caps, validated);
    return _galleryPlatform(platform)!.galleryFile(assetId, validated);
  });

  /// Saves a [PickedAsset] or encoded [Uint8List] into the photo library.
  ///
  /// For bytes, pass [fileExtension] or a [fileName] with an extension.
  /// [albumName] files the media in a named album, creating it when missing.
  /// Returns the new asset identifier.
  Future<String> gallerySave(
    Object assetOrBytes, {
    String? albumName,
    String? fileName,
    String? fileExtension,
  }) => _galleryCall(MediaPickerErrorCode.galleryUnavailable, () async {
    final Uint8List bytes;
    String? derivedName;
    String? derivedExt;
    if (assetOrBytes is PickedAsset) {
      bytes = await assetOrBytes.readBytes();
      derivedName = assetOrBytes.fileName;
      derivedExt =
          assetOrBytes.extension.isNotEmpty
              ? assetOrBytes.extension
              : _extensionForMime(assetOrBytes.mimeType);
    } else if (assetOrBytes is Uint8List) {
      bytes = assetOrBytes;
    } else {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'gallerySave accepts a PickedAsset or Uint8List',
      );
    }
    if (bytes.isEmpty) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'Cannot save empty media bytes',
      );
    }
    final name =
        (fileName != null && fileName.isNotEmpty) ? fileName : derivedName;
    var ext = (fileExtension ?? derivedExt ?? '').trim().toLowerCase();
    if (ext.startsWith('.')) ext = ext.substring(1);
    if (ext.isEmpty && name != null) {
      final dot = name.lastIndexOf('.');
      if (dot >= 0 && dot < name.length - 1) {
        ext = name.substring(dot + 1).toLowerCase();
      }
    }
    if (ext.isEmpty) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'fileExtension or fileName with an extension is required '
        'to save bytes to the gallery',
      );
    }
    final resolvedName =
        (name != null && name.isNotEmpty) ? name : 'media.$ext';
    final finalName =
        resolvedName.contains('.') ? resolvedName : '$resolvedName.$ext';
    final trimmedAlbum =
        (albumName != null && albumName.trim().isNotEmpty)
            ? albumName.trim()
            : null;
    final caps = await _requireGallery();
    _requireGallerySave(caps);
    return _galleryPlatform(platform)!.gallerySave(
      bytes: bytes,
      fileExtension: ext,
      fileName: finalName,
      albumName: trimmedAlbum,
    );
  });

  /// Deletes assets by identifier and returns the identifiers that were
  /// actually removed. A declined system confirmation returns an empty list.
  Future<List<String>> galleryDelete(List<String> assetIds) =>
      _galleryCall(MediaPickerErrorCode.galleryUnavailable, () async {
        if (assetIds.isEmpty) return const <String>[];
        final caps = await _requireGallery();
        if (!caps.supportsGalleryDelete) {
          throw MediaPickerException(
            MediaPickerErrorCode.unsupportedOperation,
            'Gallery deletion is not supported on ${caps.platform}',
          );
        }
        final ids = assetIds.where((id) => id.isNotEmpty).toList();
        if (ids.isEmpty) return const <String>[];
        return _galleryPlatform(platform)!.galleryDelete(ids);
      });

  Future<MediaPickerCapabilities> _requireGallery() async {
    final caps = await capabilities;
    if (!caps.supportsGallery) {
      throw MediaPickerException(
        MediaPickerErrorCode.galleryUnavailable,
        'Photo library gallery access is not supported on ${caps.platform}',
      );
    }
    if (platform is! GalleryPlatform) {
      throw MediaPickerException(
        MediaPickerErrorCode.galleryUnavailable,
        'Photo library gallery access is not implemented by this backend',
      );
    }
    return caps;
  }

  GalleryPlatform? _galleryPlatform(MediaPickerPlatform backend) =>
      backend is GalleryPlatform ? backend as GalleryPlatform : null;

  void _requireGallerySave(MediaPickerCapabilities caps) {
    if (!caps.supportsGallerySave) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'Saving to the photo library is not supported on ${caps.platform}',
      );
    }
  }

  void _requireFormat(MediaPickerCapabilities caps, OutputFormat format) {
    if (format == OutputFormat.heic && !caps.supportsHeicOutput) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedFormat,
        'HEIC output is not supported on ${caps.platform}; '
        'use OutputFormat.jpeg, png or original',
      );
    }
    if (format == OutputFormat.webp && !caps.supportsWebpOutput) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedFormat,
        'WebP output is not supported on ${caps.platform}; '
        'use OutputFormat.jpeg, png or original',
      );
    }
  }

  void _requireVideoTrimming(
    MediaPickerCapabilities caps,
    MediaProcessingOptions processing,
  ) {
    if (processing.maxVideoDuration != null && !caps.supportsVideoTrimming) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'Video trimming is not supported on ${caps.platform}',
      );
    }
  }

  Future<T> _galleryCall<T>(
    String fallbackCode,
    Future<T> Function() run,
  ) async {
    try {
      return await run();
    } on MediaPickerException catch (e) {
      throw e.withOperation(MediaPickerErrorOperation.gallery);
    } catch (e, st) {
      Error.throwWithStackTrace(
        MediaPickerException(
          fallbackCode,
          e.toString(),
          cause: e,
          operation: MediaPickerErrorOperation.gallery,
        ),
        st,
      );
    }
  }
}

String _extensionForMime(String mime) {
  switch (mime.toLowerCase()) {
    case 'image/jpeg':
    case 'image/jpg':
      return 'jpg';
    case 'image/png':
      return 'png';
    case 'image/heic':
    case 'image/heif':
      return 'heic';
    case 'image/webp':
      return 'webp';
    case 'image/gif':
      return 'gif';
    case 'video/mp4':
      return 'mp4';
    case 'video/quicktime':
      return 'mov';
    case 'video/webm':
      return 'webm';
    default:
      return '';
  }
}

/// Current photo-library permission state.
Future<GalleryPermission> galleryPermission({bool request = false}) =>
    MediaPicker.instance.galleryPermission(request: request);

/// Lists albums with counts and covers. See [GalleryMediaPicker.galleryAlbums].
Future<List<GalleryAlbum>> galleryAlbums() =>
    MediaPicker.instance.galleryAlbums();

/// Reads one newest-first page of assets. See
/// [GalleryMediaPicker.galleryAssets].
Future<List<GalleryAsset>> galleryAssets({
  String? albumId,
  int offset = 0,
  int limit = 60,
  List<MediaKind>? kinds,
}) => MediaPicker.instance.galleryAssets(
  albumId: albumId,
  offset: offset,
  limit: limit,
  kinds: kinds,
);

/// Generates a small cached JPEG thumbnail path. See
/// [GalleryMediaPicker.galleryThumbnail].
Future<PickedAsset> galleryThumbnail(
  String assetId, {
  int maxDimension = 256,
  double quality = 0.8,
}) => MediaPicker.instance.galleryThumbnail(
  assetId,
  maxDimension: maxDimension,
  quality: quality,
);

/// Fetches and optionally processes an original gallery asset. See
/// [GalleryMediaPicker.galleryFile].
Future<PickedAsset> galleryFile(
  String assetId, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.galleryFile(assetId, options);

/// Saves a [PickedAsset] or encoded bytes to the photo library. See
/// [GalleryMediaPicker.gallerySave].
Future<String> gallerySave(
  Object assetOrBytes, {
  String? albumName,
  String? fileName,
  String? fileExtension,
}) => MediaPicker.instance.gallerySave(
  assetOrBytes,
  albumName: albumName,
  fileName: fileName,
  fileExtension: fileExtension,
);

/// Deletes gallery assets and returns those actually removed. See
/// [GalleryMediaPicker.galleryDelete].
Future<List<String>> galleryDelete(List<String> assetIds) =>
    MediaPicker.instance.galleryDelete(assetIds);
