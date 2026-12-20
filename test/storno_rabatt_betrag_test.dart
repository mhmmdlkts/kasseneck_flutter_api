import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/pos.dart';
import 'package:kasseneck_api/register.dart';

/// Storno, Server 2026-12: anteiliger Rabatt (`prorateDiscount`), Teilerstattung ueber einen Betrag
/// (`itemAmountsCents`) und Storno vom Papier (`manualReceipt`). Die Rechenfaelle des Rabatts teilen sich Backend,
/// npm-Paket und dieses Paket (`cancellation-discount-cases.json`); die Anfragen und Antworten beider Kanaele prueft
/// receipt_v3_test.dart gegen `v3/antworten/storno.json`.
final _faelle = (jsonDecode(File('test/fixtures/vertrag/cancellation-discount-cases.json').readAsStringSync())['cases'] as List)
    .cast<Map<String, dynamic>>();

const _jetzt = 1800000000000;

/// Beleg mit den Zeilen `[Name, Menge, Cent, Satz, Art]` und fertigen Stornos.
KasseneckReceipt _beleg(List zeilen, [List stornos = const []]) => KasseneckReceipt.fromJson({
      'receipt': {
        'qr': 'QR', 'sig': 'SIG', 'certificateSerialNumber': 'C', 'signaturePreviousReceipt': 'P',
        'turnoverCounterAES256ICM': 'T', 'timeStamp': '2026-12-20T10:00:00', 'cashregisterId': 'kasse-1',
        'receiptType': 'standard', 'receiptId': 'kasse-1-ID-12', 'fullReceiptId': 'F', 'paymentMethod': 'cash',
        'items': [
          for (final z in zeilen.cast<List>())
            {'name': z[0], 'quantity': z[1], 'unitPriceCents': z[2], 'vatRate': z[3], if (z.length > 4) 'kind': z[4]},
        ],
        'cancellations': [for (final (i, items) in stornos.indexed) {'receiptId': 'S$i', 'at': 0, 'by': null, 'note': null, 'items': items}],
      },
    });

const _creme = [['Creme', 3, 1000, 20], ['Rabatt', 1, -600, 20, 'discount']];

({RegisterReceiptClient client, List<Map<String, dynamic>> params}) _client([Map<String, Object> daten = const {}]) {
  final params = <Map<String, dynamic>>[];
  final mock = MockClient((request) async {
    params.add((jsonDecode(request.body) as Map)['params'] as Map<String, dynamic>);
    return http.Response(
      jsonEncode({
        'status': 'success',
        'data': {
          'receipt': {
            'receiptId': 'KASSE1-ID-43', 'fullReceiptId': 'voll-43', 'receiptType': 'cancellation', 'cashregisterId': 'KASSE1',
            'timeStamp': '2026-12-20T10:15:00', 'paymentMethod': 'cash', 'qr': 'QR', 'sig': 'SIG', 'certificateSerialNumber': 'C',
            'signaturePreviousReceipt': 'P', 'turnoverCounterAES256ICM': 'T',
            'items': [{'name': 'Rabatt', 'quantity': 1, 'unitPriceCents': 200, 'vatRate': 20, 'kind': 'discount', 'partialRefundOf': 1}],
          },
          'cancellationOf': {'receiptId': 'KASSE1-ID-12', 'fullReceiptId': 'voll-12'},
          'remaining': [1],
          ...daten,
        },
      }),
      200,
      headers: {'content-type': 'application/json', 'kasseneck-api-version': 'v3'},
    );
  });
  final transport = RegisterTransport(idToken: () async => 'id-token-1', sessionId: () async => 'sess-1', cashregisterId: 'KASSE1', httpClient: mock);
  return (client: RegisterReceiptClient(transport), params: params);
}

void main() {
  group('Rabattanteil wie der Server', () {
    for (final fall in _faelle) {
      test(fall['name'] as String, () {
        final beleg = _beleg(fall['items'] as List, fall['cancellations'] as List);
        final wunsch = (fall['cancel'] as List?)?.cast<List>().map((p) => (index: p[0] as int, quantity: p[1] as int)).toList();
        final cents = proratedDiscountCents(beleg, items: wunsch, nowMs: _jetzt);
        final soll = (fall['discountCents'] as Map).cast<String, int>();
        expect(cents, [for (var i = 0; i < beleg.items.length; i++) soll['$i'] ?? 0]);
        expect(refundableAmountsCents(beleg, nowMs: _jetzt), fall['refundableAmountsCents']);
        final zurueck = cancellationRefund(beleg, items: wunsch, nowMs: _jetzt);
        expect(zurueck.totalCents, fall['refundCents']);
        expect(zurueck.lineCents.fold(0, (s, c) => s + c), fall['refundCents']);
      });
    }

    test('ohne Rabattzeile ueberall 0; ein Betrag im selben Aufruf mindert die offene Ware', () {
      expect(proratedDiscountCents(_beleg(const [['Creme', 3, 1000, 20]])), [0]);
      final beleg = _beleg(const [['Schnitt', 1, 1000, 20], ['Farbe', 1, 1000, 20], ['Rabatt', 1, -1000, 20, 'discount']]);
      expect(proratedDiscountCents(beleg, items: [(index: 1, quantity: 1)], itemAmountsCents: {0: 800}), [0, 0, 833]);
    });

    test('eine frische Reservierung zaehlt, eine liegengebliebene nicht', () {
      final beleg = _beleg(_creme)
        ..cancellations = [
          {'pending': true, 'at': _jetzt, 'items': [{'index': 0, 'quantity': 1}, {'index': 1, 'quantity': 0, 'discountCents': 200}]},
        ];
      expect(proratedDiscountCents(beleg, nowMs: _jetzt), [0, 400]);
      expect(proratedDiscountCents(beleg, nowMs: _jetzt + 10 * cancellationReservationMs), [0, 600]);
    });

    test('gebrochene Menge im Original: lieber ein Fehler als ein falscher Anteil', () {
      final beleg = _beleg(const [['Wurst', 0.5, 2000, 10], ['Rabatt', 1, -100, 10, 'discount']]);
      expect(() => proratedDiscountCents(beleg), throwsA(isA<KasseneckValidationError>()));
      expect(() => refundableAmountsCents(beleg), throwsA(isA<KasseneckValidationError>()));
      expect(() => cancellationRefund(beleg), throwsA(isA<KasseneckValidationError>()));
    });
  });

  group('Teilerstattung', () {
    test('Restmenge: der Betrag nimmt keine Menge, mit dem letzten Cent ist die Position zu', () {
      List<Map> e(List<Map> items) => items;
      const zeile = [['Behandlung', 1, 5000, 20]];
      expect(remainingQuantities(_beleg(zeile, [e([{'index': 0, 'quantity': 0, 'amountCents': 3510}])])), [1]);
      expect(remainingQuantities(_beleg(zeile, [e([{'index': 0, 'quantity': 0, 'amountCents': 3510}]), e([{'index': 0, 'quantity': 0, 'amountCents': 1490}])])), [0]);
      expect(remainingQuantities(_beleg(zeile, [e([{'index': 0, 'quantity': 0, 'amountCents': 3510}]), e([{'index': 0, 'quantity': 1, 'alreadyRefundedCents': 3510}])])), [0]);
    });

    test('Summe: die Menge bringt nur noch den offenen Wert, Betrag und Trinkgeld zaehlen dazu', () {
      final beleg = _beleg(const [['Behandlung', 2, 5000, 20], ['Creme', 1, 1000, 20], ['Trinkgeld', 1, 300, 0, 'tip']], const [[{'index': 0, 'quantity': 0, 'amountCents': 3510}]]);
      final ganz = cancellationRefund(beleg);
      expect(ganz.lineCents, [6490, 1000, 300]);
      expect(ganz.totalCents, 7790);
      final teil = cancellationRefund(beleg, items: [(index: 0, quantity: 1)], itemAmountsCents: {1: 250});
      expect(teil.lineCents, [3245, 250, 0]);
      expect(teil.totalCents, 3495);
    });

    test('erstattbar: nie Trinkgeld, Pfand, Gutscheinzeile oder Rechnungszahlung; ein aufgebrauchter Satz ist zu', () {
      expect(
          refundableAmountsCents(_beleg(const [
            ['Essen', 2, 1000, 10], ['Pfand', 2, 25, 20, 'deposit'], ['Trinkgeld', 1, 300, 0, 'tip'],
            ['Gutschein', 1, 5000, 0, 'voucher_float'], ['Rechnung', 1, 700, 0, 'invoice_payment'],
          ])),
          [2000, 0, 0, 0, 0]);
      expect(remainingQuantities(_beleg(const [['Essen', 3, 207, 10], ['Wein', 3, 470, 20], ['Rabatt', 1, -592, 10, 'discount']], const [[{'index': 0, 'quantity': 0, 'amountCents': 29}]])), [0, 3, 0]);
    });

    test('Betrag und Menge gehen nebeneinander hinaus, die Antwort nennt den offenen Rest', () async {
      final c = _client({'remainingCents': [1490]});
      final erg = await c.client.cancelReceipt(
          originalReceiptId: 'KASSE1-ID-12', reason: 'other', items: [(index: 1, quantity: 2)], itemAmountsCents: {0: 3510}, idempotencyKey: 'k');
      expect(c.params.single['items'], [{'index': 1, 'quantity': 2}, {'index': 0, 'amountCents': 3510}]);
      expect(c.params.single['idempotencyKey'], 'k');
      expect(erg.remainingCents, [1490]);
      expect(erg.receipt.items.single.partialRefundOf, 1);
    });

    for (final (name, items, betraege, schluessel) in <(String, List<CancellationItem>?, Map<int, int>, String?)>[
      ('ohne idempotencyKey', null, {0: 100}, null),
      ('leerer Schluessel', null, {0: 100}, ' '),
      ('Schluessel ueber 120 Zeichen', null, {0: 100}, 'x' * 121),
      ('0 Cent', null, {0: 0}, 'k'),
      ('negativ', null, {0: -1}, 'k'),
      ('leere Liste', null, {}, 'k'),
      ('Menge und Betrag an derselben Position', [(index: 0, quantity: 1)], {0: 100}, 'k'),
    ]) {
      test('$name: geht nicht hinaus', () async {
        final c = _client();
        await expectLater(
          c.client.cancelReceipt(originalReceiptId: 'KASSE1-ID-12', reason: 'other', items: items, itemAmountsCents: betraege, idempotencyKey: schluessel),
          throwsA(isA<KasseneckValidationError>()),
        );
        expect(c.params, isEmpty);
      });
    }
  });

  test('gespeicherter Beleg: deutsche Namen der Betraege werden gelesen wie aus /v3', () {
    final gespeichert = {
      'items': [{'name': 'Rabatt', 'teilbetragZu': 1}],
      'cancellations': [
        {'receiptId': 'S0', 'items': [{'index': 0, 'quantity': 1, 'ausgleichCents': 300}, {'index': 1, 'quantity': 0, 'rabattCents': 200}, {'index': 2, 'quantity': 0, 'betragCents': 50}]},
      ],
    };
    final neu = migrateStoredReceiptJson(gespeichert);
    expect(neu['items'], [{'name': 'Rabatt', 'partialRefundOf': 1}]);
    expect((neu['cancellations'] as List).single['items'], [
      {'index': 0, 'quantity': 1, 'alreadyRefundedCents': 300},
      {'index': 1, 'quantity': 0, 'discountCents': 200},
      {'index': 2, 'quantity': 0, 'amountCents': 50},
    ]);
  });

  test('prorateDiscount und manualReceipt gehen hinaus; ohne beide bleibt die Anfrage, wie sie war', () async {
    final c = _client();
    await c.client.cancelReceipt(
      originalReceiptId: 'KASSE1-ID-12', reason: 'other', items: [(index: 0, quantity: 1)], prorateDiscount: true,
      manualReceipt: const ManualReceipt(number: 'P-2', date: '2026-12-19', time: '15:10', reason: 'network_outage'),
    );
    expect(c.params.single['prorateDiscount'], true);
    expect(c.params.single['manualReceipt'], {'number': 'P-2', 'date': '2026-12-19', 'time': '15:10', 'reason': 'network_outage'});
    await c.client.cancelReceipt(originalReceiptId: 'KASSE1-ID-12', reason: 'other', items: [(index: 0, quantity: 1)]);
    expect(c.params.last.keys, isNot(anyOf(contains('prorateDiscount'), contains('manualReceipt'), contains('idempotencyKey'))));
    expect(c.params.last['items'], [{'index': 0, 'quantity': 1}]);
  });
}
