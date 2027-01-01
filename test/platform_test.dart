import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/kasseneck_api.dart';
import 'package:kasseneck_api/pos.dart' show KasseneckItem, KasseneckReceipt, KeckPaymentInput, KeckPaymentMethod, VatRate;

/// Fahrtplattform am Beleg (Server 2027-01, npm 1.65.0): `platform` nennt, woher die Fahrt kam, `payments` wie bezahlt
/// wurde. Welche Werte und Zahlarten erlaubt sind, entscheidet allein der Server.
const _bar = [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: 1840)];

List<KasseneckItem> _fahrt() => [KasseneckItem(name: 'Fahrt', quantity: 1, priceCents: 1840, vat: VatRate.vat10)];

List<Map<String, dynamic>> _faelle(String datei) =>
    ((jsonDecode(File('test/fixtures/vertrag/v3/antworten/$datei.json').readAsStringSync()) as Map)['cases'] as List).cast<Map<String, dynamic>>();

Future<Map<String, dynamic>> _gesendet(Future<Object?> Function(KasseneckApi api) ruf) async {
  Map<String, dynamic>? params;
  final api = KasseneckApi(
    apiKey: 'kr_test_x',
    cashregisterToken: base64Encode(utf8.encode('KECK-1:secret')),
    httpClient: MockClient((r) async {
      params = (jsonDecode(r.body) as Map<String, dynamic>)['params'] as Map<String, dynamic>;
      return http.Response(jsonEncode({'status': 'error', 'code': 'server_error', 'message': 'Probe'}), 200, headers: {'content-type': 'application/json'});
    }),
  );
  try {
    await ruf(api);
  } on KasseneckApiError {
    // Die Attrappe antwortet immer mit einem Fehler; hier zaehlt nur, was hinausging.
  }
  return params!;
}

void main() {
  test('platform geht neben der Zahlung hinaus, an beiden Verkaufsaufrufen', () async {
    for (final p in [
      await _gesendet((api) => api.sellReceipt(payments: _bar, items: _fahrt(), platform: 'uber')),
      await _gesendet((api) => api.sellReceiptWithVouchers(payments: _bar, items: _fahrt(), platform: 'uber')),
    ]) {
      expect(p['platform'], 'uber');
      expect(p['payments'], [{'method': 'cash', 'amountCents': 1840}]);
    }
  });

  test('ohne platform ist der Rumpf wie bisher, der Schluessel fehlt', () async {
    final ohne = await _gesendet((api) => api.sellReceipt(payments: _bar, items: _fahrt()));
    expect(ohne.containsKey('platform'), isFalse);
    final mit = await _gesendet((api) => api.sellReceipt(payments: _bar, items: _fahrt(), platform: 'bolt'));
    expect(mit.remove('platform'), 'bolt');
    expect(mit, ohne);
  });

  test('leerer Text wirft vor dem Senden; einen unbekannten Wert prueft der Server', () async {
    for (final leer in ['', '  ']) {
      await expectLater(_gesendet((api) => api.sellReceipt(payments: _bar, items: _fahrt(), platform: leer)),
          throwsA(isA<KasseneckValidationError>().having((e) => e.toString(), 'Text', contains('platform'))));
    }
    final p = await _gesendet((api) => api.sellReceipt(payments: _bar, items: _fahrt(), platform: 'neue_plattform'));
    expect(p['platform'], 'neue_plattform');
  });

  group('am Beleg', () {
    KasseneckReceipt lies(Map<String, dynamic> j) => KasseneckReceipt.fromJson(j);

    test('Verkauf und Storno aus dem Vertrag tragen die Plattform, auch nach Speichern und Lesen', () {
      final dateien = <String>{};
      for (final datei in ['belege', 'kasse-belege', 'storno']) {
        for (final f in _faelle(datei)) {
          final daten = (f['response'] as Map)['data'];
          final beleg = daten is Map ? daten['receipt'] : null;
          if (beleg is! Map || beleg['platform'] == null) continue;
          dateien.add(datei);
          final gelesen = lies((daten as Map).cast<String, dynamic>());
          expect(gelesen.platform, beleg['platform'], reason: '$datei/${f['name']}');
          final wieder = lies((jsonDecode(jsonEncode(gelesen.toJson())) as Map).cast<String, dynamic>());
          expect(wieder.platform, beleg['platform'], reason: '$datei/${f['name']} gespeichert');
        }
      }
      expect(dateien, {'belege', 'kasse-belege', 'storno'});
    });

    test('unbekannter Wert bleibt lesbar; leer, null oder kein Text ist keine Angabe', () {
      final daten = ((_faelle('belege').firstWhere((f) => f['name'] == 'sale_with_platform')['response'] as Map)['data'] as Map).cast<String, dynamic>();
      KasseneckReceipt mit(Object? wert) => lies({...daten, 'receipt': {...daten['receipt'] as Map, 'platform': wert}});
      expect(mit('neue_plattform').platform, 'neue_plattform');
      for (final wert in ['', null, 7]) {
        expect(mit(wert).platform, isNull);
        expect((mit(wert).toJson()['receipt'] as Map).containsKey('platform'), isFalse);
      }
    });
  });

  test('Werte und Codes', () {
    expect(ridePlatforms, ['uber', 'bolt', 'freenow']);
    for (final code in ['invalid_platform', 'platform_not_allowed', 'platform_payment_method_conflict']) {
      expect(isReceiptErrorCode(code), isTrue, reason: code);
    }
  });
}
