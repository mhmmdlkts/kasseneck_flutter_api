import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/enums/receipt_type.dart';
import 'package:kasseneck_api/pos.dart';
import 'package:kasseneck_api/src/receipt/due.dart';
import 'package:kasseneck_api/src/receipt/steuergruppe.dart';

import 'helpers/gutschein_setup.dart';

/// Umsatzsteuer anderer Laender in jeder Rechnung des Pakets, gegen Faelle aus dem echten Backend-Code. Zwilling von
/// `test/foreign-tax-rechnung.test.ts` im npm-Paket, dieselbe Datei. 10 % in Oesterreich und 10 % in Italien stehen darin
/// auf demselben Beleg.
typedef Json = Map<String, dynamic>;

final Json _datei = jsonDecode(File('test/fixtures/vertrag/foreign-tax-generated.json').readAsStringSync()) as Json;
List<Json> _faelle(String name) => (_datei[name] as List).cast<Json>();
List<Json> _items(Object? roh) => (roh as List).cast<Json>();

Json _rechne(Json fall) {
  final i = fall['input'] as Json;
  try {
    final e = receiptDueBreakdownForLines(
      [for (final p in _items(i['items'])) ReceiptDueLine.fromJson({...p, 'unitPriceCents': p['priceCents']})],
      [for (final v in _items(i['vouchers'])) KeckVoucher.fromJson(v)],
      ReceiptType.standard,
      tip: i['tip'] == null ? null : ReceiptDueTip(i['tip'] as int),
      tipRecipient: switch (i['tipRecipient']) {
        'owner' => ReceiptDueTipRecipient.owner,
        'staff' => ReceiptDueTipRecipient.staff,
        _ => null,
      },
      voucherInfo: [
        for (final x in _items(i['voucherInfo'] ?? const []))
          VoucherDueInfo(code: x['code'] as String, check: pruefungAusDraht((x['check'] as Map).cast())),
      ],
      today: i['today'] as String?,
    );
    return {
      'dueCents': e.dueCents,
      'counterDeltaCents': e.counterDeltaCents,
      'bucketsCents': {for (final MapEntry(:key, :value) in (e.bucketsCents ?? const <String, int>{}).entries) if (value != 0) key: value},
    };
  } on ReceiptDueError catch (e) {
    if (e.voucherErrorCode == null) rethrow;
    return {'voucherError': e.voucherErrorCode};
  }
}

/// Alle Abweichungen auf einmal, damit ein Fehlschlag das Muster zeigt.
void _vergleiche(List<Json> faelle, Object? Function(Json fall) ist) {
  final abweichend = [
    for (final f in faelle)
      if (ist(f) case final wert when !equals(f['expected']).matches(wert, {}))
        '${f['name']}: ${jsonEncode(wert)} statt ${jsonEncode(f['expected'])}',
  ];
  expect(abweichend.take(5).toList(), isEmpty, reason: '${abweichend.length} von ${faelle.length} weichen ab');
}

KasseneckReceipt _beleg(Json fall) {
  final items = _items(fall['items']);
  final laender = {for (final p in items) if (p['vatCountry'] != null) p['vatCountry'] as String};
  return KasseneckReceipt.fromJson({
    'receipt': {
      'qr': 'QR', 'sig': 'SIG', 'certificateSerialNumber': 'C', 'signaturePreviousReceipt': 'P', 'turnoverCounterAES256ICM': 'T',
      'timeStamp': '2027-01-02T10:00:00', 'cashregisterId': 'K1', 'receiptType': 'standard', 'receiptId': 'K1-ID-1',
      'fullReceiptId': 'F', 'paymentMethod': 'cash',
      'items': [for (final p in items) {...p, 'unitPriceCents': p['priceCents']}],
      if (laender.isNotEmpty) 'foreignTax': [for (final land in laender) {'country': land, 'method': 'registered'}],
      'cancellations': [
        for (final (i, zeilen) in (fall['cancellations'] as List).indexed) {'receiptId': 'S$i', 'at': 0, 'by': null, 'note': null, 'items': zeilen},
      ],
    },
  });
}

KasseneckItem _fahrt(int cents, num satz, [String? land, String? befreiung]) =>
    KasseneckItem.passengerTransport(name: 'Fahrt', priceCents: cents, vatRate: satz, vatCountry: land, vatExemption: befreiung);

void main() {
  test('Zahlbetrag mit Rabattgutschein, Wertgutschein und Trinkgeld wie der Server', () => _vergleiche(_faelle('due'), _rechne));
  test('Gutscheine: Einzweck und Leistung nie auf einer Fahrt im Ausland, Ergebnis und Ablehnung wie der Server',
      () => _vergleiche(_faelle('voucher'), _rechne));

  // Eine gelesene Position fuehrt in diesem Paket nur ganze Mengen (sonst `lossyRead`); Bruchmengen prueft der Zahlbetrag.
  final storno = _faelle('cancellation').where((f) => _items(f['items']).every((p) => p['quantity'] is int)).toList();
  test('Storno: Restmengen, erstattbare Betraege, Rabattanteil und Summe je Land wie der Server', () => _vergleiche(storno, (f) {
        final beleg = _beleg(f);
        final wunsch = (f['cancel'] as List?)?.cast<Json>();
        final items = wunsch == null
            ? null
            : [for (final p in wunsch) if (p['quantity'] != null) (index: p['index'] as int, quantity: p['quantity'] as int)];
        final betraege = <int, int>{
          for (final p in wunsch ?? const <Json>[])
            if (p['amountCents'] != null) p['index'] as int: p['amountCents'] as int,
        };
        final amounts = betraege.isEmpty ? null : betraege;
        return {
          'remaining': remainingQuantities(beleg),
          'refundableAmountsCents': refundableAmountsCents(beleg),
          'discountCents': proratedDiscountCents(beleg, items: items, itemAmountsCents: amounts),
          'refundCents': cancellationRefund(beleg, items: items, itemAmountsCents: amounts).totalCents,
        };
      }));

  test('Die Faelle decken ab, was sie sollen', () {
    final due = _faelle('due'), voucher = _faelle('voucher');
    List<Json> zeilen(Json f) => _items(f['items'] ?? (f['input'] as Json)['items']);
    bool gleicherSatz(Json f) {
      Set<num> saetze(bool ausland) => {for (final p in zeilen(f)) if ((p['vatCountry'] != null) == ausland) p['vatRate'] as num};
      return saetze(true).intersection(saetze(false)).isNotEmpty;
    }

    List<Json> wunsch(Json f) => _items(f['cancel'] ?? const []);
    final mindestens = {
      'due': (due.length, 250),
      'gutschein': (voucher.length, 120),
      'storno': (storno.length, 180),
      'gleicher Satz': ([...due, ...voucher].where(gleicherSatz).length, 80),
      'gleicher Satz, Storno': (storno.where(gleicherSatz).length, 30),
      'halbe Cent': (due.where((f) => zeilen(f).any((p) => p['quantity'] is! int)).length, 100),
      'Trinkgeld des Inhabers': (due.where((f) => (f['input'] as Json)['tipRecipient'] == 'owner').length, 60),
      'mit Betrag': (storno.where((f) => wunsch(f).any((p) => p['amountCents'] != null)).length, 30),
      'mit Vorgeschichte': (storno.where((f) => (f['cancellations'] as List).isNotEmpty).length, 70),
      'mit Rabatt': (storno.where((f) => ((f['expected'] as Json)['discountCents'] as List).any((c) => c != 0)).length, 30),
    };
    expect({for (final MapEntry(:key, :value) in mindestens.entries) if (value.$1 < value.$2) key: value}, isEmpty);
  });

  test('distributeDiscount: je Land, Satz und Befreiung eine Zeile, in Summe genau der Nachlass', () {
    final korb = [_fahrt(1000, 10), _fahrt(2000, 10, 'IT'), _fahrt(1000, 0, 'IT', 'international_transport'), _fahrt(1000, 10, 'AT')];
    final zeilen = distributeDiscount(korb, 501);
    expect(zeilen.fold(0, (s, z) => s + z.totalCents), -501);
    expect({for (final z in zeilen) steuerGruppe(z): z.priceCents}, {
      (land: null, satzBp: 1000, befreiung: null): -201,
      (land: 'IT', satzBp: 1000, befreiung: null): -200,
      (land: 'IT', satzBp: 0, befreiung: 'international_transport'): -100,
    });
    expect({for (final z in zeilen) (z.kind, z.vatCountry, z.vatExemption)},
        {('discount', null, null), ('discount', 'IT', null), ('discount', 'IT', 'international_transport')});
    // So geht der Nachlass hinaus: als `discount` mit Land, Satz und Befreiung der Fahrt, sonst lehnt ihn der Server ab.
    Json draht(int cents, num satz, Json mehr) => {'name': 'Rabatt', 'quantity': 1, 'unitPriceCents': cents, 'vatRate': satz, 'kind': 'discount', ...mehr};
    expect([for (final z in zeilen) {...z.toJson(), 'name': 'Rabatt'}], [
      draht(-201, 10, {}),
      draht(-200, 10, {'vatCountry': 'IT'}),
      draht(-100, 0, {'vatCountry': 'IT', 'vatExemption': 'international_transport'}),
    ]);
  });

  test('Die Umsatzsteuer eines anderen Landes steckt nie in der oesterreichischen Summe', () {
    expect(vatTotalCentsOfItems([_fahrt(11000, 10), _fahrt(11900, 19, 'DE'), _fahrt(11000, 10, 'IT')]), 1000);
    expect(vatTotalCentsOfItems([_fahrt(11000, 10, 'AT')]), 1000);
  });

  test('voucherRedeemMaxCents: ein Einzweckgutschein deckt nur die oesterreichischen Positionen seines Satzes', () {
    const code = '5TD5-9ECF-5KN2';
    final korb = [_fahrt(1000, 10), _fahrt(3000, 10, 'IT')];
    VoucherCheck pruefung(VoucherType type) => VoucherCheck(
        type: type, status: VoucherStatus.active, codeSuffix: '5KN2', balanceCents: 9000, faceValueCents: 9000, vatRateBp: 1000);
    final einzweck = pruefung(VoucherType.singlePurpose), mehrzweck = pruefung(VoucherType.multiPurpose);
    int max(List<KasseneckItem> items, VoucherCheck check) =>
        voucherRedeemMaxCents(items, check, voucherInfo: [VoucherDueInfo(code: code, check: check)], today: '2027-01-02');
    expect(max(korb, einzweck), 1000);
    expect(max([_fahrt(3000, 10, 'IT')], einzweck), 0);
    expect(max(korb, mehrzweck), 4000);
    expect(
        receiptDueCents(korb, [KeckVoucher(action: VoucherAction.redeem, type: VoucherType.singlePurpose, code: code, amountCents: 1000)],
            ReceiptType.standard,
            voucherInfo: [VoucherDueInfo(code: code, check: einzweck)], today: '2027-01-02'),
        3000);
  });
}
