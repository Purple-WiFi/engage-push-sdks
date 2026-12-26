import Foundation

public struct EngagePushOptions: Sendable {
    public let baseURL: URL
    public let appGroup: String?
    public let kitVersion: String

    public init(
        baseURL: URL = URL(string: "https://engage.purple.ai")!,
        appGroup: String? = nil,
        kitVersion: String = "ios/1.0.0"
    ) {
        self.baseURL = baseURL
        self.appGroup = appGroup
        self.kitVersion = kitVersion
    }
}

public struct EngageIdentitySignature: Sendable, Equatable {
    public let ts: Int
    public let sig: String

    public init(ts: Int, sig: String) {
        self.ts = ts
        self.sig = sig
    }
}

public struct EngageNotificationPayload: Sendable, Equatable {
    public let recipientUUID: String?
    public let url: URL?
    public let targetURL: URL?
    public let rawData: [String: String]

    public init(recipientUUID: String?, url: URL?, targetURL: URL?, rawData: [String: String]) {
        self.recipientUUID = recipientUUID
        self.url = url
        self.targetURL = targetURL
        self.rawData = rawData
    }

    public static func from(userInfo: [AnyHashable: Any]) -> EngageNotificationPayload {
        var raw: [String: String] = [:]
        for (k, v) in userInfo {
            if let ks = k as? String, let vs = v as? String {
                raw[ks] = vs
            }
        }
        let recipientUUID = raw["recipient_uuid"]
        let url = raw["url"].flatMap(URL.init(string:))
        let targetURL = raw["target_url"].flatMap(URL.init(string:))
        return EngageNotificationPayload(recipientUUID: recipientUUID, url: url, targetURL: targetURL, rawData: raw)
    }
}

public struct EngagePushConfig: Codable, Sendable, Equatable {
    public struct FirebaseConfig: Codable, Sendable, Equatable {
        public let project_id: String
        public let application_id: String
        public let api_key: String
        public let sender_id: String
    }

    public let firebase: FirebaseConfig?
    public let delivery_figures: Bool
}

public enum EngageDeliveryEventType: String, Codable, Sendable {
    case delivered
    case shown
}
