package dev.shreeman.nitro_media_picker

import io.flutter.embedding.engine.plugins.FlutterPlugin
import nitro.nitro_media_picker_module.NitroMediaPickerJniBridge

/**
 * Engine-attach entry point for Flutter and DartNative.
 *
 * Registers the Nitro picker factory and initializes the host-agnostic
 * activity tracking in [PickerCoordinator]. The plugin itself does not rely
 * on ActivityAware or host Activity result callbacks; a transparent
 * [MediaPickerActivity] owns each system picker or camera request.
 */
class NitroMediaPickerPlugin : FlutterPlugin {

    companion object {
        init { System.loadLibrary("nitro_media_picker") }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        PickerCoordinator.init(binding.applicationContext)
        NitroMediaPickerJniBridge.registerFactory({ NitroMediaPickerImpl() }, binding.applicationContext)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // Instance cleanup is driven by Dart's dispose() -> destroy_instance.
    }
}
