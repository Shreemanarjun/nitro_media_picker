# nitro_media_picker_example

Demonstrates [nitro_media_picker](https://pub.dev/packages/nitro_media_picker)
on Android, iOS, macOS, Windows, Linux and Web: pick photos/videos with the
system picker, capture with the camera, show platform capabilities, prune or
clear the cache, and recover a pending result after Android process death.

## Run

```bash
flutter pub get
flutter run
```

## Tests

```bash
flutter test integration_test/media_picker_test.dart -d macos
flutter test integration_test/media_picker_test.dart -d <ios-simulator-udid>
flutter test integration_test/media_picker_test.dart -d emulator-5554
../tool/android_process_death_test.sh emulator-5554
```

The example includes `assets/test_clip.mp4` (video trimming/thumbnail tests)
and `assets/large_6000x5000.jpg` (Android 96 MB decoded-bitmap budget test).

## Links

- [Plugin repository](https://github.com/Shreemanarjun/nitro_media_picker)
- [Report an issue](https://github.com/Shreemanarjun/nitro_media_picker/issues)
