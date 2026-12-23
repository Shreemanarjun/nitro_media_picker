## 0.2.0

### Added

- `ExifMetadata` typed model (`make`, `model`, `dateTime`, `dateTimeOriginal`, `width`, `height`, `orientation`, `iso`, `fNumber`, `exposureTime`, `focalLength`, GPS lat/long/altitude + `raw`). `PickedAsset.exif` is now `ExifMetadata?` and normalises Apple grouped maps, Android flat string/rational attributes, Windows flat tags and the Web JPEG reader.
- `OutputFormat.webp` on Android and Web (`supportsWebpOutput`); blocked with `E_UNSUPPORTED_FORMAT` elsewhere.
- `generateThumbnail(asset, maxDimension:, at:, quality:)` returning JPEG bytes; images are downscaled through the pipeline (temp cache cleaned up), videos extract a frame on Android, iOS, macOS and Web (`supportsVideoThumbnails`).
- `MediaProcessingOptions.maxVideoDuration` and enforced `CaptureMediaOptions.maxDuration` on video: Apple uses `AVAssetExportSession` (passthrough with re-encode fallback), Android remuxes with `MediaExtractor`/`MediaMuxer` on a keyframe boundary (`supportsVideoTrimming`).
- `processUri(uri, [options])` on every platform (native `file://`/paths, web fetch of blob/HTTP URLs).
- `deleteAsset(asset)` and `saveAsset(asset, path:)` (native copy with parent directories; web browser download).
- `refreshCapabilities()` and new capability flags: `supportsWebpOutput`, `supportsVideoThumbnails`, `supportsVideoTrimming`, `supportsExifWrite`.
- iOS ordered selection is now reported (`supportsOrderedSelection` on iOS 15+, backed by `PHPickerConfiguration.selection = .ordered`).
- Android writes EXIF back into re-encoded JPEGs when `includeExif` is true (`supportsExifWrite`).
- Option presets: `PickMediaOptions.photo()`, `.video()`, `.mixed()`, `CaptureMediaOptions.photo()`, `.video()`.
- `PickCancelToken` + `pickWithCancel` / `captureWithCancel` (and top-level `pickMediaWithCancel` / `captureMediaWithCancel`) reject with `E_CANCELED` while pending; the native dialog finishes in the background.
- `MediaPickerException.cause` carries the original platform exception.
- `package:nitro_media_picker/testing.dart` with `FakeMediaPickerPlatform` for injectable tests.
- Web file-input cancel fallback (window focus) for browsers without the `cancel` event; web EXIF parser now returns real rational doubles instead of millisecond-rounded ints.
- Cache pruning: `pruneCache({maxAge, maxBytes})` returning `CachePruneResult(removedFiles, freedBytes)` on every backend (age first, then oldest files until the byte cap; `maxBytes: 0` clears everything).
- `saveToGallery(asset)` on Android (MediaStore insert into Pictures/Videos; pending flag on API 29+, write-permission check below 10) with `supportsSaveToGallery` capability flag.
- Progress stream: `MediaPicker.progress` (`PickProgress` with `PickStage.opening/processing/completed/canceled/failed`, completed/total counts and `fraction`) emitted from native (Kotlin/Apple/C++) and Web backends; per-item counts during picking and during `processBytes`/`processFile`/`processUri`.
- Native picker cancellation: `cancelActivePicker()` dismisses the active picker/camera on Android (`finishActivity`), iOS (`PHPickerViewController`/`UIImagePickerController` dismiss with one-shot continuation guards) and macOS (`NSOpenPanel.cancel` / camera window cancel); `PickCancelToken` also requests it. Returns `false` on Windows/Linux/Web.
- Android process-death recovery test script `tool/android_process_death_test.sh` (seeds persisted result, launches a fresh process and verifies recovery through logcat) and fixture-based large-image memory-budget test (6000x5000 JPEG → 3000x2500 on Android).
- Tag-triggered `.github/workflows/release.yml` (version check, tests, pub.dev publish with `PUB_CREDENTIALS`, GitHub release) and Android CI step for the process-death script.
- Example assets `test_clip.mp4` and `large_6000x5000.jpg` for video/large-image integration tests.
- GitHub Actions CI matrix (analyze/unit, web dart2js+dart2wasm, macOS, iOS simulator, Android emulator, Linux, Windows, publish dry run).
- Example video fixture + `test_driver/integration_test.dart` for web integration runs.

### Changed

- Renamed `ImageProcessingOptions` to `MediaProcessingOptions` (now covers video trimming too). Update imports/usages.
- Linux and Windows desktop builds no longer carry a stale `src/HybridNitroMediaPicker.cpp` stub; desktop CMake requires `NITRO_IMPL_SRC_nitro_media_picker` from the platform build.
- `PickedAsset.extension` convenience getter.
- README/API docs rewritten for the new surface and honest per-platform capability table.

## 0.1.0

First release.

- Pick photos and videos from the system library on Android, iOS, macOS,
  Windows, Linux and Web, using the native picker on every platform (Photo
  Picker on Android, PHPicker on iOS, NSOpenPanel on macOS, IFileOpenDialog on
  Windows, GtkFileChooserNative on Linux, file input on Web).
- Capture photos and videos with the camera on Android, iOS, macOS and Web;
  Windows and Linux report no capture capability.
- Platform capabilities (`MediaPickerCapabilities`) with typing-safe gating:
  unsupported operations throw `E_UNSUPPORTED_OPERATION`, and `OutputFormat.heic`
  throws `E_UNSUPPORTED_FORMAT` where HEIC encoding is unavailable instead of
  silently writing JPEG.
- Immutable options (`MediaProcessingOptions`, `PickMediaOptions`,
  `CaptureMediaOptions`) with nullable "no limit" fields, `copyWith`, `==`,
  `hashCode` and `toString`.
- `MediaPicker` facade plus top-level functions; `MediaPickerPlatform` is an
  injectable seam (`MediaPicker(platform: ...)`, `debugSetMediaPickerPlatform`)
  for tests.
- Picked and captured files are written into the app cache folder (Web uses
  in-memory Blob object URLs; `PickedAsset.path` is `null` there). Originals
  are never modified. `PickedAsset.readBytes()` reads the asset bytes on every
  platform.
- Optional image resizing and re-encoding (JPEG, PNG, HEIC on Apple) with EXIF
  orientation applied to the pixels and memory-bounded decoding (96 MB
  decoded-bitmap budget on Android).
- Optional EXIF/GPS metadata in results and re-encoded files.
- Videos are copied untouched and inspected for dimensions and duration.
- Android process-death recovery via non-blocking `getPendingResult(timeout:)`
  that distinguishes "nothing pending", "canceled" and "picked".
- `processBytes` works on every platform; `processFile` is native-only and
  throws `E_UNSUPPORTED_OPERATION` on Web.
- Nitro FFI bridge (`nitro` 0.9.3) on native platforms, async native work off
  the UI thread, up to 3 picked items processed concurrently.
