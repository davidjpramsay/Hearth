import Foundation
import XCTest

@testable import HearthCompanion

final class PhotoContractTests: XCTestCase {
    private struct Fixtures: Codable {
        let command: PhotoCommand
        let pairing: Pairing
        let waiting, connected: PhotoSession
        let accepted, duplicate, replayed: UploadReceipt
        let visibility: VisibilityCommand
        let visibilityReceipt: VisibilityReceipt
        let disconnected: DisconnectReceipt
    }

    func testDecodesSharedWireFixtures() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "photo-companion-v1", withExtension: "json"))
        let values = try HearthPhotoClient.decoder.decode(Fixtures.self, from: Data(contentsOf: url))
        XCTAssertEqual(values.command.requestId, "request_photo_fixture")
        XCTAssertEqual(values.pairing.code, "ABCDEF")
        XCTAssertEqual(values.waiting.state, .waiting)
        XCTAssertEqual(values.connected.state, .connected)
        XCTAssertTrue(values.accepted.accepted)
        XCTAssertTrue(values.duplicate.duplicate)
        XCTAssertTrue(values.replayed.replayed)
        XCTAssertFalse(values.visibility.visible)
        XCTAssertEqual(values.visibility.revision, 2)
        XCTAssertTrue(values.visibilityReceipt.accepted)
        XCTAssertTrue(values.disconnected.disconnected)
    }
}
