import 'dart:typed_data';

import 'models.dart';

/// The backend contract behind `MediaPicker`.
///
/// Implement this to fake the picker in tests (pass it to `MediaPicker()` or
/// `debugSetMediaPickerPlatform`), or wrap another platform to add logging.
/// The two production implementations are `backend_native.dart` (Nitro FFI)
/// and `backend_web.dart` (browser APIs).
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

  /// Runs a copy of an image file through the processing pipeline.
  Future<PickedAsset> processFile(String path, ImageProcessingOptions options);

  /// Runs encoded image bytes through the processing pipeline.
  Future<PickedAsset> processBytes(
    Uint8List data,
    String fileExtension,
    ImageProcessingOptions options,
  );
}
