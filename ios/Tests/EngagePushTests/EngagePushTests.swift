import XCTest
@testable import EngagePush
@testable import EngagePushExtension

final class MockTransport: EngageHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    var requests: [URLRequest] = []
    var responder: ((URLRequest) -> (Int, Data))?

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.lock()
        requests.append(request)
        let fn = responder
        lock.unlock()
        let (code, data) = fn?(request) ?? (200, Data("{\"data\":{\"accepted\":true}}".utf8))
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        return (data, response)
    }
}

final class EngagePushTests: XCTestCase {
    func testRegisterLoginEventsAndTap() async throws {
        let storage = InMemoryEngageStorage()
        let transport = MockTransport()
        transport.responder = { req in
            if req.url!.path.hasSuffix("/devices") {
                return (200, Data("{\"data\":{\"uuid\":\"dev-123\",\"device_secret\":\"sec-abc\",\"trust\":\"anonymous\"}}".utf8))
            }
            return (200, Data("{\"data\":{\"accepted\":true}}".utf8))
        }

        let client = EngagePushClient(storage: storage, transport: transport)
        client.initialize(siteKey: "site-uuid-1", options: EngagePushOptions(baseURL: URL(string: "https://engage.test")!))

        let uuid = try await client.registerDevice(token: String(repeating: "a", count: 64), notificationsEnabled: true, apnsEnvironment: "sandbox")
        XCTAssertEqual(uuid, "dev-123")

        // Second identical call within 24h is skipped.
        let uuid2 = try await client.registerDevice(token: String(repeating: "a", count: 64), notificationsEnabled: true, apnsEnvironment: "sandbox")
        XCTAssertEqual(uuid2, "dev-123")
        XCTAssertEqual(transport.requests.count, 1)

        try await client.login(identifier: "ann@example.org", signature: EngageIdentitySignature(ts: 1700000000, sig: "deadbeef"))
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "X-Engage-Device-Secret"), "sec-abc")
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "X-Engage-Kit"), "ios/1.0.0")

        // Notification Service Extension helper reports delivered & shown using shared storage.
        let ext = EngageNotificationServiceHelper(storage: storage, transport: transport)
        await ext.reportReceivedAndShown(userInfo: ["recipient_uuid": "rec-999"])
        XCTAssertTrue(transport.requests.last?.url?.path.hasSuffix("/devices/dev-123/events") ?? false)

        // Tap fires GET on Engage short link and invokes handler.
        var opened: EngageNotificationPayload?
        client.onNotificationOpened { payload in opened = payload }
        await client.handleNotificationOpened(userInfo: [
            "recipient_uuid": "rec-999",
            "url": "https://engage.test/l/abc",
            "target_url": "https://example.com/offer",
        ])
        XCTAssertEqual(opened?.targetURL?.absoluteString, "https://example.com/offer")
        XCTAssertEqual(transport.requests.last?.url?.absoluteString, "https://engage.test/l/abc")
    }
}
