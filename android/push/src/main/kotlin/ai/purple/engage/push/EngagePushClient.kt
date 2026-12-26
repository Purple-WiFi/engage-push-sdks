package ai.purple.engage.push

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URI
import java.time.Instant
import java.util.TimeZone

data class EngagePushOptions(
    val baseUrl: String = "https://engage.purple.ai",
    val kitVersion: String = "android/1.0.0",
)

data class EngageIdentitySignature(
    val ts: Long,
    val sig: String,
)

data class EngageFirebaseConfig(
    val projectId: String,
    val applicationId: String,
    val apiKey: String,
    val senderId: String,
)

data class EngagePushConfig(
    val firebase: EngageFirebaseConfig?,
    val deliveryFigures: Boolean,
)

data class EngageNotificationPayload(
    val recipientUuid: String?,
    val url: String?,
    val targetUrl: String?,
    val rawData: Map<String, String>,
) {
    companion object {
        fun from(data: Map<String, String>): EngageNotificationPayload =
            EngageNotificationPayload(
                recipientUuid = data["recipient_uuid"],
                url = data["url"],
                targetUrl = data["target_url"],
                rawData = data,
            )
    }
}

enum class EngageDeliveryEventType(val wire: String) {
    DELIVERED("delivered"),
    SHOWN("shown"),
}

interface EngagePushStorage {
    fun getString(key: String): String?
    fun putString(key: String, value: String?)
}

class InMemoryEngageStorage : EngagePushStorage {
    private val map = mutableMapOf<String, String>()
    override fun getString(key: String): String? = synchronized(map) { map[key] }
    override fun putString(key: String, value: String?) {
        synchronized(map) {
            if (value == null) map.remove(key) else map[key] = value
        }
    }
}

interface EngageHttpTransport {
    fun send(method: String, url: String, headers: Map<String, String>, body: String?): Pair<Int, String>
}

class HttpUrlConnectionTransport : EngageHttpTransport {
    override fun send(method: String, url: String, headers: Map<String, String>, body: String?): Pair<Int, String> {
        val conn = URI(url).toURL().openConnection() as HttpURLConnection
        conn.requestMethod = method
        conn.connectTimeout = 10_000
        conn.readTimeout = 10_000
        headers.forEach { (k, v) -> conn.setRequestProperty(k, v) }
        if (body != null) {
            conn.doOutput = true
            conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
        }
        val code = conn.responseCode
        val stream = if (code in 200..299) conn.inputStream else conn.errorStream
        val responseBody = stream?.bufferedReader()?.use { it.readText() } ?: ""
        return code to responseBody
    }
}

class EngagePushClient(
    private val storage: EngagePushStorage = InMemoryEngageStorage(),
    private val transport: EngageHttpTransport = HttpUrlConnectionTransport(),
) {
    private var siteKey: String? = null
    private var options: EngagePushOptions = EngagePushOptions()
    private var onOpened: ((EngageNotificationPayload) -> Unit)? = null

    fun initialize(siteKey: String, options: EngagePushOptions = EngagePushOptions()) {
        this.siteKey = siteKey
        this.options = options
        storage.putString(KEY_SITE_KEY, siteKey)
        storage.putString(KEY_BASE_URL, options.baseUrl)
    }

    fun deviceUuid(): String? = storage.getString(KEY_DEVICE_UUID)

    fun onNotificationOpened(handler: (EngageNotificationPayload) -> Unit) {
        this.onOpened = handler
    }

    fun fetchConfig(force: Boolean = false): EngagePushConfig {
        val cachedAt = storage.getString(KEY_CACHED_CONFIG_AT)?.toLongOrNull() ?: 0L
        val cachedRaw = storage.getString(KEY_CACHED_CONFIG)
        if (!force && cachedRaw != null && (Instant.now().epochSecond - cachedAt) < 86_400L) {
            return parseConfig(JSONObject(cachedRaw))
        }
        return try {
            val (code, body) = request("GET", "config", null)
            require(code in 200..299) { "Config fetch failed with HTTP $code" }
            val data = JSONObject(body).getJSONObject("data")
            storage.putString(KEY_CACHED_CONFIG, data.toString())
            storage.putString(KEY_CACHED_CONFIG_AT, Instant.now().epochSecond.toString())
            parseConfig(data)
        } catch (e: Exception) {
            if (cachedRaw != null) parseConfig(JSONObject(cachedRaw)) else throw e
        }
    }

    fun registerDevice(
        token: String,
        notificationsEnabled: Boolean,
        timeZone: String = TimeZone.getDefault().id,
        force: Boolean = false,
    ): String {
        val lastToken = storage.getString(KEY_LAST_TOKEN)
        val lastEnabled = storage.getString(KEY_LAST_ENABLED)
        val lastAt = storage.getString(KEY_LAST_REGISTERED_AT)?.toLongOrNull() ?: 0L
        val unchanged = lastToken == token &&
            lastEnabled == (if (notificationsEnabled) "1" else "0") &&
            (Instant.now().epochSecond - lastAt) < 86_400L
        if (!force && unchanged) {
            storage.getString(KEY_DEVICE_UUID)?.let { return it }
        }

        val body = JSONObject()
            .put("platform", "android")
            .put("token", token)
            .put("notifications_enabled", notificationsEnabled)
            .put("time_zone", timeZone)
            .toString()

        val extra = mutableMapOf<String, String>()
        storage.getString(KEY_DEVICE_SECRET)?.let { extra["X-Engage-Device-Secret"] = it }

        val (code, resp) = request("PUT", "devices", body, extra)
        require(code in 200..299) { "Register failed with HTTP $code" }
        val data = JSONObject(resp).getJSONObject("data")
        val uuid = data.getString("uuid")
        storage.putString(KEY_DEVICE_UUID, uuid)
        if (data.has("device_secret") && !data.isNull("device_secret")) {
            storage.putString(KEY_DEVICE_SECRET, data.getString("device_secret"))
        }
        storage.putString(KEY_LAST_TOKEN, token)
        storage.putString(KEY_LAST_ENABLED, if (notificationsEnabled) "1" else "0")
        storage.putString(KEY_LAST_REGISTERED_AT, Instant.now().epochSecond.toString())
        return uuid
    }

    fun login(identifier: String, signature: EngageIdentitySignature? = null) {
        val uuid = storage.getString(KEY_DEVICE_UUID) ?: error("Device not registered")
        val secret = storage.getString(KEY_DEVICE_SECRET) ?: error("Missing device secret")
        val body = JSONObject().put("identifier", identifier)
        if (signature != null) {
            body.put("ts", signature.ts).put("sig", signature.sig)
        }
        val (code, _) = request("POST", "devices/$uuid/login", body.toString(), mapOf("X-Engage-Device-Secret" to secret))
        require(code in 200..299) { "Login failed with HTTP $code" }
    }

    fun logout() {
        val uuid = storage.getString(KEY_DEVICE_UUID) ?: return
        val secret = storage.getString(KEY_DEVICE_SECRET) ?: return
        val (code, _) = request("POST", "devices/$uuid/logout", "{}", mapOf("X-Engage-Device-Secret" to secret))
        require(code in 200..299) { "Logout failed with HTTP $code" }
    }

    fun optOut() {
        val token = storage.getString(KEY_LAST_TOKEN) ?: return
        registerDevice(token = token, notificationsEnabled = false, force = true)
    }

    fun optIn() {
        val token = storage.getString(KEY_LAST_TOKEN) ?: return
        registerDevice(token = token, notificationsEnabled = true, force = true)
    }

    fun reportEvents(events: List<Triple<String, EngageDeliveryEventType, Instant>>) {
        if (events.isEmpty()) return
        val uuid = storage.getString(KEY_DEVICE_UUID) ?: return
        val secret = storage.getString(KEY_DEVICE_SECRET) ?: return
        val arr = JSONArray()
        events.take(50).forEach { (recipientUuid, type, at) ->
            arr.put(JSONObject().put("recipient_uuid", recipientUuid).put("type", type.wire).put("at", at.toString()))
        }
        val (code, _) = request(
            "POST",
            "devices/$uuid/events",
            JSONObject().put("events", arr).toString(),
            mapOf("X-Engage-Device-Secret" to secret),
        )
        require(code in 200..299) { "Events failed with HTTP $code" }
    }

    fun handleNotificationOpened(data: Map<String, String>) {
        val payload = EngageNotificationPayload.from(data)
        payload.url?.let { url ->
            runCatching { transport.send("GET", url, emptyMap(), null) }
        }
        onOpened?.invoke(payload)
    }

    private fun parseConfig(data: JSONObject): EngagePushConfig {
        val fb = if (data.has("firebase") && !data.isNull("firebase")) {
            val f = data.getJSONObject("firebase")
            EngageFirebaseConfig(
                projectId = f.getString("project_id"),
                applicationId = f.getString("application_id"),
                apiKey = f.getString("api_key"),
                senderId = f.getString("sender_id"),
            )
        } else null
        return EngagePushConfig(firebase = fb, deliveryFigures = data.optBoolean("delivery_figures", false))
    }

    private fun request(
        method: String,
        path: String,
        body: String?,
        extraHeaders: Map<String, String> = emptyMap(),
    ): Pair<Int, String> {
        val key = siteKey ?: storage.getString(KEY_SITE_KEY) ?: error("EngagePushClient not initialized")
        val base = (storage.getString(KEY_BASE_URL) ?: options.baseUrl).trimEnd('/')
        val headers = mutableMapOf(
            "Accept" to "application/json",
            "Content-Type" to "application/json",
            "X-Engage-Kit" to options.kitVersion,
        )
        headers.putAll(extraHeaders)
        return transport.send(method, "$base/api/push-kit/v1/sites/$key/$path", headers, body)
    }

    companion object {
        private const val KEY_DEVICE_UUID = "device_uuid"
        private const val KEY_DEVICE_SECRET = "device_secret"
        private const val KEY_LAST_TOKEN = "last_token"
        private const val KEY_LAST_ENABLED = "last_enabled"
        private const val KEY_LAST_REGISTERED_AT = "last_registered_at"
        private const val KEY_SITE_KEY = "site_key"
        private const val KEY_BASE_URL = "base_url"
        private const val KEY_CACHED_CONFIG = "cached_config"
        private const val KEY_CACHED_CONFIG_AT = "cached_config_at"
    }
}
