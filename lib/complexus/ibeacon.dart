// Complexus Limited additions: B10 iBeacon parsing and registration validation.
class IBeaconFrame {
  const IBeaconFrame({
    required this.uuid,
    required this.major,
    required this.minor,
    required this.txPower,
  });

  final String uuid;
  final int major;
  final int minor;
  final int txPower;

  static IBeaconFrame? fromManufacturerData(List<int> data) {
    if (data.length != 25 ||
        data.any((byte) => byte < 0 || byte > 0xff) ||
        data[0] != 0x4c ||
        data[1] != 0x00 ||
        data[2] != 0x02 ||
        data[3] != 0x15) {
      return null;
    }

    final hex =
        data
            .sublist(4, 20)
            .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
            .join()
            .toUpperCase();
    return IBeaconFrame(
      uuid: _formatUuid(hex),
      major: (data[20] << 8) | data[21],
      minor: (data[22] << 8) | data[23],
      txPower: data[24] > 127 ? data[24] - 256 : data[24],
    );
  }

  static String? normalizeUuid(String value) {
    final hex = value.trim().replaceAll('-', '').toUpperCase();
    if (!RegExp(r'^[0-9A-F]{32}$').hasMatch(hex)) return null;
    return _formatUuid(hex);
  }

  static String? normalizeMac(String value) {
    final candidate = value.trim();
    final valid = RegExp(
      r'^(?:[0-9A-Fa-f]{12}|(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2})$',
    );
    if (!valid.hasMatch(candidate)) return null;
    final hex = candidate.replaceAll(RegExp(r'[:-]'), '').toUpperCase();
    return List.generate(
      6,
      (index) => hex.substring(index * 2, index * 2 + 2),
    ).join(':');
  }

  static String _formatUuid(String hex) =>
      '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20, 32)}';
}

class B10Beacon {
  const B10Beacon({
    required this.uuid,
    required this.major,
    required this.minor,
    this.txPower,
  });

  final String uuid;
  final int major;
  final int minor;
  final int? txPower;
}

class B10MinewFrame {
  const B10MinewFrame({
    required this.mac,
    required this.isAccelerometer,
    required this.batteryRaw,
  });

  final String mac;
  final bool isAccelerometer;

  /// Raw payload byte; its battery percentage or voltage meaning is unverified.
  final int batteryRaw;
}

class B10Frames {
  B10Frames._();

  static const _sosServiceUuid = 'a5fd';
  static const _infoServiceUuid = 'ffe1';

  static List<int> sosPayloadLengths(Map<String, List<int>> serviceData) =>
      serviceData.entries
          .where((entry) => _shortKey(entry.key) == _sosServiceUuid)
          .map((entry) => entry.value.length)
          .toList(growable: false);

  static B10Beacon? parseBeacon(Map<String, List<int>> serviceData) {
    for (final entry in serviceData.entries) {
      if (_shortKey(entry.key) != _sosServiceUuid) continue;
      final data = entry.value;
      if ((data.length != 18 && data.length != 19) || !_validBytes(data)) {
        continue;
      }

      final serviceId = int.parse(_sosServiceUuid, radix: 16);
      final uuidBytes = <int>[
        serviceId & 0xff,
        (serviceId >> 8) & 0xff,
        ...data.sublist(0, 14),
      ];
      return B10Beacon(
        uuid: _formatUuid(uuidBytes),
        major: (data[14] << 8) | data[15],
        minor: (data[16] << 8) | data[17],
        txPower: data.length == 19 ? _signedByte(data[18]) : null,
      );
    }
    return null;
  }

  static B10MinewFrame? parseMinew(Map<String, List<int>> serviceData) {
    for (final entry in serviceData.entries) {
      if (_shortKey(entry.key) != _infoServiceUuid) continue;
      final data = entry.value;
      if (!_validBytes(data) || data.length < 3 || data[0] != 0xa1) {
        continue;
      }

      final type = data[1];
      final int macStart;
      final bool isAccelerometer;
      if (type == 0x08 && data.length >= 9) {
        macStart = 3;
        isAccelerometer = false;
      } else if (type == 0x03 && data.length >= 15) {
        macStart = 9;
        isAccelerometer = true;
      } else {
        continue;
      }

      final mac =
          data
              .sublist(macStart, macStart + 6)
              .reversed
              .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
              .join(':')
              .toUpperCase();
      return B10MinewFrame(
        mac: mac,
        isAccelerometer: isAccelerometer,
        batteryRaw: data[2],
      );
    }
    return null;
  }

  static String? _shortKey(String raw) {
    final key = raw
        .toLowerCase()
        .replaceAll('-', '')
        .replaceAll('{', '')
        .replaceAll('}', '');
    if (RegExp(r'^[0-9a-f]{4}$').hasMatch(key)) return key;
    if (key.length == 32 &&
        key.startsWith('0000') &&
        key.endsWith('00001000800000805f9b34fb')) {
      return key.substring(4, 8);
    }
    return null;
  }

  static bool _validBytes(List<int> data) =>
      data.every((byte) => byte >= 0 && byte <= 0xff);

  static int _signedByte(int value) => value > 127 ? value - 256 : value;

  static String _formatUuid(List<int> bytes) {
    final hex =
        bytes
            .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
            .join()
            .toUpperCase();
    return IBeaconFrame._formatUuid(hex);
  }
}

class BeaconRegistrationRecord {
  const BeaconRegistrationRecord({
    required this.uuid,
    required this.mac,
    this.major,
    this.minor,
    this.verifiedIdentity = true,
  });

  final String uuid;
  final String mac;
  final int? major;
  final int? minor;
  final bool verifiedIdentity;

  Map<String, Object?> toJson() => {
    'uuid': uuid,
    'mac': mac,
    'major': major,
    'minor': minor,
    'verifiedIdentity': verifiedIdentity,
  };

  factory BeaconRegistrationRecord.fromJson(Map<String, dynamic> json) {
    final uuid = IBeaconFrame.normalizeUuid(json['uuid'] as String? ?? '');
    final mac = IBeaconFrame.normalizeMac(json['mac'] as String? ?? '');
    if (uuid == null || mac == null) {
      throw const FormatException('Saved beacon identity is invalid.');
    }
    final major = json['major'];
    final minor = json['minor'];
    final verifiedIdentity = json['verifiedIdentity'];
    if ((major != null && (major is! int || major < 0 || major > 0xffff)) ||
        (minor != null && (minor is! int || minor < 0 || minor > 0xffff)) ||
        (verifiedIdentity != null && verifiedIdentity is! bool)) {
      throw const FormatException('Saved beacon identifiers are invalid.');
    }
    return BeaconRegistrationRecord(
      uuid: uuid,
      mac: mac,
      major: major as int?,
      minor: minor as int?,
      verifiedIdentity: verifiedIdentity == true,
    );
  }
}

class SosEventGate {
  SosEventGate({
    this.suppressedUntil,
    this.lastAcceptedAt,
    this.duplicateWindow = const Duration(seconds: 45),
  });

  final Duration duplicateWindow;
  DateTime? suppressedUntil;
  DateTime? lastAcceptedAt;

  bool shouldAccept({
    required String uuid,
    required String? selectedUuid,
    required bool registrationMode,
    required DateTime now,
  }) {
    if (registrationMode || uuid != selectedUuid) return false;
    if (suppressedUntil != null && now.isBefore(suppressedUntil!)) return false;
    if (lastAcceptedAt != null &&
        now.difference(lastAcceptedAt!) < duplicateWindow) {
      return false;
    }
    lastAcceptedAt = now;
    return true;
  }
}
