import Foundation
import AVFoundation
import CoreGraphics
import ImageIO

// Shared Apple (iOS + macOS) processing pipeline for nitro_media_picker.
// Image resizing/re-encoding runs through ImageIO (no full-size copy in
// memory); videos are copied untouched and inspected with AVFoundation.

enum MPErrors {
    static func make(_ code: String, _ message: String) -> NSError {
        NSError(domain: code, code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

final class MPBusyLock {
    private let lock = NSLock()
    private var busy = false

    func tryAcquire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if busy { return false }
        busy = true
        return true
    }

    func release() {
        lock.lock()
        busy = false
        lock.unlock()
    }
}

enum MPKinds {
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tif", "tiff"
    ]
    static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "webm", "avi", "mkv", "3gp"
    ]

    static func normalizedExtension(_ ext: String) -> String {
        switch ext.lowercased() {
        case "jpeg": return "jpg"
        case "heif": return "heic"
        case "tif": return "tiff"
        case "": return "jpg"
        default: return ext.lowercased()
        }
    }

    static func isVideo(_ ext: String) -> Bool {
        return videoExtensions.contains(ext.lowercased())
    }

    static func isImage(_ ext: String) -> Bool {
        return imageExtensions.contains(ext.lowercased())
    }

    static func mime(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "heic", "heif": return "image/heic"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "bmp": return "image/bmp"
        case "tif", "tiff": return "image/tiff"
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        case "webm": return "video/webm"
        case "avi": return "video/x-msvideo"
        case "mkv": return "video/x-matroska"
        case "3gp": return "video/3gpp"
        default: return "application/octet-stream"
        }
    }

    static func uti(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "jpg", "jpeg": return "public.jpeg"
        case "png": return "public.png"
        case "heic", "heif": return "public.heic"
        case "gif": return "com.compuserve.gif"
        case "tiff", "tif": return "public.tiff"
        case "webp": return "org.webmproject.webp"
        case "mp4", "m4v": return "public.mpeg-4"
        case "mov": return "com.apple.quicktime-movie"
        case "webm": return "org.webmproject.webm"
        default: return "public.data"
        }
    }

    static func preferredExtension(forUTI uti: String) -> String {
        switch uti {
        case "public.jpeg": return "jpg"
        case "public.png": return "png"
        case "public.heic", "public.heif": return "heic"
        case "com.compuserve.gif": return "gif"
        case "public.tiff": return "tiff"
        case "org.webmproject.webp": return "webp"
        case "public.mpeg-4": return "mp4"
        case "com.apple.quicktime-movie": return "mov"
        case "org.webmproject.webm": return "webm"
        default:
            let parts = uti.split(separator: ".")
            return parts.last.map { String($0).lowercased() } ?? "bin"
        }
    }
}

enum MPCache {
    private static let counterLock = NSLock()
    private static var counter: Int64 = 0

    static var directory: URL {
        get throws {
            let base = try FileManager.default.url(
                for: .cachesDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let dir = base.appendingPathComponent("nitro_media_picker", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
    }

    static func nextCounter() -> Int64 {
        counterLock.lock()
        defer { counterLock.unlock() }
        counter += 1
        return counter
    }

    static func uniqueURL(extension ext: String) throws -> URL {
        let dir = try self.directory
        let stamp = Int64(Date().timeIntervalSince1970 * 1000)
        return dir.appendingPathComponent("mmp_\(stamp)_\(nextCounter()).\(ext)")
    }

    static func temporaryURL(extension ext: String) -> URL {
        let stamp = Int64(Date().timeIntervalSince1970 * 1000)
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("mmp_tmp_\(stamp)_\(nextCounter()).\(ext)")
    }

    static func fileSize(_ url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    static func clear() throws -> Int64 {
        let fm = FileManager.default
        let base = try fm.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )
        let dir = base.appendingPathComponent("nitro_media_picker", isDirectory: true)
        guard fm.fileExists(atPath: dir.path) else { return 0 }
        let items = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        var removed: Int64 = 0
        for item in items {
            do {
                try fm.removeItem(at: item)
                removed += 1
            } catch {
                // Keep clearing the rest; an in-use file can be skipped.
            }
        }
        return removed
    }

    /// Removes files older than [maxAgeMs] and then the oldest remaining
    /// files until the cache is at most [maxBytes] bytes. 0 disables a limit.
    /// Returns (removedFiles, freedBytes).
    static func prune(maxAgeMs: Int64, maxBytes: Int64) throws -> (removed: Int64, freed: Int64) {
        let fm = FileManager.default
        let base = try fm.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )
        let dir = base.appendingPathComponent("nitro_media_picker", isDirectory: true)
        guard fm.fileExists(atPath: dir.path) else { return (0, 0) }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let items = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys))
        struct Entry {
            let url: URL
            let modified: Date
            let size: Int64
        }
        var entries: [Entry] = []
        for item in items {
            let values = try? item.resourceValues(forKeys: keys)
            entries.append(Entry(
                url: item,
                modified: values?.contentModificationDate ?? Date.distantPast,
                size: Int64(values?.fileSize ?? 0)
            ))
        }
        entries.sort { $0.modified < $1.modified }
        var removed: Int64 = 0
        var freed: Int64 = 0
        var remaining: [Entry] = []
        let cutoff = maxAgeMs > 0 ? Date().addingTimeInterval(-Double(maxAgeMs) / 1000.0) : nil
        for entry in entries {
            if let cutoff = cutoff, entry.modified < cutoff {
                if (try? fm.removeItem(at: entry.url)) != nil {
                    removed += 1
                    freed += entry.size
                }
            } else {
                remaining.append(entry)
            }
        }
        if maxBytes >= 0 {
            var total = remaining.reduce(Int64(0)) { $0 + $1.size }
            for entry in remaining {
                if total <= maxBytes { break }
                if (try? fm.removeItem(at: entry.url)) != nil {
                    removed += 1
                    freed += entry.size
                    total -= entry.size
                }
            }
        }
        return (removed, freed)
    }
}

enum MPImageProcessor {
    static func processFile(url: URL, options: NativePickerOptions, assetId: String = "") throws -> PickedMedia {
        var ext = url.pathExtension.lowercased()
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw MPErrors.make("E_UNSUPPORTED_MEDIA", "Unsupported or unreadable image at \(url.path)")
        }
        if ext.isEmpty || !MPKinds.isImage(ext) {
            let uti = (CGImageSourceGetType(source) as String?) ?? ""
            ext = MPKinds.normalizedExtension(MPKinds.preferredExtension(forUTI: uti))
            if !MPKinds.isImage(ext) { ext = "jpg" }
        }
        return try process(source: source, sourceURL: url, sourceData: nil, sourceExtension: ext, options: options, assetId: assetId)
    }

    static func processEncoded(data: Data, fileExtension: String, options: NativePickerOptions, assetId: String = "") throws -> PickedMedia {
        let ext = MPKinds.normalizedExtension(fileExtension)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw MPErrors.make("E_UNSUPPORTED_MEDIA", "Could not decode image data")
        }
        return try process(source: source, sourceURL: nil, sourceData: data, sourceExtension: ext, options: options, assetId: assetId)
    }

    private static func process(
        source: CGImageSource,
        sourceURL: URL?,
        sourceData: Data?,
        sourceExtension: String,
        options: NativePickerOptions,
        assetId: String
    ) throws -> PickedMedia {
        let rawProps = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?) as? [CFString: Any] ?? [:]
        let pixelWidth = (rawProps[kCGImagePropertyPixelWidth] as? NSNumber)?.int64Value ?? 0
        let pixelHeight = (rawProps[kCGImagePropertyPixelHeight] as? NSNumber)?.int64Value ?? 0
        let orientation = (rawProps[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let swaps = [5, 6, 7, 8].contains(orientation)
        let displayedWidth = swaps ? pixelHeight : pixelWidth
        let displayedHeight = swaps ? pixelWidth : pixelHeight

        let sourceUTI = (CGImageSourceGetType(source) as String?) ?? MPKinds.uti(forExtension: sourceExtension)
        let sourceExt = MPKinds.normalizedExtension(sourceExtension)
        let sourceMime = MPKinds.mime(forExtension: sourceExt)
        let sanitized = sanitizeProperties(rawProps)
        let exifJson: String = options.includeExif ? encodeJson(sanitized) : ""

        let maxW = options.maxWidth
        let maxH = options.maxHeight
        var cropLeft = options.hasCrop ? max(0.0, min(1.0, options.cropLeft)) : 0.0
        var cropTop = options.hasCrop ? max(0.0, min(1.0, options.cropTop)) : 0.0
        var cropRight = options.hasCrop ? max(0.0, min(1.0, options.cropRight)) : 1.0
        var cropBottom = options.hasCrop ? max(0.0, min(1.0, options.cropBottom)) : 1.0
        let dispW = Double(max(displayedWidth, 1))
        let dispH = Double(max(displayedHeight, 1))
        func centerCropToRatio(_ ratio: Double) {
            guard ratio > 0 else { return }
            let w = cropRight - cropLeft
            let h = cropBottom - cropTop
            let current = (w * dispW) / (h * dispH)
            if current > ratio {
                let newW = h * dispH * ratio / dispW
                let dx = (w - newW) / 2.0
                cropLeft += dx
                cropRight -= dx
            } else if current < ratio {
                let newH = w * dispW / ratio / dispH
                let dy = (h - newH) / 2.0
                cropTop += dy
                cropBottom -= dy
            }
        }
        if options.aspectRatio > 0 { centerCropToRatio(options.aspectRatio) }
        let cover = options.fitMode == 1 && maxW > 0 && maxH > 0
        if cover { centerCropToRatio(Double(maxW) / Double(maxH)) }

        let cropPxW = max(1.0, (cropRight - cropLeft) * dispW)
        let cropPxH = max(1.0, (cropBottom - cropTop) * dispH)
        var scale = 1.0
        if cover {
            scale = max(Double(maxW) / cropPxW, Double(maxH) / cropPxH)
        } else {
            if maxW > 0 && cropPxW > Double(maxW) {
                scale = min(scale, Double(maxW) / cropPxW)
            }
            if maxH > 0 && cropPxH > Double(maxH) {
                scale = min(scale, Double(maxH) / cropPxH)
            }
        }
        if scale > 1.0 { scale = 1.0 }
        let displayTargetW = max(1, Int64((cropPxW * scale).rounded()))
        let displayTargetH = max(1, Int64((cropPxH * scale).rounded()))
        let fullCrop = cropLeft <= 0 && cropTop <= 0 && cropRight >= 1 && cropBottom >= 1
        let needsReencode = options.format != .original || !fullCrop
            || displayTargetW != displayedWidth || displayTargetH != displayedHeight
            || options.stripMetadata

        // Fast path: keep the original file untouched unless a resize,
        // crop/re-encode, or metadata stripping was requested.
        if !needsReencode {
            let dest = try MPCache.uniqueURL(extension: sourceExt)
            do {
                if let sourceURL = sourceURL {
                    try FileManager.default.copyItem(at: sourceURL, to: dest)
                } else if let data = sourceData {
                    try data.write(to: dest, options: .atomic)
                } else {
                    throw MPErrors.make("E_PROCESSING_FAILED", "No image source data")
                }
            } catch {
                throw MPErrors.make("E_PROCESSING_FAILED", "Could not write image: \(error.localizedDescription)")
            }
            return PickedMedia(
                path: dest.path,
                uri: dest.absoluteString,
                kind: .image,
                mimeType: sourceMime,
                width: displayedWidth > 0 ? displayedWidth : 0,
                height: displayedHeight > 0 ? displayedHeight : 0,
                fileSize: MPCache.fileSize(dest),
                fileName: dest.lastPathComponent,
                durationMs: 0,
                assetId: assetId,
                exifJson: exifJson
            )
        }

        if options.preserveAnimation && CGImageSourceGetCount(source) > 1 {
            throw MPErrors.make(
                "E_UNSUPPORTED_OPERATION",
                "Animated images cannot be transformed while preserveAnimation is true; set preserveAnimation: false to flatten the animation"
            )
        }

        // Decode oriented pixels. Use the thumbnail path when no crop is
        // requested so ImageIO can still downsample while decoding.
        let cgImage: CGImage
        if fullCrop {
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(displayTargetW, displayTargetH),
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
                throw MPErrors.make("E_PROCESSING_FAILED", "Could not decode image for processing")
            }
            cgImage = decoded
        } else {
            let fullOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(displayedWidth, displayedHeight, 1),
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, fullOptions as CFDictionary) else {
                throw MPErrors.make("E_PROCESSING_FAILED", "Could not decode image for processing")
            }
            let decW = Double(decoded.width)
            let decH = Double(decoded.height)
            let sx = Int((cropLeft * decW).rounded())
            let sy = Int((cropTop * decH).rounded())
            let ex = Int((cropRight * decW).rounded())
            let ey = Int((cropBottom * decH).rounded())
            let cw = max(1, min(decoded.width - sx, ex - sx))
            let ch = max(1, min(decoded.height - sy, ey - sy))
            guard let cropped = decoded.cropping(to: CGRect(x: sx, y: sy, width: cw, height: ch)) else {
                throw MPErrors.make("E_PROCESSING_FAILED", "Could not crop image")
            }
            cgImage = cropped
        }

        let targetW = Int(min(displayTargetW, Int64(cgImage.width)))
        let targetH = Int(min(displayTargetH, Int64(cgImage.height)))
        let outputImage: CGImage
        if cgImage.width == targetW && cgImage.height == targetH {
            outputImage = cgImage
        } else {
            outputImage = try scaleImage(cgImage, width: targetW, height: targetH)
        }

        // Resolve output format: original keeps JPEG/PNG/HEIC when resizing,
        // everything else falls back to JPEG.
        let format = options.format
        let outUTI: String
        let outExt: String
        switch format {
        case .jpeg:
            outUTI = "public.jpeg"; outExt = "jpg"
        case .png:
            outUTI = "public.png"; outExt = "png"
        case .heic:
            outUTI = "public.heic"; outExt = "heic"
        case .webp:
            throw MPErrors.make("E_UNSUPPORTED_FORMAT", "WebP output is not supported on Apple platforms")
        case .original:
            if sourceUTI == "public.jpeg" {
                outUTI = "public.jpeg"; outExt = "jpg"
            } else if sourceUTI == "public.png" {
                outUTI = "public.png"; outExt = "png"
            } else if sourceUTI == "public.heic" || sourceUTI == "public.heif" {
                outUTI = "public.heic"; outExt = "heic"
            } else {
                outUTI = "public.jpeg"; outExt = "jpg"
            }
        }

        let dest = try MPCache.uniqueURL(extension: outExt)
        guard let destination = CGImageDestinationCreateWithURL(dest as CFURL, outUTI as CFString, 1, nil) else {
            throw MPErrors.make("E_PROCESSING_FAILED", "Could not create \(outExt) encoder")
        }
        var writeProps: [CFString: Any] = [:]
        if outUTI != "public.png" {
            writeProps[kCGImageDestinationLossyCompressionQuality] = max(0.0, min(1.0, options.quality))
        }
        if options.includeExif && !options.stripMetadata {
            // Keep original metadata groups, but the pixels are already
            // orientation-correct, so the written file is upright.
            for (key, value) in rawProps {
                writeProps[key] = value
            }
            writeProps[kCGImagePropertyOrientation] = 1
            writeProps[kCGImagePropertyPixelWidth] = outputImage.width
            writeProps[kCGImagePropertyPixelHeight] = outputImage.height
        }
        CGImageDestinationAddImage(destination, outputImage, writeProps.isEmpty ? nil : writeProps as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw MPErrors.make("E_PROCESSING_FAILED", "Could not encode image as \(outExt)")
        }

        let outMime = MPKinds.mime(forExtension: outExt)
        return PickedMedia(
            path: dest.path,
            uri: dest.absoluteString,
            kind: .image,
            mimeType: outMime,
            width: Int64(outputImage.width),
            height: Int64(outputImage.height),
            fileSize: MPCache.fileSize(dest),
            fileName: dest.lastPathComponent,
            durationMs: 0,
            assetId: assetId,
            exifJson: exifJson
        )
    }

    private static func scaleImage(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw MPErrors.make("E_PROCESSING_FAILED", "Could not create scaling context")
        }
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else {
            throw MPErrors.make("E_PROCESSING_FAILED", "Could not scale image")
        }
        return scaled
    }

    // MARK: - Metadata helpers

    private static func jsonSafe(_ value: Any) -> Any? {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue }
            let d = number.doubleValue
            if d.isNaN || d.isInfinite { return nil }
            return number
        }
        if let string = value as? String { return string }
        if let date = value as? Date {
            return ISO8601DateFormatter().string(from: date)
        }
        if let dict = value as? [CFString: Any] {
            return sanitizeProperties(dict)
        }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict {
                if let safe = jsonSafe(v) { out[k] = safe }
            }
            return out
        }
        if let array = value as? [Any] {
            return array.compactMap { jsonSafe($0) }
        }
        if let data = value as? Data {
            return data.base64EncodedString()
        }
        return nil
    }

    private static func sanitizeProperties(_ props: [CFString: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in props {
            if let safe = jsonSafe(value) {
                out[key as String] = safe
            }
        }
        return out
    }

    private static func encodeJson(_ object: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let string = String(data: data, encoding: .utf8) else { return "" }
        return string
    }
}

enum MPVideoProcessor {
    static func inspect(_ url: URL) async -> (width: Int64, height: Int64, durationMs: Int64) {
        let asset = AVURLAsset(url: url)
        var seconds = 0.0
        if #available(iOS 15.0, macOS 12.0, *) {
            if let duration = try? await asset.load(.duration) {
                seconds = duration.seconds
            }
            if let track = try? await asset.loadTracks(withMediaType: .video).first {
                let size = (try? await track.load(.naturalSize)) ?? .zero
                let transform = (try? await track.load(.preferredTransform)) ?? .identity
                let dims = displaySize(size, transform)
                return (dims.width, dims.height, max(0, Int64((seconds * 1000).rounded())))
            }
        } else {
            seconds = asset.duration.seconds
            if let track = asset.tracks(withMediaType: .video).first {
                let dims = displaySize(track.naturalSize, track.preferredTransform)
                return (dims.width, dims.height, max(0, Int64((seconds * 1000).rounded())))
            }
        }
        return (0, 0, max(0, Int64((seconds * 1000).rounded())))
    }

    private static func displaySize(_ size: CGSize, _ transform: CGAffineTransform) -> (width: Int64, height: Int64) {
        let rect = CGRect(origin: .zero, size: size).applying(transform)
        return (abs(Int64(rect.width.rounded())), abs(Int64(rect.height.rounded())))
    }

    static func copyAndInspect(url: URL, assetId: String = "", maxDurationMs: Int64 = 0) async throws -> PickedMedia {
        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension.lowercased()
        let dest = try MPCache.uniqueURL(extension: ext)
        do {
            try FileManager.default.copyItem(at: url, to: dest)
        } catch {
            throw MPErrors.make("E_PROCESSING_FAILED", "Could not copy video: \(error.localizedDescription)")
        }
        var finalURL = dest
        var finalExt = ext
        if maxDurationMs > 0 {
            let initial = await inspect(dest)
            if Int64(initial.durationMs) > maxDurationMs {
                let trimmed = try await trim(url: dest, maxDurationMs: maxDurationMs)
                try? FileManager.default.removeItem(at: dest)
                finalURL = trimmed
                finalExt = trimmed.pathExtension.isEmpty ? "mp4" : trimmed.pathExtension.lowercased()
            }
        }
        let meta = await inspect(finalURL)
        return PickedMedia(
            path: finalURL.path,
            uri: finalURL.absoluteString,
            kind: .video,
            mimeType: MPKinds.mime(forExtension: finalExt),
            width: meta.width,
            height: meta.height,
            fileSize: MPCache.fileSize(finalURL),
            fileName: finalURL.lastPathComponent,
            durationMs: meta.durationMs,
            assetId: assetId,
            exifJson: ""
        )
    }

    /// Trims a video to at most [maxDurationMs] milliseconds. Tries a
    /// passthrough export first (no re-encode) and falls back to a compatible
    /// re-encode when the container/codec cannot be remuxed.
    static func trim(url: URL, maxDurationMs: Int64) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension.lowercased()
        let range = CMTimeRange(
            start: .zero,
            duration: CMTime(value: maxDurationMs, timescale: 1000)
        )
        if let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) {
            let dest = try MPCache.uniqueURL(extension: ext)
            session.outputURL = dest
            session.outputFileType = ext == "mov" ? .mov : .mp4
            session.timeRange = range
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously { cont.resume() }
            }
            if session.status == .completed {
                return dest
            }
            try? FileManager.default.removeItem(at: dest)
        }
        guard let retry = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw MPErrors.make("E_PROCESSING_FAILED", "Could not create a video trimming session")
        }
        let dest = try MPCache.uniqueURL(extension: "mp4")
        retry.outputURL = dest
        retry.outputFileType = .mp4
        retry.timeRange = range
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            retry.exportAsynchronously { cont.resume() }
        }
        if retry.status != .completed {
            let reason = retry.error?.localizedDescription ?? "export failed"
            try? FileManager.default.removeItem(at: dest)
            throw MPErrors.make("E_PROCESSING_FAILED", "Could not trim video: \(reason)")
        }
        return dest
    }

    /// Extracts a JPEG frame at [timeMs] with its longest side at most
    /// [maxDimension] pixels. Returns the JPEG bytes and pixel dimensions.
    static func thumbnail(path: String, timeMs: Int64, maxDimension: Int64) async throws -> (data: Data, width: Int64, height: Int64) {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        var seconds = asset.duration.seconds
        if #available(iOS 15.0, macOS 12.0, *) {
            if let loaded = try? await asset.load(.duration) {
                seconds = loaded.seconds
            }
        }
        let durationMs = seconds.isFinite ? Int64((seconds * 1000).rounded()) : 0
        var targetMs = max(0, timeMs)
        if durationMs > 0 {
            targetMs = min(targetMs, durationMs - 1)
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let dimension = CGFloat(max(1, maxDimension))
        generator.maximumSize = CGSize(width: dimension, height: dimension)
        let time = CMTime(value: CMTimeValue(targetMs), timescale: 1000)
        let cgImage: CGImage
        if #available(iOS 16.0, macOS 13.0, *) {
            do {
                cgImage = try await generator.image(at: time).image
            } catch {
                throw MPErrors.make("E_PROCESSING_FAILED", "Could not extract a video frame: \(error.localizedDescription)")
            }
        } else {
            do {
                cgImage = try generator.copyCGImage(at: time, actualTime: nil)
            } catch {
                throw MPErrors.make("E_PROCESSING_FAILED", "Could not extract a video frame: \(error.localizedDescription)")
            }
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            "public.jpeg" as CFString,
            1,
            nil
        ) else {
            throw MPErrors.make("E_PROCESSING_FAILED", "Could not create JPEG encoder for thumbnail")
        }
        CGImageDestinationAddImage(destination, cgImage, [
            kCGImageDestinationLossyCompressionQuality: 0.8,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw MPErrors.make("E_PROCESSING_FAILED", "Could not encode video thumbnail")
        }
        return (data as Data, Int64(cgImage.width), Int64(cgImage.height))
    }
}

/// Processes a list of items with at most [maxConcurrent] tasks at once,
/// preserving input order in the result.
func mpProcessConcurrently<Item>(
    _ items: [Item],
    maxConcurrent: Int = 3,
    onProgress: ((Int, Int) -> Void)? = nil,
    onAsset: ((PickedMedia) -> Void)? = nil,
    _ work: @escaping (Item) async throws -> PickedMedia
) async throws -> [PickedMedia] {
    guard !items.isEmpty else { return [] }
    var results = [PickedMedia?](repeating: nil, count: items.count)
    let width = max(1, maxConcurrent)
    var start = 0
    var completed = 0
    while start < items.count {
        let end = min(start + width, items.count)
        try await withThrowingTaskGroup(of: (Int, PickedMedia).self) { group in
            for index in start..<end {
                let item = items[index]
                group.addTask {
                    let media = try await work(item)
                    return (index, media)
                }
            }
            for try await (index, media) in group {
                results[index] = media
                onAsset?(media)
                completed += 1
                onProgress?(completed, items.count)
            }
        }
        start = end
    }
    return results.compactMap { $0 }
}


/// Writes a video thumbnail to the cache folder and returns it as a cached
/// image [PickedMedia] record.
func mpWriteVideoThumbnail(path: String, timeMs: Int64, maxDimension: Int64) async throws -> PickedMedia {
    guard FileManager.default.fileExists(atPath: path) else {
        throw MPErrors.make("E_PROCESSING_FAILED", "File not found: \(path)")
    }
    let thumb = try await MPVideoProcessor.thumbnail(path: path, timeMs: timeMs, maxDimension: maxDimension)
    let dest = try MPCache.uniqueURL(extension: "jpg")
    do {
        try thumb.data.write(to: dest, options: .atomic)
    } catch {
        throw MPErrors.make("E_PROCESSING_FAILED", "Could not write thumbnail: \(error.localizedDescription)")
    }
    return PickedMedia(
        path: dest.path,
        uri: dest.absoluteString,
        kind: .image,
        mimeType: "image/jpeg",
        width: thumb.width,
        height: thumb.height,
        fileSize: MPCache.fileSize(dest),
        fileName: dest.lastPathComponent,
        durationMs: 0,
        assetId: "",
        exifJson: ""
    )
}
