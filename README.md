# nitro_media_picker

[![Platform](https://img.shields.io/badge/platform-android%20%7C%20ios%20%7C%20macos%20%7C%20windows%20%7C%20linux%20%7C%20web-blue)](https://pub.dev/packages/nitro_media_picker)

A high-performance Flutter media picker built on the
[Nitrogen SDK](https://github.com/Shreemanarjun/nitro_ecosystem) (`nitro` FFI
instead of method channels). Pick photos and videos from the system library or
capture them with the camera on every platform, with optional resizing,
re-encoding, EXIF orientation correction and metadata.

```dart
final result = await pickMedia(
  const PickMediaOptions(
    mediaKinds: [MediaKind.image, MediaKind.video],
    selectionLimit: 5,
    orderedSelection: true,
    maxWidth: 2048,
    quality: 0.85,
    format: OutputFormat.jpeg,
  ),
);
if (!result.canceled) {
  for (final asset in result.assets) {
    print('${asset.path} ${asset.width}x${asset.height} ${asset.fileSize}B');
  }
}

final photo = await captureMedia(const CaptureMediaOptions(maxWidth: 1600));
```

## Features

- **All platforms**: Android, iOS, macOS, Windows, Linux and Web.
- **System pickers everywhere** — Android Photo Picker (with Play services
  backport / document picker fallback), iOS `PHPickerViewController`, macOS
  `NSOpenPanel`, Windows `IFileOpenDialog`, Linux `GtkFileChooserNative`, Web
  `<input type="file">`.
- **Camera capture** — Android camera app, iOS `UIImagePickerController`,
  macOS `AVCaptureSession` window, Web file input with `capture`.
- **Fast**:
  - `original` format with no size limit copies the file untouched (kernel
    copy on Android/Apple/desktop).
  - Re-encoded images are decoded at the target size (ImageIO thumbnails on
    Apple, `inSampleSize` + `ImageDecoder`/`BitmapFactory` on Android, WIC
    scaler on Windows, GdkPixbuf on Linux, canvas on Web) — no full-size
    rotated/scaled copy in memory.
  - Up to 3 picked items are processed concurrently off the UI thread.
  - Nitro FFI calls (`@nitroNativeAsync`) on native platforms; no method
    channel overhead.
- **Resize + re-encode** to JPEG, PNG or HEIC (HEIC output is HEIC on Apple;
  Android, Windows, Linux and Web write JPEG).
- **EXIF** orientation applied to pixels; optional EXIF/GPS metadata in the
  result and in re-encoded files (stripped otherwise).
- **Videos** are copied untouched with dimensions and duration included.
- **Android process-death recovery** via `getPendingResult()`.

## Platform support

| Capability | Android | iOS | macOS | Windows | Linux | Web |
| --- | --- | --- | --- | --- | --- | --- |
| Pick images/videos | ✅ | ✅ (iOS 14+ multi-select; iOS 13 single-select) | ✅ | ✅ | ✅ | ✅ |
| Multi-select | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| Ordered selection | best effort | ✅ (iOS 15+) | — | — | — | file order |
| Capture photo/video | ✅ | ✅ | ✅ | ❌ `E_CAMERA_UNAVAILABLE` | ❌ `E_CAMERA_UNAVAILABLE` | ✅ (browser `capture`) |
| Resize / re-encode | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| EXIF orientation | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ (browser decode) |
| EXIF metadata (`includeExif`) | common tags | full groups | full groups | common tags | orientation + size | JPEG common tags |
| Video dimensions / duration | ✅ | ✅ | ✅ | ✅ | ✅ (MP4/MOV) | ✅ |
| Pending result after process death | ✅ | — | — | — | — | — |

Notes:

- On Web there is no filesystem: each asset is a `Blob` object URL available
  via both `path` and `uri`; `clearCache()` revokes them. HEIC output falls back
  to JPEG.
- `captureMedia` on Web uses `<input type="file" capture>`: mobile browsers open
  the camera; desktop browsers open the file chooser.
- Windows/Linux camera capture is not implemented yet; picking and image/video
  processing work fully. `isCameraAvailable()` returns `false` there.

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
if (pending != null) { /* show pending.assets */ }
```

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

### `pickMedia([PickMediaOptions options])`

Opens the system photo picker and resolves to a `PickResult` (`canceled: true`
when dismissed without selection).

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `mediaKinds` | `List<MediaKind>` | `[image]` | Which kinds the picker offers. |
| `selectionLimit` | `int` | `1` | Max items; `0` allows as many as the platform accepts. |
| `orderedSelection` | `bool` | `false` | Return items in the order the user selected them where supported. |
| `maxWidth`, `maxHeight` | `int` | `0` | Scale images down to fit (pixels); `0` = no limit. Never upscales. |
| `quality` | `double` | `0.8` | 0..1, used when an image is re-encoded. |
| `format` | `OutputFormat` | `original` | `original` keeps the file untouched unless resized; otherwise `jpeg`, `png` or `heic`. |
| `includeExif` | `bool` | `false` | Include EXIF/GPS/TIFF metadata in the result and in written files. |

### `captureMedia([CaptureMediaOptions options])`

Opens the camera to take one photo or record one video. Options: `kind`
(`image`/`video`), `camera` (`back`/`front`), `maxDuration` (seconds, 0 =
unlimited), plus `maxWidth`, `maxHeight`, `quality`, `format`, `includeExif`
as above.

### Other functions

- `Future<PickResult?> getPendingResult()` — see Android section.
- `bool isCameraAvailable()` — whether the device can capture with a camera.
- `Future<int> clearCache()` — deletes every file this package wrote to its
  cache folder (Web: revokes object URLs) and returns the count.
- `Future<PickedAsset> processFile(String path, [PickMediaOptions options])` —
  runs a copy of an image/video file through the same pipeline as a pick
  without touching the original.
- `Future<PickedAsset> processEncodedImage(Uint8List data, String fileExtension, [PickMediaOptions options])` —
  runs encoded image bytes through the same pipeline.

### Results

`PickResult` has `canceled` and `assets` (empty when canceled), plus
`hasResult`. Each `PickedAsset` contains:

| Field | Description |
| --- | --- |
| `path`, `uri` | Absolute cache path and `file://` URL (Web: Blob object URL). |
| `kind` | `MediaKind.image` or `MediaKind.video`. |
| `mimeType` | MIME type of the written file. |
| `width`, `height` | Displayed pixel dimensions (EXIF orientation applied). |
| `fileSize` | Size of the written file in bytes. |
| `fileName` | Name of the written file. |
| `durationMs` | Duration in milliseconds for videos (0 for images). |
| `assetId` | Photo-library identifier on iOS when exposed; null otherwise. |
| `exif` | Decoded EXIF/GPS/TIFF map when `includeExif` is true; null otherwise. |

### Errors

Failures throw `MediaPickerException` with a stable `code`:

| Code | When |
| --- | --- |
| `E_BUSY` | Another picker or camera from this package is already open. |
| `E_INVALID_OPTIONS` | An option is out of range (checked before anything opens). |
| `E_CAMERA_UNAVAILABLE` | No camera/camera app, or capture is unsupported on this platform. |
| `E_PERMISSION_DENIED` | Camera access was refused. |
| `E_NO_ACTIVITY` / `E_NO_VIEW_CONTROLLER` | No visible screen to present from. |
| `E_PRESENTATION_FAILED` | The picker/camera could not be presented. |
| `E_UNSUPPORTED_MEDIA` | Selected item could not be decoded or is not a requested kind. |
| `E_PROCESSING_FAILED` | A file could not be read, decoded, copied or written. |
| `E_SETUP_REQUIRED` | The native plugin is not attached. |
| `E_UNKNOWN` | Any other platform error. |

Cancellation is not an error: it resolves with `PickResult.canceled()`.

Files stay in the cache folder until you delete them or call `clearCache()`.
The OS may also clear the cache folder when storage is low, so copy files you
want to keep.

## Performance notes

- **Fast path**: `format: original` with `maxWidth == 0 && maxHeight == 0` copies
  the original file without decoding or re-encoding. Apple uses
  `FileManager.copyItem`, Android uses kernel `FileChannel.transferTo`, desktop
  uses filesystem copy, Web passes the `Blob` through.
- **Resize while decoding**: Apple uses `CGImageSourceCreateThumbnailAtIndex`
  with transform + max pixel size; Android computes `inSampleSize` before
  decoding and applies orientation + exact scaling once; Windows uses a WIC
  flip rotator + scaler feeding the encoder; Linux uses GdkPixbuf rotate/scale;
  Web draws straight to an `OffscreenCanvas` at target size.
- **Concurrency**: picked items are processed by at most 3 workers at a time off
  the UI thread, preserving selection order.

## Testing

```bash
flutter analyze
flutter test test/models_test.dart
cd example && flutter test integration_test/media_picker_test.dart -d macos
```

The macOS integration suite exercises resizing/re-encoding, passthrough copy,
EXIF handling, `processFile`, `clearCache`, validation and error paths through
the real Nitro FFI bridge.

## License

MIT — see [LICENSE](LICENSE).
