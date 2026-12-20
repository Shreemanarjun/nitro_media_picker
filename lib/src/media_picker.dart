import 'dart:typed_data';

import 'backend_native.dart'
    if (dart.library.js_interop) 'backend_web.dart' as backend;
import 'models.dart';
import 'platform.dart';

export 'models.dart';
export 'platform.dart' show MediaPickerPlatform;

/// The media picker facade.
///
/// Use [MediaPicker.instance] (or the top-level functions in
/// `package:nitro_media_picker/nitro_media_picker.dart`) for the real platform
/// backend, or construct `MediaPicker(platform: ...)` with your own
/// [MediaPickerPlatform] for tests.
class MediaPicker {
  MediaPicker({MediaPickerPlatform? platform})
      : _platform = platform ?? backend.createPlatform();

  /// Shared instance used by the top-level functions.
  static final MediaPicker instance = MediaPicker();

  MediaPickerPlatform _platform;
  MediaPickerCapabilities? _capabilities;

  /// The active backend.
  MediaPickerPlatform get platform => _platform;

  /// What this platform can actually do. Cached after the first call.
  Future<MediaPickerCapabilities> get capabilities async =>
      _capabilities ??= await _platform.capabilities();

  /// Swaps the backend. Pass `null` to restore the real platform backend.
  /// Intended for tests.
  void debugSetPlatform(MediaPickerPlatform? platform) {
    _platform = platform ?? backend.createPlatform();
    _capabilities = null;
  }

  /// Opens the system photo picker.
  ///
  /// Resolves with [PickResult.canceled] when the user closes it without
  /// picking. Throws [MediaPickerException] on failure, for example `E_BUSY`
  /// while another picker from this package is already open, or
  /// `E_UNSUPPORTED_FORMAT` when [OutputFormat.heic] is requested on a
  /// platform whose [MediaPickerCapabilities.supportsHeicOutput] is false.
  Future<PickResult> pick([
    PickMediaOptions options = const PickMediaOptions(),
  ]) async {
    final validated = validatePickOptions(options);
    final caps = await capabilities;
    if (!caps.canPick) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'Picking media is not supported on ${caps.platform}',
      );
    }
    if (validated.processing.format == OutputFormat.heic &&
        !caps.supportsHeicOutput) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedFormat,
        'HEIC output is not supported on ${caps.platform}; '
        'use OutputFormat.jpeg, png or original',
      );
    }
    return _platform.pickMedia(validated);
  }

  /// Opens the camera UI (or camera app on Android) for one photo or video.
  ///
  /// On web this uses a file input with the `capture` attribute, which opens
  /// the camera on mobile browsers and the file chooser on desktop browsers.
  /// Throws `E_UNSUPPORTED_OPERATION` when
  /// [MediaPickerCapabilities.canCapture] is false.
  Future<PickResult> capture([
    CaptureMediaOptions options = const CaptureMediaOptions(),
  ]) async {
    final validated = validateCaptureOptions(options);
    final caps = await capabilities;
    if (!caps.canCapture) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedOperation,
        'Camera capture is not supported on ${caps.platform}',
      );
    }
    if (validated.kind == MediaKind.video && !caps.supportsVideo) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedMedia,
        'Video capture is not supported on ${caps.platform}',
      );
    }
    if (validated.processing.format == OutputFormat.heic &&
        !caps.supportsHeicOutput) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedFormat,
        'HEIC output is not supported on ${caps.platform}; '
        'use OutputFormat.jpeg, png or original',
      );
    }
    return _platform.captureMedia(validated);
  }

  /// A pick/capture that survived the Android app process being killed while
  /// the picker or camera was open.
  ///
  /// Call once when the app starts. Non-blocking by default. Returns:
  /// * `null` when there is no pending pick, or when [timeout] expires while
  ///   the picker is still open in another process (call again later);
  /// * `PickResult.canceled()` when the user canceled that pick;
  /// * `PickResult.picked(...)` when it produced assets, consuming the result.
  ///
  /// Always `null` on iOS, macOS, Windows, Linux and web.
  Future<PickResult?> getPendingResult({
    Duration timeout = Duration.zero,
  }) async {
    final caps = await capabilities;
    if (!caps.supportsPendingResult) return null;
    if (!_platform.hasPendingPick) return null;
    return _platform.takePendingResult(timeout);
  }

  /// Deletes every file this package wrote to its cache folder and returns the
  /// number of files removed. On web, revokes every object URL it created.
  ///
  /// Assets already handed out stop being valid: cached files are deleted,
  /// web object URLs stop resolving.
  Future<int> clearCache() => _platform.clearCache();

  /// Runs a copy of the image file at [path] through the same processing
  /// pipeline as a picked image. The original file is never modified.
  ///
  /// Native only: web has no filesystem and throws `E_UNSUPPORTED_OPERATION`;
  /// use [processBytes] there.
  Future<PickedAsset> processFile(
    String path, [
    ImageProcessingOptions options = ImageProcessingOptions.none,
  ]) async {
    final validated = validateProcessingOptions(options);
    await _requireFormat(validated.format);
    return _platform.processFile(path, validated);
  }

  /// Runs encoded image [data] (with [fileExtension], e.g. `jpg` or `png`)
  /// through the same processing pipeline as a picked image.
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension, [
    ImageProcessingOptions options = ImageProcessingOptions.none,
  ]) async {
    final validated = validateProcessingOptions(options);
    await _requireFormat(validated.format);
    return _platform.processBytes(data, fileExtension, validated);
  }

  Future<void> _requireFormat(OutputFormat format) async {
    if (format != OutputFormat.heic) return;
    final caps = await capabilities;
    if (!caps.supportsHeicOutput) {
      throw MediaPickerException(
        MediaPickerErrorCode.unsupportedFormat,
        'HEIC output is not supported on ${caps.platform}; '
        'use OutputFormat.jpeg, png or original',
      );
    }
  }
}

/// Replaces the backend used by the top-level functions. Pass `null` to
/// restore the real platform backend. Intended for tests.
void debugSetMediaPickerPlatform(MediaPickerPlatform? platform) =>
    MediaPicker.instance.debugSetPlatform(platform);

/// Opens the system photo picker. See [MediaPicker.pick].
Future<PickResult> pickMedia([
  PickMediaOptions options = const PickMediaOptions(),
]) =>
    MediaPicker.instance.pick(options);

/// Opens the camera UI for one photo or video. See [MediaPicker.capture].
Future<PickResult> captureMedia([
  CaptureMediaOptions options = const CaptureMediaOptions(),
]) =>
    MediaPicker.instance.capture(options);

/// Android-only process-death recovery. See [MediaPicker.getPendingResult].
Future<PickResult?> getPendingResult({
  Duration timeout = Duration.zero,
}) =>
    MediaPicker.instance.getPendingResult(timeout: timeout);

/// Deletes every cached file (or web object URL). See [MediaPicker.clearCache].
Future<int> clearCache() => MediaPicker.instance.clearCache();

/// Processes a copy of an image file. See [MediaPicker.processFile].
Future<PickedAsset> processFile(
  String path, [
  ImageProcessingOptions options = ImageProcessingOptions.none,
]) =>
    MediaPicker.instance.processFile(path, options);

/// Processes encoded image bytes. See [MediaPicker.processBytes].
Future<PickedAsset> processBytes(
  Uint8List data,
  String fileExtension, [
  ImageProcessingOptions options = ImageProcessingOptions.none,
]) =>
    MediaPicker.instance.processBytes(data, fileExtension, options);

/// What this platform can do. See [MediaPicker.capabilities].
Future<MediaPickerCapabilities> get mediaPickerCapabilities =>
    MediaPicker.instance.capabilities;
