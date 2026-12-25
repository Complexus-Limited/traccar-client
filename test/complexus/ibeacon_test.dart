import 'package:flutter_test/flutter_test.dart';
import 'package:traccar_client/complexus/ibeacon.dart';
import 'package:traccar_client/complexus/sos_event_queue.dart';

void main() {
  final ibeaconData = <int>[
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
  ];

  test('parses valid Apple iBeacon manufacturer data', () {
    final result = IBeaconFrame.fromManufacturerData(ibeaconData);

    expect(result?.uuid, '00112233-4455-6677-8899-AABBCCDDEEFF');
    expect(result?.major, 1);
    expect(result?.minor, 2);
    expect(result?.txPower, -59);
  });

  test('rejects malformed or truncated Apple iBeacon data', () {
    expect(IBeaconFrame.fromManufacturerData(ibeaconData.sublist(2)), isNull);
    expect(
      IBeaconFrame.fromManufacturerData([
        0x4c,
        0,
        0x01,
        ...ibeaconData.skip(3),
      ]),
      isNull,
    );
    expect(
      IBeaconFrame.fromManufacturerData(ibeaconData.sublist(0, 24)),
      isNull,
    );
    expect(
      IBeaconFrame.fromManufacturerData([0x01, 0x00, ...ibeaconData.skip(2)]),
      isNull,
    );
    expect(IBeaconFrame.fromManufacturerData([...ibeaconData, 0x00]), isNull);
  });

  test('parses B10 INFO frame and reverses the embedded MAC bytes', () {
    final info = B10Frames.parseMinew({
      '0000ffe1-0000-1000-8000-00805f9b34fb': [
        0xa1,
        0x08,
        0x64,
        0x66,
        0x55,
        0x44,
        0x33,
        0x22,
        0x11,
      ],
    });

    expect(info?.isAccelerometer, isFalse);
    expect(info?.mac, '11:22:33:44:55:66');
  });

  test('parses B10 ACC frame and reverses the embedded MAC bytes', () {
    final acc = B10Frames.parseMinew({
      'ffe1': [
        0xa1,
        0x03,
        0x64,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x66,
        0x55,
        0x44,
        0x33,
        0x22,
        0x11,
      ],
    });

    expect(acc?.isAccelerometer, isTrue);
    expect(acc?.mac, '11:22:33:44:55:66');
  });

  test('rejects invalid and truncated B10 INFO/ACC signatures', () {
    expect(
      B10Frames.parseMinew({
        'ffe1': [0xa1, 0x08, 0x64, 0x66, 0x55, 0x44, 0x33, 0x22],
      }),
      isNull,
    );
    expect(
      B10Frames.parseMinew({
        'ffe1': [0xa0, 0x08, 0x64, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11],
      }),
      isNull,
    );
    expect(
      B10Frames.parseMinew({
        '1234': [0xa1, 0x08, 0x64, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11],
      }),
      isNull,
    );
  });

  test('parses only the B10 SOS service UUID and extracts its fields', () {
    final data = List<int>.generate(19, (index) => index)..[18] = 0xc5;
    final result = B10Frames.parseBeacon({'a5fd': data});

    expect(result?.uuid, 'FDA50001-0203-0405-0607-08090A0B0C0D');
    expect(result?.major, 0x0e0f);
    expect(result?.minor, 0x1011);
    expect(result?.txPower, -59);
    expect(B10Frames.parseBeacon({'1234': data}), isNull);
    expect(B10Frames.parseBeacon({'a5fd': data.sublist(0, 17)}), isNull);
    expect(
      B10Frames.parseBeacon({
        'a5fd': [...data, 0],
      }),
      isNull,
    );
    expect(
      B10Frames.sosPayloadLengths({
        '0000a5fd-0000-1000-8000-00805f9b34fb': data,
        'ffe1': [0xa1, 0x08, 0x64],
      }),
      [19],
    );
  });

  test('normalizes UUID/MAC and serializes verified registration data', () {
    expect(
      IBeaconFrame.normalizeUuid('00112233445566778899aabbccddeeff'),
      '00112233-4455-6677-8899-AABBCCDDEEFF',
    );
    expect(IBeaconFrame.normalizeMac('aa-bb-cc-dd-ee-ff'), 'AA:BB:CC:DD:EE:FF');
    expect(IBeaconFrame.normalizeUuid('not-a-uuid'), isNull);
    expect(IBeaconFrame.normalizeMac('AA-BB-CC-DD-EE-FF?'), isNull);

    final record = BeaconRegistrationRecord(
      uuid: '00112233-4455-6677-8899-AABBCCDDEEFF',
      mac: 'AA:BB:CC:DD:EE:FF',
      major: 1,
      minor: 2,
    );
    final restored = BeaconRegistrationRecord.fromJson(record.toJson());
    expect(restored.uuid, record.uuid);
    expect(restored.mac, record.mac);
    expect(restored.major, 1);
    expect(restored.minor, 2);
    expect(restored.verifiedIdentity, isTrue);
    expect(
      () => BeaconRegistrationRecord.fromJson({'uuid': 'bad', 'mac': 'bad'}),
      throwsFormatException,
    );
  });

  test('registration and repeated advertisements cannot emit SOS events', () {
    final now = DateTime(2026, 12, 15);
    final gate = SosEventGate(
      suppressedUntil: now.add(const Duration(seconds: 60)),
    );

    expect(
      gate.shouldAccept(
        uuid: 'SOS',
        selectedUuid: 'SOS',
        registrationMode: true,
        now: now,
      ),
      isFalse,
    );
    expect(
      gate.shouldAccept(
        uuid: 'SOS',
        selectedUuid: 'SOS',
        registrationMode: false,
        now: now.add(const Duration(seconds: 30)),
      ),
      isFalse,
    );
    final acceptedAt = now.add(const Duration(seconds: 61));
    expect(
      gate.shouldAccept(
        uuid: 'OTHER',
        selectedUuid: 'SOS',
        registrationMode: false,
        now: acceptedAt,
      ),
      isFalse,
    );
    expect(
      gate.shouldAccept(
        uuid: 'SOS',
        selectedUuid: 'SOS',
        registrationMode: false,
        now: acceptedAt,
      ),
      isTrue,
    );
    expect(
      gate.shouldAccept(
        uuid: 'SOS',
        selectedUuid: 'SOS',
        registrationMode: false,
        now: acceptedAt.add(const Duration(seconds: 1)),
      ),
      isFalse,
    );
    expect(
      gate.shouldAccept(
        uuid: 'SOS',
        selectedUuid: 'SOS',
        registrationMode: false,
        now: acceptedAt.add(const Duration(seconds: 44)),
      ),
      isFalse,
    );
    expect(
      gate.shouldAccept(
        uuid: 'SOS',
        selectedUuid: 'SOS',
        registrationMode: false,
        now: acceptedAt.add(const Duration(seconds: 45)),
      ),
      isTrue,
    );
  });

  test('failed SOS transmission remains queued until confirmed', () async {
    final queue =
        SosEventQueue()
          ..add('00112233-4455-6677-8899-AABBCCDDEEFF', DateTime(2026, 12, 15));
    queue.add('00112233-4455-6677-8899-AABBCCDDEEFF', DateTime(2026, 12, 15));
    expect(queue.events, hasLength(1));
    var persisted = 0;

    final failed = await queue.deliverNext(
      send: (_) async => false,
      persist: () async => persisted++,
    );
    expect(failed, isFalse);
    expect(queue.pending, hasLength(1));
    expect(queue.events.single.attempts, 1);
    expect(queue.events.single.toJson(), containsPair('alarm', 'sos'));
    expect(queue.events.single.toJson(), containsPair('source', 'b10_ibeacon'));

    final delivered = await queue.deliverNext(
      send: (_) async => true,
      persist: () async => persisted++,
    );
    expect(delivered, isTrue);
    expect(queue.pending, isEmpty);
    expect(queue.events.single.deliveredAt, isNotNull);
    expect(persisted, 2);

    final restored = SosEventQueue()..loadJson(queue.toJson());
    expect(restored.pending, isEmpty);
  });

  test('recent persisted SOS identifies a native replay duplicate', () {
    final queue =
        SosEventQueue()
          ..add(
            '00112233-4455-6677-8899-AABBCCDDEEFF',
            DateTime(2026, 12, 15),
          );
    const uuid = '00112233-4455-6677-8899-AABBCCDDEEFF';
    const duplicateWindow = Duration(seconds: 45);

    expect(
      queue.containsEquivalent(
        uuid,
        DateTime(2026, 12, 15).add(const Duration(seconds: 44)),
        within: duplicateWindow,
      ),
      isTrue,
    );
    expect(
      queue.containsEquivalent(
        uuid,
        DateTime(2026, 12, 15).add(duplicateWindow),
        within: duplicateWindow,
      ),
      isFalse,
    );
  });

  test('native replay imports once and leaves delivery to the native worker', () {
    final queue = SosEventQueue();
    final detectedAt = DateTime(2026, 12, 15);

    for (var replay = 0; replay < 2; replay++) {
      queue.importNative(
        id: '${detectedAt.millisecondsSinceEpoch}-UUID',
        uuid: 'UUID',
        timestamp: detectedAt,
        workerManaged: true,
        delivered: false,
        duplicateWindow: const Duration(seconds: 45),
      );
    }

    expect(queue.events, hasLength(1));
    expect(queue.pending, hasLength(1));
    expect(queue.deliveryPending, isEmpty);

    queue.importNative(
      id: '${detectedAt.millisecondsSinceEpoch}-UUID',
      uuid: 'UUID',
      timestamp: detectedAt,
      workerManaged: true,
      delivered: true,
      duplicateWindow: const Duration(seconds: 45),
    );

    expect(queue.events, hasLength(1));
    expect(queue.pending, isEmpty);

    final restored = SosEventQueue()..loadJson(queue.toJson());
    expect(restored.events.single.nativeEventId, contains('UUID'));
    expect(restored.deliveryPending, isEmpty);
    expect(restored.pending, isEmpty);
  });

  test('legacy native import remains in the Dart delivery queue', () {
    final queue = SosEventQueue();
    final detectedAt = DateTime(2026, 12, 15);

    queue.importNative(
      id: '${detectedAt.millisecondsSinceEpoch}-UUID',
      uuid: 'UUID',
      timestamp: detectedAt,
      workerManaged: false,
      delivered: false,
      duplicateWindow: const Duration(seconds: 45),
    );

    expect(queue.events, hasLength(1));
    expect(queue.deliveryPending, hasLength(1));
    expect(queue.events.single.nativeEventId, isNull);

    queue.events.single.delivered = true;
    queue.importNative(
      id: '${detectedAt.millisecondsSinceEpoch}-UUID',
      uuid: 'UUID',
      timestamp: detectedAt,
      workerManaged: false,
      delivered: false,
      duplicateWindow: const Duration(seconds: 45),
    );
    expect(queue.pending, isEmpty);
    expect(queue.deliveryPending, isEmpty);
  });

  test('ambiguous native import restores Dart ownership without duplicating', () {
    final queue = SosEventQueue();
    final detectedAt = DateTime(2026, 12, 15);
    final id = '${detectedAt.millisecondsSinceEpoch}-UUID';

    queue.importNative(
      id: id,
      uuid: 'UUID',
      timestamp: detectedAt,
      workerManaged: true,
      delivered: false,
      duplicateWindow: const Duration(seconds: 45),
    );
    queue.importNative(
      id: id,
      uuid: 'UUID',
      timestamp: detectedAt,
      workerManaged: false,
      delivered: false,
      duplicateWindow: const Duration(seconds: 45),
    );

    expect(queue.events, hasLength(1));
    expect(queue.events.single.nativeEventId, isNull);
    expect(queue.deliveryPending, hasLength(1));

    queue.importNative(
      id: id,
      uuid: 'UUID',
      timestamp: detectedAt,
      workerManaged: false,
      delivered: true,
      duplicateWindow: const Duration(seconds: 45),
    );
    expect(queue.deliveryPending, isEmpty);
  });
}
