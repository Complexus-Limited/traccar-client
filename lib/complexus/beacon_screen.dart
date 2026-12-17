import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import 'beacon_discovery.dart';
import 'beacon_service.dart';
import 'ibeacon.dart';

typedef BeaconQrScanner = Future<String?> Function(BuildContext context);

const _complexusNavy = Color(0xFF263C63);
const _registeredMessage = 'Beacon registered successfully.';
const _confirmationMessage =
    'Press the emergency button on your beacon to complete registration.';
const _confirmationFailureMessage =
    'Unable to confirm your beacon. Please try again.';

void _logBleDebug(String message) {
  if (kDebugMode) debugPrint('COMPLEXUS_BLE_DEBUG $message');
}

String? normalizeBeaconQrValue(String value) {
  final match = RegExp(
    r'(?:MAC\s*[:=]\s*)?((?:[0-9A-F]{2}[:-]){5}[0-9A-F]{2})',
    caseSensitive: false,
  ).firstMatch(value);
  return IBeaconFrame.normalizeMac(match?.group(1) ?? value);
}

class EmergencyBeaconScreen extends StatefulWidget {
  const EmergencyBeaconScreen({super.key, this.controller, this.qrScanner});

  final BeaconRegistrationController? controller;
  final BeaconQrScanner? qrScanner;

  @override
  State<EmergencyBeaconScreen> createState() => _EmergencyBeaconScreenState();
}

class _EmergencyBeaconScreenState extends State<EmergencyBeaconScreen> {
  late final BeaconRegistrationController _service;
  final _macController = TextEditingController();
  final Map<String, String> _loggedB10RowStates = {};
  String? _macError;
  String? _actionError;
  bool _saving = false;
  bool _showTechnicalDetails = false;
  bool _nearbyDiscoveryVisible = false;
  bool _isChangingBeacon = false;

  ColorScheme get _colorScheme {
    final brightness = Theme.of(context).brightness;
    final base = ColorScheme.fromSeed(
      seedColor: _complexusNavy,
      brightness: brightness,
    );
    final isDark = brightness == Brightness.dark;
    return base.copyWith(
      primary: isDark ? const Color(0xFFB7C9F5) : _complexusNavy,
      onPrimary: isDark ? const Color(0xFF18243A) : Colors.white,
    );
  }

  @override
  void initState() {
    super.initState();
    _service = widget.controller ?? BeaconService.instance;
    _macController.text = _service.mac ?? '';
    _service.selectedBeacon.addListener(_onRegistrationStateChanged);
    _service.registrationPrompt.addListener(_onRegistrationStateChanged);
  }

  @override
  void dispose() {
    _service.selectedBeacon.removeListener(_onRegistrationStateChanged);
    _service.registrationPrompt.removeListener(_onRegistrationStateChanged);
    if (_service.isRegistrationMode) {
      unawaited(_service.stopRegistrationScan());
    }
    _macController.dispose();
    super.dispose();
  }

  void _onRegistrationStateChanged() {
    if (_service.selectedUuid == null) {
      _isChangingBeacon = false;
    } else if (!_service.isPairing &&
        _service.registrationPrompt.value == _registeredMessage) {
      _isChangingBeacon = false;
      _nearbyDiscoveryVisible = false;
      _showTechnicalDetails = false;
      _actionError = null;
    }
    if (mounted) setState(() {});
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleScan() async {
    if (_service.isScanning && _service.isRegistrationMode) {
      await _service.stopRegistrationScan();
    } else {
      setState(() => _nearbyDiscoveryVisible = true);
      await _service.startRegistrationScan();
    }
    if (mounted) setState(() {});
  }

  Future<void> _beginRegistration(String value) async {
    final normalized = IBeaconFrame.normalizeMac(value);
    if (normalized == null) {
      setState(() {
        _macError = 'Enter a valid MAC address, such as AA:BB:CC:DD:EE:FF.';
      });
      return;
    }
    _logBleDebug(
      '_beginRegistration entered; hasMacInput=${value.trim().isNotEmpty}; '
      'saving=$_saving',
    );
    setState(() {
      _saving = true;
      _macError = null;
      _actionError = null;
      _showTechnicalDetails = false;
      _macController.text = normalized;
    });
    try {
      await _service.beginBeaconRegistration(normalized);
    } on FormatException catch (error) {
      _logBleDebug(
        '_beginRegistration rejected; errorType=${error.runtimeType}',
      );
      if (mounted) {
        setState(() => _macError = error.message.toString());
      }
    } on StateError catch (error) {
      _logBleDebug(
        '_beginRegistration rejected; errorType=${error.runtimeType}',
      );
      if (mounted) {
        setState(() => _actionError = error.message.toString());
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _logB10RowState(BeaconDiscoveryDevice device, bool enabled) {
    if (device.manufacturer != 'Minew' &&
        device.deviceType?.startsWith('B10') != true) {
      return;
    }
    final state =
        'onTapEnabled=$enabled; hasMac=${device.mac != null}; '
        'saving=$_saving; registered=${device.registered}; '
        'category=${device.category.name}';
    if (_loggedB10RowStates[device.key] == state) return;
    _loggedB10RowStates[device.key] = state;
    _logBleDebug('B10 row state built; $state');
  }

  Future<void> _cancelConfirmation() async {
    if (_service.isRegistrationMode) {
      await _service.stopRegistrationScan();
    } else {
      _service.cancelBeaconRegistration();
    }
    if (mounted) {
      setState(() {
        if (_service.selectedUuid != null) {
          _isChangingBeacon = false;
          _nearbyDiscoveryVisible = false;
        }
      });
    }
  }

  void _changeBeacon() {
    setState(() {
      _isChangingBeacon = true;
      _nearbyDiscoveryVisible = false;
      _showTechnicalDetails = false;
      _actionError = null;
    });
  }

  Future<String?> _openQrScanner() => Navigator.push<String>(
    context,
    MaterialPageRoute(builder: (_) => const _BeaconQrScreen()),
  );

  Future<void> _scanQrCode() async {
    final rawValue =
        await (widget.qrScanner?.call(context) ?? _openQrScanner());
    if (rawValue == null || !mounted) return;
    final normalized = normalizeBeaconQrValue(rawValue);
    if (normalized == null) {
      setState(() {
        _macError = 'The QR code does not contain a valid beacon MAC address.';
      });
      return;
    }
    _macController.text = normalized;
    await _beginRegistration(normalized);
  }

  Future<void> _showHelp() => showDialog<void>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: const Text('Find your beacon MAC address'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  'assets/images/b10-back-guide.png',
                  semanticLabel:
                      'Illustration of the back of a Minew B10, highlighting '
                      'the engraved MAC address and QR code',
                ),
                const SizedBox(height: 16),
                const Text(
                  "Your beacon's MAC address is engraved on the back of the "
                  'device. You can scan its QR code or enter the MAC address '
                  'manually.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
  );

  Future<void> _removeBeacon() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Remove emergency beacon?'),
            content: const Text(
              'This stops monitoring the selected beacon. Existing SOS events '
              'awaiting delivery will remain queued.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Remove'),
              ),
            ],
          ),
    );
    if (confirmed != true) return;
    await _service.removeBeacon();
    if (mounted) {
      _macController.clear();
      setState(() {});
    }
  }

  Widget _optionCard({
    required String number,
    required String title,
    required String description,
    required IconData icon,
    required Widget child,
  }) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 17,
                backgroundColor: _colorScheme.primary,
                foregroundColor: _colorScheme.onPrimary,
                child: Text(number, style: const TextStyle(fontSize: 15)),
              ),
              const SizedBox(width: 12),
              Icon(icon, color: _colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: _colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(description),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    ),
  );

  Widget _buildNearbyDevices() {
    if (!_nearbyDiscoveryVisible) return const SizedBox.shrink();
    return ValueListenableBuilder<List<BeaconDiscoveryDevice>>(
      valueListenable: _service.discoveryDevices,
      builder: (_, devices, _) {
        final emergency =
            devices
                .where(
                  (device) =>
                      device.category == BeaconDiscoveryCategory.emergency,
                )
                .toList();
        if (emergency.isEmpty) {
          return Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _service.isScanning
                  ? 'Searching nearby. Keep your beacon close.'
                  : 'Start a search to see nearby emergency beacons.',
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (emergency.isNotEmpty) ...[
              Text(
                'Emergency beacons',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: _colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              ...emergency.map(_buildEmergencyBeaconTile),
            ],
          ],
        );
      },
    );
  }

  Widget _buildEmergencyBeaconTile(BeaconDiscoveryDevice device) {
    final canRegister = device.canRegister && !_saving;
    _logB10RowState(device, canRegister);
    return Card(
      color: _colorScheme.surfaceContainerLow,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap:
            canRegister
                ? () {
                  _logBleDebug(
                    'B10 row tapped; onTapEnabled=true; hasMac=true; '
                    'saving=$_saving; category=${device.category.name}',
                  );
                  unawaited(_beginRegistration(device.mac!));
                }
                : null,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(Icons.sensors, color: _colorScheme.primary, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      device.mac ?? 'Emergency beacon',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(device.deviceType ?? 'Emergency beacon'),
                    if (device.registered) const Text('Already registered'),
                  ],
                ),
              ),
              Icon(
                device.registered ? Icons.verified : Icons.chevron_right,
                color: _colorScheme.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOtherDeviceTile(BeaconDiscoveryDevice device) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(Icons.bluetooth, color: _colorScheme.primary),
    title: Text(
      device.deviceType ??
          (device.name.isNotEmpty ? device.name : 'Nearby Bluetooth device'),
    ),
    subtitle: Text(
      [
        if (device.manufacturer != null) device.manufacturer!,
        if (device.mac != null) 'MAC: ${device.mac}',
        if (device.peripheralIds.isNotEmpty)
          'BLE ID: ${device.peripheralIds.join(', ')}',
      ].join(' · '),
    ),
    trailing: Text('${device.rssi} dBm'),
  );

  Widget _buildRegistrationState() => ValueListenableBuilder<String?>(
    valueListenable: _service.registrationPrompt,
    builder:
        (_, prompt, _) => ValueListenableBuilder<String?>(
          valueListenable: _service.registrationError,
          builder: (_, error, _) {
            if (error != null || _actionError != null) {
              return _stateCard(
                icon: Icons.error_outline,
                title: _confirmationFailureMessage,
                color: _colorScheme.errorContainer,
                foregroundColor: _colorScheme.onErrorContainer,
                trailing: null,
              );
            }
            if (prompt == null ||
                (prompt == _registeredMessage && _isChangingBeacon)) {
              return const SizedBox.shrink();
            }
            if (_service.isPairing) {
              final verified = _service.isRegistrationDeviceVerified;
              final foregroundColor = _colorScheme.onSecondaryContainer;
              return _stateCard(
                icon: Icons.bluetooth_searching,
                title:
                    verified
                        ? _confirmationMessage
                        : 'Looking for your beacon…',
                color: _colorScheme.secondaryContainer,
                foregroundColor: foregroundColor,
                trailing: IconButton(
                  onPressed: _cancelConfirmation,
                  tooltip: 'Cancel registration',
                  icon: Icon(Icons.close, color: foregroundColor),
                ),
                showProgress: true,
                subtitle:
                    verified
                        ? 'Keep the beacon nearby while we confirm it.'
                        : 'Keep the beacon nearby. Registration is not saved until it is verified.',
              );
            }
            if (prompt == _registeredMessage) {
              return _stateCard(
                icon: Icons.verified,
                title: _registeredMessage,
                color: _colorScheme.tertiaryContainer,
                foregroundColor: _colorScheme.onTertiaryContainer,
                trailing: null,
              );
            }
            return const SizedBox.shrink();
          },
        ),
  );

  Widget _stateCard({
    required IconData icon,
    required String title,
    required Color color,
    required Color foregroundColor,
    required Widget? trailing,
    String? subtitle,
    bool showProgress = false,
  }) => Card(
    color: color,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          if (showProgress) ...[
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: _colorScheme.primary,
              ),
            ),
            const SizedBox(width: 12),
          ] else ...[
            Icon(icon, color: foregroundColor, size: 28),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: foregroundColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(subtitle, style: TextStyle(color: foregroundColor)),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing,
        ],
      ),
    ),
  );

  BeaconDiscoveryDevice? get _selectedDiscoveryDevice {
    final mac = _service.mac ?? _macController.text;
    if (mac.isEmpty) return null;
    for (final device in _service.discoveryDevices.value) {
      if (device.mac == mac) return device;
    }
    return null;
  }

  String get _registrationState {
    if (_service.registrationError.value != null) return 'Needs attention';
    if (_service.isPairing) {
      return _service.isRegistrationDeviceVerified
          ? 'Waiting for emergency button'
          : 'Searching for verified beacon';
    }
    if (_service.selectedUuid != null) return 'Registered';
    return 'Not registered';
  }

  Widget _technicalDetail(String label, String? value) {
    if (value == null || value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 132,
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(child: SelectableText(value)),
        ],
      ),
    );
  }

  Widget _buildTechnicalDetails() {
    final device = _selectedDiscoveryDevice;
    final record = _service.registrationRecord;
    final uuid = record?.uuid ?? device?.uuid ?? _service.selectedUuid;
    final major = record?.major ?? device?.major;
    final minor = record?.minor ?? device?.minor;
    final error = _service.registrationError.value ?? _actionError;
    final otherDevices =
        _service.discoveryDevices.value
            .where((item) => item.category != BeaconDiscoveryCategory.emergency)
            .toList();
    final details = <Widget>[
      _technicalDetail('BLE peripheral ID', device?.peripheralIds.join(', ')),
      _technicalDetail('MAC address', _service.mac ?? _macController.text),
      _technicalDetail(
        'Manufacturer / type',
        [
          if (device?.manufacturer != null) device!.manufacturer!,
          if (device?.deviceType != null) device!.deviceType!,
        ].join(' · '),
      ),
      _technicalDetail('SOS UUID', uuid),
      if (major != null) _technicalDetail('Major', major.toString()),
      if (minor != null) _technicalDetail('Minor', minor.toString()),
      if (device != null) _technicalDetail('RSSI', '${device.rssi} dBm'),
      _technicalDetail(
        'Advertisement type',
        device?.advertisementTypes.join(', '),
      ),
      _technicalDetail(
        'Manufacturer data',
        [
          if (device?.manufacturerCompanyId != null)
            'Company ID ${device!.manufacturerCompanyId}',
          if (device?.manufacturerDataLength != null)
            '${device!.manufacturerDataLength} bytes',
        ].join(' · '),
      ),
      _technicalDetail('Service data keys', device?.serviceDataKeys.join(', ')),
      _technicalDetail('Registration state', _registrationState),
      _technicalDetail('Diagnostic status', _service.status.value),
      _technicalDetail('Diagnostic detail', error),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final detail in details) detail,
        if (otherDevices.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Other Bluetooth devices (${otherDevices.length})'),
            children: otherDevices
                .map(_buildOtherDeviceTile)
                .toList(growable: false),
          ),
        if (details.every((detail) => detail is SizedBox))
          const Text('Technical details are not available yet.'),
      ],
    );
  }

  Widget _buildRegisteredBeacon() => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.verified_user_outlined, color: _colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Emergency beacon registered',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: _colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _service.mac ?? 'Beacon identity verified',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: _colorScheme.primary,
                ),
                onPressed: _changeBeacon,
                icon: const Icon(Icons.sync_alt),
                label: const Text('Change Beacon'),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  foregroundColor: _colorScheme.error,
                ),
                onPressed: _removeBeacon,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove Beacon'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _buildChangeNotice() => Card(
    color: _colorScheme.surfaceContainerLow,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Your current beacon stays registered until a replacement is verified.',
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: _cancelConfirmation,
              child: const Text('Cancel change'),
            ),
          ),
        ],
      ),
    ),
  );

  List<Widget> _buildRegistrationOptions() => [
    if (_isChangingBeacon && _service.selectedUuid != null)
      _buildChangeNotice(),
    _optionCard(
      number: '1',
      title: 'Find Nearby Beacon',
      description:
          'Search nearby and select the emergency beacon you want to register.',
      icon: Icons.bluetooth_searching,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              backgroundColor: _colorScheme.primary,
              foregroundColor: _colorScheme.onPrimary,
            ),
            onPressed: _saving ? null : _toggleScan,
            icon: Icon(
              _service.isScanning && _service.isRegistrationMode
                  ? Icons.stop_circle_outlined
                  : Icons.search,
            ),
            label: Text(
              _service.isScanning && _service.isRegistrationMode
                  ? 'Stop searching'
                  : 'Find nearby beacon',
            ),
          ),
          if (_service.isScanning && _service.isRegistrationMode) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              color: _colorScheme.primary,
              backgroundColor: _colorScheme.surfaceContainerHighest,
            ),
          ],
          _buildNearbyDevices(),
          ValueListenableBuilder<String>(
            valueListenable: _service.status,
            builder: (_, status, _) {
              if (status.isEmpty ||
                  status == 'Scanning nearby Bluetooth devices.' ||
                  _service.isPairing ||
                  _service.registrationError.value != null ||
                  _actionError != null ||
                  (_service.selectedUuid != null && !_isChangingBeacon)) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(status),
                    if (status.toLowerCase().contains('permission') ||
                        status.contains('Allow'))
                      TextButton.icon(
                        onPressed: () async {
                          final opened = await openAppSettings();
                          if (!opened) {
                            _showMessage(
                              'Unable to open app permission settings.',
                            );
                          }
                        },
                        icon: const Icon(Icons.settings_outlined),
                        label: const Text('Open app permissions'),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    ),
    _optionCard(
      number: '2',
      title: 'Scan QR Code',
      description: 'Scan the QR code printed beside the MAC address.',
      icon: Icons.qr_code_scanner,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          foregroundColor: _colorScheme.primary,
        ),
        onPressed: _saving ? null : _scanQrCode,
        icon: const Icon(Icons.qr_code_scanner),
        label: const Text('Scan QR code'),
      ),
    ),
    _optionCard(
      number: '3',
      title: 'Enter MAC Address',
      description: 'Type the address engraved on the back of your beacon.',
      icon: Icons.keyboard_alt_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _macController,
            decoration: InputDecoration(
              labelText: 'Beacon MAC address',
              hintText: 'AA:BB:CC:DD:EE:FF',
              helperText: 'Colons, hyphens, or no separators are accepted.',
              errorText: _macError,
              border: const OutlineInputBorder(),
            ),
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            enabled: !_saving,
            onChanged: (value) {
              setState(() {
                _macError =
                    value.trim().isEmpty ||
                            IBeaconFrame.normalizeMac(value) != null
                        ? null
                        : 'Enter a valid MAC address, such as AA:BB:CC:DD:EE:FF.';
              });
            },
          ),
          const SizedBox(height: 12),
          FilledButton.tonal(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              foregroundColor: _colorScheme.primary,
            ),
            onPressed:
                _saving ||
                        IBeaconFrame.normalizeMac(_macController.text) == null
                    ? null
                    : () => _beginRegistration(_macController.text),
            child: const Text('Continue'),
          ),
        ],
      ),
    ),
  ];

  Widget _buildDeliveryStatus() => ValueListenableBuilder<String>(
    valueListenable: _service.deliveryStatus,
    builder:
        (_, value, _) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.send_outlined, color: _colorScheme.primary),
          title: const Text('Emergency delivery status'),
          subtitle: Text(value),
        ),
  );

  Widget _buildTechnicalDetailsControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextButton.icon(
        onPressed: () {
          setState(() => _showTechnicalDetails = !_showTechnicalDetails);
        },
        icon: Icon(
          _showTechnicalDetails ? Icons.expand_less : Icons.expand_more,
        ),
        label: Text(
          _showTechnicalDetails
              ? 'Hide technical details'
              : 'Show full technical details',
        ),
        style: TextButton.styleFrom(
          foregroundColor: _colorScheme.primary,
          minimumSize: const Size.fromHeight(48),
        ),
      ),
      if (_showTechnicalDetails)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _buildTechnicalDetails(),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final scheme = _colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Theme(
      data: Theme.of(context).copyWith(colorScheme: scheme),
      child: Scaffold(
        backgroundColor: scheme.surface,
        appBar: AppBar(
          title: const Text('Register Emergency Beacon'),
          backgroundColor: isDark ? scheme.surfaceContainer : _complexusNavy,
          foregroundColor: isDark ? scheme.onSurface : Colors.white,
        ),
        body: ValueListenableBuilder<String?>(
          valueListenable: _service.selectedBeacon,
          builder: (_, selectedUuid, _) {
            final showRegisteredBeacon =
                selectedUuid != null && !_isChangingBeacon;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Choose how to identify your beacon.',
                        style: Theme.of(
                          context,
                        ).textTheme.titleMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: _showHelp,
                      tooltip: 'How to find your MAC address',
                      icon: Icon(Icons.info_outline, color: scheme.primary),
                      iconSize: 28,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _buildRegistrationState(),
                if (showRegisteredBeacon)
                  _buildRegisteredBeacon()
                else
                  ..._buildRegistrationOptions(),
                _buildDeliveryStatus(),
                _buildTechnicalDetailsControls(),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _BeaconQrScreen extends StatefulWidget {
  const _BeaconQrScreen();

  @override
  State<_BeaconQrScreen> createState() => _BeaconQrScreenState();
}

class _BeaconQrScreenState extends State<_BeaconQrScreen> {
  final MobileScannerController _controller = MobileScannerController();
  bool _finished = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan MAC Address QR Code')),
    body: MobileScanner(
      controller: _controller,
      onDetect: (capture) {
        if (_finished) return;
        for (final barcode in capture.barcodes) {
          final raw = barcode.rawValue;
          if (raw == null || normalizeBeaconQrValue(raw) == null) continue;
          _finished = true;
          Navigator.pop(context, raw);
          return;
        }
      },
      errorBuilder:
          (_, _) => const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Camera unavailable. Check camera access or enter the MAC address manually.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
    ),
  );
}
