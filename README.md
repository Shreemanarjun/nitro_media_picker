# nitro_media_picker

[![pub version](https://img.shields.io/pub/v/nitro_media_picker.svg)](https://pub.dev/packages/nitro_media_picker)
[![Platform](https://img.shields.io/badge/platform-android%20%7C%20ios%20%7C%20macos%20%7C%20windows%20%7C%20linux%20%7C%20web-blue)](https://pub.dev/packages/nitro_media_picker)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

A high-performance Flutter media picker built on the
[Nitrogen SDK](https://github.com/Shreemanarjun/nitro_ecosystem) (`nitro` FFI
instead of method channels). Pick photos and videos from the system library or
capture them with the camera on every platform, with optional resizing,
re-encoding, EXIF orientation correction, metadata, video trimming and
thumbnails.

```dart
final caps = await MediaPicker.instance.capabilities;
if (!caps.canPick) return;

final result = await pickMedia(
  PickMediaOptions.mixed(
    selectionLimit: 5,
    processing: const MediaProcessingOptions(
      maxWidth: 2048,
      quality: 0.85,
      format: OutputFormat.jpeg,
    ),
  ),
);
if (!result.canceled) {
  for (final asset in result.assets) {
    print('${asset.path ?? asset.uri} ${asset.width}x${asset.height} '
        '${asset.fileSize}B ${asset.exif?.make ?? ''}');
  }
}

final photo = await captureMedia(CaptureMediaOptions.photo(
  processing: const MediaProcessingOptions(maxWidth: 1600),
));

final thumb = await generateThumbnail(photo, maxDimension: 256); // JPEG bytes
```

## Features

- **All platforms**: Android, iOS, macOS, Windows, Linux and Web.
- **System pickers everywhere** — Android Photo Picker (with Play services
  backport / document picker fallback), iOS `PHPickerViewController` (ordered
  selection via `PHPickerConfiguration.selection` on iOS 15+), macOS
  `NSOpenPanel` (UTType on macOS 11+), Windows `IFileOpenDialog`, Linux
  `GtkFileChooserNative`, Web `<input type="file">`.
- **Camera capture** — Android camera app, iOS `UIImagePickerController`,
  macOS `AVCaptureSession` window, Web file input with `capture`.
- **Capabilities, not guesses** — `MediaPicker.instance.capabilities` reports
  what the current platform can actually do; unsupported operations throw a
  typed error instead of silently falling back.
- **Fast**:
  - `original` format with no size limit copies the file untouched.
  - Re-encoded images are decoded at the target size (ImageIO thumbnails on
    Apple, `inSampleSize` + `BitmapFactory` on Android with a hard 96 MB
    decoded-bitmap budget, WIC scaler on Windows, GdkPixbuf on Linux, canvas
    on Web).
  - Up to 3 picked items are processed concurrently off the UI thread.
  - Nitro FFI calls (`@nitroNativeAsync`) on native platforms; no method
    channel overhead.
- **Resize + re-encode** to JPEG, PNG, HEIC (Apple) or WebP (Android, Web).
  HEIC/WebP are only written where the matching capability is true; elsewhere
  they throw `E_UNSUPPORTED_FORMAT`.
- **Typed EXIF**: `PickedAsset.exif` is an `ExifMetadata` model (make, model,
  dates, dimensions, orientation, ISO, aperture, exposure, focal length, GPS)
  normalised across Apple's grouped maps, Android's string attributes,
  Windows' flat tags and the Web JPEG reader. `includeExif` also writes
  metadata into re-encoded JPEGs on Apple and Android
  (`supportsExifWrite`).
- **Videos**: copied untouched with dimensions/duration; trimmed to
  `MediaProcessingOptions.maxVideoDuration` on Apple and Android
  (`supportsVideoTrimming`, remux without re-encoding where possible); the
  camera `maxDuration` hint is enforced by trimming where supported.
- **Thumbnails**: `generateThumbnail` produces JPEG bytes for images on every
  platform and for videos on Android, iOS, macOS and Web
  (`supportsVideoThumbnails`).
- **Post-processing**: `processBytes` (all platforms), `processFile`
  (native), `processUri` (native `file://`/paths; web fetches `blob:`/HTTP
  URLs).
- **Asset management**: `deleteAsset`, `saveAsset` (native copy to a path;
  web browser download), `clearCache`, `pruneCache` (age and/or total-size
  limits; returns removed count + freed bytes), and `saveToGallery` on
  Android (`supportsSaveToGallery`, inserts into MediaStore without storage
  permissions on API 29+).
- **Progress and cancellation**: `MediaPicker.progress` stream emits
  `PickProgress` (`opening`, `processing` with completed/total counts,
  `completed`, `canceled`, `failed`) on every backend; `cancelActivePicker()`
  dismisses the active picker/camera on Android, iOS and macOS, and
  `PickCancelToken` also triggers it.
- **Android process-death recovery** via a non-blocking `getPendingResult()`;
  covered by `tool/android_process_death_test.sh`.
- **Testable** — swap in your own `MediaPickerPlatform` with
  `MediaPicker(platform: ...)` or `debugSetMediaPickerPlatform`, or use the
  ready-made `FakeMediaPickerPlatform` from
  `package:nitro_media_picker/testing.dart`.

## Platform support

Values below are exactly what `MediaPicker.instance.capabilities` reports.

| Capability | Android | iOS | macOS | Windows | Linux | Web |
| --- | --- | --- | --- | --- | --- | --- |
| `canPick` (images/videos) | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| `supportsMultiSelect` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| `supportsOrderedSelection` | — | ✅ (iOS 15+) | — | — | — | — |
| `canCapture` | ✅ | ✅ | ✅ | — | — | ✅ (browser `capture`) |
| `supportsHeicOutput` | — | ✅ | ✅ | — | — | — |
| `supportsWebpOutput` | ✅ | — | — | — | — | ✅ |
| `supportsVideoThumbnails` | ✅ | ✅ | ✅ | — | — | ✅ |
| `supportsVideoTrimming` | ✅ | ✅ | ✅ | — | — | — |
| `supportsPendingResult` | ✅ | — | — | — | — | — |
| `supportsExif` | ✅ (common tags) | ✅ (full groups) | ✅ (full groups) | ✅ (common tags) | — | ✅ (JPEG subset) |
| `supportsExifWrite` | ✅ (JPEG) | ✅ | ✅ | — | — | — |
| `supportsSaveToGallery` | ✅ | — | — | — | — | — |

Other platform behaviour:

| Feature | Android | iOS | macOS | Windows | Linux | Web |
| --- | --- | --- | --- | --- | --- | --- |
| `progress` events | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| `cancelActivePicker()` | ✅ (best effort) | ✅ | ✅ | — (`false`) | — (`false`) | — (`false`) |
| `clearCache` / `pruneCache` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ (blob URLs) |
| `saveToGallery` | ✅ | — | — | — | — | — |

Notes:

- On Web there is no filesystem: `PickedAsset.path` is `null` and
  `PickedAsset.uri` is a `blob:` object URL. `clearCache()` and `deleteAsset()`
  revoke them. `saveAsset` triggers a browser download. `processUri` fetches
  the URL (blob URLs or HTTP(S) with CORS).
- `captureMedia` on Web uses `<input type="file" capture>`: mobile browsers open
  the camera; desktop browsers open the file chooser. Cancel is detected via
  the `cancel` event with a window-focus fallback for older browsers.
- Windows/Linux camera capture is not implemented yet; picking and image/video
  processing work fully (`canCapture: false`).

## Install

```yaml
dependencies:
  flutter:
    sdk: flutter
  nitro_media_picker: ^1.0.0
```

## Platform setup

### Android

No permissions are required: picking uses the system Photo Picker or document
picker, and capture launches the installed camera app. The plugin manifest
automatically declares the needed `<queries>` and a `FileProvider` at
`${applicationId}.nitro_media_picker.fileprovider`.

If your app declares `android.permission.CAMERA` itself, Android requires it
to be granted before launching the camera; `captureMedia` requests it for you
and throws `E_PERMISSION_DENIED` if refused. Without declaring `CAMERA`,
capture needs no permission.

Call `getPendingResult()` once at app start to recover a pick or capture that
finished after Android killed the app process:

```dart
final pending = await getPendingResult();
if (pending == null) {
  // nothing pending (or a picker is still open in another process)
} else if (pending.canceled) {
  // the pending pick was canceled
} else {
  // show pending.assets
}
```

It is non-blocking by default; pass `timeout: Duration(seconds: 2)` to wait
briefly for an in-flight result.

### iOS

Add camera usage strings to `ios/Runner/Info.plist` (required before opening the
camera; iOS terminates apps that use the camera without them):

```xml
<key>NSCameraUsageDescription</key>
<string>This app uses the camera to capture photos and videos.</string>
<key>NSMicrophoneUsageDescription</key>
<string>This app uses the microphone when recording videos.</string>
```

No photo-library permission is needed for picking (`PHPickerViewController`)
or for saving files (results stay in the app cache folder).

### macOS

If App Sandbox is enabled, add these entitlements to
`macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`:

```xml
<key>com.apple.security.files.user-selected.read-only</key>
<true/>
<key>com.apple.security.device.camera</key>
<true/>
```

And add to `macos/Runner/Info.plist`:

```xml
<key>NSCameraUsageDescription</key>
<string>This app uses the camera to capture photos and videos.</string>
<key>NSMicrophoneUsageDescription</key>
<string>This app uses the microphone when recording videos.</string>
```

### Windows

No setup required. Uses standard Win32/WIC/Media Foundation libraries.

### Linux

No app setup required. The plugin is compiled against GTK 3 and GdkPixbuf
(already required by Flutter Linux desktop). Build dependencies on
Ubuntu/Debian include `libgtk-3-dev` and `libgdk-pixbuf-2.0-dev`; picks use
`GtkFileChooserNative`, so desktop portals work automatically.

### Web

No setup required. Picking uses an `<input type="file">`; camera capture uses
the `capture` attribute and needs a secure context (HTTPS or localhost).

## API

### `capabilities`

```dart
final caps = await MediaPicker.instance.capabilities;
// caps.platform, canPick, canCapture, supportsVideo, supportsMultiSelect,
// supportsOrderedSelection, supportsHeicOutput, supportsWebpOutput,
// supportsVideoThumbnails, supportsVideoTrimming, supportsPendingResult,
// supportsExif, supportsExifWrite, supportsSaveToGallery
await MediaPicker.instance.refreshCapabilities(); // re-query after cache
```

### `pickMedia([PickMediaOptions options])`

Opens the system photo picker and resolves to a `PickResult` (`canceled: true`
when dismissed without selection). Throws `E_UNSUPPORTED_OPERATION` when
`caps.canPick` is false and `E_UNSUPPORTED_FORMAT` for HEIC/WebP on platforms
without that encoder.

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `mediaKinds` | `List<MediaKind>` | `[image]` | Which kinds the picker offers. |
| `selectionLimit` | `int?` | `1` | Max items; `null` allows as many as the platform accepts. |
| `orderedSelection` | `bool` | `false` | Selection order where `supportsOrderedSelection` is true. |
| `processing` | `MediaProcessingOptions` | `MediaProcessingOptions.none` | Resize / encode / metadata / video trim options. |

Cancellation: `pickWithCancel(options, PickCancelToken())` /
`captureWithCancel(...)` (top-level `pickMediaWithCancel`,
`captureMediaWithCancel`) complete the Dart future with `E_CANCELED` when
`token.cancel()` is called while the picker/camera is open, and ask the native
side to dismiss the dialog via `cancelActivePicker()` (Android, iOS, macOS).
On Windows/Linux/Web the system dialog cannot be closed programmatically, so
it finishes in the background and a new pick before it closes fails with
`E_BUSY`. Pre-canceled tokens reject before opening anything.

Presets: `PickMediaOptions.photo(...)`, `.video(...)`, `.mixed(...)`.
`MediaProcessingOptions`:

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `maxWidth`, `maxHeight` | `int?` | `null` | Scale images down to fit (pixels); `null` = no limit. Never upscales. |
| `quality` | `double` | `0.85` | 0..1, used when an image is re-encoded. |
| `format` | `OutputFormat` | `original` | `original`, `jpeg`, `png`, `heic`, `webp`. |
| `includeExif` | `bool` | `false` | Return typed metadata and write it into re-encoded images where supported. |
| `maxVideoDuration` | `Duration?` | `null` | Trim videos to this length (requires `supportsVideoTrimming`). |

All option classes are immutable with `copyWith`, `==`, `hashCode` and
`toString`.

### `captureMedia([CaptureMediaOptions options])`

Opens the camera to take one photo or record one video. Throws
`E_UNSUPPORTED_OPERATION` when `caps.canCapture` is false.

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `kind` | `MediaKind` | `image` | Take a photo or record a video. |
| `camera` | `CameraDevice` | `back` | Starting camera; camera apps may ignore it. |
| `maxDuration` | `Duration?` | `null` | Camera hint and enforced trim limit for videos on platforms with `supportsVideoTrimming`. |
| `processing` | `MediaProcessingOptions` | none | Resize / encode / metadata / video trim options. |

Presets: `CaptureMediaOptions.photo(...)`, `.video(...)`.

### `generateThumbnail(PickedAsset asset, {int maxDimension = 256, Duration at = Duration.zero, double quality = 0.8})`

Returns JPEG thumbnail bytes. Images are downscaled through `processBytes`
(the temporary cache file is deleted). Videos extract a frame at `at` where
`caps.supportsVideoThumbnails` is true; elsewhere it throws
`E_UNSUPPORTED_OPERATION`.

### Other functions

- `Future<PickResult?> getPendingResult({Duration timeout = Duration.zero})` —
  Android process-death recovery; returns `null` elsewhere.
- `Future<int> clearCache()` — deletes every file this package wrote (Web:
  revokes all object URLs) and returns the count.
- `Future<CachePruneResult> pruneCache({Duration? maxAge, int? maxBytes})` —
  removes cached files older than `maxAge`, then the oldest files until the
  cache is at most `maxBytes` bytes (`maxBytes: 0` removes all and reports
  freed bytes); returns `removedFiles` and `freedBytes`. At least one limit is
  required. Web applies the same rules to its tracked blob URLs.
- `Future<bool> saveToGallery(PickedAsset asset)` — copies the asset into the
  system gallery/photo library (Android `MediaStore`; throws
  `E_UNSUPPORTED_OPERATION` where `supportsSaveToGallery` is false).
- `Future<bool> cancelActivePicker()` — dismisses the active picker/camera
  (Android/iOS/macOS); returns `false` when none is open or unsupported.
- `Stream<PickProgress> progress` — `PickProgress(stage, completed, total)`
  with `PickStage.opening/processing/completed/canceled/failed` and a
  `fraction` getter; `processing` events report per-item counts (including
  during `processBytes`/`processFile`/`processUri`).
- `Future<void> deleteAsset(PickedAsset asset)` — removes one cached asset
  (Web: revokes its object URL); deleting twice is a no-op.
- `Future<void> saveAsset(PickedAsset asset, {String? path})` — copies the
  asset to `path` on native platforms (parent dirs created, path required);
  triggers a browser download on Web.
- `Future<PickedAsset> processFile(String path, [MediaProcessingOptions options])`
  — native only; runs a copy through the pipeline without touching the source.
- `Future<PickedAsset> processUri(String uri, [MediaProcessingOptions options])`
  — native accepts `file://` URIs and bare paths; Web fetches the URL.
- `Future<PickedAsset> processBytes(Uint8List data, String fileExtension, [MediaProcessingOptions options])`
  — runs encoded image bytes through the pipeline.

Every function also exists on `MediaPicker`, which accepts a custom
`MediaPickerPlatform` (or use `FakeMediaPickerPlatform` from
`package:nitro_media_picker/testing.dart`):

```dart
import 'package:nitro_media_picker/testing.dart';

final picker = MediaPicker(
  platform: FakeMediaPickerPlatform(capabilitiesValue: myCapabilities),
);
await picker.pick(PickMediaOptions.photo());
```

### Results

`PickResult` has `canceled`, `assets` (empty when canceled), `hasResult` and
`single`. Each `PickedAsset` contains:

| Field | Description |
| --- | --- |
| `path` | Absolute cache path, or `null` on Web. |
| `uri` | `file://` URL of `path` (Web: `blob:` object URL). |
| `kind` | `MediaKind.image` or `MediaKind.video`. |
| `mimeType` | MIME type of the written file. |
| `width`, `height` | Displayed pixel dimensions (EXIF orientation applied). |
| `fileSize` | Size of the written file in bytes. |
| `fileName` / `extension` | Written file name and lower-case extension. |
| `durationMs` / `duration` | Video length (0 for images). |
| `assetId` | Photo-library identifier on iOS when exposed; null otherwise. |
| `exif` | `ExifMetadata?` with typed fields + `raw` map; null unless `includeExif`. |
| `isInMemory` | True on Web (no filesystem path). |
| `readBytes()` | `Future<Uint8List>` — reads the cache file (Web: fetches `uri`). |

`ExifMetadata` fields: `make`, `model`, `dateTime`, `dateTimeOriginal`,
`width`, `height`, `orientation`, `iso`, `fNumber`, `exposureTime` (seconds),
`focalLength` (mm), `gpsLatitude`, `gpsLongitude`, `gpsAltitude` and `raw`.

### Errors

Every failure throws `MediaPickerException` with a stable `code`, a message and
the original exception in `cause` when mapped from the platform:

| Code | When |
| --- | --- |
| `E_BUSY` | Another picker or camera from this package is already open. |
| `E_CANCELED` | A `PickCancelToken` canceled the Dart-side wait. |
| `E_INVALID_OPTIONS` | An option is out of range (checked before anything opens). |
| `E_UNSUPPORTED_OPERATION` | The platform cannot do this (`canCapture` false, video trim/thumbnail unavailable, `processFile` on Web). |
| `E_UNSUPPORTED_FORMAT` | HEIC/WebP requested on a platform without that encoder. |
| `E_CAMERA_UNAVAILABLE` | No camera/camera app on a platform that supports capture. |
| `E_PERMISSION_DENIED` | Camera access was refused. |
| `E_NO_ACTIVITY` / `E_NO_VIEW_CONTROLLER` | No visible screen to present from. |
| `E_PRESENTATION_FAILED` | The picker/camera could not be presented. |
| `E_UNSUPPORTED_MEDIA` | Selected item could not be decoded or is not a requested kind. |
| `E_PROCESSING_FAILED` | A file could not be read, decoded, copied or written. |
| `E_SETUP_REQUIRED` | The native plugin is not attached. |
| `E_UNKNOWN` | Any other platform error. |

`MediaPickerException.isUnsupported` is true for codes where retrying cannot
help (`E_UNSUPPORTED_OPERATION`, `E_UNSUPPORTED_FORMAT`,
`E_CAMERA_UNAVAILABLE`, `E_NOT_IMPLEMENTED`).

Cancellation is not an error: it resolves with `PickResult.canceled()`.

Files stay in the cache folder until you delete them, `saveAsset` them, or call
`clearCache()`. The OS may also clear the cache folder when storage is low, so
copy files you want to keep.

## Performance notes

- **Fast path**: `format: original` with `maxWidth == null && maxHeight == null`
  copies the original file without decoding or re-encoding.
- **Resize while decoding**: Apple uses `CGImageSourceCreateThumbnailAtIndex`
  with transform + max pixel size; Android computes `inSampleSize` before
  decoding (capped at a 96 MB decoded-bitmap budget so a 100+ MP source cannot
  OOM, downsampling to the decoded size instead of upscaling) and applies
  orientation + exact scaling once; Windows uses a WIC flip rotator + scaler
  feeding the encoder; Linux uses GdkPixbuf rotate/scale; Web draws straight to
  an `OffscreenCanvas` at target size.
- **Video trimming**: Apple uses `AVAssetExportSession` passthrough (fallback
  re-encode); Android remuxes samples with `MediaExtractor`/`MediaMuxer` on a
  keyframe boundary. No full decode.
- **Concurrency**: picked items are processed by at most 3 workers at a time off
  the UI thread, preserving order.

## Testing

```bash
flutter analyze
flutter test test/models_test.dart
flutter pub run test -p chrome test/web_backend_test.dart
flutter pub run test -p chrome -c dart2wasm test/web_backend_test.dart

# Native integration tests (same suite on macOS, iOS simulator and Android):
cd example
flutter test integration_test/media_picker_test.dart -d macos
flutter test integration_test/media_picker_test.dart -d <ios-simulator-udid>
flutter test integration_test/media_picker_test.dart -d emulator-5554
```

The unit suite covers option validation, presets, value semantics,
`ExifMetadata` normalisation, and the `MediaPicker` facade against
`FakeMediaPickerPlatform` (capability gating, format/trim rejection,
pending-result states, thumbnails, asset management, error classification).
The browser suite runs the real web backend (`OffscreenCanvas`, blob URLs,
WebP, JPEG EXIF parser, recorded-WebM video thumbnails) in Chrome under both
dart2js and dart2wasm. The native integration suite (20 tests) exercises
resizing/re-encoding, HEIC/WebP capability gating, EXIF read/write, passthrough
copy, `processFile`/`processUri`, `generateThumbnail`, video trimming and
frame extraction, `deleteAsset`/`saveAsset`, `clearCache`, `pruneCache`,
`saveToGallery`, the native `progress` stream, validation and error paths
through the real Nitro FFI bridge on macOS, iOS and Android. On Android it also
processes a 30 MP (6000x5000) JPEG fixture and asserts the 96 MB bitmap budget
downsamples it to 3000x2500, and the process-death recovery path is tested on a
fresh app process with:

```bash
tool/android_process_death_test.sh emulator-5554
```

That script seeds the persisted SharedPreferences result the picker leaves
after process death, launches the example in a new process and verifies the
logcat marker `nitro_media_picker recovered: 1 item(s) recovered.jpg`.

CI (`.github/workflows/ci.yml`) runs analysis, unit tests, browser tests,
macOS/iOS/Android integration suites, Windows and Linux builds, and a pub.dev
dry run. Publishing is manual: bump `pubspec.yaml` and `CHANGELOG.md`, verify
the dry run, then run `flutter pub publish --force`.

## Links

- [pub.dev](https://pub.dev/packages/nitro_media_picker)
- [GitHub repository](https://github.com/Shreemanarjun/nitro_media_picker)
- [Issue tracker](https://github.com/Shreemanarjun/nitro_media_picker/issues)
- [Nitrogen SDK](https://github.com/Shreemanarjun/nitro_ecosystem)
- [Support development](https://buymeacoffee.com/shreemanarjun)

## License

MIT — see [LICENSE](LICENSE).
Copyright (c) 2026 Shreeman Arjun Sahu.
