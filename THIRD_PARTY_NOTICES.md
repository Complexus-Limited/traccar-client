# Third-party and modification notices

## Traccar Client

This application is based on the Traccar Client project and continues to use its GPS
tracking implementation. The original `LICENSE.txt` and copyright notices are retained.
See the upstream project at <https://github.com/traccar/traccar-client>.

## Traccar Client SDK

The Flutter integration uses `traccar_client_sdk`, distributed under Apache License 2.0.
Its `requestPosition(alarm: 'sos')` operation is used for beacon SOS reports.

## Added dependencies

- `flutter_reactive_ble` is distributed under BSD-3-Clause. Its copyright and
  redistribution terms are available with the package source.
- `permission_handler` is distributed under MIT. Its copyright and redistribution
  terms are available with the package source.
- `mobile_scanner` was already a project dependency and is reused for QR capture.

The About screen uses Flutter's built-in license display to show notices for the Flutter
SDK and resolved Dart/Flutter dependencies. Review package notices and any separately
licensed platform SDKs again before commercial distribution.

## Complexus modifications

Complexus Limited modifications add Complexus branding, B10 iBeacon registration,
foreground BLE discovery, SOS event queuing, and Traccar SOS-alarm uploads. These
modifications do not replace or claim ownership of the original Traccar Client or
third-party work.
