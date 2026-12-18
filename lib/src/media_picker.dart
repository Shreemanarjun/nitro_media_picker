import 'dart:typed_data';

import 'backend_native.dart'
    if (dart.library.js_interop) 'backend_web.dart' as backend;
import 'models.dart';

/// Opens the system photo picker (Android, iOS, macOS, Windows, Linux, Web).
///
/// Resolves with [PickResult.canceled] when the user closes it without
/// picking. Throws [MediaPickerException] on failure (for example `E_BUSY`
/// while another picker from this package is already open).
Future<PickResult> pickMedia([
  PickMediaOptions options = const PickMediaOptions(),
]) =>
    backend.platformPickMedia(validatePickOptions(options));

/// Opens the system camera (or camera app on Android) to take one photo or
/// record one video.
///
/// On web this uses a file input with the `capture` attribute, which opens the
/// camera on mobile browsers and the file chooser on desktop browsers.
Future<PickResult> captureMedia([
  CaptureMediaOptions options = const CaptureMediaOptions(),
]) =>
    backend.platformCaptureMedia(validateCaptureOptions(options));

/// Android only: a pick/capture whose result survived the app process being
/// killed while the picker or camera was open. Call once when the app starts.
///
/// Returns the result once and then forgets it. Returns `null` when there is
/// none, and always `null` on iOS, macOS, Windows, Linux and web.
Future<PickResult?> getPendingResult() => backend.platformGetPendingResult();

/// Whether the device has a camera this package can capture with.
bool isCameraAvailable() => backend.platformIsCameraAvailable();

/// Deletes every file this package wrote to its cache folder and returns the
/// number of files removed. On web, revokes every object URL it created.
Future<int> clearCache() => backend.platformClearCache();

/// Runs a copy of the image file at [path] through the same processing
/// pipeline as a picked image. The original file is never modified.
Future<PickedAsset> processFile(
  String path, [
  PickMediaOptions options = const PickMediaOptions(),
]) =>
    backend.platformProcessFile(path, validatePickOptions(options));

/// Runs encoded image [data] (with [fileExtension], e.g. `jpg` or `png`)
/// through the same processing pipeline as a picked image.
Future<PickedAsset> processEncodedImage(
  Uint8List data,
  String fileExtension, [
  PickMediaOptions options = const PickMediaOptions(),
]) =>
    backend.platformProcessEncodedImage(
        data, fileExtension, validatePickOptions(options));
