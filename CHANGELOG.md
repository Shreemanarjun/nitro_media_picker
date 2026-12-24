## 1.2.0

### Added

- Richer `MediaProcessingOptions`: `maxDimension` shorthand, `fit` (`ImageFit.contain` / `ImageFit.cover`), `aspectRatio`, normalized `CropRect`, `stripMetadata`, and `preserveAnimation`. Implemented in the Web canvas pipeline and the Android, Apple, Windows, and Linux native pipelines, including native bridge and generated code updates.
- Operation handles: `MediaPicker.startPick`, `startCapture`, `startProcessFile`, `startProcessUri`, `startProcessBytes`, `startImportMedia` returning `PickOperation`, `ProcessingOperation`, and `SaveOperation` with event/progress streams, result futures, and cancellation.
- Streaming `MediaPicker.saveAssetStream` with chunked file writes on native platforms, byte progress, cancellation, and cleanup of partial files; Web reports progress around the download anchor.
- Optional capability interfaces in `platform.dart`: `AssetHandleResolver`, `CacheInspector`, `StreamingAssetSaver`, `MediaClipboardReader`, `AssetReleaser`, and `PickedAssetStreamer`, alongside `MediaSourceProcessor`.
- Structured `MediaPickerException` fields: `operation` (`MediaPickerErrorOperation`), `isRetryable`, `details`, plus `isCanceled`, `isPermissionDenied`, and `withOperation`.
- `PickedAssetHandle` / `PickedAsset.toHandle()` and `MediaPicker.openAssetHandle` for serializing assets across isolates and background workers.
- Explicit `PickedAsset.release()` / `dispose()`, `MediaPicker.releaseAsset`, `MediaPicker.cacheInfo`, `MediaPicker.listCachedAssets`, `MediaCacheInfo`, and `CachedAssetInfo`. Native cache listing uses the new Nitro `cacheDirectory()` method; Web lists tracked blob URLs.
- Clipboard and drop adapters: `ClipboardMediaSource`, `MediaPicker.readClipboardMedia`, `MediaPicker.importClipboard`, `MediaPicker.importMediaList`, plus Web helpers `readWebClipboardMedia`, `droppedWebMediaSources`, and `importDroppedWebMedia` in `package:nitro_media_picker/web.dart`.
- True per-asset live streaming from native pick/capture through the Nitro `onPickedAsset` stream and `PickedAssetStreamer`; `PickAssetEvent.live` marks live events and final result events skip duplicates.
- New `MediaSource` and `MediaPicker.importMedia` for path, URI, bytes, and browser `File` or `Blob` inputs across all platforms. Web adds `processWebFile`, `processWebBlob`, `WebFileMediaSource`, and `WebBlobMediaSource` through `package:nitro_media_picker/web.dart`.
- `MediaPicker.pickStream` with typed `PickEvent`s (`PickStarted`, `PickProgressEvent`, `PickAssetEvent`, `PickFinished`, `PickCanceled`, `PickFailed`) and cancellation.
- `PickedAsset.pipeTo(StreamSink<List<int>>)` for streaming chunks into a sink.
- `PickedAsset.openRead({start, end, chunkSize})` and `readRange(start, [end])` for bounded, chunked reads on every platform. Native platforms stream from the cache file; Web slices the browser `Blob` one chunk at a time instead of materializing the full file in Dart memory.
- `package:nitro_media_picker/web.dart` with typed `web.Blob` (`asset.blob`) and `web.File` (`asset.file`) access for custom Web chunking and DOM integration.
- Web EXIF probing is bounded to a 256 KiB prefix so `includeExif` does not read a large JPEG fully into memory.
- Upgraded `nitro` and `nitro_generator` to 1.0.0 with regenerated bridges.

### Verified

- Unit tests: 59 pass under `dart test` and `flutter test`. Browser tests: 27 pass under `dart2js` and `dart2wasm`.
- Native integration suite: 26 tests pass on macOS, the iOS simulator, and the Android emulator.
- Release builds: `flutter build macos --release` and `flutter build apk --release` succeed.
- DartNative builds: `dn build apk --debug` and `dn build ios --debug --simulator` succeed.
- Windows: all plugin C++ translation units compile with `x86_64-w64-mingw32-g++` against MinGW-w64 Windows/WIC/Media Foundation headers; not executed on a Windows host in this environment.
- Linux: `libnitro_media_picker.so` builds on Ubuntu 24.04 with GTK3 and GdkPixbuf, and a native Dart FFI smoke test passes 20 checks covering capabilities, resize/crop/cover/aspect geometry, animation preservation, cache listing, handles, streaming saves, cancellation, video metadata, validation, and release.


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
