package dev.shreeman.nitro_media_picker

import android.content.Intent
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import nitro.nitro_media_picker_module.NitroMediaPickerJniBridge

class NitroMediaPickerPlugin : FlutterPlugin, ActivityAware, PluginRegistry.ActivityResultListener,
    PluginRegistry.RequestPermissionsResultListener {

    companion object {
        init { System.loadLibrary("nitro_media_picker") }
    }

    private var activityBinding: ActivityPluginBinding? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        PickerCoordinator.init(binding.applicationContext)
        NitroMediaPickerJniBridge.registerFactory({ NitroMediaPickerImpl() }, binding.applicationContext)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        // Instance cleanup is driven by Dart's dispose() -> destroy_instance.
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding?.let {
            it.removeActivityResultListener(this)
            it.removeRequestPermissionsResultListener(this)
        }
        activityBinding = binding
        binding.addActivityResultListener(this)
        binding.addRequestPermissionsResultListener(this)
        PickerCoordinator.attachActivity(binding.activity)
        NitroMediaPickerJniBridge.onActivityAttached(binding.activity)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        detachActivity()
    }

    private fun detachActivity() {
        activityBinding?.let {
            it.removeActivityResultListener(this)
            it.removeRequestPermissionsResultListener(this)
        }
        activityBinding = null
        PickerCoordinator.detachActivity()
        NitroMediaPickerJniBridge.onActivityDetached()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        return PickerCoordinator.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ): Boolean {
        return PickerCoordinator.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }
}
