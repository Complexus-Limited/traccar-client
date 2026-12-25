# Complexus Client | Development Status & Handover

Updated: 2026-12-17 13:35 UTC  
Updated by: AI assistant  
Repository: `Complexus-Limited/traccar-client`  
Working folder: `C:\Users\AaronDonnelly\traccar-client`  
Machine: Windows  

## Current state

| Field | Verified value |
|---|---|
| Branch | `complexus-development` |
| HEAD commit SHA | `1cf50e845f029264bb53cc158afa72f957f2ba23` |
| HEAD commit subject | `Update app version` |
| Working tree | Dirty; many tracked changes, deletions, and untracked files are present. No changes were committed or pushed for this document update. |
| Flutter / Dart | Flutter 3.50.3 / Dart 3.14.3 |
| Latest analysis | `flutter analyze` — passed, no issues |
| Latest full tests | `flutter test` — passed (33 tests) |
| Focused B10 status tests | `flutter test test\complexus\beacon_status_test.dart` — passed (5 tests) |
| Latest Android build | `flutter build apk --debug` — succeeded |
| APK | `build\app\outputs\flutter-apk\app-debug.apk`, 227,252,387 bytes, modified 2026-12-17 13:29:10 |
| Latest APK installed? | No. The S23 installation earlier in the day predates this latest build. |

Build emitted non-fatal notices that Flutter will soon require newer Gradle, Android Gradle Plugin, and Kotlin versions, plus an Android SDK XML version warning.

## Implemented and verified in source/tests

### Traccar Client and Complexus

- The project remains the existing Flutter Traccar Client application; application ID is `org.traccar.client`.
- Default reporting URL and Complexus branding changes are present in the dirty working tree. Existing user-configured settings are intended to be preserved.
- Existing GPS tracking integration uses `traccar_client_sdk`; Firebase configuration remains present.
- Current Android source manifest removes inherited `BLUETOOTH_SCAN` permission flags, keeping `neverForLocation` removed.
- These broader app changes are not all covered by the latest B10-focused test run or a release/device regression test.

### B10 beacon registration and SOS

- B10 INFO and ACC frames use service data key `ffe1`, marker `A1`, and frame types `08` and `03`. The parser identifies the MAC from the expected reversed-byte positions.
- SOS payloads are parsed from service data key `a5fd`. UUID, major, minor, and optional transmit-power fields are decoded and normalized.
- Registration requires matching the selected MAC to a verified BLE peripheral before accepting its SOS UUID. The SOS queue and Traccar SOS alarm path remain implemented.
- Android restores a native low-power BLE `PendingIntent` scan for the registered Apple iBeacon UUID and MAC. Matching `0x004C` / `02 15` manufacturer frames are durably stored and submitted to unique expedited WorkManager delivery constrained to network availability. The worker uses the existing Traccar SDK, configuration, client ID and `alarm=sos` request, retains failures for retry, and marks delivery only after an HTTP-success response. Flutter imports the event without sending a duplicate alarm and acknowledges it after worker success. Duplicate suppression covers the SOS advertisement burst.
- Unit/widget tests cover B10 frame parsing, identity verification, SOS suppression/queue behavior, registration UI flows, and the new status panel.
- **Physical verification:** prior user/device reports say B10 discovery, MAC selection, SOS UUID registration, and foreground SOS detection worked on a Samsung Galaxy S23 Ultra. They were not repeated during the latest UI/status work. Do not treat this as current end-to-end verification.

### Main-screen B10 status

- A compact panel reports registration state, MAC, battery, motion, and the last valid beacon-status timestamp.
- Valid INFO/ACC advertisements update the timestamp only when their decoded MAC matches the registered MAC. ACC reception updates an accelerometer-frame timestamp; ACC packets do not enter the SOS queue.
- The raw battery byte at payload offset 2 is exposed as raw data only. Its meaning as a percentage or voltage is not verified, so the UI displays **Battery unknown**. No percentage conversion is used.
- The legacy reference describes ACC payloads with raw X/Y/Z bytes, but no validated scale, movement threshold, state bit, or counter was found. The UI therefore displays **Motion status unavailable**, not “Moving”.
- Status older than two minutes is marked potentially stale. These behaviors have focused tests but have not yet been checked on a physical beacon.

### B11

- No B11-specific parser, registration flow, help image, or test was found in the current repository. The B10 implementation must not be assumed to support B11.
- A B11 protocol specification, sample advertisements, and device illustration are needed before implementation can be assessed.

## Incomplete or unverified work

1. **Requested help image:** `assets/images/b10-back-help.png` is absent from both this repository and the local reference project. The current help popup still uses `assets/images/b10-back-guide.png`; the requested replacement and final image-fit/light-dark review remain blocked until the actual image is supplied. Do not invent a replacement or MAC address.
2. **Android locked-screen SOS:** native filtered `BluetoothLeScanner` `PendingIntent` scanning, durable outbox, and expedited WorkManager upload using the existing Traccar SDK are implemented. The worker needs the SDK's location permissions and network and is subject to Android/OEM scheduling; the 10-second target is not guaranteed. No locked-screen phone test or live-server receipt has been performed.
3. **Android lifecycle limits:** Android 8+ uses the background `PendingIntent` scan and WorkManager; older versions use an in-process scan callback and cannot detect after process death. WorkManager can retry offline or failed uploads, but duplicates are possible if the server accepts an upload and the process dies before local success is persisted. The SDK reports HTTP success, not confirmation of downstream Traccar alarm processing.
4. **iOS background SOS:** native `CLBeaconRegion` monitoring is implemented for a registered iBeacon UUID and stores a pending event in `UserDefaults`. It depends on CoreLocation authorization/background behavior. CoreLocation region monitoring does not decode arbitrary `a5fd` service data; verify the B10's actual iOS advertisement before claiming compatibility. If SOS is only custom service data, native CoreBluetooth background-central scanning and state restoration need separate investigation and device tests.
5. **Offline delivery:** Android WorkManager waits for connectivity and retries retained native events. Dart imports native events for durable recovery/status but does not independently send them, preventing simultaneous Dart/worker alarm uploads. Process/store tests exercise offline retention and successful retry; actual WorkManager scheduling and server behavior still need build/device validation.
6. **Hardware and server testing:** latest main-screen telemetry, locked-screen/background detection, offline retries, live Traccar delivery, and iOS behavior still require controlled physical-device/server validation.
7. **Release readiness:** latest APK is a debug build; release signing, store packaging, and production rollout have not been verified.

## Latest verification record

Commands run for the latest implementation:

```text
flutter analyze
No issues found.

flutter test
All tests passed (33).

flutter test test\complexus\beacon_status_test.dart
All tests passed (5).

flutter build apk --debug
Built build\app\outputs\flutter-apk\app-debug.apk
```

No installation was performed after this build. No source, permission, Firebase, Traccar, SOS-queue, application-ID, or iOS-monitoring changes were made as part of the status-document update.

## Issue #6 implementation check (2026-12-23)

- Native Kotlin decoder, event-store/outbox, and scan-permission regression programs passed (4 decoder, 8 store/delivery, and 7 permission tests), including legacy-outbox migration, iBeacon-vs-INFO/ACC recognition, registered UUID/MAC matching, restart persistence, burst deduplication, offline retention/retry, timeout and cancellation retention, and API-specific scan permissions.
- Flutter analysis/tests and Android debug/release builds were attempted but could not run: Flutter/Dart is unavailable, and Gradle configuration stops because `android/local.properties` (with `flutter.sdk`) is absent.
- No WorkManager device execution, locked-screen phone test, or live Traccar delivery test was performed. These remain required QA checks; HTTP 2xx test semantics do not prove downstream alarm processing.

## Headless SOS worker review (2026-12-23)

- The app calls `GeolocationService.tracker.init(Preferences.buildConfig())` in `lib/main.dart` before the UI can register a beacon. The SDK's `init` persists its `Config` to `tracker.db`; its native `sharedTracker()` reloads that config in a new process and returns null only when no config was previously saved (`traccar-client-sdk` v1.1.5 `Tracker.kt`, `ConfigStore.kt`, and `TrackerStartup.kt`). The app config persists the reporting endpoint and existing device ID; its `headers` remain empty unless supplied through the SDK.
- The SDK's suspend `Tracker.requestPosition("sos")` fetches one position and uploads it using the configured endpoint, headers, and device ID. Its Android context extension can launch a permission Activity, so the worker uses the suspend member API after checking location permission and does not depend on a Flutter engine.
- WorkManager instrumentation coverage was added for a connected-network constraint, expedited quota fallback, exponential backoff, retained events while the constraint is unmet and after a failed upload, retry/recreation, and delivered-state persistence without launching an Activity. AndroidX `TestDriver` can mark constraints met but has no API to make them unmet again, so the test cannot simulate a network drop specifically during the retry backoff. It uses a fake upload result and has not run in this environment; it does not prove a real SDK upload or process-kill recovery.

## Current uncommitted changes

The following is the observed `git status --porcelain -uall` inventory. These changes predate or span earlier work; their individual authorship/provenance was not established during this document update.

### Tracked modified files

```text
.gitignore
README.md
android/app/src/main/AndroidManifest.xml
android/app/src/main/res/drawable/ic_launcher_foreground.xml
android/app/src/main/res/mipmap-hdpi/ic_launcher.png
android/app/src/main/res/mipmap-mdpi/ic_launcher.png
android/app/src/main/res/mipmap-xhdpi/ic_launcher.png
android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png
android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png
ios/Runner/AppDelegate.swift
ios/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json
ios/Runner/Info.plist
lib/main.dart
lib/main_screen.dart
lib/preferences.dart
lib/settings_screen.dart
pubspec.yaml
```

### Tracked deleted files

Legacy PNGs under `ios/Runner/Assets.xcassets/AppIcon.appiconset/`:

```text
100.png, 1024.png, 114.png, 120.png, 144.png, 152.png, 167.png,
180.png, 20.png, 29.png, 40.png, 50.png, 57.png, 58.png, 60.png,
72.png, 76.png, 80.png, 87.png
```

### Untracked files and directories

```text
DEVELOPMENT_STATUS.md
THIRD_PARTY_NOTICES.md
assets/images/b10-back-guide.png
lib/about_screen.dart
lib/complexus/beacon_discovery.dart
lib/complexus/beacon_screen.dart
lib/complexus/beacon_service.dart
lib/complexus/beacon_status.dart
lib/complexus/ble_diagnostic_pseudonyms.dart
lib/complexus/ibeacon.dart
lib/complexus/sos_event_queue.dart
test/complexus/beacon_discovery_test.dart
test/complexus/beacon_screen_test.dart
test/complexus/beacon_status_test.dart
test/complexus/ble_diagnostic_pseudonyms_test.dart
test/complexus/ibeacon_test.dart
test/preferences_test.dart
```

Also untracked iOS launcher PNGs under `ios/Runner/Assets.xcassets/AppIcon.appiconset/`:

```text
Icon-App-1024x1024@1x.png
Icon-App-20x20@1x.png, Icon-App-20x20@2x.png, Icon-App-20x20@3x.png
Icon-App-29x29@1x.png, Icon-App-29x29@2x.png, Icon-App-29x29@3x.png
Icon-App-40x40@1x.png, Icon-App-40x40@2x.png, Icon-App-40x40@3x.png
Icon-App-50x50@1x.png
Icon-App-57x57@1x.png
Icon-App-60x60@2x.png, Icon-App-60x60@3x.png
Icon-App-72x72@1x.png, Icon-App-72x72@2x.png
Icon-App-76x76@1x.png
Icon-App-83.5x83.5@2x.png
```

`DEVELOPMENT_STATUS.md` itself is currently untracked. No commit or push was performed while updating it; remote synchronization state was not checked.

## Recommended next steps

1. Supply the actual `b10-back-help.png`; then replace the existing help illustration and verify small-screen layout and both themes.
2. Obtain B10 vendor documentation or controlled captures that establish battery-byte meaning and ACC axis encoding/calibration before adding percentage or motion-state claims.
3. Design and test the native Android SOS scanning/event-persistence path on the S23 before implementing background monitoring.
4. Verify iOS B10 advertisement format and test region/CoreBluetooth behavior while locked and after process termination.
5. Confirm whether B11 is in scope and obtain its protocol/image material.
6. Re-run GPS, registration, foreground SOS, server delivery, and settings-preservation checks before any release or install.
