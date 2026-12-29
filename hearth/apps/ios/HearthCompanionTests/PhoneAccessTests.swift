import Foundation
import XCTest

@testable import HearthCompanion

@MainActor
final class PhoneAccessTests: XCTestCase {
    typealias Server = TestHouseholdHTTP

    func testInvitationNeedsApprovalAndSurvivesRelaunchBeforeAndAfterExchange() async throws {
        let store = TestControllerStore()
        let http = Server()
        let access = PhoneAccess(store: store, http: http)
        await access.foreground()
        await access.connect(Server.invitation)
        XCTAssertEqual(store.value?.state, .pending)
        XCTAssertNil(access.home)
        let submitted = await http.requests.last
        XCTAssertEqual(submitted?.httpMethod, "POST")
        XCTAssertNil(submitted?.value(forHTTPHeaderField: "Cookie"))
        let body = try JSONDecoder().decode(Wire.PhoneCodeClaim.self, from: XCTUnwrap(submitted?.httpBody))
        XCTAssertEqual(body.code, "ABCDEF")
        XCTAssertEqual(body.phoneName, "My phone")

        let resumed = PhoneAccess(store: store, http: http)
        await resumed.foreground()
        XCTAssertNil(resumed.home)
        XCTAssertEqual(resumed.pending?.state, "scanned")
        await http.invitation("approved")
        await resumed.check()
        XCTAssertEqual(store.value, Server.connected)
        XCTAssertNil(resumed.pending)
        XCTAssertEqual(resumed.home?.actor.displayName, "Sam")
        XCTAssertEqual(resumed.home?.clock.today, "2026-08-03")
        let next = PhoneAccess(store: store, http: http)
        await next.foreground()
        let home = try XCTUnwrap(next.home)
        XCTAssertFalse(home.isOwner)
        try await home.confirm()
        try await home.disconnect()
        XCTAssertNil(store.value)
        XCTAssertNil(next.home)
        let history = await http.requests
        XCTAssertEqual(history.filter { $0.url?.path.hasSuffix("/exchanges") == true }.count, 1)
        XCTAssertTrue(
            history.allSatisfy {
                $0.httpShouldHandleCookies == false && $0.value(forHTTPHeaderField: "Authorization") == nil
            })
    }

    func testRecoveryRequiresExplicitDecisionEvenAfterOtherPhoneApproves() async {
        let http = Server()
        let access = PhoneAccess(store: TestControllerStore(), http: http)
        await access.foreground()
        await access.connect(Server.invitation)
        await http.invitation("approved", purpose: "recover-owner")
        await http.configure(owner: true)
        await access.check()
        XCTAssertEqual(access.connection?.state, .pending)
        XCTAssertNil(access.home)
        await access.check(confirmOwner: true)
        XCTAssertEqual(access.home?.isOwner, true)
        do {
            try await access.home?.disconnect()
            XCTFail("Owner can’t sign out")
        } catch { XCTAssertEqual(error as? HouseholdError, .notAllowed) }
        let history = await http.requests
        XCTAssertFalse(history.contains { $0.url?.path.hasSuffix("/sign-outs") == true })
    }

    func testUsedOrCancelledInvitationDoesNotGrantAccess() async {
        for ended in ["expired", "revoked", "cancelled", "unknown"] {
            let store = TestControllerStore()
            let http = Server()
            let access = PhoneAccess(store: store, http: http)
            await access.foreground()
            await access.connect(Server.invitation)
            await http.invitation(ended)
            await access.check()
            XCTAssertNil(store.value)
            XCTAssertEqual(access.error, .missingApproval)
            XCTAssertNil(access.home)
        }
        let http = Server()
        let access = PhoneAccess(store: TestControllerStore(), http: http)
        await access.foreground()
        await access.connect(Server.invitation)
        access.cancelInvitation()
        await http.invitation("approved")
        await access.check()
        XCTAssertNil(access.connection)
        XCTAssertNil(access.home)
    }

    func testSetupNeedsSetupQRAndHouseholdDetailsForSamePrivateServer() async throws {
        let http = Server()
        let access = PhoneAccess(store: TestControllerStore(), http: http)
        await http.configure(owner: true, needsSetup: true)
        await access.foreground()
        await access.connect(Server.invitation)
        XCTAssertEqual(access.error, .badProof)
        var input = ConnectInput(
            address: Server.address, name: "Home iPad",
            link: try XCTUnwrap(PhoneLink(Server.address + "/#setup-phone=" + Server.ticket)))
        XCTAssertFalse(input.isValid)
        input.adult = "Sam"
        input.home = "Home"
        input.timezone = "Australia/Perth"
        await access.connect(input)
        XCTAssertEqual(access.home?.isOwner, true)
        let query = await http.requests.first { $0.url?.path.hasSuffix("owner-claims") == true }
        let body = try JSONDecoder().decode(Wire.OwnerPhoneClaim.self, from: XCTUnwrap(query?.httpBody))
        XCTAssertEqual(body.householdName, "Home")
        XCTAssertEqual(body.adultName, "Sam")
        XCTAssertEqual(body.timezone, "Australia/Perth")
        XCTAssertFalse(query?.url?.absoluteString.contains(Server.ticket) ?? true)
    }

    func testRejectDemoSharedScreenWrongHouseholdOrChild() async {
        let http = Server()
        await http.configure(privateHome: false)
        for n in 0...3 {
            let store = TestControllerStore(Server.connected)
            let access = PhoneAccess(store: store, http: http)
            await access.foreground()
            XCTAssertNil(access.home)
            XCTAssertEqual(access.error, [.privateSite, .privateSite, .notAllowed, .expired][n])
            switch n {
            case 0: await http.configure(shared: true)
            case 1: await http.configure(household: "wrong")
            default: await http.configure(role: "child")
            }
        }
    }

    func testKeychainUnlockAndNetworkRecoveryDoNotIssueNewInvitation() async throws {
        let http = Server()
        let store = TestControllerStore(Server.connected)
        store.locked = true
        let access = PhoneAccess(store: store, http: http)
        await access.foreground()
        XCTAssertEqual(access.error, .locked)
        XCTAssertNil(access.home)
        store.locked = false
        await http.configure(failed: 0)
        await access.foreground()
        XCTAssertEqual(access.error, .disconnected)
        XCTAssertEqual(store.value, Server.connected)
        await http.configure()
        await access.check()
        let home = try XCTUnwrap(access.home)
        XCTAssertTrue(home.ready)
        await http.configure(failed: 503)
        await access.check()
        XCTAssertFalse(home.ready)
        XCTAssertEqual(home.problem, .service)
        let before = await http.requests.count
        do {
            try await home.save("/lists", EmptyBody())
            XCTFail("Stale write")
        } catch { XCTAssertEqual(error as? HouseholdError, .service) }
        let after = await http.requests.count
        XCTAssertEqual(before, after)
        await http.configure(games: false)
        await access.check()
        XCTAssertTrue(home.ready)
        XCTAssertFalse(Destination.games.available(home))
        XCTAssertNil(home.problem)
        await http.configure(failed: 401)
        await access.check()
        XCTAssertNil(store.value)
        XCTAssertNil(access.home)
        XCTAssertEqual(access.error, .expired)
    }

    func testExerciseClipsAreBoundToTheHouseholdAndTheLibraryVersion() async throws {
        let http = Server()
        let access = PhoneAccess(store: TestControllerStore(Server.connected), http: http)
        await access.foreground()
        let home = try XCTUnwrap(access.home)
        let exercise = "library_demo"
        let bytes = Data([1, 2, 3])
        let command = Wire.FitnessLibraryCommand(requestId: "request_upload_clip", expectedVersion: 4)
        try await home.uploadVideo(bytes, exercise: exercise, command: command)
        let last = await http.requests.last
        let upload = try XCTUnwrap(last)
        XCTAssertEqual(upload.httpMethod, "PUT")
        XCTAssertEqual(upload.httpBody, bytes)
        XCTAssertEqual(upload.value(forHTTPHeaderField: "X-Hearth-Exercise-Version"), "4")
        XCTAssertEqual(upload.value(forHTTPHeaderField: "X-Hearth-Request-Id"), command.requestId)
        XCTAssertEqual(upload.value(forHTTPHeaderField: "Content-Type"), "video/mp4")
        let path = home.base + "/fitness/demonstrations/"
        let fetched = try await home.media(path + "clip_demo", video: true)
        XCTAssertEqual(fetched, bytes)
        do {
            _ = try await home.media(path + "clip_wrongtype", video: true)
            XCTFail("Accepted other media")
        } catch { XCTAssertEqual(error as? HouseholdError, .invalidResponse) }
        let before = await http.requests.count
        do {
            _ = try await home.media(path + "clip_demo")
            XCTFail("Expected a picture")
        } catch { XCTAssertEqual(error as? HouseholdError, .invalidAddress) }
        for (id, body) in [(exercise, Data()), ("another/clip", bytes)] {
            do {
                try await home.uploadVideo(body, exercise: id, command: command)
                XCTFail("Invalid upload")
            } catch { XCTAssertEqual(error as? HouseholdError, .invalidInput) }
        }
        let after = await http.requests.count
        XCTAssertEqual(after, before)
    }

    func testSuspendedInvalidatedAndCrossHouseholdViewsCannotReadOrWrite() async throws {
        let http = Server()
        let access = PhoneAccess(store: TestControllerStore(Server.connected), http: http)
        await access.foreground()
        let home = try XCTUnwrap(access.home)
        let before = await http.requests.count
        for path in [
            "/api/v1/households/other/members/sam/avatar",
            home.base + "/admin", home.base + "/photo-assets/path/../../lists", "https://example.org",
        ] {
            do {
                _ = try await home.media(path)
                XCTFail("Allowed invalid media path")
            } catch { XCTAssertEqual(error as? HouseholdError, .invalidAddress) }
        }
        access.background()
        await access.check()
        await home.refresh()
        do {
            try await home.save("/lists", EmptyBody())
            XCTFail("Suspended write")
        } catch { XCTAssertEqual(error as? HouseholdError, .disconnected) }
        let after = await http.requests.count
        XCTAssertEqual(before, after)
        await access.foreground()
        try await home.save("/lists", EmptyBody())
        try await home.disconnect()
        await home.refresh()
        XCTAssertFalse(home.ready)
        do {
            try await home.save("/lists", EmptyBody())
            XCTFail("Old connection reused")
        } catch { XCTAssertEqual(error as? HouseholdError, .disconnected) }
    }

    func testServerConfigurationChangeHidesDashboardWithoutOrphaningOwner() async throws {
        let http = Server()
        let store = TestControllerStore(Server.connected)
        let access = PhoneAccess(store: store, http: http)
        await http.configure(owner: true)
        await access.foreground()
        let old = try XCTUnwrap(access.home)
        await http.configure(shared: true)
        await access.check()
        XCTAssertEqual(access.error, .privateSite)
        XCTAssertNil(access.home)
        XCTAssertFalse(old.ready)
        XCTAssertEqual(store.value, Server.connected)
        await http.configure(owner: true)
        await access.check()
        XCTAssertTrue(access.home?.isOwner == true)
        XCTAssertFalse(old.ready)
    }

    func testCommandRetryAfterUncertainDeliveryReusesIDUntilSuccessful() async throws {
        let http = Server()
        let access = PhoneAccess(store: TestControllerStore(Server.connected), http: http)
        await access.foreground()
        let home = try XCTUnwrap(access.home)
        var ids: [String] = []
        let action = CommandState()
        for error: HouseholdError? in [.disconnected, .service, .cancelled, .busy, nil, .conflict, nil] {
            let succeeded = await action.run(in: home) { id in
                ids.append(id)
                if let error { throw error }
            }
            XCTAssertEqual(succeeded, error == nil)
            XCTAssertEqual(action.failure, error)
        }
        XCTAssertEqual(Set(ids.prefix(5)).count, 1)
        XCTAssertEqual(Set(ids).count, 3)
        XCTAssertEqual(home.revision, 2)
    }
}
