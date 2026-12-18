## 0.1.0

First release.

- Pick photos and videos from the system library on Android, iOS, macOS,
  Windows, Linux and Web, using the native picker on every platform (Photo
  Picker on Android, PHPicker on iOS, NSOpenPanel on macOS, IFileOpenDialog on
  Windows, GtkFileChooserNative on Linux, file input on Web).
- Capture photos and videos with the camera on Android, iOS, macOS and Web;
  Windows and Linux report `E_CAMERA_UNAVAILABLE` for capture.
- Picked and captured files are written into the app cache folder (Web uses
  in-memory Blob object URLs). Originals are never modified.
- Optional image resizing and re-encoding (JPEG, PNG, HEIC on Apple; HEIC
  input is written as JPEG elsewhere) with EXIF orientation applied to the
  pixels and memory-bounded decoding.
- Optional EXIF/GPS metadata in results and re-encoded files.
- Videos are copied untouched and inspected for dimensions and duration.
- Android process-death recovery via `getPendingResult()`.
- Nitro FFI bridge (`nitro` 0.9.3) on native platforms, async native work off
  the UI thread, up to 3 picked items processed concurrently.
