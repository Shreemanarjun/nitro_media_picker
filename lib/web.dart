/// Typed Web helpers for `nitro_media_picker`.
///
/// Import this library in Web builds to access the underlying `web.Blob` and
/// `web.File` objects, and to feed browser files or blobs into the processing
/// pipeline. Non-Web builds should import
/// `package:nitro_media_picker/nitro_media_picker.dart` instead.
library;

import 'package:web/web.dart' as web;

import 'src/media_picker.dart';
import 'src/web_asset.dart';

export 'nitro_media_picker.dart';
export 'src/web_asset.dart';

/// Convenience methods for feeding browser objects into [MediaPicker].
extension WebMediaPicker on MediaPicker {
  /// Processes a browser [web.File] through the same pipeline as a picked
  /// file. The bytes stay in browser memory until the pipeline reads them.
  Future<PickedAsset> processWebFile(
    web.File file, [
    MediaProcessingOptions options = MediaProcessingOptions.none,
  ]) => importMedia(WebFileMediaSource(file), options);

  /// Processes a browser [web.Blob] through the same pipeline. Pass
  /// [fileName] when the blob has no extension and [kind] to override media
  /// type detection.
  Future<PickedAsset> processWebBlob(
    web.Blob blob, {
    String? fileName,
    MediaKind? kind,
    MediaProcessingOptions options = MediaProcessingOptions.none,
  }) => importMedia(
    WebBlobMediaSource(blob, fileName: fileName, kind: kind),
    options,
  );
}

/// Processes a browser [web.File] through the default [MediaPicker].
Future<PickedAsset> processWebFile(
  web.File file, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.processWebFile(file, options);

/// Processes a browser [web.Blob] through the default [MediaPicker].
Future<PickedAsset> processWebBlob(
  web.Blob blob, {
  String? fileName,
  MediaKind? kind,
  MediaProcessingOptions options = MediaProcessingOptions.none,
}) => MediaPicker.instance.processWebBlob(
  blob,
  fileName: fileName,
  kind: kind,
  options: options,
);
