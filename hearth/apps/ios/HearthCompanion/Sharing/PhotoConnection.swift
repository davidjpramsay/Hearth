import CryptoKit
import Foundation
import Security

enum SharingError: Error, Equatable, LocalizedError {
    case address, storage, privateServer, unavailable, expired, disabled, rejected, invalidPhoto, access

    var errorDescription: String? {
        switch self {
        case .address: "Enter the HTTPS address shown in Manage photos, without a page or password."
        case .storage: "Unlock this iPhone and try again. Hearth couldn’t save your sharing settings."
        case .privateServer: "Use the address of your private Hearth. Sharing is unavailable on a demo."
        case .unavailable: "Can’t reach Hearth. Check your network and Hearth address, then try again."
        case .expired: "This connection has ended. Connect this iPhone again to resume."
        case .disabled: "Photos is off in Hearth. An adult can turn it back on in Modules."
        case .rejected: "Hearth couldn’t accept that request. Check the server is up to date and try again."
        case .invalidPhoto: "A favourite isn’t available yet. Hearth will try it again."
        case .access: "Full Photos access is needed to check for new favourites."
        }
    }
}

struct PhotoConnection: Codable, Sendable, Equatable {
    let origin: URL
    let secret: String
    var pending: Pairing?

    static func make(address: String) throws -> Self {
        let origin = try validatedOrigin(address)
        var random = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else {
            throw SharingError.storage
        }
        let secret = Data(random).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return Self(origin: origin, secret: "hp_" + secret)
    }

    static func validatedOrigin(_ input: String) throws -> URL {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = text.contains("://") ? text : "https://" + text
        guard !text.isEmpty, !address.contains("\\"),
            var parts = URLComponents(string: address, encodingInvalidCharacters: false),
            parts.scheme?.lowercased() == "https",
            let host = parts.host, !host.isEmpty, !host.contains("%"),
            parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
            parts.path.isEmpty || parts.percentEncodedPath == "/",
            (1...65535).contains(parts.port ?? 443)
        else { throw SharingError.address }
        parts.path = ""
        parts.scheme = "https"
        guard let url = parts.url else { throw SharingError.address }
        return url
    }

    // The same photo on two phones must not produce a shared Photos identifier.
    func fingerprint(_ value: String) -> String {
        let key = SymmetricKey(data: Data(secret.utf8))
        let hash = HMAC<SHA256>.authenticationCode(for: Data(value.utf8), using: key)
        let digits = Array("0123456789abcdef".utf8)
        return String(decoding: hash.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
    }
}

struct Pairing: Codable, Equatable, Sendable {
    let code: String
    let expiresAt: Date
}

struct PhotoCommand: Codable, Sendable {
    let requestId: String
    init(requestId: String = "request_" + UUID().uuidString.lowercased()) {
        self.requestId = requestId
    }
}

struct PhotoSession: Codable, Sendable {
    enum State: String, Codable, Sendable { case waiting, connected }
    let state: State
}

struct UploadReceipt: Codable, Sendable {
    let accepted: Bool
    let duplicate: Bool
    let replayed: Bool
}

struct VisibilityCommand: Codable, Sendable, Equatable {
    let requestId: String
    let uploadId: String
    let visible: Bool
    let revision: Int
}

struct VisibilityReceipt: Codable, Sendable {
    let accepted: Bool
}

struct DisconnectReceipt: Codable, Sendable {
    let disconnected: Bool
}

protocol PhotoClient: Sendable {
    func start(_ phone: PhotoConnection) async throws -> Pairing
    func session(_ phone: PhotoConnection) async throws -> PhotoSession.State
    func upload(_ jpeg: Data, requestID: String, on phone: PhotoConnection) async throws -> UploadReceipt
    func setVisibility(_ change: VisibilityCommand, on phone: PhotoConnection) async throws
    func disconnect(_ phone: PhotoConnection) async throws
}
