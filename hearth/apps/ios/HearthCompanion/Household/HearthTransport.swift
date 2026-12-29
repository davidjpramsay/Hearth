import Foundation

enum HouseholdError: LocalizedError, Equatable {
    case invalidAddress, privateSite, missingApproval, expired, notAllowed, disconnected, invalidResponse
    case service, conflict, busy, invalidInput, disabled, locked, cancelled, notFound, tooLarge, badProof,
        confirmation
    var errorDescription: String? {
        switch self {
        case .invalidAddress: "Enter your private Hearth HTTPS address without a page, login or code."
        case .privateSite: "This address needs a private Hearth server with phone access enabled."
        case .missingApproval: "That invitation has ended. Ask for a new code in Phones & screens."
        case .expired: "This phone connection has ended. Use a new invitation to connect again."
        case .notAllowed: "This phone doesn’t have permission for that action."
        case .disconnected: "Can’t reach Hearth. Check your home network or VPN and try again."
        case .invalidResponse: "Hearth sent an unexpected response. Check the server version and try again."
        case .conflict: "Something changed. Refresh before trying again."
        case .service: "Hearth couldn’t load this service. Try again in a moment."
        case .busy: "Hearth is busy. Please wait a moment before trying again."
        case .invalidInput: "Check the details and try again."
        case .disabled: "This feature is turned off. Check Modules in More."
        case .locked: "Unlock this device to use your saved connection."
        case .cancelled: "Request cancelled."
        case .notFound: "This item is no longer available. Refresh to see changes."
        case .tooLarge: "This file is too large. Choose a smaller one."
        case .badProof: "Check the address and six letters, or ask for a fresh invitation."
        case .confirmation: "Please confirm this action again on your connected phone."
        }
    }

    static func safe(_ error: Error) -> Self {
        if let known = error as? Self { return known }
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return .cancelled }
        return .disconnected
    }
}

struct EmptyBody: Codable, Sendable {}
struct HearthReply: Sendable {
    let data: Data
    let response: HTTPURLResponse
    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch {
            throw HouseholdError.invalidResponse
        }
    }

    // Only accept Hearth’s host-only cookies. Never share the system/Safari cookie store.
    func cookie(_ name: String) throws -> String {
        guard let fields = response.value(forHTTPHeaderField: "Set-Cookie") else {
            throw HouseholdError.invalidResponse
        }
        for line in fields.split(separator: ",") {
            let parts = line.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let pair = parts.first, pair.hasPrefix(name + "=") else { continue }
            let token = String(pair.dropFirst(name.count + 1))
            let attributes = parts.dropFirst().map { $0.lowercased() }
            guard token.isPhoneToken, attributes.contains("httponly"), attributes.contains("secure"),
                attributes.contains("path=/"), attributes.contains("samesite=strict"),
                !attributes.contains(where: { $0.hasPrefix("domain=") || $0 == "max-age=0" })
            else { throw HouseholdError.invalidResponse }
            return token
        }
        throw HouseholdError.invalidResponse
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var isPhoneToken: Bool { wholeMatch(of: /[A-Za-z0-9_-]{43}/) != nil }
    var isHearthID: Bool { wholeMatch(of: /[a-z][a-z0-9_-]{2,95}/) != nil }
    var isInvitationCode: Bool { wholeMatch(of: /[A-HJ-NP-Z]{6}/) != nil }
    var normalisedCode: String {
        uppercased().filter { !$0.isWhitespace && $0 != "-" }
    }
}

enum Proof: Equatable, Sendable {
    case anonymous
    case pending(String)
    case session(String)
    var header: String? {
        switch self {
        case .anonymous: nil
        case .pending(let value): "hearth_phone_pending=" + value
        case .session(let value): "hearth_session=" + value
        }
    }
}

protocol HouseholdHTTP: Sendable {
    func exchange(_ request: URLRequest) async throws -> HearthReply
}

final class IsolatedHTTP: HouseholdHTTP {
    private let session: URLSession
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 150
        config.httpMaximumConnectionsPerHost = 5
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }
    func exchange(_ request: URLRequest) async throws -> HearthReply {
        let (data, raw) = try await session.data(for: request)
        guard let response = raw as? HTTPURLResponse, response.url == request.url else {
            throw HouseholdError.invalidResponse
        }
        return HearthReply(data: data, response: response)
    }
}

struct HearthTransport: Sendable {
    let origin: URL
    let http: any HouseholdHTTP
    init(address: String, http: any HouseholdHTTP) throws {
        guard let address = try? PhotoConnection.validatedOrigin(address),
            var parts = URLComponents(url: address, resolvingAgainstBaseURL: false),
            let host = parts.host, !host.hasSuffix(".")
        else { throw HouseholdError.invalidAddress }
        parts.host = host.lowercased()
        if parts.port == 443 { parts.port = nil }
        guard let url = parts.url else { throw HouseholdError.invalidAddress }
        self.origin = url
        self.http = http
    }

    func request(
        _ path: String, proof: Proof, method: String = "GET", body: Data? = nil,
        mimeType: String = "application/json", accept: String = "application/json",
        timeout: TimeInterval = 18
    ) throws -> URLRequest {
        let route = String(path.prefix { $0 != "?" })
        guard route.hasPrefix("/api/v1/"), !route.contains("//"),
            !route.contains(".."), !path.contains("#"), !path.contains("\\"),
            route.wholeMatch(of: /[\/A-Za-z0-9._-]+/) != nil,
            let url = URL(string: origin.absoluteString + path, encodingInvalidCharacters: false),
            url.host == origin.host, url.port == origin.port, url.scheme == "https",
            url.path == route
        else { throw HouseholdError.invalidAddress }
        switch proof {
        case .anonymous:
            guard
                route == "/api/v1/auth/status"
                    || [
                        "/api/v1/auth/phones/owner-claims", "/api/v1/auth/phones/invitation-claims",
                        "/api/v1/auth/phones/recovery-claims",
                    ].contains(route)
            else { throw HouseholdError.notAllowed }
        case .pending(let token):
            guard token.isPhoneToken,
                ["/api/v1/auth/phones/exchanges", "/api/v1/auth/phones/pending"].contains(route)
            else { throw HouseholdError.notAllowed }
        case .session(let token):
            guard token.isPhoneToken,
                route.hasPrefix("/api/v1/households/")
                    || [
                        "/api/v1/runtime", "/api/v1/auth/status", "/api/v1/auth/sign-outs",
                        "/api/v1/auth/phones/confirmations",
                    ].contains(route)
            else { throw HouseholdError.notAllowed }
        }
        var request = URLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue(proof.header, forHTTPHeaderField: "Cookie")
        if method != "GET" { request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin") }
        if let body {
            request.setValue(mimeType, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    func exchange(_ request: URLRequest) async throws -> HearthReply {
        try Task.checkCancellation()
        let reply: HearthReply
        do { reply = try await http.exchange(request) } catch { throw HouseholdError.safe(error) }
        struct Failure: Decodable {
            struct Detail: Decodable { let code: String }
            let error: Detail
        }
        let status = reply.response.statusCode
        guard (200...299).contains(status) else {
            let code = (try? reply.decode(Failure.self))?.error.code
            if code == "MODULE_DISABLED" { throw HouseholdError.disabled }
            if code == "CONFIRMATION_REQUIRED" { throw HouseholdError.confirmation }
            switch status {
            case 401: throw HouseholdError.expired
            case 403: throw HouseholdError.notAllowed
            case 404: throw HouseholdError.notFound
            case 409, 412: throw HouseholdError.conflict
            case 413: throw HouseholdError.tooLarge
            case 429: throw HouseholdError.busy
            case 400..<500: throw HouseholdError.invalidInput
            case 500...599: throw HouseholdError.service
            default: throw HouseholdError.invalidResponse
            }
        }
        return reply
    }

    func get<T: Decodable & Sendable>(_ path: String, proof: Proof, as type: T.Type) async throws -> T {
        try await exchange(request(path, proof: proof)).decode(type)
    }
    func post<T: Encodable & Sendable>(_ path: String, proof: Proof, _ value: T) async throws -> HearthReply {
        try await exchange(request(path, proof: proof, method: "POST", body: JSONEncoder().encode(value)))
    }
}
