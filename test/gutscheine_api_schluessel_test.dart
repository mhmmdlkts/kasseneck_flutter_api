import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/kasseneck_api.dart';
import 'package:kasseneck_api/pos.dart' show KeckPaymentMethod, KeckVoucher, VoucherAction, VoucherType, RegisterReceiptClient;
import 'package:kasseneck_api/register.dart' show RegisterTransport;
import 'package:kasseneck_api/src/aufrufe.dart';
import 'package:kasseneck_api/src/v3.dart' show unknownOutcomeCalls;
import 'package:kreiseck_validator/kreiseck_validator.dart' show VoucherCode;

/// Gutscheine mit API-Schluessel (11.46.0): Sorten lesen, pruefen, Etikett
/// nachdrucken, Codes beim Verkauf, Storno als Gutschein. Pruefen und
/// Nachdruck sind derselbe Kern wie am Kassenweg, nur der Transport ist ein
/// anderer. Zwilling von `test/gutscheine-api-schluessel.test.ts` im
/// npm-Paket (1.55.0); Antworten aus dem Vertrags-Export, Namen erfunden.
final _v3 = Directory('test/fixtures/vertrag/v3');

Map<String, dynamic> _json(String pfad) => jsonDecode(File('${_v3.path}/$pfad').readAsStringSync()) as Map<String, dynamic>;

final _kasse = (_json('antworten/kasse.json')['endpoints'] as Map).cast<String, dynamic>();
final _belege = (_json('antworten/belege.json')['cases'] as List).cast<Map<String, dynamic>>();
final _storno = (_json('antworten/storno.json')['cases'] as List).cast<Map<String, dynamic>>();
final _vokabular = _json('v3-vokabular.json');

Map<String, dynamic> _fall(String endpunkt, String name) => ((_kasse[endpunkt] as Map)['cases'] as List)
    .cast<Map<String, dynamic>>()
    .firstWhere((f) => f['case'] == name);
Map<String, dynamic> _beleg(String name) => _belege.firstWhere((f) => f['name'] == name);
Map<String, dynamic> _kopie(Map<String, dynamic> m) => jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

const _kopf = {'content-type': 'application/json', 'kasseneck-api-version': 'v3'};

/// Fassade mit API-Schluessel und einer Attrappe, die immer [antwort] liefert.
({KasseneckApi api, List<http.Request> log}) _mitSchluessel(Map<String, dynamic> antwort, {bool mitToken = true}) {
  final log = <http.Request>[];
  final client = MockClient((r) async {
    log.add(r);
    return http.Response.bytes(utf8.encode(jsonEncode(antwort)), 200, headers: _kopf);
  });
  final api = KasseneckApi(
    apiKey: 'kr_test_x',
    cashregisterToken: mitToken ? base64Encode(utf8.encode('KECK-1:secret')) : null,
    httpClient: client,
  );
  return (api: api, log: log);
}

Map<String, dynamic> _params(http.Request r) => (jsonDecode(r.body) as Map<String, dynamic>)['params'] as Map<String, dynamic>;
Map<String, dynamic> _ok(Map<String, dynamic> data) => {'status': 'success', 'message': '', 'data': data};

/// Der Block `vouchers` des Vertragsfalls mit einer Sorte, wie ihn auch listVoucherTypes sendet.
final _block = (((_fall('getKasseSettings', 'owner_with_voucher_type')['response'] as Map)['data'] as Map)['vouchers'] as Map)
    .cast<String, dynamic>();
Map<String, dynamic> get _mitRueckgabe {
  final sorte = (_block['types'] as List).first as Map;
  return {..._block, 'returnType': {'typeId': sorte['id'], 'typeName': sorte['name']}};
}

void main() {
  group('listVoucherTypes', () {
    test('ruft /v3 an der oeffentlichen Basis ohne Parameter, auch ohne Kassen-Token', () async {
      final w = _mitSchluessel(_ok({'vouchers': _block}), mitToken: false);
      await w.api.listVoucherTypes();
      expect(w.log, hasLength(1));
      expect(w.log.single.url.toString(), 'https://api.kasseneck.at/v3/listVoucherTypes');
      expect(_params(w.log.single), isEmpty);
    });

    test('liest mit demselben Leser wie die Kassen-Einstellungen, samt Rueckgabe-Sorte', () async {
      for (final block in [_block, _mitRueckgabe]) {
        final r = await _mitSchluessel(_ok({'vouchers': block})).api.listVoucherTypes();
        expect(r, PosVoucherSettings.fromJson(block));
      }
      final r = await _mitSchluessel(_ok({'vouchers': _mitRueckgabe})).api.listVoucherTypes();
      final sorte = (_block['types'] as List).first as Map;
      expect(r.types.single.id, sorte['id']);
      expect(r.returnType?.typeId, sorte['id']);
      expect(r.returnType?.typeName, sorte['name']);
    });

    test('nichts zu verkaufen ist kein Fehler', () async {
      final r = await _mitSchluessel(_ok({'vouchers': {..._block, 'typeSale': false, 'types': <Object?>[]}})).api.listVoucherTypes();
      expect(r.typeSale, isFalse);
      expect(r.types, isEmpty);
      expect(r.returnType, isNull);
    });

    for (final roh in <Object?>[null, 'an', 7, true, <Object?>[]]) {
      test('vouchers ${jsonEncode(roh)}: Lesefehler (response), nie still leer', () async {
        await expectLater(
          _mitSchluessel(_ok({'vouchers': roh})).api.listVoucherTypes(),
          throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'response')),
        );
      });
    }

    test('data ohne vouchers: Lesefehler (response)', () async {
      await expectLater(
        _mitSchluessel(_ok({})).api.listVoucherTypes(),
        throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'response')),
      );
    });

    test('ein Serverfehler kommt mit seinem Code', () async {
      final w = _mitSchluessel({'status': 'error', 'message': 'Interner Fehler.', 'code': 'server_error', 'data': {'code': 'server_error'}});
      await expectLater(w.api.listVoucherTypes(), throwsA(isA<KasseneckApiError>().having((e) => e.code, 'code', 'server_error')));
    });
  });

  group('checkVoucher und reprintVoucherLabel mit API-Schluessel', () {
    test('pruefen: /v3 an der oeffentlichen Basis, Code in Normalform, Modell wie am Kassenweg', () async {
      final f = _fall('checkVoucher', 'success_device');
      expect(f['caller'], 'device_api_key');
      final code = VoucherCode.format(f['params']['code'] as String);
      final w = _mitSchluessel(f['response'] as Map<String, dynamic>);
      final v = await w.api.checkVoucher(code.toLowerCase());
      expect(w.log.single.url.toString(), 'https://api.kasseneck.at/v3/checkVoucher');
      expect(_params(w.log.single)['code'], (f['params']['code'] as String).replaceAll('-', ''));
      final daten = (f['response'] as Map)['data'] as Map;
      expect(v.balanceCents, daten['balanceCents']);
      expect(v.codeSuffix, daten['codeSuffix']);
      // Derselbe Kern wie am Kassenweg: dasselbe Modell aus derselben Antwort.
      final kasse = RegisterReceiptClient(RegisterTransport(
        idToken: () async => 'id-token',
        sessionId: () async => 'sess-1',
        cashregisterId: 'KASSE1',
        httpClient: MockClient((_) async => http.Response.bytes(utf8.encode(jsonEncode(f['response'])), 200, headers: _kopf)),
      ));
      final amKassenweg = await kasse.checkVoucher(code);
      expect(v.balanceCents, amKassenweg.balanceCents);
      expect(v.status, amKassenweg.status);
      expect(v.codeSuffix, amKassenweg.codeSuffix);
    });

    test('pruefen: ein Tippfehler geht nie ueber das Netz', () async {
      final w = _mitSchluessel(_fall('checkVoucher', 'success_device')['response'] as Map<String, dynamic>);
      await expectLater(w.api.checkVoucher('B1KK5EQ57DH0'),
          throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'request')));
      expect(w.log, isEmpty);
    });

    test('pruefen: der Code steht in keinem Fehlertext, auch wenn der Server ihn wiederholt', () async {
      final code = VoucherCode.format(_fall('checkVoucher', 'success_device')['params']['code'] as String);
      final w = _mitSchluessel({
        'status': 'error',
        'message': 'Gutschein $code gibt es nicht.',
        'code': 'voucher_not_found',
        'data': {'code': 'voucher_not_found'},
      });
      Object? fehler;
      try {
        await w.api.checkVoucher(code);
      } catch (e) {
        fehler = e;
      }
      expect(fehler, isA<KasseneckApiError>().having((e) => e.code, 'code', 'voucher_not_found'));
      final text = fehler.toString();
      expect(text.contains(code) || text.contains(code.replaceAll('-', '')), isFalse, reason: text);
    });

    test('pruefen: auch bei Netzfehler und unlesbarer Antwort steht der Code in keinem Fehlertext', () async {
      final code = VoucherCode.format(_fall('checkVoucher', 'success_device')['params']['code'] as String);
      final normal = code.replaceAll('-', '');
      final wege = <http.Client>[
        MockClient((_) async => throw const SocketException('Verbindung abgebrochen')),
        MockClient((_) async => http.Response('<html>kein JSON</html>', 200, headers: _kopf)),
        MockClient((_) async => http.Response('', 200, headers: _kopf)),
      ];
      for (final client in wege) {
        final api = KasseneckApi(apiKey: 'kr_test_x', cashregisterToken: base64Encode(utf8.encode('KECK-1:secret')), httpClient: client);
        Object? fehler;
        try {
          await api.checkVoucher(code);
        } catch (e) {
          fehler = e;
        }
        expect(fehler, isNotNull);
        final text = fehler.toString();
        expect(text.contains(code) || text.contains(normal), isFalse, reason: text);
      }
    });

    test('nachdrucken: /v3 an der oeffentlichen Basis, Antwort ist der Code', () async {
      final f = _fall('reprintVoucherLabel', 'success_device');
      expect(f['caller'], 'device_api_key');
      final w = _mitSchluessel(f['response'] as Map<String, dynamic>);
      final code = await w.api.reprintVoucherLabel(f['params']['id'] as String);
      expect(w.log.single.url.toString(), 'https://api.kasseneck.at/v3/reprintVoucherLabel');
      expect(_params(w.log.single)['id'], f['params']['id']);
      expect(code, ((f['response'] as Map)['data'] as Map)['code']);
    });

    test('nachdrucken: ohne id wirft vor dem Senden; storniert mit dem Code des Servers', () async {
      final w = _mitSchluessel(_fall('reprintVoucherLabel', 'success_device')['response'] as Map<String, dynamic>);
      await expectLater(w.api.reprintVoucherLabel(' '), throwsA(isA<KasseneckValidationError>()));
      expect(w.log, isEmpty);
      final storniert = _mitSchluessel(_fall('reprintVoucherLabel', 'cancelled')['response'] as Map<String, dynamic>);
      await expectLater(storniert.api.reprintVoucherLabel('gmz1'),
          throwsA(isA<KasseneckApiError>().having((e) => e.code, 'code', 'voucher_cancelled')));
    });

    test('Kassenweg unveraendert: mit Kassen-Benutzer gehen Pruefen und Nachdruck an kasse.kasseneck.at', () async {
      final log = <http.Request>[];
      MockClient antwort(Map<String, dynamic> rumpf) => MockClient((r) async {
            log.add(r);
            return http.Response.bytes(utf8.encode(jsonEncode(rumpf)), 200, headers: _kopf);
          });
      RegisterReceiptClient kasse(MockClient c) => RegisterReceiptClient(RegisterTransport(
          idToken: () async => 'id-token', sessionId: () async => 'sess-1', cashregisterId: 'KASSE1', httpClient: c));
      final f = _fall('checkVoucher', 'success_cashier');
      await kasse(antwort(f['response'] as Map<String, dynamic>)).checkVoucher(VoucherCode.format(f['params']['code'] as String));
      await kasse(antwort(_fall('reprintVoucherLabel', 'success_manager')['response'] as Map<String, dynamic>)).reprintVoucherLabel('gmz1');
      expect(log.map((r) => r.url.toString()), [
        'https://kasse.kasseneck.at/api/v3/checkVoucher',
        'https://kasse.kasseneck.at/api/v3/reprintVoucherLabel',
      ]);
    });
  });

  group('sellReceiptWithVouchers', () {
    KeckVoucher sorte(Map<String, dynamic> p) => KeckVoucher(
          action: VoucherAction.sell,
          type: p['type'] == 'single_purpose' ? VoucherType.singlePurpose : VoucherType.multiPurpose,
          typeId: p['typeId'] as String,
          amountCents: p['amountCents'] as int,
        );
    List<KeckPaymentInput> bar(int cents) => [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: cents)];

    Future<ReceiptWithVouchers> verkaufen(Map<String, dynamic> antwort, Map<String, dynamic> fall, {String? schluessel}) {
      final wunsch = ((fall['params'] as Map)['vouchers'] as List).first as Map<String, dynamic>;
      return _mitSchluessel(antwort).api.sellReceiptWithVouchers(
            vouchers: [sorte(wunsch)],
            payments: bar(wunsch['amountCents'] as int),
            idempotencyKey: schluessel,
          );
    }

    test('die Codes der verkauften Gutscheine stehen im Ergebnis, nie am Beleg', () async {
      for (final name in ['sale_multi_purpose_voucher', 'sale_single_purpose_voucher']) {
        final f = _beleg(name);
        final r = await verkaufen(f['response'] as Map<String, dynamic>, f);
        final erwartet = (((f['response'] as Map)['data'] as Map)['issuedVouchers'] as List).cast<Map<String, dynamic>>();
        expect(r.issuedVouchers.map((v) => v.id), erwartet.map((v) => v['id']), reason: name);
        expect(r.issuedVouchers.map((v) => v.code), erwartet.map((v) => v['code']), reason: name);
        expect(r.issuedVouchers.single.typeId, erwartet.single['typeId'], reason: name);
        expect(r.issuedVouchers.single.faceValueCents, erwartet.single['faceValueCents'], reason: name);
        expect(r.issuedVouchers.single.validity?.pattern, (erwartet.single['validity'] as Map)['pattern'], reason: name);
        expect(jsonEncode(r.receipt.toJson()).contains(erwartet.single['code'] as String), isFalse, reason: '$name: Code am Beleg');
      }
    });

    test('Antwort verloren: die Kennung am Beleg ist die des ausgegebenen Gutscheins (Weg zum Nachdruck)', () async {
      final f = _beleg('sale_multi_purpose_voucher');
      final r = await verkaufen(f['response'] as Map<String, dynamic>, f);
      final amBeleg = (r.receipt.vouchers ?? const []).where((v) => v.voucherId != null).map((v) => v.voucherId).toList();
      expect(amBeleg, isNotEmpty);
      expect(amBeleg, r.issuedVouchers.map((v) => v.id).toList());
    });

    test('Wiederholung mit demselben Schluessel: Beleg mit replayed, keine Codes', () async {
      final f = _beleg('sale_multi_purpose_voucher');
      final antwort = _kopie(f['response'] as Map<String, dynamic>);
      final daten = antwort['data'] as Map<String, dynamic>;
      daten.remove('issuedVouchers');
      daten['replayed'] = true;
      final r = await verkaufen(antwort, f, schluessel: 'verkauf-4711');
      expect(r.receipt.replayed, isTrue);
      expect(r.issuedVouchers, isEmpty);
    });

    test('ein unlesbarer Eintrag faellt weg und kostet nie den Beleg', () async {
      final f = _beleg('sale_multi_purpose_voucher');
      final antwort = _kopie(f['response'] as Map<String, dynamic>);
      final daten = antwort['data'] as Map<String, dynamic>;
      final gut = (daten['issuedVouchers'] as List).single;
      daten['issuedVouchers'] = [null, 7, 'x', <Object?>[], {'id': 'v2'}, {'id': 'v3', 'code': ''}, {'id': 'v4', 'code': 12}, {'code': 'NNNN-NNNN-NNNY'}, gut];
      final r = await verkaufen(antwort, f);
      expect(r.issuedVouchers.map((v) => v.id), [(gut as Map)['id']]);
      daten['issuedVouchers'] = 'x';
      expect((await verkaufen(antwort, f)).issuedVouchers, isEmpty);
    });

    test('Beleg unlesbar, Codes in der Antwort: Ausgang unklar, der Code steht in keinem Fehlertext', () async {
      final f = _beleg('sale_multi_purpose_voucher');
      final codes = (((f['response'] as Map)['data'] as Map)['issuedVouchers'] as List);
      final code = (codes.single as Map)['code'] as String;
      Object? fehler;
      try {
        await verkaufen(_ok({'issuedVouchers': codes}), f);
      } catch (e) {
        fehler = e;
      }
      expect(fehler, isNotNull);
      expect(isOutcomeUnknown(fehler!), isTrue);
      expect(fehler.toString().contains(code) || fehler.toString().contains(code.replaceAll('-', '')), isFalse, reason: fehler.toString());
    });

    test('sellReceipt bleibt: nur der Beleg', () async {
      final f = _beleg('sale_multi_purpose_voucher');
      final wunsch = ((f['params'] as Map)['vouchers'] as List).first as Map<String, dynamic>;
      final beleg = await _mitSchluessel(f['response'] as Map<String, dynamic>)
          .api
          .sellReceipt(vouchers: [sorte(wunsch)], payments: bar(5000));
      final mitCodes = await verkaufen(f['response'] as Map<String, dynamic>, f);
      expect(beleg?.receiptId, mitCodes.receipt.receiptId);
      expect(beleg?.receiptId, isNotEmpty);
    });
  });

  group('cancelReceipt mit refundAs und API-Schluessel', () {
    final f = _storno.firstWhere((c) => (c['response'] as Map)['status'] == 'success' && (c['path'] as String).startsWith('/v3/'));
    final p = f['params'] as Map<String, dynamic>;

    ({Future<CancelReceiptResult> ergebnis, List<http.Request> log}) stornieren(Map<String, dynamic> antwort,
        {String? refundAs = 'voucher', String? schluessel = 'storno-4711', List<KeckPaymentInput>? payments}) {
      final w = _mitSchluessel(antwort);
      final ergebnis = w.api.cancelReceipt(
        cashregisterId: p['cashregisterId'] as String,
        originalReceiptId: p['originalReceiptId'] as String,
        reason: 'customer_cancelled',
        refundAs: refundAs,
        idempotencyKey: schluessel,
        payments: payments,
      );
      return (ergebnis: ergebnis, log: w.log);
    }

    test('sendet refundAs und Schluessel an die oeffentliche Basis, liest den ausgegebenen Gutschein', () async {
      final antwort = _kopie(f['response'] as Map<String, dynamic>);
      (antwort['data'] as Map<String, dynamic>)['issuedVouchers'] = [
        {'id': 'gv1', 'code': 'KRNB-7Q4M-XW3Y', 'codeSuffix': 'XW3Y', 'faceValueCents': 700, 'fromReturn': true},
      ];
      final s = stornieren(antwort);
      final r = await s.ergebnis;
      expect(s.log.single.url.toString(), 'https://api.kasseneck.at/v3/cancelReceipt');
      expect(_params(s.log.single)['refundAs'], 'voucher');
      expect(_params(s.log.single)['idempotencyKey'], 'storno-4711');
      expect(r.issuedVouchers.single.code, 'KRNB-7Q4M-XW3Y');
      expect(r.issuedVouchers.single.fromReturn, isTrue);
    });

    test('Wiederholung: replayed und reprintRequired statt Code', () async {
      final antwort = _kopie(f['response'] as Map<String, dynamic>);
      final daten = antwort['data'] as Map<String, dynamic>;
      daten['issuedVouchers'] = [
        {'id': 'gv1', 'codeSuffix': 'XW3Y', 'reprintRequired': true, 'fromReturn': true},
      ];
      daten['replayed'] = true;
      final r = await stornieren(antwort).ergebnis;
      expect(r.replayed, isTrue);
      expect(r.issuedVouchers.single.code, isNull);
      expect(r.issuedVouchers.single.reprintRequired, isTrue);
    });

    test('vor dem Senden abgewiesen: anderer Wert, mit Zahlungen, ohne Schluessel', () async {
      final antwort = f['response'] as Map<String, dynamic>;
      final faelle = [
        () => stornieren(antwort, refundAs: 'cash'),
        () => stornieren(antwort, payments: [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: -700)]),
        () => stornieren(antwort, schluessel: null),
        () => stornieren(antwort, schluessel: ' '),
      ];
      for (final fall in faelle) {
        final s = fall();
        await expectLater(s.ergebnis, throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'request')));
        expect(s.log, isEmpty);
      }
    });

    test('ohne refundAs und Schluessel bleibt die Nutzlast wie bisher', () async {
      final s = stornieren(f['response'] as Map<String, dynamic>, refundAs: null, schluessel: null);
      await s.ergebnis;
      expect(_params(s.log.single).containsKey('refundAs'), isFalse);
      expect(_params(s.log.single).containsKey('idempotencyKey'), isFalse);
    });
  });

  test('Einordnung: listVoucherTypes ist bekannt und ohne Wirkung; die drei stehen oeffentlich im Vertrag', () {
    expect(Aufrufe.alle, contains('listVoucherTypes'));
    expect(unknownOutcomeCalls, isNot(contains('listVoucherTypes')));
    final oeffentlich = ((_vokabular['endpoints'] as Map)['public'] as List).cast<String>();
    expect(oeffentlich.sublist(oeffentlich.length - 3), ['listVoucherTypes', 'checkVoucher', 'reprintVoucherLabel']);
    expect((_vokabular['schemas'] as Map)['listVoucherTypes'], isNotNull);
  });
}
