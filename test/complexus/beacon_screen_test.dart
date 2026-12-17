import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traccar_client/complexus/beacon_discovery.dart';
import 'package:traccar_client/complexus/beacon_screen.dart';
import 'package:traccar_client/complexus/beacon_service.dart';
import 'package:traccar_client/complexus/ibeacon.dart';

const _testMac = 'AA:BB:CC:DD:EE:FF';
const _testUuid = '00112233-4455-6677-8899-AABBCCDDEEFF';
const _testPeripheralId = 'test-peripheral-id';

void main() {
  test('normalizes MAC values scanned from beacon QR codes', () {
    expect(normalizeBeaconQrValue('MAC=aa-bb-cc-dd-ee-ff'), _testMac);
    expect(normalizeBeaconQrValue('aabbccddeeff'), _testMac);
    expect(normalizeBeaconQrValue('not a MAC address'), isNull);
  });

  testWidgets('nearby discovery selects a beacon and starts confirmation', (
    tester,
  ) async {
    final controller =
        _FakeBeaconRegistrationController()
          ..discoveryDevices.value = [_emergencyDevice()];
    await _pumpScreen(tester, controller);

    await tester.tap(find.text('Find nearby beacon'));
    await tester.pump();
    expect(controller.isScanning, isTrue);

    await tester.tap(find.text(_testMac));
    await tester.pump(const Duration(milliseconds: 100));

    expect(controller.registrationAttempts, [_testMac]);
    expect(find.text(_confirmationMessage), findsOneWidget);
    await _scrollTo(tester, _macFieldFinder(tester));
    expect(_macField(tester).controller!.text, _testMac);
  });

  testWidgets('QR scan normalizes the MAC and starts confirmation', (
    tester,
  ) async {
    final controller = _FakeBeaconRegistrationController();
    await _pumpScreen(
      tester,
      controller,
      qrScanner: (_) async => 'MAC=aa-bb-cc-dd-ee-ff',
    );

    await tester.tap(find.text('Scan QR code'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(controller.registrationAttempts, [_testMac]);
    expect(find.text(_confirmationMessage), findsOneWidget);
    await _scrollTo(tester, _macFieldFinder(tester));
    expect(_macField(tester).controller!.text, _testMac);
  });

  testWidgets('manual MAC input shows validation and accepts plain hex', (
    tester,
  ) async {
    final controller = _FakeBeaconRegistrationController();
    await _pumpScreen(tester, controller);

    await _scrollTo(tester, find.text('Enter MAC Address'));
    await tester.enterText(_macFieldFinder(tester), 'invalid');
    await tester.pump();
    expect(
      find.text('Enter a valid MAC address, such as AA:BB:CC:DD:EE:FF.'),
      findsOneWidget,
    );
    expect(controller.registrationAttempts, isEmpty);

    await tester.enterText(_macFieldFinder(tester), 'aabbccddeeff');
    await tester.pump();
    await _scrollTo(tester, find.text('Continue'));
    await tester.tap(find.text('Continue'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(controller.registrationAttempts, [_testMac]);
    expect(_macField(tester).controller!.text, _testMac);
    expect(controller.isPairing, isTrue);
  });

  testWidgets('help illustration and instructions open and close', (
    tester,
  ) async {
    await _pumpScreen(tester, _FakeBeaconRegistrationController());

    await tester.tap(find.byTooltip('How to find your MAC address'));
    await tester.pumpAndSettle();

    expect(find.text('Find your beacon MAC address'), findsOneWidget);
    expect(
      find.text(
        "Your beacon's MAC address is engraved on the back of the device. "
        'You can scan its QR code or enter the MAC address manually.',
      ),
      findsOneWidget,
    );
    expect(find.byType(Image), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Find your beacon MAC address'), findsNothing);
  });

  testWidgets('technical details are hidden by default and can be toggled', (
    tester,
  ) async {
    final controller =
        _FakeBeaconRegistrationController()
          ..mac = _testMac
          ..selectedUuid = _testUuid
          ..discoveryDevices.value = [_emergencyDevice()];
    await _pumpScreen(tester, controller);

    expect(find.text(_testUuid), findsNothing);
    expect(find.text(_testPeripheralId), findsNothing);
    expect(find.text('-48 dBm'), findsNothing);

    await _scrollDown(tester);
    await tester.tap(find.text('Show full technical details'));
    await tester.pump();
    expect(find.text('Hide technical details'), findsOneWidget);
    await _scrollDown(tester);

    expect(find.text(_testUuid), findsOneWidget);
    expect(find.text(_testPeripheralId), findsOneWidget);
    expect(find.text('-48 dBm'), findsOneWidget);
    expect(find.text('B10 INFO (service data)'), findsOneWidget);

    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Hide technical details'));
    await tester.pump();
    expect(find.text(_testUuid), findsNothing);
  });

  testWidgets('confirmation success and failure use clear user messages', (
    tester,
  ) async {
    final controller = _FakeBeaconRegistrationController();
    await _pumpScreen(tester, controller);

    await _scrollTo(tester, find.text('Enter MAC Address'));
    await tester.enterText(_macFieldFinder(tester), _testMac);
    await _scrollTo(tester, find.text('Continue'));
    await tester.tap(find.text('Continue'));
    await tester.pump(const Duration(milliseconds: 100));
    await _scrollUp(tester);
    expect(find.text(_confirmationMessage), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    controller.completeSuccessfully();
    await tester.pump();
    expect(find.text('Beacon registered successfully.'), findsOneWidget);
    expect(find.text(_testUuid), findsNothing);

    controller.failRegistration();
    await tester.pump();
    expect(
      find.text('Unable to confirm your beacon. Please try again.'),
      findsOneWidget,
    );
    expect(find.text(_testUuid), findsNothing);
  });

  testWidgets('successful registration closes discovery but keeps monitoring', (
    tester,
  ) async {
    final controller =
        _FakeBeaconRegistrationController()
          ..discoveryDevices.value = [_emergencyDevice(), _unknownDevice()];
    await _pumpScreen(tester, controller);

    await tester.tap(find.text('Find nearby beacon'));
    await tester.pump();
    await tester.tap(find.text(_testMac));
    await tester.pump(const Duration(milliseconds: 100));
    controller.completeSuccessfully();
    await tester.pump();

    expect(find.text('Emergency beacon registered'), findsOneWidget);
    expect(find.text(_testMac), findsOneWidget);
    expect(find.text('Find nearby beacon'), findsNothing);
    expect(find.text('Emergency beacons'), findsNothing);
    expect(controller.isRegistrationMode, isFalse);
    expect(controller.isScanning, isTrue);
    expect(controller.stopScanCalls, 0);
  });

  testWidgets('registered beacon supports change and remove actions', (
    tester,
  ) async {
    final controller = _FakeBeaconRegistrationController();
    await _pumpScreen(tester, controller);
    controller.completeSuccessfully();
    await tester.pump();

    await tester.tap(find.text('Change Beacon'));
    await tester.pump();
    expect(find.text('Find Nearby Beacon'), findsOneWidget);
    expect(
      find.text(
        'Your current beacon stays registered until a replacement is verified.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Find nearby beacon'));
    await tester.pump();
    expect(controller.isRegistrationMode, isTrue);
    await tester.tap(find.text('Cancel change'));
    await tester.pump();
    expect(controller.isRegistrationMode, isFalse);
    expect(controller.isScanning, isTrue);

    await tester.tap(find.text('Remove Beacon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pump();

    expect(controller.selectedUuid, isNull);
    expect(controller.isScanning, isFalse);
    expect(find.text('Emergency beacon registered'), findsNothing);
    expect(find.text('Find Nearby Beacon'), findsOneWidget);
  });

  testWidgets('other Bluetooth devices are only under technical details', (
    tester,
  ) async {
    final controller =
        _FakeBeaconRegistrationController()
          ..discoveryDevices.value = [_unknownDevice()];
    await _pumpScreen(tester, controller);

    await tester.tap(find.text('Find nearby beacon'));
    await tester.pump();
    expect(find.text('Test accessory'), findsNothing);
    expect(find.textContaining('Other Bluetooth devices'), findsNothing);

    await _scrollDown(tester);
    await tester.tap(find.text('Show full technical details'));
    await tester.pump();
    final otherDevices = find.text('Other Bluetooth devices (1)');
    expect(otherDevices, findsOneWidget);
    await tester.ensureVisible(otherDevices);
    await tester.pump();
    await tester.tap(otherDevices);
    await tester.pump();
    expect(find.text('Test accessory'), findsOneWidget);
    expect(find.text('-42 dBm'), findsOneWidget);
  });

  testWidgets('success and error colors remain legible in both themes', (
    tester,
  ) async {
    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final controller =
          _FakeBeaconRegistrationController()
            ..isPairing = true
            ..isRegistrationMode = true
            ..isRegistrationDeviceVerified = true
            ..registrationPrompt.value = _confirmationMessage;
      await _pumpScreen(tester, controller, themeMode: mode);

      var scheme = Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
      expect(
        _contrastRatio(scheme.primary, scheme.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(scheme.onPrimary, scheme.primary),
        greaterThanOrEqualTo(4.5),
      );

      controller.completeSuccessfully();
      await tester.pump();
      expect(find.text('Emergency beacon registered'), findsOneWidget);
      expect(find.text('Beacon registered successfully.'), findsOneWidget);
      scheme = Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
      final successText = tester.widget<Text>(
        find.text('Beacon registered successfully.'),
      );
      expect(successText.style?.color, scheme.onTertiaryContainer);
      expect(
        _contrastRatio(scheme.onTertiaryContainer, scheme.tertiaryContainer),
        greaterThanOrEqualTo(4.5),
      );

      controller.failRegistration();
      await tester.pump();
      expect(
        find.text('Unable to confirm your beacon. Please try again.'),
        findsOneWidget,
      );
      scheme = Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
      final errorText = tester.widget<Text>(
        find.text('Unable to confirm your beacon. Please try again.'),
      );
      expect(errorText.style?.color, scheme.onErrorContainer);
      expect(
        _contrastRatio(scheme.onErrorContainer, scheme.errorContainer),
        greaterThanOrEqualTo(4.5),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    250,
    scrollable: find.byType(Scrollable).first,
    maxScrolls: 10,
  );
  await tester.ensureVisible(finder);
  await tester.pump();
}

Future<void> _scrollDown(WidgetTester tester) async {
  for (var index = 0; index < 4; index++) {
    await tester.drag(find.byType(ListView).first, const Offset(0, -400));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _scrollUp(WidgetTester tester) async {
  for (var index = 0; index < 4; index++) {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

const _confirmationMessage =
    'Press the emergency button on your beacon to complete registration.';

Future<void> _pumpScreen(
  WidgetTester tester,
  _FakeBeaconRegistrationController controller, {
  BeaconQrScanner? qrScanner,
  ThemeMode themeMode = ThemeMode.light,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF007BBA)),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF007BBA),
          brightness: Brightness.dark,
        ),
      ),
      themeMode: themeMode,
      home: EmergencyBeaconScreen(controller: controller, qrScanner: qrScanner),
    ),
  );
  await tester.pump();
}

TextField _macField(WidgetTester tester) =>
    tester.widget<TextField>(_macFieldFinder(tester));

Finder _macFieldFinder(WidgetTester tester) => find.byWidgetPredicate(
  (widget) =>
      widget is TextField &&
      widget.decoration?.labelText == 'Beacon MAC address',
);

BeaconDiscoveryDevice _emergencyDevice() => BeaconDiscoveryDevice(
  key: 'mac:$_testMac',
  peripheralIds: {_testPeripheralId},
  name: 'Minew',
  rssi: -48,
  sortRssi: -48,
  lastSeen: DateTime(2026, 12, 17),
  firstSeen: DateTime(2026, 12, 17),
  category: BeaconDiscoveryCategory.emergency,
  registered: false,
  manufacturer: 'Minew',
  deviceType: 'B10 emergency beacon',
  mac: _testMac,
  uuid: _testUuid,
  major: 12,
  minor: 34,
  advertisementTypes: ['B10 INFO (service data)'],
  serviceDataKeys: ['ffe1', 'a5fd'],
  manufacturerDataLength: 25,
  manufacturerCompanyId: '0x004C',
);

BeaconDiscoveryDevice _unknownDevice() => BeaconDiscoveryDevice(
  key: 'peripheral:test-unknown',
  peripheralIds: {'test-unknown-id'},
  name: 'Test accessory',
  rssi: -42,
  sortRssi: -42,
  lastSeen: DateTime(2026, 12, 17),
  firstSeen: DateTime(2026, 12, 17),
  category: BeaconDiscoveryCategory.unknown,
  registered: false,
);

double _contrastRatio(Color foreground, Color background) {
  final first = foreground.computeLuminance();
  final second = background.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
}

class _FakeBeaconRegistrationController
    implements BeaconRegistrationController {
  @override
  final ValueNotifier<List<BeaconDiscoveryDevice>> discoveryDevices =
      ValueNotifier<List<BeaconDiscoveryDevice>>([]);
  @override
  final ValueNotifier<String?> selectedBeacon = ValueNotifier(null);
  @override
  final ValueNotifier<String> status = ValueNotifier('Ready');
  @override
  final ValueNotifier<String> deliveryStatus = ValueNotifier(
    'No emergency recorded.',
  );
  @override
  final ValueNotifier<String?> registrationPrompt = ValueNotifier(null);
  @override
  final ValueNotifier<String?> registrationError = ValueNotifier(null);

  @override
  String? selectedUuid;
  @override
  String? mac;
  @override
  BeaconRegistrationRecord? registrationRecord;
  @override
  bool isScanning = false;
  @override
  bool isRegistrationMode = false;
  @override
  bool isPairing = false;
  @override
  bool isRegistrationDeviceVerified = false;
  int stopScanCalls = 0;

  final List<String> registrationAttempts = [];

  @override
  Future<void> startRegistrationScan() async {
    isScanning = true;
    isRegistrationMode = true;
    status.value = 'Scanning nearby Bluetooth devices.';
    registrationPrompt.value = null;
    registrationError.value = null;
  }

  @override
  Future<void> stopRegistrationScan() async {
    stopScanCalls++;
    isRegistrationMode = false;
    isPairing = false;
    isScanning = selectedUuid != null;
    registrationPrompt.value = null;
    registrationError.value = null;
  }

  @override
  Future<void> beginBeaconRegistration(String value) async {
    final normalized = IBeaconFrame.normalizeMac(value);
    if (normalized == null) {
      throw const FormatException('Invalid MAC address.');
    }
    registrationAttempts.add(normalized);
    mac = normalized;
    isScanning = true;
    isRegistrationMode = true;
    isPairing = true;
    isRegistrationDeviceVerified = true;
    registrationError.value = null;
    registrationPrompt.value = _confirmationMessage;
  }

  @override
  void cancelBeaconRegistration() {
    isPairing = false;
    isRegistrationDeviceVerified = false;
    registrationPrompt.value = null;
  }

  void completeSuccessfully() {
    isPairing = false;
    isRegistrationDeviceVerified = false;
    isRegistrationMode = false;
    isScanning = true;
    selectedUuid = _testUuid;
    selectedBeacon.value = _testUuid;
    registrationRecord = const BeaconRegistrationRecord(
      uuid: _testUuid,
      mac: _testMac,
      major: 12,
      minor: 34,
    );
    registrationPrompt.value = 'Beacon registered successfully.';
  }

  void failRegistration() {
    isPairing = false;
    isRegistrationDeviceVerified = false;
    registrationPrompt.value = null;
    registrationError.value = 'Test-only diagnostic failure.';
  }

  @override
  Future<void> removeBeacon() async {
    selectedUuid = null;
    selectedBeacon.value = null;
    registrationRecord = null;
    mac = null;
    registrationPrompt.value = null;
    registrationError.value = null;
    isRegistrationMode = false;
    isScanning = false;
  }
}
