import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/kasseneck_api.dart';
import 'package:kasseneck_api/models/kasseneck_receipt.dart';

import 'helpers/test_receipts.dart';

/// Wer den Beleg ausgestellt hat (`operator`): der Server friert Kennung und
/// Namen ein. Die Taxi-App trennt daran eigene Belege von denen der Kollegen.

Map<String, dynamic> _mit(Object? operator) {
  final j = buildReceipt().toJson();
  return {
    ...j,
    'receipt': {...(j['receipt'] as Map), 'operator': ?operator},
  };
}

void main() {
  test('Kennung und Name kommen vom Beleg und ueberstehen das Speichern', () {
    final r = KasseneckReceipt.fromJson(_mit({'uid': 'ru_kellner', 'name': 'Ben Kellner'}));
    expect((r.operator?.uid, r.operator?.name), ('ru_kellner', 'Ben Kellner'));
    final wieder = KasseneckReceipt.fromJson(r.toJson());
    expect((wieder.operator?.uid, wieder.operator?.name), ('ru_kellner', 'Ben Kellner'));
  });

  test('ohne Kennung bleibt der Name, Unbrauchbares ist kein Ausstellender', () {
    final r = KasseneckReceipt.fromJson(_mit({'name': 'Ben Kellner'}));
    expect((r.operator?.uid, r.operator?.name), (null, 'Ben Kellner'));
    expect(KasseneckReceipt.fromJson(_mit(null)).operator, isNull);
    expect(KasseneckReceipt.fromJson(_mit('Ben')).operator, isNull);
    expect(KasseneckReceipt.fromJson(_mit({'uid': 7})).operator, isNull);
  });

  test('ein Beleg ohne Ausstellenden wird gespeichert wie bisher', () {
    expect((buildReceipt().toJson()['receipt'] as Map).containsKey('operator'), isFalse);
  });

  test('der Typ ist ueber kasseneck_api.dart benennbar', () {
    const ReceiptOperator o = ReceiptOperator(uid: 'ru_chef', name: 'Anna Chef');
    expect(o.uid, 'ru_chef');
  });
}
