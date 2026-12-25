# Complexus Client

Complexus Client is based on the open-source [Traccar Client](https://www.traccar.org/client).
It retains Traccar GPS tracking and adds B10 emergency-beacon registration and SOS reporting.
**Monitor What Matters.**

Distribution links will be added when Complexus-branded releases are published.

## Overview

Complexus Client is a GPS tracking and personal safety app for Android and iOS. It
retains the upstream Traccar tracking workflow and can report SOS alarms from a
registered B10 iBeacon to a compatible Traccar reporting endpoint.

- **GPS tracking**: Configure location reporting and tracking behavior in the app.
- **B10 beacon**: Register a beacon and queue SOS reports for delivery to the server.
- **Configurable endpoint**: Existing server settings are preserved; new installations
  use the Complexus reporting URL described below.

Location reports are sent to the configured endpoint. The inherited Firebase Messaging
and Crashlytics integrations still use the upstream Traccar Firebase project; review
and replace that configuration, privacy disclosures, and platform registrations before
publishing a Complexus-branded release.

## Build

Standard Flutter project:

```shell
flutter pub get
flutter run
```

## Team

- Anton Tananaev ([anton@traccar.org](mailto:anton@traccar.org))

## License

Apache License, Version 2.0. See [LICENSE.txt](https://github.com/traccar/traccar-client/blob/master/LICENSE.txt) for details.

## Complexus B10 beacon support

The configured server URL is a Traccar Client SDK reporting endpoint, not necessarily
the Traccar web interface. New installations default to `https://tracking.complexus.uk`;
existing saved server settings are preserved. Verify that this hostname accepts the
Traccar Client SDK's reporting protocol before production use.

B10 registration filters Apple manufacturer data for valid iBeacon advertisements and
stores the SOS UUID separately from the optional MAC address. The MAC is registration
metadata only; it is not used to derive the UUID.

The current Traccar Client SDK exposes `requestPosition(alarm: 'sos')` and reports
whether the HTTP upload was accepted. Android uses expedited, unique WorkManager work
with a connected-network constraint to send durable native events independently of
the Flutter UI; failed attempts remain queued for WorkManager retry. Expedited quota
exhaustion falls back to regular work. SDK limitations mean the beacon UUID, source,
and original detection timestamp are retained locally but cannot be attached as
custom attributes to the uploaded position. HTTP acceptance does not confirm that
Traccar processed the alarm or generated a notification; confirm server rules
separately.

Android 8.0 and later use a manufacturer-filtered BLE `PendingIntent` scan for the
registered iBeacon UUID; Android 7.x uses an in-process scan callback. Both validate
the advertised UUID and MAC and durably queue SOS events before enqueueing WorkManager
delivery. New worker-managed events are imported without a competing Dart upload and
acknowledged after the worker reports an accepted upload. Legacy six-field outbox
events and ambiguous transitional records remain Dart-managed and are acknowledged
after durable Flutter import. Android 10+ also requires background
location for the SDK's location request; Android 10/11 need background location for
locked-screen scanning, and Android 12+ scanning uses Nearby Devices permission
without requiring `BLUETOOTH_CONNECT`. Android 8.0+ pending-intent scans can wake the
receiver after process death; Android 7.x scanning requires the process. WorkManager
is subject to Doze, OEM scheduling and permission
restrictions, so delivery timing is best-effort, not guaranteed. A duplicate upload
is possible if the server accepts it and the process dies before success is saved
locally because the SDK/server protocol
exposes no idempotency key. Locked-screen capture and Traccar receipt still need
physical-device and server verification.

iOS uses CoreLocation iBeacon region monitoring for the selected UUID, subject to
Always Location authorization and Apple's background execution behavior. Neither
platform has been validated on physical devices as part of this source change.

### Physical-device validation checklist

1. Confirm the B10's configured SOS UUID independently, then register it by pressing
   the physical SOS button and selecting the matching discovered UUID. Verify RSSI
   updates and ensure the registration press does not create an SOS event.
2. Observe INFO and ACC advertising without pressing SOS; neither should appear as an
   emergency. Press SOS afterward and confirm one SOS position reaches the configured
   Traccar endpoint.
3. Check Traccar's received position and server-side event rules. Confirm that its
   `alarm=sos` field produces the intended alert; the app does not set server rules.
4. Disconnect network access during a test activation and keep the app closed. Verify
   the native outbox remains pending, restore connectivity, and confirm WorkManager
   retries without opening Flutter. Check the received position separately from
   server-side alarm/notification processing.
5. On Android, test Bluetooth off, permission denial, location services off, screen
   lock, backgrounding, battery restrictions, and force-stop behavior on supported
   Android versions. Disabling battery optimization does not remove OS scheduling
   restrictions or guarantee delivery.
6. On iOS, test Bluetooth and location permission states, region entry/exit, app
   suspension and termination. Region wakeups and delivery depend on iOS authorization
   and OS behavior and must not be assumed reliable without device testing.
7. Verify `https://tracking.complexus.uk` is the Traccar reporting API endpoint, not
   merely the web UI host; test the SDK reporting protocol, TLS, device registration,
   event mapping and notifications with the server administrator.

The original Traccar launcher artwork and application identifiers are retained pending
approved Complexus brand assets and confirmation of any platform SDK licensing impacts.
The app's About screen links to Flutter's bundled open-source licence display.
