/// Public, platform-neutral types for `nitro_media_picker`.
///
/// Nothing here exposes a Nitro-generated class: the FFI records stay private
/// to `backend_native.dart` so the API can evolve without breaking callers.
library;

import 'dart:typed_data';

/// The kinds of media the picker offers.
enum MediaKind {
  image,
  video;

  static MediaKind parse(String value) =>
      value == 'video' ? MediaKind.video : MediaKind.image;
}

/// How picked images are written.
enum OutputFormat {
  /// Keep the source bytes untouched unless resizing is requested.
  original,
  jpeg,
  png,

  /// HEIC. Only available where [MediaPickerCapabilities.supportsHeicOutput]
  /// is true (Apple platforms); elsewhere it fails with
  /// [MediaPickerErrorCode.unsupportedFormat] instead of silently writing JPEG.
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

/// Reads the bytes of a picked asset. Supplied by the active backend.
typedef AssetBytesReader = Future<Uint8List> Function();

/// Image decoding/encoding options shared by picking, capturing and
/// post-processing.
///
/// `null` means "no limit" — there are no magic zero values.
class ImageProcessingOptions {
  /// Scale images down so the longest side fits this width, in pixels.
  final int? maxWidth;

  /// Scale images down so the longest side fits this height, in pixels.
  final int? maxHeight;

  /// Encoder quality from 0 to 1, used only when an image is re-encoded.
  final double quality;

  /// Output format for images.
  final OutputFormat format;

  /// Include EXIF/GPS/TIFF metadata in [PickedAsset.exif].
  final bool includeExif;

  const ImageProcessingOptions({
    this.maxWidth,
    this.maxHeight,
    this.quality = 0.85,
    this.format = OutputFormat.original,
    this.includeExif = false,
  });

  /// Byte-for-byte pass-through: no resize, no re-encode, no metadata read.
  static const ImageProcessingOptions none = ImageProcessingOptions();

  /// Whether any resizing was requested.
  bool get resizes => maxWidth != null || maxHeight != null;

  /// Whether the pipeline can copy the source bytes without decoding.
  bool get isPassthrough => format == OutputFormat.original && !resizes;

  ImageProcessingOptions copyWith({
    Object? maxWidth = _unset,
    Object? maxHeight = _unset,
    double? quality,
    OutputFormat? format,
    bool? includeExif,
  }) =>
      ImageProcessingOptions(
        maxWidth:
            identical(maxWidth, _unset) ? this.maxWidth : maxWidth as int?,
        maxHeight:
            identical(maxHeight, _unset) ? this.maxHeight : maxHeight as int?,
        quality: quality ?? this.quality,
        format: format ?? this.format,
        includeExif: includeExif ?? this.includeExif,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ImageProcessingOptions &&
          other.maxWidth == maxWidth &&
          other.maxHeight == maxHeight &&
          other.quality == quality &&
          other.format == format &&
          other.includeExif == includeExif;

  @override
  int get hashCode =>
      Object.hash(maxWidth, maxHeight, quality, format, includeExif);

  @override
  String toString() => 'ImageProcessingOptions('
      'maxWidth: $maxWidth, maxHeight: $maxHeight, quality: $quality, '
      'format: ${format.name}, includeExif: $includeExif)';
}

const Object _unset = Object();

/// Options for [MediaPicker.pick].
class PickMediaOptions {
  /// What the picker offers. Must contain at least one kind.
  final List<MediaKind> mediaKinds;

  /// Maximum number of items, or `null` for the platform maximum. `1` picks a
  /// single item and never opens a multi-select UI.
  final int? selectionLimit;

  /// Return items in the order the user selected them. Best effort: check
  /// [MediaPickerCapabilities.supportsOrderedSelection] first.
  final bool orderedSelection;

  /// Resize/encode/metadata options applied to every picked image.
  final ImageProcessingOptions processing;

  const PickMediaOptions({
    this.mediaKinds = const [MediaKind.image],
    this.selectionLimit = 1,
    this.orderedSelection = false,
    this.processing = ImageProcessingOptions.none,
  });

  bool get allowsImages => mediaKinds.contains(MediaKind.image);
  bool get allowsVideos => mediaKinds.contains(MediaKind.video);

  PickMediaOptions copyWith({
    List<MediaKind>? mediaKinds,
    Object? selectionLimit = _unset,
    bool? orderedSelection,
    ImageProcessingOptions? processing,
  }) =>
      PickMediaOptions(
        mediaKinds: mediaKinds ?? this.mediaKinds,
        selectionLimit: identical(selectionLimit, _unset)
            ? this.selectionLimit
            : selectionLimit as int?,
        orderedSelection: orderedSelection ?? this.orderedSelection,
        processing: processing ?? this.processing,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PickMediaOptions &&
          _sameKinds(other.mediaKinds, mediaKinds) &&
          other.selectionLimit == selectionLimit &&
          other.orderedSelection == orderedSelection &&
          other.processing == processing;

  @override
  int get hashCode => Object.hash(
        Object.hashAll(mediaKinds),
        selectionLimit,
        orderedSelection,
        processing,
      );

  @override
  String toString() => 'PickMediaOptions(mediaKinds: ${mediaKinds.map((k) => k.name).toList()}, '
      'selectionLimit: $selectionLimit, orderedSelection: $orderedSelection, '
      'processing: $processing)';
}

/// Options for [MediaPicker.capture].
class CaptureMediaOptions {
  /// Take a photo or record a video.
  final MediaKind kind;

  /// Camera to start with.
  final CameraDevice camera;

  /// Longest video, or `null` for no limit. Camera apps may clamp this.
  final Duration? maxDuration;

  /// Resize/encode/metadata options applied to the captured image.
  final ImageProcessingOptions processing;

  const CaptureMediaOptions({
    this.kind = MediaKind.image,
    this.camera = CameraDevice.back,
    this.maxDuration,
    this.processing = ImageProcessingOptions.none,
  });

  CaptureMediaOptions copyWith({
    MediaKind? kind,
    CameraDevice? camera,
    Object? maxDuration = _unset,
    ImageProcessingOptions? processing,
  }) =>
      CaptureMediaOptions(
        kind: kind ?? this.kind,
        camera: camera ?? this.camera,
        maxDuration: identical(maxDuration, _unset)
            ? this.maxDuration
            : maxDuration as Duration?,
        processing: processing ?? this.processing,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CaptureMediaOptions &&
          other.kind == kind &&
          other.camera == camera &&
          other.maxDuration == maxDuration &&
          other.processing == processing;

  @override
  int get hashCode => Object.hash(kind, camera, maxDuration, processing);

  @override
  String toString() => 'CaptureMediaOptions(kind: ${kind.name}, '
      'camera: ${camera.name}, maxDuration: $maxDuration, '
      'processing: $processing)';
}

/// What the current platform can actually do.
///
/// Read it with `MediaPicker.instance.capabilities` and branch on the flags
/// instead of catching [MediaPickerException]s.
class MediaPickerCapabilities {
  /// The platform this backend runs on: `android`, `ios`, `macos`, `windows`,
  /// `linux` or `web`.
  final String platform;

  /// A system picker exists and can return library assets.
  final bool canPick;

  /// A camera UI can be opened for photos/videos.
  final bool canCapture;

  /// Videos can be picked or captured.
  final bool supportsVideo;

  /// Multiple items can be selected in one pick.
  final bool supportsMultiSelect;

  /// The user's selection order is preserved.
  final bool supportsOrderedSelection;

  /// [OutputFormat.heic] can be written.
  final bool supportsHeicOutput;

  /// [MediaPicker.getPendingResult] can return anything other than `null`.
  final bool supportsPendingResult;

  /// [ImageProcessingOptions.includeExif] returns real metadata.
  final bool supportsExif;

  const MediaPickerCapabilities({
    required this.platform,
    required this.canPick,
    required this.canCapture,
    required this.supportsVideo,
    required this.supportsMultiSelect,
    required this.supportsOrderedSelection,
    required this.supportsHeicOutput,
    required this.supportsPendingResult,
    required this.supportsExif,
  });

  /// Nothing works. Used by the test fake and by unsupported hosts.
  static const MediaPickerCapabilities none = MediaPickerCapabilities(
    platform: 'none',
    canPick: false,
    canCapture: false,
    supportsVideo: false,
    supportsMultiSelect: false,
    supportsOrderedSelection: false,
    supportsHeicOutput: false,
    supportsPendingResult: false,
    supportsExif: false,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaPickerCapabilities &&
          other.platform == platform &&
          other.canPick == canPick &&
          other.canCapture == canCapture &&
          other.supportsVideo == supportsVideo &&
          other.supportsMultiSelect == supportsMultiSelect &&
          other.supportsOrderedSelection == supportsOrderedSelection &&
          other.supportsHeicOutput == supportsHeicOutput &&
          other.supportsPendingResult == supportsPendingResult &&
          other.supportsExif == supportsExif;

  @override
  int get hashCode => Object.hash(
        platform,
        canPick,
        canCapture,
        supportsVideo,
        supportsMultiSelect,
        supportsOrderedSelection,
        supportsHeicOutput,
        supportsPendingResult,
        supportsExif,
      );

  @override
  String toString() => 'MediaPickerCapabilities(platform: $platform, '
      'canPick: $canPick, canCapture: $canCapture, '
      'supportsVideo: $supportsVideo, supportsMultiSelect: $supportsMultiSelect, '
      'supportsOrderedSelection: $supportsOrderedSelection, '
      'supportsHeicOutput: $supportsHeicOutput, '
      'supportsPendingResult: $supportsPendingResult, '
      'supportsExif: $supportsExif)';
}

/// One picked or captured file.
///
/// Native platforms write the file to the app cache folder, so [path] is an
/// absolute filesystem path. Web has no filesystem: [path] is `null` and [uri]
/// is a `blob:` object URL that stays valid until [MediaPicker.clearCache].
class PickedAsset {
  /// Absolute file path in the app cache folder, or `null` on web.
  final String? path;

  /// `file://` URL of [path] on native platforms, `blob:` URL on web.
  final String uri;

  final MediaKind kind;
  final String mimeType;

  /// Width in pixels as displayed (EXIF orientation applied).
  final int width;

  /// Height in pixels as displayed (EXIF orientation applied).
  final int height;

  /// Size of the written file in bytes.
  final int fileSize;
  final String fileName;

  /// Duration in milliseconds for videos, 0 for images.
  final int durationMs;

  /// Photo library identifier when the platform exposes one.
  final String? assetId;

  /// Decoded EXIF/GPS/TIFF metadata when `includeExif` was requested.
  ///
  /// Depth varies by platform; see [MediaPickerCapabilities.supportsExif].
  final Map<String, dynamic>? exif;

  final AssetBytesReader? _readBytes;

  const PickedAsset({
    this.path,
    required this.uri,
    required this.kind,
    required this.mimeType,
    required this.width,
    required this.height,
    required this.fileSize,
    required this.fileName,
    this.durationMs = 0,
    this.assetId,
    this.exif,
    AssetBytesReader? readBytes,
  }) : _readBytes = readBytes;

  /// Whether the asset lives in memory (web) rather than on disk.
  bool get isInMemory => path == null;

  /// Duration for videos.
  Duration get duration => Duration(milliseconds: durationMs);

  /// Reads the asset bytes. Native reads the cache file; web fetches [uri].
  Future<Uint8List> readBytes() async {
    final reader = _readBytes;
    if (reader == null) {
      throw const MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'This PickedAsset has no byte reader attached',
      );
    }
    return reader();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PickedAsset &&
          other.path == path &&
          other.uri == uri &&
          other.kind == kind &&
          other.mimeType == mimeType &&
          other.width == width &&
          other.height == height &&
          other.fileSize == fileSize &&
          other.fileName == fileName &&
          other.durationMs == durationMs &&
          other.assetId == assetId;

  @override
  int get hashCode => Object.hash(path, uri, kind, mimeType, width, height,
      fileSize, fileName, durationMs, assetId);

  @override
  String toString() =>
      'PickedAsset($fileName, ${kind.name}, ${width}x$height, ${fileSize}B)';
}

/// Result of a pick or capture.
class PickResult {
  /// True when the user dismissed the picker/camera without choosing.
  final bool canceled;

  /// Picked assets; empty when [canceled].
  final List<PickedAsset> assets;

  const PickResult._({required this.canceled, required this.assets});

  /// The user dismissed the picker or camera.
  const PickResult.canceled() : this._(canceled: true, assets: const []);

  /// One or more assets were picked.
  PickResult.picked(List<PickedAsset> assets)
      : this._(
          canceled: false,
          assets: List.unmodifiable(assets),
        );

  bool get hasResult => !canceled && assets.isNotEmpty;

  /// The only asset, when exactly one was picked.
  PickedAsset? get single => assets.length == 1 ? assets.first : null;

  @override
  String toString() =>
      canceled ? 'PickResult.canceled()' : 'PickResult.picked($assets)';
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
  static const unsupportedFormat = 'E_UNSUPPORTED_FORMAT';
  static const unsupportedOperation = 'E_UNSUPPORTED_OPERATION';
  static const cameraUnavailable = 'E_CAMERA_UNAVAILABLE';
  static const permissionDenied = 'E_PERMISSION_DENIED';
  static const processingFailed = 'E_PROCESSING_FAILED';
  static const notImplemented = 'E_NOT_IMPLEMENTED';
  static const unknown = 'E_UNKNOWN';
}

/// The single error type thrown by this package.
class MediaPickerException implements Exception {
  /// One of [MediaPickerErrorCode].
  final String code;

  final String message;

  const MediaPickerException(this.code, this.message);

  /// True when the platform simply cannot do what was asked, so retrying will
  /// not help. Check [MediaPickerCapabilities] instead of relying on this.
  bool get isUnsupported =>
      code == MediaPickerErrorCode.unsupportedFormat ||
      code == MediaPickerErrorCode.unsupportedOperation ||
      code == MediaPickerErrorCode.notImplemented ||
      code == MediaPickerErrorCode.cameraUnavailable;

  @override
  String toString() => 'MediaPickerException($code): $message';
}

bool _sameKinds(List<MediaKind> a, List<MediaKind> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Never _invalid(String message) => throw MediaPickerException(
      MediaPickerErrorCode.invalidOptions,
      message,
    );

/// Validates processing options. Throws [MediaPickerException] with
/// `E_INVALID_OPTIONS` on an out-of-range value.
ImageProcessingOptions validateProcessingOptions(ImageProcessingOptions p) {
  if (p.quality.isNaN || p.quality < 0 || p.quality > 1) {
    _invalid('quality must be between 0 and 1, got ${p.quality}');
  }
  if (p.maxWidth != null && p.maxWidth! <= 0) {
    _invalid('maxWidth must be positive when set, got ${p.maxWidth}');
  }
  if (p.maxHeight != null && p.maxHeight! <= 0) {
    _invalid('maxHeight must be positive when set, got ${p.maxHeight}');
  }
  return p;
}

/// Validates pick options, de-duplicating media kinds. Throws
/// [MediaPickerException] with `E_INVALID_OPTIONS` on an out-of-range value.
PickMediaOptions validatePickOptions(PickMediaOptions o) {
  if (o.mediaKinds.isEmpty) {
    _invalid('mediaKinds must contain at least one kind');
  }
  final limit = o.selectionLimit;
  if (limit != null && limit < 1) {
    _invalid('selectionLimit must be null (platform maximum) or at least 1, '
        'got $limit');
  }
  validateProcessingOptions(o.processing);
  final seen = <MediaKind>{};
  final kinds = [
    for (final k in o.mediaKinds)
      if (seen.add(k)) k,
  ];
  return o.copyWith(mediaKinds: List.unmodifiable(kinds));
}

/// Validates capture options. Throws [MediaPickerException] with
/// `E_INVALID_OPTIONS` on an out-of-range value.
CaptureMediaOptions validateCaptureOptions(CaptureMediaOptions o) {
  final max = o.maxDuration;
  if (max != null && max <= Duration.zero) {
    _invalid('maxDuration must be positive when set, got $max');
  }
  validateProcessingOptions(o.processing);
  return o;
}
