import 'package:web/web.dart' as web;

import 'models.dart';

/// Typed access to the browser objects behind a Web [PickedAsset].
extension PickedAssetWeb on PickedAsset {
  /// The browser `Blob` backing this asset on Web, or `null` elsewhere.
  ///
  /// For an untouched picked file this is the original `web.File`; after
  /// resizing or re-encoding it is the encoded output `web.Blob`. Use
  /// [openRead] or [readRange] for bounded reads, or call `slice`, `stream`,
  /// or `arrayBuffer` on this object directly for custom chunking.
  web.Blob? get blob => webBlob as web.Blob?;

  /// The original browser `web.File` when the asset is returned untouched, or
  /// `null` when the asset was re-encoded or came from `processUri`.
  web.File? get file => webFile as web.File?;
}

/// A browser [web.File] from a custom file input, drag and drop, or paste.
///
/// Pass it to [MediaPicker.importMedia] on Web, or use
/// `MediaPicker.processWebFile`. The file is processed without first reading
/// all of its bytes into Dart, and a passthrough result keeps the original
/// `web.File` available through `PickedAsset.file`.
final class WebFileMediaSource extends MediaSource {
  final web.File file;
  WebFileMediaSource(this.file);
}

/// A browser [web.Blob] such as a recorded clip or in-memory selection.
///
/// [fileName] supplies the extension when the blob has no useful MIME type;
/// [kind] optionally overrides image versus video detection.
final class WebBlobMediaSource extends MediaSource {
  final web.Blob blob;
  final String? fileName;
  final MediaKind? kind;
  WebBlobMediaSource(this.blob, {this.fileName, this.kind});
}
