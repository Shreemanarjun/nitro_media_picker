// HybridNitroMediaPicker — Linux C++ implementation (GTK3 + GdkPixbuf).
//
// Picking: GtkFileChooserNative (works with the desktop portal) with image and
// video filters, multi-select honouring selectionLimit.
// Processing: GdkPixbuf decodes, applies EXIF orientation, scales down and
// saves JPEG/PNG (HEIC input is written as JPEG, like Android). Videos are
// copied untouched; basic MP4/MOV metadata (dimensions, duration) is read
// from the ISO BMFF boxes. Camera capture is not implemented on Linux;
// captureMedia reports E_CAMERA_UNAVAILABLE and isCameraAvailable is false.

#include <gtk/gtk.h>
#include <gdk-pixbuf/gdk-pixbuf.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <exception>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "nitro_media_picker.native.g.h"
#include "nitro_media_picker_common.h"

namespace fs = std::filesystem;

namespace {

constexpr char kCameraUnavailable[] =
    "E_CAMERA_UNAVAILABLE: Camera capture is not available on Linux yet; "
    "use pickMedia() to choose an existing photo or video";

int parseOrientation(GdkPixbuf* pixbuf) {
    const gchar* raw = gdk_pixbuf_get_option(pixbuf, "orientation");
    if (raw == nullptr) return 1;
    const int value = std::atoi(raw);
    return (value >= 1 && value <= 8) ? value : 1;
}

std::string buildExifJson(GdkPixbuf* pixbuf, int orientation) {
    const int w = gdk_pixbuf_get_width(pixbuf);
    const int h = gdk_pixbuf_get_height(pixbuf);
    std::string out = "{";
    out += "\"Orientation\":" + std::to_string(orientation);
    out += ",\"PixelWidth\":" + std::to_string(w);
    out += ",\"PixelHeight\":" + std::to_string(h);
    const gchar* keys[] = {"x-dpi", "y-dpi"};
    for (const gchar* key : keys) {
        const gchar* value = gdk_pixbuf_get_option(pixbuf, key);
        if (value == nullptr || *value == '\0') continue;
        out += ",\"";
        out += key;
        out += "\":\"";
        for (const char* p = value; *p; ++p) {
            if (*p == '"' || *p == '\\') out.push_back('\\');
            out += *p;
        }
        out += "\"";
    }
    out += "}";
    return out;
}

GdkPixbuf* applyOrientation(GdkPixbuf* pixbuf, int orientation) {
    GdkPixbuf* current = GDK_PIXBUF(g_object_ref(pixbuf));
    auto replace = [&](GdkPixbuf* next) {
        if (next == nullptr) return;
        if (next != current) {
            g_object_unref(current);
            current = next;
        } else {
            g_object_unref(next);
        }
    };
    switch (orientation) {
        case 2:
            replace(gdk_pixbuf_flip(current, TRUE));
            break;
        case 3:
            replace(gdk_pixbuf_rotate_simple(current, GDK_PIXBUF_ROTATE_UPSIDEDOWN));
            break;
        case 4:
            replace(gdk_pixbuf_flip(current, FALSE));
            break;
        case 5: {
            replace(gdk_pixbuf_rotate_simple(current, GDK_PIXBUF_ROTATE_CLOCKWISE));
            replace(gdk_pixbuf_flip(current, TRUE));
            break;
        }
        case 6:
            replace(gdk_pixbuf_rotate_simple(current, GDK_PIXBUF_ROTATE_CLOCKWISE));
            break;
        case 7: {
            replace(gdk_pixbuf_rotate_simple(current, GDK_PIXBUF_ROTATE_COUNTERCLOCKWISE));
            replace(gdk_pixbuf_flip(current, TRUE));
            break;
        }
        case 8:
            replace(gdk_pixbuf_rotate_simple(current, GDK_PIXBUF_ROTATE_COUNTERCLOCKWISE));
            break;
        default:
            break;
    }
    return current;
}

GdkPixbuf* loadPixbufBytes(const uint8_t* data, size_t size) {
    if (data == nullptr || size == 0) return nullptr;
    GError* error = nullptr;
    GdkPixbufLoader* loader = gdk_pixbuf_loader_new();
    const bool okWrite = gdk_pixbuf_loader_write(loader, data, size, &error);
    const bool okClose = okWrite && gdk_pixbuf_loader_close(loader, &error);
    GdkPixbuf* pixbuf = okClose ? gdk_pixbuf_loader_get_pixbuf(loader) : nullptr;
    if (pixbuf != nullptr) g_object_ref(pixbuf);
    g_object_unref(loader);
    if (error != nullptr) g_error_free(error);
    return pixbuf;
}

PickedMedia processPixbuf(GdkPixbuf* raw,
                          const std::string& sourceExt,
                          const std::string& sourceMime,
                          const fs::path* sourceFile,
                          const std::vector<uint8_t>* sourceBytes,
                          const NativePickerOptions& options) {
    const int orientation = parseOrientation(raw);
    const bool swapped = orientation >= 5 && orientation <= 8;
    const int64_t rawW = gdk_pixbuf_get_width(raw);
    const int64_t rawH = gdk_pixbuf_get_height(raw);
    const int64_t displayedW = swapped ? rawH : rawW;
    const int64_t displayedH = swapped ? rawW : rawH;
    const std::string exifJson = options.includeExif ? buildExifJson(raw, orientation) : "";
    const std::string ext = mmp::normalizeExt(sourceExt);
    const mmp::ImageGeometryPlan geometry = mmp::planImageGeometry(displayedW, displayedH, options);
    const bool needsReencode =
        options.format != NITRO_NITRO_MEDIA_PICKER_NATIVEOUTPUTFORMAT_ORIGINAL ||
        !geometry.fullCrop || geometry.targetW != displayedW || geometry.targetH != displayedH ||
        options.stripMetadata;

    if (!needsReencode) {
        const fs::path dest = mmp::uniqueFile(ext);
        bool wrote = false;
        if (sourceFile != nullptr) {
            wrote = mmp::copyFile(*sourceFile, dest);
        } else if (sourceBytes != nullptr) {
            wrote = mmp::writeFileBytes(dest, sourceBytes->data(), sourceBytes->size());
        }
        if (!wrote) {
            std::error_code ec;
            fs::remove(dest, ec);
            throw std::runtime_error("E_PROCESSING_FAILED: Could not write image");
        }
        const std::string mime = sourceMime.rfind("image/", 0) == 0 ? sourceMime : mmp::mimeForExt(ext);
        return mmp::makePicked(dest, NITRO_NITRO_MEDIA_PICKER_NATIVEMEDIAKIND_IMAGE, mime, displayedW, displayedH, 0, exifJson);
    }

    if (options.preserveAnimation) {
        std::vector<uint8_t> probe;
        const uint8_t* probeData = nullptr;
        size_t probeSize = 0;
        if (sourceBytes != nullptr) {
            probeData = sourceBytes->data();
            probeSize = sourceBytes->size();
        } else if (sourceFile != nullptr && mmp::readFileBytes(*sourceFile, probe)) {
            probeData = probe.data();
            probeSize = probe.size();
        }
        if (mmp::isAnimatedImageData(probeData, probeSize, ext)) {
            throw std::runtime_error(
                "E_UNSUPPORTED_OPERATION: Animated images cannot be transformed while preserveAnimation is true; set preserveAnimation: false to flatten the animation");
        }
    }

    GdkPixbuf* oriented = applyOrientation(raw, orientation);
    if (oriented == nullptr) {
        throw std::runtime_error("E_PROCESSING_FAILED: Could not orient image");
    }
    GdkPixbuf* cropInput = oriented;
    if (!geometry.fullCrop) {
        const int decW = gdk_pixbuf_get_width(oriented);
        const int decH = gdk_pixbuf_get_height(oriented);
        int sx = (int)std::lround(geometry.left * (double)decW);
        int sy = (int)std::lround(geometry.top * (double)decH);
        int ex = (int)std::lround(geometry.right * (double)decW);
        int ey = (int)std::lround(geometry.bottom * (double)decH);
        sx = std::clamp(sx, 0, std::max(0, decW - 1));
        sy = std::clamp(sy, 0, std::max(0, decH - 1));
        ex = std::clamp(ex, sx + 1, decW);
        ey = std::clamp(ey, sy + 1, decH);
        GdkPixbuf* sub = gdk_pixbuf_new_subpixbuf(oriented, sx, sy, ex - sx, ey - sy);
        GdkPixbuf* cropCopy = sub != nullptr ? gdk_pixbuf_copy(sub) : nullptr;
        if (sub != nullptr) g_object_unref(sub);
        g_object_unref(oriented);
        oriented = nullptr;
        if (cropCopy == nullptr) {
            throw std::runtime_error("E_PROCESSING_FAILED: Could not crop image");
        }
        cropInput = cropCopy;
    }
    const int64_t orW = gdk_pixbuf_get_width(cropInput);
    const int64_t orH = gdk_pixbuf_get_height(cropInput);
    const int targetW = (int)std::max<int64_t>(1, std::min<int64_t>(orW, geometry.targetW));
    const int targetH = (int)std::max<int64_t>(1, std::min<int64_t>(orH, geometry.targetH));

    GdkPixbuf* finalPixbuf = nullptr;
    if (targetW != orW || targetH != orH) {
        finalPixbuf = gdk_pixbuf_scale_simple(cropInput, targetW, targetH, GDK_INTERP_BILINEAR);
        g_object_unref(cropInput);
    } else {
        finalPixbuf = cropInput;
    }
    if (finalPixbuf == nullptr) {
        throw std::runtime_error("E_PROCESSING_FAILED: Could not scale image");
    }

    const std::string lowerMime = mmp::lower(sourceMime);
    const bool png = options.format == NITRO_NITRO_MEDIA_PICKER_NATIVEOUTPUTFORMAT_PNG ||
                     (options.format == NITRO_NITRO_MEDIA_PICKER_NATIVEOUTPUTFORMAT_ORIGINAL && lowerMime == "image/png");
    const std::string outExt = png ? "png" : "jpg";
    const fs::path dest = mmp::uniqueFile(outExt);
    GError* error = nullptr;
    gboolean ok;
    if (png) {
        ok = gdk_pixbuf_save(finalPixbuf, dest.c_str(), "png", &error, nullptr);
    } else {
        const int quality = (int)std::lround(std::clamp(options.quality, 0.0, 1.0) * 100.0);
        char qualityStr[16];
        snprintf(qualityStr, sizeof(qualityStr), "%d", quality);
        ok = gdk_pixbuf_save(finalPixbuf, dest.c_str(), "jpeg", &error, "quality", qualityStr, nullptr);
    }
    const int outW = gdk_pixbuf_get_width(finalPixbuf);
    const int outH = gdk_pixbuf_get_height(finalPixbuf);
    g_object_unref(finalPixbuf);
    if (!ok) {
        std::string message = error ? error->message : "unknown encoder error";
        if (error) g_error_free(error);
        std::error_code ec;
        fs::remove(dest, ec);
        throw std::runtime_error("E_PROCESSING_FAILED: Could not encode image: " + message);
    }
    return mmp::makePicked(dest, NITRO_NITRO_MEDIA_PICKER_NATIVEMEDIAKIND_IMAGE, png ? "image/png" : "image/jpeg",
                           outW, outH, 0, exifJson);
}

PickedMedia processImageFile(const fs::path& path, const NativePickerOptions& options) {
    GError* error = nullptr;
    GdkPixbuf* pixbuf = gdk_pixbuf_new_from_file(path.c_str(), &error);
    if (pixbuf == nullptr) {
        std::string message = error ? error->message : "could not decode image";
        if (error) g_error_free(error);
        throw std::runtime_error("E_UNSUPPORTED_MEDIA: Could not decode image: " + message);
    }
    const std::string ext = mmp::extOf(path.u8string());
    const std::string sourceExt = mmp::isImageExt(ext) ? mmp::normalizeExt(ext) : "jpg";
    PickedMedia result;
    try {
        result = processPixbuf(pixbuf, sourceExt, mmp::mimeForExt(sourceExt), &path, nullptr, options);
    } catch (...) {
        g_object_unref(pixbuf);
        throw;
    }
    g_object_unref(pixbuf);
    return result;
}

// ── Minimal ISO BMFF (MP4/MOV) metadata reader ──────────────────────────────

struct Box {
    const uint8_t* data;
    size_t size;
};

uint32_t readU32(const uint8_t* p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}
uint64_t readU64(const uint8_t* p) {
    return ((uint64_t)readU32(p) << 32) | (uint64_t)readU32(p + 4);
}

struct Mp4Info {
    int64_t width = 0;
    int64_t height = 0;
    int64_t durationMs = 0;
};

void parseMoov(const Box& moov, Mp4Info& info);

template <typename Fn>
void forEachBox(const uint8_t* data, size_t size, Fn&& fn) {
    size_t offset = 0;
    while (offset + 8 <= size) {
        uint64_t boxSize = readU32(data + offset);
        const uint8_t* type = data + offset + 4;
        size_t header = 8;
        if (boxSize == 1) {
            if (offset + 16 > size) break;
            boxSize = readU64(data + offset + 8);
            header = 16;
        } else if (boxSize == 0) {
            boxSize = size - offset;
        }
        if (boxSize < header || offset + boxSize > size) break;
        fn(type, Box{data + offset + header, (size_t)boxSize - header});
        offset += (size_t)boxSize;
    }
}

bool typeIs(const uint8_t* type, const char* name) {
    return memcmp(type, name, 4) == 0;
}

void parseTrak(const Box& trak, Mp4Info& info) {
    forEachBox(trak.data, trak.size, [&](const uint8_t* type, const Box& box) {
        if (typeIs(type, "tkhd") && box.size >= 84) {
            // width/height are the last 8 bytes of tkhd (16.16 fixed point).
            const uint32_t w = readU32(box.data + box.size - 8);
            const uint32_t h = readU32(box.data + box.size - 4);
            const int64_t width = (int64_t)(w >> 16);
            const int64_t height = (int64_t)(h >> 16);
            if (width > 0 && height > 0) {
                info.width = width;
                info.height = height;
            }
        }
    });
}

void parseMoov(const Box& moov, Mp4Info& info) {
    forEachBox(moov.data, moov.size, [&](const uint8_t* type, const Box& box) {
        if (typeIs(type, "mvhd") && box.size >= 20) {
            const uint8_t version = box.data[0];
            uint32_t timescale = 0;
            uint64_t duration = 0;
            if (version == 1 && box.size >= 32) {
                timescale = readU32(box.data + 20);
                duration = readU64(box.data + 24);
            } else {
                timescale = readU32(box.data + 12);
                duration = readU32(box.data + 16);
            }
            if (timescale > 0) info.durationMs = (int64_t)((duration * 1000ULL) / timescale);
        } else if (typeIs(type, "trak")) {
            parseTrak(box, info);
        }
    });
}

Mp4Info mp4Info(const fs::path& path) {
    Mp4Info info;
    std::vector<uint8_t> bytes;
    if (!mmp::readFileBytes(path, bytes)) return info;
    forEachBox(bytes.data(), bytes.size(), [&](const uint8_t* type, const Box& box) {
        if (typeIs(type, "moov")) parseMoov(box, info);
    });
    return info;
}

PickedMedia processVideoFile(const fs::path& source) {
    std::string ext = mmp::extOf(source.u8string());
    if (ext.empty() || !mmp::isVideoExt(ext)) ext = "mp4";
    const fs::path dest = mmp::uniqueFile(ext);
    if (!mmp::copyFile(source, dest)) {
        throw std::runtime_error("E_PROCESSING_FAILED: Could not copy video");
    }
    Mp4Info info;
    if (ext == "mp4" || ext == "mov" || ext == "m4v") info = mp4Info(dest);
    return mmp::makePicked(dest, NITRO_NITRO_MEDIA_PICKER_NATIVEMEDIAKIND_VIDEO, mmp::mimeForExt(ext), info.width, info.height,
                           info.durationMs, "");
}

// ── GTK file chooser ────────────────────────────────────────────────────────

struct PickJob {
    NativePickerOptions options;
    NitroError* err;
    int64_t port;
    HybridNitroMediaPicker* owner;
};

void emitProgress(HybridNitroMediaPicker* owner, int64_t stage, int64_t completed = 0, int64_t total = 0) {
    if (owner == nullptr) return;
    NativeProgress p;
    p.stage = stage;
    p.completed = completed;
    p.total = total;
    owner->emit_onProgress(p.toNativeBuffer());
}

void addExtensionPatterns(GtkFileFilter* filter) {
    static const char* kPatterns[] = {
        "*.jpg", "*.jpeg", "*.png", "*.heic", "*.heif", "*.gif", "*.webp", "*.bmp", "*.tif", "*.tiff",
        "*.JPG", "*.JPEG", "*.PNG", "*.HEIC", "*.GIF", "*.WEBP",
        "*.mp4", "*.mov", "*.m4v", "*.webm", "*.avi", "*.mkv", "*.3gp",
        "*.MP4", "*.MOV", "*.M4V", "*.WEBM", "*.AVI", "*.MKV"};
    for (const char* pattern : kPatterns) gtk_file_filter_add_pattern(filter, pattern);
}

void processPickedPaths(std::vector<std::string> paths,
                        NativePickerOptions options,
                        NitroError* err,
                        int64_t port,
                        HybridNitroMediaPicker* owner = nullptr) {
    try {
        std::vector<PickedMedia> results(paths.size());
        std::atomic<size_t> next{0};
        std::atomic<int64_t> done{0};
        std::mutex errorMutex;
        std::exception_ptr firstError;
        auto worker = [&]() {
            for (;;) {
                const size_t index = next.fetch_add(1);
                if (index >= paths.size()) return;
                try {
                    const fs::path path = fs::path(paths[index]);
                    const std::string ext = mmp::extOf(paths[index]);
                    const bool video = mmp::isVideoExt(ext);
                    if (video && !options.allowVideos) {
                        throw std::runtime_error("E_UNSUPPORTED_MEDIA: Picked item is not one of the requested media kinds");
                    }
                    if (!video && !options.allowImages) {
                        throw std::runtime_error("E_UNSUPPORTED_MEDIA: Picked item is not one of the requested media kinds");
                    }
                    results[index] = video ? processVideoFile(path) : processImageFile(path, options);
                    if (owner != nullptr) {
                        PickedMedia live = results[index];
                        owner->emit_onPickedAsset(live.toNativeBuffer());
                    }
                    emitProgress(owner, 1, done.fetch_add(1) + 1, (int64_t)paths.size());
                } catch (...) {
                    std::lock_guard<std::mutex> lock(errorMutex);
                    if (!firstError) firstError = std::current_exception();
                }
            }
        };
        const size_t workerCount = std::min<size_t>(3, paths.size());
        std::vector<std::thread> threads;
        threads.reserve(workerCount);
        for (size_t i = 0; i < workerCount; i++) threads.emplace_back(worker);
        for (auto& t : threads) t.join();
        if (firstError) std::rethrow_exception(firstError);
        emitProgress(owner, 2, (int64_t)results.size(), (int64_t)paths.size());
        mmp::postPickedList(port, results);
    } catch (const std::exception& e) {
        emitProgress(owner, 4);
        mmp::reportException(err, e.what());
        mmp::postNull(port);
    } catch (...) {
        emitProgress(owner, 4);
        mmp::reportError(err, "E_PROCESSING_FAILED", "Unknown error while picking media");
        mmp::postNull(port);
    }
}

gboolean showPickerIdle(gpointer userData) {
    auto* job = static_cast<PickJob*>(userData);
    emitProgress(job->owner, 0);
    const bool allowImages = job->options.allowImages;
    const bool allowVideos = job->options.allowVideos;
    const char* acceptLabel = "_Open";
    const char* title = allowVideos && !allowImages ? "Choose a video"
                        : (allowImages && !allowVideos ? "Choose a photo" : "Choose media");
    GtkFileChooserNative* chooser = gtk_file_chooser_native_new(
        title, nullptr, GTK_FILE_CHOOSER_ACTION_OPEN, acceptLabel, "_Cancel");
    gtk_native_dialog_set_modal(GTK_NATIVE_DIALOG(chooser), TRUE);
    GtkFileChooser* fc = GTK_FILE_CHOOSER(chooser);
    gtk_file_chooser_set_select_multiple(fc, job->options.selectionLimit != 1);
    GtkFileFilter* filter = gtk_file_filter_new();
    if (allowImages && allowVideos) {
        gtk_file_filter_set_name(filter, "Media files");
        addExtensionPatterns(filter);
    } else if (allowVideos) {
        gtk_file_filter_set_name(filter, "Videos");
        addExtensionPatterns(filter);
    } else {
        gtk_file_filter_set_name(filter, "Images");
        gtk_file_filter_add_pixbuf_formats(filter);
        addExtensionPatterns(filter);
    }
    gtk_file_chooser_add_filter(fc, filter);

    std::vector<std::string> paths;
    if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(chooser)) == GTK_RESPONSE_ACCEPT) {
        GSList* files = gtk_file_chooser_get_files(fc);
        for (GSList* item = files; item != nullptr; item = item->next) {
            GFile* file = G_FILE(item->data);
            char* path = g_file_get_path(file);
            if (path != nullptr) {
                paths.emplace_back(path);
                g_free(path);
            }
        }
        g_slist_free_full(files, g_object_unref);
    }
    g_object_unref(chooser);

    if (paths.empty()) {
        emitProgress(job->owner, 3);
        mmp::postPickedList(job->port, {});
        delete job;
        return G_SOURCE_REMOVE;
    }
    if (job->options.selectionLimit > 0 && (int64_t)paths.size() > job->options.selectionLimit) {
        paths.resize((size_t)job->options.selectionLimit);
    }
    NativePickerOptions options = job->options;
    NitroError* err = job->err;
    const int64_t port = job->port;
    HybridNitroMediaPicker* owner = job->owner;
    const int64_t total = (int64_t)paths.size();
    delete job;
    std::thread([paths = std::move(paths), options, err, port, owner, total]() {
        emitProgress(owner, 1, 0, total);
        processPickedPaths(paths, options, err, port, owner);
    }).detach();
    return G_SOURCE_REMOVE;
}

class NitroMediaPickerImpl final : public HybridNitroMediaPicker {
public:
    NitroMediaPickerImpl() = default;

    void capabilities(NitroError*, int64_t dartPort) override {
        mmp::postCapabilities(dartPort, mmp::makeCapabilities(false, false));
    }

    bool hasPendingRequest() override { return false; }

    void pickMedia(NitroCppBuffer optionsBuf, NitroError* err, int64_t dartPort) override {
        auto* job = new PickJob{NativePickerOptions::fromNative(optionsBuf), err, dartPort, this};
        g_idle_add(showPickerIdle, job);
    }

    void captureMedia(NitroCppBuffer, NitroError* err, int64_t dartPort) override {
        emitProgress(this, 0);
        emitProgress(this, 4);
        mmp::reportError(err, "E_CAMERA_UNAVAILABLE", kCameraUnavailable);
        mmp::postNull(dartPort);
    }

    void getPendingResult(int64_t, NitroError*, int64_t dartPort) override {
        mmp::postPickedList(dartPort, {});
    }

    void videoThumbnail(const std::string&, int64_t, int64_t, NitroError* err, int64_t dartPort) override {
        mmp::reportError(err, "E_UNSUPPORTED_OPERATION", "Video thumbnails are not supported on this platform");
        mmp::postNull(dartPort);
    }

    void pruneCache(int64_t maxAgeMs, int64_t maxBytes, NitroError* err, int64_t dartPort) override {
        try {
            const auto result = mmp::pruneCacheDir(maxAgeMs, maxBytes);
            mmp::postCachePruneResult(dartPort, result.first, result.second);
        } catch (const std::exception& e) {
            mmp::reportException(err, e.what());
            mmp::postNull(dartPort);
        }
    }

    void saveToGallery(const std::string&, NitroError* err, int64_t dartPort) override {
        mmp::reportError(err, "E_UNSUPPORTED_OPERATION", "Saving to the gallery is not supported on this platform");
        mmp::postBool(dartPort, false);
    }

    void cancelActivePicker(NitroError*, int64_t dartPort) override {
        mmp::postBool(dartPort, false);
    }

    void clearCache(NitroError* err, int64_t dartPort) override {
        try {
            mmp::postInt64(dartPort, mmp::clearCache());
        } catch (const std::exception& e) {
            mmp::reportException(err, e.what());
            mmp::postNull(dartPort);
        }
    }

    void cacheDirectory(NitroError*, int64_t dartPort) override {
        mmp::postString(dartPort, mmp::cacheDir().u8string());
    }

    void galleryUnavailable(NitroError* err, int64_t dartPort) {
        mmp::reportError(err, "E_GALLERY_UNAVAILABLE", "Photo library gallery access is not supported on Linux");
        mmp::postNull(dartPort);
    }

    void galleryPermission(bool, NitroError* err, int64_t dartPort) override {
        galleryUnavailable(err, dartPort);
    }

    void galleryAlbums(NitroError* err, int64_t dartPort) override {
        galleryUnavailable(err, dartPort);
    }

    void galleryAssets(const std::string&, int64_t, int64_t, bool, bool, NitroError* err, int64_t dartPort) override {
        galleryUnavailable(err, dartPort);
    }

    void galleryThumbnail(const std::string&, int64_t, double, NitroError* err, int64_t dartPort) override {
        galleryUnavailable(err, dartPort);
    }

    void galleryFile(const std::string&, NitroCppBuffer, NitroError* err, int64_t dartPort) override {
        galleryUnavailable(err, dartPort);
    }

    void gallerySave(const uint8_t*, size_t, const std::string&, const std::string&, const std::string&, NitroError* err, int64_t dartPort) override {
        galleryUnavailable(err, dartPort);
    }

    void galleryDelete(NitroCppBuffer, NitroError* err, int64_t dartPort) override {
        galleryUnavailable(err, dartPort);
    }

    void processEncodedImage(const uint8_t* data, size_t dataLength, const std::string& fileExtension,
                             NitroCppBuffer optionsBuf, NitroError* err, int64_t dartPort) override {
        const NativePickerOptions options = NativePickerOptions::fromNative(optionsBuf);
        std::vector<uint8_t> bytes(data, data + dataLength);
        const std::string ext = mmp::normalizeExt(fileExtension);
        HybridNitroMediaPicker* owner = this;
        std::thread([owner, bytes = std::move(bytes), ext, options, err, dartPort]() {
            emitProgress(owner, 1, 0, 1);
            try {
                GdkPixbuf* pixbuf = loadPixbufBytes(bytes.data(), bytes.size());
                if (pixbuf == nullptr) {
                    throw std::runtime_error("E_UNSUPPORTED_MEDIA: Could not decode image data");
                }
                PickedMedia result;
                try {
                    result = processPixbuf(pixbuf, ext, mmp::mimeForExt(ext), nullptr, &bytes, options);
                } catch (...) {
                    g_object_unref(pixbuf);
                    throw;
                }
                g_object_unref(pixbuf);
                emitProgress(owner, 2, 1, 1);
                mmp::postPicked(dartPort, result);
            } catch (const std::exception& e) {
                emitProgress(owner, 4);
                mmp::reportException(err, e.what());
                mmp::postNull(dartPort);
            } catch (...) {
                emitProgress(owner, 4);
                mmp::reportError(err, "E_PROCESSING_FAILED", "Unknown error while processing image");
                mmp::postNull(dartPort);
            }
        }).detach();
    }

    void processFile(const std::string& path, NitroCppBuffer optionsBuf, NitroError* err, int64_t dartPort) override {
        const NativePickerOptions options = NativePickerOptions::fromNative(optionsBuf);
        HybridNitroMediaPicker* owner = this;
        std::thread([owner, path, options, err, dartPort]() {
            emitProgress(owner, 1, 0, 1);
            try {
                const fs::path filePath = fs::path(path);
                std::error_code ec;
                if (!fs::exists(filePath, ec)) {
                    throw std::runtime_error("E_PROCESSING_FAILED: File not found: " + path);
                }
                const std::string ext = mmp::extOf(path);
                PickedMedia result;
                if (mmp::isVideoExt(ext)) {
                    result = processVideoFile(filePath);
                } else {
                    result = processImageFile(filePath, options);
                }
                emitProgress(owner, 2, 1, 1);
                mmp::postPicked(dartPort, result);
            } catch (const std::exception& e) {
                emitProgress(owner, 4);
                mmp::reportException(err, e.what());
                mmp::postNull(dartPort);
            } catch (...) {
                emitProgress(owner, 4);
                mmp::reportError(err, "E_PROCESSING_FAILED", "Unknown error while processing file");
                mmp::postNull(dartPort);
            }
        }).detach();
    }
};

NitroMediaPickerImpl g_impl;

__attribute__((constructor)) void nitro_media_picker_auto_register() {
    nitro_media_picker_register_impl(&g_impl);
}

}  // namespace
