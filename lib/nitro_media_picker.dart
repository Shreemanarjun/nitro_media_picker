/// High-performance media picker for Flutter on every platform.
///
/// Pick photos and videos from the system library or capture them with the
/// camera on Android, iOS, macOS, Windows, Linux, and Web. Native platforms use
/// Nitro FFI and the system pickers. Web uses browser file inputs and canvas
/// encoding. Native processing runs off the UI thread where the platform
/// allows.
///
/// ```dart
/// final caps = await MediaPicker.instance.capabilities;
/// if (caps.canPick) {
///   final result = await pickMedia(const PickMediaOptions(
///     selectionLimit: 5,
///     processing: MediaProcessingOptions(maxWidth: 2048, format: OutputFormat.jpeg),
///   ));
///   for (final asset in result.assets) {
///     print('${asset.path ?? asset.uri} ${asset.width}x${asset.height}');
///   }
/// }
/// ```
library;

export 'src/media_picker.dart';
