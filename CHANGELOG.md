## 1.2.1

### Docs

- README: added Android screenshots of the native system picker and the opt-in custom gallery picker, including the imported-asset result screens.

## 1.2.0

### Added

- Richer `MediaProcessingOptions` (`maxDimension`, `fit`, `aspectRatio`, `CropRect`, `stripMetadata`, `preserveAnimation`) on every platform.
- Streaming reads and saves (`openRead`, `readRange`, `pipeTo`, `saveAssetStream`), operation handles (`PickOperation`, `ProcessingOperation`, `SaveOperation`), asset handles, release/cache inspection, and structured `MediaPickerException` fields.
- `MediaSource`/`importMedia`, clipboard and drop adapters, typed Web `File`/`Blob` access, and `pickStream` with live native asset events.
- Opt-in permission-gated gallery layer in `package:nitro_media_picker/gallery.dart`: permission status, albums, paginated assets, thumbnails, original files, save, and delete on Android MediaStore and iOS PhotoKit, with capability flags, gallery error codes, and a custom picker example screen.
- DartNative support on Android and iOS and upgrade to `nitro` 1.0.0.

### Verified

- Unit tests: 72 (`dart test` / `flutter test`). Web: 28 under `dart2js` and `dart2wasm`.
- Integration: 28 on macOS and Android; iOS build verified (PhotoKit runtime requires a healthy simulator Photos service).
- Flutter and DartNative Android apps confirmed on device: custom gallery picker selection/import in Flutter; permission, albums, assets, thumbnail, file, save, and delete in DartNative.
- Release builds, DartNative Android/iOS builds, Windows MinGW compile, and Linux GTK3/GdkPixbuf build + native smoke test.

## 1.1.0

### Added

- DartNative support on Android and iOS. The package core is pure Dart and resolves without the Flutter SDK.
- Self-registering Apple implementations. `NitroMediaPickerImpl` adopts `NitroMediaPickerImplementationProvider`, so Flutter and DartNative apps find it through `NitroMediaPickerRegistry` without a Flutter plugin class.
- Host-agnostic Android picker flow. `NitroMediaPickerPlugin` implements only `FlutterPlugin`. `PickerCoordinator` tracks the foreground activity with `Application.ActivityLifecycleCallbacks`. A transparent `MediaPickerActivity` requests camera permission and launches picker or camera intents, forwards results, and keeps Android process-death recovery intact.

### Changed

- Removed the Flutter SDK dependency from `pubspec.yaml`. The core dev dependencies are `test` and `lints`; `test/models_test.dart` imports `package:test/test.dart`, so `dart test` works.
- Removed `SwiftNitroMediaPickerPlugin` on iOS and macOS, removed the `Flutter` and `FlutterMacOS` pod dependencies, and removed the `FlutterFramework` SwiftPM dependency.
- Removed the old `ios/FlutterFramework` and `macos/FlutterFramework` symlinks.

### Verified

- Flutter integration suite: 20 tests pass on macOS, the iOS simulator, and the Android emulator.
- Android process-death recovery script passes.
- Unit tests: 43 pass under both `flutter test` and `dart test`. Browser tests: 18 pass under `dart2js` and `dart2wasm`.
- DartNative Android: `dn build apk --debug` succeeds, the picker opens through `MediaPickerActivity`, and back cancels it.
- DartNative iOS: `dn build ios --debug --simulator` succeeds; `capabilities`, `processBytes`, and `pruneCache` run in the simulator app.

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
