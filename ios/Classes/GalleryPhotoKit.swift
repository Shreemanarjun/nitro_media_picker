import Foundation
import Photos
import UIKit
import ImageIO
import AVFoundation

/// PhotoKit implementation of the permission-gated gallery layer (iOS).
enum GalleryPhotoKit {
    private static func galleryError(_ code: String, _ message: String) -> NSError {
        MPErrors.make(code, message)
    }

    private static func hasUsageKey(_ key: String) -> Bool {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else {
            return false
        }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func mapStatus(_ status: PHAuthorizationStatus) -> NativeGalleryPermission {
        if #available(iOS 14.0, *), status == .limited {
            return .limited
        }
        switch status {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .restricted: return .restricted
        case .authorized: return .granted
        @unknown default: return .denied
        }
    }

    static func permission(request: Bool) async throws -> NativeGalleryPermission {
        let current = PHPhotoLibrary.authorizationStatus()
        if current == .notDetermined {
            guard request else { return .notDetermined }
            guard hasUsageKey("NSPhotoLibraryUsageDescription") else {
                throw galleryError(
                    "E_GALLERY_MISSING_PERMISSION",
                    "Add NSPhotoLibraryUsageDescription to Info.plist to request photo-library access"
                )
            }
            let status: PHAuthorizationStatus = await withCheckedContinuation { cont in
                if #available(iOS 14.0, *) {
                    PHPhotoLibrary.requestAuthorization(for: .readWrite) { cont.resume(returning: $0) }
                } else {
                    PHPhotoLibrary.requestAuthorization { cont.resume(returning: $0) }
                }
            }
            return mapStatus(status)
        }
        return mapStatus(current)
    }

    private static func requireReadAccess() async throws {
        switch try await permission(request: false) {
        case .granted, .limited:
            return
        case .notDetermined:
            throw galleryError(
                "E_GALLERY_PERMISSION_REQUIRED",
                "Photo library permission is required; call galleryPermission(request: true)"
            )
        case .denied:
            throw galleryError("E_GALLERY_PERMISSION_DENIED", "Photo library permission was denied")
        case .restricted:
            throw galleryError(
                "E_GALLERY_PERMISSION_RESTRICTED",
                "Photo library access is restricted on this device"
            )
        }
    }

    private static func requireAddPermission() async throws {
        let current = PHPhotoLibrary.authorizationStatus()
        if #available(iOS 14.0, *) {
            let specific = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            if specific == .authorized || specific == .limited { return }
            if specific == .denied {
                throw galleryError("E_GALLERY_PERMISSION_DENIED", "Photo library add permission was denied")
            }
            if specific == .restricted {
                throw galleryError("E_GALLERY_PERMISSION_RESTRICTED", "Photo library add access is restricted")
            }
            guard hasUsageKey("NSPhotoLibraryAddUsageDescription") else {
                throw galleryError(
                    "E_GALLERY_MISSING_PERMISSION",
                    "Add NSPhotoLibraryAddUsageDescription to Info.plist to save to the photo library"
                )
            }
            let result: PHAuthorizationStatus = await withCheckedContinuation { cont in
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { cont.resume(returning: $0) }
            }
            switch result {
            case .authorized, .limited: return
            case .restricted:
                throw galleryError("E_GALLERY_PERMISSION_RESTRICTED", "Photo library add access is restricted")
            default:
                throw galleryError("E_GALLERY_PERMISSION_DENIED", "Photo library add permission was denied")
            }
        }
        if current == .authorized || current == .limited { return }
        if current == .denied {
            throw galleryError("E_GALLERY_PERMISSION_DENIED", "Photo library add permission was denied")
        }
        if current == .restricted {
            throw galleryError("E_GALLERY_PERMISSION_RESTRICTED", "Photo library add access is restricted")
        }
        guard hasUsageKey("NSPhotoLibraryAddUsageDescription") else {
            throw galleryError(
                "E_GALLERY_MISSING_PERMISSION",
                "Add NSPhotoLibraryAddUsageDescription to Info.plist to save to the photo library"
            )
        }
        let result: PHAuthorizationStatus = await withCheckedContinuation { cont in
            PHPhotoLibrary.requestAuthorization { cont.resume(returning: $0) }
        }
        switch result {
        case .authorized, .limited: return
        case .restricted:
            throw galleryError("E_GALLERY_PERMISSION_RESTRICTED", "Photo library add access is restricted")
        default:
            throw galleryError("E_GALLERY_PERMISSION_DENIED", "Photo library add permission was denied")
        }
    }

    static func albums() throws -> [NativeGalleryAlbum] {
        let all = PHAsset.fetchAssets(with: nil).count
        let newestOptions = PHFetchOptions()
        newestOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        newestOptions.fetchLimit = 1
        let newest = PHAsset.fetchAssets(with: newestOptions).firstObject
        var out: [NativeGalleryAlbum] = [
            NativeGalleryAlbum(
                id: "",
                name: "All",
                assetCount: Int64(all),
                coverAssetId: newest?.localIdentifier ?? ""
            )
        ]
        var albums: [NativeGalleryAlbum] = []
        let collections = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .any,
            options: nil
        )
        let coverOptions = PHFetchOptions()
        coverOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        coverOptions.fetchLimit = 1
        collections.enumerateObjects { collection, _, _ in
            let count = PHAsset.fetchAssets(in: collection, options: nil).count
            let cover = PHAsset.fetchAssets(in: collection, options: coverOptions).firstObject
            albums.append(
                NativeGalleryAlbum(
                    id: collection.localIdentifier,
                    name: collection.localizedTitle ?? "Album",
                    assetCount: Int64(count),
                    coverAssetId: cover?.localIdentifier ?? ""
                )
            )
        }
        albums.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        out.append(contentsOf: albums)
        return out
    }

    static func assets(
        albumId: String,
        offset: Int64,
        limit: Int64,
        allowImages: Bool,
        allowVideos: Bool
    ) throws -> [NativeGalleryAsset] {
        guard allowImages || allowVideos else { return [] }
        let options = PHFetchOptions()
        options.sortDescriptors = [
            NSSortDescriptor(key: "creationDate", ascending: false),
            NSSortDescriptor(key: "localIdentifier", ascending: false),
        ]
        var predicates: [NSPredicate] = []
        if allowImages {
            predicates.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue))
        }
        if allowVideos {
            predicates.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue))
        }
        options.predicate =
            predicates.count == 1
            ? predicates[0]
            : NSCompoundPredicate(orPredicateWithSubpredicates: predicates)
        let fetch: PHFetchResult<PHAsset>
        if !albumId.isEmpty {
            let collections = PHAssetCollection.fetchAssetCollections(
                withLocalIdentifiers: [albumId],
                options: nil
            )
            guard let collection = collections.firstObject else {
                throw galleryError("E_GALLERY_ALBUM_NOT_FOUND", "Gallery album was not found")
            }
            fetch = PHAsset.fetchAssets(in: collection, options: options)
        } else {
            fetch = PHAsset.fetchAssets(with: options)
        }
        var out: [NativeGalleryAsset] = []
        let start = max(0, Int(offset))
        let count = max(1, Int(limit))
        if start >= fetch.count { return [] }
        let end = min(fetch.count, start + count)
        for index in start..<end {
            let asset = fetch.object(at: index)
            let resources = PHAssetResource.assetResources(for: asset)
            let resource =
                resources.first {
                    $0.type == .photo || $0.type == .video
                        || $0.type == .fullSizePhoto || $0.type == .fullSizeVideo
                } ?? resources.first
            let original = resource?.originalFilename ?? ""
            let kind: NativeMediaKind = asset.mediaType == .video ? .video : .image
            let ext = (original as NSString).pathExtension.lowercased()
            let mime: String
            if !ext.isEmpty {
                mime = MPKinds.mime(forExtension: ext)
            } else {
                mime = kind == .video ? "video/mp4" : "image/jpeg"
            }
            let createdMs: Int64
            if let date = asset.creationDate {
                createdMs = Int64((date.timeIntervalSince1970 * 1000.0).rounded())
            } else {
                createdMs = 0
            }
            out.append(
                NativeGalleryAsset(
                    id: asset.localIdentifier,
                    kind: kind,
                    fileName: original,
                    mimeType: mime,
                    width: Int64(asset.pixelWidth),
                    height: Int64(asset.pixelHeight),
                    durationMs: Int64((asset.duration * 1000.0).rounded()),
                    sizeBytes: 0,
                    createdAtMs: createdMs
                )
            )
        }
        return out
    }

    private static func fetchAsset(_ assetId: String) throws -> PHAsset {
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [assetId], options: nil)
        guard let asset = fetch.firstObject else {
            throw galleryError("E_GALLERY_ASSET_NOT_FOUND", "Gallery asset was not found")
        }
        return asset
    }

    static func thumbnail(
        assetId: String,
        maxDimension: Int64,
        quality: Double
    ) async throws -> PickedMedia {
        let asset = try fetchAsset(assetId)
        let dim = max(1, Int(maxDimension))
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        let rawImage: UIImage = try await withCheckedThrowingContinuation { cont in
            let lock = NSLock()
            var resumed = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: dim, height: dim),
                contentMode: .aspectFill,
                options: options
            ) { image, info in
                lock.lock()
                if resumed {
                    lock.unlock()
                    return
                }
                if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded {
                    lock.unlock()
                    return
                }
                resumed = true
                lock.unlock()
                if let cancelled = info?[PHImageCancelledKey] as? Bool, cancelled {
                    cont.resume(
                        throwing: galleryError(
                            "E_GALLERY_OPERATION_FAILED",
                            "Thumbnail request was cancelled"
                        )
                    )
                    return
                }
                if let error = info?[PHImageErrorKey] as? Error {
                    cont.resume(throwing: error)
                    return
                }
                if let image = image {
                    cont.resume(returning: image)
                } else {
                    cont.resume(
                        throwing: galleryError(
                            "E_GALLERY_ASSET_NOT_FOUND",
                            "Could not load thumbnail for gallery asset"
                        )
                    )
                }
            }
        }
        let longest = max(rawImage.size.width, rawImage.size.height)
        let output: UIImage
        if longest > CGFloat(dim) && longest > 0 {
            let scale = CGFloat(dim) / longest
            let target = CGSize(
                width: max(1, (rawImage.size.width * scale).rounded()),
                height: max(1, (rawImage.size.height * scale).rounded())
            )
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let renderer = UIGraphicsImageRenderer(size: target, format: format)
            output = renderer.image { _ in
                rawImage.draw(in: CGRect(origin: .zero, size: target))
            }
        } else {
            output = rawImage
        }
        guard let data = output.jpegData(compressionQuality: max(0, min(1, quality))) else {
            throw galleryError("E_GALLERY_OPERATION_FAILED", "Could not encode thumbnail")
        }
        let dest = try MPCache.uniqueURL(extension: "jpg")
        do {
            try data.write(to: dest, options: .atomic)
        } catch {
            throw galleryError(
                "E_GALLERY_OPERATION_FAILED",
                "Could not write thumbnail: \(error.localizedDescription)"
            )
        }
        let outW: Int64
        let outH: Int64
        if let cg = output.cgImage {
            outW = Int64(cg.width)
            outH = Int64(cg.height)
        } else {
            outW = Int64((output.size.width * output.scale).rounded())
            outH = Int64((output.size.height * output.scale).rounded())
        }
        return PickedMedia(
            path: dest.path,
            uri: dest.absoluteString,
            kind: .image,
            mimeType: "image/jpeg",
            width: outW,
            height: outH,
            fileSize: MPCache.fileSize(dest),
            fileName: dest.lastPathComponent,
            durationMs: 0,
            assetId: "",
            exifJson: ""
        )
    }

    static func file(assetId: String, options: NativePickerOptions) async throws -> PickedMedia {
        let asset = try fetchAsset(assetId)
        let resources = PHAssetResource.assetResources(for: asset)
        let resource =
            resources.first {
                $0.type == .video || $0.type == .fullSizeVideo
            } ?? resources.first {
                $0.type == .photo || $0.type == .fullSizePhoto
            } ?? resources.first
        guard let resource = resource else {
            throw galleryError("E_GALLERY_ASSET_NOT_FOUND", "Gallery asset has no readable file")
        }
        var ext = (resource.originalFilename as NSString).pathExtension.lowercased()
        if ext.isEmpty {
            ext = asset.mediaType == .video ? "mov" : "jpg"
        }
        let temp = MPCache.temporaryURL(extension: ext)
        defer { try? FileManager.default.removeItem(at: temp) }
        let requestOptions = PHAssetResourceRequestOptions()
        requestOptions.isNetworkAccessAllowed = true
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(
                for: resource,
                toFile: temp,
                options: requestOptions
            ) { error in
                if let error = error {
                    cont.resume(
                        throwing: galleryError(
                            "E_GALLERY_OPERATION_FAILED",
                            "Could not load gallery asset: \(error.localizedDescription)"
                        )
                    )
                } else {
                    cont.resume(returning: ())
                }
            }
        }
        if asset.mediaType == .video {
            return try await MPVideoProcessor.copyAndInspect(
                url: temp,
                maxDurationMs: options.maxVideoDurationMs
            )
        }
        return try MPImageProcessor.processFile(url: temp, options: options)
    }

    private static func performChanges(_ block: @escaping () -> Void) async throws {
        for attempt in 0..<3 {
            do {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    let blockToRun = block
                    DispatchQueue.main.async {
                        PHPhotoLibrary.shared().performChanges(blockToRun) { success, error in
                            if success {
                                cont.resume(returning: ())
                            } else if let error = error as NSError? {
                                cont.resume(
                                    throwing: galleryError(
                                        "E_GALLERY_OPERATION_FAILED",
                                        "Photo library change failed (\(error.domain) \(error.code)): \(error.localizedDescription)"
                                    )
                                )
                            } else {
                                cont.resume(
                                    throwing: galleryError(
                                        "E_GALLERY_OPERATION_FAILED",
                                        "Photo library change failed"
                                    )
                                )
                            }
                        }
                    }
                }
                return
            } catch let error as NSError {
                // 3301 is PHPhotosError.operationInterrupted, which PhotoKit
                // reports transiently right after the library becomes ready.
                if error.code == 3301 && attempt < 2 {
                    try? await Task.sleep(nanoseconds: 200_000_000 * UInt64(attempt + 1))
                    continue
                }
                throw error
            }
        }
    }

    private static func findOrCreateAlbum(named name: String) async throws -> PHAssetCollection {
        let collections = PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .any,
            options: nil
        )
        var existing: PHAssetCollection?
        collections.enumerateObjects { collection, _, stop in
            if collection.localizedTitle == name {
                existing = collection
                stop.pointee = true
            }
        }
        if let existing = existing { return existing }
        var placeholderId: String?
        try await performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
            placeholderId = request.placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let createdId = placeholderId,
              let created = PHAssetCollection.fetchAssetCollections(
                  withLocalIdentifiers: [createdId],
                  options: nil
              ).firstObject else {
            throw galleryError("E_GALLERY_OPERATION_FAILED", "Could not create gallery album")
        }
        return created
    }

    static func save(
        data: Data,
        fileExtension: String,
        fileName: String,
        albumName: String
    ) async throws -> String {
        try await requireAddPermission()
        let ext = MPKinds.normalizedExtension(fileExtension)
        let isVideo = MPKinds.isVideo(ext)
        let temp = MPCache.temporaryURL(extension: ext)
        do {
            try data.write(to: temp, options: .atomic)
        } catch {
            throw galleryError(
                "E_GALLERY_OPERATION_FAILED",
                "Could not stage gallery save: \(error.localizedDescription)"
            )
        }
        defer { try? FileManager.default.removeItem(at: temp) }
        let trimmedAlbum = albumName.trimmingCharacters(in: .whitespacesAndNewlines)
        var collection: PHAssetCollection?
        if !trimmedAlbum.isEmpty {
            collection = try await findOrCreateAlbum(named: trimmedAlbum)
        }
        var placeholderId: String?
        try await performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: isVideo ? .video : .photo, fileURL: temp, options: nil)
            if let placeholder = request.placeholderForCreatedAsset {
                placeholderId = placeholder.localIdentifier
                if let collection = collection {
                    PHAssetCollectionChangeRequest(for: collection)?.addAssets(
                        [placeholder] as NSArray
                    )
                }
            }
        }
        guard let id = placeholderId, !id.isEmpty else {
            throw galleryError("E_GALLERY_OPERATION_FAILED", "Gallery save produced no asset id")
        }
        return id
    }

    static func delete(_ assetIds: [String]) async throws -> [String] {
        try await requireReadAccess()
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: assetIds, options: nil)
        if fetch.count == 0 { return [] }
        var assets: [PHAsset] = []
        var ids: [String] = []
        fetch.enumerateObjects { asset, _, _ in
            assets.append(asset)
            ids.append(asset.localIdentifier)
        }
        do {
            try await performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
        } catch {
            // The user declined the system deletion confirmation.
            return []
        }
        return ids
    }
}
