// HybridNitroMediaPicker — Windows C++ implementation.
//
// Picking: the native Windows open-file dialog (IFileOpenDialog) with image
// and video filters; multi-select honours selectionLimit.
// Processing: WIC decodes, applies EXIF orientation, scales down and encodes
// JPEG/PNG (HEIC input is written as JPEG, like Android). Videos are copied
// untouched and inspected with Media Foundation for dimensions/duration.
// Camera capture is not implemented on Windows; captureMedia reports
// E_CAMERA_UNAVAILABLE and isCameraAvailable returns false.

#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>
#include <shobjidl.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <propvarutil.h>
#include <propsys.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <wrl/client.h>

#include <atomic>
#include <cmath>
#include <exception>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "nitro_media_picker.native.g.h"
#include "nitro_media_picker_common.h"

using Microsoft::WRL::ComPtr;
namespace fs = std::filesystem;

namespace {

constexpr char kCameraUnavailable[] =
    "E_CAMERA_UNAVAILABLE: Camera capture is not available on Windows yet; "
    "use pickMedia() to choose an existing photo or video";

struct ComInit {
    HRESULT hr;
    explicit ComInit(DWORD model) { hr = CoInitializeEx(nullptr, model); }
    ~ComInit() {
        if (SUCCEEDED(hr)) CoUninitialize();
    }
    ComInit(const ComInit&) = delete;
    ComInit& operator=(const ComInit&) = delete;
};

std::wstring widen(const std::string& utf8) {
    if (utf8.empty()) return {};
    const int len = MultiByteToWideChar(CP_UTF8, 0, utf8.data(), (int)utf8.size(), nullptr, 0);
    if (len <= 0) return {};
    std::wstring out((size_t)len, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, utf8.data(), (int)utf8.size(), out.data(), len);
    return out;
}

std::string narrow(const wchar_t* wide, int length = -1) {
    if (!wide) return {};
    const int len = WideCharToMultiByte(CP_UTF8, 0, wide, length, nullptr, 0, nullptr, nullptr);
    if (len <= 0) return {};
    std::string out((size_t)len, '\0');
    WideCharToMultiByte(CP_UTF8, 0, wide, length, out.data(), len, nullptr, nullptr);
    if (length < 0 && !out.empty() && out.back() == '\0') out.pop_back();
    return out;
}

std::string jsonEscape(const std::string& s) {
    std::string out;
    out.reserve(s.size() + 8);
    for (unsigned char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out += (char)c;
                }
        }
    }
    return out;
}

bool queryMetadata(IWICMetadataQueryReader* reader, LPCWSTR name, std::string& out) {
    if (reader == nullptr) return false;
    PROPVARIANT var;
    PropVariantInit(&var);
    bool ok = false;
    if (SUCCEEDED(reader->GetMetadataByName(name, &var)) && var.vt != VT_EMPTY) {
        PWSTR str = nullptr;
        if (SUCCEEDED(PropVariantToStringAlloc(var, &str)) && str != nullptr) {
            out = narrow(str);
            CoTaskMemFree(str);
            ok = true;
        }
    }
    PropVariantClear(&var);
    return ok;
}

int queryOrientation(IWICMetadataQueryReader* reader) {
    std::string raw;
    if (!queryMetadata(reader, L"System.Photo.Orientation", raw)) return 1;
    try {
        int value = std::stoi(raw);
        if (value >= 1 && value <= 8) return value;
    } catch (...) {
    }
    return 1;
}

std::string buildExifJson(IWICMetadataQueryReader* reader, int orientation) {
    std::string out = "{";
    out += "\"Orientation\":" + std::to_string(orientation);
    struct Tag {
        LPCWSTR query;
        const char* key;
        bool numeric;
    };
    static const Tag kTags[] = {
        {L"System.Photo.CameraManufacturer", "Make", false},
        {L"System.Photo.CameraModel", "Model", false},
        {L"System.Photo.DateTaken", "DateTimeOriginal", false},
        {L"System.Photo.FNumber", "FNumber", false},
        {L"System.Photo.ExposureTime", "ExposureTime", false},
        {L"System.Photo.FocalLength", "FocalLength", false},
        {L"System.Photo.ISOSpeed", "ISOSpeedRatings", false},
        {L"System.GPS.Latitude", "GPSLatitude", false},
        {L"System.GPS.Longitude", "GPSLongitude", false},
        {L"System.Image.HorizontalSize", "PixelWidth", true},
        {L"System.Image.VerticalSize", "PixelHeight", true},
    };
    for (const auto& tag : kTags) {
        std::string value;
        if (!queryMetadata(reader, tag.query, value) || value.empty()) continue;
        if (tag.numeric) {
            try {
                const long long n = std::stoll(value);
                out += std::string(",\"") + tag.key + "\":" + std::to_string(n);
                continue;
            } catch (...) {
            }
        }
        out += std::string(",\"") + tag.key + "\":\"" + jsonEscape(value) + "\"";
    }
    out += "}";
    return out;
}

ComPtr<IWICBitmapSource> applyFlipRotator(IWICImagingFactory* factory,
                                          IWICBitmapSource* src,
                                          WICBitmapTransformOptions option) {
    ComPtr<IWICBitmapFlipRotator> rotator;
    if (FAILED(factory->CreateBitmapFlipRotator(&rotator))) return nullptr;
    if (FAILED(rotator->Initialize(src, option))) return nullptr;
    ComPtr<IWICBitmapSource> out;
    rotator.As(&out);
    return out;
}

ComPtr<IWICBitmapSource> applyOrientation(IWICImagingFactory* factory,
                                          IWICBitmapSource* src,
                                          int orientation) {
    switch (orientation) {
        case 2:
            return applyFlipRotator(factory, src, WICBitmapTransformFlipHorizontal);
        case 3:
            return applyFlipRotator(factory, src, WICBitmapTransformRotate180);
        case 4:
            return applyFlipRotator(factory, src, WICBitmapTransformFlipVertical);
        case 5: {
            auto rotated = applyFlipRotator(factory, src, WICBitmapTransformRotate90);
            if (!rotated) return nullptr;
            return applyFlipRotator(factory, rotated.Get(), WICBitmapTransformFlipHorizontal);
        }
        case 6:
            return applyFlipRotator(factory, src, WICBitmapTransformRotate90);
        case 7: {
            auto rotated = applyFlipRotator(factory, src, WICBitmapTransformRotate270);
            if (!rotated) return nullptr;
            return applyFlipRotator(factory, rotated.Get(), WICBitmapTransformFlipHorizontal);
        }
        case 8:
            return applyFlipRotator(factory, src, WICBitmapTransformRotate270);
        default: {
            ComPtr<IWICBitmapSource> identity;
            src->QueryInterface(IID_PPV_ARGS(&identity));
            return identity;
        }
    }
}

PickedMedia processWicImage(IWICImagingFactory* factory,
                            IWICBitmapSource* source,
                            IWICMetadataQueryReader* reader,
                            const std::string& sourceExt,
                            const std::string& sourceMime,
                            const fs::path* sourceFile,
                            const std::vector<uint8_t>* sourceBytes,
                            const NativePickerOptions& options) {
    UINT srcW = 0, srcH = 0;
    if (FAILED(source->GetSize(&srcW, &srcH)) || srcW == 0 || srcH == 0) {
        throw std::runtime_error("E_PROCESSING_FAILED: Could not read image dimensions");
    }
    const int orientation = queryOrientation(reader);
    const bool swapped = orientation >= 5 && orientation <= 8;
    const int64_t displayedW = swapped ? srcH : srcW;
    const int64_t displayedH = swapped ? srcW : srcH;
    const std::string exifJson = options.includeExif ? buildExifJson(reader, orientation) : "";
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

    ComPtr<IWICBitmapSource> oriented = applyOrientation(factory, source, orientation);
    if (!oriented) {
        throw std::runtime_error("E_PROCESSING_FAILED: Could not orient image");
    }
    ComPtr<IWICBitmapSource> croppedSource;
    if (!geometry.fullCrop) {
        WICRect rect;
        rect.X = (INT)std::llround(geometry.left * (double)srcW);
        rect.Y = (INT)std::llround(geometry.top * (double)srcH);
        rect.Width = (INT)std::max<int64_t>(1, std::llround((geometry.right - geometry.left) * (double)srcW));
        rect.Height = (INT)std::max<int64_t>(1, std::llround((geometry.bottom - geometry.top) * (double)srcH));
        if (rect.X < 0) rect.X = 0;
        if (rect.Y < 0) rect.Y = 0;
        if (rect.X >= (INT)srcW) rect.X = (INT)srcW - 1;
        if (rect.Y >= (INT)srcH) rect.Y = (INT)srcH - 1;
        if (rect.X + rect.Width > (INT)srcW) rect.Width = (INT)srcW - rect.X;
        if (rect.Y + rect.Height > (INT)srcH) rect.Height = (INT)srcH - rect.Y;
        ComPtr<IWICBitmapClipper> clipper;
        if (FAILED(factory->CreateBitmapClipper(&clipper)) ||
            FAILED(clipper->Initialize(oriented.Get(), &rect))) {
            throw std::runtime_error("E_PROCESSING_FAILED: Could not crop image");
        }
        clipper.As(&croppedSource);
    }
    IWICBitmapSource* cropInput = croppedSource ? croppedSource.Get() : oriented.Get();
    UINT cropW = 0, cropH = 0;
    if (FAILED(cropInput->GetSize(&cropW, &cropH))) {
        throw std::runtime_error("E_PROCESSING_FAILED: Could not read cropped dimensions");
    }
    const UINT targetW = (UINT)std::max<int64_t>(1, std::min<int64_t>((int64_t)cropW, geometry.targetW));
    const UINT targetH = (UINT)std::max<int64_t>(1, std::min<int64_t>((int64_t)cropH, geometry.targetH));
    ComPtr<IWICBitmapScaler> scaler;
    if (FAILED(factory->CreateBitmapScaler(&scaler)) ||
        FAILED(scaler->Initialize(cropInput, targetW, targetH, WICBitmapInterpolationModeFant))) {
        throw std::runtime_error("E_PROCESSING_FAILED: Could not scale image");
    }

    const std::string lowerMime = mmp::lower(sourceMime);
    const bool png = options.format == NITRO_NITRO_MEDIA_PICKER_NATIVEOUTPUTFORMAT_PNG ||
                     (options.format == NITRO_NITRO_MEDIA_PICKER_NATIVEOUTPUTFORMAT_ORIGINAL && lowerMime == "image/png");
    const std::string outExt = png ? "png" : "jpg";
    const fs::path dest = mmp::uniqueFile(outExt);
    const std::wstring wdest = widen(dest.u8string());

    ComPtr<IWICBitmapEncoder> encoder;
    const GUID container = png ? GUID_ContainerFormatPng : GUID_ContainerFormatJpeg;
    if (FAILED(factory->CreateEncoder(container, nullptr, &encoder))) {
        throw std::runtime_error("E_PROCESSING_FAILED: Image encoder is not available");
    }
    ComPtr<IWICStream> stream;
    if (FAILED(factory->CreateStream(&stream)) ||
        FAILED(stream->InitializeFromFilename(wdest.c_str(), GENERIC_WRITE)) ||
        FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache))) {
        std::error_code ec;
        fs::remove(dest, ec);
        throw std::runtime_error("E_PROCESSING_FAILED: Could not open output image file");
    }
    ComPtr<IWICBitmapFrameEncode> frameEncode;
    ComPtr<IPropertyBag2> encoderOptions;
    if (FAILED(encoder->CreateNewFrame(&frameEncode, &encoderOptions))) {
        std::error_code ec;
        fs::remove(dest, ec);
        throw std::runtime_error("E_PROCESSING_FAILED: Could not create image frame");
    }
    if (encoderOptions) {
        PROPBAG2 option = {};
        option.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
        VARIANT value;
        VariantInit(&value);
        value.vt = VT_R4;
        value.fltVal = (float)std::clamp(options.quality, 0.0, 1.0);
        encoderOptions->Write(1, &option, &value);
    }
    HRESULT hr = frameEncode->Initialize(encoderOptions.Get());
    if (SUCCEEDED(hr)) hr = frameEncode->SetSize(targetW, targetH);
    WICPixelFormatGUID pixelFormat = png ? GUID_WICPixelFormat32bppBGRA : GUID_WICPixelFormat24bppBGR;
    if (SUCCEEDED(hr)) hr = frameEncode->SetPixelFormat(&pixelFormat);
    if (SUCCEEDED(hr)) hr = frameEncode->WriteSource(scaler.Get(), nullptr);
    if (SUCCEEDED(hr)) hr = frameEncode->Commit();
    if (SUCCEEDED(hr)) hr = encoder->Commit();
    if (FAILED(hr)) {
        std::error_code ec;
        fs::remove(dest, ec);
        throw std::runtime_error("E_PROCESSING_FAILED: Could not encode image");
    }
    return mmp::makePicked(dest, NITRO_NITRO_MEDIA_PICKER_NATIVEMEDIAKIND_IMAGE, png ? "image/png" : "image/jpeg",
                           targetW, targetH, 0, exifJson);
}

PickedMedia processImageFile(IWICImagingFactory* factory,
                             const fs::path& path,
                             const NativePickerOptions& options) {
    const std::string ext = mmp::extOf(path.u8string());
    const std::wstring wpath = widen(path.u8string());
    ComPtr<IWICBitmapDecoder> decoder;
    HRESULT hr = factory->CreateDecoderFromFilename(wpath.c_str(), nullptr, GENERIC_READ,
                                                    WICDecodeMetadataCacheOnDemand, &decoder);
    if (FAILED(hr)) {
        throw std::runtime_error("E_UNSUPPORTED_MEDIA: Could not decode image");
    }
    ComPtr<IWICBitmapFrameDecode> frame;
    if (FAILED(decoder->GetFrame(0, &frame))) {
        throw std::runtime_error("E_UNSUPPORTED_MEDIA: Could not decode image frame");
    }
    ComPtr<IWICMetadataQueryReader> reader;
    frame->GetMetadataQueryReader(&reader);
    const std::string sourceExt = mmp::isImageExt(ext) ? mmp::normalizeExt(ext) : "jpg";
    return processWicImage(factory, frame.Get(), reader.Get(), sourceExt, mmp::mimeForExt(sourceExt),
                           &path, nullptr, options);
}

struct VideoInfo {
    int64_t width = 0;
    int64_t height = 0;
    int64_t durationMs = 0;
};

void ensureMediaFoundation() {
    static std::once_flag once;
    std::call_once(once, [] { MFStartup(MF_VERSION, MFSTARTUP_LITE); });
}

VideoInfo videoInfo(const fs::path& path) {
    VideoInfo info;
    ensureMediaFoundation();
    const std::wstring wpath = widen(path.u8string());
    ComPtr<IMFSourceReader> reader;
    if (FAILED(MFCreateSourceReaderFromURL(wpath.c_str(), nullptr, &reader))) return info;
    reader->SetStreamSelection((DWORD)MF_SOURCE_READER_ALL_STREAMS, FALSE);
    reader->SetStreamSelection((DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, TRUE);
    ComPtr<IMFMediaType> mediaType;
    if (SUCCEEDED(reader->GetCurrentMediaType((DWORD)MF_SOURCE_READER_FIRST_VIDEO_STREAM, &mediaType))) {
        UINT64 packed = 0;
        if (SUCCEEDED(mediaType->GetUINT64(MF_MT_FRAME_SIZE, &packed))) {
            info.width = (int64_t)(packed >> 32);
            info.height = (int64_t)(packed & 0xFFFFFFFFULL);
        }
    }
    PROPVARIANT duration;
    PropVariantInit(&duration);
    if (SUCCEEDED(reader->GetPresentationAttribute((DWORD)MF_SOURCE_READER_MEDIASOURCE, MF_PD_DURATION, &duration))) {
        if (duration.vt == VT_UI8) info.durationMs = (int64_t)(duration.uhVal.QuadPart / 10000ULL);
        else if (duration.vt == VT_I8) info.durationMs = (int64_t)(duration.hVal.QuadPart / 10000LL);
    }
    PropVariantClear(&duration);
    return info;
}

PickedMedia processVideoFile(const fs::path& source) {
    std::string ext = mmp::extOf(source.u8string());
    if (ext.empty() || !mmp::isVideoExt(ext)) ext = "mp4";
    const fs::path dest = mmp::uniqueFile(ext);
    if (!mmp::copyFile(source, dest)) {
        throw std::runtime_error("E_PROCESSING_FAILED: Could not copy video");
    }
    const VideoInfo info = videoInfo(dest);
    return mmp::makePicked(dest, NITRO_NITRO_MEDIA_PICKER_NATIVEMEDIAKIND_VIDEO, mmp::mimeForExt(ext), info.width, info.height,
                           info.durationMs, "");
}

std::vector<std::string> showOpenDialog(const NativePickerOptions& options) {
    ComInit com(COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    ComPtr<IFileOpenDialog> dialog;
    if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&dialog)))) {
        throw std::runtime_error("E_PRESENTATION_FAILED: Could not create the file dialog");
    }
    DWORD flags = 0;
    dialog->GetOptions(&flags);
    flags |= FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST | FOS_PATHMUSTEXIST;
    if (options.selectionLimit != 1) flags |= FOS_ALLOWMULTISELECT;
    dialog->SetOptions(flags);
    const wchar_t* title = options.allowVideos && !options.allowImages ? L"Choose a video"
                          : (options.allowImages && !options.allowVideos ? L"Choose a photo" : L"Choose media");
    dialog->SetTitle(title);

    const wchar_t* imagePattern = L"*.jpg;*.jpeg;*.png;*.heic;*.heif;*.gif;*.webp;*.bmp;*.tif;*.tiff";
    const wchar_t* videoPattern = L"*.mp4;*.mov;*.m4v;*.webm;*.avi;*.mkv;*.3gp";
    const wchar_t* mediaPattern =
        L"*.jpg;*.jpeg;*.png;*.heic;*.heif;*.gif;*.webp;*.bmp;*.tif;*.tiff;*.mp4;*.mov;*.m4v;*.webm;*.avi;*.mkv;*.3gp";
    COMDLG_FILTERSPEC spec{};
    if (options.allowImages && options.allowVideos) {
        spec = {L"Media files", mediaPattern};
    } else if (options.allowVideos) {
        spec = {L"Videos", videoPattern};
    } else {
        spec = {L"Images", imagePattern};
    }
    dialog->SetFileTypes(1, &spec);
    dialog->SetFileTypeIndex(1);

    HWND owner = GetForegroundWindow();
    const HRESULT hr = dialog->Show(owner);
    if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) return {};
    if (FAILED(hr)) {
        throw std::runtime_error("E_PRESENTATION_FAILED: The file dialog could not be shown");
    }
    ComPtr<IShellItemArray> items;
    if (FAILED(dialog->GetResults(&items))) return {};
    DWORD count = 0;
    items->GetCount(&count);
    std::vector<std::string> paths;
    paths.reserve(count);
    for (DWORD i = 0; i < count; i++) {
        ComPtr<IShellItem> item;
        if (FAILED(items->GetItemAt(i, &item))) continue;
        PWSTR path = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path)) && path != nullptr) {
            paths.push_back(narrow(path));
            CoTaskMemFree(path);
        }
    }
    return paths;
}

/// Processes picked paths with at most 3 worker threads, preserving order.
std::vector<PickedMedia> processPickedPaths(const std::vector<std::string>& paths,
                                            const NativePickerOptions& options,
                                            IWICImagingFactory* factory,
                                            const std::function<void(const PickedMedia&)>& onAsset) {
    std::vector<PickedMedia> results(paths.size());
    std::atomic<size_t> next{0};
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
                results[index] = video ? processVideoFile(path) : processImageFile(factory, path, options);
                if (onAsset) onAsset(results[index]);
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
    return results;
}

class NitroMediaPickerImpl final : public HybridNitroMediaPicker {
public:
    NitroMediaPickerImpl() = default;

    void capabilities(NitroError*, int64_t dartPort) override {
        mmp::postCapabilities(dartPort, mmp::makeCapabilities(false, true));
    }

    void emitProgress(int64_t stage, int64_t completed = 0, int64_t total = 0) {
        NativeProgress p;
        p.stage = stage;
        p.completed = completed;
        p.total = total;
        emit_onProgress(p.toNativeBuffer());
    }

    bool hasPendingRequest() override { return false; }

    void pickMedia(NitroCppBuffer optionsBuf, NitroError* err, int64_t dartPort) override {
        const NativePickerOptions options = NativePickerOptions::fromNative(optionsBuf);
        std::thread([this, options, err, dartPort]() {
            emitProgress(0);
            try {
                std::vector<std::string> paths = showOpenDialog(options);
                if (paths.empty()) {
                    emitProgress(3);
                    mmp::postPickedList(dartPort, {});
                    return;
                }
                if (options.selectionLimit > 0 && (int64_t)paths.size() > options.selectionLimit) {
                    paths.resize((size_t)options.selectionLimit);
                }
                emitProgress(1, 0, (int64_t)paths.size());
                ComInit com(COINIT_MULTITHREADED);
                ComPtr<IWICImagingFactory> factory;
                if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                            IID_PPV_ARGS(&factory)))) {
                    throw std::runtime_error("E_PROCESSING_FAILED: Could not create the image factory");
                }
                auto results = processPickedPaths(paths, options, factory.Get(), [this](const PickedMedia& media) {
                    emit_onPickedAsset(media.toNativeBuffer());
                });
                emitProgress(1, (int64_t)results.size(), (int64_t)paths.size());
                emitProgress(2, (int64_t)results.size(), (int64_t)paths.size());
                mmp::postPickedList(dartPort, results);
            } catch (const std::exception& e) {
                emitProgress(4);
                mmp::reportException(err, e.what());
                mmp::postNull(dartPort);
            } catch (...) {
                emitProgress(4);
                mmp::reportError(err, "E_PROCESSING_FAILED", "Unknown error while picking media");
                mmp::postNull(dartPort);
            }
        }).detach();
    }

    void captureMedia(NitroCppBuffer, NitroError* err, int64_t dartPort) override {
        emitProgress(0);
        emitProgress(4);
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
        mmp::reportError(err, "E_GALLERY_UNAVAILABLE", "Photo library gallery access is not supported on Windows");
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
        std::thread([this, bytes = std::move(bytes), ext, options, err, dartPort]() {
            emitProgress(1, 0, 1);
            try {
                ComInit com(COINIT_MULTITHREADED);
                ComPtr<IWICImagingFactory> factory;
                if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                            IID_PPV_ARGS(&factory)))) {
                    throw std::runtime_error("E_PROCESSING_FAILED: Could not create the image factory");
                }
                ComPtr<IWICStream> stream;
                if (bytes.empty() || FAILED(factory->CreateStream(&stream)) ||
                    FAILED(stream->InitializeFromMemory(const_cast<BYTE*>(bytes.data()), (DWORD)bytes.size()))) {
                    throw std::runtime_error("E_UNSUPPORTED_MEDIA: Could not read image data");
                }
                ComPtr<IWICBitmapDecoder> decoder;
                if (FAILED(factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder))) {
                    throw std::runtime_error("E_UNSUPPORTED_MEDIA: Could not decode image data");
                }
                ComPtr<IWICBitmapFrameDecode> frame;
                if (FAILED(decoder->GetFrame(0, &frame))) {
                    throw std::runtime_error("E_UNSUPPORTED_MEDIA: Could not decode image frame");
                }
                ComPtr<IWICMetadataQueryReader> reader;
                frame->GetMetadataQueryReader(&reader);
                PickedMedia result = processWicImage(factory.Get(), frame.Get(), reader.Get(), ext,
                                                     mmp::mimeForExt(ext), nullptr, &bytes, options);
                emitProgress(2, 1, 1);
                mmp::postPicked(dartPort, result);
            } catch (const std::exception& e) {
                emitProgress(4);
                mmp::reportException(err, e.what());
                mmp::postNull(dartPort);
            } catch (...) {
                emitProgress(4);
                mmp::reportError(err, "E_PROCESSING_FAILED", "Unknown error while processing image");
                mmp::postNull(dartPort);
            }
        }).detach();
    }

    void processFile(const std::string& path, NitroCppBuffer optionsBuf, NitroError* err, int64_t dartPort) override {
        const NativePickerOptions options = NativePickerOptions::fromNative(optionsBuf);
        std::thread([this, path, options, err, dartPort]() {
            emitProgress(1, 0, 1);
            try {
                const fs::path filePath = fs::path(path);
                std::error_code ec;
                if (!fs::exists(filePath, ec)) {
                    throw std::runtime_error("E_PROCESSING_FAILED: File not found: " + path);
                }
                ComInit com(COINIT_MULTITHREADED);
                const std::string ext = mmp::extOf(path);
                PickedMedia result;
                if (mmp::isVideoExt(ext)) {
                    result = processVideoFile(filePath);
                } else {
                    ComPtr<IWICImagingFactory> factory;
                    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                                IID_PPV_ARGS(&factory)))) {
                        throw std::runtime_error("E_PROCESSING_FAILED: Could not create the image factory");
                    }
                    result = processImageFile(factory.Get(), filePath, options);
                }
                emitProgress(2, 1, 1);
                mmp::postPicked(dartPort, result);
            } catch (const std::exception& e) {
                emitProgress(4);
                mmp::reportException(err, e.what());
                mmp::postNull(dartPort);
            } catch (...) {
                emitProgress(4);
                mmp::reportError(err, "E_PROCESSING_FAILED", "Unknown error while processing file");
                mmp::postNull(dartPort);
            }
        }).detach();
    }
};

NitroMediaPickerImpl g_impl;

struct AutoRegister {
    AutoRegister() { nitro_media_picker_register_impl(&g_impl); }
};
AutoRegister g_autoRegister;

}  // namespace
