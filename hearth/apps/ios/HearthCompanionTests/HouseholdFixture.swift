import Foundation

@testable import HearthCompanion

@MainActor
final class TestControllerStore: ControllerStore {
    var value: ControllerConnection?
    var locked = false
    init(_ value: ControllerConnection? = nil) { self.value = value }
    func read() throws -> ControllerConnection? {
        guard !locked else { throw HouseholdError.locked }
        return value
    }
    func save(_ value: ControllerConnection) throws {
        guard !locked else { throw HouseholdError.locked }
        self.value = value
    }
    func remove() throws { value = nil }
}

/// Synthetic responses only. Every route checks the proof used by the client.
actor TestHouseholdHTTP: HouseholdHTTP {
    static let address = "https://home.example.invalid"
    static let origin = URL(string: address)!
    static let pending = String(repeating: "b", count: 43)
    static let ticket = String(repeating: "a", count: 43)
    static let base = "/api/v1/households/family"
    static let expiry = "2099-10-02T17:42:00.000Z"
    static let connected = ControllerConnection(
        origin: origin, state: .connected, token: ticket, identifier: "family", memberID: "sam",
        expiresAt: expiry)
    static let invitation = ConnectInput(address: address, name: "My phone", code: "abc-def")

    var requests: [URLRequest] = []
    private var state = "scanned"
    private var purpose: String?
    private var role = "adult"
    private var household = "family"
    private var owner = false
    private var failed: Int?
    private var games = true
    private var needsSetup = false
    private var privateHome = true
    private var sharedScreen = false

    func invitation(_ status: String, purpose: String? = nil) {
        state = status
        self.purpose = purpose
    }

    func configure(
        role: String = "adult", household: String = "family", owner: Bool = false,
        failed: Int? = nil, games: Bool = true, needsSetup: Bool = false,
        privateHome: Bool = true, shared: Bool = false
    ) {
        self.role = role
        self.household = household
        self.owner = owner
        self.failed = failed
        self.games = games
        self.needsSetup = needsSetup
        self.privateHome = privateHome
        sharedScreen = shared
    }

    static func response(
        _ path: String, data: Data = Data("{}".utf8), status: Int = 200, cookie: String? = nil
    ) -> HearthReply {
        var headers = ["Content-Type": "application/json"]
        headers["Set-Cookie"] = cookie
        return HearthReply(
            data: data,
            response: HTTPURLResponse(
                url: URL(string: address + path)!,
                statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!)
    }

    func exchange(_ request: URLRequest) throws -> HearthReply {
        requests.append(request)
        guard let path = request.url?.path else { throw URLError(.badURL) }
        if let failed {
            if failed == 0 { throw URLError(.notConnectedToInternet) }
            return Self.response(path, status: failed)
        }
        let proof = request.value(forHTTPHeaderField: "Cookie")
        let anonymous = proof == nil
        let session = Proof.session(Self.ticket).header
        let pending = Proof.pending(Self.pending).header
        func ok<T: Encodable>(_ value: T, cookie: String? = nil) throws -> HearthReply {
            Self.response(
                path, data: try JSONEncoder().encode(value),
                cookie: cookie.map { $0 + "; Path=/; HttpOnly; Secure; SameSite=Strict" })
        }
        let invite = Wire.PhoneInvitationState(
            id: "invitation", state: state, adultName: "Sam",
            phoneName: "My phone", expiresAt: Self.expiry, purpose: purpose)
        switch path {
        case "/api/v1/auth/status" where anonymous || proof == session:
            return try ok(
                Wire.PasskeyAuthStatus(
                    accessMethod: "phone", ownerPhone: owner,
                    mode: privateHome ? "private" : "demo", sharedScreen: sharedScreen, configured: true,
                    secureOrigin: true, requiresSetup: needsSetup, authenticated: !anonymous,
                    actor: anonymous ? nil : .init(id: "sam", displayName: "Sam", role: role)))
        case "/api/v1/auth/phones/invitation-claims" where anonymous:
            return try ok(invite, cookie: pending)
        case "/api/v1/auth/phones/pending" where proof == pending:
            return try ok(invite)
        case "/api/v1/auth/phones/exchanges" where proof == pending,
            "/api/v1/auth/phones/owner-claims" where anonymous,
            "/api/v1/auth/phones/recovery-claims" where anonymous:
            needsSetup = false
            return try ok(
                Wire.PasskeySession(
                    authenticated: true, householdId: "family", memberId: "sam",
                    displayName: "Sam", expiresAt: Self.expiry), cookie: session)
        default: break
        }
        guard proof == session else { return Self.response(path, status: 401) }
        let zone = "Australia/Perth"
        switch path {
        case "/api/v1/runtime":
            return try ok(
                Wire.RuntimeContext(
                    mode: "private", generatedAt: "2026-08-02T18:00:00Z",
                    household: .init(id: household, name: "Home", timezone: zone, locale: "en-AU"),
                    timezone: zone, locale: "en-AU", localDate: "2026-08-03", weekStart: "2026-08-03",
                    currentMonth: "2026-08", requiresSetup: false))
        case Self.base + "/admin":
            return try ok(
                Wire.AdminOverview(
                    household: .init(
                        id: household, name: "Home", timezone: zone,
                        locale: "en-AU", mode: "private", members: []),
                    actor: .init(
                        id: "sam", displayName: "Sam", role: role, capabilities: ["household.admin"]),
                    pairedDevices: [], pendingPairings: [], integrations: [], recentAudit: [], localOnly: true
                ))
        case Self.base + "/modules":
            return try ok(
                Wire.ModulesConfiguration(
                    householdId: household,
                    enabled: .init(
                        calendar: true, weather: true, reminders: true, chores: true, lists: true,
                        meals: true, home: true, photos: true, games: games, notices: true, dailyVerse: true,
                        nba: true, morningRoutine: true, afternoonRoutine: true, fitness: true),
                    games: .init(connections: true, connectFour: false, wordGuess: true)))
        case "/api/v1/auth/sign-outs": return try ok(["signedOut": true])
        case "/api/v1/auth/phones/confirmations": return try ok(["confirmed": true])
        case Self.base + "/fitness/exercises/library_demo/demonstration":
            return try ok(EmptyBody())
        case Self.base + "/fitness/demonstrations/clip_demo":
            return HearthReply(
                data: Data([1, 2, 3]),
                response: HTTPURLResponse(
                    url: request.url!, statusCode: 200,
                    httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "video/mp4"])!)
        case Self.base + "/fitness/demonstrations/clip_wrongtype":
            return try ok(EmptyBody())
        case Self.base + "/lists",
            Self.base + "/morning-routine/completion", Self.base + "/afternoon-routine/completion",
            Self.base + "/chore-occurrences/daily/completions",
            Self.base + "/chore-occurrences/daily/completion-reversals":
            return try ok(EmptyBody())
        default: return Self.response(path, status: 404)
        }
    }
}
