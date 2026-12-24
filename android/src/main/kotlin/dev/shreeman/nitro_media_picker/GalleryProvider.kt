package dev.shreeman.nitro_media_picker

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import nitro.nitro_media_picker_module.NativeGalleryAlbum
import nitro.nitro_media_picker_module.NativeGalleryAsset
import nitro.nitro_media_picker_module.NativeGalleryPermission
import nitro.nitro_media_picker_module.NativeMediaKind
import nitro.nitro_media_picker_module.PickedMedia
import java.io.File
import java.io.FileOutputStream
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Permission-gated Android MediaStore gallery layer for a custom picker UI.
 * The system picker in NitroMediaPickerImpl stays independent of these
 * permissions.
 */
internal object GalleryProvider {
    private const val PREFS = "nitro_media_picker_state"
    private const val KEY_REQUESTED = "gallery_permission_requested"
    private const val VISUAL_USER_SELECTED =
        "android.permission.READ_MEDIA_VISUAL_USER_SELECTED"

    private fun err(code: String, message: String): IllegalStateException =
        IllegalStateException("$code: $message")

    private fun granted(context: Context, permission: String): Boolean =
        context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun wasRequested(context: Context): Boolean = try {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getBoolean(KEY_REQUESTED, false)
    } catch (_: Exception) {
        false
    }

    fun markRequested(context: Context) {
        try {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_REQUESTED, true).apply()
        } catch (_: Exception) {
        }
    }

    fun requiredPermissions(): List<String> = when {
        Build.VERSION.SDK_INT >= 33 -> listOf(
            Manifest.permission.READ_MEDIA_IMAGES,
            Manifest.permission.READ_MEDIA_VIDEO,
        )
        else -> listOf(Manifest.permission.READ_EXTERNAL_STORAGE)
    }

    private fun declared(context: Context, permission: String): Boolean = try {
        val info = context.packageManager.getPackageInfo(
            context.packageName,
            PackageManager.GET_PERMISSIONS,
        )
        info.requestedPermissions?.contains(permission) == true
    } catch (_: Exception) {
        false
    }

    fun missingDeclarations(context: Context): List<String> =
        requiredPermissions().filter { !declared(context, it) }

    fun permissionsToRequest(context: Context): Array<String> {
        val needed = ArrayList<String>()
        if (Build.VERSION.SDK_INT >= 33) {
            needed.add(Manifest.permission.READ_MEDIA_IMAGES)
            needed.add(Manifest.permission.READ_MEDIA_VIDEO)
            if (Build.VERSION.SDK_INT >= 34 && declared(context, VISUAL_USER_SELECTED)) {
                needed.add(VISUAL_USER_SELECTED)
            }
        } else {
            needed.add(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
        return needed.filter { !granted(context, it) }.toTypedArray()
    }

    fun permissionStatus(context: Context): NativeGalleryPermission {
        if (Build.VERSION.SDK_INT >= 33) {
            val images = granted(context, Manifest.permission.READ_MEDIA_IMAGES)
            val videos = granted(context, Manifest.permission.READ_MEDIA_VIDEO)
            val visual =
                Build.VERSION.SDK_INT >= 34 &&
                    granted(context, VISUAL_USER_SELECTED)
            if (images && videos) return NativeGalleryPermission.GRANTED
            if (visual || images || videos) return NativeGalleryPermission.LIMITED
            return if (wasRequested(context)) {
                NativeGalleryPermission.DENIED
            } else {
                NativeGalleryPermission.NOTDETERMINED
            }
        }
        if (granted(context, Manifest.permission.READ_EXTERNAL_STORAGE)) {
            return NativeGalleryPermission.GRANTED
        }
        return if (wasRequested(context)) {
            NativeGalleryPermission.DENIED
        } else {
            NativeGalleryPermission.NOTDETERMINED
        }
    }

    fun enforceAccess(context: Context) {
        when (permissionStatus(context)) {
            NativeGalleryPermission.GRANTED,
            NativeGalleryPermission.LIMITED -> return
            NativeGalleryPermission.NOTDETERMINED -> throw err(
                "E_GALLERY_PERMISSION_REQUIRED",
                "Photo library permission is required; call galleryPermission(request: true)",
            )
            NativeGalleryPermission.DENIED -> throw err(
                "E_GALLERY_PERMISSION_DENIED",
                "Photo library permission was denied",
            )
            NativeGalleryPermission.RESTRICTED -> throw err(
                "E_GALLERY_PERMISSION_RESTRICTED",
                "Photo library access is restricted on this device",
            )
        }
    }

    private data class Row(
        val asset: NativeGalleryAsset,
        val bucketId: String,
        val bucketName: String,
        val sortKey: Long,
        val numericId: Long,
    )

    private fun queryRows(
        context: Context,
        video: Boolean,
        bucketId: String? = null,
    ): List<Row> {
        val collection =
            if (video) {
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            } else {
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            }
        val projection = if (video) {
            arrayOf(
                MediaStore.Video.Media._ID,
                MediaStore.Video.Media.DISPLAY_NAME,
                "width",
                "height",
                "duration",
                MediaStore.Video.Media.DATE_ADDED,
                "datetaken",
                MediaStore.Video.Media.SIZE,
                MediaStore.Video.Media.MIME_TYPE,
                "bucket_id",
                "bucket_display_name",
            )
        } else {
            arrayOf(
                MediaStore.Images.Media._ID,
                MediaStore.Images.Media.DISPLAY_NAME,
                "width",
                "height",
                MediaStore.Images.Media.DATE_ADDED,
                "datetaken",
                MediaStore.Images.Media.SIZE,
                MediaStore.Images.Media.MIME_TYPE,
                "bucket_id",
                "bucket_display_name",
            )
        }
        val selection = if (bucketId != null) "bucket_id = ?" else null
        val selectionArgs = if (bucketId != null) arrayOf(bucketId) else null
        val sortOrder = "${MediaStore.MediaColumns.DATE_ADDED} DESC, ${MediaStore.MediaColumns._ID} DESC"
        val rows = ArrayList<Row>()
        try {
            context.contentResolver.query(
                collection,
                projection,
                selection,
                selectionArgs,
                sortOrder,
            )?.use { cursor ->
                fun index(name: String): Int = cursor.getColumnIndex(name)
                val idIdx = index("_id")
                val displayIdx = index("_display_name")
                val widthIdx = index("width")
                val heightIdx = index("height")
                val durationIdx = if (video) index("duration") else -1
                val addedIdx = index("date_added")
                val takenIdx = index("datetaken")
                val sizeIdx = index("_size")
                val mimeIdx = index("mime_type")
                val bucketIdIdx = index("bucket_id")
                val bucketNameIdx = index("bucket_display_name")
                while (cursor.moveToNext()) {
                    val id = if (idIdx >= 0) cursor.getLong(idIdx) else 0L
                    val display = if (displayIdx >= 0 && !cursor.isNull(displayIdx)) {
                        cursor.getString(displayIdx)
                    } else {
                        ""
                    }
                    val width = if (widthIdx >= 0 && !cursor.isNull(widthIdx)) {
                        cursor.getLong(widthIdx).coerceAtLeast(0L)
                    } else {
                        0L
                    }
                    val height = if (heightIdx >= 0 && !cursor.isNull(heightIdx)) {
                        cursor.getLong(heightIdx).coerceAtLeast(0L)
                    } else {
                        0L
                    }
                    val duration = if (durationIdx >= 0 && !cursor.isNull(durationIdx)) {
                        cursor.getLong(durationIdx).coerceAtLeast(0L)
                    } else {
                        0L
                    }
                    val addedSeconds = if (addedIdx >= 0 && !cursor.isNull(addedIdx)) {
                        cursor.getLong(addedIdx)
                    } else {
                        0L
                    }
                    val takenMs = if (takenIdx >= 0 && !cursor.isNull(takenIdx)) {
                        cursor.getLong(takenIdx)
                    } else {
                        0L
                    }
                    val size = if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                        cursor.getLong(sizeIdx).coerceAtLeast(0L)
                    } else {
                        0L
                    }
                    val mime = if (mimeIdx >= 0 && !cursor.isNull(mimeIdx)) {
                        cursor.getString(mimeIdx)
                    } else {
                        ""
                    }
                    val bucket = if (bucketIdIdx >= 0 && !cursor.isNull(bucketIdIdx)) {
                        cursor.getString(bucketIdIdx)
                    } else {
                        ""
                    }
                    val bucketName = if (bucketNameIdx >= 0 && !cursor.isNull(bucketNameIdx)) {
                        cursor.getString(bucketNameIdx)
                    } else {
                        ""
                    }
                    val createdMs = if (takenMs > 0L) takenMs else addedSeconds * 1000L
                    val uri = ContentUris.withAppendedId(collection, id)
                    val ext = display.substringAfterLast('.', "").lowercase()
                    val resolvedMime = when {
                        mime.isNotEmpty() -> mime
                        ext.isNotEmpty() -> MediaProcessor.mimeFromExt(ext)
                        video -> "video/mp4"
                        else -> "image/jpeg"
                    }.let {
                        if (it == "application/octet-stream") {
                            if (video) "video/mp4" else "image/jpeg"
                        } else {
                            it
                        }
                    }
                    val resolvedName = if (display.isNotEmpty()) {
                        display
                    } else {
                        val fallbackExt = MediaProcessor.extFromMime(resolvedMime, if (video) "mp4" else "jpg")
                        "gallery_${id}.${fallbackExt}"
                    }
                    rows.add(
                        Row(
                            asset = NativeGalleryAsset(
                                id = uri.toString(),
                                kind = if (video) NativeMediaKind.VIDEO else NativeMediaKind.IMAGE,
                                fileName = resolvedName,
                                mimeType = resolvedMime,
                                width = width,
                                height = height,
                                durationMs = duration,
                                sizeBytes = size,
                                createdAtMs = createdMs,
                            ),
                            bucketId = bucket,
                            bucketName = bucketName,
                            sortKey = createdMs,
                            numericId = id,
                        )
                    )
                }
            }
        } catch (_: SecurityException) {
            throw err(
                "E_GALLERY_PERMISSION_REQUIRED",
                "Photo library permission is required to read gallery assets",
            )
        } catch (_: Exception) {
            // Missing columns on older providers return an empty page.
        }
        return rows
    }

    private fun sorted(rows: List<Row>): List<Row> =
        rows.sortedWith(
            compareByDescending<Row> { it.sortKey }.thenByDescending { it.numericId }
        )

    fun albums(context: Context): List<NativeGalleryAlbum> {
        enforceAccess(context)
        val rows = sorted(
            queryRows(context, video = false) + queryRows(context, video = true)
        )
        val out = ArrayList<NativeGalleryAlbum>()
        out.add(
            NativeGalleryAlbum(
                id = "",
                name = "All",
                assetCount = rows.size.toLong(),
                coverAssetId = rows.firstOrNull()?.asset?.id ?: "",
            )
        )
        val byBucket = LinkedHashMap<String, MutableList<Row>>()
        for (row in rows) {
            if (row.bucketId.isEmpty()) continue
            byBucket.getOrPut(row.bucketId) { ArrayList() }.add(row)
        }
        for ((bucketId, items) in byBucket) {
            val cover = items.first()
            val name = items.firstOrNull { it.bucketName.isNotEmpty() }?.bucketName ?: "Album"
            out.add(
                NativeGalleryAlbum(
                    id = bucketId,
                    name = name,
                    assetCount = items.size.toLong(),
                    coverAssetId = cover.asset.id,
                )
            )
        }
        return out
    }

    fun assets(
        context: Context,
        albumId: String,
        offset: Int,
        limit: Int,
        allowImages: Boolean,
        allowVideos: Boolean,
    ): List<NativeGalleryAsset> {
        enforceAccess(context)
        val bucket = albumId.ifEmpty { null }
        val rows = ArrayList<Row>()
        if (allowImages) rows.addAll(queryRows(context, video = false, bucketId = bucket))
        if (allowVideos) rows.addAll(queryRows(context, video = true, bucketId = bucket))
        val ordered = sorted(rows)
        val safeOffset = offset.coerceAtLeast(0)
        if (safeOffset >= ordered.size) return emptyList()
        val safeLimit = limit.coerceAtLeast(1)
        val end = min(ordered.size, safeOffset + safeLimit)
        return ordered.subList(safeOffset, end).map { it.asset }
    }

    private fun loadBitmap(context: Context, uri: Uri, maxDim: Int): Bitmap? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                val thumb = context.contentResolver.loadThumbnail(
                    uri,
                    android.util.Size(maxDim, maxDim),
                    null,
                )
                if (thumb != null) return thumb
            } catch (_: Exception) {
            }
        }
        val mime = try {
            context.contentResolver.getType(uri) ?: ""
        } catch (_: Exception) {
            ""
        }
        val isVideo = uri.toString().contains("/video/") || mime.startsWith("video/")
        if (isVideo) {
            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(context, uri)
                val frame = retriever.getFrameAtTime(
                    0L,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                ) ?: retriever.frameAtTime
                if (frame != null) return frame
            } catch (_: Exception) {
            } finally {
                try {
                    retriever.release()
                } catch (_: Exception) {
                }
            }
        }
        try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            context.contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, bounds)
            }
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
            var sample = 1
            while (bounds.outWidth / (sample * 2) >= maxDim &&
                bounds.outHeight / (sample * 2) >= maxDim
            ) {
                sample *= 2
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            return context.contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, opts)
            }
        } catch (_: Exception) {
            return null
        }
    }

    private fun scaleDown(source: Bitmap, maxDim: Int): Bitmap {
        val longest = max(source.width, source.height)
        if (longest <= maxDim) return source
        val scale = maxDim.toDouble() / longest.toDouble()
        val targetW = max(1, (source.width * scale).roundToInt())
        val targetH = max(1, (source.height * scale).roundToInt())
        val scaled = Bitmap.createScaledBitmap(source, targetW, targetH, true)
        if (scaled !== source) source.recycle()
        return scaled
    }

    fun thumbnail(
        context: Context,
        assetId: String,
        maxDimension: Int,
        quality: Double,
    ): PickedMedia {
        enforceAccess(context)
        val maxDim = max(1, maxDimension)
        val uri = Uri.parse(assetId)
        val bitmap = loadBitmap(context, uri, maxDim)
            ?: throw err(
                "E_GALLERY_ASSET_NOT_FOUND",
                "Could not load thumbnail for gallery asset",
            )
        val scaled = try {
            scaleDown(bitmap, maxDim)
        } catch (e: Exception) {
            bitmap.recycle()
            throw err("E_GALLERY_OPERATION_FAILED", "Could not scale thumbnail: ${e.message}")
        }
        val dest = MediaProcessor.uniqueFile(context, "jpg")
        val qualityInt = (quality.coerceIn(0.0, 1.0) * 100.0).roundToInt().coerceIn(0, 100)
        val outW = scaled.width.toLong()
        val outH = scaled.height.toLong()
        val ok = try {
            FileOutputStream(dest).use { output ->
                scaled.compress(Bitmap.CompressFormat.JPEG, qualityInt, output)
            }
        } catch (e: Exception) {
            dest.delete()
            throw err("E_GALLERY_OPERATION_FAILED", "Could not encode thumbnail: ${e.message}")
        } finally {
            scaled.recycle()
        }
        if (!ok) {
            dest.delete()
            throw err("E_GALLERY_OPERATION_FAILED", "Could not encode thumbnail")
        }
        return PickedMedia(
            path = dest.absolutePath,
            uri = Uri.fromFile(dest).toString(),
            kind = NativeMediaKind.IMAGE,
            mimeType = "image/jpeg",
            width = outW,
            height = outH,
            fileSize = dest.length(),
            fileName = dest.name,
            durationMs = 0,
            assetId = "",
            exifJson = "",
        )
    }

    fun file(
        context: Context,
        assetId: String,
        options: nitro.nitro_media_picker_module.NativePickerOptions,
    ): PickedMedia {
        enforceAccess(context)
        val uri = Uri.parse(assetId)
        return if (uri.scheme == "content" || uri.scheme == "android.resource") {
            MediaProcessor.processUri(context, uri, options)
        } else {
            MediaProcessor.processFile(context, assetId, options)
        }
    }

    fun save(
        context: Context,
        bytes: ByteArray,
        fileExtension: String,
        fileName: String,
        albumName: String,
    ): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            !granted(context, Manifest.permission.WRITE_EXTERNAL_STORAGE)
        ) {
            throw err(
                "E_GALLERY_PERMISSION_DENIED",
                "WRITE_EXTERNAL_STORAGE is required to save media before Android 10",
            )
        }
        val ext = MediaProcessor.normalizeExt(fileExtension)
        val video = MediaProcessor.isVideoExt(ext)
        var mime = MediaProcessor.mimeFromExt(ext)
        if (mime == "application/octet-stream") {
            mime = if (video) "video/mp4" else "image/jpeg"
        }
        val rawName = fileName.trim().ifEmpty {
            "mmp_gallery_${System.currentTimeMillis()}.$ext"
        }
        val displayName = if (rawName.contains('.')) rawName else "$rawName.$ext"
        val safeAlbum = albumName.trim().ifEmpty { "nitro_media_picker" }
            .replace(Regex("[\\\\/:*?\"<>|]"), "_")
        val resolver = context.contentResolver
        val collection =
            if (video) {
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            } else {
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    (if (video) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES) +
                        "/" + safeAlbum,
                )
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(collection, values)
                ?: throw err("E_GALLERY_OPERATION_FAILED", "Could not create gallery entry")
            try {
                resolver.openOutputStream(uri)?.use { it.write(bytes) }
                    ?: throw err("E_GALLERY_OPERATION_FAILED", "Could not open gallery output")
                val done = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                resolver.update(uri, done, null, null)
                return uri.toString()
            } catch (e: Exception) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Exception) {
                }
                if (e is IllegalStateException) throw e
                throw err("E_GALLERY_OPERATION_FAILED", "Could not save to gallery: ${e.message}")
            }
        }
        @Suppress("DEPRECATION")
        val base = Environment.getExternalStoragePublicDirectory(
            if (video) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES,
        )
        val dir = File(base, safeAlbum).apply { mkdirs() }
        val file = File(dir, displayName)
        try {
            file.outputStream().use { it.write(bytes) }
        } catch (e: Exception) {
            throw err("E_GALLERY_OPERATION_FAILED", "Could not write gallery file: ${e.message}")
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.DATA, file.absolutePath)
        }
        val uri = try {
            resolver.insert(collection, values)
        } catch (_: Exception) {
            null
        } ?: Uri.fromFile(file)
        return uri.toString()
    }

    fun delete(context: Context, assetIds: List<String>): List<String> {
        enforceAccess(context)
        val resolver = context.contentResolver
        val deleted = ArrayList<String>()
        for (id in assetIds) {
            if (id.isEmpty()) continue
            try {
                val rows = resolver.delete(Uri.parse(id), null, null)
                if (rows > 0) deleted.add(id)
            } catch (_: SecurityException) {
                // Android 11+ requires user consent for media not owned by the
                // app. Treat undeletable/declined items as not deleted.
            } catch (_: Exception) {
            }
        }
        return deleted
    }
}
