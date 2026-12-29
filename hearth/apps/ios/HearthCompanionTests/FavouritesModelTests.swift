import Foundation
import XCTest
import os

@testable import HearthCompanion

private final class FakeLibrary: FavouriteLibrary {
    struct State: Sendable {
        var access: PhotoAccess = .full
        var accessRequests = 0
        var hearts = ["old"]
        var unreadable = Set<String>()
        var removesDuringExport: String?
        var failsRead = false
        var exports = [String]()
        var waitForCancel = false
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    var data: State { state.withLock { $0 } }
    var access: PhotoAccess { data.access }
    func requestAccess() async -> PhotoAccess {
        state.withLock {
            $0.accessRequests += 1
            $0.access = .full
        }
        return .full
    }
    func favourites(for phone: PhotoConnection) async throws -> [Favourite] {
        if data.failsRead { throw SharingError.unavailable }
        return data.hearts.map { Favourite(id: $0, key: $0 + "-opaque") }
    }
    func isStillFavourite(_ item: Favourite) async -> Bool { data.hearts.contains(item.id) }
    func jpeg(_ item: Favourite, thumbnail: Bool) async throws -> Data {
        if thumbnail { return Data([1]) }
        state.withLock { current in
            current.exports.append(item.id)
            if current.removesDuringExport == item.id { current.hearts.removeAll { $0 == item.id } }
        }
        if data.waitForCancel { try await Task.sleep(for: .seconds(15)) }
        if data.unreadable.contains(item.id) { throw SharingError.invalidPhoto }
        return Data([255, 216, 255])
    }
}

private final class FakeServer: PhotoClient {
    struct State: Sendable {
        var approved = true
        var error: SharingError?
        var loseUpload = false
        var loseChange = false
        var requests: [String] = []
        var changes: [VisibilityCommand] = []
        var disconnected = false
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    var data: State { state.withLock { $0 } }
    func start(_ phone: PhotoConnection) async throws -> Pairing {
        Pairing(code: "ABCDEF", expiresAt: .now.addingTimeInterval(300))
    }
    func session(_ phone: PhotoConnection) async throws -> PhotoSession.State {
        if let error = data.error { throw error }
        return data.approved ? .connected : .waiting
    }
    func upload(_ jpeg: Data, requestID: String, on phone: PhotoConnection) async throws -> UploadReceipt {
        let lost = state.withLock {
            $0.requests.append(requestID)
            let lost = $0.loseUpload
            $0.loseUpload = false
            return lost
        }
        if lost { throw SharingError.unavailable }
        return UploadReceipt(
            accepted: true, duplicate: false,
            replayed: data.requests.filter { $0 == requestID }.count > 1)
    }
    func setVisibility(_ change: VisibilityCommand, on phone: PhotoConnection) async throws {
        let lost = state.withLock {
            $0.changes.append(change)
            let lost = $0.loseChange
            $0.loseChange = false
            return lost
        }
        if lost { throw SharingError.unavailable }
    }
    func disconnect(_ phone: PhotoConnection) async throws {
        if let error = data.error { throw error }
        state.withLock { $0.disconnected = true }
    }
}

@MainActor
final class FavouritesModelTests: XCTestCase {
    private let library = FakeLibrary()
    private let server = FakeServer()
    private let store = MemorySharingStore()
    private func open() -> FavouritesModel {
        FavouritesModel(library: library, client: server, store: store)
    }
    private func enabled() async -> FavouritesModel {
        let model = open()
        await model.connect(address: "hearth.example.test")
        await model.checkApproval()
        await model.enable()
        XCTAssertTrue(model.isEnabled)
        return model
    }

    func testPairingAndPermissionAreSeparateFromConsent() async {
        library.state.withLock { $0.access = .unknown }
        server.state.withLock { $0.approved = false }
        let model = open()
        await model.requestAccess()
        XCTAssertEqual(library.data.accessRequests, 0)
        await model.connect(address: "hearth.example.test")
        await model.checkApproval()
        XCTAssertFalse(model.isPaired)
        let restored = open()
        XCTAssertEqual(restored.phone?.pending?.code, "ABCDEF")
        server.state.withLock { $0.approved = true }
        await restored.checkApproval()
        XCTAssertTrue(restored.isPaired)
        await restored.requestAccess()
        XCTAssertEqual(library.data.accessRequests, 1)
        await restored.onActive()
        XCTAssertFalse(restored.isEnabled)
        XCTAssertTrue(library.data.exports.isEmpty)
    }

    func testNativeDashboardShowsSharingOnlyForTheRightHome() async throws {
        let other = try XCTUnwrap(URL(string: "https://other.example.invalid"))
        let model = await enabled()
        let origin = try XCTUnwrap(model.phone?.origin)
        XCTAssertEqual(model.sharingCaption(for: origin), "Sharing is on")
        XCTAssertEqual(model.sharingCaption(for: other), "Connected to a different Hearth")
        let restored = open()
        XCTAssertEqual(restored.sharingCaption(for: origin), "Sharing is on")
        restored.pause()
        XCTAssertEqual(restored.sharingCaption(for: origin), "Sharing is off")
        XCTAssertTrue(server.data.requests.isEmpty)
    }

    func testNewHeartsOnlyAndPickingEarlierIsExplicit() async {
        let model = await enabled()
        XCTAssertEqual(model.earlier.count, 1)
        XCTAssertTrue(library.data.exports.isEmpty)
        library.state.withLock { $0.hearts.append("new") }
        await model.libraryChanged()
        await open().onActive()
        XCTAssertEqual(library.data.exports, ["new"])
        await model.includeEarlier(["unrelated"])
        XCTAssertEqual(server.data.requests.count, 1)
        await model.includeEarlier(["old-opaque"])
        XCTAssertEqual(server.data.requests, ["photo_new-opaque", "photo_old-opaque"])
        XCTAssertEqual(model.sharedCount, 2)
        XCTAssertTrue(model.earlier.isEmpty)
    }

    func testUnheartHidesAndReheartRestoresWithoutSendingPixelsAgain() async {
        let model = await enabled()
        library.state.withLock { $0.hearts.append("new") }
        await model.onActive()
        library.state.withLock { $0.hearts = [] }
        await model.libraryChanged()
        XCTAssertEqual(model.sharedCount, 0)
        XCTAssertEqual(server.data.changes.map(\.uploadId), ["photo_new-opaque"])
        let restored = open()
        await restored.sync(background: true)
        library.state.withLock { $0.hearts = ["new"] }
        await restored.sync(background: true)
        XCTAssertEqual(server.data.changes.map(\.visible), [false, true])
        XCTAssertEqual(server.data.changes.map(\.revision), [1, 2])
        XCTAssertEqual(library.data.exports, ["new"])
        XCTAssertEqual(restored.sharedCount, 1)
    }

    func testLostAcknowledgementsSurviveRestartAndReversal() async {
        let model = await enabled()
        library.state.withLock { $0.hearts.append("new") }
        server.state.withLock { $0.loseUpload = true }
        await model.sync()
        XCTAssertEqual(model.problem, .unavailable)
        let second = open()
        await second.sync()
        XCTAssertEqual(server.data.requests, ["photo_new-opaque", "photo_new-opaque"])
        library.state.withLock { $0.hearts = [] }
        server.state.withLock { $0.loseChange = true }
        await second.sync()
        let third = open()
        await third.sync()
        XCTAssertEqual(server.data.changes.count, 2)
        XCTAssertEqual(server.data.changes.first, server.data.changes.last)
        library.state.withLock { $0.hearts = ["new"] }
        server.state.withLock { $0.loseChange = true }
        await third.sync()
        library.state.withLock { $0.hearts = [] }
        await open().sync()
        XCTAssertEqual(server.data.changes.map(\.visible), [false, false, true, false])
        XCTAssertEqual(server.data.changes.map(\.revision), [1, 1, 2, 3])
    }

    func testUnheartAfterAmbiguousUploadIsNotForgotten() async {
        let model = await enabled()
        library.state.withLock { $0.hearts.append("new") }
        server.state.withLock { $0.loseUpload = true }
        await model.sync()
        library.state.withLock { $0.hearts = [] }
        await open().onActive()
        XCTAssertEqual(server.data.changes.map(\.visible), [false])
        XCTAssertEqual(server.data.requests.count, 1)
    }

    func testMissingLimitedAndFailedReadsNeverHideTheGallery() async {
        let model = await enabled()
        await model.includeEarlier(["old-opaque"])
        library.state.withLock {
            $0.failsRead = true
            $0.hearts = []
        }
        await model.sync()
        XCTAssertEqual(model.sharedCount, 1)
        XCTAssertTrue(server.data.changes.isEmpty)
        for permission: PhotoAccess in [.limited, .denied, .restricted, .unknown] {
            library.state.withLock {
                $0.access = permission
                $0.failsRead = false
            }
            await model.onActive()
            await model.enable()
            XCTAssertFalse(model.isEnabled)
            XCTAssertTrue(server.data.changes.isEmpty)
        }
        library.state.withLock {
            $0.access = .full
            $0.hearts = ["old", "private"]
        }
        await model.onActive()
        XCTAssertFalse(model.isEnabled)
        await model.enable()
        XCTAssertEqual(server.data.requests.count, 1)
    }

    func testOneMissingCloudPhotoDoesNotBlockOthersOrSendUnheartedPicture() async {
        let model = await enabled()
        library.state.withLock {
            $0.hearts = ["cloud", "removed", "ready"]
            $0.unreadable = ["cloud"]
            $0.removesDuringExport = "removed"
        }
        await model.sync()
        XCTAssertEqual(model.problem, .invalidPhoto)
        XCTAssertEqual(server.data.requests, ["photo_ready-opaque"])
        library.state.withLock { $0.unreadable = [] }
        await model.sync()
        XCTAssertNil(model.problem)
        XCTAssertEqual(server.data.requests, ["photo_ready-opaque", "photo_cloud-opaque"])
    }

    func testPauseCancelsExportAndSkipsHeartsAddedWhileOff() async throws {
        let model = await enabled()
        library.state.withLock {
            $0.waitForCancel = true
            $0.hearts = ["inflight"]
        }
        let operation = Task { await model.sync() }
        for _ in 0..<100 where library.data.exports.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(library.data.exports, ["inflight"])
        model.pause()
        await operation.value
        XCTAssertFalse(open().isEnabled)
        library.state.withLock {
            $0.waitForCancel = false
            $0.hearts.append("off")
        }
        await model.enable()
        XCTAssertTrue(server.data.requests.isEmpty)
        XCTAssertEqual(model.earlier.count, 2)
    }

    func testDashboardSignOutKeepsIndependentSharingAndDoesNotSendNewHearts() async throws {
        let model = await enabled()
        let origin = try XCTUnwrap(model.phone?.origin)
        library.state.withLock { $0.hearts.append("new") }
        await model.recheckAfterSignOut(from: origin)
        XCTAssertTrue(open().isEnabled)
        XCTAssertNil(model.problem)
        XCTAssertTrue(server.data.requests.isEmpty)
        XCTAssertTrue(library.data.exports.isEmpty)
        XCTAssertFalse(server.data.disconnected)
    }

    func testDashboardSignOutRechecksOnlyItsHomeAndRespectsServerRevocation() async throws {
        let model = await enabled()
        let origin = try XCTUnwrap(model.phone?.origin)
        let other = try PhotoConnection.validatedOrigin("elsewhere.example.test")
        server.state.withLock { $0.error = .expired }
        await model.recheckAfterSignOut(from: other)
        XCTAssertTrue(open().isEnabled)
        server.state.withLock { $0.error = .unavailable }
        await model.recheckAfterSignOut(from: origin)
        XCTAssertTrue(open().isEnabled)
        XCTAssertEqual(model.problem, .unavailable)
        server.state.withLock { $0.error = .expired }
        await model.recheckAfterSignOut(from: origin)
        XCTAssertFalse(open().isPaired)
        XCTAssertEqual(model.problem, .expired)
        XCTAssertTrue(library.data.exports.isEmpty)
    }

    func testDisabledAndRevokedBlockAccessBeforeReadingPhotos() async {
        let model = await enabled()
        library.state.withLock { $0.hearts = ["next"] }
        server.state.withLock { $0.error = .disabled }
        await model.sync()
        XCTAssertEqual(model.problem, .disabled)
        XCTAssertTrue(model.isPaired)
        server.state.withLock { $0.error = .expired }
        await model.sync()
        XCTAssertEqual(model.problem, .expired)
        XCTAssertFalse(open().isPaired)
        XCTAssertTrue(library.data.exports.isEmpty)
    }

    func testOfflineCancellationDoesNotTrapAnUnpairedPhone() async {
        let model = open()
        await model.connect(address: "hearth.example.test")
        server.state.withLock { $0.error = .unavailable }
        await model.checkApproval()
        XCTAssertEqual(model.problem, .unavailable)
        await model.disconnect()
        XCTAssertNil(open().phone)
        XCTAssertNil(model.problem)
        XCTAssertTrue(library.data.exports.isEmpty)
    }

    func testFailedActiveDisconnectPausesUntilRetried() async {
        let model = await enabled()
        server.state.withLock { $0.error = .unavailable }
        await model.disconnect()
        XCTAssertFalse(open().isEnabled)
        XCTAssertTrue(model.isPaired)
        XCTAssertEqual(model.problem, .unavailable)
        server.state.withLock { $0.error = nil }
        await model.disconnect()
        XCTAssertNil(open().phone)
    }

    func testDisconnectCancelsSharingWithoutDeletingPhotos() async {
        let model = await enabled()
        await model.includeEarlier(["old-opaque"])
        await model.disconnect()
        XCTAssertTrue(server.data.disconnected)
        XCTAssertNil(open().phone)
        XCTAssertTrue(server.data.changes.isEmpty)
        XCTAssertEqual(library.data.hearts, ["old"])
    }

    func testBackgroundPassesAreBoundedAndContinueOnNextWake() async {
        let model = await enabled()
        library.state.withLock { $0.hearts = (0..<18).map { "item\($0)" } }
        await model.sync(background: true)
        XCTAssertEqual(model.sharedCount, 16)
        await open().sync(background: true)
        XCTAssertEqual(server.data.requests.count, 18)
        XCTAssertEqual(Set(server.data.requests).count, 18)
        library.state.withLock { $0.hearts = ["another"] }
        await open().sync(background: true)
        XCTAssertEqual(server.data.changes.count, 16)
        XCTAssertEqual(server.data.requests.count, 18)
        let foreground = open()
        await foreground.onActive()
        XCTAssertEqual(server.data.changes.count, 18)
        XCTAssertEqual(server.data.requests.count, 19)
        XCTAssertEqual(foreground.sharedCount, 1)
    }
}
