import Foundation
import Observation

struct HomeContext: Sendable {
    let admin: Wire.AdminOverview
    let modules: Wire.ModulesConfiguration
    let clock: HomeClock
    let owner: Bool
}

@MainActor @Observable
final class Household: Identifiable {
    nonisolated let id = UUID()
    let origin: URL
    let images = HomeImages()
    private let connection: ControllerConnection
    private let api: HearthTransport
    private let end: (HouseholdError?) -> Void
    private(set) var context: HomeContext
    private(set) var revision = 0
    private(set) var problem: HouseholdError?
    private(set) var ready = true
    private(set) var refreshing = false
    private var invalid = false
    private var generation = 0
    private var suspended = false

    var base: String { "/api/v1/households/" + connection.identifier }
    var isOwner: Bool { context.owner }
    var actor: Wire.AdminActor { context.admin.actor }
    var clock: HomeClock { context.clock }
    var home: Wire.HouseholdSummary { context.admin.household }
    var members: [Wire.Member] { home.members }
    var enabled: Wire.ModuleFlags { context.modules.enabled }
    var games: Wire.GameModuleFlags { context.modules.games }
    func member(_ id: String?) -> Wire.Member? { members.first { $0.id == id } }
    func changed() { revision &+= 1 }
    func invalidate() {
        invalid = true
        images.clear()
        suspend()
    }
    func suspend() {
        generation &+= 1
        suspended = true
        ready = false
        refreshing = false
    }
    init(
        connection: ControllerConnection, api: HearthTransport, context: HomeContext,
        end: @escaping (HouseholdError?) -> Void
    ) {
        self.connection = connection
        self.api = api
        self.origin = api.origin
        self.context = context
        self.end = end
    }

    static func load(api: HearthTransport, connection: ControllerConnection) async throws -> HomeContext {
        guard connection.state == .connected, connection.origin == api.origin, connection.isValid else {
            throw HouseholdError.expired
        }
        let proof = connection.proof
        let status = try await PhoneAccess.status(api, proof)
        guard !status.requiresSetup, status.authenticated, status.actor?.id == connection.memberID,
            status.actor?.role == "adult"
        else { throw HouseholdError.expired }
        let base = "/api/v1/households/" + connection.identifier
        async let runtimeLoad = api.get("/api/v1/runtime", proof: proof, as: Wire.RuntimeContext.self)
        async let modulesLoad = api.get(base + "/modules", proof: proof, as: Wire.ModulesConfiguration.self)
        async let adminLoad = api.get(base + "/admin", proof: proof, as: Wire.AdminOverview.self)
        let (runtime, modules, admin) = try await (runtimeLoad, modulesLoad, adminLoad)
        guard !runtime.requiresSetup, runtime.mode == "private", runtime.sharedScreen != true,
            runtime.household?.id == connection.identifier, admin.household.id == connection.identifier,
            modules.householdId == connection.identifier, admin.actor.role == "adult",
            admin.actor.capabilities.contains("household.admin"), admin.actor.id == connection.memberID,
            let zone = TimeZone(identifier: runtime.timezone)
        else { throw HouseholdError.notAllowed }
        let clock = HomeClock(timezone: zone, today: runtime.localDate, weekStart: runtime.weekStart)
        return HomeContext(admin: admin, modules: modules, clock: clock, owner: status.ownerPhone == true)
    }

    // Only a foreground authorization check may resume a suspended session.
    func resume() async {
        guard !invalid else { return }
        suspended = false
        await refresh()
    }

    func refresh(onlyIfModulesChanged: Bool = false) async {
        guard !invalid, !suspended, !refreshing else { return }
        let stamp = generation
        refreshing = true
        defer { if generation == stamp { refreshing = false } }
        do {
            let next = try await Self.load(api: api, connection: connection)
            guard generation == stamp else { return }
            if next.modules.enabled.photos != enabled.photos { images.clear() }
            let reload = !onlyIfModulesChanged || next.modules != context.modules || !ready
            context = next
            ready = true
            problem = nil
            if reload { changed() }
        } catch {
            guard generation == stamp else { return }
            let issue = HouseholdError.safe(error)
            if issue == .expired || issue == .notAllowed || issue == .privateSite {
                end(issue)
            } else if issue != .cancelled {
                ready = false
                problem = issue
            }
        }
    }

    private func perform(_ request: URLRequest) async throws -> HearthReply {
        guard !invalid, !suspended, ready else { throw problem ?? .disconnected }
        let expected = generation
        do {
            let reply = try await api.exchange(request)
            guard expected == generation, !invalid else { throw HouseholdError.cancelled }
            return reply
        } catch {
            let issue = HouseholdError.safe(error)
            if expected == generation {
                if issue == .expired { end(.expired) }
                if issue == .disabled { await refresh(onlyIfModulesChanged: true) }
                if issue == .disconnected {
                    ready = false
                    problem = issue
                }
            }
            throw issue
        }
    }

    func get<T: Decodable & Sendable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        guard path.hasPrefix("/") else { throw HouseholdError.invalidAddress }
        return try await perform(api.request(base + path, proof: connection.proof)).decode(type)
    }

    func send<B: Encodable & Sendable, T: Decodable & Sendable>(
        _ path: String, _ body: B,
        method: String = "POST", as type: T.Type, timeout: TimeInterval = 30
    ) async throws -> T {
        guard path.hasPrefix("/"), ["POST", "PATCH", "PUT", "DELETE"].contains(method)
        else { throw HouseholdError.invalidAddress }
        let request = try api.request(
            base + path, proof: connection.proof, method: method,
            body: JSONEncoder().encode(body), timeout: timeout)
        return try await perform(request).decode(type)
    }

    func save<B: Encodable & Sendable>(
        _ path: String, _ body: B,
        method: String = "POST", timeout: TimeInterval = 30
    ) async throws {
        _ = try await send(path, body, method: method, as: EmptyBody.self, timeout: timeout)
    }

    func confirm() async throws {
        struct Confirmation: Decodable { let confirmed: Bool }
        let request = try api.request(
            "/api/v1/auth/phones/confirmations", proof: connection.proof,
            method: "POST", body: Data("{}".utf8))
        guard try await perform(request).decode(Confirmation.self).confirmed else {
            throw HouseholdError.confirmation
        }
    }

    func disconnect() async throws {
        guard !isOwner else { throw HouseholdError.notAllowed }
        struct Goodbye: Decodable { let signedOut: Bool }
        let request = try api.request("/api/v1/auth/sign-outs", proof: connection.proof, method: "POST")
        guard try await perform(request).decode(Goodbye.self).signedOut else {
            throw HouseholdError.invalidResponse
        }
        end(nil)
    }

    func media(_ path: String, video: Bool = false) async throws -> Data {
        guard path.hasPrefix(base + "/") else { throw HouseholdError.invalidAddress }
        let route = String(path.dropFirst(base.count).prefix { $0 != "?" })
        let valid =
            video
            ? route.wholeMatch(of: /\/fitness\/demonstrations\/[a-z0-9_-]+/) != nil
            : route.wholeMatch(
                of:
                    /\/(members\/[a-z0-9_-]+\/avatar|photo-assets\/[a-z0-9_-]+\/(display|thumbnail)|nba\/media\/(teams|players)\/[0-9]{1,20})/
            ) != nil
        guard valid else { throw HouseholdError.invalidAddress }
        let request = try api.request(
            path, proof: connection.proof, accept: video ? "video/mp4" : "image/*",
            timeout: video ? 120 : 20)
        let result = try await perform(request)
        let mime = result.response.mimeType ?? ""
        guard video ? mime == "video/mp4" : ["image/webp", "image/png", "image/jpeg"].contains(mime),
            !result.data.isEmpty
        else { throw HouseholdError.invalidResponse }
        return result.data
    }

    func uploadVideo(_ data: Data, exercise: String, command: Wire.FitnessLibraryCommand) async throws {
        guard enabled.fitness else { throw HouseholdError.disabled }
        guard exercise.isHearthID, !data.isEmpty else { throw HouseholdError.invalidInput }
        guard data.count <= PrivateClip.limit else { throw HouseholdError.tooLarge }
        var request = try api.request(
            base + "/fitness/exercises/" + exercise + "/demonstration",
            proof: connection.proof, method: "PUT", body: data, mimeType: "video/mp4", timeout: 120)
        request.setValue(command.requestId, forHTTPHeaderField: "X-Hearth-Request-Id")
        request.setValue(String(command.expectedVersion), forHTTPHeaderField: "X-Hearth-Exercise-Version")
        _ = try await perform(request).decode(EmptyBody.self)
    }
}
