import Foundation
import Photos
import UIKit
import os

actor PhotoKitLibrary: FavouriteLibrary {
    nonisolated var access: PhotoAccess {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .notDetermined: .unknown
        case .authorized: .full
        case .limited: .limited
        case .restricted: .restricted
        case .denied: .denied
        @unknown default: .denied
        }
    }

    func requestAccess() async -> PhotoAccess {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return access
    }

    private func options() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        options.includeAssetSourceTypes = [.typeUserLibrary]
        options.predicate = NSPredicate(format: "favorite == YES")
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return options
    }

    func favourites(for phone: PhotoConnection) throws -> [Favourite] {
        guard access == .full else { throw SharingError.access }
        let result = PHAsset.fetchAssets(with: .image, options: options())
        var items = [Favourite]()
        items.reserveCapacity(result.count)
        for index in 0..<result.count {
            try Task.checkCancellation()
            let asset = result.object(at: index)
            guard Self.eligible(asset) else { continue }
            let id = asset.localIdentifier
            items.append(Favourite(id: id, key: phone.fingerprint("photo:" + id)))
        }
        guard access == .full else { throw SharingError.access }
        return items
    }

    private static func eligible(_ asset: PHAsset) -> Bool {
        asset.isFavorite && !asset.isHidden && asset.mediaType == .image
            && asset.sourceType.contains(.typeUserLibrary)
    }

    private func current(_ item: Favourite) -> PHAsset? {
        guard access == .full,
            let asset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: options()).firstObject,
            Self.eligible(asset)
        else { return nil }
        return asset
    }

    func isStillFavourite(_ item: Favourite) -> Bool { current(item) != nil }

    func jpeg(_ item: Favourite, thumbnail: Bool) async throws -> Data {
        guard let asset = current(item) else { throw SharingError.invalidPhoto }
        let settings = PHImageRequestOptions()
        settings.isNetworkAccessAllowed = !thumbnail
        settings.version = .current
        settings.deliveryMode = .highQualityFormat
        settings.resizeMode = .exact
        let edge: CGFloat = thumbnail ? 240 : 3840
        let job = ImageRequest()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { result in
                guard job.begin(result) else { return }
                let request = PHImageManager.default().requestImage(
                    for: asset, targetSize: CGSize(width: edge, height: edge),
                    contentMode: .aspectFit, options: settings
                ) { image, info in
                    if info?[PHImageCancelledKey] as? Bool == true {
                        job.finish(.failure(CancellationError()))
                    } else if info?[PHImageErrorKey] != nil || image == nil {
                        job.finish(.failure(SharingError.invalidPhoto))
                    } else if info?[PHImageResultIsDegradedKey] as? Bool != true, let image {
                        // PhotoKit can deliver on any queue. Keep raster work off the main actor.
                        Task.detached(priority: .utility) {
                            job.finish(Result { try DisplayJPEG.encode(image, maxEdge: edge) })
                        }
                    }
                }
                job.register(request)
            }
        } onCancel: {
            job.cancel()
        }
    }
}

// A completion can race request registration, cancellation or late iCloud callbacks.
private final class ImageRequest: Sendable {
    private struct State {
        var result: CheckedContinuation<Data, Error>?
        var id: PHImageRequestID?
        var cancelled = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func begin(_ result: CheckedContinuation<Data, Error>) -> Bool {
        let run = state.withLock {
            guard !$0.cancelled else { return false }
            $0.result = result
            return true
        }
        if !run { result.resume(throwing: CancellationError()) }
        return run
    }

    func register(_ request: PHImageRequestID) {
        let cancelled = state.withLock {
            $0.id = request
            return $0.cancelled
        }
        if cancelled { PHImageManager.default().cancelImageRequest(request) }
    }

    func finish(_ value: Result<Data, Error>) {
        let continuation = state.withLock {
            let result = $0.result
            $0.result = nil
            return result
        }
        continuation?.resume(with: value)
    }

    func cancel() {
        let request = state.withLock {
            $0.cancelled = true
            return $0.id
        }
        finish(.failure(CancellationError()))
        if let request { PHImageManager.default().cancelImageRequest(request) }
    }
}

enum DisplayJPEG {
    static func encode(_ image: UIImage, maxEdge: CGFloat) throws -> Data {
        try autoreleasepool {
            let original = image.size
            guard original.width > 0, original.height > 0 else { throw SharingError.invalidPhoto }
            let factor = min(image.scale, maxEdge / max(original.width, original.height))
            let size = CGSize(
                width: max(1, (original.width * factor).rounded()),
                height: max(1, (original.height * factor).rounded()))
            let format = UIGraphicsImageRendererFormat()
            format.opaque = true
            format.scale = 1
            format.preferredRange = .standard
            // Draw pixels onto an empty surface. Source EXIF, GPS, filenames and Live Photo
            // resources never enter the upload, including for an edited or rotated HEIC.
            let bytes = UIGraphicsImageRenderer(size: size, format: format)
                .jpegData(withCompressionQuality: 0.86) { context in
                    let rect = CGRect(origin: .zero, size: size)
                    context.cgContext.setFillColor(gray: 1, alpha: 1)
                    context.cgContext.fill(rect)
                    image.draw(in: rect)
                }
            guard !bytes.isEmpty, bytes.count <= 25 * 1024 * 1024 else { throw SharingError.invalidPhoto }
            return bytes
        }
    }
}

final class PhotoChangeObserver: NSObject, PHPhotoLibraryChangeObserver, Sendable {
    private let update: @Sendable @MainActor () -> Void

    init(update: @escaping @Sendable @MainActor () -> Void) {
        self.update = update
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in update() }
    }
}
