/// Permission-gated photo library access for building a custom picker UI.
///
/// This library is separate from `package:nitro_media_picker/nitro_media_picker.dart`
/// so apps that only use the permission-free system picker never import
/// gallery code or request photo-library permissions.
library;

export 'nitro_media_picker.dart';
export 'src/gallery.dart';
