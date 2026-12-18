/// Public, platform-neutral types for `nitro_media_picker`.
library;

/// The kinds of media the picker offers.
enum MediaKind {
  image,
  video;

  static MediaKind parse(String value) =>
      value == 'video' ? MediaKind.video : MediaKind.image;
}

/// How picked images are written.
enum OutputFormat {
  /// Keep the original file untouched unless resizing is requested.
  original,
  jpeg,
  png,

  /// HEIC on Apple platforms; Android and Web encode JPEG instead.
  heic;

  static OutputFormat parse(String value) {
    for (final f in OutputFormat.values) {
      if (f.name == value) return f;
    }
    return OutputFormat.original;
  }
}

/// Which camera to start with. Camera apps may ignore it.
enum CameraDevice {
  back,
  front;

  static CameraDevice parse(String value) =>
      value == 'front' ? CameraDevice.front : CameraDevice.back;
}

/// Options for [pickMedia].
class PickMediaOptions {
  /// What the picker offers. Defaults to photos only.
  final List<MediaKind> mediaKinds;

  /// Maximum number of items; `0` allows as many as the platform accepts.
  final int selectionLimit;

  /// Return items in the order the user selected them where supported.
  final bool orderedSelection;

  /// Scale images down to fit this width in pixels (0 = no limit).
  final int maxWidth;

  /// Scale images down to fit this height in pixels (0 = no limit).
  final int maxHeight;

  /// Encoding quality from 0 to 1 when an image is re-encoded.
  final double quality;

  /// Output format for picked images.
  final OutputFormat format;

  /// Include EXIF/GPS/TIFF metadata in the result and in written files.
  final bool includeExif;

  const PickMediaOptions({
    this.mediaKinds = const [MediaKind.image],
    this.selectionLimit = 1,
    this.orderedSelection = false,
    this.maxWidth = 0,
    this.maxHeight = 0,
    this.quality = 0.8,
    this.format = OutputFormat.original,
    this.includeExif = false,
  });
}

/// Options for [captureMedia].
class CaptureMediaOptions {
  /// Take a photo or record a video.
  final MediaKind kind;

  /// Camera to start with.
  final CameraDevice camera;

  /// Longest video in seconds; 0 = no limit.
  final int maxDuration;

  final int maxWidth;
  final int maxHeight;
  final double quality;
  final OutputFormat format;
  final bool includeExif;

  const CaptureMediaOptions({
    this.kind = MediaKind.image,
    this.camera = CameraDevice.back,
    this.maxDuration = 0,
    this.maxWidth = 0,
    this.maxHeight = 0,
    this.quality = 0.8,
    this.format = OutputFormat.original,
    this.includeExif = false,
  });
}

/// One picked or captured file, always stored in the app's cache folder
/// (on web: an in-memory Blob reachable through [uri] / [path]).
class PickedAsset {
  /// Absolute file path in the app's cache folder (web: object URL).
  final String path;

  /// `file://` URL of [path] (web: Blob object URL).
  final String uri;

  final MediaKind kind;
  final String mimeType;

  /// Width in pixels, as displayed (EXIF orientation applied).
  final int width;

  /// Height in pixels, as displayed (EXIF orientation applied).
  final int height;

  /// Size of the written file in bytes.
  final int fileSize;
  final String fileName;

  /// Duration in milliseconds for videos, 0 for images.
  final int durationMs;

  /// Photo library identifier when the platform exposes one.
  final String? assetId;

  /// Decoded EXIF/GPS/TIFF metadata when `includeExif` was requested.
  final Map<String, dynamic>? exif;

  /// Duration for videos.
  Duration get duration => Duration(milliseconds: durationMs);

  const PickedAsset({
    required this.path,
    required this.uri,
    required this.kind,
    required this.mimeType,
    required this.width,
    required this.height,
    required this.fileSize,
    required this.fileName,
    required this.durationMs,
    this.assetId,
    this.exif,
  });

  @override
  String toString() =>
      'PickedAsset($fileName, $kind, ${width}x$height, ${fileSize}B)';
}

/// Result of a pick or capture.
class PickResult {
  /// True when the user dismissed the picker/camera without choosing.
  final bool canceled;

  /// Picked assets; empty when [canceled].
  final List<PickedAsset> assets;

  const PickResult._({required this.canceled, required this.assets});

  const PickResult.canceled() : this._(canceled: true, assets: const []);

  const PickResult.picked(List<PickedAsset> assets)
      : this._(canceled: false, assets: assets);

  bool get hasResult => !canceled && assets.isNotEmpty;
}

/// Stable error codes reported by [MediaPickerException.code].
abstract final class MediaPickerErrorCode {
  static const busy = 'E_BUSY';
  static const invalidOptions = 'E_INVALID_OPTIONS';
  static const noViewController = 'E_NO_VIEW_CONTROLLER';
  static const noActivity = 'E_NO_ACTIVITY';
  static const setupRequired = 'E_SETUP_REQUIRED';
  static const presentationFailed = 'E_PRESENTATION_FAILED';
  static const unsupportedMedia = 'E_UNSUPPORTED_MEDIA';
  static const cameraUnavailable = 'E_CAMERA_UNAVAILABLE';
  static const permissionDenied = 'E_PERMISSION_DENIED';
  static const processingFailed = 'E_PROCESSING_FAILED';
  static const notImplemented = 'E_NOT_IMPLEMENTED';
  static const unknown = 'E_UNKNOWN';
}

/// Error thrown by every top-level function in this package.
class MediaPickerException implements Exception {
  final String code;
  final String message;

  const MediaPickerException(this.code, this.message);

  @override
  String toString() => 'MediaPickerException($code): $message';
}

/// Validates user-facing options; throws [MediaPickerException] with
/// `E_INVALID_OPTIONS` on an out-of-range value.
PickMediaOptions validatePickOptions(PickMediaOptions o) {
  if (o.mediaKinds.isEmpty) {
    throw const MediaPickerException(
      MediaPickerErrorCode.invalidOptions,
      'mediaKinds must contain at least one kind',
    );
  }
  if (o.selectionLimit < 0) {
    throw const MediaPickerException(
      MediaPickerErrorCode.invalidOptions,
      'selectionLimit must be 0 or more',
    );
  }
  if (o.quality.isNaN || o.quality < 0 || o.quality > 1) {
    throw const MediaPickerException(
      MediaPickerErrorCode.invalidOptions,
      'quality must be between 0 and 1',
    );
  }
  if (o.maxWidth < 0 || o.maxHeight < 0) {
    throw const MediaPickerException(
      MediaPickerErrorCode.invalidOptions,
      'maxWidth and maxHeight must be 0 or more',
    );
  }
  final seen = <MediaKind>{};
  final kinds = [
    for (final k in o.mediaKinds)
      if (seen.add(k)) k,
  ];
  return PickMediaOptions(
    mediaKinds: List.unmodifiable(kinds),
    selectionLimit: o.selectionLimit,
    orderedSelection: o.orderedSelection,
    maxWidth: o.maxWidth,
    maxHeight: o.maxHeight,
    quality: o.quality,
    format: o.format,
    includeExif: o.includeExif,
  );
}

CaptureMediaOptions validateCaptureOptions(CaptureMediaOptions o) {
  if (o.maxDuration < 0) {
    throw const MediaPickerException(
      MediaPickerErrorCode.invalidOptions,
      'maxDuration must be 0 or more',
    );
  }
  if (o.quality.isNaN || o.quality < 0 || o.quality > 1) {
    throw const MediaPickerException(
      MediaPickerErrorCode.invalidOptions,
      'quality must be between 0 and 1',
    );
  }
  if (o.maxWidth < 0 || o.maxHeight < 0) {
    throw const MediaPickerException(
      MediaPickerErrorCode.invalidOptions,
      'maxWidth and maxHeight must be 0 or more',
    );
  }
  return o;
}
