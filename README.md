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
whether that upload succeeded. The app persists pending SOS events and retries while
running or when it next resumes. SDK limitations mean the beacon UUID, source, and
original detection timestamp are retained in the local delivery queue but cannot be
attached as custom attributes to the uploaded position. Confirm Traccar server alarm
mapping and notification rules separately; an `alarm=sos` upload does not by itself
guarantee a server notification.

Android 8.0 and later use a manufacturer-filtered BLE `PendingIntent` scan for the
registered iBeacon UUID; Android 7.x uses an in-process scan callback. Both validate
the advertised UUID and MAC and durably queue SOS events before handing them to the
app's existing retry queue. Pending events replay when the Flutter app starts or
resumes. Android 10/11 also requires background location permission for locked-screen
scan delivery; newer Android versions require Nearby Devices access. On Android 8.0
and later a pending-intent scan can wake the receiver after process death. When the
Flutter engine is unavailable, delivery still waits for the app to restart or resume;
live delivery without the engine is not implemented. Android 7.x cannot capture SOS
while the app process is absent. Traccar location delivery separately requires its
location permissions. Locked-screen detection and delivery still need physical-device
and server verification and are not an emergency-grade guarantee.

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
4. Disconnect network access during a test activation, then restore it and bring the
   app back to the foreground. Confirm the local queue remains pending until the SDK
   confirms an upload.
5. On Android, test Bluetooth off, permission denial, location services off, screen
   lock, backgrounding, battery restrictions, and force-stop behavior on supported
   Android versions. Disabling battery optimization does not enable background scanning.
   Scanning is intentionally foreground-only in this implementation.
6. On iOS, test Bluetooth and location permission states, region entry/exit, app
   suspension and termination. Region wakeups and delivery depend on iOS authorization
   and OS behavior and must not be assumed reliable without device testing.
7. Verify `https://tracking.complexus.uk` is the Traccar reporting API endpoint, not
   merely the web UI host; test the SDK reporting protocol, TLS, device registration,
   event mapping and notifications with the server administrator.

The original Traccar launcher artwork and application identifiers are retained pending
approved Complexus brand assets and confirmation of any platform SDK licensing impacts.
The app's About screen links to Flutter's bundled open-source licence display.
