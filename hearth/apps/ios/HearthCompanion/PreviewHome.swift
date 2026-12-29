#if DEBUG
    import Foundation
    import SwiftUI

    /// Entirely in memory. These fixtures never use the Keychain, Photos or a network transport.
    @MainActor
    enum PreviewHome {
        private static var scenario: String? {
            let args = ProcessInfo.processInfo.arguments
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return "welcome" }
            guard let index = args.firstIndex(of: "--sample-hearth"), index + 1 < args.count else {
                return nil
            }
            return args[index + 1]
        }

        static var isFixture: Bool { scenario != nil }
        static func launchFixture() -> FavouritesModel? { scenario.map(make) }

        static func make(_ stage: String) -> FavouritesModel {
            let store = MemorySharingStore()
            let phone = PhotoConnection(
                origin: URL(string: "https://hearth.example.test")!,
                secret: "preview-only", pending: stage == "code" ? SampleClient.code : nil)
            if stage != "welcome" {
                store.phone = phone
                var record = SharingRecord(phone: phone)
                if stage == "sharing" || stage == "offline" {
                    record.enabled = true
                    record.delivered = Set((10...21).map { "sample-\($0)" })
                    record.excluded = Set(SampleLibrary.items.map(\.key))
                    record.lastChecked = Date()
                }
                store.saved = record
            }
            let permission: PhotoAccess =
                switch stage {
                case "access", "welcome", "code": .unknown
                case "limited": .limited
                case "denied": .denied
                case "restricted": .restricted
                default: .full
                }
            return FavouritesModel(
                library: SampleLibrary(initial: permission, shared: store.saved?.delivered ?? []),
                client: SampleClient(offline: stage == "offline"), store: store)
        }
    }

    final class MemorySharingStore: SharingStore {
        var phone: PhotoConnection?
        var saved: SharingRecord?
        func connection() throws -> PhotoConnection? { phone }
        func save(_ phone: PhotoConnection) throws { self.phone = phone }
        func record(for phone: PhotoConnection) throws -> SharingRecord {
            saved ?? SharingRecord(phone: phone)
        }
        func save(_ record: SharingRecord) throws { saved = record }
        func clear() throws {
            phone = nil
            saved = nil
        }
    }

    private struct SampleClient: PhotoClient {
        static let code = Pairing(code: "ABCDEF", expiresAt: Date(timeIntervalSinceNow: 300))
        let offline: Bool
        func start(_ phone: PhotoConnection) async throws -> Pairing { Self.code }
        func session(_ phone: PhotoConnection) async throws -> PhotoSession.State {
            if offline { throw SharingError.unavailable }
            return phone.pending == nil ? .connected : .waiting
        }
        func upload(_ jpeg: Data, requestID: String, on phone: PhotoConnection) async throws -> UploadReceipt
        {
            UploadReceipt(accepted: true, duplicate: false, replayed: false)
        }
        func setVisibility(_ change: VisibilityCommand, on phone: PhotoConnection) async throws {}
        func disconnect(_ phone: PhotoConnection) async throws {}
    }

    private struct SampleLibrary: FavouriteLibrary {
        let initial: PhotoAccess
        let shared: Set<String>
        var access: PhotoAccess { initial }
        static let items = (0..<9).map { Favourite(id: "sample-\($0)", key: "sample-\($0)") }
        func requestAccess() async -> PhotoAccess { initial }
        func favourites(for phone: PhotoConnection) async throws -> [Favourite] {
            Self.items + shared.map { Favourite(id: $0, key: $0) }
        }
        func isStillFavourite(_ item: Favourite) async -> Bool { true }
        func jpeg(_ item: Favourite, thumbnail: Bool) async throws -> Data {
            let symbols = [
                "tree.fill", "pawprint.fill", "sun.max.fill", "sailboat.fill", "leaf.fill",
                "building.2.fill", "bird.fill", "mountain.2.fill", "camera.fill",
            ]
            let index = Self.items.firstIndex(of: item) ?? 0
            return await MainActor.run {
                let rendering = ImageRenderer(
                    content: Image(systemName: symbols[index]).font(.largeTitle)
                        .foregroundStyle(.white).frame(width: 150, height: 150)
                        .background(Color(hue: Double(index) / 9, saturation: 0.42, brightness: 0.73)))
                return rendering.uiImage?.jpegData(compressionQuality: 0.85) ?? Data()
            }
        }
    }

    #Preview("Connect") { FavouritesScreen(model: PreviewHome.make("welcome")) }
    #Preview("Sharing") { FavouritesScreen(model: PreviewHome.make("sharing")).preferredColorScheme(.dark) }
#endif
