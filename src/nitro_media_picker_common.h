// Shared desktop (Windows + Linux) helpers for nitro_media_picker:
// Dart-port posting wire helpers, cache files, MIME/extension mapping and
// PickedMedia building. Platform impls provide picking and image decoding.
#pragma once

#include "nitro_media_picker.native.g.h"
#include "dart_api_dl.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

namespace mmp {

namespace fs = std::filesystem;

// ── Error / wire posting helpers ────────────────────────────────────────────

inline void reportError(NitroError* err, const char* code, const std::string& message) {
    if (err == nullptr) return;
    err->hasError = 1;
    err->name = strdup(code ? code : "E_UNKNOWN");
    err->message = strdup(message.c_str());
    err->code = nullptr;
    err->stackTrace = nullptr;
}

/// Splits a "E_CODE: message" string thrown by the platform code.
inline void reportException(NitroError* err, const std::string& raw) {
    std::string code = "E_PROCESSING_FAILED";
    std::string message = raw;
    if (raw.size() > 3 && raw[0] == 'E' && raw[1] == '_') {
        const size_t colon = raw.find(':');
        if (colon != std::string::npos && colon > 2) {
            code = raw.substr(0, colon);
            size_t start = colon + 1;
            while (start < raw.size() && raw[start] == ' ') start++;
            message = raw.substr(start);
        }
    }
    reportError(err, code.c_str(), message);
}

inline void postNull(int64_t port) {
    Dart_CObject obj;
    obj.type = Dart_CObject_kNull;
    Dart_PostCObject_DL(port, &obj);
}

inline void postInt64(int64_t port, int64_t value) {
    Dart_CObject obj;
    obj.type = Dart_CObject_kInt64;
    obj.value.as_int64 = value;
    Dart_PostCObject_DL(port, &obj);
}

inline void postBool(int64_t port, bool value) {
    Dart_CObject obj;
    obj.type = Dart_CObject_kBool;
    obj.value.as_bool = value;
    Dart_PostCObject_DL(port, &obj);
}

inline void postString(int64_t port, const std::string& value) {
    Dart_CObject obj;
    obj.type = Dart_CObject_kString;
    obj.value.as_string = const_cast<char*>(value.c_str());
    Dart_PostCObject_DL(port, &obj);
}

inline void postOwnedBlob(int64_t port, uint8_t* blob) {
    if (blob == nullptr) {
        postNull(port);
        return;
    }
    Dart_CObject obj;
    obj.type = Dart_CObject_kInt64;
    obj.value.as_int64 = reinterpret_cast<int64_t>(blob);
    if (!Dart_PostCObject_DL(port, &obj)) {
        ::free(blob);
    }
}

inline void postRecord(int64_t port, const NitroRecordWriter& writer) {
    postOwnedBlob(port, writer.toNative());
}

/// LazyRecordList wire format:
///   payload = [int32 count][int64 offsets x count][item bytes...]
inline void postRecordListBlobs(int64_t port, const std::vector<std::vector<uint8_t>>& items) {
    NitroRecordWriter w;
    w.writeInt32(static_cast<int32_t>(items.size()));
    int64_t pos = 4 + 8 * static_cast<int64_t>(items.size());
    for (const auto& item : items) {
        w.writeInt(pos);
        pos += static_cast<int64_t>(item.size());
    }
    for (const auto& item : items) {
        w.writeBytes(item.data(), item.size());
    }
    postRecord(port, w);
}

inline void postPicked(int64_t port, const PickedMedia& media) {
    NitroRecordWriter w;
    media.encodeInto(w);
    postRecord(port, w);
}

inline NativeCapabilities makeCapabilities(bool canCapture, bool supportsExif) {
    NativeCapabilities c;
    c.canPick = true;
    c.canCapture = canCapture;
    c.supportsVideo = true;
    c.supportsMultiSelect = true;
    c.supportsOrderedSelection = false;
    c.supportsHeicOutput = false;
    c.supportsWebpOutput = false;
    c.supportsVideoThumbnails = false;
    c.supportsVideoTrimming = false;
    c.supportsPendingResult = false;
    c.supportsExif = supportsExif;
    c.supportsExifWrite = false;
    c.supportsSaveToGallery = false;
    c.supportsGallery = false;
    c.supportsAlbums = false;
    c.supportsGallerySave = false;
    c.supportsGalleryDelete = false;
    c.supportsLimitedAccess = false;
    return c;
}

inline void postCapabilities(int64_t port, const NativeCapabilities& caps) {
    NitroRecordWriter w;
    caps.encodeInto(w);
    postRecord(port, w);
}

inline void postPickedList(int64_t port, const std::vector<PickedMedia>& items) {
    std::vector<std::vector<uint8_t>> blobs;
    blobs.reserve(items.size());
    for (const auto& item : items) {
        NitroRecordWriter w;
        item.encodeInto(w);
        NitroCppBuffer b = w.toBuffer();
        blobs.emplace_back(b.data, b.data + b.size);
    }
    postRecordListBlobs(port, blobs);
}

// ── Cache / file helpers ────────────────────────────────────────────────────

inline std::string envOr(const char* name, const char* fallback) {
    const char* v = std::getenv(name);
    return (v != nullptr && *v != '\0') ? std::string(v) : std::string(fallback);
}

inline fs::path cacheDir() {
#ifdef _WIN32
    std::string base = envOr("LOCALAPPDATA", "");
    if (base.empty()) base = envOr("TEMP", ".");
    fs::path dir = fs::u8path(base) / "nitro_media_picker";
#else
    std::string base = envOr("XDG_CACHE_HOME", "");
    if (base.empty()) {
        const char* home = std::getenv("HOME");
        base = home ? (std::string(home) + "/.cache") : "/tmp";
    }
    fs::path dir = fs::u8path(base) / "nitro_media_picker";
#endif
    std::error_code ec;
    fs::create_directories(dir, ec);
    return dir;
}

inline fs::path uniqueFile(const std::string& ext) {
    static std::atomic<int64_t> counter{0};
    const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                        std::chrono::system_clock::now().time_since_epoch())
                        .count();
    const int64_t n = ++counter;
    return cacheDir() / ("mmp_" + std::to_string(ms) + "_" + std::to_string(n) + "." + ext);
}

inline int64_t fileSize(const fs::path& path) {
    std::error_code ec;
    const auto size = fs::file_size(path, ec);
    return ec ? 0 : static_cast<int64_t>(size);
}

inline bool readFileBytes(const fs::path& path, std::vector<uint8_t>& out) {
    std::ifstream f(path, std::ios::binary);
    if (!f) return false;
    f.seekg(0, std::ios::end);
    const std::streamoff size = f.tellg();
    if (size < 0) return false;
    f.seekg(0, std::ios::beg);
    out.resize(static_cast<size_t>(size));
    if (size > 0) f.read(reinterpret_cast<char*>(out.data()), size);
    return f.good() || f.eof();
}

inline bool writeFileBytes(const fs::path& path, const uint8_t* data, size_t size) {
    std::ofstream f(path, std::ios::binary | std::ios::trunc);
    if (!f) return false;
    if (size > 0) f.write(reinterpret_cast<const char*>(data), static_cast<std::streamsize>(size));
    return f.good();
}

inline bool copyFile(const fs::path& from, const fs::path& to) {
    std::error_code ec;
    fs::copy_file(from, to, fs::copy_options::overwrite_existing, ec);
    return !ec;
}

inline int64_t clearCache() {
    std::error_code ec;
    const fs::path dir = cacheDir();
    if (!fs::exists(dir, ec)) return 0;
    int64_t removed = 0;
    for (const auto& entry : fs::directory_iterator(dir, ec)) {
        std::error_code rmEc;
        if (fs::remove(entry.path(), rmEc)) removed++;
    }
    return removed;
}

/// Removes files older than maxAgeMs, then the oldest files until the cache
/// is at most maxBytes bytes. 0 skips a limit. Returns (removed, freedBytes).
inline std::pair<int64_t, int64_t> pruneCacheDir(int64_t maxAgeMs, int64_t maxBytes) {
    struct Entry {
        fs::path path;
        fs::file_time_type mtime;
        int64_t size;
    };
    std::error_code ec;
    const fs::path dir = cacheDir();
    if (!fs::exists(dir, ec)) return {0, 0};
    const auto now = fs::file_time_type::clock::now();
    std::vector<Entry> entries;
    for (const auto& entry : fs::directory_iterator(dir, ec)) {
        std::error_code fe;
        if (!entry.is_regular_file(fe)) continue;
        std::error_code te;
        const auto mtime = fs::last_write_time(entry.path(), te);
        entries.push_back(Entry{entry.path(), te ? fs::file_time_type::min() : mtime, fileSize(entry.path())});
    }
    std::sort(entries.begin(), entries.end(),
              [](const Entry& a, const Entry& b) { return a.mtime < b.mtime; });
    int64_t removed = 0;
    int64_t freed = 0;
    std::vector<Entry> remaining;
    for (const auto& e : entries) {
        bool expired = false;
        if (maxAgeMs > 0) {
            const auto ageMs = std::chrono::duration_cast<std::chrono::milliseconds>(now - e.mtime).count();
            expired = ageMs > maxAgeMs;
        }
        if (expired) {
            std::error_code rmEc;
            if (fs::remove(e.path, rmEc)) {
                removed++;
                freed += e.size;
            }
        } else {
            remaining.push_back(e);
        }
    }
    // -1 means no byte limit; 0 removes everything.
    if (maxBytes >= 0) {
        int64_t total = 0;
        for (const auto& e : remaining) total += e.size;
        for (const auto& e : remaining) {
            if (total <= maxBytes) break;
            std::error_code rmEc;
            if (fs::remove(e.path, rmEc)) {
                removed++;
                freed += e.size;
                total -= e.size;
            }
        }
    }
    return {removed, freed};
}

inline void postCachePruneResult(int64_t port, int64_t removedFiles, int64_t freedBytes) {
    NativeCachePruneResult result;
    result.removedFiles = removedFiles;
    result.freedBytes = freedBytes;
    NitroRecordWriter w;
    result.encodeInto(w);
    postRecord(port, w);
}

// ── MIME / extension mapping ───────────────────────────────────────────────

inline std::string lower(std::string s) {
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return s;
}

inline std::string extOf(const std::string& path) {
    const size_t slash = path.find_last_of("/\\");
    const size_t dot = path.find_last_of('.');
    if (dot == std::string::npos || (slash != std::string::npos && dot < slash)) return "";
    return lower(path.substr(dot + 1));
}

inline std::string normalizeExt(std::string ext) {
    ext = lower(ext);
    if (ext == "jpeg") return "jpg";
    if (ext == "heif") return "heic";
    if (ext == "tif") return "tiff";
    if (ext.empty()) return "jpg";
    return ext;
}

inline bool isVideoExt(const std::string& ext) {
    const std::string e = lower(ext);
    return e == "mp4" || e == "mov" || e == "m4v" || e == "webm" || e == "avi" || e == "mkv" || e == "3gp";
}

inline bool isImageExt(const std::string& ext) {
    const std::string e = lower(ext);
    return e == "jpg" || e == "jpeg" || e == "png" || e == "heic" || e == "heif" || e == "gif" ||
           e == "webp" || e == "bmp" || e == "tif" || e == "tiff";
}

inline std::string mimeForExt(const std::string& ext) {
    const std::string e = lower(ext);
    if (e == "jpg" || e == "jpeg") return "image/jpeg";
    if (e == "png") return "image/png";
    if (e == "heic" || e == "heif") return "image/heic";
    if (e == "gif") return "image/gif";
    if (e == "webp") return "image/webp";
    if (e == "bmp") return "image/bmp";
    if (e == "tif" || e == "tiff") return "image/tiff";
    if (e == "mp4" || e == "m4v") return "video/mp4";
    if (e == "mov") return "video/quicktime";
    if (e == "webm") return "video/webm";
    if (e == "avi") return "video/x-msvideo";
    if (e == "mkv") return "video/x-matroska";
    if (e == "3gp") return "video/3gpp";
    return "application/octet-stream";
}

inline std::string extForMime(std::string mime, const std::string& fallback = "jpg") {
    const size_t semi = mime.find(';');
    if (semi != std::string::npos) mime = mime.substr(0, semi);
    mime = lower(mime);
    if (mime == "image/jpeg" || mime == "image/jpg") return "jpg";
    if (mime == "image/png") return "png";
    if (mime == "image/heic" || mime == "image/heif") return "heic";
    if (mime == "image/gif") return "gif";
    if (mime == "image/webp") return "webp";
    if (mime == "image/bmp") return "bmp";
    if (mime == "image/tiff") return "tiff";
    if (mime == "video/mp4") return "mp4";
    if (mime == "video/quicktime") return "mov";
    if (mime == "video/webm") return "webm";
    if (mime == "video/x-msvideo") return "avi";
    if (mime == "video/x-matroska") return "mkv";
    if (mime == "video/3gpp") return "3gp";
    return fallback;
}

/// Builds a valid, percent-encoded file:// URI for a POSIX or Windows path.
/// Windows drive paths become file:///C:/... and UNC paths file://server/share.
inline std::string fileUri(const std::string& rawPath) {
    std::string p = rawPath;
    std::replace(p.begin(), p.end(), '\\', '/');
    std::string enc;
    enc.reserve(p.size() + 16);
    auto hex = [](unsigned char c) -> char {
        return c < 10 ? static_cast<char>('0' + c) : static_cast<char>('A' + (c - 10));
    };
    for (unsigned char c : p) {
        const bool unreserved =
            (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
            c == '-' || c == '.' || c == '_' || c == '~' || c == '/' || c == ':' || c == '@';
        if (unreserved) {
            enc += static_cast<char>(c);
        } else {
            enc += '%';
            enc += hex(static_cast<unsigned char>(c >> 4));
            enc += hex(static_cast<unsigned char>(c & 0x0F));
        }
    }
    if (p.rfind("//", 0) == 0) return "file:" + enc;          // UNC: //server/share
    if (!p.empty() && p[0] == '/') return "file://" + enc;    // POSIX: /home/...
    const bool drive = p.size() >= 2 && p[1] == ':' &&
                       ((p[0] >= 'A' && p[0] <= 'Z') || (p[0] >= 'a' && p[0] <= 'z'));
    if (drive) return "file:///" + enc;                       // Windows: C:/...
    return "file://" + enc;
}

struct ImageGeometryPlan {
    double left = 0.0;
    double top = 0.0;
    double right = 1.0;
    double bottom = 1.0;
    int64_t cropW = 1;
    int64_t cropH = 1;
    int64_t targetW = 1;
    int64_t targetH = 1;
    bool fullCrop = true;
    bool cover = false;
};

inline ImageGeometryPlan planImageGeometry(int64_t displayedW,
                                           int64_t displayedH,
                                           const NativePickerOptions& options) {
    ImageGeometryPlan g;
    if (options.hasCrop) {
        g.left = std::clamp(options.cropLeft, 0.0, 1.0);
        g.top = std::clamp(options.cropTop, 0.0, 1.0);
        g.right = std::clamp(options.cropRight, 0.0, 1.0);
        g.bottom = std::clamp(options.cropBottom, 0.0, 1.0);
    }
    const double dispW = (double)std::max<int64_t>(displayedW, 1);
    const double dispH = (double)std::max<int64_t>(displayedH, 1);
    auto centerCropToRatio = [&](double ratio) {
        if (ratio <= 0.0) return;
        const double w = g.right - g.left;
        const double h = g.bottom - g.top;
        if (w <= 0.0 || h <= 0.0) return;
        const double current = (w * dispW) / (h * dispH);
        if (current > ratio) {
            const double newW = h * dispH * ratio / dispW;
            const double dx = (w - newW) / 2.0;
            g.left += dx;
            g.right -= dx;
        } else if (current < ratio) {
            const double newH = w * dispW / ratio / dispH;
            const double dy = (h - newH) / 2.0;
            g.top += dy;
            g.bottom -= dy;
        }
    };
    if (options.aspectRatio > 0.0) centerCropToRatio(options.aspectRatio);
    g.cover = options.fitMode == 1 && options.maxWidth > 0 && options.maxHeight > 0;
    if (g.cover) centerCropToRatio((double)options.maxWidth / (double)options.maxHeight);

    g.cropW = std::max<int64_t>(1, (int64_t)((g.right - g.left) * dispW + 0.5));
    g.cropH = std::max<int64_t>(1, (int64_t)((g.bottom - g.top) * dispH + 0.5));
    double scale = 1.0;
    if (g.cover) {
        scale = std::max((double)options.maxWidth / (double)g.cropW,
                         (double)options.maxHeight / (double)g.cropH);
    } else {
        if (options.maxWidth > 0 && g.cropW > options.maxWidth) {
            scale = std::min(scale, (double)options.maxWidth / (double)g.cropW);
        }
        if (options.maxHeight > 0 && g.cropH > options.maxHeight) {
            scale = std::min(scale, (double)options.maxHeight / (double)g.cropH);
        }
    }
    if (scale > 1.0) scale = 1.0;
    g.targetW = std::max<int64_t>(1, std::min<int64_t>(g.cropW, (int64_t)((double)g.cropW * scale + 0.5)));
    g.targetH = std::max<int64_t>(1, std::min<int64_t>(g.cropH, (int64_t)((double)g.cropH * scale + 0.5)));
    g.fullCrop = g.left <= 0.0 && g.top <= 0.0 && g.right >= 1.0 && g.bottom >= 1.0;
    return g;
}

inline bool isAnimatedImageData(const uint8_t* data, size_t size, const std::string& ext) {
    if (data == nullptr || size == 0) return false;
    const std::string e = normalizeExt(ext);
    if (e == "gif") {
        if (size < 13) return false;
        size_t offset = 13;
        if ((data[10] & 0x80) != 0) offset += 3 * (1u << ((data[10] & 0x07) + 1));
        int frames = 0;
        while (offset < size) {
            const uint8_t block = data[offset++];
            if (block == 0x3B) break;
            if (block == 0x21) {
                if (offset >= size) break;
                offset++;
                while (offset < size) {
                    const size_t len = data[offset++];
                    if (len == 0) break;
                    offset += len;
                }
            } else if (block == 0x2C) {
                frames++;
                if (frames > 1) return true;
                if (offset + 9 > size) break;
                const uint8_t flags = data[offset + 8];
                offset += 9;
                if ((flags & 0x80) != 0) offset += 3 * (1u << ((flags & 0x07) + 1));
                offset++;
                while (offset < size) {
                    const size_t len = data[offset++];
                    if (len == 0) break;
                    offset += len;
                }
            } else {
                break;
            }
        }
        return false;
    }
    if (e == "png") {
        for (size_t i = 0; i + 4 <= size; i++) {
            if (data[i] == 0x61 && data[i + 1] == 0x63 && data[i + 2] == 0x54 && data[i + 3] == 0x4C) {
                return true;
            }
        }
        return false;
    }
    if (e == "webp") {
        if (size >= 21 && data[12] == 0x56 && data[13] == 0x50 && data[14] == 0x38 && data[15] == 0x58) {
            return (data[20] & 0x02) != 0;
        }
        for (size_t i = 12; i + 4 <= size; i++) {
            if (data[i] == 0x41 && data[i + 1] == 0x4E && data[i + 2] == 0x49 && data[i + 3] == 0x4D) {
                return true;
            }
        }
        return false;
    }
    return false;
}

inline PickedMedia makePicked(const fs::path& path,
                              NativeMediaKind kind,
                              const std::string& mime,
                              int64_t width,
                              int64_t height,
                              int64_t durationMs,
                              const std::string& exifJson = "") {
    PickedMedia m;
    m.path = path.u8string();
    m.uri = fileUri(m.path);
    m.kind = kind;
    m.mimeType = mime;
    m.width = width;
    m.height = height;
    m.fileSize = fileSize(path);
    m.fileName = path.filename().u8string();
    m.durationMs = durationMs;
    m.assetId = "";
    m.exifJson = exifJson;
    return m;
}


}  // namespace mmp
