import UIKit
import XCTest

@testable import HearthCompanion

final class HouseholdFeatureTests: XCTestCase {
    func testWeeklySummariesKeepIndividualDaysForCustomRoutines() {
        XCTAssertEqual(Weekdays.summary(Weekdays.keys), "Every day")
        XCTAssertEqual(Weekdays.summary(["MO", "TU", "WE", "TH", "FR"]), "Weekdays")
        XCTAssertEqual(Weekdays.summary(["SU", "SA"]), "Weekends")
        XCTAssertEqual(Weekdays.summary(["WE", "FR"]), "Wed · Fri")
        XCTAssertEqual(Weekdays.summary([]), "")
    }

    func testUsesHouseholdTimeEvenAcrossYearDaylightSavingAndLeapDay() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Australia/Sydney"))
        let clock = HomeClock(timezone: zone, today: "2026-10-04", weekStart: "2026-09-28")
        XCTAssertEqual(clock.adding(1, to: "2026-10-03"), "2026-10-04")
        XCTAssertEqual(clock.adding(-1, to: "2026-10-05"), "2026-10-04")
        XCTAssertEqual(clock.monday("2026-10-04"), clock.weekStart)
        XCTAssertEqual(clock.monday("2027-01-01"), "2026-12-28")
        XCTAssertEqual(clock.adding(1, to: "2028-02-28"), "2028-02-29")
        let sunday = try XCTUnwrap(HomeClock.instant("2026-10-03T20:30:00.000Z"))
        XCTAssertEqual(clock.key(sunday), "2026-10-04")
        XCTAssertEqual(clock.timeKey(sunday), "07:30")
        XCTAssertEqual(clock.date(clock.today, at: "07:30"), sunday)
        XCTAssertEqual(HomeClock.timestamp(sunday), "2026-10-03T20:30:00.000Z")
        XCTAssertEqual(HomeClock.instant(HomeClock.timestamp(sunday)), sunday)
        XCTAssertEqual(HomeClock.instant("2026-10-03T20:30:00Z"), sunday)
        XCTAssertNil(HomeClock.instant("20:30:00.000"))
    }

    @MainActor
    func testEveryPageHasAnIconAndUniqueName() async {
        let routes = Destination.allCases
        XCTAssertEqual(Set(routes.map(\.title)).count, routes.count)
        for route in routes {
            XCTAssertNotNil(UIImage(systemName: route.icon), "Missing icon for \(route.title)")
        }
        XCTAssertNotNil(UIImage(named: "Fern"))
    }

    func testWordGuessConsumesRepeatedLettersOnceAndRestoresOnlyValidMoves() {
        XCTAssertEqual(
            LetterRound.marks("aaaab", answer: "aabcc"), [.exact, .exact, .absent, .absent, .elsewhere])
        XCTAssertEqual(
            LetterRound.marks("abbbc", answer: "babba"), [.elsewhere, .elsewhere, .exact, .exact, .absent])
        let words = Wire.WordGuessSnapshot(
            id: "words", answers: ["crane"], allowedGuesses: ["train", "crane"])
        let allowed = Set(words.allowedGuesses)
        var state = LetterRound(snapshot: words.id)
        XCTAssertNotNil(state.play("bad", answer: "crane", allowed: allowed))
        XCTAssertNil(state.play("train", answer: "crane", allowed: allowed))
        XCTAssertNotNil(state.play("train", answer: "crane", allowed: allowed))
        state.draft = "cr"
        XCTAssertEqual(LetterRound.restored(state, words: words, allowed: allowed), state)
        XCTAssertNil(state.play("crane", answer: "crane", allowed: allowed))
        XCTAssertTrue(state.finished("crane"))
        state.index = 1
        XCTAssertEqual(
            LetterRound.restored(state, words: words, allowed: allowed), LetterRound(snapshot: words.id))
    }

    func testGroupsRestoreValidProgressAndIgnoreInvalidPositions() {
        let board = (0..<16).map { "tile\($0)" }
        let groups = (0..<4).map { i in
            Wire.WordGroup(category: "Group \(i)", difficulty: i, words: Array(board[(i * 4)..<(i * 4 + 4)]))
        }
        let puzzle = Wire.WordGroupsPuzzle(
            id: "sample", number: 1, date: "2026-08-03", board: board, groups: groups)
        var game = GroupRound(puzzle)
        for index in [0, 1, 2, 4] { game.toggle(index) }
        _ = game.submit()
        XCTAssertEqual(game.misses, 1)
        for index in [0, 1, 2, 3] { game.toggle(index) }
        _ = game.submit()
        game.toggle(7)
        let recovered = GroupRound(puzzle, restoring: game.moves)
        XCTAssertEqual(recovered.solved, [0])
        XCTAssertEqual(recovered.remaining.count, 12)
        XCTAssertEqual(recovered.misses, 1)
        XCTAssertEqual(recovered.moves.pending, [7])
        game.moves.pending = [100]
        XCTAssertEqual(GroupRound(puzzle, restoring: game.moves).moves, GroupMoves())
    }

    func testFourInARowRestoresAWinAndRejectsImpossibleHistory() {
        for moves in [
            [0, 1, 0, 1, 0, 1, 0], [0, 0, 1, 1, 2, 2, 3], [0, 1, 1, 2, 4, 2, 2, 3, 5, 3, 5, 3, 3],
        ] {
            var board = FourBoard()
            for index in moves { XCTAssertTrue(board.drop(index)) }
            XCTAssertEqual(board.line.count, 4)
            XCTAssertTrue(board.finished)
            XCTAssertEqual(FourBoard.restored(board.history), board)
            XCTAssertFalse(board.drop(6))
            XCTAssertEqual(FourBoard.restored(.init(moves: moves + [4])), FourBoard())
        }
        XCTAssertEqual(FourBoard.restored(.init(moves: [3, 4, 7])), FourBoard())
    }

    func testProgressIsIsolatedPerHomeAndAdult() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = GameShelf(scope: ["one", "sam"], base: root)
        let b = GameShelf(scope: ["two", "sam"], base: root)
        let c = GameShelf(scope: ["one", "alex"], base: root)
        let moves = FourMoves(moves: [3, 2, 5])
        XCTAssertTrue(a.save(moves, key: "match"))
        XCTAssertEqual(GameShelf(scope: ["one", "sam"], base: root).read("match", as: FourMoves.self), moves)
        XCTAssertNil(b.read("match", as: FourMoves.self))
        XCTAssertNil(c.read("match", as: FourMoves.self))
        XCTAssertFalse(a.save(String(repeating: "A", count: 66000), key: "match"))
        XCTAssertEqual(a.read("match", as: FourMoves.self), moves)
    }
}
