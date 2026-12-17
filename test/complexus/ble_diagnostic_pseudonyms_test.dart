import 'package:flutter_test/flutter_test.dart';
import 'package:traccar_client/complexus/ble_diagnostic_pseudonyms.dart';

void main() {
  test('aliases remain stable and reset for a new capture', () {
    final pseudonyms = BleDiagnosticPseudonyms();

    expect(pseudonyms.aliasFor('peripheral-a'), 'P1');
    expect(pseudonyms.aliasFor('peripheral-b'), 'P2');
    expect(pseudonyms.aliasFor('peripheral-a'), 'P1');

    pseudonyms.reset();

    expect(pseudonyms.aliasFor('peripheral-c'), 'P1');
  });
}
