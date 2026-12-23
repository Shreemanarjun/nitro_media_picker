## 1.0.1

Documentation fixes.

### Fixed

- README is self-contained for pub.dev and includes features, platform support, platform setup, the full API reference, performance and architecture notes, testing, and links. The separate `doc/` pages were merged into README and removed.
- Removed the CI workflow and its README section. The example still documents how to run the test commands locally.
- Corrected the quick-start example to pass a `PickedAsset` to `generateThumbnail`.
- Corrected the Web `readBytes()` description. It reads the stored blob bytes instead of fetching the URI.
- Added Windows EXIF `Orientation` and the `E_NOT_IMPLEMENTED` error code to the reference.
- Corrected the Web fast-path description, Android video trimming fallback text, progress stream description, and progress behavior for post-processing calls.
- Updated the install snippet and podspecs for version 1.0.1.

## 1.0.0

First public release.

### Added

- System pickers on Android, iOS, macOS, Windows, Linux, and Web. Android uses the system Photo Picker with a Play services backport and a document picker fallback. iOS uses `PHPickerViewController` with a legacy picker on iOS 13. macOS uses `NSOpenPanel`, Windows uses `IFileOpenDialog`, Linux uses `GtkFileChooserNative`, and Web uses `<input type="file">`.
- Camera capture on Android, iOS, macOS, and Web. Windows and Linux report `canCapture: false` and throw `E_UNSUPPORTED_OPERATION` for capture.
- `MediaPicker`, top-level convenience functions, and `MediaPickerPlatform`. `package:nitro_media_picker/testing.dart` provides `FakeMediaPickerPlatform`.
- `MediaPickerCapabilities` with `refreshCapabilities()`. Unsupported output formats throw `E_UNSUPPORTED_FORMAT`. Unsupported operations throw `E_UNSUPPORTED_OPERATION`.
- Immutable `PickMediaOptions`, `CaptureMediaOptions`, and `MediaProcessingOptions` with `copyWith`, `==`, `hashCode`, and `toString`. Presets include `PickMediaOptions.photo()`, `PickMediaOptions.video()`, `PickMediaOptions.mixed()`, `CaptureMediaOptions.photo()`, and `CaptureMediaOptions.video()`.
- Typed `ExifMetadata` with make, model, dates, dimensions, orientation, ISO, aperture, exposure time, focal length, GPS coordinates, and the raw platform map. `includeExif` reads metadata and writes it into re-encoded images on Apple platforms and Android.
- Image resizing and re-encoding to JPEG, PNG, HEIC on Apple platforms, and WebP on Android and Web. Android caps decoded bitmaps at 96 MB.
- `MediaPicker.progress` with `PickProgress` stages, item counts, and `fraction`.
- `generateThumbnail` for images on every platform and for videos on Android, iOS, macOS, and Web.
- Video trimming with `MediaProcessingOptions.maxVideoDuration`. Android remuxes samples on a keyframe boundary. Apple uses `AVAssetExportSession` with a passthrough export and a re-encode fallback. `CaptureMediaOptions.maxDuration` is enforced the same way on video capture.
- `processBytes` on every platform, `processFile` on native platforms, and `processUri` for `file://` URIs and paths on native platforms and for blob or HTTP URLs on Web.
- `deleteAsset`, `saveAsset`, `clearCache`, and `pruneCache` with `CachePruneResult`. `pruneCache` applies an age limit and a byte limit, and `maxBytes: 0` removes every cached file.
- Android `saveToGallery` through `MediaStore` with `supportsSaveToGallery`.
- `cancelActivePicker()` on Android, iOS, and macOS, and `PickCancelToken` with `pickWithCancel` and `captureWithCancel`. Top-level variants are `pickMediaWithCancel` and `captureMediaWithCancel`.
- `MediaPickerException.cause` with the original platform exception.
- Web file input cancellation through the `cancel` event, with a window focus fallback for browsers without that event. The web EXIF parser reads rational values as doubles.
- Android process-death recovery through `getPendingResult()`. This includes `tool/android_process_death_test.sh`, an integration test that seeds a saved result and checks recovery in a fresh app process.
- Nitro FFI bridge on Android, iOS, macOS, Windows, and Linux with `nitro` 0.9.3. Native backends process up to three picked items concurrently off the UI thread and preserve input order.
- Integration fixtures `example/assets/test_clip.mp4` and `example/assets/large_6000x5000.jpg`. The Android suite uses the 30 MP image to check the 96 MB decoded-bitmap budget.
- GitHub Actions CI workflow covering analysis, unit tests, Chrome tests under `dart2js` and `dart2wasm`, macOS, iOS simulator, Android emulator, Linux, Windows, and a publish dry run.
- Example web integration driver at `example/test_driver/integration_test.dart`.
