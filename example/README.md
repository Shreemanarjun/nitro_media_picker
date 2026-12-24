# nitro_media_picker_example

This Flutter app demonstrates [nitro_media_picker](https://pub.dev/packages/nitro_media_picker) on Android, iOS, macOS, Windows, Linux, and Web. It picks photos and videos with the system picker, captures media with the camera, opens a custom permission-gated gallery picker, shows platform capabilities, clears the cache, and recovers a pending result after Android process death.

Use **Custom gallery picker** on the home screen to open `lib/gallery_picker_screen.dart`, which uses `package:nitro_media_picker/gallery.dart`: album chips with covers and counts, a paginated grid with selection badges and a max count, a limited-access banner, a camera tile, `Image.file` thumbnails sized to the device pixel ratio, and `galleryFile` import for only the selected items.

## Run the app

```bash
flutter pub get
flutter run
```

Use the capability line at the top of the screen to see which actions the current platform supports. Capture buttons stay disabled when the platform reports `canCapture: false`. The custom gallery picker requires photo-library permission on Android and iOS; the system picker buttons remain permission-free.

## Run the integration tests

```bash
flutter test integration_test/media_picker_test.dart -d macos
flutter test integration_test/media_picker_test.dart -d <ios-simulator-udid>
flutter test integration_test/media_picker_test.dart -d emulator-5554
```

The gallery tests need photo-library access. On Android, install the debug APK and grant the declared media permissions before running the test:

```bash
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell pm grant dev.shreeman.nitro_media_picker_example android.permission.READ_MEDIA_IMAGES
adb shell pm grant dev.shreeman.nitro_media_picker_example android.permission.READ_MEDIA_VIDEO
adb shell pm grant dev.shreeman.nitro_media_picker_example android.permission.READ_MEDIA_VISUAL_USER_SELECTED
```

On the iOS simulator, install the app and grant Photos access; the simulator's Photos service must be healthy:

```bash
flutter build ios --simulator --debug
xcrun simctl install <udid> build/ios/iphonesimulator/Runner.app
xcrun simctl privacy <udid> grant photos dev.shreeman.nitroMediaPickerExample
xcrun simctl privacy <udid> grant photos-add dev.shreeman.nitroMediaPickerExample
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
