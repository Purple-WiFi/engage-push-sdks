# Engage Push Kit Behaviour Specification (v1)

This specification defines the exact wire contract and client behaviour implemented by all four Engage Push kits (iOS, Android, React Native/Expo, Flutter).

## 1. Wire Contract (`/api/push-kit/v1`)

Base URL: `{baseUrl}/api/push-kit/v1/sites/{siteKey}` (default `baseUrl`: `https://engage.purple.ai`).

### Common Headers
- `Accept: application/json`
- `Content-Type: application/json`
- `X-Engage-Kit: <platform-kit>/<semver>` (e.g., `ios/1.0.0`, `android/1.0.0`, `react-native/1.0.0`, `flutter/1.0.0`)
- `X-Engage-Device-Secret: <secret>` (required on every request that addresses an existing device, and on re-registration of an existing token)

### Endpoints

1. **`GET /config`**
   - Response `200`:
     ```json
     {
       "data": {
         "firebase": {
           "project_id": "purple-engage-push",
           "application_id": "1:562133750227:android:...",
           "api_key": "AIza...",
           "sender_id": "562133750227"
         },
         "delivery_figures": true
       }
     }
     ```
   - Cache for **24 hours**. On network failure, fall back to the last cached copy.

2. **`PUT /devices`**
   - Request:
     ```json
     {
       "platform": "ios | android",
       "token": "<apns-hex-or-fcm-token>",
       "notifications_enabled": true,
       "time_zone": "Europe/London",
       "apns_environment": "production | sandbox"
     }
     ```
   - `apns_environment` is sent on iOS only, read from the app's `aps-environment` entitlement (`development` -> `sandbox`, `production` -> `production`).
   - Response `200`:
     ```json
     {
       "data": {
         "uuid": "<device-uuid>",
         "device_secret": "<64-char-hex-secret>",
         "trust": "anonymous | unverified | verified"
       }
     }
     ```
   - Re-registration cadence: call `PUT /devices` immediately when `token`, `notifications_enabled`, `apns_environment`, or `time_zone` changes; otherwise at most once every 24 hours.

3. **`POST /devices/{uuid}/login`**
   - Headers: `X-Engage-Device-Secret`
   - Request:
     ```json
     {
       "identifier": "ann@example.org",
       "ts": 1790931842,
       "sig": "<optional-hmac-sha256-hex>"
     }
     ```
   - Signature payload (computed on customer's server): `HMAC-SHA256(identity_secret, "{identifier}|{ts}|{device_uuid}")`.
   - Response `200`: `{ "data": { "accepted": true } }` (always identical whether or not the email matches a contact).

4. **`POST /devices/{uuid}/logout`**
   - Headers: `X-Engage-Device-Secret`
   - Response `200`: `{ "data": { "accepted": true } }`

5. **`POST /devices/{uuid}/events`**
   - Headers: `X-Engage-Device-Secret`
   - Request (up to 50 events):
     ```json
     {
       "events": [
         {
           "recipient_uuid": "<uuid>",
           "type": "delivered | shown",
           "at": "2026-12-26T22:00:00Z"
         }
       ]
     }
     ```
   - Response `202`: `{ "data": { "accepted": true } }`

## 2. Storage & Security
- **iOS**: Store `device_uuid`, `device_secret`, `site_key`, and `base_url` in a shared **App Group Keychain** (`group.<bundle-id>.engage-push` by default, configurable via `appGroup` option) so the `EngagePushExtension` Notification Service Extension can report `delivered` and `shown`.
- **Android**: Store `device_uuid` and `device_secret` in `EncryptedSharedPreferences` (AndroidX Security Crypto) and initialize Firebase dynamically via `FirebaseApp.initializeApp(context, FirebaseOptions, "engage-push")` using `GET /config` — no `google-services.json` required.

## 3. Notification Payload & Taps
Every push notification sent by Engage includes in its data dictionary:
- `recipient_uuid`: UUID of the recipient row (used for `delivered` and `shown` reports)
- `url`: Engage short link that counts the tap and redirects to `target_url`
- `target_url`: Original destination URL

When the user taps a notification:
1. If `url` is present, the kit fires a background GET (or opens `url`) so Engage records the tap (`push.opened`).
2. The kit invokes the registered `onNotificationOpened` handler with `{ recipientUuid, url, targetUrl, rawData }`.
