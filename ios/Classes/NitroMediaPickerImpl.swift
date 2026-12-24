import Foundation
import UIKit
import PhotosUI
import AVFoundation
import ImageIO
import Combine

/// iOS implementation of HybridNitroMediaPickerProtocol.
///
/// Picking uses the system photo picker (PHPickerViewController, iOS 14+),
/// which needs no photo-library permission. Capturing uses the system camera
/// (UIImagePickerController). Files are copied into the app cache folder;
/// image resizing/re-encoding happens off the main thread through ImageIO.
@objc(NitroMediaPickerImpl)
public class NitroMediaPickerImpl: NSObject, HybridNitroMediaPickerProtocol, NitroMediaPickerImplementationProvider, @unchecked Sendable {
    /// The bridge finds this provider on first use, including hosts that
    /// never call a Flutter plugin registrar.
    public static func registerNitroMediaPickerImplementation() {
        NitroMediaPickerRegistry.register(NitroMediaPickerImpl())
    }

    private let busy = MPBusyLock()
    private var pickerDelegate: AnyObject?
    private var systemPickerDelegate: SystemPickerDelegate?
    private let progressSubject = PassthroughSubject<NativeProgress, Never>()
    private let assetSubject = PassthroughSubject<PickedMedia, Never>()
    private var activeCancel: (() -> Void)?

    public var onProgress: AnyPublisher<NativeProgress, Never> {
        progressSubject.eraseToAnyPublisher()
    }

    public var onPickedAsset: AnyPublisher<PickedMedia, Never> {
        assetSubject.eraseToAnyPublisher()
    }

    private func emitPickedAsset(_ media: PickedMedia) {
        assetSubject.send(media)
    }

    private func emitProgress(_ stage: Int64, _ completed: Int64 = 0, _ total: Int64 = 0) {
        progressSubject.send(NativeProgress(stage: stage, completed: completed, total: total))
    }

    // MARK: - Camera availability

    public func capabilities() async throws -> NativeCapabilities {
        var orderedSelection = false
        if #available(iOS 15.0, *) {
            orderedSelection = true
        }
        return NativeCapabilities(
            canPick: true,
            canCapture: isCameraAvailable(),
            supportsVideo: true,
            supportsMultiSelect: true,
            // PHPickerConfiguration.selection = .ordered on iOS 15+ preserves
            // selection order.
            supportsOrderedSelection: orderedSelection,
            supportsHeicOutput: true,
            supportsWebpOutput: false,
            supportsVideoThumbnails: true,
            supportsVideoTrimming: true,
            supportsPendingResult: false,
            supportsExif: true,
            supportsExifWrite: true,
            supportsSaveToGallery: false,
            supportsGallery: true,
            supportsAlbums: true,
            supportsGallerySave: true,
            supportsGalleryDelete: true,
            supportsLimitedAccess: true
        )
    }

    public func hasPendingRequest() -> Bool { false }

    private func isCameraAvailable() -> Bool {
        if Thread.isMainThread {
            return UIImagePickerController.isSourceTypeAvailable(.camera)
        }
        return DispatchQueue.main.sync {
            UIImagePickerController.isSourceTypeAvailable(.camera)
        }
    }

    // MARK: - Pick media

    public func pickMedia(options: NativePickerOptions) async throws -> [PickedMedia] {
        guard busy.tryAcquire() else {
            throw MPErrors.make("E_BUSY", "A picker or camera from nitro_media_picker is already open")
        }
        defer { busy.release() }
        emitProgress(0)
        do {
            let media: [PickedMedia]
            if #available(iOS 14.0, *) {
                media = try await pickWithPHPicker(options: options)
            } else {
                media = try await pickWithLegacyPicker(options: options)
            }
            if media.isEmpty {
                emitProgress(3)
            } else {
                emitProgress(2, Int64(media.count), Int64(media.count))
            }
            return media
        } catch {
            emitProgress(4)
            throw error
        }
    }

    @available(iOS 14.0, *)
    private func pickWithPHPicker(options: NativePickerOptions) async throws -> [PickedMedia] {
        let results: [PHPickerResult] = try await withCheckedThrowingContinuation { cont in
            DispatchQueue.main.async {
                guard let host = Self.topViewController() else {
                    cont.resume(throwing: MPErrors.make("E_NO_VIEW_CONTROLLER", "There is no visible view controller to present the picker from"))
                    return
                }
                var config = PHPickerConfiguration(photoLibrary: .shared())
                var filters: [PHPickerFilter] = []
                if options.allowImages { filters.append(.images) }
                if options.allowVideos { filters.append(.videos) }
                if filters.count == 1 {
                    config.filter = filters[0]
                } else if filters.count > 1 {
                    config.filter = PHPickerFilter.any(of: filters)
                }
                config.selectionLimit = options.selectionLimit <= 0 ? 0 : Int(options.selectionLimit)
                if options.orderedSelection {
                    if #available(iOS 15.0, *) {
                        config.selection = .ordered
                    }
                }
                config.preferredAssetRepresentationMode = .current

                let picker = PHPickerViewController(configuration: config)
                let delegate = PHPickerDelegate()
                var didComplete = false
                let finish: ([PHPickerResult]) -> Void = { [weak self] picked in
                    if didComplete { return }
                    didComplete = true
                    self?.pickerDelegate = nil
                    self?.activeCancel = nil
                    cont.resume(returning: picked)
                }
                delegate.onFinish = { picked in finish(picked) }
                self.pickerDelegate = delegate
                picker.delegate = delegate
                self.activeCancel = { [weak picker] in
                    picker?.dismiss(animated: true) { finish([]) }
                }
                host.present(picker, animated: true)
            }
        }
        if results.isEmpty { return [] }

        struct Input {
            let url: URL
            let kind: NativeMediaKind
            let assetId: String
        }

        var inputs: [Input] = []
        for result in results {
            let kind = kindFor(result, options: options)
            if kind == .image && !options.allowImages {
                throw MPErrors.make("E_UNSUPPORTED_MEDIA", "Picked item is not one of the requested media kinds")
            }
            if kind == .video && !options.allowVideos {
                throw MPErrors.make("E_UNSUPPORTED_MEDIA", "Picked item is not one of the requested media kinds")
            }
            let url = try await loadProviderFile(result.itemProvider, kind: kind)
            inputs.append(Input(url: url, kind: kind, assetId: result.assetIdentifier ?? ""))
        }

        emitProgress(1, 0, Int64(inputs.count))
        return try await mpProcessConcurrently(
            inputs,
            onProgress: { [weak self] done, total in
                self?.emitProgress(1, Int64(done), Int64(total))
            },
            onAsset: { [weak self] media in
                self?.emitPickedAsset(media)
            }
        ) { input in
            defer { try? FileManager.default.removeItem(at: input.url) }
            if input.kind == .video {
                return try await MPVideoProcessor.copyAndInspect(
                    url: input.url,
                    assetId: input.assetId,
                    maxDurationMs: options.maxVideoDurationMs
                )
            }
            return try MPImageProcessor.processFile(url: input.url, options: options, assetId: input.assetId)
        }
    }

    @available(iOS 14.0, *)
    private func kindFor(_ result: PHPickerResult, options: NativePickerOptions) -> NativeMediaKind {
        let provider = result.itemProvider
        let hasVideo = provider.hasItemConformingToTypeIdentifier("public.movie")
        let hasImage = provider.hasItemConformingToTypeIdentifier("public.image")
        if hasVideo && !hasImage { return .video }
        if hasImage && !hasVideo { return .image }
        if hasVideo && hasImage {
            // Live Photo: pick the still image when images are allowed.
            return options.allowImages ? .image : .video
        }
        return options.allowImages ? .image : .video
    }

    @available(iOS 14.0, *)
    private func loadProviderFile(_ provider: NSItemProvider, kind: NativeMediaKind) async throws -> URL {
        let typeId = kind == .video ? "public.movie" : "public.image"
        return try await withCheckedThrowingContinuation { cont in
            provider.loadFileRepresentation(forTypeIdentifier: typeId) { url, error in
                if let error = error {
                    cont.resume(throwing: MPErrors.make("E_PROCESSING_FAILED", "Could not load picked item: \(error.localizedDescription)"))
                    return
                }
                guard let url = url else {
                    cont.resume(throwing: MPErrors.make("E_PROCESSING_FAILED", "The picker returned no file for the selected item"))
                    return
                }
                let ext = url.pathExtension.isEmpty
                    ? (kind == .video ? "mp4" : "jpg")
                    : url.pathExtension
                let staged = MPCache.temporaryURL(extension: ext)
                do {
                    // The provider deletes its temporary file when this callback
                    // returns, so copy it now before processing asynchronously.
                    try FileManager.default.copyItem(at: url, to: staged)
                    cont.resume(returning: staged)
                } catch {
                    cont.resume(throwing: MPErrors.make("E_PROCESSING_FAILED", "Could not stage picked item: \(error.localizedDescription)"))
                }
            }
        }
    }

    /// iOS 13 fallback: single selection via UIImagePickerController.
    private func pickWithLegacyPicker(options: NativePickerOptions) async throws -> [PickedMedia] {
        let result = try await presentSystemPicker(options: options, sourceType: .photoLibrary)
        if result.canceled { return [] }
        let media = try await processPickedImageOrURL(image: result.image, url: result.url, assetId: "", pickOptions: options)
        for item in media { emitPickedAsset(item) }
        return media
    }

    // MARK: - Capture media

    public func captureMedia(options: NativeCaptureOptions) async throws -> [PickedMedia] {
        guard busy.tryAcquire() else {
            throw MPErrors.make("E_BUSY", "A picker or camera from nitro_media_picker is already open")
        }
        defer { busy.release() }
        emitProgress(0)
        do {
            let media = try await captureMediaImpl(options: options)
            for item in media { emitPickedAsset(item) }
            if media.isEmpty {
                emitProgress(3)
            } else {
                emitProgress(2, Int64(media.count), Int64(media.count))
            }
            return media
        } catch {
            emitProgress(4)
            throw error
        }
    }

    private func captureMediaImpl(options: NativeCaptureOptions) async throws -> [PickedMedia] {
        guard isCameraAvailable() else {
            throw MPErrors.make("E_CAMERA_UNAVAILABLE", "This device has no camera available for capture")
        }
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .denied || status == .restricted {
            throw MPErrors.make("E_PERMISSION_DENIED", "Camera access was denied. Enable it in Settings to capture media")
        }
        if status == .notDetermined {
            let granted = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                AVCaptureDevice.requestAccess(for: .video) { cont.resume(returning: $0) }
            }
            if !granted {
                throw MPErrors.make("E_PERMISSION_DENIED", "Camera access was denied")
            }
        }

        let pickOptions = NativePickerOptions(
            allowImages: options.kind == .image,
            allowVideos: options.kind == .video,
            selectionLimit: 1,
            orderedSelection: false,
            maxWidth: options.maxWidth,
            maxHeight: options.maxHeight,
            quality: options.quality,
            format: options.format,
            includeExif: options.includeExif,
            maxVideoDurationMs: options.maxVideoDurationMs,
            fitMode: options.fitMode,
            aspectRatio: options.aspectRatio,
            hasCrop: options.hasCrop,
            cropLeft: options.cropLeft,
            cropTop: options.cropTop,
            cropRight: options.cropRight,
            cropBottom: options.cropBottom,
            stripMetadata: options.stripMetadata,
            preserveAnimation: options.preserveAnimation
        )

        let result = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<SystemPickerResult, Error>) in
            DispatchQueue.main.async {
                guard let host = Self.topViewController() else {
                    cont.resume(throwing: MPErrors.make("E_NO_VIEW_CONTROLLER", "There is no visible view controller to present the camera from"))
                    return
                }
                let picker = UIImagePickerController()
                picker.sourceType = .camera
                picker.mediaTypes = [options.kind == .video ? "public.movie" : "public.image"]
                if options.kind == .video && options.maxDurationSeconds > 0 {
                    picker.videoMaximumDuration = TimeInterval(options.maxDurationSeconds)
                }
                if options.kind == .image {
                    if options.camera == .front && UIImagePickerController.isCameraDeviceAvailable(.front) {
                        picker.cameraDevice = .front
                    } else if options.camera == .back && UIImagePickerController.isCameraDeviceAvailable(.rear) {
                        picker.cameraDevice = .rear
                    }
                }
                let delegate = SystemPickerDelegate()
                var didComplete = false
                let finish: (SystemPickerResult) -> Void = { [weak self] picked in
                    if didComplete { return }
                    didComplete = true
                    self?.systemPickerDelegate = nil
                    self?.activeCancel = nil
                    cont.resume(returning: picked)
                }
                delegate.onFinish = { picked in finish(picked) }
                self.systemPickerDelegate = delegate
                picker.delegate = delegate
                self.activeCancel = { [weak picker] in
                    picker?.dismiss(animated: true) {
                        finish(SystemPickerResult(image: nil, url: nil, canceled: true))
                    }
                }
                host.present(picker, animated: true)
            }
        }
        if result.canceled { return [] }

        if options.kind == .video {
            guard let url = result.url else {
                throw MPErrors.make("E_PROCESSING_FAILED", "The camera returned no video")
            }
            emitProgress(1, 0, 1)
            let media = try await MPVideoProcessor.copyAndInspect(
                url: url,
                maxDurationMs: options.maxVideoDurationMs
            )
            return [media]
        }
        emitProgress(1, 0, 1)
        return try await processPickedImageOrURL(image: result.image, url: result.url, assetId: "", pickOptions: pickOptions)
    }

    private func presentSystemPicker(options: NativePickerOptions, sourceType: UIImagePickerController.SourceType) async throws -> SystemPickerResult {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<SystemPickerResult, Error>) in
            DispatchQueue.main.async {
                guard let host = Self.topViewController() else {
                    cont.resume(throwing: MPErrors.make("E_NO_VIEW_CONTROLLER", "There is no visible view controller to present the picker from"))
                    return
                }
                guard UIImagePickerController.isSourceTypeAvailable(sourceType) else {
                    cont.resume(throwing: MPErrors.make("E_PRESENTATION_FAILED", "The system picker is not available"))
                    return
                }
                let picker = UIImagePickerController()
                picker.sourceType = sourceType
                var mediaTypes: [String] = []
                if options.allowImages { mediaTypes.append("public.image") }
                if options.allowVideos { mediaTypes.append("public.movie") }
                picker.mediaTypes = mediaTypes
                let delegate = SystemPickerDelegate()
                delegate.onFinish = { [weak self] picked in
                    self?.systemPickerDelegate = nil
                    cont.resume(returning: picked)
                }
                self.systemPickerDelegate = delegate
                picker.delegate = delegate
                host.present(picker, animated: true)
            }
        }
    }

    private func processPickedImageOrURL(
        image: UIImage?,
        url: URL?,
        assetId: String,
        pickOptions: NativePickerOptions
    ) async throws -> [PickedMedia] {
        if let url = url {
            let ext = url.pathExtension.lowercased()
            if MPKinds.isVideo(ext) {
                let media = try await MPVideoProcessor.copyAndInspect(
                    url: url,
                    assetId: assetId,
                    maxDurationMs: pickOptions.maxVideoDurationMs
                )
                return [media]
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return [try MPImageProcessor.processFile(url: url, options: pickOptions, assetId: assetId)]
        }
        if let image = image {
            guard let data = image.jpegData(compressionQuality: 0.95) else {
                throw MPErrors.make("E_PROCESSING_FAILED", "Could not encode captured photo")
            }
            let temp = MPCache.temporaryURL(extension: "jpg")
            defer { try? FileManager.default.removeItem(at: temp) }
            try data.write(to: temp)
            return [try MPImageProcessor.processFile(url: temp, options: pickOptions, assetId: assetId)]
        }
        throw MPErrors.make("E_PROCESSING_FAILED", "The picker returned no media")
    }

    // MARK: - Gallery

    public func galleryPermission(request: Bool) async throws -> NativeGalleryPermission {
        return try await GalleryPhotoKit.permission(request: request)
    }

    public func galleryAlbums() async throws -> [NativeGalleryAlbum] {
        try await requireGalleryRead()
        return try GalleryPhotoKit.albums()
    }

    public func galleryAssets(
        albumId: String,
        offset: Int64,
        limit: Int64,
        allowImages: Bool,
        allowVideos: Bool
    ) async throws -> [NativeGalleryAsset] {
        try await requireGalleryRead()
        return try GalleryPhotoKit.assets(
            albumId: albumId,
            offset: offset,
            limit: limit,
            allowImages: allowImages,
            allowVideos: allowVideos
        )
    }

    public func galleryThumbnail(
        assetId: String,
        maxDimension: Int64,
        quality: Double
    ) async throws -> PickedMedia {
        try await requireGalleryRead()
        return try await GalleryPhotoKit.thumbnail(
            assetId: assetId,
            maxDimension: maxDimension,
            quality: quality
        )
    }

    public func galleryFile(
        assetId: String,
        options: NativePickerOptions
    ) async throws -> PickedMedia {
        try await requireGalleryRead()
        return try await GalleryPhotoKit.file(assetId: assetId, options: options)
    }

    public func gallerySave(
        data: Data,
        fileExtension: String,
        fileName: String,
        albumName: String
    ) async throws -> String {
        return try await GalleryPhotoKit.save(
            data: data,
            fileExtension: fileExtension,
            fileName: fileName,
            albumName: albumName
        )
    }

    public func galleryDelete(assetIds: [String]) async throws -> [String] {
        return try await GalleryPhotoKit.delete(assetIds)
    }

    private func requireGalleryRead() async throws {
        switch try await GalleryPhotoKit.permission(request: false) {
        case .granted, .limited:
            return
        case .notDetermined:
            throw MPErrors.make(
                "E_GALLERY_PERMISSION_REQUIRED",
                "Photo library permission is required; call galleryPermission(request: true)"
            )
        case .denied:
            throw MPErrors.make("E_GALLERY_PERMISSION_DENIED", "Photo library permission was denied")
        case .restricted:
            throw MPErrors.make(
                "E_GALLERY_PERMISSION_RESTRICTED",
                "Photo library access is restricted on this device"
            )
        }
    }

    // MARK: - Pending result / cache

    public func getPendingResult(timeoutMs: Int64) async throws -> [PickedMedia] {
        // The picker runs inside the app process on iOS, so there is never a
        // result left behind after an app restart.
        return []
    }

    public func videoThumbnail(path: String, timeMs: Int64, maxDimension: Int64) async throws -> PickedMedia {
        return try await mpWriteVideoThumbnail(path: path, timeMs: timeMs, maxDimension: maxDimension)
    }

    public func clearCache() async throws -> Int64 {
        return try MPCache.clear()
    }

    public func cacheDirectory() async throws -> String {
        return try MPCache.directory.path
    }

    public func pruneCache(maxAgeMs: Int64, maxBytes: Int64) async throws -> NativeCachePruneResult {
        let result = try MPCache.prune(maxAgeMs: maxAgeMs, maxBytes: maxBytes)
        return NativeCachePruneResult(removedFiles: result.removed, freedBytes: result.freed)
    }

    public func saveToGallery(path: String) async throws -> Bool {
        throw MPErrors.make(
            "E_UNSUPPORTED_OPERATION",
            "Saving directly to the photo library is not supported on iOS yet; use saveAsset to copy the file"
        )
    }

    public func cancelActivePicker() async throws -> Bool {
        if Thread.isMainThread {
            guard let cancel = activeCancel else { return false }
            activeCancel = nil
            cancel()
            return true
        }
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            DispatchQueue.main.async {
                if let cancel = self.activeCancel {
                    self.activeCancel = nil
                    cancel()
                    cont.resume(returning: true)
                } else {
                    cont.resume(returning: false)
                }
            }
        }
    }

    // MARK: - Processing hooks

    public func processEncodedImage(data: Data, fileExtension: String, options: NativePickerOptions) async throws -> PickedMedia {
        emitProgress(1, 0, 1)
        do {
            let result = try MPImageProcessor.processEncoded(data: data, fileExtension: fileExtension, options: options)
            emitProgress(2, 1, 1)
            return result
        } catch {
            emitProgress(4)
            throw error
        }
    }

    public func processFile(path: String, options: NativePickerOptions) async throws -> PickedMedia {
        emitProgress(1, 0, 1)
        do {
            let result = try await processFileImpl(path: path, options: options)
            emitProgress(2, 1, 1)
            return result
        } catch {
            emitProgress(4)
            throw error
        }
    }

    private func processFileImpl(path: String, options: NativePickerOptions) async throws -> PickedMedia {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            throw MPErrors.make("E_PROCESSING_FAILED", "File not found: \(path)")
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        if MPKinds.isVideo(ext) {
            return try await MPVideoProcessor.copyAndInspect(
                url: url,
                maxDurationMs: options.maxVideoDurationMs
            )
        }
        return try MPImageProcessor.processFile(url: url, options: options)
    }

    // MARK: - Presentation helpers

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        var current = window?.rootViewController
        while let presented = current?.presentedViewController {
            current = presented
        }
        return current
    }
}

@available(iOS 14.0, *)
private final class PHPickerDelegate: NSObject, PHPickerViewControllerDelegate {
    var onFinish: (([PHPickerResult]) -> Void)?

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [weak self] in
            self?.onFinish?(results)
        }
    }
}

private struct SystemPickerResult {
    let image: UIImage?
    let url: URL?
    let canceled: Bool
}

private final class SystemPickerDelegate: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    var onFinish: ((SystemPickerResult) -> Void)?

    func imagePickerController(
        _ picker: UIImagePickerController,
        didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
        let image = info[.originalImage] as? UIImage
        let url = (info[.mediaURL] as? URL) ?? (info[.imageURL] as? URL)
        picker.dismiss(animated: true) { [weak self] in
            self?.onFinish?(SystemPickerResult(image: image, url: url, canceled: false))
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true) { [weak self] in
            self?.onFinish?(SystemPickerResult(image: nil, url: nil, canceled: true))
        }
    }
}
