# nitro_media_picker

[![pub version](https://img.shields.io/pub/v/nitro_media_picker.svg)](https://pub.dev/packages/nitro_media_picker)
[![Platform](https://img.shields.io/badge/platform-android%20%7C%20ios%20%7C%20macos%20%7C%20windows%20%7C%20linux%20%7C%20web-blue)](https://pub.dev/packages/nitro_media_picker)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

`nitro_media_picker` picks photos and videos from the system library or the camera on Android, iOS, macOS, Windows, Linux, and Web. Native platforms call the system picker through [Nitro](https://github.com/Shreemanarjun/nitro_ecosystem) FFI instead of a method channel. Picked images can be resized, re-encoded as JPEG, PNG, HEIC, or WebP, and returned with typed EXIF metadata. Picked or captured videos can be trimmed, and any asset can produce a JPEG thumbnail.

## Features

- System pickers on Android, iOS, macOS, Windows, Linux, and Web.
- Camera capture on Android, iOS, macOS, and Web.
- Capability checks before system UI opens. Unsupported formats and operations throw typed errors.
- Resize and re-encode to JPEG, PNG, HEIC on Apple platforms, and WebP on Android and Web. Supports `maxDimension`, contain/cover fitting, aspect-ratio crops, normalized crop rectangles, metadata stripping, and animation-preserving passthrough.
- Typed `ExifMetadata` on every platform. `includeExif` reads metadata and writes it into re-encoded images on Apple platforms and Android; `stripMetadata` removes embedded metadata.
- Video trimming on Android, iOS, and macOS.
- JPEG thumbnails for images on every platform and for videos on Android, iOS, macOS, and Web.
- Cache management with `cacheInfo`, `listCachedAssets`, `releaseAsset`/`PickedAsset.release`, `clearCache`, `pruneCache`, `deleteAsset`, `saveAsset`, streaming `saveAssetStream`, and Android `saveToGallery`.
- Progress streams, per-operation handles (`PickOperation`, `ProcessingOperation`, `SaveOperation`), and picker cancellation.
- True per-asset live streaming from native pick/capture through `PickAssetEvent.live`.
- Android process-death recovery through `getPendingResult`.
- Injectable `MediaPickerPlatform`, optional capability interfaces (`MediaSourceProcessor`, `PickedAssetStreamer`, `AssetHandleResolver`, `CacheInspector`, `StreamingAssetSaver`, `MediaClipboardReader`, `AssetReleaser`), and `FakeMediaPickerPlatform` for tests.
- Chunked `openRead` and `readRange` reads plus typed `pickStream` events, `MediaSource` imports, clipboard/drop adapters, and serializable `PickedAssetHandle`s on every platform.
- Structured `MediaPickerException` with `operation`, `isRetryable`, and `details`.
- Flutter and DartNative hosts on Android and iOS. The core package has no Flutter SDK dependency.
- Opt-in gallery layer in `package:nitro_media_picker/gallery.dart` for custom picker UIs: permission status, albums, paginated assets, native thumbnails, original downloads, save, and delete on Android MediaStore and iOS PhotoKit. The system picker stays permission-free.
- Custom picker example screen with album tabs, paginated grid, selection badges, limited-access banner, camera tile, and thumbnail cache sizing.

## Screenshots

Android example showing both picking modes.

| System picker | Custom gallery picker |
| --- | --- |
| ![Native Android photo picker with two photos selected](doc/screenshots/system-picker.png) | ![Custom gallery picker with three photos selected](doc/screenshots/custom-gallery-picker.png) |
| Native Android Photo Picker — no photo-library permission required. | Opt-in `gallery.dart` layer — albums, camera tile, native thumbnails and selection badges. |
| ![System-picked photos returned to the app with metadata](doc/screenshots/system-picker-result.png) | ![Gallery-picked photos returned to the app with metadata](doc/screenshots/custom-gallery-picker-result.png) |
| Picked assets returned with dimensions, MIME type and cache path. | Selected originals imported through `galleryFile` into the same `PickedAsset` API. |

## Install

```yaml
dependencies:
  flutter:
    sdk: flutter
  nitro_media_picker: ^1.2.1
```

Requires Dart 3.7 or later and `nitro` ^1.0.0. Flutter apps require Flutter 3.29 or later. DartNative apps resolve the pure-Dart core without the Flutter SDK.

## Quick start

```dart
import 'package:nitro_media_picker/nitro_media_picker.dart';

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
    print('${asset.path ?? asset.uri} ${asset.width}x${asset.height}');
  }
}

final capture = await captureMedia(
  CaptureMediaOptions.photo(
    processing: const MediaProcessingOptions(maxWidth: 1600),
  ),
);
final photo = capture.single;
if (photo != null) {
  final thumbnail = await generateThumbnail(photo, maxDimension: 256);
}
```

## Platform support

These tables describe the values returned by `MediaPicker.instance.capabilities`. Call `refreshCapabilities()` after a permission or environment change if you cached the result.

### Capability flags

| Flag | Android | iOS | macOS | Windows | Linux | Web |
| --- | --- | --- | --- | --- | --- | --- |
| `canPick` | Yes | Yes | Yes | Yes | Yes | Yes |
| `canCapture` | Yes when a camera and a camera app exist | Yes when a camera exists | Yes when a camera exists | No | No | Yes |
| `supportsVideo` | Yes | Yes | Yes | Yes | Yes | Yes |
| `supportsMultiSelect` | Yes | Yes | Yes | Yes | Yes | Yes |
| `supportsOrderedSelection` | No | Yes on iOS 15 and later | No | No | No | No |
| `supportsHeicOutput` | No | Yes | Yes | No | No | No |
| `supportsWebpOutput` | Yes | No | No | No | No | Yes |
| `supportsVideoThumbnails` | Yes | Yes | Yes | No | No | Yes |
| `supportsVideoTrimming` | Yes | Yes | Yes | No | No | No |
| `supportsPendingResult` | Yes | No | No | No | No | No |
| `supportsExif` | Yes | Yes | Yes | Yes | No | Yes |
| `supportsExifWrite` | Yes | Yes | Yes | No | No | No |
| `supportsSaveToGallery` | Yes | No | No | No | No | No |
| `supportsGallery` | Yes | Yes | No | No | No | No |
| `supportsAlbums` | Yes | Yes | No | No | No | No |
| `supportsGallerySave` | Yes | Yes | No | No | No | No |
| `supportsGalleryDelete` | Yes | Yes | No | No | No | No |
| `supportsLimitedAccess` | Yes on Android 14 and later | Yes | No | No | No | No |

Requesting `OutputFormat.heic` or `OutputFormat.webp` where the matching capability is false throws `E_UNSUPPORTED_FORMAT`. Setting `maxVideoDuration` where `supportsVideoTrimming` is false throws `E_UNSUPPORTED_OPERATION`.

The `supportsGallery`, `supportsAlbums`, `supportsGallerySave`, `supportsGalleryDelete`, and `supportsLimitedAccess` flags describe the opt-in gallery layer imported from `package:nitro_media_picker/gallery.dart`. The plain `nitro_media_picker.dart` import keeps the system picker permission-free on every platform.

On Web, `supportsWebpOutput` is true because most browsers can encode WebP in canvas. Encoding calls throw `E_UNSUPPORTED_FORMAT` when the browser falls back to PNG.

### Pickers and camera

| Feature | Android | iOS | macOS | Windows | Linux | Web |
| --- | --- | --- | --- | --- | --- | --- |
| Image and video picker | Photo Picker with Play services backport and document picker fallback | `PHPickerViewController`, with `UIImagePickerController` fallback on iOS 13 | `NSOpenPanel` | `IFileOpenDialog` | `GtkFileChooserNative` | `<input type="file">` |
| Camera capture | Installed camera app through `ACTION_IMAGE_CAPTURE` or `ACTION_VIDEO_CAPTURE` | `UIImagePickerController` | `AVCaptureSession` window | Not implemented | Not implemented | `<input capture>` |
| Ordered selection | No | Yes on iOS 15 and later | No | No | No | No |

- Android multi-select falls back to the system document picker, which does not guarantee selection order. The flag stays `false`.
- iOS 13 uses a single-select legacy picker. iOS 14 uses `PHPickerViewController` and reports `supportsOrderedSelection: false`. iOS 15 and later set `PHPickerConfiguration.selection = .ordered` when `orderedSelection` is true.
- `NSOpenPanel` returns URLs in display order, so macOS reports `supportsOrderedSelection: false`.
- Web uses a file input. With `captureMedia`, mobile browsers open the camera through the `capture` attribute. Desktop browsers open the file chooser.
- Windows and Linux pick files, then process images and videos. Camera capture returns `canCapture: false` and throws `E_UNSUPPORTED_OPERATION`.

### EXIF metadata

| Platform | Metadata read with `includeExif` | Metadata written into re-encoded files with `includeExif` |
| --- | --- | --- |
| Android | Make, Model, DateTime, DateTimeOriginal, ImageWidth, ImageHeight, FNumber, ExposureTime, FocalLength, GPS latitude, longitude and altitude, ISOSpeedRatings, Orientation | JPEG only. Copies source tags to the output and sets PixelXDimension, PixelYDimension and Orientation to 1. |
| iOS and macOS | ImageIO property groups: Exif, TIFF, GPS, and top-level dimensions and orientation | Copies source property groups to the output and sets Orientation to 1. |
| Windows | Make, Model, DateTimeOriginal, Orientation, FNumber, ExposureTime, FocalLength, ISOSpeedRatings, GPS latitude and longitude, PixelWidth, PixelHeight | No. |
| Linux | `supportsExif` is false. `includeExif` returns Orientation, PixelWidth, PixelHeight, and DPI when GdkPixbuf reports it. Camera EXIF and GPS are not read. | No. |
| Web | JPEG EXIF subset: Make, Model, Orientation, DateTime, DateTimeOriginal, ExposureTime, FNumber, ISOSpeedRatings, FocalLength. ImageWidth and ImageHeight report the displayed size. | No. Passthrough copies keep the original bytes. Canvas re-encoding strips metadata. |

`ExifMetadata` normalizes these keys, so callers read the same fields on every platform. The original map stays in `ExifMetadata.raw`.

### Processing, cache, and progress

| Feature | Android | iOS | macOS | Windows | Linux | Web |
| --- | --- | --- | --- | --- | --- | --- |
| `processBytes` | Yes | Yes | Yes | Yes | Yes | Yes |
| `processFile` | Yes | Yes | Yes | Yes | Yes | No, throws `E_UNSUPPORTED_OPERATION` |
| `processUri` | `file://` and paths | `file://` and paths | `file://` and paths | `file://` and paths | `file://` and paths | Blob URLs and HTTP or HTTPS URLs with CORS |
| Video trimming | Yes | Yes | Yes | No | No | No |
| Video thumbnails | Yes | Yes | Yes | No | No | Yes |
| `progress` events | Yes | Yes | Yes | Yes | Yes | Yes |
| `cancelActivePicker()` | Yes, best effort | Yes | Yes | Returns `false` | Returns `false` | Returns `false` |
| `clearCache` and `pruneCache` | Yes | Yes | Yes | Yes | Yes | Yes, for tracked blob URLs |
| `saveToGallery` | Yes | No | No | No | No | No |

Web details:

- `PickedAsset.path` is `null`. `PickedAsset.uri` is a `blob:` URL created by this package.
- `PickedAsset.openRead()` slices the browser `Blob` one chunk at a time, and `readRange()` returns only the requested bytes. `readBytes()` still materializes the whole file, so use the chunked methods for large media. Import `package:nitro_media_picker/web.dart` to access the typed `web.Blob` (`asset.blob`) or original `web.File` (`asset.file`) directly.
- `package:nitro_media_picker/web.dart` also adds `processWebFile(web.File, [options])`, `processWebBlob(web.Blob, {fileName, kind, options})`, `readWebClipboardMedia`, `droppedWebMediaSources`, `importDroppedWebMedia`, and `WebFileMediaSource` / `WebBlobMediaSource` for `importMedia`. Use these with a custom input, drag and drop, paste, or a recorded `Blob` without converting to bytes first.
- A passthrough pick keeps the original browser `File`; resized or re-encoded images expose the encoded `Blob` as `asset.blob` with `asset.file == null`. Requested `includeExif` reads at most a 256 KiB prefix for the JPEG EXIF subset. Canvas re-encoding strips metadata unless passthrough is used, and `stripMetadata` forces re-encoding. Animated GIF/APNG/WebP transforms require `preserveAnimation: false`.
- `cacheInfo` and `listCachedAssets` report tracked blob URLs, and `openAssetHandle` re-opens handles while the blob URL is still tracked.
- `clearCache`, `pruneCache`, and `deleteAsset` revoke tracked blob URLs.
- `saveAsset` starts a browser download named after `PickedAsset.fileName`.
- `processFile` has no filesystem to read. Use `processBytes` for bytes or `processUri` for a fetchable URL.
- `processUri` fetches blob URLs and HTTP or HTTPS URLs with CORS headers. A non-2xx response or network error throws `E_PROCESSING_FAILED`.
- The file input listens for the `cancel` event. Browsers without that event detect dismissal when the window regains focus and no files are selected.
- Video thumbnails draw the video element into an `OffscreenCanvas` and encode JPEG.
- The Web backend uses browser elements and the Fetch API. It does not load the Nitro native library.

Linux details:

- `supportsExif` is `false` because the backend reads no camera EXIF or GPS tags. Orientation and pixel dimensions still come from GdkPixbuf when `includeExif` is true.
- Video metadata reads the `moov` box from MP4 and MOV files. Other video containers are copied without dimensions or duration.

Android details:

- `saveToGallery` inserts into `MediaStore.Images` or `MediaStore.Video` under Pictures or Videos. Android 10 and later need no storage permission for this insert. Older versions require `WRITE_EXTERNAL_STORAGE`.
- `cancelActivePicker()` calls `Activity.finishActivity` for the pending picker request. Some system pickers ignore this call, so the return value means the request was sent.
- `getPendingResult` returns saved results from SharedPreferences after process death.

Only Android persists a pick or capture across process death. Every other platform returns `supportsPendingResult: false` and `getPendingResult` returns `null` without calling the native backend.

## Platform setup

These steps configure permissions and system files for each platform. Picking photos and videos usually needs no extra permission.

### Android setup

No manifest changes are required. The plugin manifest adds the `<queries>` entries for the Photo Picker and camera intents, and a `FileProvider` named `${applicationId}.nitro_media_picker.fileprovider`.

If your app declares `android.permission.CAMERA`, Android requires the user to grant it before the camera app starts. `captureMedia` requests the permission and throws `E_PERMISSION_DENIED` when the user refuses it. If your app does not declare `CAMERA`, camera capture starts without a permission request.

`saveToGallery` writes to `MediaStore` without a storage permission on Android 10 and later. On Android 9 and earlier, the app needs `WRITE_EXTERNAL_STORAGE`.

Call `getPendingResult()` once during app startup. The call returns a saved result if Android killed the app while the picker or camera was open.

```dart
final pending = await getPendingResult();
if (pending == null) {
  // No saved result. A picker may still be open in another process.
} else if (pending.canceled) {
  // The saved pick was canceled.
} else {
  // Use pending.assets.
}
```

The default call does not wait. Pass a timeout to wait briefly for a picker that is still open:

```dart
final pending = await getPendingResult(timeout: const Duration(seconds: 2));
```

### iOS setup

Add camera usage descriptions to `ios/Runner/Info.plist` before you call `captureMedia`:

```xml
<key>NSCameraUsageDescription</key>
<string>This app uses the camera to capture photos and videos.</string>
<key>NSMicrophoneUsageDescription</key>
<string>This app uses the microphone when recording videos.</string>
```

`pickMedia` uses `PHPickerViewController` on iOS 14 and later and needs no photo library permission. Files stay in the app cache folder.

Set the deployment target to iOS 13.0 or later. Ordered selection uses `PHPickerConfiguration.selection` on iOS 15 and later.

### macOS setup

When App Sandbox is enabled, add these entitlements to `macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`:

```xml
<key>com.apple.security.files.user-selected.read-only</key>
<true/>
<key>com.apple.security.device.camera</key>
<true/>
```

Add camera usage descriptions to `macos/Runner/Info.plist`:

```xml
<key>NSCameraUsageDescription</key>
<string>This app uses the camera to capture photos and videos.</string>
<key>NSMicrophoneUsageDescription</key>
<string>This app uses the microphone when recording videos.</string>
```

Set the deployment target to macOS 10.15 or later. `NSOpenPanel` filters files with `allowedContentTypes` on macOS 11 and later and `allowedFileTypes` on earlier versions.

### Windows setup

No setup is required. The plugin uses Windows Imaging Component, Media Foundation, and the Win32 common file dialog.

### Linux setup

Install the Flutter Linux build tools and GdkPixbuf development headers. On Ubuntu or Debian:

```bash
sudo apt-get install clang cmake ninja-build pkg-config libgtk-3-dev libgdk-pixbuf-2.0-dev
```

No extra runtime service is required. `pickMedia` uses `GtkFileChooserNative`, so the system file chooser portal works when one is installed.

### Web setup

No setup is required.

- `pickMedia` creates an `<input type="file">`.
- `captureMedia` adds the `capture` attribute. Mobile browsers open the camera, and desktop browsers open the file chooser.
- `saveAsset` starts a browser download.
- `processUri` fetches the URL. Cross-origin URLs need CORS headers.
- `processFile` throws `E_UNSUPPORTED_OPERATION` because browsers do not expose a file path.

### DartNative

The package core is pure Dart and runs in DartNative on Android and iOS. Add it to the DartNative app `pubspec.yaml`:

```yaml
dependencies:
  dartnative: ^1.0.0
  dartnative_ios: ^1.0.0
  dartnative_android: ^1.0.0
  nitro: ^1.0.0
  nitro_media_picker: ^1.2.1
```

Run `dn pub get`. DartNative adds `NitroMediaPickerPlugin` to the generated Android plugin registrant. The Dart API needs no extra registrant call: import `package:nitro_media_picker/nitro_media_picker.dart` and use the quick-start code.

On Android the plugin registers through `NitroMediaPickerPlugin`, tracks the foreground activity with `Application.ActivityLifecycleCallbacks`, and launches each picker or camera request from the transparent `MediaPickerActivity`. On iOS `NitroMediaPickerImpl` self-registers through `NitroMediaPickerRegistry`. The Android and iOS permission setup above applies unchanged. Web is not a DartNative target for this package.

### Gallery layer permissions

The system picker (`nitro_media_picker.dart`) needs no photo-library permission. The opt-in gallery layer (`gallery.dart`) is implemented on Android with MediaStore and on iOS with PhotoKit. It is the only layer that reads the library directly, so the host app declares these permissions itself; the plugin manifest and podspec declare none of them.

Android `AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.READ_MEDIA_IMAGES" />
<uses-permission android:name="android.permission.READ_MEDIA_VIDEO" />
<uses-permission android:name="android.permission.READ_MEDIA_VISUAL_USER_SELECTED" />
<uses-permission
    android:name="android.permission.READ_EXTERNAL_STORAGE"
    android:maxSdkVersion="32" />
<uses-permission
    android:name="android.permission.WRITE_EXTERNAL_STORAGE"
    android:maxSdkVersion="28" />
```

iOS `Info.plist`:

```xml
<key>NSPhotoLibraryUsageDescription</key>
<string>Read your photo library to show media in the custom picker.</string>
<key>NSPhotoLibraryAddUsageDescription</key>
<string>Save edited photos and videos to your photo library.</string>
```

Call `galleryPermission(request: true)` before reading. On Android 14 and iOS the user can choose limited access; `GalleryPermission.limited` means the gallery methods still work on the selected assets. Missing manifest permissions or Info.plist usage strings throw `E_GALLERY_MISSING_PERMISSION`. The example app grants permissions before integration tests:

```bash
# Android (after installing the example APK)
adb shell pm grant dev.shreeman.nitro_media_picker_example android.permission.READ_MEDIA_IMAGES
adb shell pm grant dev.shreeman.nitro_media_picker_example android.permission.READ_MEDIA_VIDEO
adb shell pm grant dev.shreeman.nitro_media_picker_example android.permission.READ_MEDIA_VISUAL_USER_SELECTED

# iOS simulator (after installing the example app)
xcrun simctl privacy <udid> grant photos dev.shreeman.nitroMediaPickerExample
xcrun simctl privacy <udid> grant photos-add dev.shreeman.nitroMediaPickerExample
```

### Permission errors

The plugin reports permission failures as `MediaPickerException` with code `E_PERMISSION_DENIED`. Check `MediaPickerCapabilities` before an operation when your UI should hide an action.

## API reference

`package:nitro_media_picker/nitro_media_picker.dart` exports the public API. Nothing in the public surface exposes Nitro-generated classes or `dart:ffi` types.

### MediaPicker and top-level functions

`MediaPicker` is the facade over a `MediaPickerPlatform`. `MediaPicker.instance` uses the platform backend. Every top-level function delegates to `MediaPicker.instance`.

```dart
final picker = MediaPicker();
final custom = MediaPicker(platform: MyPlatform());
```

| Top-level function | Method | Behavior |
| --- | --- | --- |
| `pickMedia([options])` | `pick` | Opens the system picker. Resolves with `PickResult.canceled()` when the user dismisses it. |
| `pickMediaWithCancel(options, token)` | `pickWithCancel` | Like `pickMedia`, but a `PickCancelToken` can cancel the Dart wait. |
| `pickMediaStream({options, cancelToken})` | `pickStream` | Opens the picker and emits typed `PickEvent`s: started, progress, live/final asset events, finished, canceled, or failed. |
| `startPickMedia([options])` | `startPick` | Starts a pick immediately and returns a `PickOperation` with broadcast events, result, and cancellation. |
| `captureMedia([options])` | `capture` | Opens the camera UI for one photo or video. |
| `captureMediaWithCancel(options, token)` | `captureWithCancel` | Like `captureMedia`, but a `PickCancelToken` can cancel the Dart wait. |
| `startCaptureMedia([options])` | `startCapture` | Starts a capture immediately as a `PickOperation`. |
| `getPendingResult({timeout})` | `getPendingResult` | Recovers an Android pick or capture after process death. Returns `null` on other platforms. |
| `clearCache()` | `clearCache` | Deletes every cached file or blob URL and returns the count removed. |
| `cacheInfo()` | `cacheInfo` | Returns `MediaCacheInfo` (`fileCount`, `totalBytes`, `oldest`, `newest`). |
| `listCachedAssets()` | `listCachedAssets` | Lists `CachedAssetInfo` entries (`path`, `uri`, `fileName`, `sizeBytes`, `created`, `modified`). |
| `pruneCache({maxAge, maxBytes})` | `pruneCache` | Applies age and size limits to the cache and returns `CachePruneResult`. |
| `deleteAsset(asset)` | `deleteAsset` | Deletes one cached asset or revokes its blob URL. |
| `releaseAsset(asset)` | `releaseAsset` | Runs an asset's release hook (and optional platform `AssetReleaser`). |
| `saveAsset(asset, {path})` | `saveAsset` | Copies the asset on native platforms or starts a download on Web. |
| `saveAssetStream(asset, {path, chunkSize, cancelToken})` | `saveAssetStream` | Streams a native file copy with byte progress and cancellation; returns a `SaveOperation`. |
| `saveToGallery(asset)` | `saveToGallery` | Copies the asset into the system gallery or photo library on Android. |
| `cancelActivePicker()` | `cancelActivePicker` | Dismisses the picker or camera that this package opened in the current process. |
| `processFile(path, [options])` | `processFile` | Runs a copy of an image or video file through the processing pipeline. Native only. |
| `startProcessFile(path, [options])` | `startProcessFile` | Starts file processing as a `ProcessingOperation`. |
| `processUri(uri, [options])` | `processUri` | Runs a URI through the processing pipeline. Native accepts `file://` URIs and paths. Web fetches the URL. |
| `startProcessUri(uri, [options])` | `startProcessUri` | Starts URI processing as a `ProcessingOperation`. |
| `processBytes(data, fileExtension, [options])` | `processBytes` | Runs encoded image bytes through the processing pipeline. |
| `startProcessBytes(data, fileExtension, [options])` | `startProcessBytes` | Starts bytes processing as a `ProcessingOperation`. |
| `importMedia(source, [options])` | `importMedia` | Runs a `MediaSource` through the processing pipeline across platforms. |
| `startImportMedia(source, [options])` | `startImportMedia` | Starts a source import as a `ProcessingOperation`. |
| `importMediaList(sources, [options])` | `importMediaList` | Imports several sources in order. |
| `readClipboardMedia({fileName, kind})` | `readClipboardMedia` | Reads a clipboard media source where supported (Web); returns `null` when none. |
| `importClipboard([options, fileName, kind])` | `importClipboard` | Reads and imports the first clipboard media item. |
| `openAssetHandle(handle)` | `openAssetHandle` | Re-opens a `PickedAssetHandle` from a serialized map. |
| `generateThumbnail(asset, {maxDimension, at, quality})` | `generateThumbnail` | Returns JPEG thumbnail bytes for an image or video asset. |
| `progress` | `progress` | Returns the `Stream<PickProgress>` for the current or last operation. |
| `mediaPickerCapabilities` | `capabilities` | Returns the cached or queried `MediaPickerCapabilities`. |
| `refreshMediaPickerCapabilities()` | `refreshCapabilities` | Clears the capability cache and queries the backend again. |

`MediaPicker(platform: ...)` and `debugSetMediaPickerPlatform(platform)` accept a custom `MediaPickerPlatform`. Pass `null` to `debugSetMediaPickerPlatform` to restore the real backend.

Platform backends can additionally implement optional capability interfaces from `src/platform.dart`: `MediaSourceProcessor` (custom sources), `PickedAssetStreamer` (live assets during pick/capture), `AssetHandleResolver` (serialized asset handles), `CacheInspector` (`cacheInfo`/`listCachedAssets`), `StreamingAssetSaver` (`saveAssetStream`), `MediaClipboardReader`, and `AssetReleaser`. Existing `MediaPickerPlatform` implementations remain source-compatible because the facade checks for these interfaces at runtime.

### Options

All option classes are immutable and implement `copyWith`, `==`, `hashCode`, and `toString`. A `null` limit means no limit.

#### MediaProcessingOptions

Shared by picking, camera capture, and post-processing.

| Field | Type | Default | Description |
| --- | --- | --- | --- |
| `maxWidth` | `int?` | `null` | Scales images down to fit this width in pixels. Images are never upscaled. |
| `maxHeight` | `int?` | `null` | Scales images down to fit this height in pixels. Images are never upscaled. |
| `maxDimension` | `int?` | `null` | Shorthand that caps the longest side. Effective width/height are the tighter of this and `maxWidth`/`maxHeight`. |
| `fit` | `ImageFit` | `ImageFit.contain` | `contain` fits the image inside the box; `cover` scales to fill the `maxWidth` × `maxHeight` box and center-crops overflow. |
| `aspectRatio` | `double?` | `null` | Center-crops the image to this width divided by height ratio (for example `1` for square). Must be positive and finite. |
| `crop` | `CropRect?` | `null` | Normalized crop rectangle (`left`, `top`, `right`, `bottom` in 0..1) in displayed orientation, applied before resizing. |
| `quality` | `double` | `0.85` | Encoder quality from 0 to 1. Used when an image is re-encoded. |
| `format` | `OutputFormat` | `OutputFormat.original` | Output format for images. |
| `includeExif` | `bool` | `false` | Reads typed metadata into `PickedAsset.exif` and writes metadata into re-encoded images where supported. Passthrough copies keep the original bytes and metadata. |
| `stripMetadata` | `bool` | `false` | Removes embedded metadata from the output. Forces re-encoding instead of passthrough. |
| `preserveAnimation` | `bool` | `true` | Keeps animated GIF, APNG, and WebP frames on passthrough. Transforms that would flatten an animated source throw `E_UNSUPPORTED_OPERATION` while true; set `false` to flatten to the first frame. |
| `maxVideoDuration` | `Duration?` | `null` | Trims videos to this duration. Requires `supportsVideoTrimming`. |

`MediaProcessingOptions.none` has no resize, no re-encode, no metadata read, and no video trim. `isPassthrough` is true when `format` is `OutputFormat.original`, neither effective size limit is set, `fit` is `contain`, and `aspectRatio`, `crop`, and `stripMetadata` are unset.

`ImageFit` values are `contain` and `cover`. `CropRect` has `left`, `top`, `right`, `bottom`, `width`, `height`, `toJson()`, and `CropRect.fromJson()`; coordinates must satisfy `0 <= left < right <= 1` and `0 <= top < bottom <= 1`.

`OutputFormat` values are `original`, `jpeg`, `png`, `heic`, and `webp`.

#### PickMediaOptions

| Field | Type | Default | Description |
| --- | --- | --- | --- |
| `mediaKinds` | `List<MediaKind>` | `[MediaKind.image]` | Media kinds offered by the picker. Must contain at least one kind. Duplicate kinds are removed while order is kept. |
| `selectionLimit` | `int?` | `1` | Maximum number of items. `null` uses the platform maximum. `1` disables multi-select. Values below 1 are invalid. |
| `orderedSelection` | `bool` | `false` | Preserves selection order where `supportsOrderedSelection` is true. |
| `processing` | `MediaProcessingOptions` | `MediaProcessingOptions.none` | Settings applied to each picked asset. |

Presets:

```dart
PickMediaOptions.photo({selectionLimit, orderedSelection, processing});
PickMediaOptions.video({selectionLimit, orderedSelection, processing});
PickMediaOptions.mixed({selectionLimit, orderedSelection, processing});
```

#### CaptureMediaOptions

| Field | Type | Default | Description |
| --- | --- | --- | --- |
| `kind` | `MediaKind` | `MediaKind.image` | Captures a photo or records a video. |
| `camera` | `CameraDevice` | `CameraDevice.back` | Preferred starting camera. Camera apps may ignore it. |
| `maxDuration` | `Duration?` | `null` | Camera hint for the longest video. For video capture, this also becomes `processing.maxVideoDuration` when that field is unset. Values of zero or less are invalid. |
| `processing` | `MediaProcessingOptions` | `MediaProcessingOptions.none` | Settings applied to the captured asset. |

Presets:

```dart
CaptureMediaOptions.photo({camera, processing});
CaptureMediaOptions.video({camera, maxDuration, processing});
```

#### PickCancelToken

`PickCancelToken` cancels the Dart wait for `pickWithCancel` or `captureWithCancel`.

- `cancel()` completes the wait with `MediaPickerException(MediaPickerErrorCode.canceled)`. Calling it again does nothing.
- `isCanceled` reports whether `cancel()` was called.
- `whenCanceled` is a future that completes when `cancel()` runs.

A pre-canceled token fails before the picker opens. When a wait is canceled while the picker is open, the Dart layer calls `cancelActivePicker()`. On Android, iOS, and macOS this asks the system UI to close. On Windows, Linux, and Web the system dialog cannot be closed, so it stays open and a new pick before it closes fails with `E_BUSY`.

### Results

`PickResult` has `canceled`, `assets`, `hasResult`, and `single`. `assets` is empty when `canceled` is true. `single` returns the only asset when `assets.length == 1`.

`PickedAsset` fields:

| Field | Description |
| --- | --- |
| `path` | Absolute path in the app cache folder, or `null` on Web. |
| `uri` | `file://` URL for `path`, or a `blob:` URL on Web. |
| `kind` | `MediaKind.image` or `MediaKind.video`. |
| `mimeType` | MIME type of the written file. |
| `width`, `height` | Displayed dimensions in pixels after EXIF orientation is applied. |
| `fileSize` | Size of the written file in bytes. |
| `fileName` | Written file name. |
| `durationMs` | Duration in milliseconds for videos. Zero for images. |
| `assetId` | Photo library identifier when the platform provides one. Otherwise `null`. |
| `exif` | `ExifMetadata?` when `includeExif` is true. Otherwise `null`. |

`PickedAsset` also has these getters and methods:

- `duration`: `durationMs` as a `Duration`.
- `extension`: lower-case extension from `fileName` without the dot, or an empty string.
- `isInMemory`: true when `path` is `null`.
- `readBytes()`: reads the cache file on native platforms or reads the stored blob bytes on Web. Returns `Future<Uint8List>`. This loads the whole asset into memory.
- `openRead({int? start, int? end, int chunkSize = PickedAsset.defaultChunkSize})`: streams the asset in `Uint8List` chunks of at most `chunkSize` bytes. `start` is inclusive, `end` is exclusive, and both default to the full file. Native platforms read the cache file incrementally; Web slices the browser `Blob` incrementally without loading the whole file into Dart memory. Invalid ranges or a non-positive `chunkSize` throw `MediaPickerException` with `E_INVALID_OPTIONS`.
- `readRange(int start, [int? end])`: reads only the requested byte range into a `Uint8List`, using the same streaming primitives. Returns an empty list for an empty range.
- `pipeTo(StreamSink<List<int>> sink)`: streams the asset chunks into an existing sink without loading the whole file into memory. The sink is not closed.
- `release()` / `dispose()`: explicitly deletes the cached file on native platforms or revokes the blob URL on Web. Safe to call more than once.
- `toHandle()`: returns a serializable `PickedAssetHandle` for isolates or background workers. `PickedAssetHandle.fromJson()` / `toJson()` round-trip it; pass it to `MediaPicker.openAssetHandle` to rebuild an asset. Native handles point at the cached file path, Web handles at the tracked `blob:` URL while it is cached.
- On Web only, `import 'package:nitro_media_picker/web.dart'` adds `asset.blob` (`web.Blob?`) and `asset.file` (`web.File?`, present when the original picked file is returned untouched) for custom chunking or DOM integration.

#### ExifMetadata

`ExifMetadata` normalizes metadata keys from Apple grouped maps, Android string attributes, Windows flat tags, and the Web JPEG reader.

| Field | Description |
| --- | --- |
| `make`, `model` | Camera manufacturer and model. |
| `dateTime`, `dateTimeOriginal` | Capture timestamps as stored by the platform. |
| `width`, `height` | Pixel dimensions recorded in metadata. |
| `orientation` | EXIF orientation tag from 1 to 8. |
| `iso` | ISO sensitivity. |
| `fNumber` | Lens aperture. |
| `exposureTime` | Exposure time in seconds. |
| `focalLength` | Focal length in millimeters. |
| `gpsLatitude`, `gpsLongitude` | Decimal degrees. South and west are negative. |
| `gpsAltitude` | Altitude in meters. |
| `raw` | Original platform metadata map. |

`ExifMetadata.fromMap(map)` normalizes a platform map. `toMap()` returns a map with the normalized keys and without `raw`.

### Capabilities and errors

`MediaPickerCapabilities` fields:

| Field | Meaning |
| --- | --- |
| `platform` | `android`, `ios`, `macos`, `windows`, `linux`, or `web`. |
| `canPick` | A system picker can return library assets. |
| `canCapture` | A camera UI can open. |
| `supportsVideo` | Videos can be picked or captured. |
| `supportsMultiSelect` | One pick can return multiple items. |
| `supportsOrderedSelection` | Selection order is preserved when requested. |
| `supportsHeicOutput` | `OutputFormat.heic` can be written. |
| `supportsWebpOutput` | `OutputFormat.webp` can be written. |
| `supportsVideoThumbnails` | `generateThumbnail` can extract a video frame. |
| `supportsVideoTrimming` | `maxVideoDuration` can trim videos. |
| `supportsPendingResult` | `getPendingResult` can return a result. |
| `supportsExif` | `includeExif` returns metadata beyond basic dimensions. |
| `supportsExifWrite` | `includeExif` writes metadata into re-encoded files. |
| `supportsSaveToGallery` | `saveToGallery` can copy an asset to the system gallery or photo library. |
| `supportsGallery` | The opt-in `gallery.dart` layer can read the photo library. |
| `supportsAlbums` | `galleryAlbums` returns albums with counts and covers. |
| `supportsGallerySave` | `gallerySave` can write into the photo library. |
| `supportsGalleryDelete` | `galleryDelete` can remove gallery assets. |
| `supportsLimitedAccess` | The platform can report limited photo-library access. |

`MediaPickerCapabilities.none` sets every flag to `false`. Every operation catches unsupported states before it opens system UI. `pickMedia` and `captureMedia` throw `E_UNSUPPORTED_FORMAT` when `format` is `heic` or `webp` and the matching capability is false. They throw `E_UNSUPPORTED_OPERATION` when the required capability is false.

Every failure throws `MediaPickerException` with these fields:

- `code`: one of the values in `MediaPickerErrorCode`.
- `message`: a human-readable description.
- `cause`: the original platform exception when one was mapped. Otherwise `null`.
- `operation`: the failed operation label from `MediaPickerErrorOperation` (`pick`, `capture`, `process`, `importMedia`, `saveAsset`, `saveToGallery`, `thumbnail`, `cache`, `cancel`, `release`, `openHandle`, `clipboard`, `capabilities`), or `null` when unknown.
- `isRetryable`: true for transient failures (`E_BUSY`, `E_PROCESSING_FAILED`, `E_PRESENTATION_FAILED`, `E_UNKNOWN`) unless explicitly overridden.
- `details`: optional structured context such as the offending path, URI, or format.

`isUnsupported` is true for `E_UNSUPPORTED_OPERATION`, `E_UNSUPPORTED_FORMAT`, `E_CAMERA_UNAVAILABLE`, and `E_NOT_IMPLEMENTED`. `isCanceled` and `isPermissionDenied` are convenience checks; `withOperation(operation)` returns a tagged copy.

| Code | Cause |
| --- | --- |
| `E_BUSY` | Another picker or camera from this package is already open. |
| `E_CANCELED` | A `PickCancelToken` canceled the Dart wait. |
| `E_INVALID_OPTIONS` | An option is out of range. Validation runs before system UI opens. |
| `E_UNSUPPORTED_OPERATION` | The platform cannot perform the operation. |
| `E_UNSUPPORTED_FORMAT` | The platform cannot encode the requested format. |
| `E_CAMERA_UNAVAILABLE` | No camera or camera app is available on a platform that supports capture. |
| `E_PERMISSION_DENIED` | Camera or storage permission was refused. |
| `E_NO_ACTIVITY`, `E_NO_VIEW_CONTROLLER` | No visible screen is available to present the picker or camera. |
| `E_PRESENTATION_FAILED` | The picker or camera could not be presented. |
| `E_UNSUPPORTED_MEDIA` | The selected item cannot be decoded or does not match the requested media kinds. |
| `E_PROCESSING_FAILED` | A file cannot be read, decoded, copied, or written. |
| `E_NOT_IMPLEMENTED` | A backend operation is not implemented. |
| `E_SETUP_REQUIRED` | The native plugin is not attached. |
| `E_UNKNOWN` | Any other platform error. |
| `E_GALLERY_UNAVAILABLE` | The gallery layer is not supported on this platform. |
| `E_GALLERY_PERMISSION_REQUIRED` | `galleryPermission(request: true)` has not been granted yet. |
| `E_GALLERY_PERMISSION_DENIED` | Photo-library permission was denied. |
| `E_GALLERY_PERMISSION_RESTRICTED` | Photo-library access is restricted by the device. |
| `E_GALLERY_MISSING_PERMISSION` | The host manifest or Info.plist is missing a required gallery permission/usage string. |
| `E_GALLERY_ASSET_NOT_FOUND` | The gallery asset id no longer exists or cannot be read. |
| `E_GALLERY_ALBUM_NOT_FOUND` | The gallery album id no longer exists. |
| `E_GALLERY_OPERATION_FAILED` | A gallery thumbnail, fetch, save, or delete operation failed. |

User dismissal is not an error. `pickMedia` and `captureMedia` resolve with `PickResult.canceled()`.

### Processing and thumbnails

#### processBytes

```dart
Future<PickedAsset> processBytes(
  Uint8List data,
  String fileExtension, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]);
```

Runs encoded image bytes through the same pipeline as a picked image. The output is written to the cache folder, or to a blob URL on Web. `fileExtension` is a format hint such as `jpg` or `png`. The method checks the requested output format against capabilities before it decodes data.

#### processFile

```dart
Future<PickedAsset> processFile(
  String path, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]);
```

Runs a copy of the file through the pipeline. The source file is not modified. Available on Android, iOS, macOS, Windows, and Linux. Web throws `E_UNSUPPORTED_OPERATION`.

#### processUri

```dart
Future<PickedAsset> processUri(
  String uri, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]);
```

Native platforms accept `file://` URIs and bare paths. Other URI schemes throw `E_UNSUPPORTED_OPERATION`. Web fetches the URL with `fetch`, so blob URLs and HTTP or HTTPS URLs with CORS headers work. A failed fetch throws `E_PROCESSING_FAILED`.

#### importMedia and MediaSource

```dart
Future<PickedAsset> importMedia(
  MediaSource source, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]);
```

`MediaSource` covers every platform with one sealed hierarchy:

- `PathMediaSource(String path)`: local filesystem path on native platforms; Web throws `E_UNSUPPORTED_OPERATION`.
- `UriMediaSource(String uri)`: `file://` URIs and bare paths on native platforms; blob, HTTP, and HTTPS URLs on Web.
- `BytesMediaSource(Uint8List bytes, String fileExtension)`: in-memory encoded image bytes on every platform.
- `ClipboardMediaSource(Uint8List bytes, String fileExtension, {String? fileName})`: clipboard bytes imported through the same pipeline as `BytesMediaSource`. On Web, `readClipboardMedia()`/`readWebClipboardMedia()` pull a clipboard image item directly through the browser Clipboard API.
- `WebFileMediaSource(web.File file)` and `WebBlobMediaSource(web.Blob blob, {String? fileName, MediaKind? kind})`: Web-only browser objects from `package:nitro_media_picker/web.dart`. They pass the original `File` or `Blob` into the pipeline without reading all bytes into Dart first.

Unknown `MediaSource` subclasses throw `E_UNSUPPORTED_OPERATION` unless the active platform opts into `MediaSourceProcessor`.

Clipboard and drop helpers in `package:nitro_media_picker/web.dart`:

- `readWebClipboardMedia({fileName, kind})`: returns a `WebBlobMediaSource` for a clipboard image/video item, or `null` when none. Requires a secure context and a user gesture.
- `droppedWebMediaSources(web.DataTransfer transfer)`: converts dropped browser files into `WebFileMediaSource` values.
- `importDroppedWebMedia(transfer, [options])`: imports every dropped file in order with `importMediaList`.

#### pickStream

```dart
Stream<PickEvent> pickStream({
  PickMediaOptions options = const PickMediaOptions(),
  PickCancelToken? cancelToken,
});
```

Emits `PickStarted`, zero or more `PickProgressEvent`s from platform progress, one `PickAssetEvent` per asset in result order, then `PickFinished`. Cancellation via `cancelToken` or canceling the stream subscription emits `PickCanceled`. Errors emit `PickFailed` and close the stream.

Native pick/capture also emits live `PickAssetEvent`s while processing runs (`live: true`, `total: 0`, arrival-order `index`). Final result events skip assets already emitted live; `PickFinished` always carries the complete ordered `PickResult`.

#### Operations

Per-operation handles start work eagerly and expose streams plus cancellation:

- `startPick([options])` / `startCapture([options])` return `PickOperation` (`options`, `isCapture`, `cancelToken`, broadcast `events`, `result`, `cancel()`, `isCanceled`).
- `startProcessFile`, `startProcessUri`, `startProcessBytes`, `startImportMedia` return `ProcessingOperation` (`source`, `options`, `cancelToken`, broadcast `progress` of `TransferProgress`, `result`, `cancel()`, `isCanceled`).
- `saveAssetStream(asset, {path, chunkSize, cancelToken})` returns `SaveOperation` (`asset`, broadcast `progress`, `result`, `cancelToken`, `cancel()`). Native copies stream through `openRead` into a temp file and rename into place; cancellation leaves no partial destination.

`TransferProgress` has `completed`, `total`, and `fraction`.

#### generateThumbnail

```dart
Future<Uint8List> generateThumbnail(
  PickedAsset asset, {
  int maxDimension = 256,
  Duration at = Duration.zero,
  double quality = 0.8,
});
```

Returns JPEG bytes whose longest side is at most `maxDimension` pixels. `maxDimension` must be at least 1, `quality` must be between 0 and 1, and `at` must not be negative.

For images, the method decodes and downscales through `processBytes`, reads the JPEG bytes, and deletes the temporary cache asset. For videos, the method extracts a frame at `at` where `supportsVideoThumbnails` is true. Otherwise it throws `E_UNSUPPORTED_OPERATION`.

### Cache and asset management

#### clearCache

Deletes every file this package wrote under the app cache folder and returns the number of removed files. On Web, revokes every object URL created by this package and returns the count. Assets already handed out become invalid.

#### pruneCache

```dart
Future<CachePruneResult> pruneCache({
  Duration? maxAge,
  int? maxBytes,
});
```

At least one limit is required. `maxAge` must be positive when set. `maxBytes` must be zero or greater when set.

1. Remove cached files older than `maxAge`.
2. Remove the oldest remaining files until the cache is at most `maxBytes` bytes.

`maxBytes: 0` removes every remaining cached file. On Web, the same rules apply to tracked object URLs. Returns `CachePruneResult(removedFiles, freedBytes)`.

#### cacheInfo and listCachedAssets

`cacheInfo()` returns `MediaCacheInfo` (`fileCount`, `totalBytes`, `oldest`, `newest`). `listCachedAssets()` returns `CachedAssetInfo` entries (`path`, `uri`, `fileName`, `sizeBytes`, `created`, `modified`), oldest first. Native platforms list the Nitro `cacheDirectory()` folder; Web lists tracked blob URLs.

#### release and releaseAsset

`PickedAsset.release()` / `dispose()` deletes its cached file or revokes its blob URL. `MediaPicker.releaseAsset(asset)` calls that hook and any platform `AssetReleaser`. Releasing more than once is safe.

#### archive handles

`PickedAsset.toHandle()` creates a `PickedAssetHandle` with `version`, `path`, `uri`, `kind`, dimensions, size, name, duration, and `assetId`. `toJson()`/`fromJson()` serialize it across isolates. `openAssetHandle(handle)` rebuilds readers on native platforms from the cached path or on Web from the tracked blob URL; missing assets throw `E_PROCESSING_FAILED` with operation `openHandle`.

#### deleteAsset

Deletes one cached file on native platforms or revokes one blob URL on Web. Deleting the same asset again does nothing.

#### saveAsset

```dart
Future<void> saveAsset(PickedAsset asset, {String? path});
```

Native platforms copy the cache file to `path` and create missing parent directories. `path` is required and a missing value throws `E_INVALID_OPTIONS`. On Web, `path` is ignored and the browser downloads the asset with `asset.fileName` as the suggested name. The cached asset stays valid.

#### saveAssetStream

```dart
SaveOperation saveAssetStream(
  PickedAsset asset, {
  String? path,
  int chunkSize = PickedAsset.defaultChunkSize,
  PickCancelToken? cancelToken,
});
```

Native streams chunks from `openRead` to a temporary file with `TransferProgress` updates and atomic rename; canceling removes the temporary file and completes with `E_CANCELED`. Web reports progress around the download anchor. Invalid `chunkSize` or `path` throws `E_INVALID_OPTIONS`.

#### saveToGallery

Copies the asset into `MediaStore` on Android. Images go to Pictures and videos go to Videos. On Android 10 and later, this uses the pending flag and needs no storage permission. On older versions, `WRITE_EXTERNAL_STORAGE` is required and a missing permission throws `E_PERMISSION_DENIED`. Returns `true` on success. Other platforms throw `E_UNSUPPORTED_OPERATION`.

### Gallery and custom picker

Import `package:nitro_media_picker/gallery.dart` for the opt-in photo-library API. It is separate from the system picker so apps that only call `pickMedia` never import gallery code or request photo permissions. The core library remains free of Flutter SDK dependencies; build widgets in the host app (see `example/lib/gallery_picker_screen.dart`).

```dart
import 'package:nitro_media_picker/gallery.dart';

final permission = await galleryPermission(request: true);
if (!permission.canRead) return; // denied, restricted, or notDetermined

final albums = await galleryAlbums();
final assets = await galleryAssets(
  albumId: albums.first.id, // null = all assets
  offset: 0,
  limit: 60,
  kinds: const [MediaKind.image, MediaKind.video],
);
for (final asset in assets) {
  final thumb = await galleryThumbnail(asset.id, maxDimension: 256);
  final image = Image.file(File(thumb.path!)); // small cached JPEG
}
final picked = await galleryFile(assets.first.id, const MediaProcessingOptions(maxDimension: 2048));
final savedId = await gallerySave(picked, albumName: 'My App');
final deleted = await galleryDelete([savedId]); // ids actually removed
```

| Top-level function | MediaPicker method | Behavior |
| --- | --- | --- |
| `galleryPermission({request})` | `galleryPermission` | Returns `GalleryPermission`: `notDetermined`, `denied`, `restricted`, `limited`, or `granted`. `request: true` shows the system prompt when needed. |
| `galleryAlbums()` | `galleryAlbums` | Lists `GalleryAlbum(id, name, assetCount, coverAssetId)`. The first entry is the synthetic all-assets album with `id == null`; use `coverAssetId` with `galleryThumbnail` for cover images. |
| `galleryAssets({albumId, offset, limit, kinds})` | `galleryAssets` | Reads one newest-first page of `GalleryAsset(id, kind, fileName, mimeType, width, height, durationMs, sizeBytes, createdAt)`. Defaults: `offset: 0`, `limit: 60`, both media kinds. A short page means the end was reached. |
| `galleryThumbnail(assetId, {maxDimension, quality})` | `galleryThumbnail` | Generates a small cached JPEG `PickedAsset`; its `path` can be passed to `Image.file`. Native thumbnails stay small and do not copy full originals into Dart. |
| `galleryFile(assetId, [options])` | `galleryFile` | Fetches the original into the cache and runs it through `MediaProcessingOptions` (including iCloud download on iOS). Returns a `PickedAsset`. |
| `gallerySave(assetOrBytes, {albumName, fileName, fileExtension})` | `gallerySave` | Saves a `PickedAsset` or `Uint8List` into the library, optionally in a named album (created when missing). Returns the new asset id. |
| `galleryDelete(assetIds)` | `galleryDelete` | Deletes assets and returns only the ids actually removed. Declined system confirmation (iOS) or undeletable media (Android) returns fewer or no ids instead of throwing. |

Gallery platforms:

- **Android** reads `MediaStore.Images` and `MediaStore.Video`, groups albums by bucket, loads thumbnails with `ContentResolver.loadThumbnail` / `BitmapFactory` / `MediaMetadataRetriever`, copies originals through the existing processing pipeline, inserts into `MediaStore` under `Pictures/<album>` or `Movies/<album>`, and deletes app-owned media entries. Android 14 partial access reports `GalleryPermission.limited`.
- **iOS** uses PhotoKit (`PHAsset`, `PHAssetCollection`, `PHAssetResourceManager`, `PHImageManager`). `galleryFile` downloads iCloud-hosted originals with `isNetworkAccessAllowed`. `gallerySave` requests add-only authorization and creates/finds the named album. `galleryDelete` uses the system confirmation and returns an empty list when declined.
- **macOS, Windows, Linux, and Web** report the gallery capability flags as `false` and throw `E_GALLERY_UNAVAILABLE` with operation `gallery`.

The example custom picker (`example/lib/gallery_picker_screen.dart`, opened by **Custom gallery picker** in the example app) shows the intended UI flow: permission gate, limited-access banner, album chips with cover thumbnails and counts, a paginated `SliverGrid` with selection badges and a max count, a camera tile, `Image.file` thumbnails with `cacheWidth`/`cacheHeight` sized to the device pixel ratio, and `galleryFile` import for only the selected items.

### Android pending results

```dart
Future<PickResult?> getPendingResult({
  Duration timeout = Duration.zero,
});
```

Android persists a pending pick request before it opens the system picker. If Android kills the app process while the picker is open, the result is saved when the system returns it. Call `getPendingResult` once when the app starts.

- Returns `null` when no result is pending.
- Returns `PickResult.canceled()` when the persisted pick was canceled.
- Returns `PickResult.picked(...)` and consumes the saved result.
- With `timeout > Duration.zero`, waits up to `timeout` for an in-flight result. If the picker is still open when the timeout expires, returns `null` and the request stays pending.
- Returns `null` on every other platform.

### Progress

`MediaPicker.progress` returns a `Stream<PickProgress>`. `PickProgress` has these fields:

| Field | Description |
| --- | --- |
| `stage` | A `PickStage` value. |
| `completed` | Items completed so far. |
| `total` | Total items in the operation, or 0 while the picker is open. |

`PickStage` values are `opening`, `processing`, `completed`, `canceled`, and `failed`. `PickProgress.fraction` returns `completed` divided by `total`, clamped to 0 to 1. It returns 0 when `total` is 0.

Picking and capture emit `opening` when the system UI opens. They emit `processing` with item counts, then `completed`, `canceled`, or `failed`. Where supported, `processFile`, `processBytes`, and `processUri` emit `processing` with 0 of 1, then `completed` with 1 of 1 or `failed`.

### Testing helpers

`package:nitro_media_picker/testing.dart` exports `FakeMediaPickerPlatform`. It implements `MediaPickerPlatform`, records calls, and returns configurable results.

```dart
final fake = FakeMediaPickerPlatform(
  capabilitiesValue: myCapabilities,
  pickResult: PickResult.picked([asset]),
);
final picker = MediaPicker(platform: fake);
```

`FakeMediaPickerPlatform.fakeAsset(...)` builds a `PickedAsset` backed by an in-memory byte reader.

`FakeGalleryMediaPickerPlatform` wraps a `FakeMediaPickerPlatform` and adds `GalleryPlatform` with configurable `galleryPermissionValue`, `galleryAlbumsValue`, `galleryAssetsValue`, `galleryThumbnailValue`, `galleryFileValue`, `gallerySavedId`, and `galleryDeleteResult` fields plus recorded gallery call arguments. It is separate because `FakeMediaPickerPlatform.galleryAssets` is the recorded save-to-gallery list.

Constructor fields can be changed between calls: `capabilitiesValue`, `pickResult`, `captureResult`, `pendingResult`, `hasPendingPickValue`, `thumbnailResult`, `clearCacheResult`, `pruneResult`, `saveToGalleryResult`, `cancelResult`, `processedAsset`, `uriError`, `resolvedAsset`, `cacheInfoValue`, `cachedAssetsValue`, and `clipboardMedia`.

Recorded state includes `capabilitiesCalls`, `lastPickOptions`, `lastCaptureOptions`, `lastPendingTimeout`, `lastProcessingOptions`, `lastProcessFile`, `lastProcessUri`, `lastProcessedBytes`, `lastProcessedExtension`, `lastSavedPath`, `deletedAssets`, `savedAssets`, `thumbnailAssets`, `lastThumbnailMaxDimension`, `lastThumbnailTimeMs`, `lastPruneMaxAge`, `lastPruneMaxBytes`, `galleryAssets`, and `cancelActivePickerCalls`.

Call `emitProgress(event)` to push a `PickProgress` into `progress` and `emitPickedAsset(asset)` to push a live asset into `pickedAssets`. The fake implements the optional capability interfaces, so `cacheInfo`, `listCachedAssets`, `openAssetHandle`, `saveAssetStream`, `readClipboardMedia`, and live pick events work in unit tests.

## Performance and architecture

`nitro_media_picker` keeps file copies on the filesystem fast path. Resizing, encoding, trimming, and metadata extraction run in native code on Android, iOS, macOS, Windows, and Linux. Web uses browser APIs and canvas encoding.

### Architecture

The package core has no Flutter SDK dependency. Flutter apps include the plugin through `flutter.plugin.platforms`, and DartNative apps include it through the generated native plugin registrant and the self-registering Apple implementations.

Dart code splits the package into a facade, a platform contract, and two backend implementations:

- `lib/src/media_picker.dart` contains `MediaPicker`, option validation, capability checks, and top-level functions.
- `lib/src/models.dart` contains option types, results, capabilities, errors, and progress events.
- `lib/src/platform.dart` defines `MediaPickerPlatform`.
- `lib/src/backend_native.dart` maps Dart calls to `NitroMediaPicker` and the platform implementations in Kotlin, Swift, and C++.
- `lib/src/backend_web.dart` implements the Web backend with `package:web` and browser APIs. It never loads the native library.
- `lib/src/gallery.dart` and `lib/gallery.dart` add the opt-in gallery facade and top-level functions. Android implements it in `GalleryProvider.kt` (MediaStore); iOS implements it in `GalleryPhotoKit.swift` (PhotoKit).

The native spec is `lib/src/nitro_media_picker.native.dart`. Nitro generates the Dart, Kotlin, Swift, and C++ bridge code. Native methods marked `@nitroNativeAsync` run off the UI thread and post their result to a Dart port. The facade caches `MediaPickerCapabilities` so each call does not repeat capability queries. Native pickers emit each finished asset on the `onPickedAsset` Nitro stream so `pickStream`/`PickOperation` can forward live `PickAssetEvent`s before the full result returns.

### Fast path

When `format` is `OutputFormat.original` and `maxWidth` and `maxHeight` are `null`, images are copied without decoding:

- Android copies through `FileChannel.transferTo`.
- Apple platforms use `FileManager.copyItem`.
- Windows and Linux use `std::filesystem::copy_file`.
- Web decodes the blob URL to read the image dimensions and returns the source blob unchanged.

The copier preserves the original bytes. The pipeline reads the source dimensions and orientation for the result.

### Image resizing and encoding

Each platform decodes at or near the target size and applies EXIF orientation before encoding:

- **Apple** uses `CGImageSourceCreateThumbnailAtIndex` with `kCGImageSourceCreateThumbnailWithTransform` and `kCGImageSourceThumbnailMaxPixelSize`. The encoded image uses ImageIO for JPEG, PNG, or HEIC.
- **Android** reads image bounds first, computes an `inSampleSize` for the target size, decodes with `BitmapFactory`, applies a rotation matrix, and scales once. Output uses `Bitmap.CompressFormat` for JPEG, PNG, or WebP. WebP uses `WEBP_LOSSY` on Android 11 and later.
- **Windows** decodes through WIC, applies a WIC flip rotator when EXIF orientation requires it, scales with WIC, and encodes to JPEG or PNG.
- **Linux** loads a GdkPixbuf, rotates or flips it, scales it, and writes the result with GdkPixbuf.
- **Web** draws the decoded `HTMLImageElement` onto an `OffscreenCanvas` at the target size and calls `convertToBlob`.

Images are never upscaled. The target size is clamped to the source dimensions.

### Android memory budget

Android caps decoded bitmaps at 96 MB of ARGB_8888 pixels, about 25 million pixels. The decoder doubles `inSampleSize` when the source would exceed that budget, even when the caller did not request a resize. The output dimensions are then clamped to the decoded size instead of being scaled back up. This avoids an out-of-memory crash for very large images.

The budget applies to the decoded bitmap. The source file is still read into a byte array before decoding.

### Video processing

Videos are copied to the cache folder and inspected for dimensions, display transform, and duration. Without `maxVideoDuration`, the copied file is returned untouched.

Trimming is available on Android and Apple platforms:

- **Android** remuxes samples with `MediaExtractor` and `MediaMuxer`. It cuts at the last video sync sample at or before the limit when that sample is after the start, and otherwise copies samples up to the limit. It passes the source rotation to `MediaMuxer`. No video decode or re-encode occurs.
- **Apple** uses `AVAssetExportSession` with `AVAssetExportPresetPassthrough` first. If the container cannot pass through, it retries with `AVAssetExportPresetHighestQuality` and writes MP4.

Windows, Linux, and Web do not trim videos. Calling them with `maxVideoDuration` throws `E_UNSUPPORTED_OPERATION`.

### Video thumbnails

- **Android** uses `MediaMetadataRetriever.getFrameAtTime` with `OPTION_CLOSEST_SYNC` at the requested timestamp. It scales the frame and encodes JPEG at quality 80.
- **Apple** uses `AVAssetImageGenerator` with `appliesPreferredTrackTransform` and `maximumSize` set to `maxDimension`. It encodes the frame as JPEG at quality 0.8.
- **Web** seeks an `HTMLVideoElement` to the requested time, draws it into an `OffscreenCanvas` at the target size, and encodes JPEG at quality 0.8.
- **Windows and Linux** do not support video thumbnails.

Image thumbnails use the regular processing pipeline with `maxWidth` and `maxHeight` set to `maxDimension`, format JPEG, and `quality` set to the requested value. The facade reads the bytes and deletes the temporary cache file.

### Concurrency

Native pickers process at most three items concurrently and preserve input order. Android uses a `Semaphore` in `processUris`. Apple uses a task group bounded in `mpProcessConcurrently`. Windows and Linux use worker threads. Web processes selected files one at a time in the browser isolate.

`processBytes`, `processFile`, and `processUri` report progress events through `MediaPicker.progress`, which is backed by a Nitro stream on native platforms and a broadcast stream on Web.

### Android process death

`PickerCoordinator` persists the pick request in `SharedPreferences` before it starts the system picker. If a fresh process receives the result, the coordinator saves the returned media list as a pending result. `getPendingResult()` reads the saved result first, then checks for an in-flight request. With a timeout, it waits for a result delivery. An expired timeout returns `null` and leaves the request pending.

The script in `tool/android_process_death_test.sh` verifies the read path by seeding `SharedPreferences` and launching a fresh app process.

### Capability model

The native SDK reports capabilities with a flat record, and `backend_web.dart` returns a constant capability object. The Dart facade checks capabilities before opening system UI. This turns unsupported output formats and unsupported video trimming into `E_UNSUPPORTED_FORMAT` or `E_UNSUPPORTED_OPERATION` errors before any native call has side effects.

## Testing

These commands run the unit tests, browser tests, and native integration tests. Run commands from the package root unless a step changes directory.

### Prerequisites

- Flutter stable on the `PATH`.
- Chrome for the browser tests.
- An iOS simulator for the iOS integration suite.
- An Android emulator or device with USB debugging for the Android suite.
- macOS for the macOS suite.

### Static analysis and unit tests

```bash
flutter analyze
flutter test test/models_test.dart test/gallery_test.dart
dart test test/models_test.dart test/gallery_test.dart
cd example && flutter analyze && cd ..
```

The core tests use `package:test`, so `dart test` runs them without Flutter. `test/models_test.dart` contains 59 tests. They cover option validation (including `maxDimension`, `fit`, `aspectRatio`, `CropRect`, `stripMetadata`, and `preserveAnimation`), presets, value semantics, `ExifMetadata` normalization, structured errors, capability gating, pending-result states, chunked `openRead`, `readRange`, `pipeTo`, `importMedia` sources, clipboard sources, `pickStream` events and cancellation, live asset deduplication, per-operation handles, streaming saves, asset handles, release callbacks, cache inspection, thumbnails, asset management, the progress stream, cancellation, and the `MediaPicker` facade against `FakeMediaPickerPlatform`. `test/gallery_test.dart` adds 13 tests for gallery models, capability flags, facade gating, validation, permission delegation, album/asset pagination, thumbnail/file/save/delete behavior, and top-level routing with `FakeGalleryMediaPickerPlatform`.

### Browser tests

Run both compilers because `dart2wasm` catches `js_interop` boundary errors that `dart2js` misses:

```bash
dart test -p chrome test/web_backend_test.dart
dart test -p chrome -c dart2wasm test/web_backend_test.dart
```

The browser suite contains 28 tests that run the real Web backend in headless Chrome. They cover canvas resizing, passthrough copies, WebP encoding, JPEG EXIF parsing, `maxDimension`/contain/cover/aspect/crop geometry, metadata stripping, animated GIF preservation, `openRead` Blob-slice streaming, `readRange`, typed `web.File` and `web.Blob` access, `processWebFile`, `processWebBlob`, `WebFileMediaSource`, `WebBlobMediaSource`, `processUri`, blob URL cache tracking, `cacheInfo`, `listCachedAssets`, release, serialized handles, streaming saves, drop adapters, gallery-unavailable gating, `pruneCache`, `deleteAsset`, `processFile` errors, image thumbnails, and video thumbnails from a recorded WebM clip.

### Native integration tests

The same suite runs on macOS, iOS, and Android:

```bash
cd example
flutter test integration_test/media_picker_test.dart -d macos
flutter test integration_test/media_picker_test.dart -d <ios-simulator-udid>
flutter test integration_test/media_picker_test.dart -d emulator-5554
```

List simulators and Android devices with `flutter devices`. Before running the gallery tests on a device, grant photo-library permission as shown in [Gallery layer permissions](#gallery-layer-permissions). The suite has 28 tests and covers resizing, passthrough copies, rich processing options (`maxDimension`, contain/cover, aspect ratio, crop, metadata stripping, animation preservation), HEIC and WebP gating, EXIF read and write, `processFile`, `processUri`, `processBytes`, `importMedia` for bytes, path, and URI sources, chunked `openRead` and `readRange`, `ProcessingOperation` progress, `generateThumbnail`, cache inspection, serialized asset handles, release, streaming saves with progress and cancellation, structured error operations, gallery capabilities, media-library permission, save/albums/assets/thumbnail/file/delete, video trimming, video frame extraction, `deleteAsset`, `saveAsset`, `clearCache`, `pruneCache`, `saveToGallery`, the native progress stream, validation, and error paths over the Nitro FFI bridge.

The Android run also processes `example/assets/large_6000x5000.jpg`, a 30 MP image. It checks that the 96 MB decoded-bitmap budget produces a 3000 by 2500 result. Other platforms skip that test.

### Android process-death recovery

The recovery test launches a fresh app process with a seeded pending result:

```bash
tool/android_process_death_test.sh emulator-5554
```

The script builds and installs the example debug APK. It writes a saved `pending_result` entry into the plugin's `SharedPreferences` file with `run-as`, starts `MainActivity`, and waits for this logcat line:

```text
nitro_media_picker recovered: count=1 files=recovered.jpg
```

The app calls `getPendingResult()` during startup and logs the recovered asset count. A missing marker fails the script.

### Example fixtures

- `example/assets/test_clip.mp4` is a 160 by 120 H.264 MP4 clip with a duration of 2.2 seconds. Tests use it for video inspection, trimming, and thumbnails.
- `example/assets/large_6000x5000.jpg` is a 30 MP JPEG for the Android bitmap budget test.
- `example/test_driver/integration_test.dart` is the driver file for `flutter drive` Web integration runs.

The example app in `example/` runs on all supported platforms and has its own [README](example/README.md).

## Links

- [pub.dev package page](https://pub.dev/packages/nitro_media_picker)
- [GitHub repository](https://github.com/Shreemanarjun/nitro_media_picker)
- [Issue tracker](https://github.com/Shreemanarjun/nitro_media_picker/issues)
- [Nitrogen SDK](https://github.com/Shreemanarjun/nitro_ecosystem)
- [Support development](https://buymeacoffee.com/shreemanarjun)

## License

MIT. See [LICENSE](LICENSE).
