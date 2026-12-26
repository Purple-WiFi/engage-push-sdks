import Foundation

public protocol EngageHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public final class URLSessionEngageTransport: EngageHTTPTransport, @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}

public final class EngagePushClient: @unchecked Sendable {
    public static let shared = EngagePushClient()

    private let lock = NSLock()
    private var siteKey: String?
    private var options: EngagePushOptions = EngagePushOptions()
    private var storage: EngagePushStorage = KeychainEngageStorage()
    private var transport: EngageHTTPTransport = URLSessionEngageTransport()
    private var onOpened: (@Sendable (EngageNotificationPayload) -> Void)?

    private enum Keys {
        static let deviceUUID = "device_uuid"
        static let deviceSecret = "device_secret"
        static let lastToken = "last_token"
        static let lastEnabled = "last_enabled"
        static let lastRegisteredAt = "last_registered_at"
        static let siteKey = "site_key"
        static let baseURL = "base_url"
        static let cachedConfig = "cached_config"
        static let cachedConfigAt = "cached_config_at"
    }

    public init(storage: EngagePushStorage = KeychainEngageStorage(), transport: EngageHTTPTransport = URLSessionEngageTransport()) {
        self.storage = storage
        self.transport = transport
    }

    public func initialize(siteKey: String, options: EngagePushOptions = EngagePushOptions(), storage: EngagePushStorage? = nil, transport: EngageHTTPTransport? = nil) {
        lock.lock()
        self.siteKey = siteKey
        self.options = options
        if let storage { self.storage = storage }
        else if let group = options.appGroup { self.storage = KeychainEngageStorage(accessGroup: group) }
        if let transport { self.transport = transport }
        self.storage.setString(siteKey, forKey: Keys.siteKey)
        self.storage.setString(options.baseURL.absoluteString, forKey: Keys.baseURL)
        lock.unlock()
    }

    public func deviceUUID() -> String? {
        storage.getString(forKey: Keys.deviceUUID)
    }

    public func onNotificationOpened(_ handler: @escaping @Sendable (EngageNotificationPayload) -> Void) {
        lock.lock()
        self.onOpened = handler
        lock.unlock()
    }

    @discardableResult
    public func fetchConfig(force: Bool = false) async throws -> EngagePushConfig {
        if !force,
           let cached = storage.getString(forKey: Keys.cachedConfig),
           let tsStr = storage.getString(forKey: Keys.cachedConfigAt),
           let ts = TimeInterval(tsStr),
           Date().timeIntervalSince1970 - ts < 86_400,
           let data = cached.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(EngagePushConfig.self, from: data)
        {
            return decoded
        }

        let req = try makeRequest(path: "config", method: "GET")
        do {
            let (data, response) = try await transport.send(req)
            guard (200..<300).contains(response.statusCode) else {
                throw URLError(.badServerResponse)
            }
            struct Envelope: Decodable { let data: EngagePushConfig }
            let config = try JSONDecoder().decode(Envelope.self, from: data).data
            if let encoded = try? JSONEncoder().encode(config), let str = String(data: encoded, encoding: .utf8) {
                storage.setString(str, forKey: Keys.cachedConfig)
                storage.setString(String(Date().timeIntervalSince1970), forKey: Keys.cachedConfigAt)
            }
            return config
        } catch {
            if let cached = storage.getString(forKey: Keys.cachedConfig),
               let data = cached.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(EngagePushConfig.self, from: data)
            {
                return decoded
            }
            throw error
        }
    }

    public func registerDevice(token: String, notificationsEnabled: Bool, apnsEnvironment: String = "production", timeZone: String = TimeZone.current.identifier, force: Bool = false) async throws -> String {
        let lastToken = storage.getString(forKey: Keys.lastToken)
        let lastEnabled = storage.getString(forKey: Keys.lastEnabled)
        let lastAt = storage.getString(forKey: Keys.lastRegisteredAt).flatMap(TimeInterval.init) ?? 0
        let unchanged = lastToken == token && lastEnabled == (notificationsEnabled ? "1" : "0") && (Date().timeIntervalSince1970 - lastAt < 86_400)
        if !force && unchanged, let existing = storage.getString(forKey: Keys.deviceUUID) {
            return existing
        }

        let payload: [String: Any] = [
            "platform": "ios",
            "token": token,
            "notifications_enabled": notificationsEnabled,
            "time_zone": timeZone,
            "apns_environment": apnsEnvironment,
        ]
        var req = try makeRequest(path: "devices", method: "PUT", jsonBody: payload)
        if let secret = storage.getString(forKey: Keys.deviceSecret) {
            req.setValue(secret, forHTTPHeaderField: "X-Engage-Device-Secret")
        }

        let (data, response) = try await transport.send(req)
        guard (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        struct DeviceData: Decodable { let uuid: String; let device_secret: String? }
        struct Envelope: Decodable { let data: DeviceData }
        let res = try JSONDecoder().decode(Envelope.self, from: data).data
        storage.setString(res.uuid, forKey: Keys.deviceUUID)
        if let secret = res.device_secret {
            storage.setString(secret, forKey: Keys.deviceSecret)
        }
        storage.setString(token, forKey: Keys.lastToken)
        storage.setString(notificationsEnabled ? "1" : "0", forKey: Keys.lastEnabled)
        storage.setString(String(Date().timeIntervalSince1970), forKey: Keys.lastRegisteredAt)
        return res.uuid
    }

    public func login(identifier: String, signature: EngageIdentitySignature? = nil) async throws {
        guard let uuid = storage.getString(forKey: Keys.deviceUUID),
              let secret = storage.getString(forKey: Keys.deviceSecret) else {
            throw URLError(.userAuthenticationRequired)
        }
        var body: [String: Any] = ["identifier": identifier]
        if let signature {
            body["ts"] = signature.ts
            body["sig"] = signature.sig
        }
        var req = try makeRequest(path: "devices/\(uuid)/login", method: "POST", jsonBody: body)
        req.setValue(secret, forHTTPHeaderField: "X-Engage-Device-Secret")
        let (_, response) = try await transport.send(req)
        guard (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    public func logout() async throws {
        guard let uuid = storage.getString(forKey: Keys.deviceUUID),
              let secret = storage.getString(forKey: Keys.deviceSecret) else { return }
        var req = try makeRequest(path: "devices/\(uuid)/logout", method: "POST", jsonBody: [:])
        req.setValue(secret, forHTTPHeaderField: "X-Engage-Device-Secret")
        let (_, response) = try await transport.send(req)
        guard (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    public func optOut() async throws {
        guard let token = storage.getString(forKey: Keys.lastToken) else { return }
        _ = try await registerDevice(token: token, notificationsEnabled: false, force: true)
    }

    public func optIn() async throws {
        guard let token = storage.getString(forKey: Keys.lastToken) else { return }
        _ = try await registerDevice(token: token, notificationsEnabled: true, force: true)
    }

    public func reportEvents(_ events: [(recipientUUID: String, type: EngageDeliveryEventType, at: Date)]) async throws {
        guard !events.isEmpty,
              let uuid = storage.getString(forKey: Keys.deviceUUID),
              let secret = storage.getString(forKey: Keys.deviceSecret) else { return }

        let formatter = ISO8601DateFormatter()
        let items: [[String: String]] = events.prefix(50).map { item in
            [
                "recipient_uuid": item.recipientUUID,
                "type": item.type.rawValue,
                "at": formatter.string(from: item.at),
            ]
        }
        var req = try makeRequest(path: "devices/\(uuid)/events", method: "POST", jsonBody: ["events": items])
        req.setValue(secret, forHTTPHeaderField: "X-Engage-Device-Secret")
        let (_, response) = try await transport.send(req)
        guard (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    public func handleNotificationOpened(userInfo: [AnyHashable: Any]) async {
        let payload = EngageNotificationPayload.from(userInfo: userInfo)
        if let url = payload.url {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            _ = try? await transport.send(req)
        }
        let handler = lock.withLock { self.onOpened }
        handler?(payload)
    }

    private func makeRequest(path: String, method: String, jsonBody: [String: Any]? = nil) throws -> URLRequest {
        let resolvedSiteKey = siteKey ?? storage.getString(forKey: Keys.siteKey)
        let resolvedBase = (storage.getString(forKey: Keys.baseURL).flatMap(URL.init(string:))) ?? options.baseURL
        guard let key = resolvedSiteKey else {
            throw URLError(.badURL)
        }
        let url = resolvedBase
            .appendingPathComponent("api/push-kit/v1/sites")
            .appendingPathComponent(key)
            .appendingPathComponent(path)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(options.kitVersion, forHTTPHeaderField: "X-Engage-Kit")
        if let jsonBody {
            req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody, options: [])
        }
        return req
    }
}
