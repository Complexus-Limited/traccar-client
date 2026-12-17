import 'dart:developer' as developer;
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:traccar_client/main.dart';
import 'package:traccar_client/password_service.dart';
import 'package:traccar_client/preferences.dart';

import 'geolocation_service.dart';
import 'l10n/app_localizations.dart';
import 'complexus/beacon_screen.dart';
import 'complexus/beacon_service.dart';
import 'complexus/beacon_status.dart';
import 'settings_screen.dart';
import 'status_screen.dart';

// Complexus Limited modifications: Complexus branding and B10 status UI.
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => MainScreenState();
}

class MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  bool trackingEnabled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshState();
    }
  }

  Future<void> _refreshState() async {
    final tracking = await GeolocationService.tracker.isTracking();
    if (!mounted) return;
    setState(() {
      trackingEnabled = tracking;
    });
  }

  void refresh() => setState(() {});

  Widget _buildTrackingCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(AppLocalizations.of(context)!.trackingTitle),
              titleTextStyle: Theme.of(context).textTheme.headlineMedium,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(AppLocalizations.of(context)!.idLabel),
              subtitle: Text(
                Preferences.instance.getString(Preferences.id) ?? '',
              ),
            ),
            if (Platform.isAndroid) ...[
              Text(
                AppLocalizations.of(context)!.disclosureMessage,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(AppLocalizations.of(context)!.trackingLabel),
              value: trackingEnabled,
              onChanged: (bool value) async {
                if (await PasswordService.authenticate(context) && mounted) {
                  if (value) {
                    developer.log('tracking_toggle_start');
                    var started = false;
                    try {
                      await GeolocationService.tracker.start();
                      started = true;
                    } on PlatformException {
                      // permission denied or startup error
                    }
                    if (!mounted) return;
                    if (!started) {
                      messengerKey.currentState?.showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Failed to start tracking. Check location permissions.',
                          ),
                          duration: Duration(seconds: 4),
                        ),
                      );
                    }
                    setState(() => trackingEnabled = started);
                  } else {
                    developer.log('tracking_toggle_stop');
                    await GeolocationService.tracker.stop();
                    if (mounted) setState(() => trackingEnabled = false);
                  }
                }
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: () async {
                    try {
                      await GeolocationService.tracker.requestPosition();
                    } on PlatformException {
                      // permission denied or location error
                    }
                  },
                  child: Text(AppLocalizations.of(context)!.locationButton),
                ),
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    backgroundColor:
                        Theme.of(context).colorScheme.errorContainer,
                    foregroundColor:
                        Theme.of(context).colorScheme.onErrorContainer,
                  ),
                  onPressed: () async {
                    try {
                      await GeolocationService.tracker.requestPosition(
                        alarm: 'sos',
                      );
                    } on PlatformException {
                      // permission denied or location error
                    }
                  },
                  child: Text(AppLocalizations.of(context)!.sosAction),
                ),
                FilledButton.tonal(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const StatusScreen()),
                    );
                  },
                  child: Text(AppLocalizations.of(context)!.statusButton),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBeaconCard() {
    final service = BeaconService.instance;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                Icons.sos,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: const Text('Emergency Beacon'),
              subtitle: ValueListenableBuilder<String?>(
                valueListenable: service.selectedBeacon,
                builder:
                    (_, uuid, _) => Text(
                      uuid == null
                          ? 'No beacon registered'
                          : 'Emergency beacon registered',
                    ),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap:
                  () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const EmergencyBeaconScreen(),
                    ),
                  ),
            ),
            ValueListenableBuilder<String?>(
              valueListenable: service.selectedBeacon,
              builder: (_, uuid, _) {
                final mac = service.mac;
                if (uuid == null || mac == null) {
                  return const SizedBox.shrink();
                }
                return B10BeaconStatusPanel(
                  mac: mac,
                  status: service.beaconStatus,
                );
              },
            ),
            ValueListenableBuilder<String>(
              valueListenable: service.status,
              builder:
                  (_, value, _) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.bluetooth),
                    title: const Text('Beacon status'),
                    subtitle: Text(value),
                  ),
            ),
            ValueListenableBuilder<String>(
              valueListenable: service.deliveryStatus,
              builder:
                  (_, value, _) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.send_outlined),
                    title: const Text('Last emergency'),
                    subtitle: Text(value),
                  ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSettingsCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Server Connection'),
              titleTextStyle: Theme.of(context).textTheme.headlineMedium,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Configured reporting endpoint'),
              subtitle: Text(
                Preferences.instance.getString(Preferences.url) ?? '',
              ),
            ),
            const Text(
              'Connection is confirmed when a location report is accepted.',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: () async {
                    if (await PasswordService.authenticate(context) &&
                        mounted) {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const SettingsScreen(),
                        ),
                      );
                      setState(() {});
                    }
                  },
                  child: Text(AppLocalizations.of(context)!.settingsButton),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Complexus Client')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(
                  'Monitor What Matters',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            _buildTrackingCard(),
            const SizedBox(height: 16),
            _buildBeaconCard(),
            const SizedBox(height: 16),
            _buildSettingsCard(),
          ],
        ),
      ),
    );
  }
}
