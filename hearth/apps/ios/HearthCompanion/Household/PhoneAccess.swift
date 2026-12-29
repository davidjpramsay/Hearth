import Foundation
import Observation

@MainActor @Observable
final class PhoneAccess {
    private let store: any ControllerStore
    private let http: any HouseholdHTTP
    private(set) var home: Household?
    private(set) var connection: ControllerConnection?
    private(set) var pending: Wire.PhoneInvitationState?
    private(set) var error: HouseholdError?
    private(set) var busy = false
    private(set) var started = false
    private(set) var active = false
    private var generation = 0
    private var needsSaving = false

    init(store: any ControllerStore, http: any HouseholdHTTP) {
        self.store = store
        self.http = http
    }

    func foreground() async {
        active = true
        if !started {
            do {
                connection = try store.read()
                if error == .locked { error = nil }
                started = true
            } catch {
                self.error = .locked
                return
            }
        }
        // Returning while a cancelled request unwinds must not leave the dashboard
        // suspended until the next periodic refresh.
        while busy && active {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        }
        guard active, !Task.isCancelled else { return }
        await check()
    }

    func background() {
        active = false
        home?.suspend()
    }

    func connect(_ input: ConnectInput) async {
        guard !busy, active, started, connection == nil, input.isValid else { return }
        busy = true
        error = nil
        do {
            let api = try HearthTransport(address: input.address, http: http)
            let status = try await Self.status(api, .anonymous)
            guard input.link?.origin == nil || input.link?.origin == api.origin else {
                throw HouseholdError.invalidAddress
            }
            guard status.requiresSetup == (input.link?.kind == .setup) else { throw HouseholdError.badProof }
            let name = input.name.trimmed
            let result: HearthReply
            guard active else { throw HouseholdError.cancelled }
            if let link = input.link {
                switch link.kind {
                case .setup, .replacement:
                    let fresh = link.kind == .setup
                    result = try await api.post(
                        "/api/v1/auth/phones/owner-claims", proof: .anonymous,
                        Wire.OwnerPhoneClaim(
                            ownerKey: link.secret, phoneName: name,
                            householdName: fresh ? input.home.trimmed : nil,
                            adultName: fresh ? input.adult.trimmed : nil,
                            timezone: fresh ? input.timezone : nil))
                case .recovery:
                    result = try await api.post(
                        "/api/v1/auth/phones/recovery-claims", proof: .anonymous,
                        Wire.PhoneRecoveryClaim(
                            requestId: input.requestID, recoverySecret: link.secret, phoneName: name))
                case .invitation:
                    result = try await api.post(
                        "/api/v1/auth/phones/invitation-claims", proof: .anonymous,
                        Wire.PhoneQRClaim(invitationSecret: link.secret, phoneName: name))
                }
            } else {
                result = try await api.post(
                    "/api/v1/auth/phones/invitation-claims", proof: .anonymous,
                    Wire.PhoneCodeClaim(code: input.code.normalisedCode, phoneName: name))
            }
            if input.link == nil || input.link?.kind == .invitation {
                let invitation = try result.decode(Wire.PhoneInvitationState.self)
                let token = try result.cookie("hearth_phone_pending")
                try remember(
                    .init(
                        origin: api.origin, state: .pending, token: token, identifier: invitation.id,
                        memberID: nil, expiresAt: invitation.expiresAt))
                pending = invitation
            } else {
                try accept(result, api)
            }
        } catch {
            let issue = HouseholdError.safe(error)
            self.error =
                [.notFound, .notAllowed, .invalidInput, .expired].contains(issue) ? .badProof : issue
        }
        busy = false
        if error == nil && connection?.state == .connected { await check() }
    }

    static func status(_ api: HearthTransport, _ proof: Proof) async throws -> Wire.PasskeyAuthStatus {
        let status = try await api.get("/api/v1/auth/status", proof: proof, as: Wire.PasskeyAuthStatus.self)
        guard status.mode == "private", status.configured, status.secureOrigin,
            status.accessMethod == "phone",
            status.sharedScreen != true
        else { throw HouseholdError.privateSite }
        return status
    }

    private func remember(_ record: ControllerConnection) throws {
        guard record.isValid else { throw HouseholdError.invalidResponse }
        // Keep the result in memory if the Keychain locks during a response.
        connection = record
        needsSaving = true
        try store.save(record)
        needsSaving = false
    }

    private func accept(_ reply: HearthReply, _ api: HearthTransport) throws {
        let session = try reply.decode(Wire.PasskeySession.self)
        guard session.authenticated else { throw HouseholdError.expired }
        let token = try reply.cookie("hearth_session")
        pending = nil
        try remember(
            .init(
                origin: api.origin, state: .connected, token: token,
                identifier: session.householdId, memberID: session.memberId, expiresAt: session.expiresAt))
    }

    func check(confirmOwner: Bool = false) async {
        guard active, !busy, var saved = connection else { return }
        busy = true
        defer { busy = false }
        let expected = generation
        do {
            if needsSaving { try remember(saved) }
            let api = try HearthTransport(address: saved.origin.absoluteString, http: http)
            if saved.state == .pending {
                let invitation = try await api.get(
                    "/api/v1/auth/phones/pending", proof: saved.proof, as: Wire.PhoneInvitationState?.self)
                guard generation == expected, active else { return }
                guard let invitation, invitation.id == saved.identifier,
                    ["scanned", "approved", "connected"].contains(invitation.state)
                else { throw HouseholdError.missingApproval }
                pending = invitation
                error = nil
                guard invitation.state != "scanned" else { return }
                // An owner replacement is never an implicit consequence of a regular code entry.
                guard invitation.purpose != "recover-owner" || confirmOwner else { return }
                let reply = try await api.post(
                    "/api/v1/auth/phones/exchanges", proof: saved.proof, EmptyBody())
                guard generation == expected else { return }
                try accept(reply, api)
                guard let next = connection, active else { return }
                saved = next
            }
            if let home {
                await home.resume()
            } else {
                let context = try await Household.load(api: api, connection: saved)
                guard active, generation == expected else { return }
                home = Household(connection: saved, api: api, context: context) { [weak self] issue in
                    self?.closeDashboard(issue)
                }
            }
            if expected == generation { error = nil }
        } catch {
            guard generation == expected else { return }
            let issue = HouseholdError.safe(error)
            if issue == .expired || issue == .missingApproval {
                forget(saved.state == .pending ? .missingApproval : issue)
            } else if issue != .cancelled {
                self.error = issue
            }
        }
    }

    func cancelInvitation() {
        if !busy && connection?.state == .pending { forget(nil) }
    }

    private func closeDashboard(_ issue: HouseholdError?) {
        // A temporary server configuration change must hide household content,
        // without orphaning the owner's Keychain entry.
        guard issue == .notAllowed || issue == .privateSite else {
            forget(issue)
            return
        }
        generation += 1
        home?.invalidate()
        home = nil
        error = issue
    }

    private func forget(_ issue: HouseholdError?) {
        generation += 1
        home?.invalidate()
        home = nil
        pending = nil
        connection = nil
        needsSaving = false
        error = issue
        do { try store.remove() } catch {
            self.error = .locked
            started = false
        }
    }
}
