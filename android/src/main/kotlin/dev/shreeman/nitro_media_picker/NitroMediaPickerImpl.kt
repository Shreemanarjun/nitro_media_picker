package dev.shreeman.nitro_media_picker

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.MediaStore
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.withContext
import nitro.nitro_media_picker_module.HybridNitroMediaPickerSpec
import nitro.nitro_media_picker_module.NativeCachePruneResult
import nitro.nitro_media_picker_module.NativeCameraDevice
import nitro.nitro_media_picker_module.NativeCapabilities
import nitro.nitro_media_picker_module.NativeCaptureOptions
import nitro.nitro_media_picker_module.NativeGalleryAlbum
import nitro.nitro_media_picker_module.NativeGalleryAsset
import nitro.nitro_media_picker_module.NativeGalleryPermission
import nitro.nitro_media_picker_module.NativeMediaKind
import nitro.nitro_media_picker_module.NativePickerOptions
import nitro.nitro_media_picker_module.NativeProgress
import nitro.nitro_media_picker_module.PickedMedia
import org.json.JSONObject
import java.io.File
import kotlin.math.min

/**
 * Android implementation of HybridNitroMediaPickerSpec.
 *
 * Picking uses the system Photo Picker (Android 13+, the Play services
 * backport on older versions, or ACTION_OPEN_DOCUMENT as a final fallback) so
 * no storage permission is required. Capture launches the installed camera app
 * with a FileProvider output URI. Results survive process death through
 * PickerCoordinator's persisted pending request.
 */
class NitroMediaPickerImpl : HybridNitroMediaPickerSpec {

    override suspend fun capabilities(): NativeCapabilities = NativeCapabilities(
        canPick = true,
        canCapture = isCameraAvailable(),
        supportsVideo = true,
        supportsMultiSelect = true,
        // The system picker returns items in selection order on Android 13+,
        // but the SAF fallback does not, so do not promise it.
        supportsOrderedSelection = false,
        // BitmapFactory/ImageDecoder can only emit JPEG, PNG or WEBP.
        supportsHeicOutput = false,
        supportsWebpOutput = true,
        supportsVideoThumbnails = true,
        supportsVideoTrimming = true,
        supportsPendingResult = true,
        supportsExif = true,
        supportsExifWrite = true,
        supportsSaveToGallery = true,
        supportsGallery = true,
        supportsAlbums = true,
        supportsGallerySave = true,
        supportsGalleryDelete = true,
        supportsLimitedAccess = Build.VERSION.SDK_INT >= 34,
    )

    private val _onProgress = MutableSharedFlow<NativeProgress>(extraBufferCapacity = 16)
    override val onProgress: Flow<NativeProgress> = _onProgress

    private val _onPickedAsset = MutableSharedFlow<PickedMedia>(extraBufferCapacity = 16)
    override val onPickedAsset: Flow<PickedMedia> = _onPickedAsset

    private fun emitPickedAsset(media: PickedMedia) {
        _onPickedAsset.tryEmit(media)
    }

    private fun emitProgress(stage: Int, completed: Int = 0, total: Int = 0) {
        _onProgress.tryEmit(
            NativeProgress(
                stage = stage.toLong(),
                completed = completed.toLong(),
                total = total.toLong(),
            )
        )
    }

    private fun isCameraAvailable(): Boolean {
        val context = PickerCoordinator.contextOrNull() ?: return false
        val hasCamera = context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
        val hasCameraApp = Intent(MediaStore.ACTION_IMAGE_CAPTURE).resolveActivity(context.packageManager) != null
        return hasCamera && hasCameraApp
    }

    override suspend fun pickMedia(options: NativePickerOptions): List<PickedMedia> {
        val context = PickerCoordinator.requireContext()
        if (!PickerCoordinator.tryAcquire()) throw busyError()
        emitProgress(0)
        try {
            val intent = buildPickIntent(context, options)
            val request = JSONObject()
                .put("type", "pick")
                .put("options", MediaProcessor.optionsToJson(options))
                .toString()
            val result = PickerCoordinator.launchPick(context, intent, request)
            if (result.resultCode != Activity.RESULT_OK) {
                emitProgress(3)
                return emptyList()
            }
            val uris = extractUris(result.data)
            if (uris.isEmpty()) {
                emitProgress(3)
                return emptyList()
            }
            emitProgress(1, 0, uris.size)
            val media = MediaProcessor.processUris(
                context,
                uris,
                options,
                onProgress = { done, total ->
                    emitProgress(1, done, total)
                },
                onAsset = { item ->
                    emitPickedAsset(item)
                },
            )
            emitProgress(2, media.size, uris.size)
            return media
        } catch (e: Throwable) {
            emitProgress(4)
            throw e
        } finally {
            PickerCoordinator.clearPendingRequest()
            PickerCoordinator.release()
        }
    }

    override suspend fun captureMedia(options: NativeCaptureOptions): List<PickedMedia> {
        val context = PickerCoordinator.requireContext()
        if (!PickerCoordinator.tryAcquire()) throw busyError()
        emitProgress(0)
        try {
            val isVideo = options.kind == NativeMediaKind.VIDEO
            val ext = if (isVideo) "mp4" else "jpg"
            val outFile = MediaProcessor.uniqueFile(context, ext)
            val outputUri = FileProvider.getUriForFile(
                context,
                "${context.packageName}.nitro_media_picker.fileprovider",
                outFile,
            )
            val intent = buildCaptureIntent(context, options, outputUri, isVideo)
            val pickOptions = NativePickerOptions(
                allowImages = !isVideo,
                allowVideos = isVideo,
                selectionLimit = 1,
                orderedSelection = false,
                maxWidth = options.maxWidth,
                maxHeight = options.maxHeight,
                quality = options.quality,
                format = options.format,
                includeExif = options.includeExif,
                maxVideoDurationMs = options.maxVideoDurationMs,
                fitMode = options.fitMode,
                aspectRatio = options.aspectRatio,
                hasCrop = options.hasCrop,
                cropLeft = options.cropLeft,
                cropTop = options.cropTop,
                cropRight = options.cropRight,
                cropBottom = options.cropBottom,
                stripMetadata = options.stripMetadata,
                preserveAnimation = options.preserveAnimation,
            )
            val request = JSONObject()
                .put("type", "capture")
                .put("path", outFile.absolutePath)
                .put("options", MediaProcessor.optionsToJson(pickOptions))
                .toString()
            try {
                val result = PickerCoordinator.launchCapture(
                    context,
                    intent,
                    request,
                    declaresCameraPermission(context),
                )
                if (result.resultCode != Activity.RESULT_OK) {
                    outFile.delete()
                    emitProgress(3)
                    return emptyList()
                }
                if (!outFile.exists() || outFile.length() == 0L) {
                    outFile.delete()
                    emitProgress(3)
                    return emptyList()
                }
                emitProgress(1, 0, 1)
                val media = listOf(MediaProcessor.processFile(context, outFile.absolutePath, pickOptions))
                media.forEach { item -> emitPickedAsset(item) }
                emitProgress(2, 1, 1)
                return media
            } finally {
                outFile.delete()
            }
        } catch (e: Throwable) {
            emitProgress(4)
            throw e
        } finally {
            PickerCoordinator.clearPendingRequest()
            PickerCoordinator.release()
        }
    }

    override fun hasPendingRequest(): Boolean = PickerCoordinator.hasPendingRequest()

    override suspend fun getPendingResult(timeoutMs: Long): List<PickedMedia> {
        return PickerCoordinator.getPendingResult(timeoutMs)
    }

    override suspend fun videoThumbnail(path: String, timeMs: Long, maxDimension: Long): PickedMedia {
        return MediaProcessor.videoThumbnail(PickerCoordinator.requireContext(), path, timeMs, maxDimension)
    }

    override suspend fun clearCache(): Long {
        return MediaProcessor.clearCache(PickerCoordinator.requireContext())
    }

    override suspend fun cacheDirectory(): String {
        return MediaProcessor.cacheDir(PickerCoordinator.requireContext()).absolutePath
    }

    override suspend fun pruneCache(maxAgeMs: Long, maxBytes: Long): NativeCachePruneResult {
        val (removed, freed) = MediaProcessor.pruneCache(
            PickerCoordinator.requireContext(),
            maxAgeMs,
            maxBytes,
        )
        return NativeCachePruneResult(removedFiles = removed, freedBytes = freed)
    }

    override suspend fun saveToGallery(path: String): Boolean {
        return withContext(Dispatchers.IO) {
            MediaProcessor.saveToGallery(PickerCoordinator.requireContext(), path)
        }
    }

    override suspend fun cancelActivePicker(): Boolean {
        return PickerCoordinator.cancelActivePicker()
    }

    override suspend fun processEncodedImage(
        data: ByteArray,
        fileExtension: String,
        options: NativePickerOptions,
    ): PickedMedia {
        emitProgress(1, 0, 1)
        return try {
            val result = MediaProcessor.processEncodedImage(PickerCoordinator.requireContext(), data, fileExtension, options)
            emitProgress(2, 1, 1)
            result
        } catch (e: Throwable) {
            emitProgress(4)
            throw e
        }
    }

    override suspend fun processFile(path: String, options: NativePickerOptions): PickedMedia {
        emitProgress(1, 0, 1)
        return try {
            val result = MediaProcessor.processFile(PickerCoordinator.requireContext(), path, options)
            emitProgress(2, 1, 1)
            result
        } catch (e: Throwable) {
            emitProgress(4)
            throw e
        }
    }

    override suspend fun galleryPermission(request: Boolean): NativeGalleryPermission {
        val context = PickerCoordinator.requireContext()
        val current = GalleryProvider.permissionStatus(context)
        if (!request) return current
        val missing = GalleryProvider.missingDeclarations(context)
        if (missing.isNotEmpty()) {
            throw IllegalStateException(
                "E_GALLERY_MISSING_PERMISSION: Add ${missing.joinToString()} to AndroidManifest.xml",
            )
        }
        if (current == NativeGalleryPermission.GRANTED || current == NativeGalleryPermission.LIMITED) {
            return current
        }
        GalleryProvider.markRequested(context)
        val toRequest = GalleryProvider.permissionsToRequest(context)
        if (toRequest.isNotEmpty()) {
            PickerCoordinator.requestGalleryPermissions(context, toRequest)
        }
        return GalleryProvider.permissionStatus(context)
    }

    override suspend fun galleryAlbums(): List<NativeGalleryAlbum> =
        withContext(Dispatchers.IO) {
            GalleryProvider.albums(PickerCoordinator.requireContext())
        }

    override suspend fun galleryAssets(
        albumId: String,
        offset: Long,
        limit: Long,
        allowImages: Boolean,
        allowVideos: Boolean,
    ): List<NativeGalleryAsset> = withContext(Dispatchers.IO) {
        GalleryProvider.assets(
            PickerCoordinator.requireContext(),
            albumId,
            offset.toInt(),
            limit.toInt(),
            allowImages,
            allowVideos,
        )
    }

    override suspend fun galleryThumbnail(
        assetId: String,
        maxDimension: Long,
        quality: Double,
    ): PickedMedia = withContext(Dispatchers.IO) {
        GalleryProvider.thumbnail(
            PickerCoordinator.requireContext(),
            assetId,
            maxDimension.toInt(),
            quality,
        )
    }

    override suspend fun galleryFile(
        assetId: String,
        options: NativePickerOptions,
    ): PickedMedia = withContext(Dispatchers.IO) {
        GalleryProvider.file(
            PickerCoordinator.requireContext(),
            assetId,
            options,
        )
    }

    override suspend fun gallerySave(
        data: ByteArray,
        fileExtension: String,
        fileName: String,
        albumName: String,
    ): String = withContext(Dispatchers.IO) {
        GalleryProvider.save(
            PickerCoordinator.requireContext(),
            data,
            fileExtension,
            fileName,
            albumName,
        )
    }

    override suspend fun galleryDelete(assetIds: List<String>): List<String> =
        withContext(Dispatchers.IO) {
            GalleryProvider.delete(PickerCoordinator.requireContext(), assetIds)
        }

    // MARK: - Intents

    private fun buildPickIntent(context: Context, options: NativePickerOptions): Intent {
        val wantImages = options.allowImages
        val wantVideos = options.allowVideos
        val mime = when {
            wantImages && wantVideos -> "*/*"
            wantVideos -> "video/*"
            else -> "image/*"
        }
        val pm = context.packageManager
        if (Build.VERSION.SDK_INT >= 33) {
            val intent = Intent(MediaStore.ACTION_PICK_IMAGES).setType(mime)
            if (options.selectionLimit != 1L) {
                val platformMax = MediaStore.getPickImagesMaxLimit().toLong()
                val requested = if (options.selectionLimit <= 0) platformMax else options.selectionLimit
                intent.putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, min(requested, platformMax).toInt())
            }
            if (intent.resolveActivity(pm) != null) return intent
        }
        // Google Play services photo picker backport (Android 4.4+, Play services).
        val backport = Intent("com.google.android.gms.provider.action.PICK_IMAGES").setType(mime)
        if (backport.resolveActivity(pm) != null) {
            if (options.selectionLimit != 1L) {
                val requested = if (options.selectionLimit <= 0) 100L else options.selectionLimit
                backport.putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, min(requested, 100L).toInt())
            }
            return backport
        }
        // Fallback: the system document picker.
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(mime)
        if (wantImages && wantVideos) {
            intent.putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
        }
        if (options.selectionLimit != 1L) {
            intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return intent
    }

    private fun buildCaptureIntent(
        context: Context,
        options: NativeCaptureOptions,
        outputUri: Uri,
        isVideo: Boolean,
    ): Intent {
        val intent = Intent(if (isVideo) MediaStore.ACTION_VIDEO_CAPTURE else MediaStore.ACTION_IMAGE_CAPTURE)
        intent.putExtra(MediaStore.EXTRA_OUTPUT, outputUri)
        if (isVideo && options.maxDurationSeconds > 0) {
            intent.putExtra(MediaStore.EXTRA_DURATION_LIMIT, options.maxDurationSeconds.toInt())
        }
        if (options.camera == NativeCameraDevice.FRONT) {
            // Most camera apps read this undocumented extra; those that don't ignore it.
            intent.putExtra("android.intent.extras.CAMERA_FACING", 1)
        }
        intent.clipData = ClipData.newRawUri("output", outputUri)
        intent.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        if (intent.resolveActivity(context.packageManager) == null) {
            throw IllegalStateException("E_CAMERA_UNAVAILABLE: No camera app is available on this device")
        }
        return intent
    }

    private fun declaresCameraPermission(context: Context): Boolean = try {
        val info = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
        info.requestedPermissions?.contains(Manifest.permission.CAMERA) == true
    } catch (_: Exception) {
        false
    }

    private fun busyError(): IllegalStateException =
        IllegalStateException("E_BUSY: A picker or camera from nitro_media_picker is already open")
}
