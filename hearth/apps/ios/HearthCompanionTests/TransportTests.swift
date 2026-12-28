import Foundation
import ImageIO
import UIKit
import XCTest

@testable import HearthCompanion

final class TransportTests: XCTestCase {
    @MainActor
    func testClipboardOnlyAcceptsLiveSixLetterCodes() async {
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        let expiry = Date().addingTimeInterval(120)
        XCTAssertTrue(Pairing(code: "ABCDEF", expiresAt: expiry).copyLetters(to: board))
        XCTAssertEqual(board.string, "ABCDEF")
        XCTAssertFalse(Pairing(code: "BCDEFG", expiresAt: .distantPast).copyLetters(to: board))
        XCTAssertFalse(Pairing(code: "not-a-code", expiresAt: expiry).copyLetters(to: board))
        XCTAssertEqual(board.string, "ABCDEF")
    }

    func testRequiresTrustedRootAndMakesIndependentSecretsAndOpaqueKeys() throws {
        for input in [
            "", "http://plain.test", "ftp://server.test", "https://person@host.test",
            "https://test.example:0", "https://host.test/root", "https://host.test?secret",
            "https://host.test#setup", "https://host.test\\@other.test", "//host.test",
        ] {
            XCTAssertThrowsError(try PhotoConnection.validatedOrigin(input), input)
        }
        let one = try PhotoConnection.make(address: " hearth.example.test:8443/ ")
        let two = try PhotoConnection.make(address: "https://hearth.example.test:8443")
        XCTAssertEqual(one.origin.absoluteString, "https://hearth.example.test:8443")
        XCTAssertEqual(one.origin, two.origin)
        XCTAssertTrue(one.secret.hasPrefix("hp_"))
        XCTAssertEqual(one.secret.count, 46)
        XCTAssertNotEqual(one.secret, two.secret)
        let identifier = "private-test-item"
        XCTAssertNotEqual(one.fingerprint(identifier), two.fingerprint(identifier))
        let key = "photo_" + one.fingerprint(identifier)
        let data = Data([255, 216, 255])
        let request = try HearthPhotoClient.uploadRequest(data, requestID: key, on: one)
        XCTAssertEqual(
            request.url?.absoluteString, "https://hearth.example.test:8443/api/v1/photo-companion/uploads")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.httpBody, data)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "image/jpeg")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Hearth-Request-Id"), key)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "HearthPhoto " + one.secret)
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Hearth-Photo-Captured-At"))
        XCTAssertFalse(String(describing: request.allHTTPHeaderFields).contains(identifier))
        XCTAssertThrowsError(try HearthPhotoClient.uploadRequest(Data(), requestID: key, on: one))
    }

    @MainActor
    func testRecordIsDeviceBoundAndNeverContainsSecretOrRawIdentifier() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProtectedSharingStore(base: dir)
        let first = try PhotoConnection.make(address: "hearth.example.test")
        var record = SharingRecord(phone: first)
        record.enabled = true
        record.delivered = [first.fingerprint("sample-private-asset")]
        try store.save(record)
        let data = try Data(contentsOf: dir.appending(path: "HearthFavourites/sharing.json"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(first.secret))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("sample-private-asset"))
        XCTAssertEqual(try store.record(for: first), record)
        let other = try PhotoConnection.make(address: "hearth.example.test")
        XCTAssertFalse(try store.record(for: other).enabled)
    }

    @MainActor
    func testStillJPEGIsOrientedAndMetadataFree() throws {
        let raster = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 45)).image { ctx in
            UIColor.systemGreen.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 90, height: 45))
        }
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 1.25, kCGImagePropertyGPSLatitudeRef: "N",
            ],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "synthetic-author"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2025:01:01 00:00:00"],
        ]
        CGImageDestinationAddImage(destination, try XCTUnwrap(raster.cgImage), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(bytes, nil))
        let original = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertNotNil(original[kCGImagePropertyGPSDictionary])
        let data = try DisplayJPEG.encode(XCTUnwrap(UIImage(data: bytes as Data)), maxEdge: 60)
        XCTAssertTrue(data.starts(with: [255, 216, 255]))
        let result = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(result, 0, nil) as? [CFString: Any])
        XCTAssertEqual(props[kCGImagePropertyPixelHeight] as? Int, 60)
        XCTAssertEqual(props[kCGImagePropertyPixelWidth] as? Int, 30)
        XCTAssertNil(props[kCGImagePropertyGPSDictionary])
        XCTAssertFalse(String(describing: props).contains("synthetic-author"))
        XCTAssertFalse(String(describing: props).contains("2025:01:01"))
    }

    @MainActor
    func testHTTPBoundariesRejectDemoUntrustedResponsesAndWrongStatuses() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SampleProtocol.self]
        let client = HearthPhotoClient(configuration: config)
        for (host, issue): (String, SharingError) in [
            ("demo", .privateServer), ("wrong", .rejected),
            ("disabled", .disabled), ("expired", .expired),
            ("redirect", .rejected), ("down", .unavailable),
        ] {
            let phone = try PhotoConnection.make(address: host + ".example.test")
            do {
                _ = try await client.start(phone)
                XCTFail("Expected a safe rejection")
            } catch {
                XCTAssertEqual(error as? SharingError, issue)
            }
        }
    }
}

private final class SampleProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let (code, body): (Int, String) =
            switch url.host?.split(separator: ".").first {
            case "demo": (200, #"{"mode":"demo"}"#)
            case "disabled": (403, #"{"error":{"code":"MODULE_DISABLED"}}"#)
            case "expired": (401, "{}")
            case "redirect": (302, "{}")
            case "down": (503, "{}")
            default: (200, "{}")
            }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
