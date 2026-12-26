package ai.purple.engage.push

import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals

class EngagePushClientTest {
    @Test
    fun registersLogsInReportsEventsAndOpensTapLink() {
        val calls = mutableListOf<Triple<String, String, Map<String, String>>>()
        val transport = object : EngageHttpTransport {
            override fun send(method: String, url: String, headers: Map<String, String>, body: String?): Pair<Int, String> {
                calls.add(Triple(method, url, headers))
                return when {
                    url.endsWith("/config") -> 200 to """{"data":{"firebase":{"project_id":"purple-engage-push","application_id":"1:1:android:1","api_key":"k","sender_id":"1"},"delivery_figures":true}}"""
                    url.endsWith("/devices") -> 200 to """{"data":{"uuid":"dev-android-1","device_secret":"sec-android-1","trust":"anonymous"}}"""
                    else -> 200 to """{"data":{"accepted":true}}"""
                }
            }
        }

        val client = EngagePushClient(InMemoryEngageStorage(), transport)
        client.initialize("site-1", EngagePushOptions(baseUrl = "https://engage.test"))

        val cfg = client.fetchConfig()
        assertEquals("purple-engage-push", cfg.firebase?.projectId)

        val uuid = client.registerDevice(token = "fcm-token-1", notificationsEnabled = true)
        assertEquals("dev-android-1", uuid)
        // Re-registration within 24h with unchanged token is skipped.
        assertEquals("dev-android-1", client.registerDevice(token = "fcm-token-1", notificationsEnabled = true))
        assertEquals(2, calls.size)

        client.login("ann@example.org", EngageIdentitySignature(1700000000L, "abc"))
        assertEquals("sec-android-1", calls.last().third["X-Engage-Device-Secret"])

        client.reportEvents(listOf(Triple("rec-1", EngageDeliveryEventType.DELIVERED, Instant.now())))
        assertEquals("https://engage.test/api/push-kit/v1/sites/site-1/devices/dev-android-1/events", calls.last().second)

        var opened: EngageNotificationPayload? = null
        client.onNotificationOpened { opened = it }
        client.handleNotificationOpened(mapOf("recipient_uuid" to "rec-1", "url" to "https://engage.test/l/xyz", "target_url" to "https://shop.test/deal"))
        assertEquals("https://shop.test/deal", opened?.targetUrl)
        assertEquals("https://engage.test/l/xyz", calls.last().second)
    }
}
