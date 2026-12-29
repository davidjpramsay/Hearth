import Foundation
import XCTest

@testable import HearthCompanion

@MainActor
final class HouseholdCommandTests: XCTestCase {
    private let view = Wire.MorningOverview(
        householdId: "family", generatedAt: "2026-08-03T02:00:00Z",
        timezone: "Australia/Perth", localDate: "2026-08-03", isWeekday: true, profileId: "schoolDays",
        countdownEnabled: false, settingsRevision: 7, startTime: "07:00", endTime: "08:00", people: [])
    private let step = Wire.MorningProgress(
        id: "step", title: "Water the herbs", isCompleted: false, version: 3)

    func testLinkedChoresUseTheSameOccurrenceAndNeverMakeASeparateRoutineTick() async throws {
        let http = TestHouseholdHTTP()
        let access = PhoneAccess(store: TestControllerStore(TestHouseholdHTTP.connected), http: http)
        await access.foreground()
        let home = try XCTUnwrap(access.home)
        var linked = step
        linked.choreTemplateId = "herbs"
        linked.chore = .init(occurrenceId: "daily", completionId: nil, locked: false)
        try await home.toggleStep(linked, member: "kai", view: view, afternoon: false, requestID: "complete")
        linked.chore?.completionId = "completed"
        linked.isCompleted = true
        try await home.toggleStep(linked, member: "kai", view: view, afternoon: true, requestID: "reopen")
        let requests = await http.requests.filter { $0.httpMethod == "POST" }
        XCTAssertEqual(
            requests.compactMap { $0.url?.lastPathComponent }, ["completions", "completion-reversals"])
        let reversal = try JSONDecoder().decode(
            Wire.CompletionReversalRequest.self, from: XCTUnwrap(requests.last?.httpBody))
        XCTAssertEqual(reversal.completionId, "completed")
        XCTAssertEqual(reversal.requestId, "reopen")
    }

    func testMissingLockedOrOldChoreCannotBeCompleted() async throws {
        let http = TestHouseholdHTTP()
        let access = PhoneAccess(store: TestControllerStore(TestHouseholdHTTP.connected), http: http)
        await access.foreground()
        let home = try XCTUnwrap(access.home)
        var linked = step
        linked.choreTemplateId = "herbs"
        var stale = view
        stale.localDate = "2026-08-02"
        for n in 0..<4 {
            do {
                try await home.toggleStep(
                    linked, member: "kai", view: n == 3 ? stale : view, afternoon: true, requestID: "blocked")
                XCTFail("Invalid completion")
            } catch {
                XCTAssertEqual(error as? HouseholdError, n == 1 ? .notAllowed : .conflict)
            }
            linked.chore = .init(occurrenceId: "daily", completionId: n == 1 ? "other" : nil, locked: n == 0)
        }
        let writes = await http.requests.filter { $0.httpMethod != "GET" }
        XCTAssertTrue(writes.isEmpty)
    }

    func testIndependentStepsSendProfileDateAndVersionToCorrectRoutine() async throws {
        let http = TestHouseholdHTTP()
        let access = PhoneAccess(store: TestControllerStore(TestHouseholdHTTP.connected), http: http)
        await access.foreground()
        let home = try XCTUnwrap(access.home)
        for afternoon in [false, true] {
            try await home.toggleStep(
                step, member: "kai", view: view, afternoon: afternoon, requestID: "tick")
            let last = await http.requests.last
            XCTAssertEqual(
                last?.url?.path,
                TestHouseholdHTTP.base + (afternoon ? "/afternoon" : "/morning") + "-routine/completion")
            XCTAssertEqual(last?.httpMethod, "PUT")
            let body = try JSONDecoder().decode(
                Wire.SetMorningCompletion.self, from: XCTUnwrap(last?.httpBody))
            XCTAssertEqual(
                body,
                .init(
                    requestId: "tick", localDate: "2026-08-03", memberId: "kai", stepId: "step",
                    settingsRevision: 7, expectedVersion: 3, isCompleted: true, profileId: "schoolDays"))
        }
    }

    func testReminderDateOnlyTimedAndNonexistentHourAtHome() async throws {
        let home = HomeClock(
            timezone: try XCTUnwrap(TimeZone(identifier: "Australia/Perth")),
            today: "2026-08-03", weekStart: "2026-08-03")
        var draft = ReminderDraft(nil, clock: home)
        draft.title = "  Return books "
        draft.day = home.today
        let dayOnly = try draft.fields(home, key: "all_day")
        XCTAssertFalse(dayOnly.hasDueTime)
        XCTAssertNil(dayOnly.dueAt)
        XCTAssertEqual(dayOnly.dueLocalDate, home.today)
        draft.time = "07:00"
        let timed = try draft.fields(home, key: "timed")
        XCTAssertTrue(timed.hasDueTime)
        XCTAssertEqual(timed.title, "Return books")
        XCTAssertEqual(timed.dueAt, "2026-08-02T23:00:00.000Z")
        let sydney = HomeClock(
            timezone: try XCTUnwrap(TimeZone(identifier: "Australia/Sydney")),
            today: "2026-10-04", weekStart: "2026-09-28")
        draft.day = sydney.today
        draft.time = "02:30"
        XCTAssertThrowsError(try draft.fields(sydney, key: "gap"))
    }
}
