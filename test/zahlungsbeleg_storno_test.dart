import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/pos.dart';

/// Zahlungsbeleg an der Kasse: welcher Satz steht statt des Storno-Knopfs? Dieselben Faelle wie das npm-Paket.
void main() {
  Map<String, dynamic> lies(String datei) =>
      jsonDecode(File('test/fixtures/vertrag/$datei').readAsStringSync()) as Map<String, dynamic>;

  test('der Satz nennt den Ort, an dem es die Rechnung gibt', () {
    final faelle = (lies('invoice-payment-cancel-cases.json')['cases'] as List).cast<Map<String, dynamic>>();
    expect(faelle.length, greaterThanOrEqualTo(9));
    final vorlage = lies('receipts/invoice-payment-external.json');
    for (final f in faelle) {
      // Der Fall nennt nur Positionen und Bezug; der Rest kommt aus einem ganzen Beleg des Vertrags.
      final roh = jsonDecode(jsonEncode(vorlage)) as Map<String, dynamic>;
      (roh['receipt'] as Map<String, dynamic>)
        ..remove('invoicePayments')
        ..addAll(f['receipt'] as Map<String, dynamic>);
      expect(invoicePaymentCancelNotice(KasseneckReceipt.fromJson(roh)), f['notice'], reason: f['name'] as String);
    }
  });

  test('dieselbe Regel an den ganzen Belegen des Vertrags', () {
    const soll = {
      'invoice-payment-normal': 'cancellation.invoice_payment_not_cancellable',
      'invoice-payment-partial': 'cancellation.invoice_payment_not_cancellable',
      'invoice-payment-external': 'cancellation.external_invoice_payment_not_cancellable',
      'invoice-payment-cancellation': null,
      'invoice-payment-external-partial-refund': null,
      'cancellation-full': null,
      'voucher-single-purpose-sale': null,
    };
    for (final e in soll.entries) {
      expect(invoicePaymentCancelNotice(KasseneckReceipt.fromJson(lies('receipts/${e.key}.json'))), e.value, reason: e.key);
    }
  });

  test('beide Saetze stehen im Katalog', () {
    expect(messageText('cancellation.invoice_payment_not_cancellable'),
        'Diese Zahlung gehört zu einer Rechnung. Storniere sie im Kundenbereich bei der Rechnung.');
    expect(messageText('cancellation.external_invoice_payment_not_cancellable'),
        'Diese Zahlung gehört zu einer Rechnung aus einem anderen Programm. Bitte dort stornieren.');
  });
}
