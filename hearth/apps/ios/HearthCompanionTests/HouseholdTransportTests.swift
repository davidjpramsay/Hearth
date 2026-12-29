import Foundation
import XCTest

@testable import HearthCompanion

final class HouseholdTransportTests: XCTestCase {
    typealias Server = TestHouseholdHTTP

    func testRejectsUntrustedEntryPointsAndMalformedPairingMaterial() throws {
        for invalid in [
            "", "http://home.invalid", "https://person@home.invalid", "https://home.invalid.",
            "https://home.invalid/a", "home.invalid?url=another", "home.invalid#abc", "home.invalid:0",
        ] {
            XCTAssertThrowsError(try HearthTransport(address: invalid, http: Server()))
        }
        let api = try HearthTransport(address: "HOME.example.invalid:443/", http: Server())
        XCTAssertEqual(api.origin, Server.origin)
        for prefix in [
            "http://home.invalid/", "https://home.invalid/path", "https://home.invalid/?a=1",
            "https://user@home.invalid", "https://home.invalid/#extra", "home.invalid",
        ] {
            XCTAssertNil(PhoneLink(prefix + "#connect-phone=" + Server.ticket))
        }
        for payload in [
            "screen=" + Server.ticket, "connect-phone=ABCDEF", "replace-owner=tiny",
            "setup-phone=" + Server.ticket + "&redirect=bad", "recover-phone=" + Server.ticket,
        ] {
            XCTAssertNil(PhoneLink(Server.address + "/#" + payload))
        }
        let link = try XCTUnwrap(PhoneLink(Server.address + "/#connect-phone=" + Server.ticket))
        XCTAssertEqual(link.origin, Server.origin)
        XCTAssertEqual(link.kind, .invitation)
        XCTAssertTrue(" abc-dEf ".normalisedCode.isInvitationCode)
        for bad in ["IOABCD", "AB1234", "ABCDE", "ABCDEFG", "ĀBCDEF"] { XCTAssertFalse(bad.isInvitationCode) }
    }

    func testCookieBoundToPurposeHostAndRoot() throws {
        let attributes = "; Path=/; Secure; SameSite=Strict; HttpOnly"
        let pair = try XCTUnwrap(Proof.session(Server.ticket).header)
        for invalid in [
            pair, pair + attributes + "; Domain=example.invalid",
            pair + attributes + "; Max-Age=0", pair + "; Path=/; SameSite=Strict; HttpOnly",
            pair + "; Secure; Path=/; SameSite=Lax; HttpOnly",
            pair + "; Secure; Path=/; SameSite=Strict",
            pair + "; Secure; Path=/admin; SameSite=Strict; HttpOnly",
            "hearth_session=bad" + attributes, "other_" + pair + attributes,
        ] {
            XCTAssertThrowsError(try Server.response("/", cookie: invalid).cookie("hearth_session"))
        }
        let reply = Server.response("/", cookie: "hearth_phone_pending=; Max-Age=0, " + pair + attributes)
        XCTAssertEqual(try reply.cookie("hearth_session"), Server.ticket)
        XCTAssertThrowsError(try reply.cookie("hearth_phone_pending"))
    }

    func testOriginCannotBeDivertedAndProofTypesNeverOverlap() throws {
        let api = try HearthTransport(address: Server.address, http: Server())
        let session = Proof.session(Server.ticket)
        let pending = Proof.pending(Server.pending)
        let path = Server.base + "/lists"
        for invalid in [
            "/admin", "//evil.example.invalid/", "https://evil.example.invalid",
            path + "/../phone", path + "/%2e%2E", path + "#frag", path + "/\\", path + "//",
        ] {
            XCTAssertThrowsError(try api.request(invalid, proof: session))
        }
        XCTAssertThrowsError(try api.request(path, proof: .anonymous))
        XCTAssertThrowsError(try api.request(path, proof: pending))
        XCTAssertThrowsError(try api.request(path, proof: .session("not-valid")))
        XCTAssertThrowsError(try api.request("/api/v1/photo-companion/uploads", proof: session))
        XCTAssertThrowsError(try api.request("/api/v1/auth/phones/pending", proof: session))
        XCTAssertThrowsError(try api.request("/api/v1/auth/phones/exchanges", proof: .anonymous))
        let read = try api.request(path + "?includeCompleted=false", proof: session)
        XCTAssertNil(read.value(forHTTPHeaderField: "Origin"))
        XCTAssertEqual(read.value(forHTTPHeaderField: "Cookie"), session.header)
        XCTAssertEqual(read.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertFalse(read.httpShouldHandleCookies)
        let write = try api.request(path, proof: session, method: "PUT", body: Data("{}".utf8))
        XCTAssertEqual(write.value(forHTTPHeaderField: "Origin"), Server.address)
        XCTAssertEqual(write.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        XCTAssertEqual(write.url?.host, Server.origin.host)
    }

    func testErrorHandlingDoesNotEchoServerContentOrURLs() async throws {
        let api = try HearthTransport(address: Server.address, http: ErrorResponder())
        for (status, issue) in [
            (400, HouseholdError.invalidInput), (401, .expired), (403, .notAllowed),
            (404, .notFound), (409, .conflict), (412, .conflict), (413, .tooLarge),
            (429, .busy), (503, .service), (302, .invalidResponse), (421, .disabled), (422, .confirmation),
        ] {
            do {
                _ = try await api.exchange(
                    api.request(Server.base + "/" + String(status), proof: .session(Server.ticket)))
                XCTFail("Unexpected success")
            } catch {
                XCTAssertEqual(error as? HouseholdError, issue)
                XCTAssertFalse(error.localizedDescription.contains("personal"))
                XCTAssertFalse(error.localizedDescription.contains(Server.address))
            }
        }
    }

    func testRequiredNullsAndOptionalKeysNeverDrift() throws {
        let update = Wire.UpdateReminderRequest(
            requestId: "command", title: "A reminder", dueLocalDate: nil, dueAt: nil, hasDueTime: false)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(update)) as? [String: Any])
        XCTAssertTrue(json["dueLocalDate"] is NSNull)
        XCTAssertTrue(json["dueAt"] is NSNull)
        XCTAssertNil(json["expectedDetails"])
        let step = Wire.MorningStep(id: "step", title: "Get ready")
        let rendered = try JSONSerialization.jsonObject(with: JSONEncoder().encode(step)) as? [String: String]
        XCTAssertEqual(rendered, ["id": "step", "title": "Get ready"])
    }

    func testAssistantApprovalContainsOnlyDisclosedModulesAndActiveScreens() throws {
        func device(
            _ id: String, type: String = "television", status: String = "connected", revoked: String? = nil
        ) -> Wire.PairedDevice {
            .init(
                id: id, name: "Test", type: type, status: status, scopes: [], pairedAt: Server.expiry,
                lastSeenAt: nil, revokedAt: revoked)
        }
        let screens = [
            device("kitchen"), device("pending", status: "pending"), device("old", status: "revoked"),
            device("gone", revoked: Server.expiry), device("phone", type: "phone"),
        ]
        let request = try Wire.BridgePairingApproval.make(code: "ABCDEF", screens: screens, key: "request")
        XCTAssertEqual(request.screenIds, ["kitchen"])
        XCTAssertTrue(
            request.shareCalendar && request.shareChores && request.controlChores && request.controlModules)
        XCTAssertEqual(
            Set(request.moduleIds),
            Set([
                "calendar", "weather", "reminders", "chores", "lists", "meals",
                "home", "photos", "games", "notices", "dailyVerse", "nba", "morningRoutine",
                "afternoonRoutine", "fitness",
            ]))
        XCTAssertThrowsError(try Wire.BridgePairingApproval.make(code: "ioabcd", screens: [], key: "request"))
        XCTAssertThrowsError(
            try Wire.BridgePairingApproval.make(code: "ABCDEF", screens: screens + screens, key: "request"))
        XCTAssertThrowsError(
            try Wire.BridgePairingApproval.make(
                code: "ABCDEF", screens: (0...20).map { device("screen_\($0)") }, key: "request"))
    }
}

private struct ErrorResponder: HouseholdHTTP {
    func exchange(_ request: URLRequest) async throws -> HearthReply {
        let status = Int(request.url?.lastPathComponent ?? "") ?? 500
        let code = status == 421 ? "MODULE_DISABLED" : status == 422 ? "CONFIRMATION_REQUIRED" : "REJECTED"
        let data = try JSONEncoder().encode(["error": ["code": code, "message": "personal details"]])
        return TestHouseholdHTTP.response("/", data: data, status: status)
    }
}
