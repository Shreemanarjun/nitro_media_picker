/// Public, platform-neutral types for `nitro_media_picker`.
///
/// Nothing here exposes a Nitro-generated class. The FFI records stay private
/// to `backend_native.dart` so the API can evolve without breaking callers.
library;

import 'dart:async';
import 'dart:math' as math;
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

  /// HEIC. Available only where [MediaPickerCapabilities.supportsHeicOutput]
  /// is true on Apple platforms. Other platforms throw
  /// [MediaPickerErrorCode.unsupportedFormat].
  heic,

  /// WebP. Available only where [MediaPickerCapabilities.supportsWebpOutput]
  /// is true on Android and Web. Other platforms throw
  /// [MediaPickerErrorCode.unsupportedFormat].
  webp;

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

/// Opens a chunked byte stream for a picked asset. Supplied by the active
/// backend so Web can slice a `Blob` without materializing the whole file.
typedef AssetChunkReader =
    Stream<Uint8List> Function({int? start, int? end, required int chunkSize});

/// A source of media for [MediaPicker.importMedia].
///
/// The core source types cover every platform:
/// [PathMediaSource] on native platforms, [UriMediaSource] on every platform,
/// and [BytesMediaSource] on every platform. Web adds browser-backed sources
/// (`WebFileMediaSource` and `WebBlobMediaSource`) in
/// `package:nitro_media_picker/web.dart`.
abstract base class MediaSource {
  const MediaSource();
}

/// A local filesystem path. Supported on native platforms only; Web throws
/// `E_UNSUPPORTED_OPERATION`.
final class PathMediaSource extends MediaSource {
  final String path;
  const PathMediaSource(this.path);
}

/// A fetchable URI. Native platforms accept `file://` URIs and bare paths;
/// Web fetches HTTP, HTTPS, and blob URLs.
final class UriMediaSource extends MediaSource {
  final String uri;
  const UriMediaSource(this.uri);
}

/// In-memory encoded image or video bytes with a [fileExtension] hint such as
/// `jpg` or `png`.
final class BytesMediaSource extends MediaSource {
  final Uint8List bytes;
  final String fileExtension;
  const BytesMediaSource(this.bytes, this.fileExtension);
}

/// Decoding and encoding options shared by picking, capturing, and
/// post-processing.
///
/// `null` means no limit.
class MediaProcessingOptions {
  /// Scale images down so the longest side fits this width, in pixels.
  final int? maxWidth;

  /// Scale images down so the longest side fits this height, in pixels.
  final int? maxHeight;

  /// Encoder quality from 0 to 1, used only when an image is re-encoded.
  final double quality;

  /// Output format for images.
  final OutputFormat format;

  /// Include EXIF, GPS, and TIFF metadata in [PickedAsset.exif]. On Apple
  /// platforms and Android, this also writes metadata into the re-encoded
  /// image.
  final bool includeExif;

  /// Trim picked or captured videos to at most this duration.
  ///
  /// Enforced after capture or pick where
  /// [MediaPickerCapabilities.supportsVideoTrimming] is true. Apple platforms
  /// and Android support trimming. Setting this on other platforms throws
  /// [MediaPickerErrorCode.unsupportedOperation].
  final Duration? maxVideoDuration;

  const MediaProcessingOptions({
    this.maxWidth,
    this.maxHeight,
    this.quality = 0.85,
    this.format = OutputFormat.original,
    this.includeExif = false,
    this.maxVideoDuration,
  });

  /// Copies bytes without resizing, re-encoding, or reading metadata.
  static const MediaProcessingOptions none = MediaProcessingOptions();

  /// Whether any image resizing was requested.
  bool get resizes => maxWidth != null || maxHeight != null;

  /// Whether the pipeline can copy an image's source bytes without decoding.
  bool get isPassthrough => format == OutputFormat.original && !resizes;

  MediaProcessingOptions copyWith({
    Object? maxWidth = _unset,
    Object? maxHeight = _unset,
    double? quality,
    OutputFormat? format,
    bool? includeExif,
    Object? maxVideoDuration = _unset,
  }) => MediaProcessingOptions(
    maxWidth: identical(maxWidth, _unset) ? this.maxWidth : maxWidth as int?,
    maxHeight:
        identical(maxHeight, _unset) ? this.maxHeight : maxHeight as int?,
    quality: quality ?? this.quality,
    format: format ?? this.format,
    includeExif: includeExif ?? this.includeExif,
    maxVideoDuration:
        identical(maxVideoDuration, _unset)
            ? this.maxVideoDuration
            : maxVideoDuration as Duration?,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaProcessingOptions &&
          other.maxWidth == maxWidth &&
          other.maxHeight == maxHeight &&
          other.quality == quality &&
          other.format == format &&
          other.includeExif == includeExif &&
          other.maxVideoDuration == maxVideoDuration;

  @override
  int get hashCode => Object.hash(
    maxWidth,
    maxHeight,
    quality,
    format,
    includeExif,
    maxVideoDuration,
  );

  @override
  String toString() =>
      'MediaProcessingOptions('
      'maxWidth: $maxWidth, maxHeight: $maxHeight, quality: $quality, '
      'format: ${format.name}, includeExif: $includeExif, '
      'maxVideoDuration: $maxVideoDuration)';
}

const Object _unset = Object();

/// Options for [MediaPicker.pick].
class PickMediaOptions {
  /// What the picker offers. Must contain at least one kind.
  final List<MediaKind> mediaKinds;

  /// Maximum number of items, or `null` for the platform maximum. `1` picks a
  /// single item and never opens a multi-select UI.
  final int? selectionLimit;

  /// Return items in the order the user selected them where
  /// [MediaPickerCapabilities.supportsOrderedSelection] is true.
  final bool orderedSelection;

  /// Resize, encode, and metadata options applied to every picked image or video.
  final MediaProcessingOptions processing;

  const PickMediaOptions({
    this.mediaKinds = const [MediaKind.image],
    this.selectionLimit = 1,
    this.orderedSelection = false,
    this.processing = MediaProcessingOptions.none,
  });

  /// Photos only.
  factory PickMediaOptions.photo({
    int? selectionLimit = 1,
    bool orderedSelection = false,
    MediaProcessingOptions processing = MediaProcessingOptions.none,
  }) => PickMediaOptions(
    selectionLimit: selectionLimit,
    orderedSelection: orderedSelection,
    processing: processing,
  );

  /// Videos only.
  factory PickMediaOptions.video({
    int? selectionLimit = 1,
    bool orderedSelection = false,
    MediaProcessingOptions processing = MediaProcessingOptions.none,
  }) => PickMediaOptions(
    mediaKinds: const [MediaKind.video],
    selectionLimit: selectionLimit,
    orderedSelection: orderedSelection,
    processing: processing,
  );

  /// Photos and videos together.
  factory PickMediaOptions.mixed({
    int? selectionLimit = 1,
    bool orderedSelection = false,
    MediaProcessingOptions processing = MediaProcessingOptions.none,
  }) => PickMediaOptions(
    mediaKinds: const [MediaKind.image, MediaKind.video],
    selectionLimit: selectionLimit,
    orderedSelection: orderedSelection,
    processing: processing,
  );

  bool get allowsImages => mediaKinds.contains(MediaKind.image);
  bool get allowsVideos => mediaKinds.contains(MediaKind.video);

  PickMediaOptions copyWith({
    List<MediaKind>? mediaKinds,
    Object? selectionLimit = _unset,
    bool? orderedSelection,
    MediaProcessingOptions? processing,
  }) => PickMediaOptions(
    mediaKinds: mediaKinds ?? this.mediaKinds,
    selectionLimit:
        identical(selectionLimit, _unset)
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
  String toString() =>
      'PickMediaOptions(mediaKinds: ${mediaKinds.map((k) => k.name).toList()}, '
      'selectionLimit: $selectionLimit, orderedSelection: $orderedSelection, '
      'processing: $processing)';
}

/// Options for [MediaPicker.capture].
class CaptureMediaOptions {
  /// Take a photo or record a video.
  final MediaKind kind;

  /// Camera to start with.
  final CameraDevice camera;

  /// Longest video the camera UI offers, or `null` for no limit. This is a
  /// camera-app hint. For a strictly enforced limit, use
  /// [MediaProcessingOptions.maxVideoDuration].
  final Duration? maxDuration;

  /// Resize, encode, and metadata options applied to the captured image or video.
  final MediaProcessingOptions processing;

  const CaptureMediaOptions({
    this.kind = MediaKind.image,
    this.camera = CameraDevice.back,
    this.maxDuration,
    this.processing = MediaProcessingOptions.none,
  });

  /// Capture one photo.
  factory CaptureMediaOptions.photo({
    CameraDevice camera = CameraDevice.back,
    MediaProcessingOptions processing = MediaProcessingOptions.none,
  }) => CaptureMediaOptions(camera: camera, processing: processing);

  /// Record one video.
  factory CaptureMediaOptions.video({
    CameraDevice camera = CameraDevice.back,
    Duration? maxDuration,
    MediaProcessingOptions processing = MediaProcessingOptions.none,
  }) => CaptureMediaOptions(
    kind: MediaKind.video,
    camera: camera,
    maxDuration: maxDuration,
    processing: processing,
  );

  CaptureMediaOptions copyWith({
    MediaKind? kind,
    CameraDevice? camera,
    Object? maxDuration = _unset,
    MediaProcessingOptions? processing,
  }) => CaptureMediaOptions(
    kind: kind ?? this.kind,
    camera: camera ?? this.camera,
    maxDuration:
        identical(maxDuration, _unset)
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
  String toString() =>
      'CaptureMediaOptions(kind: ${kind.name}, '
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

  /// A camera UI can be opened for photos or videos.
  final bool canCapture;

  /// Videos can be picked or captured.
  final bool supportsVideo;

  /// Multiple items can be selected in one pick.
  final bool supportsMultiSelect;

  /// The user's selection order is preserved when requested.
  final bool supportsOrderedSelection;

  /// [OutputFormat.heic] can be written.
  final bool supportsHeicOutput;

  /// [OutputFormat.webp] can be written.
  final bool supportsWebpOutput;

  /// [MediaPicker.generateThumbnail] can produce frames for video assets.
  final bool supportsVideoThumbnails;

  /// [MediaProcessingOptions.maxVideoDuration] can trim videos.
  final bool supportsVideoTrimming;

  /// [MediaPicker.getPendingResult] can return anything other than `null`.
  final bool supportsPendingResult;

  /// [MediaProcessingOptions.includeExif] returns real metadata.
  final bool supportsExif;

  /// [MediaProcessingOptions.includeExif] writes metadata into re-encoded
  /// files (passthrough copies always keep the original bytes).
  final bool supportsExifWrite;

  /// [MediaPicker.saveToGallery] can copy an asset into the system gallery or
  /// photo library.
  final bool supportsSaveToGallery;

  const MediaPickerCapabilities({
    required this.platform,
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
    supportsWebpOutput: false,
    supportsVideoThumbnails: false,
    supportsVideoTrimming: false,
    supportsPendingResult: false,
    supportsExif: false,
    supportsExifWrite: false,
    supportsSaveToGallery: false,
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
          other.supportsWebpOutput == supportsWebpOutput &&
          other.supportsVideoThumbnails == supportsVideoThumbnails &&
          other.supportsVideoTrimming == supportsVideoTrimming &&
          other.supportsPendingResult == supportsPendingResult &&
          other.supportsExif == supportsExif &&
          other.supportsExifWrite == supportsExifWrite &&
          other.supportsSaveToGallery == supportsSaveToGallery;

  @override
  int get hashCode => Object.hash(
    platform,
    canPick,
    canCapture,
    supportsVideo,
    supportsMultiSelect,
    supportsOrderedSelection,
    supportsHeicOutput,
    supportsWebpOutput,
    supportsVideoThumbnails,
    supportsVideoTrimming,
    supportsPendingResult,
    supportsExif,
    supportsExifWrite,
    supportsSaveToGallery,
  );

  @override
  String toString() =>
      'MediaPickerCapabilities(platform: $platform, '
      'canPick: $canPick, canCapture: $canCapture, '
      'supportsVideo: $supportsVideo, supportsMultiSelect: $supportsMultiSelect, '
      'supportsOrderedSelection: $supportsOrderedSelection, '
      'supportsHeicOutput: $supportsHeicOutput, '
      'supportsWebpOutput: $supportsWebpOutput, '
      'supportsVideoThumbnails: $supportsVideoThumbnails, '
      'supportsVideoTrimming: $supportsVideoTrimming, '
      'supportsPendingResult: $supportsPendingResult, '
      'supportsExif: $supportsExif, supportsExifWrite: $supportsExifWrite, '
      'supportsSaveToGallery: $supportsSaveToGallery)';
}

/// Typed EXIF and GPS metadata normalized across every platform.
///
/// Raw platform keys differ. Apple nests groups such as `Exif`, `TIFF`, and
/// `GPS`, and reports `PixelWidth`. Android uses flat string attributes and
/// `ImageWidth`. Windows uses `PixelWidth`. [ExifMetadata.fromMap] maps all
/// of them to the same fields. [raw] keeps the original map.
class ExifMetadata {
  final String? make;
  final String? model;
  final String? dateTime;
  final String? dateTimeOriginal;

  /// Pixel width reported by the metadata, from `ImageWidth` or `PixelWidth`.
  final int? width;

  /// Pixel height reported by the metadata.
  final int? height;

  /// EXIF orientation tag (1..8), unrotated.
  final int? orientation;

  /// ISO sensitivity.
  final int? iso;

  /// Lens aperture f-number.
  final double? fNumber;

  /// Exposure time in seconds.
  final double? exposureTime;

  /// Focal length in millimetres.
  final double? focalLength;

  /// GPS latitude in decimal degrees (negative = south).
  final double? gpsLatitude;

  /// GPS longitude in decimal degrees (negative = west).
  final double? gpsLongitude;

  /// GPS altitude in metres.
  final double? gpsAltitude;

  /// The platform's original metadata map.
  final Map<String, dynamic> raw;

  const ExifMetadata({
    this.make,
    this.model,
    this.dateTime,
    this.dateTimeOriginal,
    this.width,
    this.height,
    this.orientation,
    this.iso,
    this.fNumber,
    this.exposureTime,
    this.focalLength,
    this.gpsLatitude,
    this.gpsLongitude,
    this.gpsAltitude,
    this.raw = const {},
  });

  /// Normalizes a platform metadata map from Apple grouped maps, Android flat
  /// string attributes, Windows flat tags, or the Web JPEG subset.
  factory ExifMetadata.fromMap(Map<String, dynamic> map) {
    final flat = _flattenExif(map);
    return ExifMetadata(
      make: _exifString(flat, const ['Make']),
      model: _exifString(flat, const ['Model']),
      dateTime: _exifString(flat, const ['DateTime']),
      dateTimeOriginal: _exifString(flat, const [
        'DateTimeOriginal',
        'DateTimeDigitized',
      ]),
      width: _exifPositiveInt(flat, const [
        'PixelWidth',
        'ImageWidth',
        'ExifImageWidth',
        'Width',
      ]),
      height: _exifPositiveInt(flat, const [
        'PixelHeight',
        'ImageHeight',
        'ExifImageHeight',
        'Height',
      ]),
      orientation: _exifInt(flat, const ['Orientation']),
      iso: _exifInt(flat, const [
        'ISOSpeedRatings',
        'ISOSpeed',
        'PhotographicSensitivity',
      ]),
      fNumber: _exifDouble(flat, const ['FNumber', 'ApertureValue']),
      exposureTime: _exifDouble(flat, const [
        'ExposureTime',
        'ShutterSpeedValue',
      ]),
      focalLength: _exifDouble(flat, const ['FocalLength']),
      gpsLatitude: _exifDouble(flat, const ['GPSLatitude']),
      gpsLongitude: _exifDouble(flat, const ['GPSLongitude']),
      gpsAltitude: _exifDouble(flat, const ['GPSAltitude']),
      raw: Map<String, dynamic>.unmodifiable(map),
    );
  }

  /// Normalized view of the known fields (without [raw]).
  Map<String, dynamic> toMap() => {
    if (make != null) 'Make': make,
    if (model != null) 'Model': model,
    if (dateTime != null) 'DateTime': dateTime,
    if (dateTimeOriginal != null) 'DateTimeOriginal': dateTimeOriginal,
    if (width != null) 'ImageWidth': width,
    if (height != null) 'ImageHeight': height,
    if (orientation != null) 'Orientation': orientation,
    if (iso != null) 'ISOSpeedRatings': iso,
    if (fNumber != null) 'FNumber': fNumber,
    if (exposureTime != null) 'ExposureTime': exposureTime,
    if (focalLength != null) 'FocalLength': focalLength,
    if (gpsLatitude != null) 'GPSLatitude': gpsLatitude,
    if (gpsLongitude != null) 'GPSLongitude': gpsLongitude,
    if (gpsAltitude != null) 'GPSAltitude': gpsAltitude,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExifMetadata &&
          other.make == make &&
          other.model == model &&
          other.dateTime == dateTime &&
          other.dateTimeOriginal == dateTimeOriginal &&
          other.width == width &&
          other.height == height &&
          other.orientation == orientation &&
          other.iso == iso &&
          other.fNumber == fNumber &&
          other.exposureTime == exposureTime &&
          other.focalLength == focalLength &&
          other.gpsLatitude == gpsLatitude &&
          other.gpsLongitude == gpsLongitude &&
          other.gpsAltitude == gpsAltitude;

  @override
  int get hashCode => Object.hash(
    make,
    model,
    dateTime,
    dateTimeOriginal,
    width,
    height,
    orientation,
    iso,
    fNumber,
    exposureTime,
    focalLength,
    gpsLatitude,
    gpsLongitude,
    gpsAltitude,
  );

  @override
  String toString() => 'ExifMetadata(${toMap()})';
}

Map<String, dynamic> _flattenExif(Map<String, dynamic> raw) {
  final out = <String, dynamic>{};
  for (final entry in raw.entries) {
    out[entry.key] = entry.value;
  }
  // Apple nests metadata in groups ({Exif: {...}, TIFF: {...}, GPS: {...}})
  // and may prefix keys; flatten those groups when a top-level key is absent.
  for (final value in raw.values) {
    if (value is Map) {
      for (final entry in value.entries) {
        final key = entry.key.toString();
        out.putIfAbsent(key, () => entry.value);
        final colon = key.lastIndexOf(':');
        if (colon >= 0 && colon + 1 < key.length) {
          out.putIfAbsent(key.substring(colon + 1), () => entry.value);
        }
      }
    }
  }
  // Some backends prefix top-level keys ("{Exif}Make" or "Exif.Make").
  for (final entry in raw.entries) {
    final key = entry.key;
    final sep = key.lastIndexOf(RegExp(r'[.:}]'));
    if (sep >= 0 && sep + 1 < key.length) {
      out.putIfAbsent(key.substring(sep + 1), () => entry.value);
    }
  }
  return out;
}

Object? _exifFirst(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = map[key];
    if (value != null) {
      if (value is List && value.isNotEmpty) return value.first;
      return value;
    }
  }
  return null;
}

String? _exifString(Map<String, dynamic> map, List<String> keys) {
  final value = _exifFirst(map, keys);
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

int? _exifInt(Map<String, dynamic> map, List<String> keys) {
  final value = _exifFirst(map, keys);
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.round();
  final parsed = double.tryParse(value.toString().trim());
  return parsed?.round();
}

int? _exifPositiveInt(Map<String, dynamic> map, List<String> keys) {
  final value = _exifInt(map, keys);
  return value != null && value > 0 ? value : null;
}

double? _exifDouble(Map<String, dynamic> map, List<String> keys) {
  final value = _exifFirst(map, keys);
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return _parseRational(value.toString());
}

/// Parses `"1/125"`, `"37.7749"`, `"-122.4"` and EXIF GPS DMS strings such as
/// `"37/1,46/1,1234/100"` into a decimal double.
double? _parseRational(String input) {
  var text = input.trim();
  if (text.isEmpty) return null;
  // Decimal strings pass straight through.
  final direct = double.tryParse(text);
  if (direct != null) return direct;
  var negative = false;
  if (text.startsWith('-')) {
    negative = true;
    text = text.substring(1).trim();
  } else if (text.startsWith('+')) {
    text = text.substring(1).trim();
  }
  final parts = text.split(RegExp(r'\s*,\s*'));
  double? partValue(String part) {
    final slash = part.indexOf('/');
    if (slash >= 0) {
      final num = double.tryParse(part.substring(0, slash).trim());
      final den = double.tryParse(part.substring(slash + 1).trim());
      if (num == null || den == null || den == 0) return null;
      return num / den;
    }
    return double.tryParse(part.trim());
  }

  if (parts.length == 1) {
    final v = partValue(parts[0]);
    return v == null ? null : (negative ? -v : v);
  }
  if (parts.length == 2) {
    final deg = partValue(parts[0]);
    final min = partValue(parts[1]);
    if (deg == null || min == null) return null;
    final v = deg + min / 60.0;
    return negative ? -v : v;
  }
  if (parts.length == 3) {
    final deg = partValue(parts[0]);
    final min = partValue(parts[1]);
    final sec = partValue(parts[2]);
    if (deg == null || min == null || sec == null) return null;
    final v = deg + min / 60.0 + sec / 3600.0;
    return negative ? -v : v;
  }
  return null;
}

/// One picked or captured file.
///
/// Native platforms write the file to the app cache folder, so [path] is an
/// absolute filesystem path. Web has no filesystem: [path] is `null` and [uri]
/// is a `blob:` object URL that stays valid until [MediaPicker.clearCache] or
/// [MediaPicker.deleteAsset].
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

  /// Normalized EXIF and GPS metadata when `includeExif` was requested.
  final ExifMetadata? exif;

  /// Default byte count for each chunk yielded by [openRead].
  static const int defaultChunkSize = 64 * 1024;

  final AssetBytesReader? _readBytes;
  final AssetChunkReader? _openRead;

  /// Opaque browser `Blob` or `File` behind this asset on Web, or `null` on
  /// native platforms and fake assets. Import `package:nitro_media_picker/web.dart`
  /// for the typed `web.Blob` and `web.File` getters.
  final Object? webBlob;

  /// Opaque browser `File` when the picked file is returned untouched, or
  /// `null` otherwise. Import `package:nitro_media_picker/web.dart` for the
  /// typed getter.
  final Object? webFile;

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
    AssetChunkReader? openRead,
    this.webBlob,
    this.webFile,
  }) : _readBytes = readBytes,
       _openRead = openRead;

  /// Whether the asset lives in memory (web) rather than on disk.
  bool get isInMemory => path == null;

  /// Duration for videos.
  Duration get duration => Duration(milliseconds: durationMs);

  /// Lower-case extension of [fileName] without the dot, or `''`.
  String get extension {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }

  void _validateRange(int? start, int? end, int chunkSize) {
    if (chunkSize <= 0) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'chunkSize must be greater than zero',
      );
    }
    final from = start ?? 0;
    if (from < 0) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'start must be zero or greater',
      );
    }
    final to = end ?? fileSize;
    if (to < from) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'end must be greater than or equal to start',
      );
    }
    if (from > fileSize || to > fileSize) {
      throw MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'Byte range $from..$to is outside the asset size of $fileSize bytes',
      );
    }
  }

  /// Streams bytes in chunks of at most [chunkSize] bytes.
  ///
  /// [start] is inclusive and defaults to zero. [end] is exclusive and
  /// defaults to [fileSize]. On native platforms this uses a streaming file
  /// read. On Web this slices the browser `Blob` one chunk at a time, so the
  /// whole asset is never materialized in Dart memory unless the caller
  /// collects every chunk. Both bounds are validated against [fileSize].
  Stream<Uint8List> openRead({
    int? start,
    int? end,
    int chunkSize = defaultChunkSize,
  }) {
    _validateRange(start, end, chunkSize);
    final from = start ?? 0;
    final to = end ?? fileSize;
    if (from >= to) return const Stream<Uint8List>.empty();
    final reader = _openRead;
    if (reader != null) {
      final stream = reader(start: from, end: to, chunkSize: chunkSize);
      return _limitChunks(stream, chunkSize);
    }
    return _fallbackChunks(from, to, chunkSize);
  }

  Stream<Uint8List> _limitChunks(
    Stream<Uint8List> source,
    int chunkSize,
  ) async* {
    await for (final chunk in source) {
      if (chunk.isEmpty) continue;
      if (chunk.length <= chunkSize) {
        yield chunk;
        continue;
      }
      for (var offset = 0; offset < chunk.length; offset += chunkSize) {
        final end = math.min(offset + chunkSize, chunk.length);
        yield Uint8List.sublistView(chunk, offset, end);
      }
    }
  }

  Stream<Uint8List> _fallbackChunks(int from, int to, int chunkSize) async* {
    final bytes = await readBytes();
    final stop = math.min(to, bytes.length);
    for (var offset = from; offset < stop; offset += chunkSize) {
      final end = math.min(offset + chunkSize, stop);
      yield Uint8List.sublistView(bytes, offset, end);
    }
  }

  /// Reads a byte range without loading the whole asset.
  ///
  /// [start] is inclusive and [end] is exclusive; `null` reads through
  /// [fileSize]. Returns an empty list when the range is empty. On Web the
  /// bytes come from sliced `Blob` chunks rather than a full `arrayBuffer()`.
  Future<Uint8List> readRange(int start, [int? end]) async {
    _validateRange(start, end, defaultChunkSize);
    final to = end ?? fileSize;
    if (start >= to) return Uint8List(0);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in openRead(start: start, end: to)) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  /// Reads the entire asset bytes. Native platforms read the cache file. Web
  /// reads the stored blob bytes.
  ///
  /// This loads the whole asset into memory. Use [openRead] or [readRange]
  /// when the file may be large.
  Future<Uint8List> readBytes() async {
    final reader = _readBytes;
    if (reader != null) return reader();
    if (_openRead != null) {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in openRead()) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    }
    throw const MediaPickerException(
      MediaPickerErrorCode.unsupportedOperation,
      'This PickedAsset has no byte reader attached',
    );
  }

  /// Writes the asset to [sink] in chunks from [openRead], without loading the
  /// whole asset into memory. The sink is not closed.
  Future<void> pipeTo(StreamSink<List<int>> sink) async {
    await for (final chunk in openRead()) {
      sink.add(chunk);
    }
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
  int get hashCode => Object.hash(
    path,
    uri,
    kind,
    mimeType,
    width,
    height,
    fileSize,
    fileName,
    durationMs,
    assetId,
  );

  @override
  String toString() =>
      'PickedAsset($fileName, ${kind.name}, ${width}x$height, ${fileSize}B)';
}

/// Result of a pick or capture.
class PickResult {
  /// True when the user dismissed the picker or camera without choosing.
  final bool canceled;

  /// Picked assets. Empty when [canceled] is true.
  final List<PickedAsset> assets;

  const PickResult._({required this.canceled, required this.assets});

  /// The user dismissed the picker or camera.
  const PickResult.canceled() : this._(canceled: true, assets: const []);

  /// One or more assets were picked.
  PickResult.picked(List<PickedAsset> assets)
    : this._(canceled: false, assets: List.unmodifiable(assets));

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
  static const canceled = 'E_CANCELED';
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

/// Cancels a pending `pick`/`capture` wait in Dart.
///
/// The OS picker or camera dialog cannot be dismissed programmatically on
/// every platform: cancelling completes the Dart future immediately with
/// [MediaPickerErrorCode.canceled] (`E_CANCELED`) and the native session
/// finishes in the background. A new pick started before that session closes
/// fails with `E_BUSY`. Cancelling an already-completed token is a no-op.
class PickCancelToken {
  final Completer<void> _completer = Completer<void>();

  /// Whether [cancel] has been called.
  bool get isCanceled => _completer.isCompleted;

  /// Completes when [cancel] is called. It never completes otherwise.
  Future<void> get whenCanceled => _completer.future;

  /// Cancels the operation waiting on this token.
  void cancel() {
    if (!_completer.isCompleted) _completer.complete();
  }
}

/// Stage of a pick or capture reported by [MediaPicker.progress].
enum PickStage {
  /// The OS picker or camera UI is open and waiting for the user.
  opening,

  /// Chosen items are being decoded, copied, or processed.
  processing,

  /// The operation finished (see `PickResult`).
  completed,

  /// The user dismissed the picker or camera.
  canceled,

  /// The operation failed.
  failed;

  static PickStage fromRaw(int raw) => switch (raw) {
    1 => PickStage.processing,
    2 => PickStage.completed,
    3 => PickStage.canceled,
    4 => PickStage.failed,
    _ => PickStage.opening,
  };
}

/// Progress event for the current or last pick or capture.
class PickProgress {
  final PickStage stage;

  /// Items processed so far (during [PickStage.processing]).
  final int completed;

  /// Total items being processed. 0 while the picker is still open.
  final int total;

  const PickProgress({required this.stage, this.completed = 0, this.total = 0});

  /// `completed` divided by `total`, clamped to 0 to 1. Returns 0 when
  /// [total] is 0.
  double get fraction =>
      total <= 0 ? 0 : (completed / total).clamp(0, 1).toDouble();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PickProgress &&
          other.stage == stage &&
          other.completed == completed &&
          other.total == total;

  @override
  int get hashCode => Object.hash(stage, completed, total);

  @override
  String toString() => 'PickProgress(${stage.name}, $completed/$total)';
}

/// Event emitted by [MediaPicker.pickStream].
sealed class PickEvent {
  const PickEvent();
}

/// The picker request started.
final class PickStarted extends PickEvent {
  final PickMediaOptions options;
  const PickStarted(this.options);
}

/// A platform progress update for the pick.
final class PickProgressEvent extends PickEvent {
  final PickProgress progress;
  const PickProgressEvent(this.progress);
}

/// One picked asset, emitted in result order before [PickFinished].
final class PickAssetEvent extends PickEvent {
  final PickedAsset asset;
  final int index;
  final int total;
  const PickAssetEvent(this.asset, this.index, this.total);
}

/// The pick operation finished. [result] may be canceled when the user closed
/// the picker without selecting anything.
final class PickFinished extends PickEvent {
  final PickResult result;
  const PickFinished(this.result);
}

/// The pick was canceled through [PickCancelToken] or stream cancellation.
final class PickCanceled extends PickEvent {
  const PickCanceled();
}

/// The pick failed with [error]. The stream closes after this event.
final class PickFailed extends PickEvent {
  final Object error;
  final StackTrace stackTrace;
  const PickFailed(this.error, this.stackTrace);
}

/// Result of [MediaPicker.pruneCache].
class CachePruneResult {
  /// Number of cached files removed.
  final int removedFiles;

  /// Bytes reclaimed by removing those files.
  final int freedBytes;

  const CachePruneResult({
    required this.removedFiles,
    required this.freedBytes,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CachePruneResult &&
          other.removedFiles == removedFiles &&
          other.freedBytes == freedBytes;

  @override
  int get hashCode => Object.hash(removedFiles, freedBytes);

  @override
  String toString() =>
      'CachePruneResult(removedFiles: $removedFiles, freedBytes: $freedBytes)';
}

/// The single error type thrown by this package.
class MediaPickerException implements Exception {
  /// One of [MediaPickerErrorCode].
  final String code;

  final String message;

  /// The original platform exception, when this was mapped from one.
  final Object? cause;

  const MediaPickerException(this.code, this.message, {this.cause});

  /// True when the platform cannot do what was asked, so retrying will not
  /// help. Check [MediaPickerCapabilities] instead of relying on this.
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

Never _invalid(String message) =>
    throw MediaPickerException(MediaPickerErrorCode.invalidOptions, message);

/// Validates processing options. Throws [MediaPickerException] with
/// `E_INVALID_OPTIONS` on an out-of-range value.
MediaProcessingOptions validateProcessingOptions(MediaProcessingOptions p) {
  if (p.quality.isNaN || p.quality < 0 || p.quality > 1) {
    _invalid('quality must be between 0 and 1, got ${p.quality}');
  }
  if (p.maxWidth != null && p.maxWidth! <= 0) {
    _invalid('maxWidth must be positive when set, got ${p.maxWidth}');
  }
  if (p.maxHeight != null && p.maxHeight! <= 0) {
    _invalid('maxHeight must be positive when set, got ${p.maxHeight}');
  }
  if (p.maxVideoDuration != null && p.maxVideoDuration! <= Duration.zero) {
    _invalid(
      'maxVideoDuration must be positive when set, '
      'got ${p.maxVideoDuration}',
    );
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
    _invalid(
      'selectionLimit must be null (platform maximum) or at least 1, '
      'got $limit',
    );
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
