import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:nitro/nitro.dart' show HybridException;

import 'models.dart';
import 'nitro_media_picker.native.dart';
import 'platform.dart';

/// Creates the Nitro FFI backend. Used on Android, iOS, macOS, Windows, Linux.
MediaPickerPlatform createPlatform() => NativeMediaPickerPlatform();

NativeMediaKind _kind(MediaKind k) =>
    k == MediaKind.video ? NativeMediaKind.video : NativeMediaKind.image;

NativeOutputFormat _format(OutputFormat f) => switch (f) {
      OutputFormat.jpeg => NativeOutputFormat.jpeg,
      OutputFormat.png => NativeOutputFormat.png,
      OutputFormat.heic => NativeOutputFormat.heic,
      OutputFormat.original => NativeOutputFormat.original,
    };

NativeCameraDevice _camera(CameraDevice c) =>
    c == CameraDevice.front ? NativeCameraDevice.front : NativeCameraDevice.back;

NativePickerOptions _pickerOptions(PickMediaOptions o) {
  final p = o.processing;
  return NativePickerOptions(
    allowImages: o.allowsImages,
    allowVideos: o.allowsVideos,
    selectionLimit: o.selectionLimit ?? 0,
    orderedSelection: o.orderedSelection,
    maxWidth: p.maxWidth ?? 0,
    maxHeight: p.maxHeight ?? 0,
    quality: p.quality,
    format: _format(p.format),
    includeExif: p.includeExif,
  );
}

NativePickerOptions _processingOptions(ImageProcessingOptions p, MediaKind kind) =>
    NativePickerOptions(
      allowImages: kind == MediaKind.image,
      allowVideos: kind == MediaKind.video,
      selectionLimit: 1,
      orderedSelection: false,
      maxWidth: p.maxWidth ?? 0,
      maxHeight: p.maxHeight ?? 0,
      quality: p.quality,
      format: _format(p.format),
      includeExif: p.includeExif,
    );

NativeCaptureOptions _captureOptions(CaptureMediaOptions o) {
  final p = o.processing;
  return NativeCaptureOptions(
    kind: _kind(o.kind),
    camera: _camera(o.camera),
    maxDurationSeconds: o.maxDuration?.inSeconds ?? 0,
    maxWidth: p.maxWidth ?? 0,
    maxHeight: p.maxHeight ?? 0,
    quality: p.quality,
    format: _format(p.format),
    includeExif: p.includeExif,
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
      return MediaPickerException(name, message.replaceFirst(_codePrefix, ''));
    }
    final match = _codeInMessage.firstMatch(message) ??
        _codeInMessage.firstMatch('$name: $message');
    if (match != null) {
      return MediaPickerException(match.group(1)!, match.group(2)!.trim());
    }
    return MediaPickerException(MediaPickerErrorCode.unknown,
        message.isEmpty ? error.toString() : message);
  }
  final text = error.toString();
  final match = _codeInMessage.firstMatch(text);
  if (match != null) {
    return MediaPickerException(match.group(1)!, match.group(2)!.trim());
  }
  return MediaPickerException(MediaPickerErrorCode.unknown, text);
}

PickedAsset _asset(PickedMedia m) {
  Map<String, dynamic>? exif;
  if (m.exifJson.isNotEmpty) {
    try {
      final decoded = jsonDecode(m.exifJson);
      if (decoded is Map) exif = decoded.cast<String, dynamic>();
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
  );
}

PickResult _result(List<PickedMedia> media) => media.isEmpty
    ? const PickResult.canceled()
    : PickResult.picked(media.map(_asset).toList(growable: false));

Future<T> _guard<T>(Future<T> Function() run) async {
  try {
    return await run();
  } catch (e) {
    throw _mapError(e);
  }
}

class NativeMediaPickerPlatform implements MediaPickerPlatform {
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
          supportsPendingResult: c.supportsPendingResult,
          supportsExif: c.supportsExif,
        );
      });

  @override
  Future<PickResult> pickMedia(PickMediaOptions options) => _guard(() async {
        final result =
            await NitroMediaPicker.instance.pickMedia(_pickerOptions(options));
        return _result(result);
      });

  @override
  Future<PickResult> captureMedia(CaptureMediaOptions options) =>
      _guard(() async {
        final result = await NitroMediaPicker.instance
            .captureMedia(_captureOptions(options));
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
        final media = await NitroMediaPicker.instance
            .getPendingResult(timeout.inMilliseconds);
        if (media.isNotEmpty) return _result(media);
        // Nothing came back. If the request is still persisted the picker is
        // open (timeout expired); otherwise the user canceled it.
        return hasPendingPick ? null : const PickResult.canceled();
      });

  @override
  Future<int> clearCache() =>
      _guard(() => NitroMediaPicker.instance.clearCache());

  @override
  Future<PickedAsset> processFile(String path, ImageProcessingOptions options) =>
      _guard(() async {
        final asset = await NitroMediaPicker.instance.processFile(
          path,
          _processingOptions(options, MediaKind.image),
        );
        return _asset(asset);
      });

  @override
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension,
    ImageProcessingOptions options,
  ) =>
      _guard(() async {
        final asset = await NitroMediaPicker.instance.processEncodedImage(
          data,
          fileExtension,
          _processingOptions(options, MediaKind.image),
        );
        return _asset(asset);
      });
}
