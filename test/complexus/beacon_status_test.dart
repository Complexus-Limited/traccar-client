import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traccar_client/complexus/beacon_status.dart';
import 'package:traccar_client/complexus/ibeacon.dart';

void main() {
  final infoFrame =
      B10Frames.parseMinew({
        'ffe1': [0xa1, 0x08, 0x5a, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11],
      })!;
  final accFrame =
      B10Frames.parseMinew({
        'ffe1': [
          0xa1,
          0x03,
          0x5a,
          0x00,
          0x01,
          0x00,
          0x02,
          0x00,
          0x03,
          0x66,
          0x55,
          0x44,
          0x33,
          0x22,
          0x11,
        ],
      })!;

  test(
    'unverified battery byte is retained as raw and not shown as percent',
    () {
      final receivedAt = DateTime(2026, 12, 17, 12);
      final status = B10BeaconStatus.fromMinewFrame(
        frame: infoFrame,
        receivedAt: receivedAt,
      );

      expect(infoFrame.batteryRaw, 0x5a);
      expect(status.batteryPercentage, isNull);
      expect(status.lastReceivedAt, receivedAt);
    },
  );

  test('missing and out-of-range battery percentages remain unknown', () {
    final timestamp = DateTime(2026, 12, 17);
    for (final percentage in <int?>[null, -1, 101]) {
      final status = B10BeaconStatus(
        mac: infoFrame.mac,
        lastReceivedAt: timestamp,
        batteryPercentage: percentage,
      );
      expect(status.batteryPercentage, isNull);
    }

    expect(
      B10Frames.parseMinew({
        'ffe1': [0xa1, 0x08, 0x5a, 0x66, 0x55, 0x44, 0x33, 0x22],
      }),
      isNull,
    );
  });

  test('valid ACC updates its timestamp without claiming motion state', () {
    final receivedAt = DateTime(2026, 12, 17, 12);
    final initial = B10BeaconStatus.fromMinewFrame(
      frame: infoFrame,
      receivedAt: receivedAt,
    );
    final updated = B10BeaconStatus.fromMinewFrame(
      frame: accFrame,
      receivedAt: receivedAt.add(const Duration(seconds: 10)),
      previous: initial,
    );

    expect(updated.lastReceivedAt, receivedAt.add(const Duration(seconds: 10)));
    expect(updated.lastAccelerometerAt, updated.lastReceivedAt);
    expect(updated.motionStatus, 'Motion status unavailable');
    expect(updated.motionStatus, isNot('Moving'));
  });

  test('status becomes stale after the freshness window', () {
    final receivedAt = DateTime(2026, 12, 17, 12);
    final status = B10BeaconStatus(
      mac: infoFrame.mac,
      lastReceivedAt: receivedAt,
    );

    expect(
      status.isStaleAt(receivedAt.add(const Duration(minutes: 1))),
      isFalse,
    );
    expect(
      status.isStaleAt(receivedAt.add(const Duration(minutes: 3))),
      isTrue,
    );
  });

  testWidgets('status panel renders with readable theme colors', (
    tester,
  ) async {
    final status = ValueNotifier<B10BeaconStatus?>(
      B10BeaconStatus(mac: infoFrame.mac, lastReceivedAt: DateTime.now()),
    );

    for (final brightness in [Brightness.light, Brightness.dark]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF263C63),
              brightness: brightness,
            ),
          ),
          home: Scaffold(
            body: B10BeaconStatusPanel(mac: infoFrame.mac, status: status),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.textContaining('Registration status: Registered'),
        findsOneWidget,
      );
      expect(find.textContaining('Battery: Battery unknown'), findsOneWidget);
      expect(find.textContaining('Motion status unavailable'), findsOneWidget);
      expect(find.text('Registered MAC: ${infoFrame.mac}'), findsOneWidget);
    }

    status.value = B10BeaconStatus(
      mac: infoFrame.mac,
      lastReceivedAt: DateTime.now(),
      batteryPercentage: 67,
    );
    await tester.pump();
    expect(find.textContaining('Battery: 67%'), findsOneWidget);

    status.value = B10BeaconStatus(
      mac: infoFrame.mac,
      lastReceivedAt: DateTime.now().subtract(const Duration(minutes: 3)),
    );
    await tester.pump();
    expect(find.textContaining('Status may be stale'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    status.dispose();
  });
}
