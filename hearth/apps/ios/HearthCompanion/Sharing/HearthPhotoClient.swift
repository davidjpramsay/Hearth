import Foundation

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct HearthPhotoClient: PhotoClient {
    private struct Health: Decodable { let mode: String }
    private struct Failure: Decodable {
        struct Detail: Decodable { let code: String }
        let error: Detail
    }

    private let transport: URLSession

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        transport = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            return try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(string)
        }
        return decoder
    }

    func start(_ phone: PhotoConnection) async throws -> Pairing {
        let request = URLRequest(url: phone.origin.appending(path: "api/v1/health"))
        let health: Health = try await send(request)
        guard health.mode == "private" else { throw SharingError.privateServer }
        let result: Pairing = try await send(try Self.command("pairings", phone))
        guard result.code.wholeMatch(of: /[A-HJ-NP-Z]{6}/) != nil else { throw SharingError.rejected }
        return result
    }

    func session(_ phone: PhotoConnection) async throws -> PhotoSession.State {
        let result: PhotoSession = try await send(Self.request("session", phone))
        return result.state
    }

    func upload(_ jpeg: Data, requestID: String, on phone: PhotoConnection) async throws -> UploadReceipt {
        let request = try Self.uploadRequest(jpeg, requestID: requestID, on: phone)
        let result: UploadReceipt = try await send(request)
        guard result.accepted else { throw SharingError.rejected }
        return result
    }

    func setVisibility(_ change: VisibilityCommand, on phone: PhotoConnection) async throws {
        var request = try Self.request("visibility", phone)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(change)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let result: VisibilityReceipt = try await send(request)
        guard result.accepted else { throw SharingError.rejected }
    }

    func disconnect(_ phone: PhotoConnection) async throws {
        let result: DisconnectReceipt = try await send(try Self.command("disconnect", phone))
        guard result.disconnected else { throw SharingError.rejected }
    }

    static func uploadRequest(_ jpeg: Data, requestID: String, on phone: PhotoConnection) throws -> URLRequest
    {
        guard !jpeg.isEmpty, jpeg.count <= 25 * 1024 * 1024 else { throw SharingError.invalidPhoto }
        var request = try request("uploads", phone)
        request.httpMethod = "POST"
        request.httpBody = jpeg
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.setValue(requestID, forHTTPHeaderField: "X-Hearth-Request-Id")
        return request
    }

    private static func command(_ path: String, _ phone: PhotoConnection) throws -> URLRequest {
        var request = try request(path, phone)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(PhotoCommand())
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private static func request(_ path: String, _ phone: PhotoConnection) throws -> URLRequest {
        let origin = try PhotoConnection.validatedOrigin(phone.origin.absoluteString)
        var request = URLRequest(url: origin.appending(path: "api/v1/photo-companion/" + path))
        request.setValue("HearthPhoto " + phone.secret, forHTTPHeaderField: "Authorization")
        request.httpShouldHandleCookies = false
        return request
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        try Task.checkCancellation()
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else {
            throw SharingError.rejected
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 { throw SharingError.expired }
            if http.statusCode == 403,
                (try? Self.decoder.decode(Failure.self, from: data).error.code) == "MODULE_DISABLED"
            {
                throw SharingError.disabled
            }
            if http.statusCode >= 500 { throw SharingError.unavailable }
            throw SharingError.rejected
        }
        guard let value = try? Self.decoder.decode(T.self, from: data) else { throw SharingError.rejected }
        return value
    }
}
