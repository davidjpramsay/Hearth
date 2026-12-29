import ImageIO
import SwiftUI

@MainActor final class HomeImages {
    private let cache = NSCache<NSString, UIImage>()
    init() {
        cache.totalCostLimit = 24 * 1024 * 1024
        cache.countLimit = 100
    }
    func clear() { cache.removeAllObjects() }
    func load(path: String, size: Int, home: Household) async throws -> UIImage {
        let key = "\(size)|\(path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let data = try await home.media(path)
        try Task.checkCancellation()
        guard let image = await Self.sample(data, size: size) else { throw HouseholdError.invalidResponse }
        try Task.checkCancellation()
        if size < 1400, home.ready {
            cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height) * 4)
        }
        return image
    }

    nonisolated static func sample(_ data: Data, size: Int) async -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
            let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct FamilyImage<Fallback: View>: View {
    let path: String
    var size = 900
    var mode = ContentMode.fill
    @ViewBuilder var fallback: () -> Fallback
    @Environment(Household.self) private var home
    @State private var image: UIImage?
    @State private var loadedPath = ""
    @State private var failed = false

    var body: some View {
        ZStack {
            if loadedPath == path, let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: mode)
            } else if failed || size <= 180 || !path.hasPrefix(home.base + "/") {
                fallback()
            } else {
                ProgressView()
            }
        }.task(id: "\(path)-\(home.ready)-\(failed ? home.revision : 0)") {
            guard home.ready, path.hasPrefix(home.base + "/"), loadedPath != path || image == nil else {
                return
            }
            if path != loadedPath {
                image = nil
                loadedPath = path
                failed = false
            }
            do {
                let next = try await home.images.load(path: path, size: size, home: home)
                try Task.checkCancellation()
                image = next
                failed = false
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

struct Avatar: View {
    let name: String
    let path: String
    let tint: Color
    var size: CGFloat

    init(_ member: Wire.Member, size: CGFloat = 38) {
        self.init(member.displayName, path: member.avatarUrl, color: member.color, size: size)
    }

    init(_ name: String, path: String, color: String, size: CGFloat = 38) {
        self.name = name
        self.path = path
        self.tint = Color(hearth: color)
        self.size = size
    }
    var body: some View {
        FamilyImage(path: path, size: 160) {
            ZStack {
                tint.opacity(0.20)
                Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.44, weight: .bold))
            }
        }.frame(width: size, height: size).clipShape(.circle)
            .overlay { Circle().strokeBorder(tint.opacity(0.4), lineWidth: 1.2) }
            .accessibilityHidden(true)
    }
}
