import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/kasseneck_api.dart' as api;
import 'package:kasseneck_api/pos.dart';
import 'package:kasseneck_api/register.dart';
import 'package:kasseneck_api/src/v3.dart' show isUnknownOutcomeCall;

/// Kunden an der Kasse (Backend-Spec 2026-12-12-kasse-kunden), Zwilling von
/// npm 1.53.0 (`test/pos-kunden.test.ts`, `test/kunde-am-beleg.test.ts`): die
/// sechs Aufrufe gegen den Vertrags-Export, die Zeilen am Beleg und der Hinweis
/// gegen die gemeinsamen Prueffaelle, `customerId`/`printCustomer` am Verkauf
/// und das eingefrorene `customer` am Beleg.

typedef Json = Map<String, dynamic>;

Json _json(String datei) => jsonDecode(File('test/fixtures/vertrag/$datei').readAsStringSync()) as Json;

final _kasse = _json('v3/antworten/kasse.json')['endpoints'] as Json;
final _prueffaelle = _json('customer-on-receipt-cases.json');
final _belege = (_json('v3/antworten/belege.json')['cases'] as List).cast<Json>();
final _storno = (_json('v3/antworten/storno.json')['cases'] as List).cast<Json>();

const _endpunkte = [
  'searchMyCustomers', 'saveMyCustomer', 'listMyCustomerNotes', 'addMyCustomerNote', 'deleteMyCustomerNote',
  'lookupMyCustomerVatId',
];

List<Json> _faelle(String endpunkt) => ((_kasse[endpunkt] as Json)['cases'] as List)
    .cast<Json>()
    .where((f) => !(f['params'] as Map).containsKey(r'$body'))
    .toList();

Json _fall(String endpunkt, String name) => _faelle(endpunkt).firstWhere((f) => f['case'] == name);
Json _beleg(List<Json> liste, String name) => liste.firstWhere((f) => f['name'] == name);

http.Response _antwort(Json f) => http.Response.bytes(
      utf8.encode(jsonEncode(f['response'])),
      f['httpStatus'] as int,
      headers: {
        'content-type': 'application/json',
        for (final e in (f['headers'] as Map).cast<String, String>().entries) e.key.toLowerCase(): e.value,
      },
    );

Json _erfolg(Json daten) => {
      'httpStatus': 200,
      'headers': {'Kasseneck-Api-Version': 'v3'},
      'response': {'status': 'success', 'message': '', 'data': daten},
    };

RegisterTransport _transport(http.Client client) => RegisterTransport(
      idToken: () async => 'eyJ-ID',
      sessionId: () async => 'sess-1',
      cashregisterId: 'KASSE1',
      httpClient: client,
    );

/// Ein Kassen-Client, der jede Anfrage mit [fall] beantwortet; [log] sammelt die Parameter ohne die Kasse der Anmeldung.
RegisterReceiptClient _client(Json fall, List<Json> log, {List<Uri>? wege}) => RegisterReceiptClient(_transport(MockClient((r) async {
      wege?.add(r.url);
      log.add(((jsonDecode(r.body) as Map)['params'] as Json)..remove('cashregisterId'));
      return _antwort(fall);
    })));

PosCustomerInput _eingabe(Map<dynamic, dynamic> j) {
  // `null` am Draht leert ein Feld; in Dart steht dafuer der leere Text.
  String? t(String f) => j.containsKey(f) ? (j[f] as String? ?? '') : null;
  return PosCustomerInput(
    type: j['type'] as String?, name: t('name'), phone: t('phone'), street: t('street'), houseNumber: t('houseNumber'),
    zip: t('zip'), city: t('city'), country: t('country'), vatId: t('vatId'), printOnReceipt: j['printOnReceipt'] as bool?,
  );
}

Future<Object?> _rufe(RegisterReceiptClient c, String endpunkt, Json p) async => switch (endpunkt) {
      'searchMyCustomers' => await c.searchMyCustomers(query: p['query'] as String?),
      'saveMyCustomer' => await c.saveMyCustomer(
          customerId: p['customerId'] as String?,
          customer: _eingabe(p['customer'] as Map),
          idempotencyKey: p['idempotencyKey'] as String?),
      'listMyCustomerNotes' => await c.listMyCustomerNotes(customerId: p['customerId'] as String),
      'addMyCustomerNote' => await c.addMyCustomerNote(
          customerId: p['customerId'] as String,
          text: p['text'] as String? ?? '',
          idempotencyKey: p['idempotencyKey'] as String?),
      'deleteMyCustomerNote' =>
        await c.deleteMyCustomerNote(customerId: p['customerId'] as String, noteId: p['noteId'] as String),
      'lookupMyCustomerVatId' => await c.lookupMyCustomerVatId(vatId: p['vatId'] as String),
      _ => throw StateError(endpunkt),
    };

/// Das Gelesene wieder als Draht: so faellt jedes Feld auf, das der Leser verliert.
Object? _draht(Object? w) => switch (w) {
      PosCustomer k => k.toJson(),
      CustomerNote n => n.toJson(),
      CustomerVatLookup v => v.toJson(),
      List l => [for (final e in l) _draht(e)],
      CustomerLastNote n => n.toJson(),
      _ => w,
    };

final _anfragefehler = throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'request'));
final _antwortfehler = throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'response'));

PosCustomer _firma({String? vatId = 'ATU12345675'}) => PosCustomer(
      id: 'k1', type: 'company', name: 'Max Hollerer GmbH', street: 'Lindengasse', houseNumber: '7', zip: '8010',
      city: 'Graz', vatId: vatId,
    );

void main() {
  group('Aufrufe am Vertrag', () {
    test('jeder Erfolgsfall sendet die Parameter des Falls und liest jedes Feld der Antwort', () async {
      var n = 0;
      for (final endpunkt in _endpunkte) {
        for (final f in _faelle(endpunkt).where((f) => f['response']['status'] == 'success')) {
          final log = <Json>[];
          final wege = <Uri>[];
          final ergebnis = await _rufe(_client(f, log, wege: wege), endpunkt, f['params'] as Json);
          final grund = '$endpunkt/${f['case']}';
          expect(log, [f['params']], reason: grund);
          expect(wege.single.toString(), 'https://kasse.kasseneck.at/api/v3/$endpunkt', reason: grund);
          final d = f['response']['data'] as Json;
          final soll = switch (endpunkt) {
            'searchMyCustomers' => d['customers'],
            'saveMyCustomer' => d['customer'],
            'listMyCustomerNotes' => d['notes'],
            'addMyCustomerNote' => d['note'],
            'deleteMyCustomerNote' => d['lastNote'],
            _ => d,
          };
          expect(_draht(ergebnis), soll, reason: grund);
          n++;
        }
      }
      expect(n, greaterThanOrEqualTo(11));
      expect(customerTypes, ['private', 'company']);
      expect(customerVatLookupStatuses, ['valid', 'invalid', 'no_answer']);
    });

    test('jeder Fehlerfall wird am Code erkannt; vor dem Senden abgewiesen wird nur die Notiz ohne Text', () async {
      final abgewiesen = <String>[];
      for (final endpunkt in _endpunkte) {
        for (final f in _faelle(endpunkt).where((f) => f['response']['status'] == 'error')) {
          final log = <Json>[];
          Object? fehler;
          try {
            await _rufe(_client(f, log), endpunkt, f['params'] as Json);
          } catch (e) {
            fehler = e;
          }
          final grund = '$endpunkt/${f['case']}';
          if (log.isEmpty) {
            expect(fehler, isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'request'), reason: grund);
            abgewiesen.add(grund);
            continue;
          }
          expect(isPosError(fehler, f['response']['code'] as String), isTrue, reason: '$grund: $fehler');
        }
      }
      expect(abgewiesen, ['addMyCustomerNote/text_missing']);
      for (final c in ['customers_disabled', 'customer_not_found', 'note_not_found', 'not_permitted', 'vat_lookup_limit']) {
        expect(posErrorCodes, contains(c));
      }
      try {
        await _rufe(_client(_fall('saveMyCustomer', 'name_missing'), []), 'saveMyCustomer',
            _fall('saveMyCustomer', 'name_missing')['params'] as Json);
        fail('muss werfen');
      } on KasseneckApiError catch (e) {
        expect(posFieldErrors(e).map((f) => f.field), ['customer.name']);
      }
    });

    test('fehlende Kennungen werfen vor dem Senden', () async {
      final log = <Json>[];
      final c = _client(_fall('saveMyCustomer', 'success_new'), log);
      const livia = PosCustomerInput(type: 'private', name: 'Livia Lindmayr');
      final falsch = <String, Future<Object?> Function()>{
        'Notizen ohne Kunde': () => c.listMyCustomerNotes(customerId: ''),
        'Notiz ohne Kunde': () => c.addMyCustomerNote(customerId: ' ', text: '6/0'),
        'Notiz nur Leerraum': () => c.addMyCustomerNote(customerId: 'k1', text: '  '),
        'Notiz zu lang': () => c.addMyCustomerNote(customerId: 'k1', text: 'x' * (customerNoteMax + 1)),
        'Loeschen ohne Kunde': () => c.deleteMyCustomerNote(customerId: '', noteId: 'n1'),
        'Loeschen ohne Notiz': () => c.deleteMyCustomerNote(customerId: 'k1', noteId: ''),
        'Speichern mit leerer Kennung': () => c.saveMyCustomer(customerId: '', customer: livia),
        'Schluessel leer': () => c.saveMyCustomer(customer: livia, idempotencyKey: ''),
        'Schluessel zu lang': () => c.addMyCustomerNote(customerId: 'k1', text: '6/0', idempotencyKey: 'x' * 121),
        'UID fehlt': () => c.lookupMyCustomerVatId(vatId: ''),
      };
      for (final e in falsch.entries) {
        await expectLater(e.value(), _anfragefehler, reason: e.key);
      }
      expect(log, isEmpty);
    });

    test('Eingabe: was nicht genannt ist, geht nicht hinaus; der leere Text leert das Feld (null am Draht)', () async {
      final log = <Json>[];
      final c = _client(_fall('saveMyCustomer', 'success_new'), log);
      await c.saveMyCustomer(customer: const PosCustomerInput(type: 'private', name: 'Mirela Weinzierl', street: ''));
      expect(log.single, {
        'customer': {'type': 'private', 'name': 'Mirela Weinzierl', 'street': null},
      });
      log.clear();
      await c.saveMyCustomer(customerId: 'k1', customer: const PosCustomerInput(printOnReceipt: false));
      expect(log.single, {'customerId': 'k1', 'customer': {'printOnReceipt': false}});
    });

    test('unbrauchbare Antworten werfen, ein unbekannter Wert eines neueren Servers nicht', () async {
      for (final d in <Json>[
        {},
        {'customers': {}},
        {'customers': [{'name': 'ohne Kennung'}]},
        {'customers': [null]},
      ]) {
        await expectLater(_client(_erfolg(d), []).searchMyCustomers(), _antwortfehler, reason: '$d');
      }
      await expectLater(_client(_erfolg({}), []).lookupMyCustomerVatId(vatId: 'ATU12345675'), _antwortfehler);
      await expectLater(_client(_erfolg({}), []).saveMyCustomer(customer: const PosCustomerInput(name: 'A')), _antwortfehler);
      await expectLater(_client(_erfolg({}), []).addMyCustomerNote(customerId: 'k1', text: '6/0'), _antwortfehler);
      final neu = await _client(
          _erfolg({
            'customers': [{'id': 'k9', 'name': "Blumen G'schenk e.U.", 'type': 'association', 'neu': 1}],
          }),
          []).searchMyCustomers();
      expect(neu.single.toJson(), {
        'id': 'k9', 'type': 'association', 'name': "Blumen G'schenk e.U.", 'phone': null, 'street': null,
        'houseNumber': null, 'zip': null, 'city': null, 'country': 'AT', 'vatId': null, 'printOnReceipt': false,
        'lastNote': null,
      });
    });

    test('UID-Suche: eine halbe Anschrift ist keine', () async {
      final ganz = {'street': 'Lindengasse', 'houseNumber': '7', 'zip': '8010', 'city': 'Graz'};
      Future<CustomerVatLookup> mit(Object? a) => _client(
              _erfolg({'status': 'valid', 'vatId': 'ATU12345675', 'name': 'Max Hollerer GmbH', 'country': 'AT', 'address': a, 'addressText': 'Lindengasse 7\n8010 Graz'}),
              [])
          .lookupMyCustomerVatId(vatId: 'ATU12345675');
      expect((await mit(ganz)).address?.toJson(), ganz);
      final halb = await mit({...ganz}..remove('city'));
      expect(halb.address, isNull);
      expect(halb.addressText, 'Lindengasse 7\n8010 Graz');
    });

    test('Anlegen und Notizen haben nach einem Abbruch einen unklaren Ausgang, Lesen und UID-Suche nicht', () async {
      final c = RegisterReceiptClient(_transport(MockClient((_) async => throw http.ClientException('weg'))));
      Future<Object> fehler(Future<Object?> f) async {
        try {
          await f;
        } catch (e) {
          return e;
        }
        fail('muss werfen');
      }

      expect(isOutcomeUnknown(await fehler(c.saveMyCustomer(customer: const PosCustomerInput(type: 'private', name: 'Livia Lindmayr')))), isTrue);
      expect(isOutcomeUnknown(await fehler(c.addMyCustomerNote(customerId: 'k1', text: '6/0'))), isTrue);
      expect(isOutcomeUnknown(await fehler(c.searchMyCustomers())), isFalse);
      expect([for (final e in _endpunkte) isUnknownOutcomeCall(e)], [false, true, false, true, true, false]);
    });
  });

  group('Am Beleg: Zeilen und Hinweis', () {
    String land(String code) => const {'DE': 'Deutschland'}[code] ?? code;
    PosCustomer kunde(Object? j) => PosCustomer.fromJson({'id': 'k1', ...(j as Map).cast<String, dynamic>()});

    test('jeder Prueffall des Servers, wie der Server ihn druckt', () {
      final faelle = (_prueffaelle['lineCases'] as List).cast<Json>();
      expect(faelle.length, greaterThanOrEqualTo(10));
      for (final f in faelle) {
        expect(
            receiptCustomerLines(kunde(f['customer']),
                print: f['print'] as bool, amountCents: f['amountCents'] as int, countryName: land),
            f['lines'],
            reason: f['name'] as String);
      }
    });

    test('ohne Laendernamen steht der Code', () {
      const k = PosCustomer(
          id: 'k1', type: 'company', name: 'Max Hollerer GmbH', street: 'Fő utca', houseNumber: '7', zip: '1011',
          city: 'Budapest', country: 'hu');
      expect(receiptCustomerLines(k, print: true, amountCents: 100),
          ['Max Hollerer GmbH', 'Fő utca 7', '1011 Budapest', 'HU']);
    });

    test('Hinweis: jeder gemeinsame Prueffall, dazu die Grenze von 10.000 Euro', () {
      final faelle = (_prueffaelle['hintCases'] as List).cast<Json>();
      expect(faelle.length, greaterThanOrEqualTo(8));
      for (final f in faelle) {
        expect(
            receiptCustomerHint(
                    customer: f['customer'] == null ? null : kunde(f['customer']),
                    print: f['print'] as bool,
                    amountCents: f['amountCents'] as int)
                ?.code,
            f['hint'],
            reason: f['name'] as String);
      }
      ReceiptCustomerHint? h(PosCustomer? k, int cent) => receiptCustomerHint(customer: k, print: k != null, amountCents: cent);
      expect(h(_firma(), 1000001), isNull);
      expect(h(_firma(vatId: null), 1000000), isNull);
      expect(h(_firma(vatId: null), 1000001), ReceiptCustomerHint.vatIdMissing);
      expect(h(null, -50000), isNull);
    });

    test('Saetze der Hinweise stehen im gemeinsamen Katalog', () {
      expect([for (final h in ReceiptCustomerHint.values) messageText(h.messageKey)], [
        'Über 400 €: Braucht der Kunde eine Rechnung?',
        'Über 400 €: Für die Rechnung fehlt die Anschrift.',
        'Über 10.000 €: Für die Rechnung fehlt die UID.',
      ]);
    });
  });

  group('Schalter „Kunden an der Kasse“', () {
    test('optional; fehlt er oder ist er kein Wahrheitswert, gilt aus', () {
      expect(posBusinessOptionalFields, contains('customers'));
      expect(const PosBusinessSettings().toJson().containsKey('customers'), isFalse);
      expect(posCustomersEnabled(null), isFalse);
      expect(posCustomersEnabled(const PosBusinessSettings()), isFalse);
      for (final (w, soll) in <(Object?, bool)>[(true, true), (false, false), ('ja', false), (1, false), (null, false)]) {
        final b = PosBusinessSettings.fromJson({'customers': w});
        expect(posCustomersEnabled(b), soll, reason: '$w');
        expect(b.toJson()['customers'], w is bool ? w : null, reason: '$w');
      }
    });

    test('merge setzt, ersetzt und entfernt; alles andere wirft', () {
      final b = const PosBusinessSettings().merge(const {'customers': true});
      expect(posCustomersEnabled(b), isTrue);
      expect(b.merge(const {'customers': null}).customers, isNull);
      expect(() => b.merge(const {'customers': 'ja'}), throwsArgumentError);
    });

    test('saveBusiness sendet den Wahrheitswert', () async {
      final log = <Json>[];
      final c = PosSettingsClient(
          _transport(MockClient((r) async {
            log.add((jsonDecode(r.body) as Map)['params'] as Json);
            return _antwort(_erfolg({
              'business': {...const PosBusinessSettings().toJson(), 'customers': true},
            }));
          })),
          deviceId: 'dev_pin');
      expect(posCustomersEnabled(await c.saveBusiness(const {'customers': true})), isTrue);
      expect(log.single['business'], {'customers': true});
      await expectLater(c.saveBusiness(const {'customers': 'ja'}), _anfragefehler);
      expect(log, hasLength(1));
    });
  });

  group('Verkauf mit Kunden', () {
    final ware = [KasseneckItem.fromJson(const {'name': 'Beratung', 'quantity': 1, 'unitPriceCents': 42500, 'vatRate': 20})];
    const zahlung = [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: 42500)];

    test('customerId und printCustomer gehen hinaus, der Beleg traegt den eingefrorenen Kunden', () async {
      final f = _beleg(_belege, 'sale_with_customer');
      final log = <Json>[];
      final beleg = await _client(f, log)
          .sell(items: ware, payments: zahlung, customerId: f['params']['customerId'] as String, printCustomer: true);
      expect(log.single['customerId'], f['params']['customerId']);
      expect(log.single['printCustomer'], isTrue);
      expect(beleg.customer!.toJson(), f['response']['data']['receipt']['customer']);
      expect(beleg.customer!.vatId, 'ATU12345675');
      expect(beleg.customerDetails, ['Max Hollerer GmbH', 'Lindengasse 7', '8010 Graz', 'UID: ATU12345675']);
      // Abgelegt und wieder gelesen bleibt er stehen.
      expect(KasseneckReceipt.fromJson(beleg.toJson()).customer!.toJson(), beleg.customer!.toJson());
    });

    test('nicht auf dem Beleg: nur Kennung und printed false', () async {
      final f = _beleg(_belege, 'sale_with_customer_not_printed');
      final beleg = await _client(f, []).sell(items: ware, payments: zahlung, customerId: 'k1');
      expect(beleg.customer!.toJson().keys.toSet(), {'id', 'printed'});
      expect(beleg.customer!.printed, isFalse);
    });

    test('ohne Kunden: weder Parameter noch Feld am Beleg', () async {
      final log = <Json>[];
      final beleg = await _client(_beleg(_belege, 'sale_cash_tendered'), log).sell(items: ware, payments: zahlung);
      expect(log.single.keys, isNot(anyOf(contains('customerId'), contains('printCustomer'))));
      expect(beleg.customer, isNull);
      expect(beleg.toReceiptJson().containsKey('customer'), isFalse);
    });

    test('was der Server sicher abweist, geht nicht hinaus', () async {
      final log = <Json>[];
      final c = _client(_beleg(_belege, 'sale_cash_tendered'), log);
      await expectLater(
          c.sell(items: ware, payments: zahlung, customerId: 'k1', customerLines: ['Livia Lindmayr']), _anfragefehler);
      await expectLater(c.sell(items: ware, payments: zahlung, customerId: ' '), _anfragefehler);
      await expectLater(c.sell(items: ware, payments: zahlung, printCustomer: true), _anfragefehler);
      expect(log, isEmpty);
    });

    test('mit api_key (sellReceipt) dasselbe', () async {
      final log = <Json>[];
      final f = _beleg(_belege, 'sale_with_customer');
      final c = api.KasseneckApi(
        apiKey: 'kr_test_GEHEIM',
        cashregisterToken: 'cb_test_GEHEIM',
        httpClient: MockClient((r) async {
          log.add((jsonDecode(r.body) as Map)['params'] as Json);
          return _antwort(f);
        }),
      );
      final beleg = await c.sellReceipt(items: ware, payments: zahlung, customerId: 'k1', printCustomer: false);
      expect(log.single['customerId'], 'k1');
      expect(log.single['printCustomer'], isFalse);
      expect(beleg!.customer!.name, 'Max Hollerer GmbH');
      await expectLater(
          c.sellReceipt(items: ware, payments: zahlung, customerId: 'k1', customerDetails: ['Livia Lindmayr']), _anfragefehler);
      await expectLater(c.sellReceipt(items: ware, payments: zahlung, customerId: ''), _anfragefehler);
      await expectLater(c.sellReceipt(items: ware, payments: zahlung, printCustomer: true), _anfragefehler);
      expect(log, hasLength(1));
    });

    test('die neuen Codes sind bekannt und kommen am Fehler an', () async {
      for (final (name, code) in [
        ('error_customer_not_found', 'customer_not_found'),
        ('error_customer_details_conflict', 'customer_details_conflict'),
      ]) {
        await expectLater(
            _client(_beleg(_belege, name), []).sell(items: ware, payments: zahlung, customerId: 'k1'),
            throwsA(isA<KasseneckApiError>().having((e) => e.code, 'code', code)),
            reason: name);
        expect(isReceiptErrorCode(code), isTrue);
      }
      expect(isReceiptErrorCode('customer_not_allowed'), isTrue);
    });

    test('Storno: derselbe Kunde wie am Original; Unlesbares ist kein Kunde', () {
      final d = _beleg(_storno, 'cancel_sale_with_customer')['response']['data'] as Json;
      final beleg = KasseneckReceipt.fromJson(d);
      expect(beleg.customer!.toJson(), d['receipt']['customer']);
      for (final kaputt in <Object?>[null, 'x', <String, dynamic>{}, {'id': ''}, <Object?>[]]) {
        final r = {...d, 'receipt': {...d['receipt'] as Json, 'customer': kaputt}};
        expect(KasseneckReceipt.fromJson(r).customer, isNull, reason: '$kaputt');
      }
    });
  });
}
