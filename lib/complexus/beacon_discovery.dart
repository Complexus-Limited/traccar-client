import 'ibeacon.dart';

class BleAdvertisement {
  const BleAdvertisement({
    required this.peripheralId,
    required this.name,
    required this.rssi,
    required this.manufacturerData,
    required this.serviceData,
  });

  final String peripheralId;
  final String name;
  final int rssi;
  final List<int> manufacturerData;
  final Map<String, List<int>> serviceData;
}

class DecodedBeaconFrame {
  const DecodedBeaconFrame({
    required this.manufacturer,
    required this.deviceType,
    this.mac,
    this.uuid,
    this.major,
    this.minor,
    this.isEmergencyBeacon = false,
  });

  final String manufacturer;
  final String deviceType;
  final String? mac;
  final String? uuid;
  final int? major;
  final int? minor;
  final bool isEmergencyBeacon;
}

abstract interface class BeaconFrameDecoder {
  List<DecodedBeaconFrame> decode(BleAdvertisement advertisement);
}

class B10FrameDecoder implements BeaconFrameDecoder {
  const B10FrameDecoder();

  @override
  List<DecodedBeaconFrame> decode(BleAdvertisement advertisement) {
    final frames = <DecodedBeaconFrame>[];
    final info = B10Frames.parseMinew(advertisement.serviceData);
    if (info != null) {
      frames.add(
        DecodedBeaconFrame(
          manufacturer: 'Minew',
          deviceType:
              info.isAccelerometer
                  ? 'B10 emergency beacon (ACC)'
                  : 'B10 emergency beacon',
          mac: info.mac,
          isEmergencyBeacon: true,
        ),
      );
    }

    final sos = B10Frames.parseBeacon(advertisement.serviceData);
    if (sos != null) {
      frames.add(
        DecodedBeaconFrame(
          manufacturer: 'Minew',
          deviceType: 'B10 emergency beacon',
          uuid: sos.uuid,
          major: sos.major,
          minor: sos.minor,
          isEmergencyBeacon: true,
        ),
      );
    }
    return frames;
  }
}

class AppleIBeaconFrameDecoder implements BeaconFrameDecoder {
  const AppleIBeaconFrameDecoder();

  @override
  List<DecodedBeaconFrame> decode(BleAdvertisement advertisement) {
    final frame = IBeaconFrame.fromManufacturerData(
      advertisement.manufacturerData,
    );
    if (frame == null) return const [];
    return [
      DecodedBeaconFrame(
        manufacturer: 'iBeacon format',
        deviceType: 'iBeacon',
        uuid: frame.uuid,
        major: frame.major,
        minor: frame.minor,
      ),
    ];
  }
}

class BeaconDecoderRegistry {
  const BeaconDecoderRegistry(this.decoders);

  static const standard = BeaconDecoderRegistry([
    B10FrameDecoder(),
    AppleIBeaconFrameDecoder(),
  ]);

  final List<BeaconFrameDecoder> decoders;

  List<DecodedBeaconFrame> decode(BleAdvertisement advertisement) =>
      decoders.expand((decoder) => decoder.decode(advertisement)).toList();
}

enum BeaconDiscoveryCategory { emergency, recognized, unknown }

class BeaconDiscoveryDevice {
  const BeaconDiscoveryDevice({
    required this.key,
    required this.peripheralIds,
    required this.name,
    required this.rssi,
    required this.sortRssi,
    required this.lastSeen,
    required this.firstSeen,
    required this.category,
    required this.registered,
    this.manufacturer,
    this.deviceType,
    this.mac,
    this.uuid,
    this.major,
    this.minor,
    this.advertisementTypes = const [],
    this.serviceDataKeys = const [],
    this.manufacturerDataLength,
    this.manufacturerCompanyId,
  });

  final String key;
  final Set<String> peripheralIds;
  final String name;
  final int rssi;
  final int sortRssi;
  final DateTime firstSeen;
  final DateTime lastSeen;
  final BeaconDiscoveryCategory category;
  final bool registered;
  final String? manufacturer;
  final String? deviceType;
  final String? mac;
  final String? uuid;
  final int? major;
  final int? minor;
  final List<String> advertisementTypes;
  final List<String> serviceDataKeys;
  final int? manufacturerDataLength;
  final String? manufacturerCompanyId;

  bool get canRegister =>
      category == BeaconDiscoveryCategory.emergency && mac != null;
}

class BeaconDiscoveryIndex {
  BeaconDiscoveryIndex({
    this.expiry = const Duration(seconds: 20),
    this.reorderThresholdDb = 4,
  });

  final Duration expiry;
  final int reorderThresholdDb;
  final Map<String, _BeaconEntry> _entries = {};
  final Map<String, String> _keyByPeripheral = {};

  List<DecodedBeaconFrame> observe(
    BleAdvertisement advertisement, {
    required DateTime now,
    BeaconDecoderRegistry decoder = BeaconDecoderRegistry.standard,
  }) {
    final frames = decoder.decode(advertisement);
    String? mac;
    for (final frame in frames) {
      if (frame.mac != null) {
        mac = frame.mac;
        break;
      }
    }
    final priorKey = _keyByPeripheral[advertisement.peripheralId];
    final key =
        mac == null
            ? priorKey ?? 'peripheral:${advertisement.peripheralId}'
            : 'mac:$mac';

    if (priorKey != null && priorKey != key) {
      final prior = _entries.remove(priorKey);
      if (prior != null) {
        final destination = _entries[key];
        if (destination == null) {
          _entries[key] = prior;
        } else {
          destination.merge(prior);
        }
        _keyByPeripheral.updateAll(
          (_, value) => value == priorKey ? key : value,
        );
      }
    }

    final entry = _entries.putIfAbsent(
      key,
      () =>
          _BeaconEntry(name: advertisement.name, firstSeen: now, lastSeen: now),
    );
    entry.update(advertisement, frames, now, reorderThresholdDb);
    _keyByPeripheral[advertisement.peripheralId] = key;
    return frames;
  }

  List<BeaconDiscoveryDevice> devices({String? registeredMac}) {
    final result =
        _entries.entries
            .map(
              (entry) => entry.value.snapshot(
                key: entry.key,
                registeredMac: registeredMac,
              ),
            )
            .toList();
    result.sort((a, b) {
      final category = a.category.index.compareTo(b.category.index);
      if (category != 0) return category;
      final signal = b.sortRssi.compareTo(a.sortRssi);
      if (signal != 0) return signal;
      final discoveryOrder = a.firstSeen.compareTo(b.firstSeen);
      return discoveryOrder != 0 ? discoveryOrder : a.key.compareTo(b.key);
    });
    return result;
  }

  Set<String> peripheralIdsForMac(String mac, {required DateTime now}) {
    final entry = _entries['mac:$mac'];
    if (entry == null || now.difference(entry.lastSeen) > expiry) {
      return const {};
    }
    return Set.unmodifiable(entry.peripheralIds);
  }

  void prune(DateTime now, {String? retainedMac}) {
    final expiredKeys =
        _entries.entries
            .where(
              (entry) =>
                  entry.key != 'mac:$retainedMac' &&
                  now.difference(entry.value.lastSeen) > expiry,
            )
            .map((entry) => entry.key)
            .toSet();
    _entries.removeWhere((key, _) => expiredKeys.contains(key));
    _keyByPeripheral.removeWhere((_, key) => expiredKeys.contains(key));
  }

  void clear() {
    _entries.clear();
    _keyByPeripheral.clear();
  }
}

class BeaconRegistrationHandshake {
  String? _mac;
  final Set<String> _verifiedPeripheralIds = {};

  String? get mac => _mac;
  bool get hasVerifiedDevice => _verifiedPeripheralIds.isNotEmpty;

  bool isVerifiedPeripheral(String peripheralId) =>
      _verifiedPeripheralIds.contains(peripheralId);

  void begin(String mac, {Iterable<String> verifiedPeripheralIds = const []}) {
    final normalized = IBeaconFrame.normalizeMac(mac);
    if (normalized == null) {
      throw const FormatException('Enter a valid beacon MAC address.');
    }
    _mac = normalized;
    _verifiedPeripheralIds
      ..clear()
      ..addAll(verifiedPeripheralIds);
  }

  bool observeIdentity(String peripheralId, String? advertisedMac) {
    final normalized = IBeaconFrame.normalizeMac(advertisedMac ?? '');
    if (_mac == null || normalized != _mac) return false;
    _verifiedPeripheralIds.add(peripheralId);
    return true;
  }

  BeaconRegistrationRecord? captureSOS({
    required String peripheralId,
    required String uuid,
    int? major,
    int? minor,
  }) {
    final normalizedUuid = IBeaconFrame.normalizeUuid(uuid);
    final mac = _mac;
    if (mac == null ||
        !_verifiedPeripheralIds.contains(peripheralId) ||
        normalizedUuid == null) {
      return null;
    }
    return BeaconRegistrationRecord(
      uuid: normalizedUuid,
      mac: mac,
      major: major,
      minor: minor,
    );
  }

  void cancel() {
    _mac = null;
    _verifiedPeripheralIds.clear();
  }
}

class _BeaconEntry {
  _BeaconEntry({
    required this.name,
    required this.firstSeen,
    required this.lastSeen,
  });

  String name;
  DateTime firstSeen;
  DateTime lastSeen;
  String? manufacturer;
  String? deviceType;
  String? mac;
  String? uuid;
  int? major;
  int? minor;
  int? manufacturerDataLength;
  String? manufacturerCompanyId;
  bool isEmergencyBeacon = false;
  final Set<String> peripheralIds = {};
  final Set<String> advertisementTypes = {};
  final Set<String> serviceDataKeys = {};
  final List<int> _rssiSamples = [];
  double _rankRssi = 0;

  int get smoothedRssi =>
      (_rssiSamples.reduce((a, b) => a + b) / _rssiSamples.length).round();

  void update(
    BleAdvertisement advertisement,
    List<DecodedBeaconFrame> frames,
    DateTime now,
    int reorderThresholdDb,
  ) {
    peripheralIds.add(advertisement.peripheralId);
    if (name.isEmpty && advertisement.name.isNotEmpty) {
      name = advertisement.name;
    }
    lastSeen = now;
    if (_rssiSamples.isEmpty) _rankRssi = advertisement.rssi.toDouble();
    if (advertisement.manufacturerData.isNotEmpty) {
      manufacturerDataLength = advertisement.manufacturerData.length;
      if (advertisement.manufacturerData.length >= 2) {
        final companyId =
            (advertisement.manufacturerData[1] << 8) |
            advertisement.manufacturerData[0];
        manufacturerCompanyId =
            '0x${companyId.toRadixString(16).padLeft(4, '0').toUpperCase()}';
      }
    }
    serviceDataKeys.addAll(advertisement.serviceData.keys);
    _rssiSamples
      ..add(advertisement.rssi)
      ..removeRange(
        0,
        _rssiSamples.length > rssiWindowLimit
            ? _rssiSamples.length - rssiWindowLimit
            : 0,
      );
    final smoothed = _rssiSamples.reduce((a, b) => a + b) / _rssiSamples.length;
    if ((smoothed - _rankRssi).abs() >= reorderThresholdDb) {
      _rankRssi = smoothed;
    }
    for (final frame in frames) {
      manufacturer ??= frame.manufacturer;
      deviceType ??= frame.deviceType;
      mac ??= frame.mac;
      uuid = frame.uuid ?? uuid;
      major = frame.major ?? major;
      minor = frame.minor ?? minor;
      isEmergencyBeacon |= frame.isEmergencyBeacon;
      if (frame.isEmergencyBeacon) {
        manufacturer = frame.manufacturer;
        deviceType = frame.deviceType;
      }
      if (frame.manufacturer == 'Minew' && frame.uuid != null) {
        advertisementTypes.add('B10 SOS (service data)');
      } else if (frame.manufacturer == 'Minew' && frame.mac != null) {
        advertisementTypes.add(
          frame.deviceType.endsWith('(ACC)')
              ? 'B10 ACC (service data)'
              : 'B10 INFO (service data)',
        );
      } else if (frame.manufacturer == 'iBeacon format') {
        advertisementTypes.add('iBeacon (manufacturer data)');
      }
    }
    if (frames.isEmpty) {
      if (advertisement.manufacturerData.isNotEmpty) {
        advertisementTypes.add('Unrecognized manufacturer data');
      }
      if (advertisement.serviceData.isNotEmpty) {
        advertisementTypes.add('Unrecognized service data');
      }
    }
  }

  static const rssiWindowLimit = 5;

  void merge(_BeaconEntry other) {
    peripheralIds.addAll(other.peripheralIds);
    if (name.isEmpty) name = other.name;
    manufacturer ??= other.manufacturer;
    deviceType ??= other.deviceType;
    mac ??= other.mac;
    major ??= other.major;
    minor ??= other.minor;
    manufacturerDataLength ??= other.manufacturerDataLength;
    manufacturerCompanyId ??= other.manufacturerCompanyId;
    advertisementTypes.addAll(other.advertisementTypes);
    serviceDataKeys.addAll(other.serviceDataKeys);
    if (other.lastSeen.isAfter(lastSeen)) {
      lastSeen = other.lastSeen;
      uuid = other.uuid ?? uuid;
    }
    if (other.firstSeen.isBefore(firstSeen)) firstSeen = other.firstSeen;
    isEmergencyBeacon |= other.isEmergencyBeacon;
    _rssiSamples.addAll(other._rssiSamples);
    if (_rssiSamples.length > rssiWindowLimit) {
      _rssiSamples.removeRange(0, _rssiSamples.length - rssiWindowLimit);
    }
    _rankRssi = (_rankRssi + other._rankRssi) / 2;
  }

  BeaconDiscoveryDevice snapshot({
    required String key,
    required String? registeredMac,
  }) {
    return BeaconDiscoveryDevice(
      key: key,
      peripheralIds: Set.unmodifiable(peripheralIds),
      name: name,
      rssi: smoothedRssi,
      sortRssi: _rankRssi.round(),
      lastSeen: lastSeen,
      firstSeen: firstSeen,
      category:
          isEmergencyBeacon
              ? BeaconDiscoveryCategory.emergency
              : manufacturer != null
              ? BeaconDiscoveryCategory.recognized
              : BeaconDiscoveryCategory.unknown,
      registered: mac != null && mac == registeredMac,
      manufacturer: manufacturer,
      deviceType: deviceType,
      mac: mac,
      uuid: uuid,
      major: major,
      minor: minor,
      advertisementTypes: List.unmodifiable(advertisementTypes),
      serviceDataKeys: List.unmodifiable(serviceDataKeys),
      manufacturerDataLength: manufacturerDataLength,
      manufacturerCompanyId: manufacturerCompanyId,
    );
  }
}
