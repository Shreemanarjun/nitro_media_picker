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
