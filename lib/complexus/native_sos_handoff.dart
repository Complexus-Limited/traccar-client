import 'ibeacon.dart';

class SosHandoffSerial {
  Future<void> _tail = Future<void>.value();

  Future<bool> run(Future<bool> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }
}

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
  required bool deliveryRequired,
  required bool delivered,
  required Future<bool> Function() persist,
  required Future<bool> Function() acknowledge,
}) async {
  if (!await persist() || (deliveryRequired && !delivered)) return false;
  return acknowledge();
}
