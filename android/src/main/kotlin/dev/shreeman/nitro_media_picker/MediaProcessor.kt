package dev.shreeman.nitro_media_picker

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.os.Build
import android.os.Environment
import android.net.Uri
import android.provider.MediaStore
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
import java.nio.ByteBuffer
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

    /**
     * Prunes cached files: first those older than [maxAgeMs], then the oldest
     * remaining files until the cache is at most [maxBytes] bytes. A limit of
     * 0 means "no limit". Returns (removedFiles, freedBytes).
     */
    fun pruneCache(context: Context, maxAgeMs: Long, maxBytes: Long): Pair<Long, Long> {
        val dir = File(context.cacheDir, "nitro_media_picker")
        if (!dir.exists()) return 0L to 0L
        val files = dir.listFiles()?.filter { it.isFile } ?: return 0L to 0L
        val now = System.currentTimeMillis()
        var removed = 0L
        var freed = 0L
        val remaining = ArrayList<File>()
        for (file in files) {
            val expired = maxAgeMs > 0 && now - file.lastModified() > maxAgeMs
            if (expired) {
                val size = file.length()
                if (file.delete()) {
                    removed++
                    freed += size
                }
            } else {
                remaining.add(file)
            }
        }
        // -1 means no byte limit; 0 removes everything.
        if (maxBytes >= 0) {
            remaining.sortBy { it.lastModified() }
            var total = remaining.sumOf { it.length() }
            for (file in remaining) {
                if (total <= maxBytes) break
                val size = file.length()
                if (file.delete()) {
                    removed++
                    freed += size
                    total -= size
                }
            }
        }
        return removed to freed
    }

    /** Copies [path] into MediaStore Pictures/Videos. */
    fun saveToGallery(context: Context, path: String): Boolean {
        val file = File(path)
        if (!file.exists()) throw err("E_PROCESSING_FAILED", "File not found: $path")
        val ext = file.extension.lowercase()
        val isVideo = isVideoExt(ext)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            context.checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            throw err("E_PERMISSION_DENIED", "WRITE_EXTERNAL_STORAGE is required to save to the gallery below Android 10")
        }
        val resolver = context.contentResolver
        val fallbackExt = if (isVideo) "mp4" else "jpg"
        val outExt = ext.ifEmpty { fallbackExt }
        var mime = mimeFromExt(outExt)
        if (mime == "application/octet-stream") mime = if (isVideo) "video/mp4" else "image/jpeg"
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, "nitro_media_picker_${System.currentTimeMillis()}.$outExt")
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES,
                )
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
        }
        val collection = if (isVideo) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val uri = resolver.insert(collection, values)
            ?: throw err("E_PROCESSING_FAILED", "Could not create a gallery entry")
        try {
            val stream = resolver.openOutputStream(uri)
                ?: throw err("E_PROCESSING_FAILED", "Could not open the gallery output stream")
            stream.use { out ->
                FileInputStream(file).use { input -> input.copyTo(out) }
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                resolver.update(uri, done, null, null)
            }
            return true
        } catch (e: Exception) {
            try {
                resolver.delete(uri, null, null)
            } catch (_: Exception) {
            }
            if (e is IllegalStateException) throw e
            throw err("E_PROCESSING_FAILED", "Could not save to gallery: ${e.message}")
        }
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

    private fun videoFromFile(
        context: Context,
        source: File,
        ext: String,
        mime: String,
        maxDurationMs: Long = 0L,
    ): PickedMedia {
        val dest = uniqueFile(context, ext)
        try {
            copyFileKernel(source, dest)
        } catch (e: Exception) {
            dest.delete()
            throw err("E_PROCESSING_FAILED", "Could not copy video: ${e.message}")
        }
        return finalizeVideo(context, dest, mime, maxDurationMs)
    }

    /**
     * Applies an optional duration limit to a video already copied into the
     * cache folder and builds the result. Trimming remuxes samples without
     * re-encoding (MediaExtractor + MediaMuxer), cutting on a video keyframe
     * so the result starts cleanly.
     */
    private fun finalizeVideo(
        context: Context,
        source: File,
        mime: String,
        maxDurationMs: Long,
        assetId: String = "",
    ): PickedMedia {
        var out = source
        if (maxDurationMs > 0) {
            val (_, _, duration) = videoMetadata(out)
            if (duration > maxDurationMs) {
                val trimmed = trimVideo(context, out, maxDurationMs)
                out.delete()
                out = trimmed
            }
        }
        val (w, h, duration) = videoMetadata(out)
        return PickedMedia(
            path = out.absolutePath,
            uri = Uri.fromFile(out).toString(),
            kind = NativeMediaKind.VIDEO,
            mimeType = mime,
            width = w,
            height = h,
            fileSize = out.length(),
            fileName = out.name,
            durationMs = duration,
            assetId = assetId,
            exifJson = "",
        )
    }

    /** Remuxes [source] up to [maxDurationMs]; returns a new cache file. */
    private fun trimVideo(context: Context, source: File, maxDurationMs: Long): File {
        val extension = source.extension.ifEmpty { "mp4" }
        val dest = uniqueFile(context, extension)
        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        try {
            extractor.setDataSource(source.absolutePath)
            val trackCount = extractor.trackCount
            val formatByTrack = HashMap<Int, MediaFormat>()
            var rotation = 0
            for (i in 0 until trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (!mime.startsWith("video/") && !mime.startsWith("audio/")) continue
                if (mime.startsWith("video/") && format.containsKey(MediaFormat.KEY_ROTATION)) {
                    rotation = format.getInteger(MediaFormat.KEY_ROTATION)
                }
                formatByTrack[i] = format
            }
            if (formatByTrack.isEmpty()) {
                throw err("E_PROCESSING_FAILED", "Video has no decodable tracks")
            }
            // First pass: find the last video keyframe at or before the limit
            // so the cut lands on a clean GOP boundary. Fall back to the raw
            // limit when only the first keyframe (time 0) is inside it.
            val limitUs = maxDurationMs * 1000L
            var keyframeCutUs = -1L
            var firstSampleUs = -1L
            for (i in formatByTrack.keys) {
                extractor.unselectTrack(i)
            }
            for (i in formatByTrack.keys) extractor.selectTrack(i)
            while (true) {
                val track = extractor.sampleTrackIndex
                if (track < 0) break
                val timeUs = extractor.sampleTime
                if (timeUs < 0 || timeUs > limitUs) break
                if (firstSampleUs < 0) firstSampleUs = timeUs
                if (formatByTrack[track]?.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true &&
                    (extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0
                ) {
                    keyframeCutUs = timeUs
                }
                if (!extractor.advance()) break
            }
            val cutUs = if (keyframeCutUs > (firstSampleUs.coerceAtLeast(0))) keyframeCutUs else limitUs
            // Second pass: copy samples up to the cut point.
            extractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            val mux = MediaMuxer(dest.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = mux
            val muxTrackBySource = HashMap<Int, Int>()
            for ((sourceTrack, format) in formatByTrack) {
                muxTrackBySource[sourceTrack] = mux.addTrack(format)
            }
            if (rotation != 0) mux.setOrientationHint(rotation)
            mux.start()
            val buffer = ByteBuffer.allocate(1024 * 1024)
            val info = android.media.MediaCodec.BufferInfo()
            while (true) {
                val track = extractor.sampleTrackIndex
                if (track < 0) break
                val timeUs = extractor.sampleTime
                if (timeUs < 0 || timeUs >= cutUs) break
                val size = extractor.readSampleData(buffer, 0)
                if (size < 0) break
                val muxTrack = muxTrackBySource[track]
                if (muxTrack != null) {
                    info.offset = 0
                    info.size = size
                    info.presentationTimeUs = timeUs
                    info.flags = extractor.sampleFlags
                    mux.writeSampleData(muxTrack, buffer, info)
                }
                if (!extractor.advance()) break
            }
            mux.stop()
            muxer = null
            mux.release()
            if (!dest.exists() || dest.length() == 0L) {
                throw err("E_PROCESSING_FAILED", "Could not trim video")
            }
            return dest
        } catch (e: IllegalStateException) {
            dest.delete()
            throw e
        } catch (e: Exception) {
            dest.delete()
            throw err("E_PROCESSING_FAILED", "Could not trim video: ${e.message}")
        } finally {
            try {
                muxer?.release()
            } catch (_: Exception) {
            }
            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }
    }

    /** Extracts a JPEG frame from a video file for thumbnails. */
    fun videoThumbnail(context: Context, path: String, timeMs: Long, maxDimension: Long): PickedMedia {
        val file = File(path)
        if (!file.exists()) throw err("E_PROCESSING_FAILED", "File not found: $path")
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(file.absolutePath)
            val duration = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            val clampedMs = if (duration > 0) min(timeMs.coerceAtLeast(0), max(0L, duration - 1)) else timeMs.coerceAtLeast(0)
            val frame = retriever.getFrameAtTime(clampedMs * 1000L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                ?: throw err("E_PROCESSING_FAILED", "Could not extract a video frame")
            val srcW = frame.width
            val srcH = frame.height
            if (srcW <= 0 || srcH <= 0) {
                frame.recycle()
                throw err("E_PROCESSING_FAILED", "Video frame has invalid dimensions")
            }
            val maxDim = max(1L, maxDimension)
            val scale = min(1.0, maxDim.toDouble() / max(srcW, srcH).toDouble())
            val tw = max(1, (srcW * scale).roundToInt())
            val th = max(1, (srcH * scale).roundToInt())
            val scaled = if (tw != srcW || th != srcH) Bitmap.createScaledBitmap(frame, tw, th, true) else frame
            val dest = uniqueFile(context, "jpg")
            val ok = try {
                FileOutputStream(dest).use { scaled.compress(Bitmap.CompressFormat.JPEG, 80, it) }
            } finally {
                if (scaled !== frame) scaled.recycle()
                frame.recycle()
            }
            if (!ok) {
                dest.delete()
                throw err("E_PROCESSING_FAILED", "Could not encode video thumbnail")
            }
            return PickedMedia(
                path = dest.absolutePath,
                uri = Uri.fromFile(dest).toString(),
                kind = NativeMediaKind.IMAGE,
                mimeType = "image/jpeg",
                width = tw.toLong(),
                height = th.toLong(),
                fileSize = dest.length(),
                fileName = dest.name,
                durationMs = 0,
                assetId = "",
                exifJson = "",
            )
        } catch (e: IllegalStateException) {
            throw e
        } catch (e: Exception) {
            throw err("E_PROCESSING_FAILED", "Could not create video thumbnail: ${e.message}")
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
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
        val widthAttr = exif.getAttribute(ExifInterface.TAG_IMAGE_WIDTH)?.toLongOrNull()
        if (widthAttr != null && widthAttr > 0) map["ImageWidth"] = widthAttr.toString()
        val heightAttr = exif.getAttribute(ExifInterface.TAG_IMAGE_LENGTH)?.toLongOrNull()
        if (heightAttr != null && heightAttr > 0) map["ImageHeight"] = heightAttr.toString()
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

    /** Detects multi-frame GIF, APNG, and animated WebP sources. */
    private fun isAnimatedImage(bytes: ByteArray, ext: String): Boolean {
        when (ext.lowercase()) {
            "gif" -> {
                if (bytes.size < 13) return false
                var offset = 13
                if ((bytes[10].toInt() and 0x80) != 0) {
                    offset += 3 * (1 shl ((bytes[10].toInt() and 0x07) + 1))
                }
                var frames = 0
                while (offset < bytes.size) {
                    val block = bytes[offset++].toInt() and 0xFF
                    if (block == 0x3B) break
                    if (block == 0x21) {
                        if (offset >= bytes.size) break
                        offset += 1
                        while (offset < bytes.size) {
                            val size = bytes[offset++].toInt() and 0xFF
                            if (size == 0) break
                            offset += size
                        }
                    } else if (block == 0x2C) {
                        frames += 1
                        if (frames > 1) return true
                        if (offset + 9 > bytes.size) break
                        val flags = bytes[offset + 8].toInt() and 0xFF
                        offset += 9
                        if ((flags and 0x80) != 0) {
                            offset += 3 * (1 shl ((flags and 0x07) + 1))
                        }
                        offset += 1
                        while (offset < bytes.size) {
                            val size = bytes[offset++].toInt() and 0xFF
                            if (size == 0) break
                            offset += size
                        }
                    } else break
                }
                return false
            }
            "png" -> {
                for (i in 0 until bytes.size - 4) {
                    if (bytes[i] == 0x61.toByte() && bytes[i + 1] == 0x63.toByte() &&
                        bytes[i + 2] == 0x54.toByte() && bytes[i + 3] == 0x4C.toByte()
                    ) return true
                }
                return false
            }
            "webp" -> {
                if (bytes.size >= 21 &&
                    bytes[12] == 0x56.toByte() && bytes[13] == 0x50.toByte() &&
                    bytes[14] == 0x38.toByte() && bytes[15] == 0x58.toByte()
                ) {
                    return (bytes[20].toInt() and 0x02) != 0
                }
                for (i in 12 until bytes.size - 4) {
                    if (bytes[i] == 0x41.toByte() && bytes[i + 1] == 0x4E.toByte() &&
                        bytes[i + 2] == 0x49.toByte() && bytes[i + 3] == 0x4D.toByte()
                    ) return true
                }
                return false
            }
            else -> return false
        }
    }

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

        val hasCrop = options.hasCrop
        val hasAspect = options.aspectRatio > 0.0
        val noResize = options.maxWidth <= 0 && options.maxHeight <= 0
        val cover =
            options.fitMode == 1L && options.maxWidth > 0 && options.maxHeight > 0
        val hasTransform = !noResize || hasCrop || hasAspect || cover
        val reencode =
            options.format != NativeOutputFormat.ORIGINAL ||
                hasTransform ||
                options.stripMetadata
        if (options.preserveAnimation && reencode && isAnimatedImage(bytes, ext)) {
            throw err(
                "E_UNSUPPORTED_OPERATION",
                "Animated images cannot be transformed while preserveAnimation is true; set preserveAnimation: false to flatten the animation",
            )
        }
        if (!reencode) {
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

        // Normalized crop rectangle in displayed (orientation-applied) space.
        var cropLeft = 0.0
        var cropTop = 0.0
        var cropRight = 1.0
        var cropBottom = 1.0
        if (hasCrop) {
            cropLeft = options.cropLeft.coerceIn(0.0, 1.0)
            cropTop = options.cropTop.coerceIn(0.0, 1.0)
            cropRight = options.cropRight.coerceIn(0.0, 1.0)
            cropBottom = options.cropBottom.coerceIn(0.0, 1.0)
        }
        fun centerCropToRatio(ratio: Double) {
            val w = cropRight - cropLeft
            val h = cropBottom - cropTop
            if (w <= 0.0 || h <= 0.0 || ratio <= 0.0) return
            val current = (w * displayedW) / (h * displayedH)
            if (current > ratio) {
                val newW = h * displayedH * ratio / displayedW
                val dx = (w - newW) / 2.0
                cropLeft += dx
                cropRight -= dx
            } else if (current < ratio) {
                val newH = w * displayedW / ratio / displayedH
                val dy = (h - newH) / 2.0
                cropTop += dy
                cropBottom -= dy
            }
        }
        if (hasAspect) centerCropToRatio(options.aspectRatio)
        if (cover) centerCropToRatio(options.maxWidth.toDouble() / options.maxHeight.toDouble())

        val cropPxW = ((cropRight - cropLeft) * displayedW).coerceAtLeast(1.0)
        val cropPxH = ((cropBottom - cropTop) * displayedH).coerceAtLeast(1.0)
        var scale = 1.0
        if (cover) {
            scale = max(
                options.maxWidth.toDouble() / cropPxW,
                options.maxHeight.toDouble() / cropPxH,
            )
        } else {
            if (options.maxWidth > 0 && cropPxW > options.maxWidth) {
                scale = min(scale, options.maxWidth.toDouble() / cropPxW)
            }
            if (options.maxHeight > 0 && cropPxH > options.maxHeight) {
                scale = min(scale, options.maxHeight.toDouble() / cropPxH)
            }
        }
        if (scale > 1.0) scale = 1.0
        val targetW = max(1, (cropPxW * scale).roundToInt())
        val targetH = max(1, (cropPxH * scale).roundToInt())
        val rawScale = targetW.toDouble() / cropPxW
        val desiredRawDisplayW = (displayedW * rawScale).roundToInt().coerceAtLeast(targetW)
        val desiredRawDisplayH = (displayedH * rawScale).roundToInt().coerceAtLeast(targetH)
        val desiredRawW = if (swapped) desiredRawDisplayH else desiredRawDisplayW
        val desiredRawH = if (swapped) desiredRawDisplayW else desiredRawDisplayH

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
            // Apply the normalized crop rectangle to the decoded bitmap.
            var cropped: Bitmap = oriented
            val decW = oriented.width.toLong()
            val decH = oriented.height.toLong()
            val cx = (cropLeft * decW).roundToInt().coerceIn(0, (decW - 1).toInt())
            val cy = (cropTop * decH).roundToInt().coerceIn(0, (decH - 1).toInt())
            val ex = (cropRight * decW).roundToInt().coerceIn(cx + 1, decW.toInt())
            val ey = (cropBottom * decH).roundToInt().coerceIn(cy + 1, decH.toInt())
            val cw = ex - cx
            val ch = ey - cy
            if (cx != 0 || cy != 0 || cw != decW.toInt() || ch != decH.toInt()) {
                val sub = Bitmap.createBitmap(oriented, cx, cy, cw, ch)
                if (sub !== oriented) {
                    oriented.recycle()
                    oriented = sub
                    cropped = sub
                }
            }
            // Never upscale: if the memory budget forced extra sub-sampling
            // the decoded bitmap is already smaller than the requested target.
            val outTargetW = min(targetW.toLong(), cropped.width.toLong()).toInt().coerceAtLeast(1)
            val outTargetH = min(targetH.toLong(), cropped.height.toLong()).toInt().coerceAtLeast(1)
            var scaledBitmap: Bitmap = cropped
            if (cropped.width != outTargetW || cropped.height != outTargetH) {
                val created = Bitmap.createScaledBitmap(cropped, outTargetW, outTargetH, true)
                if (created !== cropped) {
                    cropped.recycle()
                }
                scaledBitmap = created
                oriented = created
            }

            if (options.format == NativeOutputFormat.HEIC) {
                throw err("E_UNSUPPORTED_FORMAT", "HEIC output is not supported on Android")
            }
            val outIsPng = options.format == NativeOutputFormat.PNG ||
                (options.format == NativeOutputFormat.ORIGINAL && sourceMime.lowercase() == "image/png")
            val outIsWebp = options.format == NativeOutputFormat.WEBP
            val outExt = when {
                outIsPng -> "png"
                outIsWebp -> "webp"
                else -> "jpg"
            }
            val outMime = when {
                outIsPng -> "image/png"
                outIsWebp -> "image/webp"
                else -> "image/jpeg"
            }
            val dest = uniqueFile(context, outExt)
            val quality = (options.quality * 100.0).roundToInt().coerceIn(0, 100)
            val ok = FileOutputStream(dest).use { output ->
                when {
                    outIsPng -> scaledBitmap.compress(Bitmap.CompressFormat.PNG, 100, output)
                    outIsWebp -> {
                        @Suppress("DEPRECATION")
                        val webpFormat = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            Bitmap.CompressFormat.WEBP_LOSSY
                        } else {
                            Bitmap.CompressFormat.WEBP
                        }
                        scaledBitmap.compress(webpFormat, quality, output)
                    }
                    else -> scaledBitmap.compress(Bitmap.CompressFormat.JPEG, quality, output)
                }
            }
            if (!ok) {
                dest.delete()
                throw err("E_PROCESSING_FAILED", "Could not encode image")
            }
            val outW = scaledBitmap.width.toLong()
            val outH = scaledBitmap.height.toLong()
            if (options.includeExif && !options.stripMetadata && !outIsPng && !outIsWebp) {
                try {
                    copyExifToJpeg(bytes, dest, outW, outH)
                } catch (_: Exception) {
                    // Metadata writing is best effort; the image itself is valid.
                }
            }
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

    private val exifWriteTags = arrayOf(
        ExifInterface.TAG_MAKE,
        ExifInterface.TAG_MODEL,
        ExifInterface.TAG_DATETIME,
        ExifInterface.TAG_DATETIME_ORIGINAL,
        ExifInterface.TAG_F_NUMBER,
        ExifInterface.TAG_EXPOSURE_TIME,
        ExifInterface.TAG_FOCAL_LENGTH,
        "ISOSpeedRatings",
        ExifInterface.TAG_GPS_LATITUDE,
        ExifInterface.TAG_GPS_LATITUDE_REF,
        ExifInterface.TAG_GPS_LONGITUDE,
        ExifInterface.TAG_GPS_LONGITUDE_REF,
        ExifInterface.TAG_GPS_ALTITUDE,
        ExifInterface.TAG_GPS_ALTITUDE_REF,
        ExifInterface.TAG_GPS_DATESTAMP,
        ExifInterface.TAG_GPS_TIMESTAMP,
    )

    /** Copies source EXIF tags onto a re-encoded JPEG, upright and resized. */
    private fun copyExifToJpeg(sourceBytes: ByteArray, dest: File, width: Long, height: Long) {
        val src = ExifInterface(ByteArrayInputStream(sourceBytes))
        val dst = ExifInterface(dest.absolutePath)
        for (tag in exifWriteTags) {
            val value = src.getAttribute(tag) ?: continue
            dst.setAttribute(tag, value)
        }
        dst.setAttribute(ExifInterface.TAG_PIXEL_X_DIMENSION, width.toString())
        dst.setAttribute(ExifInterface.TAG_PIXEL_Y_DIMENSION, height.toString())
        dst.setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL.toString())
        dst.saveAttributes()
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
            return videoFromFile(context, file, ext, mimeFromExt(ext), options.maxVideoDurationMs)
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
            return finalizeVideo(
                context,
                dest,
                if (mime.startsWith("video/")) mime else mimeFromExt(resolvedExt),
                options.maxVideoDurationMs,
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

    suspend fun processUris(
        context: Context,
        uris: List<Uri>,
        options: NativePickerOptions,
        onProgress: ((Int, Int) -> Unit)? = null,
        onAsset: ((PickedMedia) -> Unit)? = null,
    ): List<PickedMedia> =
        coroutineScope {
            val semaphore = Semaphore(3)
            val done = java.util.concurrent.atomic.AtomicInteger(0)
            uris.map { uri ->
                async(Dispatchers.IO) {
                    semaphore.withPermit {
                        val media = processUri(context, uri, options)
                        onAsset?.invoke(media)
                        onProgress?.invoke(done.incrementAndGet(), uris.size)
                        media
                    }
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
        .put("maxVideoDurationMs", options.maxVideoDurationMs)
        .put("fitMode", options.fitMode)
        .put("aspectRatio", options.aspectRatio)
        .put("hasCrop", options.hasCrop)
        .put("cropLeft", options.cropLeft)
        .put("cropTop", options.cropTop)
        .put("cropRight", options.cropRight)
        .put("cropBottom", options.cropBottom)
        .put("stripMetadata", options.stripMetadata)
        .put("preserveAnimation", options.preserveAnimation)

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
        maxVideoDurationMs = json.optLong("maxVideoDurationMs", 0),
        fitMode = json.optLong("fitMode", 0),
        aspectRatio = json.optDouble("aspectRatio", 0.0),
        hasCrop = json.optBoolean("hasCrop", false),
        cropLeft = json.optDouble("cropLeft", 0.0),
        cropTop = json.optDouble("cropTop", 0.0),
        cropRight = json.optDouble("cropRight", 1.0),
        cropBottom = json.optDouble("cropBottom", 1.0),
        stripMetadata = json.optBoolean("stripMetadata", false),
        preserveAnimation = json.optBoolean("preserveAnimation", true),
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
