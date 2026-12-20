package dev.shreeman.nitro_media_picker

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.OpenableColumns
import androidx.exifinterface.media.ExifInterface
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import nitro.nitro_media_picker_module.NativeMediaKind
import nitro.nitro_media_picker_module.NativeOutputFormat
import nitro.nitro_media_picker_module.NativePickerOptions
import nitro.nitro_media_picker_module.PickedMedia
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.channels.FileChannel
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Native media processing: copies picked/captured files into the app cache,
 * resizes/re-encodes images off the main thread, applies EXIF orientation and
 * extracts metadata. Shared by the picker, camera and test hooks.
 */
internal object MediaProcessor {
    private val counter = AtomicLong(0)
    private val videoExtensions = setOf("mp4", "mov", "m4v", "webm", "avi", "mkv", "3gp")
    private val imageExtensions = setOf("jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tif", "tiff")

    fun cacheDir(context: Context): File {
        val dir = File(context.cacheDir, "nitro_media_picker")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    fun uniqueFile(context: Context, ext: String): File {
        val stamp = System.currentTimeMillis()
        val n = counter.incrementAndGet()
        return File(cacheDir(context), "mmp_${stamp}_$n.${normalizeExt(ext)}")
    }

    fun clearCache(context: Context): Long {
        val dir = File(context.cacheDir, "nitro_media_picker")
        if (!dir.exists()) return 0
        var removed = 0L
        dir.listFiles()?.forEach { file ->
            if (file.delete()) removed++
        }
        return removed
    }

    fun normalizeExt(ext: String): String = when (ext.lowercase()) {
        "jpeg" -> "jpg"
        "heif" -> "heic"
        "tif" -> "tiff"
        "" -> "jpg"
        else -> ext.lowercase()
    }

    fun isVideoExt(ext: String): Boolean = videoExtensions.contains(ext.lowercase())
    fun isImageExt(ext: String): Boolean = imageExtensions.contains(ext.lowercase())

    fun mimeFromExt(ext: String): String = when (ext.lowercase()) {
        "jpg", "jpeg" -> "image/jpeg"
        "png" -> "image/png"
        "heic", "heif" -> "image/heic"
        "gif" -> "image/gif"
        "webp" -> "image/webp"
        "bmp" -> "image/bmp"
        "tif", "tiff" -> "image/tiff"
        "mp4", "m4v" -> "video/mp4"
        "mov" -> "video/quicktime"
        "webm" -> "video/webm"
        "avi" -> "video/x-msvideo"
        "mkv" -> "video/x-matroska"
        "3gp" -> "video/3gpp"
        else -> "application/octet-stream"
    }

    fun extFromMime(mime: String, fallback: String = "jpg"): String {
        val m = mime.substringBefore(';').trim().lowercase()
        return when (m) {
            "image/jpeg", "image/jpg" -> "jpg"
            "image/png" -> "png"
            "image/heic", "image/heif" -> "heic"
            "image/gif" -> "gif"
            "image/webp" -> "webp"
            "image/bmp" -> "bmp"
            "image/tiff" -> "tiff"
            "video/mp4" -> "mp4"
            "video/quicktime" -> "mov"
            "video/webm" -> "webm"
            "video/x-msvideo" -> "avi"
            "video/x-matroska" -> "mkv"
            "video/3gpp" -> "3gp"
            else -> if (m.startsWith("image/")) m.substringAfter("image/").takeIf { it.isNotEmpty() } ?: fallback
            else if (m.startsWith("video/")) m.substringAfter("video/").takeIf { it.isNotEmpty() } ?: "mp4"
            else fallback
        }
    }

    /**
     * Decoded-bitmap budget (ARGB_8888 = 4 bytes per pixel). 96 MB holds a
     * 24-megapixel image; anything larger is sub-sampled while decoding so a
     * 100+ MP source cannot OOM the app.
     */
    private val MAX_DECODED_PIXELS: Long = (96L * 1024L * 1024L) / 4L

    private fun err(code: String, message: String): IllegalStateException =
        IllegalStateException("$code: $message")

    private fun copyFileKernel(source: File, dest: File) {
        FileInputStream(source).use { input ->
            FileOutputStream(dest).use { output ->
                val inChannel = input.channel
                val outChannel = output.channel
                val size = inChannel.size()
                var pos = 0L
                while (pos < size) {
                    val moved = inChannel.transferTo(pos, size - pos, outChannel)
                    if (moved <= 0) break
                    pos += moved
                }
                if (pos < size) {
                    inChannel.position(pos)
                    input.copyTo(output, 64 * 1024)
                }
            }
        }
    }

    private fun copyStreamToFile(input: InputStream, dest: File) {
        input.use { src ->
            dest.outputStream().use { dst -> src.copyTo(dst, 64 * 1024) }
        }
    }

    private fun copyUriToFile(context: Context, uri: Uri, dest: File) {
        val input = context.contentResolver.openInputStream(uri)
            ?: throw err("E_PROCESSING_FAILED", "Could not open the picked item")
        try {
            copyStreamToFile(input, dest)
        } catch (e: Exception) {
            throw err("E_PROCESSING_FAILED", "Could not read the picked item: ${e.message}")
        }
    }

    private fun displayName(context: Context, uri: Uri): String? {
        return try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (index >= 0) cursor.getString(index) else null
                } else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun mimeOf(context: Context, uri: Uri, name: String?): String {
        val declared = try {
            context.contentResolver.getType(uri)
        } catch (_: Exception) {
            null
        }
        if (!declared.isNullOrBlank()) return declared
        val ext = name?.substringAfterLast('.', "")?.lowercase().orEmpty()
        return if (ext.isNotEmpty()) mimeFromExt(ext) else "application/octet-stream"
    }

    // MARK: - Video

    private fun videoMetadata(file: File): Triple<Long, Long, Long> {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(file.absolutePath)
            var width = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toLongOrNull() ?: 0L
            var height = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toLongOrNull() ?: 0L
            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            if (rotation == 90 || rotation == 270) {
                val tmp = width
                width = height
                height = tmp
            }
            Triple(width, height, duration)
        } catch (_: Exception) {
            Triple(0L, 0L, 0L)
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun videoFromFile(context: Context, source: File, ext: String, mime: String): PickedMedia {
        val dest = uniqueFile(context, ext)
        try {
            copyFileKernel(source, dest)
        } catch (e: Exception) {
            dest.delete()
            throw err("E_PROCESSING_FAILED", "Could not copy video: ${e.message}")
        }
        val (w, h, duration) = videoMetadata(dest)
        return PickedMedia(
            path = dest.absolutePath,
            uri = Uri.fromFile(dest).toString(),
            kind = NativeMediaKind.VIDEO,
            mimeType = mime,
            width = w,
            height = h,
            fileSize = dest.length(),
            fileName = dest.name,
            durationMs = duration,
            assetId = "",
            exifJson = "",
        )
    }

    // MARK: - EXIF

    private data class ExifData(val orientation: Int, val json: String)

    private fun readExif(exif: ExifInterface, includeExif: Boolean): ExifData {
        val orientation = exif.getAttribute(ExifInterface.TAG_ORIENTATION)?.toIntOrNull() ?: 1
        if (!includeExif) return ExifData(orientation, "")
        val map = linkedMapOf<String, Any>()
        fun put(tag: String, key: String) {
            val value = exif.getAttribute(tag)
            if (!value.isNullOrBlank()) map[key] = value
        }
        put(ExifInterface.TAG_MAKE, "Make")
        put(ExifInterface.TAG_MODEL, "Model")
        put(ExifInterface.TAG_DATETIME, "DateTime")
        put(ExifInterface.TAG_DATETIME_ORIGINAL, "DateTimeOriginal")
        put(ExifInterface.TAG_IMAGE_WIDTH, "ImageWidth")
        put(ExifInterface.TAG_IMAGE_LENGTH, "ImageHeight")
        put(ExifInterface.TAG_F_NUMBER, "FNumber")
        put(ExifInterface.TAG_EXPOSURE_TIME, "ExposureTime")
        put(ExifInterface.TAG_FOCAL_LENGTH, "FocalLength")
        put(ExifInterface.TAG_GPS_LATITUDE, "GPSLatitude")
        put(ExifInterface.TAG_GPS_LONGITUDE, "GPSLongitude")
        put(ExifInterface.TAG_GPS_ALTITUDE, "GPSAltitude")
        put("ISOSpeedRatings", "ISOSpeedRatings")
        map["Orientation"] = orientation
        return ExifData(orientation, JSONObject(map).toString())
    }

    private fun exifFromBytes(bytes: ByteArray, includeExif: Boolean): ExifData {
        return try {
            readExif(ExifInterface(ByteArrayInputStream(bytes)), includeExif)
        } catch (_: Exception) {
            ExifData(1, "")
        }
    }

    private fun orientationMatrix(orientation: Int): Matrix? {
        val m = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> m.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> {
                m.setRotate(180f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                m.setRotate(90f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> m.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                m.setRotate(270f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> m.setRotate(270f)
            else -> return null
        }
        return m
    }

    private fun isSwapOrientation(o: Int): Boolean =
        o == ExifInterface.ORIENTATION_TRANSPOSE ||
            o == ExifInterface.ORIENTATION_ROTATE_90 ||
            o == ExifInterface.ORIENTATION_TRANSVERSE ||
            o == ExifInterface.ORIENTATION_ROTATE_270

    // MARK: - Image processing

    private fun processImageBytes(
        context: Context,
        bytes: ByteArray,
        sourceExt: String,
        sourceMime: String,
        options: NativePickerOptions,
    ): PickedMedia {
        val exif = exifFromBytes(bytes, options.includeExif)
        val ext = normalizeExt(sourceExt)

        // Bounds-only decode for dimensions (no pixels allocated).
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        var srcW = bounds.outWidth.toLong()
        var srcH = bounds.outHeight.toLong()
        if (srcW <= 0 || srcH <= 0) {
            throw err("E_UNSUPPORTED_MEDIA", "Could not decode image")
        }
        val swapped = isSwapOrientation(exif.orientation)
        val displayedW = if (swapped) srcH else srcW
        val displayedH = if (swapped) srcW else srcH

        val noResize = options.maxWidth <= 0 && options.maxHeight <= 0
        if (options.format == NativeOutputFormat.ORIGINAL && noResize) {
            val dest = uniqueFile(context, ext)
            try {
                dest.writeBytes(bytes)
            } catch (e: Exception) {
                dest.delete()
                throw err("E_PROCESSING_FAILED", "Could not write image: ${e.message}")
            }
            return PickedMedia(
                path = dest.absolutePath,
                uri = Uri.fromFile(dest).toString(),
                kind = NativeMediaKind.IMAGE,
                mimeType = if (sourceMime.startsWith("image/")) sourceMime else mimeFromExt(ext),
                width = displayedW,
                height = displayedH,
                fileSize = dest.length(),
                fileName = dest.name,
                durationMs = 0,
                assetId = "",
                exifJson = exif.json,
            )
        }

        var scale = 1.0
        if (options.maxWidth > 0 && displayedW > options.maxWidth) {
            scale = min(scale, options.maxWidth.toDouble() / displayedW.toDouble())
        }
        if (options.maxHeight > 0 && displayedH > options.maxHeight) {
            scale = min(scale, options.maxHeight.toDouble() / displayedH.toDouble())
        }
        val targetW = max(1, (displayedW * scale).roundToInt())
        val targetH = max(1, (displayedH * scale).roundToInt())
        val desiredRawW = if (swapped) targetH else targetW
        val desiredRawH = if (swapped) targetW else targetH

        // Sub-sample while decoding so large photos never allocate a full-size
        // bitmap; then apply orientation and exact target scaling once.
        var sample = 1
        if (desiredRawW > 0 && desiredRawH > 0) {
            while ((srcW / (sample * 2)) >= desiredRawW && (srcH / (sample * 2)) >= desiredRawH) {
                sample *= 2
            }
        }
        // Hard memory budget: never decode more than MAX_DECODED_BYTES of
        // ARGB_8888 pixels, even when the caller asked for no resize. If the
        // budget forces extra sub-sampling the output is clamped to the
        // decoded size below instead of being upscaled back.
        while ((srcW / sample) * (srcH / sample) > MAX_DECODED_PIXELS) {
            sample *= 2
        }
        val decodeOpts = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts)
            ?: throw err("E_PROCESSING_FAILED", "Could not decode image")

        var oriented: Bitmap = decoded
        try {
            val matrix = orientationMatrix(exif.orientation)
            if (matrix != null) {
                val rotated = Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true)
                if (rotated !== decoded) {
                    decoded.recycle()
                    oriented = rotated
                }
            }
            // Never upscale: if the memory budget forced extra sub-sampling
            // the decoded bitmap is already smaller than the requested target.
            val outTargetW = min(targetW.toLong(), oriented.width.toLong()).toInt().coerceAtLeast(1)
            val outTargetH = min(targetH.toLong(), oriented.height.toLong()).toInt().coerceAtLeast(1)
            var scaledBitmap: Bitmap = oriented
            if (oriented.width != outTargetW || oriented.height != outTargetH) {
                val created = Bitmap.createScaledBitmap(oriented, outTargetW, outTargetH, true)
                if (created !== oriented) {
                    oriented.recycle()
                }
                scaledBitmap = created
                oriented = created
            }

            val outIsPng = options.format == NativeOutputFormat.PNG ||
                (options.format == NativeOutputFormat.ORIGINAL && sourceMime.lowercase() == "image/png")
            val outExt = if (outIsPng) "png" else "jpg"
            val outMime = if (outIsPng) "image/png" else "image/jpeg"
            val dest = uniqueFile(context, outExt)
            val quality = (options.quality * 100.0).roundToInt().coerceIn(0, 100)
            val ok = FileOutputStream(dest).use { output ->
                if (outIsPng) {
                    scaledBitmap.compress(Bitmap.CompressFormat.PNG, 100, output)
                } else {
                    scaledBitmap.compress(Bitmap.CompressFormat.JPEG, quality, output)
                }
            }
            if (!ok) {
                dest.delete()
                throw err("E_PROCESSING_FAILED", "Could not encode image")
            }
            val outW = scaledBitmap.width.toLong()
            val outH = scaledBitmap.height.toLong()
            return PickedMedia(
                path = dest.absolutePath,
                uri = Uri.fromFile(dest).toString(),
                kind = NativeMediaKind.IMAGE,
                mimeType = outMime,
                width = outW,
                height = outH,
                fileSize = dest.length(),
                fileName = dest.name,
                durationMs = 0,
                assetId = "",
                exifJson = exif.json,
            )
        } finally {
            if (!oriented.isRecycled) oriented.recycle()
            if (decoded !== oriented && !decoded.isRecycled) decoded.recycle()
        }
    }

    // MARK: - Public entry points

    fun processEncodedImage(
        context: Context,
        bytes: ByteArray,
        fileExtension: String,
        options: NativePickerOptions,
    ): PickedMedia {
        val ext = normalizeExt(fileExtension)
        return processImageBytes(context, bytes, ext, mimeFromExt(ext), options)
    }

    fun processFile(context: Context, path: String, options: NativePickerOptions): PickedMedia {
        val file = File(path)
        if (!file.exists()) throw err("E_PROCESSING_FAILED", "File not found: $path")
        val ext = file.extension.lowercase()
        if (isVideoExt(ext)) {
            return videoFromFile(context, file, ext, mimeFromExt(ext))
        }
        if (!file.canRead()) throw err("E_PROCESSING_FAILED", "File is not readable: $path")
        val bytes = try {
            file.readBytes()
        } catch (e: Exception) {
            throw err("E_PROCESSING_FAILED", "Could not read file: ${e.message}")
        }
        val mime = mimeFromExt(ext)
        if (ext.isNotEmpty() && isImageExt(ext)) {
            return processImageBytes(context, bytes, ext, mime, options)
        }
        // Sniff unknown extensions through the decoder.
        val opt = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opt)
        if (opt.outWidth <= 0 || opt.outHeight <= 0) {
            throw err("E_UNSUPPORTED_MEDIA", "Unsupported media file: $path")
        }
        return processImageBytes(context, bytes, if (ext.isEmpty()) "jpg" else ext, mime, options)
    }

    fun processUri(context: Context, uri: Uri, options: NativePickerOptions): PickedMedia {
        val name = displayName(context, uri)
        val mime = mimeOf(context, uri, name)
        val nameExt = name?.substringAfterLast('.', "")?.lowercase().orEmpty()
        val isVideo = mime.startsWith("video/") || (mime == "application/octet-stream" && isVideoExt(nameExt))
        if (isVideo) {
            if (!options.allowVideos) {
                throw err("E_UNSUPPORTED_MEDIA", "Picked item is not one of the requested media kinds")
            }
            val ext = when {
                nameExt in videoExtensions -> nameExt
                else -> extFromMime(mime, "mp4")
            }
            // The photo picker hides display names; use the content URI's own
            // last path segment as an extension hint when available.
            val resolvedExt = if (ext in videoExtensions) ext else "mp4"
            val dest = uniqueFile(context, resolvedExt)
            try {
                copyUriToFile(context, uri, dest)
            } catch (e: Exception) {
                dest.delete()
                throw e
            }
            val (w, h, duration) = videoMetadata(dest)
            return PickedMedia(
                path = dest.absolutePath,
                uri = Uri.fromFile(dest).toString(),
                kind = NativeMediaKind.VIDEO,
                mimeType = if (mime.startsWith("video/")) mime else mimeFromExt(resolvedExt),
                width = w,
                height = h,
                fileSize = dest.length(),
                fileName = dest.name,
                durationMs = duration,
                assetId = "",
                exifJson = "",
            )
        }
        if (!options.allowImages) {
            throw err("E_UNSUPPORTED_MEDIA", "Picked item is not one of the requested media kinds")
        }
        val ext = when {
            nameExt.isNotEmpty() && nameExt != "bin" -> normalizeExt(nameExt)
            else -> normalizeExt(extFromMime(mime, "jpg"))
        }
        val bytes = try {
            context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                ?: throw err("E_PROCESSING_FAILED", "Could not open the picked image")
        } catch (e: IllegalStateException) {
            throw e
        } catch (e: Exception) {
            throw err("E_PROCESSING_FAILED", "Could not read the picked image: ${e.message}")
        }
        return processImageBytes(context, bytes, ext, mime, options)
    }

    suspend fun processUris(context: Context, uris: List<Uri>, options: NativePickerOptions): List<PickedMedia> =
        coroutineScope {
            val semaphore = Semaphore(3)
            uris.map { uri ->
                async(Dispatchers.IO) {
                    semaphore.withPermit { processUri(context, uri, options) }
                }
            }.awaitAll()
        }

    // JSON helpers used by the pending-result store.
    fun optionsToJson(options: NativePickerOptions): JSONObject = JSONObject()
        .put("allowImages", options.allowImages)
        .put("allowVideos", options.allowVideos)
        .put("selectionLimit", options.selectionLimit)
        .put("orderedSelection", options.orderedSelection)
        .put("maxWidth", options.maxWidth)
        .put("maxHeight", options.maxHeight)
        .put("quality", options.quality)
        .put("format", options.format.name)
        .put("includeExif", options.includeExif)

    fun optionsFromJson(json: JSONObject): NativePickerOptions = NativePickerOptions(
        allowImages = json.optBoolean("allowImages", true),
        allowVideos = json.optBoolean("allowVideos", false),
        selectionLimit = json.optLong("selectionLimit", 1),
        orderedSelection = json.optBoolean("orderedSelection", false),
        maxWidth = json.optLong("maxWidth", 0),
        maxHeight = json.optLong("maxHeight", 0),
        quality = json.optDouble("quality", 0.8),
        format = try {
            NativeOutputFormat.valueOf(json.optString("format", "ORIGINAL"))
        } catch (_: Exception) {
            NativeOutputFormat.ORIGINAL
        },
        includeExif = json.optBoolean("includeExif", false),
    )

    fun pickedToJson(media: PickedMedia): JSONObject = JSONObject()
        .put("path", media.path)
        .put("uri", media.uri)
        .put("kind", media.kind.name)
        .put("mimeType", media.mimeType)
        .put("width", media.width)
        .put("height", media.height)
        .put("fileSize", media.fileSize)
        .put("fileName", media.fileName)
        .put("durationMs", media.durationMs)
        .put("assetId", media.assetId)
        .put("exifJson", media.exifJson)

    fun pickedFromJson(json: JSONObject): PickedMedia = PickedMedia(
        path = json.optString("path"),
        uri = json.optString("uri"),
        kind = if (json.optString("kind") == "VIDEO") NativeMediaKind.VIDEO else NativeMediaKind.IMAGE,
        mimeType = json.optString("mimeType"),
        width = json.optLong("width"),
        height = json.optLong("height"),
        fileSize = json.optLong("fileSize"),
        fileName = json.optString("fileName"),
        durationMs = json.optLong("durationMs"),
        assetId = json.optString("assetId"),
        exifJson = json.optString("exifJson"),
    )

    fun listToJson(items: List<PickedMedia>): String {
        val array = JSONArray()
        for (item in items) array.put(pickedToJson(item))
        return array.toString()
    }

    fun listFromJson(raw: String): List<PickedMedia> {
        val array = JSONArray(raw)
        val out = ArrayList<PickedMedia>(array.length())
        for (i in 0 until array.length()) out.add(pickedFromJson(array.getJSONObject(i)))
        return out
    }
}
