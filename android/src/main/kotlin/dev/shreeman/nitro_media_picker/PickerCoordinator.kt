package dev.shreeman.nitro_media_picker

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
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
    const val REQ_PERMISSION = 0x4D52

    private const val PREFS = "nitro_media_picker_state"
    private const val KEY_REQUEST = "pending_request"
    private const val KEY_RESULT = "pending_result"

    private val lock = Any()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private var appContext: Context? = null
    private var currentActivity: Activity? = null
    private var busy = false
    private var pendingPick: CancellableContinuation<ActivityResult>? = null
    private var pendingCapture: CancellableContinuation<ActivityResult>? = null
    private var pendingPermission: CancellableContinuation<Boolean>? = null
    private var pendingResultWaiter: CancellableContinuation<List<PickedMedia>>? = null

    fun init(context: Context) {
        synchronized(lock) { appContext = context.applicationContext }
    }

    fun contextOrNull(): Context? = synchronized(lock) { appContext }
    fun requireContext(): Context = contextOrNull()
        ?: throw IllegalStateException("E_SETUP_REQUIRED: nitro_media_picker is not attached to a Flutter engine")

    fun attachActivity(activity: Activity) {
        synchronized(lock) { currentActivity = activity }
    }

    fun detachActivity() {
        synchronized(lock) { currentActivity = null }
    }

    fun requireActivity(): Activity = synchronized(lock) { currentActivity }
        ?: throw IllegalStateException("E_NO_ACTIVITY: There is no visible Activity to open the picker from")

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

    suspend fun launchPick(activity: Activity, intent: Intent, requestJson: String): ActivityResult =
        launchForResult(activity, intent, REQ_PICK, requestJson)

    suspend fun launchCapture(activity: Activity, intent: Intent, requestJson: String): ActivityResult =
        launchForResult(activity, intent, REQ_CAPTURE, requestJson)

    private suspend fun launchForResult(
        activity: Activity,
        intent: Intent,
        requestCode: Int,
        requestJson: String,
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
                activity.startActivityForResult(intent, requestCode)
            } catch (e: Throwable) {
                val wasPending = synchronized(lock) {
                    if (requestCode == REQ_PICK) {
                        val ours = pendingPick === cont
                        if (ours) pendingPick = null
                        ours
                    } else {
                        val ours = pendingCapture === cont
                        if (ours) pendingCapture = null
                        ours
                    }
                }
                clearPendingRequest()
                if (wasPending && cont.isActive) {
                    cont.resumeWithException(
                        IllegalStateException("E_PRESENTATION_FAILED: Could not open the picker or camera: ${e.message}")
                    )
                }
            }
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ_PICK && requestCode != REQ_CAPTURE) return false
        val result = ActivityResult(resultCode, data)
        val cont = synchronized(lock) {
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

    suspend fun requestPermission(activity: Activity, permission: String): Boolean =
        withContext(Dispatchers.Main.immediate) {
            suspendCancellableCoroutine { cont ->
                synchronized(lock) { pendingPermission = cont }
                cont.invokeOnCancellation {
                    synchronized(lock) { if (pendingPermission === cont) pendingPermission = null }
                }
                try {
                    activity.requestPermissions(arrayOf(permission), REQ_PERMISSION)
                } catch (e: Throwable) {
                    val ours = synchronized(lock) {
                        val o = pendingPermission === cont
                        if (o) pendingPermission = null
                        o
                    }
                    if (ours && cont.isActive) cont.resume(false)
                }
            }
        }

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQ_PERMISSION) return false
        val cont = synchronized(lock) {
            val c = pendingPermission
            pendingPermission = null
            c
        }
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (cont != null && cont.isActive) cont.resume(granted)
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

    /**
     * Non-blocking check used by getPendingResult() to tell "no pending pick"
     * apart from "a pick was canceled" (both have no media).
     */
    /**
     * Asks the system picker/camera activity to close. Best effort: external
     * activities may ignore it. Returns true when a pick/capture was waiting.
     */
    fun cancelActivePicker(): Boolean {
        val activity: Activity
        val requestCode: Int
        synchronized(lock) {
            activity = currentActivity ?: return false
            requestCode = when {
                pendingPick != null -> REQ_PICK
                pendingCapture != null -> REQ_CAPTURE
                else -> return false
            }
        }
        android.os.Handler(android.os.Looper.getMainLooper()).post {
            try {
                activity.finishActivity(requestCode)
            } catch (_: Exception) {
            }
        }
        return true
    }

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
