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
- Immutable options (`ImageProcessingOptions`, `PickMediaOptions`,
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
