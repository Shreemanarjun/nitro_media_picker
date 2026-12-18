import 'dart:convert';
import 'dart:typed_data';

import 'package:nitro/nitro.dart' show HybridException;

import 'models.dart';
import 'nitro_media_picker.native.dart';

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

NativePickerOptions _pickerOptions(PickMediaOptions o) => NativePickerOptions(
      allowImages: o.mediaKinds.contains(MediaKind.image),
      allowVideos: o.mediaKinds.contains(MediaKind.video),
      selectionLimit: o.selectionLimit,
      orderedSelection: o.orderedSelection,
      maxWidth: o.maxWidth,
      maxHeight: o.maxHeight,
      quality: o.quality,
      format: _format(o.format),
      includeExif: o.includeExif,
    );

NativeCaptureOptions _captureOptions(CaptureMediaOptions o) =>
    NativeCaptureOptions(
      kind: _kind(o.kind),
      camera: _camera(o.camera),
      maxDurationSeconds: o.maxDuration,
      maxWidth: o.maxWidth,
      maxHeight: o.maxHeight,
      quality: o.quality,
      format: _format(o.format),
      includeExif: o.includeExif,
    );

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
  return PickedAsset(
    path: m.path,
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
  );
}

Future<T> _guard<T>(Future<T> Function() run) async {
  try {
    return await run();
  } catch (e) {
    throw _mapError(e);
  }
}

Future<PickResult> platformPickMedia(PickMediaOptions options) => _guard(() async {
      final result =
          await NitroMediaPicker.instance.pickMedia(_pickerOptions(options));
      if (result.isEmpty) return const PickResult.canceled();
      return PickResult.picked(result.map(_asset).toList(growable: false));
    });

Future<PickResult> platformCaptureMedia(CaptureMediaOptions options) =>
    _guard(() async {
      final result = await NitroMediaPicker.instance
          .captureMedia(_captureOptions(options));
      if (result.isEmpty) return const PickResult.canceled();
      return PickResult.picked(result.map(_asset).toList(growable: false));
    });

Future<PickResult?> platformGetPendingResult() => _guard(() async {
      final result = await NitroMediaPicker.instance.getPendingResult();
      if (result.isEmpty) return null;
      return PickResult.picked(result.map(_asset).toList(growable: false));
    });

bool platformIsCameraAvailable() {
  try {
    return NitroMediaPicker.instance.isCameraAvailable();
  } catch (_) {
    return false;
  }
}

Future<int> platformClearCache() =>
    _guard(() => NitroMediaPicker.instance.clearCache());

Future<PickedAsset> platformProcessFile(String path, PickMediaOptions options) =>
    _guard(() async {
      final asset = await NitroMediaPicker.instance
          .processFile(path, _pickerOptions(options));
      return _asset(asset);
    });

Future<PickedAsset> platformProcessEncodedImage(
  Uint8List data,
  String fileExtension,
  PickMediaOptions options,
) =>
    _guard(() async {
      final asset = await NitroMediaPicker.instance.processEncodedImage(
        data,
        fileExtension,
        _pickerOptions(options),
      );
      return _asset(asset);
    });
