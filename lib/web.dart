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

/// Reads a media item from the browser clipboard as a [WebBlobMediaSource].
///
/// Uses `navigator.clipboard.read()`, so it needs a secure context and a user
/// gesture and may be denied by the browser. Returns `null` when the clipboard
/// has no image or video item.
Future<WebBlobMediaSource?> readWebClipboardMedia({
  String? fileName,
  MediaKind? kind,
}) async {
  final source = await MediaPicker.instance.readClipboardMedia(
    fileName: fileName,
    kind: kind,
  );
  return source is WebBlobMediaSource ? source : null;
}

/// Extracts dropped browser files from a drag-and-drop [web.DataTransfer] as
/// sources for [MediaPicker.importMedia] or [MediaPicker.importMediaList].
List<WebFileMediaSource> droppedWebMediaSources(web.DataTransfer transfer) {
  final list = transfer.files;
  final out = <WebFileMediaSource>[];
  for (var i = 0; i < list.length; i++) {
    final file = list.item(i);
    if (file != null) out.add(WebFileMediaSource(file));
  }
  return List.unmodifiable(out);
}

/// Imports every dropped browser file in order.
Future<List<PickedAsset>> importDroppedWebMedia(
  web.DataTransfer transfer, [
  MediaProcessingOptions options = MediaProcessingOptions.none,
]) => MediaPicker.instance.importMediaList(
  droppedWebMediaSources(transfer),
  options,
);
