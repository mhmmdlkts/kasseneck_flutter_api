import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/kasseneck_api.dart';
import 'package:kasseneck_api/pos.dart' show KasseneckItem, KeckPaymentInput, KeckPaymentMethod, VatRate;

/// Zahlung auf eine Rechnung aus fremder Software (Server 2026-12, npm 1.63.0): `sellReceipt` mit
/// `invoicePayments` statt `items`, und der Bezug `external: true` am Beleg.
const _nr = 'RE-2026-0042';
const _eintrag = ExternalInvoicePayment(invoiceNumber: _nr, amountCents: 10000, partial: true, taxNote: 'incl_vat');
const _bar = [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: 10000)];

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

Future<void> _wirft(String teil, Future<Object?> Function(KasseneckApi api) ruf) => expectLater(
    _gesendet(ruf), throwsA(isA<KasseneckValidationError>().having((e) => e.toString(), 'Text', contains(teil))));

void main() {
  test('sellReceipt: invoicePayments geht ohne items hinaus, Nummer ohne Leerraum am Rand', () async {
    final p = await _gesendet((api) => api.sellReceipt(payments: _bar, idempotencyKey: 'RE-2026-0042-Z1', customerId: 'cust_4711',
        invoicePayments: const [ExternalInvoicePayment(invoiceNumber: ' $_nr ', amountCents: 10000, partial: true, taxNote: 'incl_vat')]));
    expect(p['invoicePayments'], [{'invoiceNumber': _nr, 'amountCents': 10000, 'partial': true, 'taxNote': 'incl_vat'}]);
    expect(p.containsKey('items'), isFalse);
    expect(p['idempotencyKey'], 'RE-2026-0042-Z1');
    expect(p['customerId'], 'cust_4711');
  });

  test('ohne invoicePayments bleibt der Aufruf, wie er war', () async {
    await _wirft('Items sind Pflicht', (api) => api.sellReceipt(payments: _bar));
    final p = await _gesendet((api) => api.sellReceipt(payments: _bar, items: [KasseneckItem(name: 'Reifenwechsel', quantity: 1, priceCents: 10000, vat: VatRate.vat20)]));
    expect(p.containsKey('invoicePayments'), isFalse);
  });

  test('nichts anderes auf dem Beleg', () async {
    const rechnungen = [_eintrag];
    await _wirft('invoice_payment_mixed', (api) => api.sellReceipt(payments: _bar, invoicePayments: rechnungen, autoDeposits: true));
    await _wirft('invoice_payment_mixed', (api) => api.sellReceipt(payments: _bar, invoicePayments: rechnungen, items: [KasseneckItem(name: 'Reifenwechsel', quantity: 1, priceCents: 4000, vat: VatRate.vat20)]));
    await _wirft('invoice_payment_mixed', (api) => api.sellReceipt(payments: const [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: 10000, tipCents: 100)], invoicePayments: rechnungen));
  });

  test('Eintraege wie am Server geprueft', () {
    ExternalInvoicePayment mit({String nummer = _nr, int cents = 10000, String hinweis = 'incl_vat'}) =>
        ExternalInvoicePayment(invoiceNumber: nummer, amountCents: cents, taxNote: hinweis);
    expect(ExternalInvoicePayment.listError(const []), contains('1 bis 20 Rechnungen'));
    expect(ExternalInvoicePayment.listError([for (var i = 0; i < 21; i++) mit(nummer: 'R-$i')]), contains('1 bis 20 Rechnungen'));
    for (final n in ['', '  ', 'x' * 51, 'RE\n1']) {
      expect(ExternalInvoicePayment.listError([mit(nummer: n)]), contains('invoiceNumber'));
    }
    for (final c in [0, -1]) {
      expect(ExternalInvoicePayment.listError([mit(cents: c)]), contains('amountCents'));
    }
    expect(ExternalInvoicePayment.listError([mit(hinweis: 'inkl_ust')]), contains('taxNote'));
    expect(ExternalInvoicePayment.listError([mit(), mit(nummer: '$_nr ')]), contains('nur einmal'));
    expect(ExternalInvoicePayment.listError([mit(), mit(nummer: 'RE-2026-0043', hinweis: 'see_invoice')]), isNull);
  });

  group('Bezug am Beleg', () {
    const fremd = {'external': true, 'invoiceId': null, 'invoiceNumber': _nr, 'paymentId': null, 'customerId': null,
      'amountCents': 10000, 'partial': true, 'paidOn': null, 'taxNote': 'incl_vat'};

    test('external: gelesen ohne Kennungen, Kennungen vom Draht zaehlen nicht, der Kunde schon', () {
      expect(InvoicePaymentRef.fromJsonList([fremd])!.single.toJson(), fremd);
      final b = InvoicePaymentRef.fromJsonList([{...fremd, 'invoiceId': 'inv_1', 'paymentId': 'pay_1', 'customerId': 'cus_7'}])!.single;
      expect([b.external, b.invoiceId, b.paymentId, b.customerId], [true, null, null, 'cus_7']);
    });

    test('ohne external bleiben beide Kennungen Pflicht und das Feld fehlt am Draht', () {
      expect(InvoicePaymentRef.fromJsonList([{...fremd}..remove('external')]), isNull);
      expect(InvoicePaymentRef.fromJsonList([{...fremd, 'external': 'true'}]), isNull);
      final eigen = InvoicePaymentRef.fromJsonList([{...fremd, 'external': null, 'invoiceId': 'inv_8Kq2', 'paymentId': 'pay_1'}])!.single;
      expect(eigen.external, isFalse);
      expect(eigen.toJson().containsKey('external'), isFalse);
    });
  });
}
