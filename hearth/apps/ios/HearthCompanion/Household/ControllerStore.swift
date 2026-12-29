import Foundation
import Security

struct ControllerConnection: Codable, Sendable, Equatable {
    enum State: String, Codable { case pending, connected }
    let origin: URL
    let state: State
    let token: String
    let identifier: String
    let memberID: String?
    let expiresAt: String
    var proof: Proof { state == .pending ? .pending(token) : .session(token) }
    var isValid: Bool {
        (try? PhotoConnection.validatedOrigin(origin.absoluteString)) == origin && token.isPhoneToken
            && identifier.isHearthID && (state == .connected ? memberID?.isHearthID == true : memberID == nil)
            && HomeClock.instant(expiresAt) != nil
    }
}

@MainActor protocol ControllerStore: AnyObject {
    func read() throws -> ControllerConnection?
    func save(_ record: ControllerConnection) throws
    func remove() throws
}

/// Deliberately separate from the background photo upload grant.
@MainActor final class KeychainControllerStore: ControllerStore {
    private var key: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.hearth.companion.controller.v1",
            kSecAttrAccount as String: "phone",
            kSecAttrSynchronizable as String: false,
        ]
    }

    func read() throws -> ControllerConnection? {
        var query = key
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
            let record = try? JSONDecoder().decode(ControllerConnection.self, from: data),
            record.isValid
        else { throw HouseholdError.locked }
        return record
    }

    func save(_ record: ControllerConnection) throws {
        guard record.isValid else { throw HouseholdError.invalidResponse }
        let values: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(record),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(key as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(key.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw HouseholdError.locked }
    }

    func remove() throws {
        let status = SecItemDelete(key as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw HouseholdError.locked }
    }
}

struct PhoneLink: Equatable {
    enum Kind: String {
        case invitation = "connect-phone"
        case setup = "setup-phone"
        case
            replacement = "replace-owner"
        case recovery = "recover-phone"
    }
    let origin: URL
    let kind: Kind
    let secret: String

    init?(_ input: String) {
        guard input.utf8.count < 600,
            let divider = input.firstIndex(of: "#"),
            input.hasPrefix("https://"),
            let origin = try? PhotoConnection.validatedOrigin(String(input[..<divider]))
        else { return nil }
        let payload = input[input.index(after: divider)...].split(
            separator: "=", omittingEmptySubsequences: false)
        guard payload.count == 2, let kind = Kind(rawValue: String(payload[0])) else { return nil }
        let secret = String(payload[1])
        switch kind {
        case .invitation: guard secret.isPhoneToken else { return nil }
        case .recovery:
            guard secret.wholeMatch(of: /[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]/) != nil else { return nil }
        case .setup, .replacement:
            guard secret.wholeMatch(of: /[A-Za-z0-9_-]{32,160}/) != nil else { return nil }
        }
        self.origin = origin
        self.kind = kind
        self.secret = secret
    }
}

struct ConnectInput {
    var address = ""
    var name = ""
    var code = ""
    var link: PhoneLink?
    var home = ""
    var adult = ""
    var timezone = TimeZone.current.identifier
    var requestID = PhotoCommand().requestId

    var isValid: Bool {
        guard (try? PhotoConnection.validatedOrigin(address)) != nil, (1...80).contains(name.trimmed.count)
        else { return false }
        switch link?.kind {
        case .none: return code.normalisedCode.isInvitationCode
        case .setup:
            return (1...100).contains(home.trimmed.count) && (1...80).contains(adult.trimmed.count)
                && TimeZone(identifier: timezone) != nil
        default: return true
        }
    }
}
