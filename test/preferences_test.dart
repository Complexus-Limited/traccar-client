import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:traccar_client/complexus/ibeacon.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:traccar_client/preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'uses the Complexus reporting URL by default and preserves edits',
    () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      await Preferences.init();

      expect(
        Preferences.instance.getString(Preferences.url),
        Preferences.defaultServerUrl,
      );
      expect(Preferences.buildConfig().serverUrl, Preferences.defaultServerUrl);

      const savedServer = 'https://customer.example/traccar';
      await Preferences.instance.setString(Preferences.url, savedServer);
      await Preferences.init();

      expect(Preferences.instance.getString(Preferences.url), savedServer);

      final registration = BeaconRegistrationRecord(
        uuid: '00112233-4455-6677-8899-AABBCCDDEEFF',
        mac: 'AA:BB:CC:DD:EE:FF',
        major: 12,
        minor: 34,
      );
      await Preferences.instance.setString(
        Preferences.beaconRegistration,
        jsonEncode(registration.toJson()),
      );
      final restored = BeaconRegistrationRecord.fromJson(
        jsonDecode(
              Preferences.instance.getString(Preferences.beaconRegistration)!,
            )
            as Map<String, dynamic>,
      );
      expect(restored.mac, registration.mac);
      expect(restored.uuid, registration.uuid);
      expect(restored.verifiedIdentity, isTrue);
    },
  );
}
