import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'models.dart';
import 'platform.dart';
import 'web_asset.dart';

/// Creates the browser backend. Web needs no WASM module: file/camera inputs
/// plus browser-native decode, resize and encode (OffscreenCanvas).
MediaPickerPlatform createPlatform() => WebMediaPickerPlatform();

class _TrackedBlob {
  _TrackedBlob({
    required this.created,
    required this.size,
    required this.blob,
    required this.fileName,
  });
  final DateTime created;
  final int size;
  final web.Blob blob;
  String fileName;
}

final Map<String, _TrackedBlob> _objectUrls = <String, _TrackedBlob>{};
int _counter = 0;

MediaPickerException _err(String code, String message) =>
    MediaPickerException(code, message);

String _mimeForExtension(String ext) {
  switch (ext.toLowerCase()) {
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'png':
      return 'image/png';
    case 'webp':
      return 'image/webp';
    case 'gif':
      return 'image/gif';
    case 'heic':
    case 'heif':
      return 'image/heic';
    case 'mp4':
    case 'm4v':
      return 'video/mp4';
    case 'mov':
      return 'video/quicktime';
    case 'webm':
      return 'video/webm';
    default:
      return 'application/octet-stream';
  }
}

String _extensionForMime(String mime, {String fallback = 'bin'}) {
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
    case 'video/mp4':
      return 'mp4';
    case 'video/quicktime':
      return 'mov';
    case 'video/webm':
      return 'webm';
    default:
      final slash = mime.indexOf('/');
      if (slash >= 0 && slash + 1 < mime.length) {
        return mime.substring(slash + 1);
      }
      return fallback;
  }
}

String _registerUrl(web.Blob blob, {String fileName = ''}) {
  final url = web.URL.createObjectURL(blob);
  _objectUrls[url] = _TrackedBlob(
    created: DateTime.now(),
    size: blob.size,
    blob: blob,
    fileName: fileName,
  );
  return url;
}

void _revokeUrl(String url) {
  _objectUrls.remove(url);
  try {
    web.URL.revokeObjectURL(url);
  } catch (_) {}
}

Future<Uint8List> _bytesOf(web.Blob blob) async {
  final buffer = await blob.arrayBuffer().toDart;
  return buffer.toDart.asUint8List();
}

/// Streams [blob] in slices of at most [chunkSize], so the browser reads only
/// one chunk into Dart memory at a time.
Stream<Uint8List> _blobChunks(
  web.Blob blob, {
  int? start,
  int? end,
  required int chunkSize,
}) async* {
  final from = start ?? 0;
  final to = end ?? blob.size;
  for (var offset = from; offset < to; offset += chunkSize) {
    final next = math.min(offset + chunkSize, to);
    final slice = blob.slice(offset, next);
    final buffer = await slice.arrayBuffer().toDart;
    yield buffer.toDart.asUint8List();
  }
}

Future<void> _awaitElement(web.HTMLImageElement img) async {
  try {
    await img.decode().toDart;
  } catch (e) {
    throw _err(
      MediaPickerErrorCode.processingFailed,
      'The browser could not decode this image',
    );
  }
}

Future<({int width, int height})> _imageSize(web.Blob blob) async {
  final url = web.URL.createObjectURL(blob);
  try {
    final img =
        web.HTMLImageElement()
          ..src = url
          ..decoding = 'async';
    await _awaitElement(img);
    return (width: img.naturalWidth, height: img.naturalHeight);
  } finally {
    web.URL.revokeObjectURL(url);
  }
}

Future<({int width, int height, int durationMs})> _videoInfo(
  web.Blob blob,
) async {
  final url = web.URL.createObjectURL(blob);
  try {
    final video =
        web.HTMLVideoElement()
          ..src = url
          ..preload = 'metadata'
          ..muted = true;
    final completer = Completer<void>();
    late final JSFunction onLoaded;
    late final JSFunction onError;
    onLoaded =
        ((web.Event _) {
          if (!completer.isCompleted) completer.complete();
        }).toJS;
    onError =
        ((web.Event _) {
          if (!completer.isCompleted) {
            completer.completeError(
              _err(
                MediaPickerErrorCode.processingFailed,
                'The browser could not read this video',
              ),
            );
          }
        }).toJS;
    video.addEventListener('loadedmetadata', onLoaded);
    video.addEventListener('error', onError);
    try {
      await completer.future.timeout(const Duration(seconds: 30));
    } finally {
      video.removeEventListener('loadedmetadata', onLoaded);
      video.removeEventListener('error', onError);
    }
    final ms = video.duration.isFinite ? (video.duration * 1000).round() : 0;
    return (width: video.videoWidth, height: video.videoHeight, durationMs: ms);
  } finally {
    web.URL.revokeObjectURL(url);
  }
}

Future<bool> _isAnimatedBlob(web.Blob blob, String mime) async {
  final lower = mime.toLowerCase();
  if (lower != 'image/gif' && lower != 'image/webp' && lower != 'image/png') {
    return false;
  }
  try {
    const probeBytes = 64 * 1024;
    final probe = blob.size <= probeBytes ? blob : blob.slice(0, probeBytes);
    final b = await _bytesOf(probe);
    if (lower == 'image/gif') {
      if (b.length < 13) return false;
      var offset = 13;
      final globalTable = (b[10] & 0x80) != 0;
      if (globalTable) offset += 3 * (1 << ((b[10] & 0x07) + 1));
      var frames = 0;
      while (offset < b.length) {
        final block = b[offset++];
        if (block == 0x3B) break;
        if (block == 0x21) {
          if (offset >= b.length) break;
          offset += 1; // extension label
          while (offset < b.length) {
            final size = b[offset++];
            if (size == 0) break;
            offset += size;
          }
        } else if (block == 0x2C) {
          frames += 1;
          if (frames > 1) return true;
          if (offset + 9 > b.length) break;
          final flags = b[offset + 8];
          offset += 9;
          if ((flags & 0x80) != 0) {
            offset += 3 * (1 << ((flags & 0x07) + 1));
          }
          offset += 1; // LZW min code size
          while (offset < b.length) {
            final size = b[offset++];
            if (size == 0) break;
            offset += size;
          }
        } else {
          break;
        }
      }
      return false;
    }
    if (lower == 'image/png') {
      for (var i = 0; i + 4 <= b.length; i++) {
        if (b[i] == 0x61 &&
            b[i + 1] == 0x63 &&
            b[i + 2] == 0x54 &&
            b[i + 3] == 0x4C) {
          return true;
        }
      }
      return false;
    }
    // WebP: VP8X animation flag (0x02) or an ANIM chunk.
    if (b.length >= 21 &&
        b[12] == 0x56 &&
        b[13] == 0x50 &&
        b[14] == 0x38 &&
        b[15] == 0x58) {
      return b[20] & 0x02 != 0;
    }
    for (var i = 12; i + 4 <= b.length; i++) {
      if (b[i] == 0x41 &&
          b[i + 1] == 0x4E &&
          b[i + 2] == 0x49 &&
          b[i + 3] == 0x4D) {
        return true;
      }
    }
    return false;
  } catch (_) {
    return false;
  }
}

class _WebGeometry {
  const _WebGeometry({
    required this.sx,
    required this.sy,
    required this.sw,
    required this.sh,
    required this.targetW,
    required this.targetH,
    required this.changed,
  });

  final int sx;
  final int sy;
  final int sw;
  final int sh;
  final int targetW;
  final int targetH;
  final bool changed;
}

_WebGeometry _webGeometry(int srcW, int srcH, MediaProcessingOptions options) {
  var left = 0.0;
  var top = 0.0;
  var right = 1.0;
  var bottom = 1.0;
  final crop = options.crop;
  if (crop != null) {
    left = crop.left;
    top = crop.top;
    right = crop.right;
    bottom = crop.bottom;
  }

  void centerCropToRatio(double ratio) {
    final w = right - left;
    final h = bottom - top;
    final current = (w * srcW) / (h * srcH);
    if (current > ratio) {
      final newW = h * srcH * ratio / srcW;
      final dx = (w - newW) / 2;
      left += dx;
      right -= dx;
    } else if (current < ratio) {
      final newH = w * srcW / ratio / srcH;
      final dy = (h - newH) / 2;
      top += dy;
      bottom -= dy;
    }
  }

  final aspect = options.aspectRatio;
  if (aspect != null) centerCropToRatio(aspect);
  final boxW = options.effectiveMaxWidth;
  final boxH = options.effectiveMaxHeight;
  final cover = options.fit == ImageFit.cover && boxW != null && boxH != null;
  if (cover) centerCropToRatio(boxW / boxH);

  final sx = (left * srcW).round().clamp(0, srcW - 1);
  final sy = (top * srcH).round().clamp(0, srcH - 1);
  final ex = (right * srcW).round().clamp(sx + 1, srcW);
  final ey = (bottom * srcH).round().clamp(sy + 1, srcH);
  final sw = ex - sx;
  final sh = ey - sy;

  var scale = 1.0;
  if (cover) {
    scale = math.max(boxW / sw, boxH / sh);
  } else {
    if (boxW != null && sw > boxW) scale = boxW / sw;
    if (boxH != null && sh > boxH) {
      scale = math.min(scale, boxH / sh);
    }
  }
  if (scale > 1.0) scale = 1.0;
  final targetW = (sw * scale).round().clamp(1, sw);
  final targetH = (sh * scale).round().clamp(1, sh);
  return _WebGeometry(
    sx: sx,
    sy: sy,
    sw: sw,
    sh: sh,
    targetW: targetW,
    targetH: targetH,
    changed:
        sx != 0 ||
        sy != 0 ||
        sw != srcW ||
        sh != srcH ||
        targetW != srcW ||
        targetH != srcH,
  );
}

Future<web.Blob> _encodeImage(
  web.Blob source,
  MediaProcessingOptions options,
  String sourceMime,
) async {
  final url = web.URL.createObjectURL(source);
  try {
    final img =
        web.HTMLImageElement()
          ..src = url
          ..decoding = 'async';
    await _awaitElement(img);
    final srcW = img.naturalWidth;
    final srcH = img.naturalHeight;
    if (srcW <= 0 || srcH <= 0) {
      throw _err(
        MediaPickerErrorCode.processingFailed,
        'Image has invalid dimensions',
      );
    }
    final geometry = _webGeometry(srcW, srcH, options);
    final noReencode =
        options.format == OutputFormat.original &&
        !geometry.changed &&
        !options.stripMetadata;
    if (noReencode) return source;

    if (options.preserveAnimation &&
        await _isAnimatedBlob(source, sourceMime)) {
      throw _err(
        MediaPickerErrorCode.unsupportedOperation,
        'Animated images cannot be transformed while preserveAnimation is true; '
        'set preserveAnimation: false to flatten the animation',
      );
    }

    final String mime;
    switch (options.format) {
      case OutputFormat.jpeg:
        mime = 'image/jpeg';
      case OutputFormat.png:
        mime = 'image/png';
      case OutputFormat.heic:
        // Unreachable: MediaPicker rejects HEIC on web before this point.
        throw _err(
          MediaPickerErrorCode.unsupportedFormat,
          'HEIC output is not supported on web',
        );
      case OutputFormat.webp:
        mime = 'image/webp';
      case OutputFormat.original:
        mime =
            const {
                  'image/jpeg': 'image/jpeg',
                  'image/png': 'image/png',
                }.containsKey(sourceMime)
                ? sourceMime
                : 'image/jpeg';
    }

    final canvas = web.OffscreenCanvas(geometry.targetW, geometry.targetH);
    final ctx =
        canvas.getContext('2d') as web.OffscreenCanvasRenderingContext2D?;
    if (ctx == null) {
      throw _err(
        MediaPickerErrorCode.processingFailed,
        'Canvas 2D is not available in this browser',
      );
    }
    ctx.drawImage(
      img,
      geometry.sx,
      geometry.sy,
      geometry.sw,
      geometry.sh,
      0,
      0,
      geometry.targetW,
      geometry.targetH,
    );
    final encodeOptions = web.ImageEncodeOptions(
      type: mime,
      quality: mime == 'image/png' ? 1 : options.quality,
    );
    final blob = await canvas.convertToBlob(encodeOptions).toDart;
    if (mime == 'image/webp' && blob.type != 'image/webp') {
      // Browsers without a WebP encoder silently fall back to PNG.
      throw _err(
        MediaPickerErrorCode.unsupportedFormat,
        'This browser cannot encode WebP images; use OutputFormat.jpeg or png',
      );
    }
    return blob;
  } finally {
    web.URL.revokeObjectURL(url);
  }
}

Future<PickedAsset> _assetFromBlob(
  web.Blob blob, {
  required String fileName,
  required MediaKind kind,
  required MediaProcessingOptions options,
  String? assetId,
  web.File? sourceFile,
}) async {
  final declaredMime =
      blob.type.isEmpty
          ? _mimeForExtension(fileName.split('.').last)
          : blob.type;
  final isVideo = kind == MediaKind.video || declaredMime.startsWith('video/');
  if (isVideo) {
    final info = await _videoInfo(blob);
    final url = _registerUrl(blob, fileName: fileName);
    return PickedAsset(
      uri: url,
      kind: MediaKind.video,
      mimeType: declaredMime,
      width: info.width,
      height: info.height,
      fileSize: blob.size,
      fileName: fileName,
      durationMs: info.durationMs,
      assetId: assetId,
      exif:
          options.includeExif
              ? ExifMetadata.fromMap(<String, dynamic>{
                'ImageWidth': info.width,
                'ImageHeight': info.height,
              })
              : null,
      readBytes: () => _bytesOf(blob),
      openRead:
          ({int? start, int? end, required int chunkSize}) =>
              _blobChunks(blob, start: start, end: end, chunkSize: chunkSize),
      release: () async => _revokeUrl(url),
      webBlob: blob,
      webFile: sourceFile,
    );
  }

  final before = await _imageSize(blob);
  final encoded = await _encodeImage(blob, options, declaredMime);
  final passthrough =
      identical(encoded, blob) && options.format == OutputFormat.original;
  final after = passthrough ? before : await _imageSize(encoded);
  final outMime =
      encoded.type.isEmpty
          ? switch (options.format) {
            OutputFormat.png => 'image/png',
            OutputFormat.webp => 'image/webp',
            OutputFormat.original => declaredMime,
            _ => 'image/jpeg',
          }
          : encoded.type;
  final extension = _extensionForMime(outMime);
  final outName =
      passthrough
          ? fileName
          : 'mmp_${DateTime.now().millisecondsSinceEpoch}_${_counter += 1}.$extension';
  final url = _registerUrl(encoded, fileName: outName);
  ExifMetadata? exif;
  if (options.includeExif) {
    // Browsers strip metadata from canvas-encoded output, so read what the
    // browser can from the source bytes (JPEG EXIF subset) and always report
    // displayed dimensions. EXIF APP1 lives near the start, so probe a bounded
    // prefix instead of materializing a potentially huge image.
    final map = <String, dynamic>{
      'ImageWidth': after.width,
      'ImageHeight': after.height,
    };
    try {
      const exifProbeBytes = 256 * 1024;
      final probe =
          blob.size <= exifProbeBytes ? blob : blob.slice(0, exifProbeBytes);
      final parsed = _parseJpegExif(await _bytesOf(probe));
      if (parsed.isNotEmpty) map.addAll(parsed);
    } catch (_) {}
    map['ImageWidth'] = after.width;
    map['ImageHeight'] = after.height;
    exif = ExifMetadata.fromMap(map);
  }
  return PickedAsset(
    uri: url,
    kind: MediaKind.image,
    mimeType: outMime,
    width: after.width,
    height: after.height,
    fileSize: encoded.size,
    fileName: outName,
    durationMs: 0,
    assetId: assetId,
    exif: exif,
    readBytes: () => _bytesOf(encoded),
    openRead:
        ({int? start, int? end, required int chunkSize}) =>
            _blobChunks(encoded, start: start, end: end, chunkSize: chunkSize),
    release: () async => _revokeUrl(url),
    webBlob: encoded,
    webFile: passthrough ? sourceFile : null,
  );
}

Future<List<web.File>> _showFileInput({
  required String accept,
  required bool multiple,
  String? capture,
}) {
  final completer = Completer<List<web.File>>();
  final input =
      web.HTMLInputElement()
        ..type = 'file'
        ..accept = accept
        ..multiple = multiple
        ..style.display = 'none';
  if (capture != null) input.capture = capture;
  web.document.body?.appendChild(input);

  late final JSFunction onChange;
  late final JSFunction onCancel;
  late final JSFunction onFocus;
  Timer? cancelTimer;
  void finish(List<web.File> files) {
    if (completer.isCompleted) return;
    cancelTimer?.cancel();
    input.removeEventListener('change', onChange);
    input.removeEventListener('cancel', onCancel);
    web.window.removeEventListener('focus', onFocus);
    input.remove();
    completer.complete(files);
  }

  onChange =
      ((web.Event _) {
        final list = input.files;
        final files = <web.File>[];
        if (list != null) {
          for (var i = 0; i < list.length; i++) {
            final f = list.item(i);
            if (f != null) files.add(f);
          }
        }
        finish(files);
      }).toJS;
  onCancel = ((web.Event _) => finish(const <web.File>[])).toJS;
  // Browsers without the `cancel` event on file inputs (older Safari/Firefox)
  // regain window focus when the dialog closes. Give `change` a moment to
  // arrive, then treat an empty selection as a cancel.
  onFocus =
      ((web.Event _) {
        cancelTimer?.cancel();
        cancelTimer = Timer(const Duration(milliseconds: 350), () {
          final list = input.files;
          if (list == null || list.length == 0) finish(const <web.File>[]);
        });
      }).toJS;
  input.addEventListener('change', onChange);
  input.addEventListener('cancel', onCancel);
  web.window.addEventListener('focus', onFocus);
  input.click();
  return completer.future;
}

String _acceptFor(List<MediaKind> kinds) {
  final hasImage = kinds.contains(MediaKind.image);
  final hasVideo = kinds.contains(MediaKind.video);
  if (hasImage && hasVideo) return 'image/*,video/*';
  return hasVideo ? 'video/*' : 'image/*';
}

class WebMediaPickerPlatform
    implements
        MediaPickerPlatform,
        MediaSourceProcessor,
        AssetHandleResolver,
        CacheInspector,
        StreamingAssetSaver,
        MediaClipboardReader {
  WebMediaPickerPlatform();

  static const _capabilities = MediaPickerCapabilities(
    platform: 'web',
    canPick: true,
    // `input[capture]` opens the camera on mobile browsers; on desktop it
    // falls back to the file chooser, so capture is best-effort.
    canCapture: true,
    supportsVideo: true,
    supportsMultiSelect: true,
    supportsOrderedSelection: false,
    // Browsers have no HEIC encoder (Safari can decode, not encode).
    supportsHeicOutput: false,
    // Canvas encodes WebP in Chromium/Firefox; checked again at encode time.
    supportsWebpOutput: true,
    supportsVideoThumbnails: true,
    supportsVideoTrimming: false,
    supportsPendingResult: false,
    // JPEG EXIF subset only; PNG/WebP carry no metadata through the canvas.
    supportsExif: true,
    // Canvas re-encoding strips metadata; passthrough keeps original bytes.
    supportsExifWrite: false,
    supportsSaveToGallery: false,
  );

  static bool _busy = false;
  final StreamController<PickProgress> _progressController =
      StreamController<PickProgress>.broadcast();

  void _emitProgress(PickStage stage, [int completed = 0, int total = 0]) {
    if (!_progressController.isClosed) {
      _progressController.add(
        PickProgress(stage: stage, completed: completed, total: total),
      );
    }
  }

  Future<T> _exclusive<T>(Future<T> Function() run) async {
    if (_busy) {
      throw _err(
        MediaPickerErrorCode.busy,
        'A picker or camera from nitro_media_picker is already open',
      );
    }
    _busy = true;
    try {
      return await run();
    } finally {
      _busy = false;
    }
  }

  @override
  Future<MediaPickerCapabilities> capabilities() async => _capabilities;

  @override
  Stream<PickProgress> get progress => _progressController.stream;

  @override
  Future<PickResult> pickMedia(PickMediaOptions options) =>
      _exclusive(() async {
        _emitProgress(PickStage.opening);
        try {
          final accept = _acceptFor(options.mediaKinds);
          final files = await _showFileInput(
            accept: accept,
            multiple: options.selectionLimit != 1,
          );
          if (files.isEmpty) {
            _emitProgress(PickStage.canceled);
            return const PickResult.canceled();
          }
          var selected = files;
          final limit = options.selectionLimit;
          if (limit != null && files.length > limit) {
            selected = files.take(limit).toList();
          }
          _emitProgress(PickStage.processing, 0, selected.length);
          final assets = <PickedAsset>[];
          for (final file in selected) {
            final mime =
                file.type.isEmpty
                    ? _mimeForExtension(file.name.split('.').last)
                    : file.type;
            final kind =
                mime.startsWith('video/') ? MediaKind.video : MediaKind.image;
            if (!options.mediaKinds.contains(kind)) {
              throw _err(
                MediaPickerErrorCode.unsupportedMedia,
                'Picked item is not one of the requested media kinds',
              );
            }
            assets.add(
              await _assetFromBlob(
                file,
                fileName: file.name,
                kind: kind,
                options: options.processing,
                sourceFile: file,
              ),
            );
            _emitProgress(PickStage.processing, assets.length, selected.length);
          }
          _emitProgress(PickStage.completed, assets.length, selected.length);
          return PickResult.picked(assets);
        } catch (_) {
          _emitProgress(PickStage.failed);
          rethrow;
        }
      });

  @override
  Future<PickResult> captureMedia(
    CaptureMediaOptions options,
  ) => _exclusive(() async {
    _emitProgress(PickStage.opening);
    try {
      final accept = options.kind == MediaKind.video ? 'video/*' : 'image/*';
      final files = await _showFileInput(
        accept: accept,
        multiple: false,
        capture: options.camera == CameraDevice.front ? 'user' : 'environment',
      );
      if (files.isEmpty) {
        _emitProgress(PickStage.canceled);
        return const PickResult.canceled();
      }
      _emitProgress(PickStage.processing, 0, 1);
      final file = files.first;
      final asset = await _assetFromBlob(
        file,
        fileName: file.name,
        kind: options.kind,
        options: options.processing,
        sourceFile: file,
      );
      _emitProgress(PickStage.completed, 1, 1);
      return PickResult.picked([asset]);
    } catch (_) {
      _emitProgress(PickStage.failed);
      rethrow;
    }
  });

  @override
  bool get hasPendingPick => false;

  @override
  Future<PickResult?> takePendingResult(Duration timeout) async => null;

  @override
  Future<int> clearCache() async {
    final urls = _objectUrls.keys.toList();
    for (final url in urls) {
      _revokeUrl(url);
    }
    return urls.length;
  }

  @override
  Future<CachePruneResult> pruneCache({Duration? maxAge, int? maxBytes}) async {
    final entries =
        _objectUrls.entries.toList()
          ..sort((a, b) => a.value.created.compareTo(b.value.created));
    var removed = 0;
    var freed = 0;
    final cutoff = maxAge == null ? null : DateTime.now().subtract(maxAge);
    final remaining = <MapEntry<String, _TrackedBlob>>[];
    for (final entry in entries) {
      if (cutoff != null && entry.value.created.isBefore(cutoff)) {
        freed += entry.value.size;
        removed += 1;
        _revokeUrl(entry.key);
      } else {
        remaining.add(entry);
      }
    }
    var remainingBytes = remaining.fold<int>(
      0,
      (sum, entry) => sum + entry.value.size,
    );
    if (maxBytes != null) {
      for (final entry in remaining) {
        if (remainingBytes <= maxBytes) break;
        remainingBytes -= entry.value.size;
        freed += entry.value.size;
        removed += 1;
        _revokeUrl(entry.key);
      }
    }
    return CachePruneResult(removedFiles: removed, freedBytes: freed);
  }

  @override
  Future<void> deleteAsset(PickedAsset asset) async {
    if (_objectUrls.containsKey(asset.uri)) {
      _revokeUrl(asset.uri);
    }
  }

  @override
  Future<MediaCacheInfo> cacheInfo() async {
    final entries =
        _objectUrls.values.toList()
          ..sort((a, b) => a.created.compareTo(b.created));
    if (entries.isEmpty) return MediaCacheInfo.empty;
    return MediaCacheInfo(
      fileCount: entries.length,
      totalBytes: entries.fold<int>(0, (sum, e) => sum + e.size),
      oldest: entries.first.created,
      newest: entries.last.created,
    );
  }

  @override
  Future<List<CachedAssetInfo>> listCachedAssets() async {
    final entries =
        _objectUrls.entries.toList()
          ..sort((a, b) => a.value.created.compareTo(b.value.created));
    return [
      for (final entry in entries)
        CachedAssetInfo(
          uri: entry.key,
          fileName:
              entry.value.fileName.isNotEmpty
                  ? entry.value.fileName
                  : entry.key,
          sizeBytes: entry.value.size,
          created: entry.value.created,
          modified: entry.value.created,
        ),
    ];
  }

  @override
  Future<PickedAsset> openAssetHandle(PickedAssetHandle handle) async {
    final tracked = _objectUrls[handle.uri];
    if (tracked == null) {
      throw MediaPickerException(
        MediaPickerErrorCode.processingFailed,
        'The Web asset handle is no longer cached: ${handle.uri}',
        operation: MediaPickerErrorOperation.openHandle,
        details: {'uri': handle.uri},
      );
    }
    final blob = tracked.blob;
    return PickedAsset(
      path: null,
      uri: handle.uri,
      kind: handle.kind,
      mimeType: handle.mimeType,
      width: handle.width,
      height: handle.height,
      fileSize: handle.fileSize,
      fileName: handle.fileName,
      durationMs: handle.durationMs,
      assetId: handle.assetId,
      readBytes: () => _bytesOf(blob),
      openRead:
          ({int? start, int? end, required int chunkSize}) =>
              _blobChunks(blob, start: start, end: end, chunkSize: chunkSize),
      release: () async => _revokeUrl(handle.uri),
      webBlob: blob,
    );
  }

  @override
  Future<void> saveAssetStream(
    PickedAsset asset, {
    String? path,
    required int chunkSize,
    required void Function(int completed, int total) onProgress,
    required PickCancelToken cancelToken,
  }) async {
    if (chunkSize <= 0) {
      throw const MediaPickerException(
        MediaPickerErrorCode.invalidOptions,
        'chunkSize must be greater than zero',
      );
    }
    if (cancelToken.isCanceled) {
      throw const MediaPickerException(
        MediaPickerErrorCode.canceled,
        'The save was canceled before it started',
      );
    }
    onProgress(0, asset.fileSize);
    if (cancelToken.isCanceled) {
      throw const MediaPickerException(
        MediaPickerErrorCode.canceled,
        'The save was canceled',
      );
    }
    await saveAsset(asset, path: path);
    onProgress(asset.fileSize, asset.fileSize);
  }

  @override
  Future<MediaSource?> readClipboardMedia({
    String? fileName,
    MediaKind? kind,
  }) async {
    try {
      final items = (await web.window.navigator.clipboard.read().toDart).toDart;
      for (final item in items) {
        final types = item.types.toDart;
        for (final type in types) {
          final mime = type.toDart;
          if (!mime.startsWith('image/') && !mime.startsWith('video/')) {
            continue;
          }
          final blob = await item.getType(mime).toDart;
          final ext = _extensionForMime(mime);
          return WebBlobMediaSource(
            blob,
            fileName:
                (fileName != null && fileName.isNotEmpty)
                    ? fileName
                    : 'clipboard.$ext',
            kind:
                kind ??
                (mime.startsWith('video/') ? MediaKind.video : MediaKind.image),
          );
        }
      }
      return null;
    } catch (e) {
      throw MediaPickerException(
        MediaPickerErrorCode.permissionDenied,
        'Could not read media from the clipboard: $e',
        operation: MediaPickerErrorOperation.clipboard,
        cause: e,
      );
    }
  }

  @override
  Future<bool> saveToGallery(PickedAsset asset) async {
    throw _err(
      MediaPickerErrorCode.unsupportedOperation,
      'Saving to the gallery is not supported on web; use saveAsset to '
      'download the file instead',
    );
  }

  @override
  Future<bool> cancelActivePicker() async => false;

  @override
  Future<void> saveAsset(PickedAsset asset, {String? path}) async {
    final anchor =
        web.HTMLAnchorElement()
          ..href = asset.uri
          ..download = asset.fileName
          ..style.display = 'none';
    web.document.body?.appendChild(anchor);
    try {
      anchor.click();
    } finally {
      anchor.remove();
    }
  }

  @override
  Future<PickedAsset> processFile(
    String path,
    MediaProcessingOptions options,
  ) async {
    throw _err(
      MediaPickerErrorCode.unsupportedOperation,
      'processFile needs a filesystem, which the browser does not expose. '
      'Use processUri for a fetchable URL or processBytes for file bytes.',
    );
  }

  @override
  Future<PickedAsset> processUri(
    String uri,
    MediaProcessingOptions options,
  ) async {
    _emitProgress(PickStage.processing, 0, 1);
    try {
      final asset = await _processUri(uri, options);
      _emitProgress(PickStage.completed, 1, 1);
      return asset;
    } catch (_) {
      _emitProgress(PickStage.failed);
      rethrow;
    }
  }

  Future<PickedAsset> _processUri(
    String uri,
    MediaProcessingOptions options,
  ) async {
    final web.Response response;
    try {
      response = await web.window.fetch(uri.toJS).toDart;
    } catch (e) {
      throw _err(
        MediaPickerErrorCode.processingFailed,
        'Could not fetch $uri: $e',
      );
    }
    if (!response.ok) {
      throw _err(
        MediaPickerErrorCode.processingFailed,
        'Could not fetch $uri (${response.status})',
      );
    }
    final blob = await response.blob().toDart;
    final segments = Uri.tryParse(uri)?.pathSegments;
    final name =
        (segments != null && segments.isNotEmpty) ? segments.last : 'media';
    final ext = name.contains('.') ? name.split('.').last : '';
    final mime = blob.type.isEmpty ? _mimeForExtension(ext) : blob.type;
    final kind = mime.startsWith('video/') ? MediaKind.video : MediaKind.image;
    return _assetFromBlob(
      blob,
      fileName: name.isEmpty ? 'media' : name,
      kind: kind,
      options: options,
    );
  }

  @override
  Future<PickedAsset> processMediaSource(
    MediaSource source,
    MediaProcessingOptions options,
  ) async {
    if (source is WebFileMediaSource) {
      return _processWebBlob(
        source.file,
        fileName: source.file.name,
        options: options,
        sourceFile: source.file,
      );
    }
    if (source is WebBlobMediaSource) {
      final blob = source.blob;
      final name =
          (source.fileName != null && source.fileName!.isNotEmpty)
              ? source.fileName!
              : 'media';
      return _processWebBlob(
        blob,
        fileName: name,
        options: options,
        kind: source.kind,
      );
    }
    throw _err(
      MediaPickerErrorCode.unsupportedOperation,
      'This media source is not supported on web',
    );
  }

  Future<PickedAsset> _processWebBlob(
    web.Blob blob, {
    required String fileName,
    required MediaProcessingOptions options,
    web.File? sourceFile,
    MediaKind? kind,
  }) async {
    _emitProgress(PickStage.processing, 0, 1);
    try {
      final ext = fileName.contains('.') ? fileName.split('.').last : '';
      final mime = blob.type.isEmpty ? _mimeForExtension(ext) : blob.type;
      final resolvedKind =
          kind ??
          (mime.startsWith('video/') ? MediaKind.video : MediaKind.image);
      final asset = await _assetFromBlob(
        blob,
        fileName: fileName,
        kind: resolvedKind,
        options: options,
        sourceFile: sourceFile,
      );
      _emitProgress(PickStage.completed, 1, 1);
      return asset;
    } catch (_) {
      _emitProgress(PickStage.failed);
      rethrow;
    }
  }

  @override
  Future<Uint8List> videoThumbnail(
    PickedAsset asset, {
    required int maxDimension,
    required int timeMs,
  }) => _videoThumbnail(asset.uri, maxDimension, timeMs);

  @override
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension,
    MediaProcessingOptions options,
  ) async {
    _emitProgress(PickStage.processing, 0, 1);
    try {
      final asset = await _processBytes(data, fileExtension, options);
      _emitProgress(PickStage.completed, 1, 1);
      return asset;
    } catch (_) {
      _emitProgress(PickStage.failed);
      rethrow;
    }
  }

  Future<PickedAsset> _processBytes(
    Uint8List data,
    String fileExtension,
    MediaProcessingOptions options,
  ) async {
    final mime = _mimeForExtension(fileExtension);
    final bytes = data.toJS;
    final file = web.File(
      [bytes].toJS,
      'image.$fileExtension',
      web.FilePropertyBag(type: mime),
    );
    return _assetFromBlob(
      file,
      fileName: 'image.$fileExtension',
      kind: MediaKind.image,
      options: options,
      sourceFile: file,
    );
  }
}

/// Minimal JPEG EXIF reader for the web backend: returns a JSON-friendly map
/// of the common tags (Make, Model, Orientation, timestamps) when found.
Map<String, dynamic> _parseJpegExif(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return const {};
  var offset = 2;
  while (offset + 4 <= bytes.length) {
    if (bytes[offset] != 0xFF) break;
    final marker = bytes[offset + 1];
    if (marker == 0xD9 || marker == 0xDA) break;
    if (offset + 4 > bytes.length) break;
    final len = (bytes[offset + 2] << 8) | bytes[offset + 3];
    if (len < 2 || offset + 2 + len > bytes.length) break;
    if (marker == 0xE1 && len >= 10) {
      final start = offset + 4;
      if (bytes[start] == 0x45 &&
          bytes[start + 1] == 0x78 &&
          bytes[start + 2] == 0x69 &&
          bytes[start + 3] == 0x66) {
        return _readTiff(bytes, start + 6);
      }
    }
    offset += 2 + len;
  }
  return const {};
}

Map<String, dynamic> _readTiff(Uint8List b, int tiff) {
  if (tiff + 8 > b.length) return const {};
  final little = b[tiff] == 0x49;
  int u16(int o) =>
      little ? (b[o] | (b[o + 1] << 8)) : ((b[o] << 8) | b[o + 1]);
  int u32(int o) =>
      little
          ? (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24))
          : ((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]);
  if (u16(tiff + 2) != 42) return const {};
  final ifd = tiff + u32(tiff + 4);
  if (ifd + 2 > b.length) return const {};
  final count = u16(ifd);
  const names = <int, String>{
    0x010F: 'Make',
    0x0110: 'Model',
    0x0112: 'Orientation',
    0x0132: 'DateTime',
    0x9003: 'DateTimeOriginal',
    0x829A: 'ExposureTime',
    0x829D: 'FNumber',
    0x8827: 'ISOSpeedRatings',
    0x920A: 'FocalLength',
    0x0100: 'ImageWidth',
    0x0101: 'ImageHeight',
  };
  final out = <String, dynamic>{};
  String readAscii(int off, int n) {
    final codes = <int>[];
    for (var i = 0; i < n && off + i < b.length; i++) {
      final c = b[off + i];
      if (c == 0) break;
      codes.add(c);
    }
    return String.fromCharCodes(codes).trim();
  }

  num? readNumber(int type, int n, int valueOff) {
    if (type == 3) return u16(valueOff);
    if (type == 4) return u32(valueOff);
    if (type == 5) {
      final num = u32(valueOff);
      final den = u32(valueOff + 4);
      return den == 0 ? null : num / den;
    }
    return null;
  }

  for (var i = 0; i < count; i++) {
    final e = ifd + 2 + i * 12;
    if (e + 12 > b.length) break;
    final tag = u16(e);
    final type = u16(e + 2);
    final n = u32(e + 4);
    final valueOff =
        (type == 2 && n > 4) || (type == 7) ? tiff + u32(e + 8) : e + 8;
    final name = names[tag];
    if (name == null) continue;
    if (type == 2) {
      final s = readAscii(valueOff, n);
      if (s.isNotEmpty) out[name] = s;
    } else {
      final num = readNumber(type, n, valueOff);
      if (num != null) out[name] = num;
    }
  }
  return out;
}

/// Extracts a JPEG frame from a video URL via HTMLVideoElement + OffscreenCanvas.
Future<Uint8List> _videoThumbnail(String uri, int maxDimension, int timeMs) {
  final completer = Completer<Uint8List>();
  final video =
      web.HTMLVideoElement()
        ..src = uri
        ..muted = true
        ..preload = 'auto';
  video.style.display = 'none';
  web.document.body?.appendChild(video);

  Timer? timeout;
  late final JSFunction onLoaded;
  late final JSFunction onSeeked;
  late final JSFunction onError;
  var capturing = false;

  void cleanup() {
    timeout?.cancel();
    video.removeEventListener('loadedmetadata', onLoaded);
    video.removeEventListener('seeked', onSeeked);
    video.removeEventListener('error', onError);
    video.remove();
  }

  void fail(String message) {
    if (completer.isCompleted) return;
    cleanup();
    completer.completeError(
      _err(MediaPickerErrorCode.processingFailed, message),
    );
  }

  Future<void> capture() async {
    if (capturing || completer.isCompleted) return;
    capturing = true;
    try {
      final w = video.videoWidth;
      final h = video.videoHeight;
      if (w <= 0 || h <= 0) {
        fail('Video has invalid dimensions');
        return;
      }
      final scale = math.min(1.0, maxDimension / math.max(w, h));
      final tw = math.max(1, (w * scale).round());
      final th = math.max(1, (h * scale).round());
      final canvas = web.OffscreenCanvas(tw, th);
      final ctx =
          canvas.getContext('2d') as web.OffscreenCanvasRenderingContext2D?;
      if (ctx == null) {
        fail('Canvas 2D is not available in this browser');
        return;
      }
      ctx.drawImage(video, 0, 0, tw, th);
      final blob =
          await canvas
              .convertToBlob(
                web.ImageEncodeOptions(type: 'image/jpeg', quality: 0.8),
              )
              .toDart;
      final buffer = await blob.arrayBuffer().toDart;
      if (completer.isCompleted) return;
      cleanup();
      completer.complete(buffer.toDart.asUint8List());
    } catch (e) {
      fail('Could not generate video thumbnail: $e');
    }
  }

  onLoaded =
      ((web.Event _) {
        try {
          final durationMs =
              video.duration.isFinite
                  ? (video.duration * 1000).round()
                  : timeMs;
          final maxTarget = durationMs > 0 ? durationMs - 1 : 0;
          final target = timeMs.clamp(0, maxTarget < 0 ? 0 : maxTarget);
          video.currentTime = target / 1000.0;
          // Setting currentTime to the current position starts no seek, so no
          // `seeked` event would arrive.
          if (!video.seeking) capture();
        } catch (e) {
          fail('Could not seek video: $e');
        }
      }).toJS;
  onSeeked =
      ((web.Event _) {
        capture();
      }).toJS;
  onError =
      ((web.Event _) => fail('The browser could not load this video')).toJS;

  video.addEventListener('loadedmetadata', onLoaded);
  video.addEventListener('seeked', onSeeked);
  video.addEventListener('error', onError);
  timeout = Timer(
    const Duration(seconds: 30),
    () => fail('Timed out reading video metadata'),
  );
  return completer.future;
}
