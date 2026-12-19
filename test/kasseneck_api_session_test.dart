import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/enums/keck_payment_method.dart';
import 'package:kasseneck_api/enums/stripe_link_mode.dart';
import 'package:kasseneck_api/enums/vat_rate.dart';
import 'package:kasseneck_api/kasseneck_api.dart';
import 'package:kasseneck_api/models/kasseneck_item.dart';

import 'helpers/test_receipts.dart';

/// `KasseneckApi.session`: derselbe Client mit der Anmeldung eines Fahrers
/// statt mit Schluessel und Kassen-Token (Taxi-App, 11.48.0).

const _kopf = {'content-type': 'application/json', 'kasseneck-api-version': 'v3'};
const _kasse = 'KASSE1';

class _Lauf {
  _Lauf({this.data, this.testEnvironment = false, this.token, this.sitzung}) {
    api = KasseneckApi.session(
      idToken: () async => token != null ? token!() : 'ID-${++_tokens}',
      sessionId: () async => sitzung != null ? sitzung!() : 'SITZUNG-$_tokens',
      cashregisterId: _kasse,
      testEnvironment: testEnvironment,
      httpClient: MockClient((r) async {
        log.add(r);
        return http.Response.bytes(
            utf8.encode(jsonEncode({'status': 'success', 'data': data ?? <String, dynamic>{}})), 200, headers: _kopf);
      }),
    );
  }

  final Object? data;
  final bool testEnvironment;
  final String? Function()? token;
  final String? Function()? sitzung;
  final List<http.Request> log = [];
  late final KasseneckApi api;
  int _tokens = 0;

  /// Ruft [f]; was beim Lesen der leeren Antwort schiefgeht, zaehlt hier nicht.
  Future<http.Request> gesendet(Future<Object?> Function(KasseneckApi api) f) async {
    try {
      await f(api);
    } catch (_) {}
    return log.single;
  }
}

Map<String, dynamic> _params(http.Request r) => (jsonDecode(r.body) as Map)['params'] as Map<String, dynamic>;

final _verkauf = [KasseneckItem(name: 'Taxifahrt', quantity: 1, vat: VatRate.vat10, priceCents: 1850)];
const _bar = [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: 1850)];

void main() {
  const kassenweg = 'https://kasse.kasseneck.at/api/v3';
  const oeffentlich = 'https://api.kasseneck.at/v3';

  final erlaubt = <String, (String basis, Future<Object?> Function(KasseneckApi))>{
    'createReceipt': (kassenweg, (a) => a.sellReceipt(payments: _bar, items: _verkauf)),
    'cancelReceipt': (
      kassenweg,
      (a) => a.cancelReceipt(cashregisterId: _kasse, originalReceiptId: 'r1', reason: 'input_error'),
    ),
    'getReceipt': (kassenweg, (a) => a.getReceipt('r1')),
    'sendReceiptEmail': (kassenweg, (a) => a.sendReceiptEmail(fullReceiptId: 'voll', to: 'gast@example.com')),
    'listReceipts': (oeffentlich, (a) => a.listReceipts(date: '2026-12-01')),
    'getCashregisterReport': (oeffentlich, (a) => a.getCashregisterReport(year: 2026, month: 11)),
    'getFirstReceiptDate': (oeffentlich, (a) => a.getFirstReceiptDate()),
  };

  for (final MapEntry(key: name, value: (basis, rufe)) in erlaubt.entries) {
    test('$name: Adresse, Anmeldung und Kasse', () async {
      final r = await _Lauf().gesendet(rufe);
      final kopf = {for (final e in r.headers.entries) e.key.toLowerCase(): e.value};
      expect(r.url.toString(), '$basis/$name');
      expect(kopf['authorization'], 'Bearer ID-1');
      expect(kopf['register-session'], 'SITZUNG-1');
      expect(kopf['kasseneck-client'], startsWith('kasseneck_api/'));
      expect(kopf.containsKey('cashregister-token'), isFalse);
      expect(_params(r)['cashregisterId'], _kasse);
    });
  }

  test('Nullbeleg und Bericht als Bon laufen ueber dieselben zwei Aufrufe', () async {
    expect(_params(await _Lauf().gesendet((a) => a.zeroReceipt())), {'cashregisterId': _kasse, 'receiptType': 'zero'});
    final bon = await _Lauf().gesendet((a) => a.getCashregisterReportReceipt(year: 2026, month: 11));
    expect(bon.url.toString(), '$oeffentlich/getCashregisterReport');
    expect(_params(bon)['format'], 'receipt');
  });

  test('der Verkauf traegt denselben Rumpf wie mit Schluessel, dazu nur die Kasse', () async {
    final log = <http.Request>[];
    final mitSchluessel = KasseneckApi(
      apiKey: 'kr_live_x',
      cashregisterToken: 'cb_live_EXAMPLE',
      httpClient: MockClient((r) async {
        log.add(r);
        return http.Response(jsonEncode({'status': 'success', 'data': <String, dynamic>{}}), 200, headers: _kopf);
      }),
    );
    Future<Object?> verkaufe(KasseneckApi a) =>
        a.sellReceipt(payments: _bar, items: _verkauf, legalMessage: const ['Fahrzeug: SL-1234TX']);
    try {
      await verkaufe(mitSchluessel);
    } catch (_) {}
    final r = await _Lauf().gesendet(verkaufe);
    expect({..._params(r)}..remove('cashregisterId'), _params(log.single));
    expect(_params(log.single).containsKey('cashregisterId'), isFalse);
  });

  test('Token und Sitzung werden je Aufruf frisch geholt', () async {
    final l = _Lauf();
    for (var i = 0; i < 2; i++) {
      try {
        await l.api.getReceipt('r1');
      } catch (_) {}
    }
    expect([for (final r in l.log) r.headers['Authorization']], ['Bearer ID-1', 'Bearer ID-2']);
    expect([for (final r in l.log) r.headers['register-session']], ['SITZUNG-1', 'SITZUNG-2']);
  });

  test('ohne Token oder Sitzung geht nichts hinaus', () async {
    for (final l in [
      _Lauf(token: () => null),
      _Lauf(token: () => ''),
      _Lauf(sitzung: () => null),
      _Lauf(sitzung: () => ''),
    ]) {
      await expectLater(
        l.api.sellReceipt(payments: _bar, items: _verkauf),
        throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'request')),
      );
      expect(l.log, isEmpty);
    }
  });

  test('ein Wurf beim Holen des Tokens kommt unveraendert an, gesendet wird nichts', () async {
    final l = _Lauf(token: () => throw const FormatException('Erneuern fehlgeschlagen'));
    await expectLater(l.api.getReceipt('r1'), throwsFormatException);
    expect(l.log, isEmpty);
  });

  test('alles andere wirft vor dem Senden', () async {
    final gesperrt = <String, Future<Object?> Function(KasseneckApi)>{
      'downloadDailyReport': (a) => a.downloadDailyReport(DateTime(2026, 12)), // ignore: deprecated_member_use_from_same_package
      'logReceiptOutputs': (a) => a.logReceiptOutputs(entries: const [
            ReceiptOutputEntry(key: 'schluessel-1', receiptId: 'r1', kind: 'print', at: '2026-12-01T10:00:00Z', result: 'ok'),
          ]),
      'listVoucherTypes': (a) => a.listVoucherTypes(),
      'listTipRecipients': (a) => a.listTipRecipients(),
      'listDepositTypes': (a) => a.listDepositTypes(),
      'getEwpReport': (a) => a.getEwpReport(month: '2026-11'),
      'downloadEwpReport': (a) => a.downloadEwpReport(month: '2026-11'),
      'createDepExport': (a) => a.createDepExport(from: '2026-11-01', to: '2026-12-01'),
      'getTerminalAccess': (a) => a.getTerminalAccess(deviceId: 'd', deviceSecret: 's'),
      'getCashboxStatus': (a) => a.getCashboxStatus(),
      'createStripeLink': (a) => a.createStripeLink(
          items: _verkauf, createReceiptAfterPayment: true, mode: StripeLinkMode.payment),
      'hobexPay': (a) => a.hobexPay(transactionId: 't1', amountCents: 1850),
    };
    for (final MapEntry(key: name, value: rufe) in gesperrt.entries) {
      final l = _Lauf();
      Object? fehler;
      try {
        await rufe(l.api);
      } catch (e) {
        fehler = e;
      }
      expect(l.log, isEmpty, reason: name);
      expect(fehler, isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'request'), reason: name);
    }
  });

  test('Storno in einer Testumgebung traegt das Kennzeichen, sonst nicht', () async {
    for (final test in [true, false]) {
      final l = _Lauf(testEnvironment: test, data: {
        ...buildReceipt().toJson(),
        'cancellationOf': {'receiptId': 'r1', 'fullReceiptId': 'voll-1'},
        'remaining': [0],
      });
      final erg = await l.api.cancelReceipt(cashregisterId: _kasse, originalReceiptId: 'r1', reason: 'input_error');
      expect(erg.receipt.testCashregister, test);
    }
  });

  test('Storno: eine falsche Kasse geht unveraendert hinaus, der Server weist sie ab', () async {
    final r = await _Lauf().gesendet(
        (a) => a.cancelReceipt(cashregisterId: 'ANDERE', originalReceiptId: 'r1', reason: 'input_error'));
    expect(_params(r)['cashregisterId'], 'ANDERE');
  });

  test('Kasse und Schluessel', () {
    final api = _Lauf().api;
    expect(api.cashregisterId, _kasse);
    expect(api.apiKey, '');
    expect(api.cashregisterToken, isNull);
  });
}
