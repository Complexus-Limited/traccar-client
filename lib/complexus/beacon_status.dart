import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import 'ibeacon.dart';

class B10BeaconStatus {
  B10BeaconStatus({
    required this.mac,
    required this.lastReceivedAt,
    this.lastAccelerometerAt,
    int? batteryPercentage,
  }) : batteryPercentage =
           batteryPercentage != null &&
                   batteryPercentage >= 0 &&
                   batteryPercentage <= 100
               ? batteryPercentage
               : null;

  static const staleAfter = Duration(minutes: 2);

  final String mac;
  final DateTime lastReceivedAt;
  final DateTime? lastAccelerometerAt;
  final int? batteryPercentage;

  String get motionStatus => 'Motion status unavailable';

  bool isStaleAt(DateTime now) => now.difference(lastReceivedAt) > staleAfter;

  factory B10BeaconStatus.fromMinewFrame({
    required B10MinewFrame frame,
    required DateTime receivedAt,
    B10BeaconStatus? previous,
  }) {
    final prior = previous?.mac == frame.mac ? previous : null;
    return B10BeaconStatus(
      mac: frame.mac,
      lastReceivedAt: receivedAt,
      lastAccelerometerAt:
          frame.isAccelerometer ? receivedAt : prior?.lastAccelerometerAt,
      batteryPercentage: prior?.batteryPercentage,
    );
  }
}

class B10BeaconStatusPanel extends StatefulWidget {
  const B10BeaconStatusPanel({
    required this.mac,
    required this.status,
    super.key,
  });

  final String mac;
  final ValueListenable<B10BeaconStatus?> status;

  @override
  State<B10BeaconStatusPanel> createState() => _B10BeaconStatusPanelState();
}

class _B10BeaconStatusPanelState extends State<B10BeaconStatusPanel> {
  Timer? _freshnessTimer;

  @override
  void initState() {
    super.initState();
    _freshnessTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _freshnessTimer?.cancel();
    super.dispose();
  }

  String _formatLastReceived(B10BeaconStatus? status, bool stale) {
    if (status == null) return 'No beacon status received this session';
    final timestamp = DateFormat.yMMMd().add_jm().format(
      status.lastReceivedAt.toLocal(),
    );
    return stale ? 'Status may be stale · Last received $timestamp' : timestamp;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<B10BeaconStatus?>(
      valueListenable: widget.status,
      builder: (context, status, _) {
        final current = status?.mac == widget.mac ? status : null;
        final stale = current?.isStaleAt(DateTime.now()) ?? false;
        final battery = current?.batteryPercentage;
        return Container(
          margin: const EdgeInsets.only(top: 4, bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _statusRow(
                context,
                icon: Icons.verified_user_outlined,
                label: 'Registration status',
                value: 'Registered',
              ),
              _statusRow(
                context,
                icon: Icons.bluetooth,
                label: 'Registered MAC',
                value: widget.mac,
              ),
              _statusRow(
                context,
                icon:
                    battery == null
                        ? Icons.battery_unknown
                        : Icons.battery_full,
                label: 'Battery',
                value: battery == null ? 'Battery unknown' : '$battery%',
              ),
              _statusRow(
                context,
                icon: Icons.directions_run_outlined,
                label: 'Motion',
                value: 'Motion status unavailable',
              ),
              _statusRow(
                context,
                icon: Icons.schedule,
                label: 'Last beacon status',
                value: _formatLastReceived(current, stale),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _statusRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(text: value),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
