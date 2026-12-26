# Purple Engage Push SDKs

Official client kits for **Purple Engage Push** across four platforms, built from one shared specification ([`spec/kit-behaviour.md`](spec/kit-behaviour.md)):

| Platform | Package | Directory |
|---|---|---|
| iOS (Swift) | Swift Package `EngagePush` (+ CocoaPods `EngagePush.podspec`) | [`ios/`](ios/) |
| Android (Kotlin) | Maven Central `ai.purple.engage:push` | [`android/`](android/) |
| React Native / Expo | npm `@purple-ai/engage-push` (with Expo config plugin) | [`react-native/`](react-native/) |
| Flutter | pub.dev `engage_push` | [`flutter/`](flutter/) |

## Shared API

Every kit exposes the same 7 calls:

- `initialize(siteKey, options?)`
- `requestPermission()`
- `login(identifier, signature?)` (`signature = { ts, sig }`)
- `logout()`
- `optOut()`
- `optIn()`
- `onNotificationOpened(handler)`

All trust, consent, and rate-limit rules live on Engage's servers (`/api/push-kit/v1/sites/{siteKey}/...`). Kits are thin clients: fetch config, obtain the OS push token, register with the site key, open Engage's tap URL, and report `delivered` / `shown`.
