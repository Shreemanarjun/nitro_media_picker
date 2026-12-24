package dev.shreeman.nitro_media_picker

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import nitro.nitro_media_picker_module.NitroMediaPickerJniBridge
import nitro.nitro_media_picker_module.PickedMedia
import org.json.JSONObject
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

internal data class ActivityResult(val resultCode: Int, val data: Intent?)

internal fun extractUris(data: Intent?): List<Uri> {
    if (data == null) return emptyList()
    val out = ArrayList<Uri>()
    val clip = data.clipData
    if (clip != null) {
        for (i in 0 until clip.itemCount) {
            val uri = clip.getItemAt(i).uri
            if (uri != null) out.add(uri)
        }
    }
    if (out.isEmpty()) {
        data.data?.let { out.add(it) }
    }
    return out
}

/**
 * Owns the Activity binding for the media picker: launches pick/capture
 * intents, waits for Activity results and runtime permissions, and persists
 * enough state in SharedPreferences to recover a pick/capture that finished
 * after Android killed the app process while the picker/camera was open.
 */
internal object PickerCoordinator {
    const val REQ_PICK = 0x4D50
    const val REQ_CAPTURE = 0x4D51
    const val REQ_GALLERY_PERMISSION = 0x4D52

    private const val PREFS = "nitro_media_picker_state"
    private const val KEY_REQUEST = "pending_request"
    private const val KEY_RESULT = "pending_result"

    private val lock = Any()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private var appContext: Context? = null
    private var currentActivity: Activity? = null
    private var lifecycleRegistered = false
    private var busy = false
    private var pendingPick: CancellableContinuation<ActivityResult>? = null
    private var pendingCapture: CancellableContinuation<ActivityResult>? = null
    private var pendingResultWaiter: CancellableContinuation<List<PickedMedia>>? = null
    private var pendingGalleryPermission: CancellableContinuation<IntArray>? = null

    private val lifecycleCallbacks = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityResumed(activity: Activity) {
            if (activity is MediaPickerActivity) return
            synchronized(lock) { currentActivity = activity }
            try {
                NitroMediaPickerJniBridge.onActivityAttached(activity)
            } catch (_: Throwable) {
            }
        }

        override fun onActivityDestroyed(activity: Activity) {
            if (activity is MediaPickerActivity) return
            val detached = synchronized(lock) {
                if (currentActivity === activity) {
                    currentActivity = null
                    true
                } else {
                    false
                }
            }
            if (detached) {
                try {
                    NitroMediaPickerJniBridge.onActivityDetached()
                } catch (_: Throwable) {
                }
            }
        }

        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
        override fun onActivityStarted(activity: Activity) {}
        override fun onActivityPaused(activity: Activity) {}
        override fun onActivityStopped(activity: Activity) {}
        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
    }

    fun init(context: Context) {
        val app = context.applicationContext
        synchronized(lock) {
            appContext = app
            if (!lifecycleRegistered && app is Application) {
                lifecycleRegistered = true
                app.registerActivityLifecycleCallbacks(lifecycleCallbacks)
            }
        }
    }

    fun contextOrNull(): Context? = synchronized(lock) { appContext }
    fun requireContext(): Context = contextOrNull()
        ?: throw IllegalStateException("E_SETUP_REQUIRED: nitro_media_picker is not attached to an application context")

    fun tryAcquire(): Boolean = synchronized(lock) {
        if (busy) return false
        busy = true
        return true
    }

    fun release() {
        synchronized(lock) { busy = false }
    }

    // MARK: - Pending request / result persistence

    private fun prefs(): android.content.SharedPreferences =
        requireContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun savePendingRequest(json: String) {
        prefs().edit().putString(KEY_REQUEST, json).apply()
    }

    fun clearPendingRequest() {
        try {
            prefs().edit().remove(KEY_REQUEST).apply()
        } catch (_: Exception) {
        }
    }

    private fun readPendingRequest(): String? =
        try {
            prefs().getString(KEY_REQUEST, null)
        } catch (_: Exception) {
            null
        }

    private fun savePendingResult(items: List<PickedMedia>) {
        try {
            prefs().edit().putString(KEY_RESULT, MediaProcessor.listToJson(items)).apply()
        } catch (_: Exception) {
        }
    }

    private fun takePendingResultLocked(): List<PickedMedia>? {
        val p = try {
            prefs()
        } catch (_: Exception) {
            return null
        }
        val raw = p.getString(KEY_RESULT, null) ?: return null
        p.edit().remove(KEY_RESULT).apply()
        return try {
            MediaProcessor.listFromJson(raw)
        } catch (_: Exception) {
            emptyList()
        }
    }

    // MARK: - Launching

    suspend fun launchPick(context: Context, intent: Intent, requestJson: String): ActivityResult =
        launchForResult(context, intent, REQ_PICK, requestJson, false)

    suspend fun launchCapture(
        context: Context,
        intent: Intent,
        requestJson: String,
        requireCameraPermission: Boolean,
    ): ActivityResult =
        launchForResult(context, intent, REQ_CAPTURE, requestJson, requireCameraPermission)

    private suspend fun launchForResult(
        context: Context,
        intent: Intent,
        requestCode: Int,
        requestJson: String,
        requireCameraPermission: Boolean,
    ): ActivityResult = withContext(Dispatchers.Main.immediate) {
        savePendingRequest(requestJson)
        suspendCancellableCoroutine { cont ->
            synchronized(lock) {
                if (requestCode == REQ_PICK) pendingPick = cont else pendingCapture = cont
            }
            cont.invokeOnCancellation {
                synchronized(lock) {
                    if (requestCode == REQ_PICK) {
                        if (pendingPick === cont) pendingPick = null
                    } else {
                        if (pendingCapture === cont) pendingCapture = null
                    }
                }
            }
            try {
                val launcher: Context = synchronized(lock) { currentActivity } ?: context
                val helper = Intent(launcher, MediaPickerActivity::class.java)
                    .putExtra(MediaPickerActivity.EXTRA_REQUEST_CODE, requestCode)
                    .putExtra(MediaPickerActivity.EXTRA_INNER_INTENT, intent)
                    .putExtra(
                        MediaPickerActivity.EXTRA_REQUIRE_CAMERA_PERMISSION,
                        requireCameraPermission,
                    )
                if (launcher !is Activity) {
                    helper.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                launcher.startActivity(helper)
            } catch (e: Throwable) {
                val wasPending = takePending(requestCode) === cont
                clearPendingRequest()
                if (wasPending && cont.isActive) {
                    cont.resumeWithException(
                        IllegalStateException("E_PRESENTATION_FAILED: Could not open the picker or camera: ${e.message}")
                    )
                }
            }
        }
    }

    fun onGalleryPermissionResult(grantResults: IntArray) {
        val cont = synchronized(lock) {
            val pending = pendingGalleryPermission
            pendingGalleryPermission = null
            pending
        }
        if (cont != null && cont.isActive) cont.resume(grantResults)
    }

    suspend fun requestGalleryPermissions(
        context: Context,
        permissions: Array<String>,
    ): IntArray = withContext(Dispatchers.Main.immediate) {
        suspendCancellableCoroutine { cont ->
            synchronized(lock) { pendingGalleryPermission = cont }
            cont.invokeOnCancellation {
                synchronized(lock) {
                    if (pendingGalleryPermission === cont) pendingGalleryPermission = null
                }
            }
            try {
                val launcher: Context = synchronized(lock) { currentActivity } ?: context
                val helper = Intent(launcher, MediaPickerActivity::class.java)
                    .putExtra(MediaPickerActivity.EXTRA_REQUEST_CODE, REQ_GALLERY_PERMISSION)
                    .putExtra(MediaPickerActivity.EXTRA_GALLERY_PERMISSIONS, permissions)
                if (launcher !is Activity) {
                    helper.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                launcher.startActivity(helper)
            } catch (e: Throwable) {
                val wasPending = synchronized(lock) {
                    if (pendingGalleryPermission === cont) {
                        pendingGalleryPermission = null
                        true
                    } else {
                        false
                    }
                }
                if (wasPending && cont.isActive) {
                    cont.resumeWithException(
                        IllegalStateException(
                            "E_GALLERY_OPERATION_FAILED: Could not request gallery permission: ${e.message}"
                        )
                    )
                }
            }
        }
    }

    private fun takePending(requestCode: Int): CancellableContinuation<ActivityResult>? =
        synchronized(lock) {
            if (requestCode == REQ_PICK) {
                val c = pendingPick
                pendingPick = null
                c
            } else {
                val c = pendingCapture
                pendingCapture = null
                c
            }
        }

    /**
     * A helper activity could not start the request (for example camera
     * permission was denied). Clears the saved request and fails the waiting
     * Dart call.
     */
    fun failPending(requestCode: Int, code: String, message: String) {
        val cont = takePending(requestCode)
        clearPendingRequest()
        if (cont != null && cont.isActive) {
            cont.resumeWithException(IllegalStateException("$code: $message"))
        }
    }

    /** A helper activity ended without a result while the caller still waits. */
    fun onHelperDestroyed(requestCode: Int) {
        val cont = takePending(requestCode) ?: return
        clearPendingRequest()
        if (cont.isActive) cont.resume(ActivityResult(Activity.RESULT_CANCELED, null))
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ_PICK && requestCode != REQ_CAPTURE) return false
        val result = ActivityResult(resultCode, data)
        val cont = takePending(requestCode)
        if (cont != null && cont.isActive) {
            cont.resume(result)
        } else {
            // Result delivered to a fresh process (Android killed the app while
            // the picker/camera was open). Finish the job and stash the result
            // for getPendingResult().
            handleRestartedResult(result)
        }
        return true
    }

    // MARK: - Restart recovery

    private fun handleRestartedResult(result: ActivityResult) {
        val rawReq = readPendingRequest()
        if (rawReq == null) {
            val waiter = synchronized(lock) {
                val w = pendingResultWaiter
                pendingResultWaiter = null
                w
            }
            if (waiter != null && waiter.isActive) waiter.resume(emptyList())
            return
        }
        scope.launch {
            var media: List<PickedMedia> = emptyList()
            try {
                val req = JSONObject(rawReq)
                val type = req.optString("type")
                val options = MediaProcessor.optionsFromJson(req.getJSONObject("options"))
                if (result.resultCode == Activity.RESULT_OK) {
                    if (type == "pick") {
                        val uris = extractUris(result.data)
                        if (uris.isNotEmpty()) {
                            media = MediaProcessor.processUris(requireContext(), uris, options)
                        }
                    } else {
                        val file = File(req.optString("path"))
                        if (file.exists() && file.length() > 0) {
                            media = listOf(MediaProcessor.processFile(requireContext(), file.absolutePath, options))
                            file.delete()
                        }
                    }
                }
            } catch (_: Throwable) {
                media = emptyList()
            } finally {
                clearPendingRequest()
                savePendingResult(media)
                val waiter = synchronized(lock) {
                    val w = pendingResultWaiter
                    pendingResultWaiter = null
                    w
                }
                if (waiter != null && waiter.isActive) waiter.resume(media)
            }
        }
    }

    /** Asks the active helper activity to close the system picker/camera. */
    fun cancelActivePicker(): Boolean = MediaPickerActivity.cancelActive()

    /**
     * Non-blocking check used by getPendingResult() to tell "no pending pick"
     * apart from "a pick was canceled" (both have no media).
     */
    fun hasPendingRequest(): Boolean {
        synchronized(lock) { if (pendingResultWaiter != null) return true }
        if (readPendingRequest() != null) return true
        return try {
            prefs().getString(KEY_RESULT, null) != null
        } catch (_: Exception) {
            false
        }
    }

    suspend fun getPendingResult(timeoutMs: Long): List<PickedMedia> {
        synchronized(lock) { takePendingResultLocked() }?.let { return it }
        if (readPendingRequest() == null) return emptyList()
        if (timeoutMs <= 0L) return emptyList()
        val result = withTimeoutOrNull(timeoutMs) {
            suspendCancellableCoroutine { cont ->
                var immediate: List<PickedMedia>? = null
                synchronized(lock) {
                    immediate = takePendingResultLocked()
                    if (immediate == null) pendingResultWaiter = cont
                }
                immediate?.let { value ->
                    if (cont.isActive) cont.resume(value)
                }
                cont.invokeOnCancellation {
                    synchronized(lock) {
                        if (pendingResultWaiter === cont) pendingResultWaiter = null
                    }
                }
            }
        }
        return result ?: emptyList()
    }
}
