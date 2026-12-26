import Foundation
import EngagePush

/// Helper called from the app's UNNotificationServiceExtension (`didReceive(_:withContentHandler:)`)
/// to report `delivered` and `shown` using the App Group Keychain credentials written by the main app.
public final class EngageNotificationServiceHelper: @unchecked Sendable {
    private let client: EngagePushClient

    public init(appGroup: String? = nil, storage: EngagePushStorage? = nil, transport: EngageHTTPTransport = URLSessionEngageTransport()) {
        let resolvedStorage = storage ?? KeychainEngageStorage(accessGroup: appGroup)
        self.client = EngagePushClient(storage: resolvedStorage, transport: transport)
    }

    public func reportReceivedAndShown(userInfo: [AnyHashable: Any], now: Date = Date()) async {
        let payload = EngageNotificationPayload.from(userInfo: userInfo)
        guard let recipientUUID = payload.recipientUUID else { return }
        try? await client.reportEvents([
            (recipientUUID: recipientUUID, type: .delivered, at: now),
            (recipientUUID: recipientUUID, type: .shown, at: now),
        ])
    }
}
