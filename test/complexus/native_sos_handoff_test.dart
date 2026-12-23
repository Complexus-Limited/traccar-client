import 'package:flutter_test/flutter_test.dart';
import 'package:traccar_client/complexus/native_sos_handoff.dart';

void main() {
  test('native event is acknowledged only after durable Flutter import', () async {
    final calls = <String>[];
    var durable = false;

    final imported = await persistNativeSosBeforeAcknowledge(
      persist: () async {
        calls.add('persist');
        durable = true;
        return true;
      },
      acknowledge: () async {
        expect(durable, isTrue);
        calls.add('acknowledge');
        return true;
      },
    );

    expect(imported, isTrue);
    expect(calls, ['persist', 'acknowledge']);
  });

  test('failed import remains available for resume replay', () async {
    var acknowledgements = 0;
    var persistenceAttempts = 0;

    final firstAttempt = await persistNativeSosBeforeAcknowledge(
      persist: () async {
        persistenceAttempts++;
        return false;
      },
      acknowledge: () async {
        acknowledgements++;
        return true;
      },
    );
    final replayAttempt = await persistNativeSosBeforeAcknowledge(
      persist: () async {
        persistenceAttempts++;
        return true;
      },
      acknowledge: () async {
        acknowledgements++;
        return true;
      },
    );

    expect(firstAttempt, isFalse);
    expect(replayAttempt, isTrue);
    expect(persistenceAttempts, 2);
    expect(acknowledgements, 1);
  });

  test('legacy native events validate against the saved registration MAC', () {
    expect(
      matchesRegisteredNativeSos(
        eventUuid: '00010203-0405-0607-0809-0A0B0C0D0E0F',
        eventMac: 'c3:00:00:9a:b1:a7',
        registeredUuid: '000102030405060708090A0B0C0D0E0F',
        registeredMac: 'C3:00:00:9A:B1:A7',
      ),
      isTrue,
    );
    expect(
      matchesRegisteredNativeSos(
        eventUuid: '00010203-0405-0607-0809-0A0B0C0D0E0F',
        eventMac: 'C3:00:00:9A:B1:A8',
        registeredUuid: '00010203-0405-0607-0809-0A0B0C0D0E0F',
        registeredMac: 'C3:00:00:9A:B1:A7',
      ),
      isFalse,
    );
  });
}
