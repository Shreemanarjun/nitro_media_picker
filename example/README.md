# nitro_media_picker_example

This Flutter app demonstrates [nitro_media_picker](https://pub.dev/packages/nitro_media_picker) on Android, iOS, macOS, Windows, Linux, and Web. It picks photos and videos with the system picker, captures media with the camera, shows platform capabilities, clears the cache, and recovers a pending result after Android process death.

## Run the app

```bash
flutter pub get
flutter run
```

Use the capability line at the top of the screen to see which actions the current platform supports. Capture buttons stay disabled when the platform reports `canCapture: false`.

## Run the integration tests

```bash
flutter test integration_test/media_picker_test.dart -d macos
flutter test integration_test/media_picker_test.dart -d <ios-simulator-udid>
flutter test integration_test/media_picker_test.dart -d emulator-5554
```

Run the Android process-death recovery test from this directory after you start an emulator:

```bash
../tool/android_process_death_test.sh emulator-5554
```

The script installs the debug APK, seeds a saved pending result, starts the app in a fresh process, and checks logcat for the recovery message.

## Test fixtures

- `assets/test_clip.mp4` is a 160 by 120 H.264 MP4 file for video inspection, trimming, and thumbnail tests.
- `assets/large_6000x5000.jpg` is a 30 MP JPEG for the Android decoded-bitmap budget test.

## Links

- [Plugin README](../README.md)
- [GitHub repository](https://github.com/Shreemanarjun/nitro_media_picker)
- [Report an issue](https://github.com/Shreemanarjun/nitro_media_picker/issues)
