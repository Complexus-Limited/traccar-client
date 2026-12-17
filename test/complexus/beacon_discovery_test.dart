import 'package:flutter_test/flutter_test.dart';
import 'package:traccar_client/complexus/beacon_discovery.dart';

void main() {
  const macA = '11:22:33:44:55:66';
  const macB = 'AA:BB:CC:DD:EE:FF';
  final decoder = BeaconDecoderRegistry.standard;

  BleAdvertisement b10Info({
    required String id,
    required String mac,
    required int rssi,
  }) {
    final bytes =
        mac
            .split(':')
            .map((part) => int.parse(part, radix: 16))
            .toList()
            .reversed
            .toList();
    return BleAdvertisement(
      peripheralId: id,
      name: '',
      rssi: rssi,
      manufacturerData: const [],
      serviceData: {
        'ffe1': [0xa1, 0x08, 0x64, ...bytes],
      },
    );
  }

  test('decoder recognizes B10 INFO, SOS, and standard iBeacon frames', () {
    final b10 = BleAdvertisement(
      peripheralId: 'b10-id',
      name: 'Minew',
      rssi: -48,
      manufacturerData: const [],
      serviceData: {
        'ffe1': [0xa1, 0x08, 0x64, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11],
        'a5fd': List<int>.generate(18, (index) => index),
      },
    );
    final frames = decoder.decode(b10);
    expect(frames.map((frame) => frame.mac), contains(macA));
    expect(
      frames.map((frame) => frame.uuid),
      contains('FDA50001-0203-0405-0607-08090A0B0C0D'),
    );
    expect(frames.every((frame) => frame.isEmergencyBeacon), isTrue);

    final iBeacon = decoder.decode(
      const BleAdvertisement(
        peripheralId: 'ibeacon-id',
        name: '',
        rssi: -60,
        manufacturerData: [
          0x4c,
          0x00,
          0x02,
          0x15,
          0x00,
          0x11,
          0x22,
          0x33,
          0x44,
          0x55,
          0x66,
          0x77,
          0x88,
          0x99,
          0xaa,
          0xbb,
          0xcc,
          0xdd,
          0xee,
          0xff,
          0x00,
          0x01,
          0x00,
          0x02,
          0xc5,
        ],
        serviceData: {},
      ),
    );
    expect(iBeacon.single.deviceType, 'iBeacon');
    expect(iBeacon.single.uuid, '00112233-4455-6677-8899-AABBCCDDEEFF');
  });

  test('discovery retains technical advertisement details for expansion', () {
    final index = BeaconDiscoveryIndex();
    index.observe(
      BleAdvertisement(
        peripheralId: 'diagnostic-peripheral',
        name: 'Minew',
        rssi: -48,
        manufacturerData: const [0x4c, 0x00],
        serviceData: {
          'ffe1': [0xa1, 0x08, 0x64, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11],
          'a5fd': List<int>.generate(18, (index) => index),
        },
      ),
      now: DateTime(2026, 12, 17),
    );

    final device = index.devices().single;
    expect(device.manufacturerCompanyId, '0x004C');
    expect(device.manufacturerDataLength, 2);
    expect(device.serviceDataKeys, containsAll(['ffe1', 'a5fd']));
    expect(
      device.advertisementTypes,
      containsAll(['B10 INFO (service data)', 'B10 SOS (service data)']),
    );
    expect(device.major, 0x0e0f);
    expect(device.minor, 0x1011);
  });

  test(
    'deduplicates devices by verified MAC and retains all peripheral IDs',
    () {
      final index = BeaconDiscoveryIndex();
      final now = DateTime(2026, 12, 16);
      index.observe(
        b10Info(id: 'peripheral-1', mac: macA, rssi: -50),
        now: now,
      );
      index.observe(
        b10Info(id: 'peripheral-2', mac: macA, rssi: -55),
        now: now.add(const Duration(seconds: 1)),
      );

      final devices = index.devices();
      expect(devices, hasLength(1));
      expect(devices.single.mac, macA);
      expect(devices.single.peripheralIds, {'peripheral-1', 'peripheral-2'});
      expect(devices.single.category, BeaconDiscoveryCategory.emergency);
    },
  );

  test('orders emergency, recognized, then unknown devices by stable RSSI', () {
    final index = BeaconDiscoveryIndex();
    final now = DateTime(2026, 12, 16);
    index.observe(b10Info(id: 'b10-a', mac: macA, rssi: -50), now: now);
    index.observe(b10Info(id: 'b10-b', mac: macB, rssi: -52), now: now);
    final iBeaconData = <int>[
      0x4c,
      0x00,
      0x02,
      0x15,
      ...List<int>.generate(16, (index) => index),
      0x00,
      0x01,
      0x00,
      0x02,
      0xc5,
    ];
    index.observe(
      BleAdvertisement(
        peripheralId: 'ibeacon',
        name: 'Nearby',
        rssi: -45,
        manufacturerData: iBeaconData,
        serviceData: const {},
      ),
      now: now,
    );
    index.observe(
      const BleAdvertisement(
        peripheralId: 'unknown',
        name: 'Unknown accessory',
        rssi: -30,
        manufacturerData: [],
        serviceData: {},
      ),
      now: now,
    );

    final devices = index.devices();
    expect(devices.map((device) => device.category), [
      BeaconDiscoveryCategory.emergency,
      BeaconDiscoveryCategory.emergency,
      BeaconDiscoveryCategory.recognized,
      BeaconDiscoveryCategory.unknown,
    ]);

    for (var sample = 0; sample < 5; sample++) {
      index.observe(
        b10Info(id: 'b10-a', mac: macA, rssi: -53),
        now: now.add(Duration(seconds: sample + 1)),
      );
    }
    final afterSmallFluctuations = index.devices();
    expect(afterSmallFluctuations[0].mac, macA);
    expect(afterSmallFluctuations[0].rssi, -53);

    for (var sample = 0; sample < 5; sample++) {
      index.observe(
        b10Info(id: 'b10-b', mac: macB, rssi: -40),
        now: now.add(Duration(seconds: sample + 10)),
      );
    }
    expect(index.devices().first.mac, macB);
  });

  test('expires stale devices but retains the selected MAC during pairing', () {
    final index = BeaconDiscoveryIndex();
    final now = DateTime(2026, 12, 16);
    index.observe(b10Info(id: 'b10-id', mac: macA, rssi: -50), now: now);

    index.prune(now.add(const Duration(seconds: 21)));
    expect(index.devices(), isEmpty);

    index.observe(b10Info(id: 'b10-id', mac: macA, rssi: -50), now: now);
    index.prune(now.add(const Duration(seconds: 21)), retainedMac: macA);
    expect(index.devices().single.mac, macA);
  });

  test('only captures an SOS UUID after MAC identity is verified', () {
    final handshake = BeaconRegistrationHandshake()..begin(macA);
    expect(
      handshake.captureSOS(
        peripheralId: 'unverified-id',
        uuid: '00112233-4455-6677-8899-AABBCCDDEEFF',
      ),
      isNull,
    );
    expect(handshake.observeIdentity('other-id', macB), isFalse);
    expect(
      handshake.captureSOS(
        peripheralId: 'other-id',
        uuid: '00112233-4455-6677-8899-AABBCCDDEEFF',
      ),
      isNull,
    );

    expect(handshake.observeIdentity('verified-id', macA), isTrue);
    expect(handshake.isVerifiedPeripheral('verified-id'), isTrue);
    expect(handshake.isVerifiedPeripheral('other-id'), isFalse);
    final record = handshake.captureSOS(
      peripheralId: 'verified-id',
      uuid: '00112233-4455-6677-8899-AABBCCDDEEFF',
      major: 12,
      minor: 34,
    );
    expect(record?.mac, macA);
    expect(record?.uuid, '00112233-4455-6677-8899-AABBCCDDEEFF');
    expect(record?.major, 12);
    expect(record?.minor, 34);
    expect(record?.verifiedIdentity, isTrue);
  });
}
