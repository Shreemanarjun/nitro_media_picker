package dev.shreeman.nitro_media_picker

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.core.content.IntentCompat
import java.lang.ref.WeakReference

/**
 * Transparent, host-agnostic activity that owns one picker or capture request.
 *
 * It launches the system picker or camera from an Activity that can receive
 * onActivityResult, requests the camera permission when the app declares it,
 * and forwards results to [PickerCoordinator]. This works under Flutter and
 * DartNative because neither host must implement Flutter's ActivityAware
 * callbacks for the plugin.
 *
 * The coordinator persists the request before this activity starts. If the
 * process dies while the system picker is open, Android recreates this
 * activity with saved state to deliver the result; the coordinator then
 * finishes the request and saves the result for `getPendingResult()`.
 */
class MediaPickerActivity : Activity() {
    private var activeRequestCode: Int = PickerCoordinator.REQ_PICK
    private var handled = false
    private var started = false
    private var waitingPermission = false
    private var innerIntent: Intent? = null
    private var requireCameraPermission = false
    private var galleryPermissions: Array<String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A fresh process can recreate this activity directly for a result, so
        // initialize the coordinator before any plugin engine attach runs.
        PickerCoordinator.init(applicationContext)
        current = WeakReference(this)
        activeRequestCode = intent.getIntExtra(EXTRA_REQUEST_CODE, PickerCoordinator.REQ_PICK)
        innerIntent = IntentCompat.getParcelableExtra(intent, EXTRA_INNER_INTENT, Intent::class.java)
        requireCameraPermission = intent.getBooleanExtra(EXTRA_REQUIRE_CAMERA_PERMISSION, false)
        galleryPermissions = intent.getStringArrayExtra(EXTRA_GALLERY_PERMISSIONS)
        if (galleryPermissions != null) {
            if (savedInstanceState != null) {
                handled = true
                PickerCoordinator.onGalleryPermissionResult(IntArray(0))
                finish()
                return
            }
            val permissions = galleryPermissions ?: emptyArray()
            if (permissions.isEmpty()) {
                handled = true
                PickerCoordinator.onGalleryPermissionResult(IntArray(0))
                finish()
                return
            }
            waitingPermission = true
            requestPermissions(permissions, PERMISSION_REQUEST_CODE)
            return
        }
        if (savedInstanceState != null) {
            started = savedInstanceState.getBoolean(STATE_STARTED, false)
            waitingPermission = savedInstanceState.getBoolean(STATE_WAITING_PERMISSION, false)
            if (!started) {
                // The process died before the picker opened (for example
                // while the permission dialog was up). Nothing can return.
                handled = true
                PickerCoordinator.failPending(
                    activeRequestCode,
                    "E_PRESENTATION_FAILED",
                    "The picker was interrupted before it opened",
                )
                finish()
            }
            return
        }
        val needsCamera =
            requireCameraPermission &&
                checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED
        if (needsCamera) {
            waitingPermission = true
            requestPermissions(arrayOf(Manifest.permission.CAMERA), PERMISSION_REQUEST_CODE)
        } else {
            launchInner()
        }
    }

    private fun launchInner() {
        waitingPermission = false
        val target = innerIntent
        if (target == null) {
            handled = true
            PickerCoordinator.failPending(
                activeRequestCode,
                "E_PRESENTATION_FAILED",
                "The picker intent is missing",
            )
            finish()
            return
        }
        started = true
        try {
            startActivityForResult(target, activeRequestCode)
        } catch (e: Throwable) {
            handled = true
            started = false
            PickerCoordinator.failPending(
                activeRequestCode,
                "E_PRESENTATION_FAILED",
                "Could not open the picker or camera: ${e.message}",
            )
            finish()
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != PERMISSION_REQUEST_CODE || handled) return
        if (galleryPermissions != null) {
            handled = true
            waitingPermission = false
            PickerCoordinator.onGalleryPermissionResult(grantResults)
            finish()
            return
        }
        val granted =
            grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (granted) {
            launchInner()
        } else {
            handled = true
            waitingPermission = false
            PickerCoordinator.failPending(
                activeRequestCode,
                "E_PERMISSION_DENIED",
                "Camera access was denied",
            )
            finish()
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (handled || requestCode != activeRequestCode) return
        handled = true
        PickerCoordinator.onActivityResult(requestCode, resultCode, data)
        finish()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean(STATE_STARTED, started)
        outState.putBoolean(STATE_WAITING_PERMISSION, waitingPermission)
    }

    override fun onDestroy() {
        val ref = current?.get()
        if (ref === this) current = null
        if (!handled && !isChangingConfigurations) {
            handled = true
            if (galleryPermissions != null) {
                PickerCoordinator.onGalleryPermissionResult(IntArray(0))
            } else {
                PickerCoordinator.onHelperDestroyed(activeRequestCode)
            }
        }
        super.onDestroy()
    }

    private fun cancelRequest(): Boolean {
        if (handled) return false
        if (galleryPermissions != null) {
            handled = true
            waitingPermission = false
            PickerCoordinator.onGalleryPermissionResult(IntArray(0))
            finish()
            return true
        }
        if (started) {
            return try {
                finishActivity(activeRequestCode)
                true
            } catch (_: Exception) {
                false
            }
        }
        if (waitingPermission) {
            handled = true
            waitingPermission = false
            PickerCoordinator.onHelperDestroyed(activeRequestCode)
            finish()
            return true
        }
        return false
    }

    companion object {
        const val EXTRA_REQUEST_CODE = "dev.shreeman.nitro_media_picker.REQUEST_CODE"
        const val EXTRA_INNER_INTENT = "dev.shreeman.nitro_media_picker.INNER_INTENT"
        const val EXTRA_REQUIRE_CAMERA_PERMISSION =
            "dev.shreeman.nitro_media_picker.REQUIRE_CAMERA_PERMISSION"
        const val EXTRA_GALLERY_PERMISSIONS =
            "dev.shreeman.nitro_media_picker.GALLERY_PERMISSIONS"
        private const val PERMISSION_REQUEST_CODE = 0x4D53
        private const val STATE_STARTED = "started"
        private const val STATE_WAITING_PERMISSION = "waiting_permission"

        @Volatile
        private var current: WeakReference<MediaPickerActivity>? = null

        /** Asks the active picker/camera activity to close. Best effort. */
        fun cancelActive(): Boolean = current?.get()?.cancelRequest() ?: false
    }
}
