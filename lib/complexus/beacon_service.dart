import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:permission_handler/permission_handler.dart';

import '../geolocation_service.dart';
import '../preferences.dart';
import 'ble_diagnostic_pseudonyms.dart';
import 'beacon_discovery.dart';
import 'beacon_status.dart';
import 'ibeacon.dart';
import 'native_sos_handoff.dart';
import 'sos_event_queue.dart';

void _logBleDebug(String message) {
  if (kDebugMode) debugPrint('COMPLEXUS_BLE_DEBUG $message');
}

abstract interface class BeaconRegistrationController {
  ValueNotifier<List<BeaconDiscoveryDevice>> get discoveryDevices;
  ValueNotifier<String?> get selectedBeacon;
  ValueNotifier<String> get status;
  ValueNotifier<String> get deliveryStatus;
  ValueNotifier<String?> get registrationPrompt;
  ValueNotifier<String?> get registrationError;

  String? get selectedUuid;
  String? get mac;
  BeaconRegistrationRecord? get registrationRecord;
  bool get isScanning;
  bool get isRegistrationMode;
  bool get isPairing;
  bool get isRegistrationDeviceVerified;

  Future<void> startRegistrationScan();
  Future<void> stopRegistrationScan();
  Future<void> beginBeaconRegistration(String value);
  void cancelBeaconRegistration();
  Future<void> removeBeacon();
}

// Complexus Limited additions: B10 discovery, region monitoring, and SOS delivery.
class BeaconService
    with WidgetsBindingObserver
    implements BeaconRegistrationController {
  BeaconService._();

  static final BeaconService instance = BeaconService._();
  static const _regionChannel = MethodChannel('complexus/beacon_region');
  static const registrationSuppression = Duration(seconds: 60);
  static const _registrationTimeout = Duration(seconds: 60);
  static const _retryInterval = Duration(seconds: 30);

  @override
  final discoveryDevices = ValueNotifier<List<BeaconDiscoveryDevice>>([]);
  @override
  final selectedBeacon = ValueNotifier<String?>(null);
  final beaconStatus = ValueNotifier<B10BeaconStatus?>(null);
  @override
  final status = ValueNotifier<String>('Beacon monitoring is not configured.');
  @override
  final deliveryStatus = ValueNotifier<String>('No emergency recorded.');

  // Timestamp for logging - use DateTime.now().millisecondsSinceEpoch for consistency
  DateTime get timestamp => DateTime.now();
  @override
  final registrationPrompt = ValueNotifier<String?>(null);
  @override
  final registrationError = ValueNotifier<String?>(null);

  final FlutterReactiveBle _ble = FlutterReactiveBle();
  final BeaconDiscoveryIndex _discovery = BeaconDiscoveryIndex();
  final BeaconRegistrationHandshake _handshake = BeaconRegistrationHandshake();
  final SosEventQueue _outbox = SosEventQueue();
  final BleDiagnosticPseudonyms _diagnosticPseudonyms =
      BleDiagnosticPseudonyms();
  StreamSubscription<DiscoveredDevice>? _scanSubscription;
  StreamSubscription<BleStatus>? _bleStatusSubscription;
  Timer? _pruneTimer;
  Timer? _registrationTimer;
  Timer? _retryTimer;
  SosEventGate _eventGate = SosEventGate();
  String? _selectedUuid;
  String? _mac;
  bool _initialized = false;
  bool _registrationMode = false;
  bool _monitorDesired = false;
  bool _nativeSosScanReady = false;
  bool _retryInProgress = false;
  bool _savingEmergency = false;
  Completer<void>? _retryCompletion;
  final SosHandoffSerial _emergencySerial = SosHandoffSerial();
  bool _outboxLoadFailed = false;
  bool _savingRegistration = false;
  BeaconRegistrationRecord? _registrationRecord;

  @override
  String? get selectedUuid => _selectedUuid;
  @override
  String? get mac => _mac;
  @override
  BeaconRegistrationRecord? get registrationRecord => _registrationRecord;
  @override
  bool get isScanning => _scanSubscription != null;
  @override
  bool get isRegistrationMode => _registrationMode;
  @override
  bool get isPairing => _handshake.mac != null;
  @override
  bool get isRegistrationDeviceVerified => _handshake.hasVerifiedDevice;

  Future<void> dispose() async {
    WidgetsBinding.instance.removeObserver(this);
    _retryTimer?.cancel();
    _retryTimer = null;
    _registrationTimer?.cancel();
    _registrationTimer = null;
    await _bleStatusSubscription?.cancel();
    _bleStatusSubscription = null;
    await _stopScan();
    discoveryDevices.dispose();
    selectedBeacon.dispose();
    beaconStatus.dispose();
    status.dispose();
    deliveryStatus.dispose();
    registrationPrompt.dispose();
    registrationError.dispose();
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    _bleStatusSubscription = _ble.statusStream.listen(
      _onBleStatus,
      onError: (Object error) {
        status.value = 'Bluetooth status unavailable: $error';
      },
    );
    _retryTimer = Timer.periodic(_retryInterval, (_) => retryPendingEvents());

    final preferences = Preferences.instance;
    String? registrationReadError;
    final savedRegistration = preferences.getString(
      Preferences.beaconRegistration,
    );
    
    // Restore beacon region state from Android on startup if registration exists
    if (savedRegistration != null) {
      try {
        final decoded = jsonDecode(savedRegistration);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('Saved beacon registration is invalid.');
        }
        final record = BeaconRegistrationRecord.fromJson(decoded);

        // Restore beacon registration state from Android native layer if found
        if (Platform.isAndroid) {
          try {
            await _regionChannel.invokeMapMethod('read');
            // Always sync Flutter registration to Android using write method
            // This handles the case where read returns null (no existing registration)
            // or where a different beacon is registered on Android
            try {
              await _regionChannel.invokeMethod(
                'write',
                {'uuid': record.uuid, 'mac': record.mac},
              );
              debugPrint(
                '[$timestamp] [BEACON_REGION] Restored registration synced to native (read was null or UUID mismatch)',
              );
            } on PlatformException catch (e) {
              registrationReadError = 'Could not sync beacon registration: ${e.message}';
              debugPrint('[$timestamp] [BEACON_REGION] Write failed: $e');
            }
          } on PlatformException catch (e) {
            registrationReadError = 'Could not read saved beacon state from Android: ${e.message}';
            debugPrint('[$timestamp] [BEACON_REGION] Read failed: $e');
          }
        }

    _registrationRecord = record;
        _selectedUuid = record.uuid;
        _mac = record.mac;
        if (!record.verifiedIdentity) {
          registrationReadError =
              'The saved beacon registration predates identity verification. '
              'It remains monitored; re-register to verify its MAC.';
        }
      } on FormatException catch (error) {
        registrationReadError =
            'Saved beacon registration could not be read: ${error.message}';
      } on TypeError catch (error) {
        registrationReadError =
            'Saved beacon registration has invalid data: $error';
      }
    } else {
      _selectedUuid = IBeaconFrame.normalizeUuid(
        preferences.getString(Preferences.beaconUuid) ?? '',
      );
      _mac = IBeaconFrame.normalizeMac(
        preferences.getString(Preferences.beaconMac) ?? '',
      );
      if (Platform.isAndroid && _selectedUuid != null && _mac != null) {
        try {
          await _regionChannel.invokeMethod(
            'write',
            {'uuid': _selectedUuid, 'mac': _mac},
          );
        } on PlatformException catch (error) {
          registrationReadError =
              'Could not sync beacon registration to Android: ${error.message}';
        }
      }
    }
    selectedBeacon.value = _selectedUuid;
    final lastEvent = preferences.getInt(Preferences.lastSosEventAt);
    final suppressedUntil = preferences.getInt(
      Preferences.beaconSuppressedUntil,
    );
    await _loadOutbox();
    _eventGate = SosEventGate(
      suppressedUntil:
          suppressedUntil == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(suppressedUntil),
      lastAcceptedAt:
          lastEvent != null
              ? DateTime.fromMillisecondsSinceEpoch(lastEvent)
              : _outbox.events.isEmpty
              ? null
              : DateTime.fromMillisecondsSinceEpoch(
                _outbox.events.last.timestamp,
              ),
    );

    if (Platform.isIOS || Platform.isAndroid) {
      _regionChannel.setMethodCallHandler(_handleNativeCall);
    }
    if (Platform.isIOS) {
      final pendingEvent = await _regionChannel
          .invokeMapMethod<Object?, Object?>('peekPendingSOS');
      if (pendingEvent != null) {
        await _handleNativeSOS(pendingEvent);
      }
    } else if (Platform.isAndroid) {
      await _replayNativeSosEvents();
    }

    await retryPendingEvents();
    if (_selectedUuid == null) {
      status.value =
          registrationReadError ??
          'Add an emergency beacon in Settings to begin.';
    } else {
      await startMonitoring(requestPermissions: false);
      if (registrationReadError != null) {
        status.value = registrationReadError;
      }
    }
  }

  Future<void> _handleNativeCall(MethodCall call) async {
    if (call.method == 'sosDetected' && call.arguments is String) {
      await _onEmergencyAdvertisement(call.arguments as String);
    } else if ((call.method == 'sosDetected' ||
            call.method == 'sosDelivered') &&
        call.arguments is Map) {
      final event = Map<Object?, Object?>.from(call.arguments as Map);
      await _emergencySerial.run(() => _handleNativeSOS(event));
    } else if (call.method == 'monitoringError' && call.arguments is String) {
      status.value = 'iBeacon region monitoring error: ${call.arguments}';
    }
  }

  Future<void> _handleNativeSOS(Map<Object?, Object?> event) async {
    final uuid = event['uuid'];
    final timestamp = event['timestamp'];
    if (uuid is! String || timestamp is! int) return;
    final eventId = event['id'];
    if (Platform.isAndroid) {
      if (eventId is! String) return;
      if (!matchesRegisteredNativeSos(
        eventUuid: uuid,
        eventMac: event['mac'] is String ? event['mac'] as String : null,
        registeredUuid: _selectedUuid,
        registeredMac: _mac,
      )) {
        return;
      }
      final delivered = event['delivered'] == true;
      final workerManaged = event['workerManaged'] == true;
      await persistNativeSosBeforeAcknowledge(
        deliveryRequired: workerManaged,
        delivered: delivered,
        persist: () async {
          final previousOutbox = _outbox.toJson();
          try {
            _outbox.importNative(
              id: eventId,
              uuid: IBeaconFrame.normalizeUuid(uuid)!,
              timestamp: DateTime.fromMillisecondsSinceEpoch(timestamp),
              workerManaged: workerManaged,
              delivered: delivered,
              duplicateWindow: _eventGate.duplicateWindow,
            );
            await _saveOutbox();
            return true;
          } on Exception catch (error) {
            _outbox.loadJson(previousOutbox);
            deliveryStatus.value = 'SOS detected but could not be saved: $error';
            status.value = 'Emergency delivery needs attention.';
            return false;
          }
        },
        acknowledge: () async =>
            await _regionChannel.invokeMethod<bool>(
              'acknowledgePendingSOS',
              {'id': eventId},
            ) ==
            true,
      );
      if (delivered || !workerManaged) {
        await retryPendingEvents();
      }
      return;
    }
    final detectedAt = DateTime.fromMillisecondsSinceEpoch(timestamp);
    final saved = await _onEmergencyAdvertisement(uuid, detectedAt);
    if (saved && Platform.isIOS) {
      await _regionChannel.invokeMethod<void>('acknowledgePendingSOS');
    }
  }

  Future<void> _replayNativeSosEvents() async {
    try {
      final events = await _regionChannel.invokeListMethod<Object?>(
        'peekPendingSOS',
      );
      for (final event in events ?? const <Object?>[]) {
        if (event is Map) {
          final nativeEvent = Map<Object?, Object?>.from(event);
          await _emergencySerial.run(
            () => _handleNativeSOS(nativeEvent),
          );
        }
      }
    } on PlatformException catch (error) {
      debugPrint(
        '[$timestamp] [BEACON_REGION] Pending Android SOS replay failed: $error',
      );
    }
  }

  @override
  Future<void> startRegistrationScan({bool reset = true}) async {
    _logBleDebug(
      'startRegistrationScan entered; reset=$reset; '
      'registrationMode=$_registrationMode; scanning=${_scanSubscription != null}',
    );
    _registrationMode = true;
    _monitorDesired = false;
    if (reset) {
      _registrationTimer?.cancel();
      _registrationTimer = null;
      _handshake.cancel();
      _discovery.clear();
      discoveryDevices.value = [];
      registrationPrompt.value = null;
      registrationError.value = null;
    }
    await _stopScan();

    if (!await _ensurePermissions(request: true, forRegion: false)) {
      _logBleDebug('registration scan not started; permissions unavailable');
      return;
    }
    if (_ble.status == BleStatus.poweredOff) {
      _logBleDebug('registration scan not started; Bluetooth powered off');
      status.value = 'Bluetooth is turned off. Turn it on and try again.';
      return;
    }
    if (_ble.status == BleStatus.locationServicesDisabled) {
      _logBleDebug('registration scan not started; location services disabled');
      status.value = 'Turn on Location Services to scan for nearby beacons.';
      return;
    }

    status.value = 'Scanning nearby Bluetooth devices.';
    _startBleScan();
    _logBleDebug(
      'registration scan start completed; scanning=${_scanSubscription != null}',
    );
  }

  @override
  Future<void> stopRegistrationScan() async {
    _registrationMode = false;
    _registrationTimer?.cancel();
    _registrationTimer = null;
    _handshake.cancel();
    registrationPrompt.value = null;
    registrationError.value = null;
    await _stopScan();
    if (_selectedUuid != null) {
      await startMonitoring(requestPermissions: false);
    } else {
      status.value = 'Beacon registration scan stopped.';
    }
  }

  @override
  Future<void> beginBeaconRegistration(String value) async {
    _logBleDebug(
      'beginBeaconRegistration entered; registrationMode=$_registrationMode; '
      'scanning=${_scanSubscription != null}; hasMacInput=${value.trim().isNotEmpty}',
    );
    try {
      final normalized = IBeaconFrame.normalizeMac(value);
      if (normalized == null) {
        _logBleDebug('registration rejected; MAC validation failed');
        throw const FormatException(
          'Enter a valid 12-digit hexadecimal MAC address.',
        );
      }
      _logBleDebug('registration MAC validation succeeded');

      if (!_registrationMode) {
        _logBleDebug('confirmation scan requested');
        await startRegistrationScan();
        _logBleDebug(
          'confirmation scan request returned; registrationMode=$_registrationMode; '
          'scanning=${_scanSubscription != null}',
        );
      } else {
        _logBleDebug(
          'confirmation scan already in registration mode; '
          'scanning=${_scanSubscription != null}',
        );
      }
      if (_scanSubscription == null) {
        _logBleDebug('registration rejected; BLE scan is unavailable');
        throw StateError(
          status.value.isEmpty
              ? 'Bluetooth scanning is unavailable.'
              : status.value,
        );
      }

      final verifiedPeripheralIds = _discovery.peripheralIdsForMac(
        normalized,
        now: DateTime.now(),
      );
      _logBleDebug(
        'selected MAC resolution; resolved=${verifiedPeripheralIds.isNotEmpty}; '
        'verifiedPeripheralCount=${verifiedPeripheralIds.length}',
      );
      _handshake.begin(
        normalized,
        verifiedPeripheralIds: verifiedPeripheralIds,
      );
      registrationError.value = null;
      registrationPrompt.value =
          _handshake.hasVerifiedDevice
              ? 'Press the emergency button on your beacon to complete registration.'
              : 'Searching for a nearby beacon advertising MAC $normalized.';
      status.value = registrationPrompt.value!;
      _logBleDebug(
        'registration state changed; pairing=${_handshake.hasVerifiedDevice}; '
        'promptVisible=${registrationPrompt.value != null}; scanning=true',
      );
      _registrationTimer?.cancel();
      _registrationTimer = Timer(_registrationTimeout, () {
        if (_handshake.mac == null || _savingRegistration) return;
        _logBleDebug(
          'registration confirmation timed out; registrationSaved=false',
        );
        registrationError.value =
            'Could not verify an SOS UUID from the selected MAC. '
            'Ensure the beacon is nearby, then press its emergency button. '
            'Nothing was saved.';
        registrationPrompt.value = null;
        _handshake.cancel();
        status.value = registrationError.value!;
      });
    } catch (error) {
      _logBleDebug(
        'beginBeaconRegistration threw; errorType=${error.runtimeType}',
      );
      rethrow;
    }
  }

  @override
  void cancelBeaconRegistration() {
    _registrationTimer?.cancel();
    _registrationTimer = null;
    _handshake.cancel();
    registrationPrompt.value = null;
    registrationError.value = null;
  }

  @override
  Future<void> removeBeacon() async {
    _registrationMode = false;
    if (Platform.isIOS) {
      final pendingEvent = await _regionChannel
          .invokeMapMethod<Object?, Object?>('peekPendingSOS');
      if (pendingEvent != null) {
        await _handleNativeSOS(pendingEvent);
      }
      await _regionChannel.invokeMethod<void>('stopMonitoring');
    }
    await _stopScan();
    _monitorDesired = false;
    _selectedUuid = null;
    selectedBeacon.value = null;
    _mac = null;
    beaconStatus.value = null;
    _registrationRecord = null;
    _registrationTimer?.cancel();
    _registrationTimer = null;
    _handshake.cancel();
    registrationPrompt.value = null;
    registrationError.value = null;
    _eventGate.suppressedUntil = null;
    await Preferences.instance.remove(Preferences.beaconUuid);
    await Preferences.instance.remove(Preferences.beaconMac);
    await Preferences.instance.remove(Preferences.beaconRegistration);
    await Preferences.instance.remove(Preferences.beaconSuppressedUntil);
    
    // Notify Android to clear native registration when Dart removes beacon
    if (Platform.isAndroid) {
      try {
        await _regionChannel.invokeMethod<void>('clearRegistration');
      } on PlatformException catch (error) {
        debugPrint('[$timestamp] [BEACON_REGION] Native clearRegistration failed: $error');
      }
    }
    
    status.value = 'No emergency beacon is registered.';
  }

  Future<void> startMonitoring({required bool requestPermissions}) async {
    if (_selectedUuid == null) {
      status.value = 'Add an emergency beacon in Settings to begin.';
      return;
    }
    _monitorDesired = true;
    if (Platform.isIOS) {
      if (!await _ensurePermissions(
        request: requestPermissions,
        forRegion: true,
      )) {
        if (await Permission.bluetooth.status.isGranted) {
          status.value =
              'Location permission is needed for iOS region monitoring; foreground BLE scanning is active.';
          _startBleScan();
        }
        return;
      }
      try {
        final alwaysAuthorized = await _regionChannel.invokeMethod<bool>(
          'startMonitoring',
          {'uuid': _selectedUuid},
        );
        status.value =
            alwaysAuthorized == true
                ? 'iBeacon region monitoring is enabled. iOS background delivery is best-effort.'
                : 'iBeacon region monitoring is enabled for foreground use. Allow Always Location to improve background delivery.';
        _startBleScan();
      } on PlatformException catch (error) {
        status.value = 'Unable to enable iBeacon monitoring: ${error.message}';
      }
      return;
    }

    if (!await _ensurePermissions(
      request: requestPermissions,
      forRegion: false,
    )) {
      return;
    }
    if (Platform.isAndroid) {
      try {
        _nativeSosScanReady =
            await _regionChannel.invokeMethod<bool>('restoreScan') ?? false;
      } on PlatformException catch (error) {
        _nativeSosScanReady = false;
        _logBleDebug('native background scanner could not be restored: $error');
      }
    }
    if (_ble.status == BleStatus.poweredOff) {
      status.value =
          'Bluetooth is turned off. Turn it on to monitor the beacon.';
      return;
    }
    if (_ble.status == BleStatus.locationServicesDisabled) {
      status.value = 'Turn on Location Services to monitor the beacon.';
      return;
    }
    status.value =
        'Monitoring while the app is open. Android may pause BLE scanning in the background.';
    _startBleScan();
    final sdkInt = await _androidSdkInt();
    if (sdkInt >= 29 &&
        !(await Permission.locationAlways.status).isGranted) {
      status.value =
          'Foreground monitoring is active. Allow Location all the time for background SOS detection and Traccar delivery.';
    }
  }

  Future<bool> _ensurePermissions({
    required bool request,
    required bool forRegion,
  }) async {
    if (Platform.isAndroid) {
      final sdkInt = await _androidSdkInt();
      if (request) {
        await [
          if (sdkInt >= 31) Permission.bluetoothScan,
          Permission.locationWhenInUse,
        ].request();
      }
      final location = await Permission.locationWhenInUse.status;
      final scan =
          sdkInt < 31 || (await Permission.bluetoothScan.status).isGranted;
      if (!location.isGranted || !scan) {
        status.value =
            'Allow Nearby Devices and Location access to scan for your B10 beacon. Check app permissions in Settings if denied.';
        return false;
      }
      if (sdkInt >= 29 && request) {
        final backgroundLocation = await Permission.locationAlways.status;
        if (!backgroundLocation.isGranted) {
          await Permission.locationAlways.request();
        }
      }
      return true;
    }

    final bluetooth =
        request
            ? await Permission.bluetooth.request()
            : await Permission.bluetooth.status;
    if (!bluetooth.isGranted) {
      status.value =
          'Allow Bluetooth access to discover and monitor the B10 beacon.';
      return false;
    }
    if (forRegion) {
      var location = await Permission.locationWhenInUse.status;
      if (request && !location.isGranted) {
        location = await Permission.locationWhenInUse.request();
      }
      if (location.isGranted) {
        var always = await Permission.locationAlways.status;
        if (request && !always.isGranted) {
          always = await Permission.locationAlways.request();
        }
        if (!always.isGranted) {
          status.value =
              'Beacon registered. Allow Always Location to improve iOS background region monitoring; foreground detection remains best-effort.';
        }
      } else {
        status.value =
            'Beacon registered, but Location access is needed for iOS region monitoring.';
        return false;
      }
    }
    return true;
  }

  void _startBleScan() {
    if (_scanSubscription != null) return;
    if (kDebugMode) {
      _diagnosticPseudonyms.reset();
      _logBleDebug('diagnostic capture started; peripheral aliases reset');
    }
    _scanSubscription = _ble
        .scanForDevices(withServices: const [], scanMode: ScanMode.lowLatency)
        .listen(
          _receive,
          onError: (Object error) {
            _logBleDebug(
              'BLE scan stream error; errorType=${error.runtimeType}',
            );
            _scanSubscription = null;
            _pruneTimer?.cancel();
            _pruneTimer = null;
            status.value =
                'Bluetooth scan failed: $error. Check Bluetooth and app permissions.';
            if (_handshake.mac != null) {
              registrationError.value =
                  'Bluetooth scanning stopped before the beacon could be verified: $error';
            }
          },
        );
    _pruneTimer ??= Timer.periodic(const Duration(seconds: 5), (_) => _prune());
  }

  void _receive(DiscoveredDevice device) {
    final now = DateTime.now();
    final advertisement = BleAdvertisement(
      peripheralId: device.id,
      name: device.name,
      rssi: device.rssi,
      manufacturerData: device.manufacturerData,
      serviceData: {
        for (final entry in device.serviceData.entries)
          entry.key.toString(): entry.value,
      },
    );
    final sosPayloadLengths =
        kDebugMode
            ? B10Frames.sosPayloadLengths(advertisement.serviceData)
            : const <int>[];
    final frames = _discovery.observe(advertisement, now: now);
    final minewFrame = B10Frames.parseMinew(advertisement.serviceData);
    if (minewFrame != null && minewFrame.mac == _mac) {
      beaconStatus.value = B10BeaconStatus.fromMinewFrame(
        frame: minewFrame,
        receivedAt: now,
        previous: beaconStatus.value,
      );
    }
    final pairing = _handshake.mac;
    if (kDebugMode) {
      final pseudonym = _diagnosticPseudonyms.aliasFor(device.id);
      final manufacturerData = advertisement.manufacturerData;
      final companyId =
          manufacturerData.length < 2
              ? 'none'
              : '0x${((manufacturerData[1] << 8) | manufacturerData[0]).toRadixString(16).padLeft(4, '0').toUpperCase()}';
      final iBeaconSignatureOffsets = <int>[];
      for (var offset = 0; offset <= manufacturerData.length - 4; offset++) {
        if (manufacturerData[offset] == 0x4c &&
            manufacturerData[offset + 1] == 0x00 &&
            manufacturerData[offset + 2] == 0x02 &&
            manufacturerData[offset + 3] == 0x15) {
          iBeaconSignatureOffsets.add(offset);
        }
      }
      final b10SosFrames = frames
          .where((frame) => frame.manufacturer == 'Minew')
          .where((frame) => frame.uuid != null)
          .toList(growable: false);
      final manufacturerIBeaconFrames = frames
          .where((frame) => frame.manufacturer == 'iBeacon format')
          .where((frame) => frame.uuid != null)
          .toList(growable: false);
      final serviceDataKeysAndLengths =
          advertisement.serviceData.entries.isEmpty
              ? 'none'
              : advertisement.serviceData.entries
                  .map((entry) => '${entry.key}:${entry.value.length}')
                  .join(',');

      _logBleDebug(
        '${pairing == null ? 'discovery' : 'pairing'} advertisement received; '
        'timestamp=${now.toUtc().toIso8601String()}; '
        'peripheral=$pseudonym; rssi=${advertisement.rssi}; '
        'manufacturerCompanyId=$companyId; '
        'manufacturerDataLength=${manufacturerData.length}; '
        'iBeaconSignatureAtOffsetZero=${iBeaconSignatureOffsets.contains(0)}; '
        'iBeaconSignatureOffsets=${iBeaconSignatureOffsets.isEmpty ? 'none' : iBeaconSignatureOffsets.join(',')}; '
        'serviceDataKeysAndLengths=$serviceDataKeysAndLengths',
      );
      _logBleDebug(
        'B10 a5fd service-data decode; peripheral=$pseudonym; '
        'serviceDataPresent=${sosPayloadLengths.isNotEmpty}; '
        'payloadLengths=${sosPayloadLengths.isEmpty ? 'none' : sosPayloadLengths.join(',')}; '
        'decoderSucceeded=${b10SosFrames.isNotEmpty}; '
        'validUuidExtracted=${b10SosFrames.any((frame) => IBeaconFrame.normalizeUuid(frame.uuid!) != null)}',
      );
      _logBleDebug(
        'standard manufacturer-data iBeacon decode; peripheral=$pseudonym; '
        'decoderSucceeded=${manufacturerIBeaconFrames.isNotEmpty}; '
        'validUuidExtracted=${manufacturerIBeaconFrames.any((frame) => IBeaconFrame.normalizeUuid(frame.uuid!) != null)}',
      );
    }
    if (pairing != null) {
      final wasVerified = _handshake.hasVerifiedDevice;
      for (final frame in frames) {
        if (frame.mac != null) {
          _handshake.observeIdentity(device.id, frame.mac);
        }
      }
      if (!wasVerified && _handshake.hasVerifiedDevice) {
        _logBleDebug(
          'selected MAC resolved to a verified peripheral; confirmation prompt eligible',
        );
        registrationError.value = null;
        registrationPrompt.value =
            'Press the emergency button on your beacon to complete registration.';
        status.value = registrationPrompt.value!;
      }

      for (final frame in frames) {
        final uuid = frame.uuid;
        if (uuid == null) continue;
        final record = _handshake.captureSOS(
          peripheralId: device.id,
          uuid: uuid,
          major: frame.major,
          minor: frame.minor,
        );
        if (kDebugMode) {
          final source =
              frame.manufacturer == 'iBeacon format'
                  ? 'standard_manufacturer_data_ibeacon'
                  : frame.manufacturer == 'Minew'
                  ? 'b10_a5fd_service_data'
                  : 'other';
          final peripheralMatchesVerifiedDevice = _handshake
              .isVerifiedPeripheral(device.id);
          final uuidValid = IBeaconFrame.normalizeUuid(uuid) != null;
          _logBleDebug(
            'registration decision; '
            'peripheral=${_diagnosticPseudonyms.aliasFor(device.id)}; '
            'source=$source; '
            'accepted=${record != null}; uuidExtracted=true; uuidValid=$uuidValid; '
            'sosPeripheralMatchesVerifiedDevice=$peripheralMatchesVerifiedDevice',
          );
        }
        if (record != null) {
          _logBleDebug(
            'SOS advertisement matched verified peripheral; '
            'peripheral=${_diagnosticPseudonyms.aliasFor(device.id)}; '
            'persistence starting',
          );
          unawaited(_completeRegistration(record));
          break;
        }
        if (frame.isEmergencyBeacon) {
          _logBleDebug(
            'registration rejected; '
            'peripheral=${_diagnosticPseudonyms.aliasFor(device.id)}; '
            'SOS peripheral did not match selected MAC',
          );
          registrationError.value =
              'An SOS advertisement was detected, but its peripheral did not '
              'advertise the selected MAC. Nothing was saved.';
          status.value = registrationError.value!;
        }
      }
    }

    if (kDebugMode) {
      final infoAccFrames = frames
          .where((frame) => frame.manufacturer == 'Minew')
          .where((frame) => frame.mac != null)
          .toList(growable: false);
      final infoAccTypes =
          infoAccFrames
              .map(
                (frame) => frame.deviceType.endsWith('(ACC)') ? 'ACC' : 'INFO',
              )
              .toSet();
      final matchStatus =
          pairing == null
              ? 'not-selected'
              : _handshake.isVerifiedPeripheral(device.id).toString();
      _logBleDebug(
        'pairing advertiser status; '
        'peripheral=${_diagnosticPseudonyms.aliasFor(device.id)}; '
        'matchesSelectedB10VerifiedPeripheral=$matchStatus; '
        'infoAccFrames=${infoAccTypes.isEmpty ? 'none' : infoAccTypes.join(',')}',
      );
    }

    if (!_registrationMode) {
      for (final frame in frames) {
        if (frame.uuid == _selectedUuid &&
            (!Platform.isAndroid || !_nativeSosScanReady)) {
          unawaited(_onEmergencyAdvertisement(frame.uuid!));
        }
      }
    }
    _publishDiscoveredDevices();
  }

  void _onBleStatus(BleStatus value) {
    switch (value) {
      case BleStatus.poweredOff:
        status.value = 'Bluetooth is turned off.';
      case BleStatus.locationServicesDisabled:
        status.value = 'Turn on Location Services to use BLE scanning.';
      case BleStatus.unauthorized:
        status.value =
            'Bluetooth permission is required to monitor the beacon.';
      case BleStatus.unsupported:
        status.value = 'This device does not support Bluetooth Low Energy.';
      case BleStatus.ready:
        if (_registrationMode) {
          status.value = 'Scanning nearby Bluetooth devices.';
          return;
        }
        if (!_monitorDesired) return;
        if (_scanSubscription == null) {
          _startBleScan();
        }
        status.value =
            Platform.isIOS
                ? 'iBeacon monitoring is active; iOS background delivery is best-effort.'
                : 'Monitoring while the app is open. Android may pause BLE scanning in the background.';
      case BleStatus.unknown:
        status.value = 'Checking Bluetooth availability…';
    }
  }

  Future<void> _stopScan() async {
    _pruneTimer?.cancel();
    _pruneTimer = null;
    await _scanSubscription?.cancel();
    _scanSubscription = null;
  }

  void _prune() {
    final now = DateTime.now();
    _discovery.prune(now, retainedMac: _handshake.mac);
    _publishDiscoveredDevices();
  }

  void _publishDiscoveredDevices() {
    discoveryDevices.value = _discovery.devices(registeredMac: _mac);
  }

  Future<void> _completeRegistration(BeaconRegistrationRecord record) async {
    if (_savingRegistration || !_registrationMode) {
      _logBleDebug(
        'registration persistence rejected; saving=$_savingRegistration; '
        'registrationMode=$_registrationMode',
      );
      return;
    }
    _logBleDebug('verified registration persistence started');
    _savingRegistration = true;
    final preferences = Preferences.instance;
    try {
      await preferences.setString(
        Preferences.beaconRegistration,
        jsonEncode(record.toJson()),
      );
    } on Exception catch (error) {
      _logBleDebug(
        'verified registration persistence failed; errorType=${error.runtimeType}',
      );
      registrationError.value =
          'Beacon identity was verified, but registration could not be saved: $error';
      status.value = registrationError.value!;
      _savingRegistration = false;
      return;
    }

    if (_mac != record.mac) beaconStatus.value = null;
    _selectedUuid = record.uuid;
    _registrationRecord = record;
    selectedBeacon.value = record.uuid;
    _mac = record.mac;
    _registrationMode = false;
    _monitorDesired = true;
    _eventGate.suppressedUntil = DateTime.now().add(registrationSuppression);
    _registrationTimer?.cancel();
    _registrationTimer = null;
    _handshake.cancel();
    registrationError.value = null;
    registrationPrompt.value = 'Beacon registered successfully.';
    _logBleDebug(
      'registration saved successfully; verified identity persisted',
    );
    String? persistenceWarning;
    try {
      await preferences.setString(Preferences.beaconUuid, record.uuid);
      await preferences.setString(Preferences.beaconMac, record.mac);
      await preferences.setInt(
        Preferences.beaconSuppressedUntil,
        _eventGate.suppressedUntil!.millisecondsSinceEpoch,
      );
    } on Exception catch (error) {
      persistenceWarning =
          'The verified registration was saved, but a compatibility preference '
          'could not be updated: $error';
    } finally {
      _savingRegistration = false;
    }

    // Notify Android to write registration after successful persistence
    if (Platform.isAndroid) {
      try {
        await _regionChannel.invokeMethod(
          'write',
          {'uuid': record.uuid, 'mac': record.mac},
        );
        debugPrint(
          '[$timestamp] [BEACON_REGION] Beacon registration synced to native after save',
        );
      } on PlatformException catch (e) {
        debugPrint('[$timestamp] [BEACON_REGION] Sync write failed: $e');
      }
    }
    await startMonitoring(requestPermissions: true);
    if (persistenceWarning != null) status.value = persistenceWarning;
  }

  Future<bool> _onEmergencyAdvertisement(
    String uuid, [
    DateTime? detectedAt,
  ]) {
    return _emergencySerial.run(
      () => _processEmergencyAdvertisement(uuid, detectedAt),
    );
  }

  Future<bool> _processEmergencyAdvertisement(
    String uuid,
    DateTime? detectedAt,
  ) async {
    final now = detectedAt ?? DateTime.now();
    final previousEvent = _eventGate.lastAcceptedAt;
    if (!_eventGate.shouldAccept(
      uuid: uuid,
      selectedUuid: _selectedUuid,
      registrationMode: _registrationMode,
      now: now,
    )) {
      return _outbox.containsEquivalent(
        uuid,
        now,
        within: _eventGate.duplicateWindow,
      );
    }
    final saved = await _recordEmergency(uuid, now);
    if (!saved) _eventGate.lastAcceptedAt = previousEvent;
    return saved;
  }

  Future<bool> _recordEmergency(String uuid, DateTime timestamp) async {
    if (_outboxLoadFailed) {
      deliveryStatus.value =
          'SOS detected, but the saved delivery queue could not be read; it was not overwritten.';
      status.value = 'Emergency delivery needs attention.';
      return false;
    }
    while (_retryCompletion != null) {
      await _retryCompletion!.future;
    }
    final millis = timestamp.millisecondsSinceEpoch;
    final eventId = '$millis-$uuid';
    final alreadyQueued = _outbox.events.any((event) => event.id == eventId);
    _savingEmergency = true;
    try {
      _outbox.add(uuid, timestamp);
      await _saveOutbox();
    } on Exception catch (error) {
      if (!alreadyQueued) {
        _outbox.events.removeWhere((event) => event.id == eventId);
      }
      deliveryStatus.value = 'SOS detected but could not be saved: $error';
      status.value = 'Emergency delivery needs attention.';
      return false;
    } finally {
      _savingEmergency = false;
    }
    String? persistenceWarning;
    try {
      await Preferences.instance.setInt(Preferences.lastSosEventAt, millis);
    } on Exception catch (error) {
      persistenceWarning =
          'Duplicate-suppression timestamp could not be saved: $error';
    }
    deliveryStatus.value =
        'Last SOS at ${_formatTime(millis)} is pending delivery.';
    status.value =
        persistenceWarning == null
            ? 'Emergency beacon activated.'
            : 'Emergency saved to the delivery queue. $persistenceWarning';
    await retryPendingEvents();
    return true;
  }

  Future<void> _loadOutbox() async {
    final raw = Preferences.instance.getString(Preferences.sosOutbox);
    if (raw == null || raw.isEmpty) {
      debugPrint('[$timestamp] [BEACON_OUTBOX] Outbox is empty');
      return;
    }
    try {
      _outbox.loadJson(raw);
      
      // Log the loaded events for debugging
      final totalLoaded = _outbox.events.length;
      final pendingCount = _outbox.pending.length;
      final deliveredCount = totalLoaded - pendingCount;
      
      debugPrint(
        '[$timestamp] [BEACON_OUTBOX] Loaded $totalLoaded events from SharedPreferences, $pendingCount pending (await delivery), $deliveredCount already delivered',
      );
      
      if (deliveredCount > 0) {
        debugPrint(
          '[$timestamp] [BEACON_OUTBOX] Warning: $deliveredCount events marked as already delivered in queue. These should be cleaned up.',
        );
      }
      
      _updateDeliveryStatus();
    } on FormatException catch (error) {
      _outboxLoadFailed = true;
      deliveryStatus.value = 'Saved SOS queue could not be read: $error';
      status.value = 'SOS delivery queue needs attention.';
    } on TypeError catch (error) {
      _outboxLoadFailed = true;
      deliveryStatus.value = 'Saved SOS queue has invalid data: $error';
      status.value = 'SOS delivery queue needs attention.';
    }
  }

  Future<void> _saveOutbox() =>
      Preferences.instance.setString(Preferences.sosOutbox, _outbox.toJson());

  Future<void> retryPendingEvents() async {
    if (_retryInProgress || !_initialized || _outboxLoadFailed || _savingEmergency) {
      return;
    }
    _retryInProgress = true;
    final completion = Completer<void>();
    _retryCompletion = completion;
    String? failureStatus;
    try {
      while (_outbox.deliveryPending.isNotEmpty) {
        try {
          final delivered = await _outbox.deliverNext(
            send:
                (_) => GeolocationService.tracker.requestPosition(alarm: 'sos'),
            persist: _saveOutbox,
          );
          if (delivered != true) {
            failureStatus =
                'Last SOS at ${_lastEmergencyTime()} is waiting for a location fix or server connection.';
            break;
          }
        } on PlatformException catch (error) {
          failureStatus =
              'SOS at ${_lastEmergencyTime()} is pending. Location permission or service error: ${error.message}';
          break;
        } on Exception catch (error) {
          failureStatus =
              'SOS at ${_lastEmergencyTime()} is pending. Upload failed: $error';
          break;
        }
      }
      if (failureStatus != null) {
        deliveryStatus.value = failureStatus;
      } else {
        _updateDeliveryStatus();
      }
    } finally {
      _retryInProgress = false;
      _retryCompletion = null;
      completion.complete();
    }
  }

  void _updateDeliveryStatus() {
    if (_outbox.events.isEmpty) {
      deliveryStatus.value = 'No emergency recorded.';
      return;
    }
    final pending = _outbox.pending.length;
    if (pending > 0) {
      deliveryStatus.value =
          'Last SOS at ${_lastEmergencyTime()} is pending delivery ($pending event${pending == 1 ? '' : 's'}).';
      return;
    }
    final last = _outbox.events.last;
    final deliveredAt = last.deliveredAt;
    deliveryStatus.value =
        deliveredAt == null
            ? 'SOS delivery status unavailable.'
            : 'Last SOS at ${_formatTime(last.timestamp)} delivered at ${_formatTime(deliveredAt)}.';
  }

  String _lastEmergencyTime() =>
      _outbox.events.isEmpty
          ? 'unknown time'
          : _formatTime(_outbox.events.last.timestamp);

  String _formatTime(int epochMillis) =>
      DateTime.fromMillisecondsSinceEpoch(epochMillis).toLocal().toString();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (Platform.isAndroid) unawaited(_replayNativeSosEvents());
      unawaited(retryPendingEvents());
      if (_registrationMode) {
        unawaited(startRegistrationScan(reset: false));
      } else if (_selectedUuid != null) {
        unawaited(startMonitoring(requestPermissions: false));
      }
    } else if (state == AppLifecycleState.paused && !Platform.isIOS) {
      unawaited(_stopScan());
      if (_monitorDesired) {
        status.value =
            'Foreground BLE scanning is paused; Android’s registered background scan remains enabled when permissions allow.';
      }
    }
  }

  Future<int> _androidSdkInt() async {
    if (!Platform.isAndroid) return 0;
    try {
      final value = await _regionChannel.invokeMethod<int>('androidSdkInt');
      return value ?? 0;
    } on PlatformException {
      return 0;
    }
  }
}
