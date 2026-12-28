import Foundation
import Security

/// No image, file name, unprotected key, thumbnail or Photos identifier goes in this record.
struct SharingRecord: Codable, Equatable, Sendable {
    let connectionTag: String
    var enabled = false
    var excluded = Set<String>()
    var delivered = Set<String>()
    // A cancelled request may have reached Hearth. Reconcile it even if the heart is
    // removed before this phone receives an acknowledgement.
    var uncertainUploads = Set<String>()
    var hidden = Set<String>()
    var revision = 0
    var pendingVisibility: VisibilityCommand?
    var lastChecked: Date?

    init(phone: PhotoConnection) {
        connectionTag = phone.fingerprint("hearth.favourites.v1")
    }
}

@MainActor
protocol SharingStore: AnyObject {
    func connection() throws -> PhotoConnection?
    func save(_ phone: PhotoConnection) throws
    func record(for phone: PhotoConnection) throws -> SharingRecord
    func save(_ record: SharingRecord) throws
    func clear() throws
}

final class ProtectedSharingStore: SharingStore {
    private let folder: URL
    private var file: URL { folder.appending(path: "sharing.json") }

    init(base: URL = .applicationSupportDirectory) {
        folder = base.appending(path: "HearthFavourites", directoryHint: .isDirectory)
    }

    private var match: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.hearth.companion.favourites.v1",
            kSecAttrAccount as String: "upload",
            kSecAttrSynchronizable as String: false,
        ]
    }

    func connection() throws -> PhotoConnection? {
        var query = match
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
            let phone = try? JSONDecoder().decode(PhotoConnection.self, from: data),
            (try? PhotoConnection.validatedOrigin(phone.origin.absoluteString)) == phone.origin,
            phone.secret.wholeMatch(of: /hp_[A-Za-z0-9_-]{43}/) != nil
        else {
            throw SharingError.storage
        }
        return phone
    }

    func save(_ phone: PhotoConnection) throws {
        let values: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(phone),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(match as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            let item = match.merging(values) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SharingError.storage }
    }

    func record(for phone: PhotoConnection) throws -> SharingRecord {
        let empty = SharingRecord(phone: phone)
        guard FileManager.default.fileExists(atPath: file.path) else { return empty }
        do {
            let record = try JSONDecoder().decode(SharingRecord.self, from: Data(contentsOf: file))
            return record.connectionTag == empty.connectionTag ? record : empty
        } catch { throw SharingError.storage }
    }

    func save(_ record: SharingRecord) throws {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var directory = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let data = try JSONEncoder().encode(record)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { throw SharingError.storage }
    }

    func clear() throws {
        let status = SecItemDelete(match as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SharingError.storage }
        if FileManager.default.fileExists(atPath: file.path) {
            do { try FileManager.default.removeItem(at: file) } catch { throw SharingError.storage }
        }
    }
}
