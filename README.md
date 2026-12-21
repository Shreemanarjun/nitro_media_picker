# nitro_media_picker

[![Platform](https://img.shields.io/badge/platform-android%20%7C%20ios%20%7C%20macos%20%7C%20windows%20%7C%20linux%20%7C%20web-blue)](https://pub.dev/packages/nitro_media_picker)

A high-performance Flutter media picker built on the
[Nitrogen SDK](https://github.com/Shreemanarjun/nitro_ecosystem) (`nitro` FFI
instead of method channels). Pick photos and videos from the system library or
capture them with the camera on every platform, with optional resizing,
re-encoding, EXIF orientation correction and metadata.

```dart
final caps = await MediaPicker.instance.capabilities;
if (!caps.canPick) return;

final result = await pickMedia(
  const PickMediaOptions(
    mediaKinds: [MediaKind.image, MediaKind.video],
    selectionLimit: 5,
    processing: ImageProcessingOptions(
      maxWidth: 2048,
      quality: 0.85,
      format: OutputFormat.jpeg,
    ),
  ),
);
if (!result.canceled) {
  for (final asset in result.assets) {
    print('${asset.path ?? asset.uri} ${asset.width}x${asset.height} '
        '${asset.fileSize}B');
  }
}

final photo = await captureMedia(const CaptureMediaOptions(
  processing: ImageProcessingOptions(maxWidth: 1600),
));
```

## Features

- **All platforms**: Android, iOS, macOS, Windows, Linux and Web.
- **System pickers everywhere** — Android Photo Picker (with Play services
  backport / document picker fallback), iOS `PHPickerViewController`, macOS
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
- **Resize + re-encode** to JPEG, PNG or HEIC. HEIC is only written where
  `capabilities.supportsHeicOutput` is true (Apple platforms); elsewhere
  requesting `OutputFormat.heic` throws `E_UNSUPPORTED_FORMAT`.
- **EXIF** orientation applied to pixels; optional EXIF/GPS metadata in the
  result and in re-encoded files (stripped otherwise).
- **Videos** are copied untouched with dimensions and duration included.
- **Android process-death recovery** via a non-blocking `getPendingResult()`.
- **Testable** — swap in your own `MediaPickerPlatform` with
  `MediaPicker(platform: ...)` or `debugSetMediaPickerPlatform`.

## Platform support

Values below are exactly what `MediaPicker.instance.capabilities` reports.

| Capability | Android | iOS | macOS | Windows | Linux | Web |
| --- | --- | --- | --- | --- | --- | --- |
| `canPick` (images/videos) | ✅ | ✅ (iOS 14+ multi-select; iOS 13 single-select) | ✅ | ✅ | ✅ | ✅ |
| `supportsMultiSelect` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| `supportsOrderedSelection` | — | — | — | — | — | — |
| `canCapture` | ✅ | ✅ | ✅ | ❌ | ❌ | ✅ (browser `capture`) |
| `supportsHeicOutput` | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ |
| `supportsPendingResult` | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| `supportsExif` | ✅ (common tags) | ✅ (full groups) | ✅ (full groups) | ✅ (common tags) | ❌ (orientation + size only) | ✅ (JPEG subset) |
| Video dimensions / duration | ✅ | ✅ | ✅ | ✅ | ✅ (MP4/MOV) | ✅ |

Notes:

- `orderedSelection` is best effort everywhere; no current backend reports
  `supportsOrderedSelection`.
- On Web there is no filesystem: `PickedAsset.path` is `null` and
  `PickedAsset.uri` is a `blob:` object URL. `clearCache()` revokes them.
- `captureMedia` on Web uses `<input type="file" capture>`: mobile browsers open
  the camera; desktop browsers open the file chooser.
- Windows/Linux camera capture is not implemented yet; picking and image/video
  processing work fully. `capabilities.canCapture` is `false` there and
  `captureMedia` throws `E_UNSUPPORTED_OPERATION`.

## Install

```yaml
dependencies:
  flutter:
    sdk: flutter
  nitro_media_picker: ^0.1.0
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
// supportsOrderedSelection, supportsHeicOutput, supportsPendingResult, supportsExif
```

### `pickMedia([PickMediaOptions options])`

Opens the system photo picker and resolves to a `PickResult` (`canceled: true`
when dismissed without selection). Throws `E_UNSUPPORTED_OPERATION` when
`caps.canPick` is false, and `E_UNSUPPORTED_FORMAT` for `OutputFormat.heic`
when `caps.supportsHeicOutput` is false.

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `mediaKinds` | `List<MediaKind>` | `[image]` | Which kinds the picker offers. |
| `selectionLimit` | `int?` | `1` | Max items; `null` allows as many as the platform accepts. |
| `orderedSelection` | `bool` | `false` | Best-effort selection order. |
| `processing` | `ImageProcessingOptions` | `ImageProcessingOptions.none` | Resize / encode / metadata options. |

`ImageProcessingOptions`:

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `maxWidth`, `maxHeight` | `int?` | `null` | Scale images down to fit (pixels); `null` = no limit. Never upscales. |
| `quality` | `double` | `0.85` | 0..1, used when an image is re-encoded. |
| `format` | `OutputFormat` | `original` | `original` keeps the file untouched unless resized; otherwise `jpeg`, `png` or `heic`. |
| `includeExif` | `bool` | `false` | Include EXIF/GPS/TIFF metadata in the result and in written files. |

All option classes are immutable with `copyWith`, `==`, `hashCode` and
`toString`.

### `captureMedia([CaptureMediaOptions options])`

Opens the camera to take one photo or record one video. Throws
`E_UNSUPPORTED_OPERATION` when `caps.canCapture` is false.

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `kind` | `MediaKind` | `image` | Take a photo or record a video. |
| `camera` | `CameraDevice` | `back` | Starting camera; camera apps may ignore it. |
| `maxDuration` | `Duration?` | `null` | Longest video; camera apps may clamp it. |
| `processing` | `ImageProcessingOptions` | none | Resize / encode / metadata options. |

### Other functions

- `Future<PickResult?> getPendingResult({Duration timeout = Duration.zero})` —
  see Android section. Returns `null` on platforms without
  `supportsPendingResult`.
- `Future<int> clearCache()` — deletes every file this package wrote to its
  cache folder (Web: revokes object URLs) and returns the count. Assets already
  handed out stop being valid.
- `Future<PickedAsset> processFile(String path, [ImageProcessingOptions options])`
  — native only: runs a copy of an image file through the same pipeline as a
  pick without touching the original. Web throws `E_UNSUPPORTED_OPERATION`.
- `Future<PickedAsset> processBytes(Uint8List data, String fileExtension, [ImageProcessingOptions options])`
  — cross-platform: runs encoded image bytes through the same pipeline.

Every function also exists as a method on `MediaPicker`, which accepts a
custom `MediaPickerPlatform`:

```dart
class FakePicker implements MediaPickerPlatform { /* ... */ }

final picker = MediaPicker(platform: FakePicker());
await picker.pick(const PickMediaOptions());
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
| `fileName` | Name of the written file. |
| `durationMs` / `duration` | Video length (0 for images). |
| `assetId` | Photo-library identifier on iOS when exposed; null otherwise. |
| `exif` | Decoded EXIF/GPS/TIFF map when `includeExif` is true; null otherwise. |
| `isInMemory` | True on Web (no filesystem path). |
| `readBytes()` | `Future<Uint8List>` — reads the cache file (Web: fetches `uri`). |

### Errors

Every failure throws `MediaPickerException` with a stable `code` and a message:

| Code | When |
| --- | --- |
| `E_BUSY` | Another picker or camera from this package is already open. |
| `E_INVALID_OPTIONS` | An option is out of range (checked before anything opens). |
| `E_UNSUPPORTED_OPERATION` | The platform cannot do this (`canCapture` false, `processFile` on Web). |
| `E_UNSUPPORTED_FORMAT` | `OutputFormat.heic` on a platform without HEIC encoding. |
| `E_CAMERA_UNAVAILABLE` | No camera/camera app on a platform that supports capture. |
| `E_PERMISSION_DENIED` | Camera access was refused. |
| `E_NO_ACTIVITY` / `E_NO_VIEW_CONTROLLER` | No visible screen to present from. |
| `E_PRESENTATION_FAILED` | The picker/camera could not be presented. |
| `E_UNSUPPORTED_MEDIA` | Selected item could not be decoded or is not a requested kind. |
| `E_PROCESSING_FAILED` | A file could not be read, decoded, copied or written. |
| `E_SETUP_REQUIRED` | The native plugin is not attached. |
| `E_UNKNOWN` | Any other platform error. |

`MediaPickerException.isUnsupported` is true for the codes where retrying
cannot help (`E_UNSUPPORTED_OPERATION`, `E_UNSUPPORTED_FORMAT`,
`E_CAMERA_UNAVAILABLE`, `E_NOT_IMPLEMENTED`).

Cancellation is not an error: it resolves with `PickResult.canceled()`.

Files stay in the cache folder until you delete them or call `clearCache()`.
The OS may also clear the cache folder when storage is low, so copy files you
want to keep.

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

The unit suite covers option validation, value semantics and the `MediaPicker`
facade against a fake `MediaPickerPlatform` (capability gating, HEIC rejection,
pending-result states, error mapping). The browser suite runs the real web
backend (`OffscreenCanvas`, blob URLs, JPEG EXIF parser) in Chrome under both
dart2js and dart2wasm. The native integration suite (11 tests) exercises
resizing/re-encoding, capability-checked HEIC output, passthrough copy, EXIF
handling, `processBytes`, `processFile`, `clearCache`, validation and error
paths through the real Nitro FFI bridge on macOS, iOS and Android.

## License

MIT — see [LICENSE](LICENSE).
