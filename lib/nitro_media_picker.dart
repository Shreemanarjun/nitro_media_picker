/// High-performance media picker for Flutter on every platform.
///
/// Pick photos and videos from the system library or capture them with the
/// camera. Native platforms (Android, iOS, macOS, Windows, Linux) use Nitro FFI
/// and the OS system pickers; web uses browser file/camera inputs with canvas
/// encoding. All processing happens off the UI isolate/thread where the
/// platform allows.
///
/// ```dart
/// final caps = await MediaPicker.instance.capabilities;
/// if (caps.canPick) {
///   final result = await pickMedia(const PickMediaOptions(
///     selectionLimit: 5,
///     processing: ImageProcessingOptions(maxWidth: 2048, format: OutputFormat.jpeg),
///   ));
///   for (final asset in result.assets) {
///     print('${asset.path ?? asset.uri} ${asset.width}x${asset.height}');
///   }
/// }
/// ```
library;

export 'src/media_picker.dart';
