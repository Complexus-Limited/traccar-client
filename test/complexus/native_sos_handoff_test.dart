import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:traccar_client/complexus/native_sos_handoff.dart';

void main() {
  test('native event is acknowledged only after durable Flutter import', () async {
    final calls = <String>[];
    var durable = false;

    final imported = await persistNativeSosBeforeAcknowledge(
      deliveryRequired: true,
      delivered: true,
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
      deliveryRequired: true,
      delivered: true,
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
      deliveryRequired: true,
      delivered: true,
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

  test('concurrent replay waits for failed persistence before acknowledging', () async {
    final serial = SosHandoffSerial();
    final firstWrite = Completer<bool>();
    var durable = false;
    var acknowledgements = 0;

    Future<bool> attempt(Future<bool> Function() persist) => serial.run(
      () => persistNativeSosBeforeAcknowledge(
        deliveryRequired: true,
        delivered: true,
        persist: persist,
        acknowledge: () async {
          expect(durable, isTrue);
          acknowledgements++;
          return true;
        },
      ),
    );

    final first = attempt(() => firstWrite.future);
    final second = attempt(() async {
      durable = true;
      return true;
    });
    await Future<void>.delayed(Duration.zero);
    expect(durable, isFalse);
    firstWrite.complete(false);
    expect(await first, isFalse);
    expect(await second, isTrue);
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

  test('imported but undelivered native events are not acknowledged', () async {
    var acknowledgements = 0;
    final acknowledged = await persistNativeSosBeforeAcknowledge(
      deliveryRequired: true,
      delivered: false,
      persist: () async => true,
      acknowledge: () async {
        acknowledgements++;
        return true;
      },
    );

    expect(acknowledged, isFalse);
    expect(acknowledgements, 0);
  });

  test('legacy event is acknowledged after durable Dart import', () async {
    var acknowledgements = 0;
    final acknowledged = await persistNativeSosBeforeAcknowledge(
      deliveryRequired: false,
      delivered: false,
      persist: () async => true,
      acknowledge: () async {
        acknowledgements++;
        return true;
      },
    );

    expect(acknowledged, isTrue);
    expect(acknowledgements, 1);
  });
}
