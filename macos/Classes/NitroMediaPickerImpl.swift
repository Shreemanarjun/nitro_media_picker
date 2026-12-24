import Foundation
import AppKit
import UniformTypeIdentifiers
import AVFoundation
import ImageIO
import Combine

/// macOS implementation of HybridNitroMediaPickerProtocol.
///
/// Picking uses NSOpenPanel (no special library permission; sandboxed apps
/// need the user-selected read-only entitlement). Capturing uses
/// AVFoundation (AVCaptureSession + AVCapturePhotoOutput / MovieFileOutput).
@objc(NitroMediaPickerImpl)
public class NitroMediaPickerImpl: NSObject, HybridNitroMediaPickerProtocol, NitroMediaPickerImplementationProvider, @unchecked Sendable {
    /// The bridge finds this provider on first use, including hosts that
    /// never call a Flutter plugin registrar.
    public static func registerNitroMediaPickerImplementation() {
        NitroMediaPickerRegistry.register(NitroMediaPickerImpl())
    }

    private let busy = MPBusyLock()
    private var activeCamera: MacCameraController?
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

    // MARK: - Capabilities

    public func capabilities() async throws -> NativeCapabilities {
        return NativeCapabilities(
            canPick: true,
            canCapture: isCameraAvailable(),
            supportsVideo: true,
            supportsMultiSelect: true,
            // NSOpenPanel returns URLs in display order, not click order.
            supportsOrderedSelection: false,
            supportsHeicOutput: true,
            supportsWebpOutput: false,
            supportsVideoThumbnails: true,
            supportsVideoTrimming: true,
            supportsPendingResult: false,
            supportsExif: true,
            supportsExifWrite: true,
            supportsSaveToGallery: false,
            supportsGallery: false,
            supportsAlbums: false,
            supportsGallerySave: false,
            supportsGalleryDelete: false,
            supportsLimitedAccess: false
        )
    }

    public func hasPendingRequest() -> Bool { false }

    private func isCameraAvailable() -> Bool {
        return AVCaptureDevice.default(for: .video) != nil
    }

    // MARK: - Pick media

    public func pickMedia(options: NativePickerOptions) async throws -> [PickedMedia] {
        guard busy.tryAcquire() else {
            throw MPErrors.make("E_BUSY", "A picker or camera from nitro_media_picker is already open")
        }
        defer { busy.release() }
        emitProgress(0)
        do {
            let media = try await pickMediaImpl(options: options)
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

    private func pickMediaImpl(options: NativePickerOptions) async throws -> [PickedMedia] {
        let urls: [URL] = try await withCheckedThrowingContinuation { cont in
            DispatchQueue.main.async {
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = options.selectionLimit != 1
                panel.canCreateDirectories = false
                panel.resolvesAliases = true
                var types: [String] = []
                if options.allowImages {
                    types.append(contentsOf: ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tif", "tiff"])
                }
                if options.allowVideos {
                    types.append(contentsOf: ["mp4", "mov", "m4v", "webm", "avi", "mkv", "3gp"])
                }
                if #available(macOS 11.0, *) {
                    panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
                } else {
                    panel.allowedFileTypes = types
                }
                panel.allowsOtherFileTypes = false
                panel.title = options.allowVideos && !options.allowImages ? "Choose a video" :
                    (options.allowImages && !options.allowVideos ? "Choose a photo" : "Choose media")
                NSApp.activate(ignoringOtherApps: true)
                panel.begin { [weak self] response in
                    self?.activeCancel = nil
                    if response == .OK {
                        cont.resume(returning: panel.urls)
                    } else {
                        cont.resume(returning: [])
                    }
                }
                self.activeCancel = { [weak panel] in
                    panel?.cancel(nil)
                }
            }
        }
        if urls.isEmpty { return [] }

        var selected = urls
        if options.selectionLimit > 0 && selected.count > Int(options.selectionLimit) {
            selected = Array(selected.prefix(Int(options.selectionLimit)))
        }

        emitProgress(1, 0, Int64(selected.count))
        return try await mpProcessConcurrently(
            selected,
            onProgress: { [weak self] done, total in
                self?.emitProgress(1, Int64(done), Int64(total))
            },
            onAsset: { [weak self] media in
                self?.emitPickedAsset(media)
            }
        ) { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let ext = url.pathExtension.lowercased()
            if MPKinds.isVideo(ext) {
                guard options.allowVideos else {
                    throw MPErrors.make("E_UNSUPPORTED_MEDIA", "Picked item is not one of the requested media kinds")
                }
                return try await MPVideoProcessor.copyAndInspect(
                    url: url,
                    maxDurationMs: options.maxVideoDurationMs
                )
            }
            guard options.allowImages else {
                throw MPErrors.make("E_UNSUPPORTED_MEDIA", "Picked item is not one of the requested media kinds")
            }
            return try MPImageProcessor.processFile(url: url, options: options)
        }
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
            throw MPErrors.make("E_CAMERA_UNAVAILABLE", "This Mac has no camera available for capture")
        }
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .denied || status == .restricted {
            throw MPErrors.make("E_PERMISSION_DENIED", "Camera access was denied. Enable it in System Settings to capture media")
        }
        if status == .notDetermined {
            let granted = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                AVCaptureDevice.requestAccess(for: .video) { cont.resume(returning: $0) }
            }
            if !granted {
                throw MPErrors.make("E_PERMISSION_DENIED", "Camera access was denied")
            }
        }

        let capturedURL: URL? = try await withCheckedThrowingContinuation { cont in
            DispatchQueue.main.async {
                let controller = MacCameraController()
                self.activeCamera = controller
                var didComplete = false
                let finish: (URL?, Error?) -> Void = { [weak self] url, error in
                    if didComplete { return }
                    didComplete = true
                    self?.activeCancel = nil
                    self?.activeCamera = nil
                    if let error = error {
                        cont.resume(throwing: error)
                    } else {
                        cont.resume(returning: url)
                    }
                }
                self.activeCancel = { [weak controller] in
                    controller?.cancel()
                }
                controller.start(
                    kind: options.kind,
                    camera: options.camera,
                    maxDurationSeconds: options.maxDurationSeconds
                ) { url, error in
                    finish(url, error)
                }
            }
        }
        guard let url = capturedURL else { return [] }

        defer { try? FileManager.default.removeItem(at: url) }
        emitProgress(1, 0, 1)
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
        if options.kind == .video {
            let media = try await MPVideoProcessor.copyAndInspect(
                url: url,
                maxDurationMs: options.maxVideoDurationMs
            )
            return [media]
        }
        return [try MPImageProcessor.processFile(url: url, options: pickOptions)]
    }

    // MARK: - Gallery (not implemented on macOS)

    private func galleryUnavailable<T>() throws -> T {
        throw MPErrors.make(
            "E_GALLERY_UNAVAILABLE",
            "Photo library gallery access is not implemented on macOS"
        )
    }

    public func galleryPermission(request: Bool) async throws -> NativeGalleryPermission {
        return try galleryUnavailable()
    }

    public func galleryAlbums() async throws -> [NativeGalleryAlbum] {
        return try galleryUnavailable()
    }

    public func galleryAssets(
        albumId: String,
        offset: Int64,
        limit: Int64,
        allowImages: Bool,
        allowVideos: Bool
    ) async throws -> [NativeGalleryAsset] {
        return try galleryUnavailable()
    }

    public func galleryThumbnail(
        assetId: String,
        maxDimension: Int64,
        quality: Double
    ) async throws -> PickedMedia {
        return try galleryUnavailable()
    }

    public func galleryFile(
        assetId: String,
        options: NativePickerOptions
    ) async throws -> PickedMedia {
        return try galleryUnavailable()
    }

    public func gallerySave(
        data: Data,
        fileExtension: String,
        fileName: String,
        albumName: String
    ) async throws -> String {
        return try galleryUnavailable()
    }

    public func galleryDelete(assetIds: [String]) async throws -> [String] {
        return try galleryUnavailable()
    }

    // MARK: - Pending result / cache

    public func getPendingResult(timeoutMs: Int64) async throws -> [PickedMedia] {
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
            "Saving directly to the photo library is not supported on macOS yet; use saveAsset to copy the file"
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
}

// MARK: - macOS camera capture window (AVFoundation)

private final class MacCameraController: NSObject, AVCapturePhotoCaptureDelegate,
    AVCaptureFileOutputRecordingDelegate, NSWindowDelegate {
    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let sessionQueue = DispatchQueue(label: "dev.shreeman.nitro_media_picker.camera")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var window: NSWindow?
    private var actionButton: NSButton?
    private var statusLabel: NSTextField?
    private var completion: ((URL?, Error?) -> Void)?
    private var kind: NativeMediaKind = .image
    private var maxDuration: Int64 = 0
    private var isRecording = false
    private var durationTimer: Timer?
    private var finished = false

    func start(
        kind: NativeMediaKind,
        camera: NativeCameraDevice,
        maxDurationSeconds: Int64,
        completion: @escaping (URL?, Error?) -> Void
    ) {
        self.kind = kind
        self.maxDuration = maxDurationSeconds
        self.completion = completion

        var device: AVCaptureDevice?
        if camera == .front {
            device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        } else {
            device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        }
        if device == nil {
            device = AVCaptureDevice.default(for: .video)
        }
        guard let captureDevice = device,
              let input = try? AVCaptureDeviceInput(device: captureDevice) else {
            finish(nil, MPErrors.make("E_CAMERA_UNAVAILABLE", "No camera device could be opened"))
            return
        }

        session.beginConfiguration()
        if kind == .image {
            if session.canSetSessionPreset(.photo) { session.sessionPreset = .photo }
        } else {
            if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            finish(nil, MPErrors.make("E_PRESENTATION_FAILED", "Could not attach the camera input"))
            return
        }
        session.addInput(input)
        if kind == .image {
            guard session.canAddOutput(photoOutput) else {
                session.commitConfiguration()
                finish(nil, MPErrors.make("E_PRESENTATION_FAILED", "Could not attach the photo output"))
                return
            }
            session.addOutput(photoOutput)
        } else {
            guard session.canAddOutput(movieOutput) else {
                session.commitConfiguration()
                finish(nil, MPErrors.make("E_PRESENTATION_FAILED", "Could not attach the video output"))
                return
            }
            session.addOutput(movieOutput)
        }
        session.commitConfiguration()

        buildWindow()
        sessionQueue.async { [weak self] in
            self?.session.startRunning()
        }
    }

    private func buildWindow() {
        let width: CGFloat = 640
        let height: CGFloat = 540
        let contentRect = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = kind == .image ? "Take Photo" : "Record Video"
        window.center()
        window.delegate = self

        let content = NSView(frame: contentRect)
        window.contentView = content

        let previewFrame = NSRect(x: 0, y: 56, width: width, height: height - 56)
        let previewView = NSView(frame: previewFrame)
        previewView.wantsLayer = true
        previewView.autoresizingMask = [.width, .height]
        content.addSubview(previewView)

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.frame = previewView.bounds
        layer.videoGravity = .resizeAspect
        previewView.layer?.addSublayer(layer)
        previewLayer = layer

        let action = NSButton(
            title: kind == .image ? "Take Photo" : "Start Recording",
            target: self,
            action: #selector(onAction)
        )
        action.frame = NSRect(x: 16, y: 14, width: 160, height: 32)
        action.bezelStyle = .rounded
        content.addSubview(action)
        actionButton = action

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(onCancel))
        cancel.frame = NSRect(x: 188, y: 14, width: 100, height: 32)
        cancel.bezelStyle = .rounded
        content.addSubview(cancel)

        let label = NSTextField(labelWithString: kind == .video && maxDuration > 0
            ? "Recording stops after \(maxDuration)s"
            : "")
        label.frame = NSRect(x: 304, y: 20, width: width - 320, height: 20)
        label.autoresizingMask = [.width]
        content.addSubview(label)
        statusLabel = label

        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func onAction() {
        if kind == .image {
            actionButton?.isEnabled = false
            let settings = AVCapturePhotoSettings()
            photoOutput.capturePhoto(with: settings, delegate: self)
            return
        }
        if isRecording {
            actionButton?.isEnabled = false
            movieOutput.stopRecording()
        } else {
            let url = MPCache.temporaryURL(extension: "mov")
            isRecording = true
            actionButton?.title = "Stop Recording"
            movieOutput.startRecording(to: url, recordingDelegate: self)
            if maxDuration > 0 {
                durationTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(maxDuration), repeats: false) { [weak self] _ in
                    guard let self = self, self.isRecording else { return }
                    self.actionButton?.isEnabled = false
                    self.movieOutput.stopRecording()
                }
            }
        }
    }

    @objc private func onCancel() {
        finish(nil, nil)
    }

    func cancel() {
        if !finished {
            finish(nil, nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        if !finished {
            finish(nil, nil)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error = error {
            finish(nil, MPErrors.make("E_PROCESSING_FAILED", "Capture failed: \(error.localizedDescription)"))
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            finish(nil, MPErrors.make("E_PROCESSING_FAILED", "Capture produced no image data"))
            return
        }
        let url = MPCache.temporaryURL(extension: "jpg")
        do {
            try data.write(to: url)
            finish(url, nil)
        } catch {
            finish(nil, MPErrors.make("E_PROCESSING_FAILED", "Could not save capture: \(error.localizedDescription)"))
        }
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        if let error = error {
            let ns = error as NSError
            let finishedOK = (ns.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
            if !finishedOK {
                finish(nil, MPErrors.make("E_PROCESSING_FAILED", "Recording failed: \(error.localizedDescription)"))
                return
            }
        }
        finish(outputFileURL, nil)
    }

    private func finish(_ url: URL?, _ error: Error?) {
        if finished { return }
        finished = true
        durationTimer?.invalidate()
        durationTimer = nil
        isRecording = false
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.window?.delegate = nil
            self.window?.close()
            self.window = nil
        }
        let callback = completion
        completion = nil
        callback?(url, error)
    }
}
