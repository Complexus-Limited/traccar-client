import 'ibeacon.dart';

bool matchesRegisteredNativeSos({
  required String? eventUuid,
  required String? eventMac,
  required String? registeredUuid,
  required String? registeredMac,
}) {
  final uuid = IBeaconFrame.normalizeUuid(eventUuid ?? '');
  final mac = IBeaconFrame.normalizeMac(eventMac ?? '');
  return uuid != null &&
      mac != null &&
      uuid == IBeaconFrame.normalizeUuid(registeredUuid ?? '') &&
      mac == IBeaconFrame.normalizeMac(registeredMac ?? '');
}

Future<bool> persistNativeSosBeforeAcknowledge({
  required Future<bool> Function() persist,
  required Future<bool> Function() acknowledge,
}) async {
  if (!await persist()) return false;
  return acknowledge();
}
