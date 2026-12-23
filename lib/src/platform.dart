import 'dart:typed_data';

import 'models.dart';

/// The backend contract behind `MediaPicker`.
///
/// Implement this to fake the picker in tests (pass it to `MediaPicker()` or
/// `debugSetMediaPickerPlatform`), or wrap another platform to add logging.
/// The two production implementations are `backend_native.dart` (Nitro FFI)
/// and `backend_web.dart` (browser APIs). A ready-made fake lives in
/// `package:nitro_media_picker/testing.dart`.
abstract interface class MediaPickerPlatform {
  /// What this backend can do. Cheap enough to call repeatedly; `MediaPicker`
  /// caches it.
  Future<MediaPickerCapabilities> capabilities();

  /// Opens the system picker. Must resolve with `PickResult.canceled()` when
  /// the user dismisses it.
  Future<PickResult> pickMedia(PickMediaOptions options);

  /// Opens the camera UI for one photo or video.
  Future<PickResult> captureMedia(CaptureMediaOptions options);

  /// Whether a pick/capture survived process death and is available now, or is
  /// still in flight in a fresh process. Always `false` where unsupported.
  bool get hasPendingPick;

  /// Takes a pending pick. `null` when there is nothing to take (including
  /// when [timeout] expires while the picker is still open); `PickResult.canceled()`
  /// when the user canceled a pick that survived process death.
  Future<PickResult?> takePendingResult(Duration timeout);

  /// Deletes every file this package wrote and returns how many were removed.
  Future<int> clearCache();

  /// Removes cached files older than [maxAge] and then the oldest remaining
  /// files until the cache is at most [maxBytes] bytes. At least one limit must
  /// be set.
  Future<CachePruneResult> pruneCache({Duration? maxAge, int? maxBytes});

  /// Deletes one asset written by this package. Assets already handed out
  /// become unreadable; deleting twice is a no-op.
  Future<void> deleteAsset(PickedAsset asset);

  /// Copies [asset] into the system gallery/photo library. Returns true when
  /// the platform saved it. Only available where
  /// [MediaPickerCapabilities.supportsSaveToGallery] is true.
  Future<bool> saveToGallery(PickedAsset asset);

  /// Dismisses the picker/camera opened by this package in this process.
  /// Returns true when an active picker was asked to close.
  Future<bool> cancelActivePicker();

  /// Progress events for the current/last pick or capture.
  Stream<PickProgress> get progress;

  /// Saves a copy of [asset]: native copies it to [path] (required there),
  /// web triggers a browser download named after the asset.
  Future<void> saveAsset(PickedAsset asset, {String? path});

  /// Runs a copy of an image/video file through the processing pipeline.
  Future<PickedAsset> processFile(String path, MediaProcessingOptions options);

  /// Runs the resource at [uri] through the processing pipeline. Native
  /// accepts `file://` URIs and bare paths; web fetches the URL (blob URL,
  /// `file:` is not fetchable, or HTTP(S) with CORS).
  Future<PickedAsset> processUri(String uri, MediaProcessingOptions options);

  /// Runs encoded image bytes through the processing pipeline.
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension,
    MediaProcessingOptions options,
  );

  /// Writes a JPEG thumbnail of a video asset at [timeMs], at most
  /// [maxDimension] pixels on its longest side, and returns its bytes.
  Future<Uint8List> videoThumbnail(
    PickedAsset asset, {
    required int maxDimension,
    required int timeMs,
  });
}
