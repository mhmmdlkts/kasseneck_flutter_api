import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/invoice.dart';
import 'package:kasseneck_api/src/aufrufe.dart';

/// Der Rechnungs-Client gegen den Vertrag des JS-Zwillings.
///
/// Zwei Arten von Prüfung: die Listen des Vertrags (Codes, Gründe,
/// Einrichtungspunkte …) werden in **beide** Richtungen verglichen — ein Wert zu
/// viel ist hier ebenso ein Fehler wie einer zu wenig. Und die Beispielanfragen
/// des Vertrags laufen durch die Modelle und müssen unverändert beim Server
/// ankommen.

const _apiKey = 'kr_test_Beispielschluessel0123456789';

Map<String, dynamic> _json(String pfad) =>
    jsonDecode(File(pfad).readAsStringSync()) as Map<String, dynamic>;

final _rechnung = {
  'id': 'inv1',
  'number': '2026-0042',
  'docType': 'invoice',
  'status': 'final',
  'invoiceDate': '2026-09-15',
  'dueDate': '2026-09-29',
  'customerId': 'k1',
  'totals': {
    'netCents': 10000,
    'vatCents': 2000,
    'grossCents': 12000,
    'byRate': [
      {'rate': 20, 'netCents': 10000, 'vatCents': 2000},
    ],
  },
  'einvoice': {'level': 'full', 'formats': ['UBL', 'Factur-X'], 'missing': []},
  'statusUrl': 'https://mein.kasseneck.at/r/abc',
  'statusPassword': 'XK4P',
  'metadata': {'bestellung': '4711'},
};

Map<String, dynamic> _erfolg(Object? daten) => {'status': 'success', 'message': '', 'data': daten};
Map<String, dynamic> _fehler(String meldung, String code, [Map<String, dynamic> daten = const {}]) =>
    {'status': 'error', 'message': meldung, 'code': code, 'data': {'code': code, ...daten}};

({InvoiceApi api, List<http.Request> log}) _apiMit(List<Object> antworten, {Duration? timeout}) {
  final log = <http.Request>[];
  var i = 0;
  final mock = MockClient((request) async {
    log.add(request);
    final antwort = antworten[i < antworten.length ? i : antworten.length - 1];
    i += 1;
    if (antwort is http.Response) return antwort;
    if (antwort is Future<http.Response> Function()) return antwort();
    return http.Response.bytes(utf8.encode(jsonEncode(antwort)), 200, headers: {'content-type': 'application/json', 'kasseneck-api-version': 'v3'});
  });
  return (api: InvoiceApi(apiKey: _apiKey, httpClient: mock, timeout: timeout), log: log);
}

Map<String, dynamic> _params(http.Request r) => (jsonDecode(r.body) as Map<String, dynamic>)['params'] as Map<String, dynamic>;

void main() {
  group('Vertrag', () {
    final vertrag = _json('test/fixtures/vertrag/surface.json');
    final listen = vertrag['invoice'] as Map<String, dynamic>;
    final hier = <String, List<Object>>{
      'invoiceEndpoints': invoiceCalls,
      'invoiceErrorCodes': invoiceErrorCodes,
      'creditNoteReasons': creditNoteReasons,
      'taxSchemes': taxSchemes,
      'priceModes': priceModes,
      'vatRates': vatRates,
      'customerTypes': customerTypes,
      'invoiceListStatus': invoiceListStatus,
      'docTypes': docTypes,
      'einvoiceFormats': einvoiceFormats,
      'invoiceSetupRequirements': invoiceSetupRequirements,
      'invoiceLanguages': invoiceLanguages,
      'invoiceUnits': invoiceUnits,
      'invoicePaymentMethods': invoicePaymentMethods,
      'itemKinds': itemKinds,
      'invoiceNoticeCodes': invoiceNoticeCodes,
      'zeroRatedTaxSchemes': zeroRatedTaxSchemes,
      'einvoiceMissingCodes': einvoiceMissingCodes,
      'writeOffReasonCodes': writeOffReasonCodes,
      'invoiceRequestErrorCodes': invoiceRequestErrorCodes,
      'returnDispositions': returnDispositions,
    };

    test('jede Liste des Vertrags gibt es hier, und keine mehr', () {
      expect(hier.keys.toSet(), listen.keys.toSet());
    });

    test('jede Liste stimmt Wert für Wert und in der Reihenfolge', () {
      for (final e in hier.entries) {
        expect(e.value, listen[e.key], reason: 'invoice.${e.key}');
      }
    });

    test('jeder Rechnungs-Aufruf steht in Aufrufe.alle', () {
      for (final name in invoiceCalls) {
        expect(Aufrufe.alle, contains(name));
      }
    });

    test('dieselbe Paketversion wie die Anheftung', () {
      final schema = _json('test/fixtures/vertrag/invoice-api.schema.json');
      expect(schema['package'], vertrag['version']);
      expect((schema['endpoints'] as Map).keys.toList(), invoiceCalls);
      expect(schema['codes'], invoiceErrorCodes);
    });
  });

  group('Beispielanfragen des Vertrags', () {
    final ordner = Directory('test/fixtures/vertrag/invoice-api-examples');
    final gute = ordner
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .map((f) => jsonDecode(f.readAsStringSync()) as Map<String, dynamic>)
        .where((b) => (b['expected'] as Map)['ok'] == true)
        .toList();

    test('es gibt gültige Beispiele für die Modelle', () {
      expect(gute.map((b) => b['endpoint']).toSet(), containsAll(['issueInvoice', 'createCustomer', 'createCreditNote']));
    });

    test('jede gültige Anfrage geht unverändert an den Server', () async {
      for (final b in gute) {
        final aufruf = b['endpoint'] as String;
        final anfrage = b['request'] as Map<String, dynamic>;
        final antwort = _erfolg({
          'invoice': _rechnung,
          'creditNote': _rechnung,
          'customer': {'id': 'k1', 'type': 'company', 'name': 'X', 'country': 'AT'},
          'replayed': false,
          'remainingCents': 0,
          'ready': true,
          'environment': 'live',
          'missing': [],
          'brands': [],
          'payment': {'id': 'z1', 'amountCents': 12000, 'paidAt': '2026-09-20', 'method': 'transfer', 'reference': null},
          'original': {'id': 'inv1', 'status': 'cancelled'},
          'originalPaidCents': 0,
        });
        final (:api, :log) = _apiMit([antwort]);
        switch (aufruf) {
          case 'issueInvoice':
            await api.issueInvoice(IssueInvoiceRequest.fromJson(anfrage));
          case 'createCreditNote':
            await api.createCreditNote(CreditNoteRequest.fromJson(anfrage));
          case 'cancelInvoice':
            await api.cancelInvoice(
              idempotencyKey: anfrage['idempotencyKey'] as String,
              invoiceId: anfrage['invoiceId'] as String,
              reason: anfrage['reason'] as String,
              note: anfrage['note'] as String?,
              returnDisposition: anfrage['returnDisposition'] as String?,
            );
          case 'createCustomer':
            await api.createCustomer(CustomerInput.fromJson(anfrage['customer'] as Map<String, dynamic>));
          case 'getInvoiceSetupStatus':
            await api.getInvoiceSetupStatus();
          case 'listBrands':
            await api.listBrands();
          case 'recordInvoicePayment':
            await api.recordInvoicePayment(RecordPaymentRequest(
              idempotencyKey: anfrage['idempotencyKey'] as String,
              invoiceId: anfrage['invoiceId'] as String,
              method: anfrage['method'] as String,
              amountCents: anfrage['amountCents'] as int?,
              paidAt: anfrage['paidAt'] as String?,
              reference: anfrage['reference'] as String?,
            ));
          default:
            fail('Beispiel für $aufruf ohne Testweg');
        }
        expect(log.single.url.toString(), 'https://api.kasseneck.at/v3/$aufruf');
        expect(_params(log.single), anfrage, reason: '${b['description']}');
      }
    });

    test('die Lager-Beispiele laufen mit (Issue 85)', () {
      final namen = gute.map((b) => b['request']).map(jsonEncode).toList();
      expect(namen.where((n) => n.contains('"stockLocationId"')), isNotEmpty);
      expect(namen.where((n) => n.contains('"articleId"')).length, greaterThanOrEqualTo(2));
      expect(namen.where((n) => n.contains('"returnDisposition"')), isNotEmpty);
      expect(namen.where((n) => n.contains('"reservationId"')), isNotEmpty);
      expect(namen.where((n) => n.contains('"acceptVatIdRisk"')), isNotEmpty);
    });

    // Die ungueltigen Lager-Beispiele: wie im JS-Zwilling prueft das Paket die
    // Lagerfelder nicht selbst. Die Anfrage geht unveraendert hinaus, die
    // Feldfehler des Servers (`validation`) kommen lesbar zurueck.
    final lagerFehler = {
      for (final f in ordner.listSync().whereType<File>().where((f) => f.path.endsWith('.json')))
        if (jsonDecode(f.readAsStringSync()) case final Map<String, dynamic> b
            when (b['expected'] as Map)['ok'] == false &&
                RegExp(r'"(articleId|stockLocationId|returnDisposition|reservationId)"').hasMatch(jsonEncode(b['request'])))
          f.uri.pathSegments.last: b,
    };

    test('die ungültigen Lager-Beispiele sind die erwarteten sechs', () {
      expect(lagerFehler.keys.toSet(), {
        'cancel-error-return-disposition.json',
        'credit-error-return-disposition.json',
        'issue-error-return-disposition.json',
        'issue-error-stock-id.json',
        'issue-error-reservation-article.json',
        'credit-error-reservation.json',
      });
    });

    test('ungültige Lager-Beispiele: gehen unverändert hinaus, Feldfehler des Servers lesbar', () async {
      for (final MapEntry(key: datei, value: b) in lagerFehler.entries) {
        final anfrage = b['request'] as Map<String, dynamic>;
        final felder = ((b['expected'] as Map)['fields'] as List).cast<String>();
        final (:api, :log) = _apiMit([
          _fehler('Bitte Eingaben prüfen.', 'validation', {
            'errors': [for (final f in felder) {'field': f, 'message': 'ungültig'}],
          }),
        ]);
        final Future<Object?> aufruf = switch (b['endpoint']) {
          'cancelInvoice' => api.cancelInvoice(
              idempotencyKey: anfrage['idempotencyKey'] as String,
              invoiceId: anfrage['invoiceId'] as String,
              reason: anfrage['reason'] as String,
              note: anfrage['note'] as String?,
              returnDisposition: anfrage['returnDisposition'] as String?,
            ),
          // Eine Reservierung an einer Gutschrift laesst sich nur mit einer
          // Ausstellposition bauen; auch sie geht unveraendert hinaus, abweisen
          // tut der Server.
          'createCreditNote' when datei == 'credit-error-reservation.json' => api.createCreditNote(CreditNoteRequest(
              idempotencyKey: anfrage['idempotencyKey'] as String,
              invoiceId: anfrage['invoiceId'] as String,
              reason: anfrage['reason'] as String,
              items: [for (final p in anfrage['items'] as List) IssueInvoiceItemInput.fromJson(p as Map<String, dynamic>)],
            )),
          'createCreditNote' => api.createCreditNote(CreditNoteRequest.fromJson(anfrage)),
          // Eine Rueckgabe-Wahl an einer Rechnungsposition laesst sich nur mit
          // einer Gutschriftsposition bauen; sie geht ebenso unveraendert hinaus.
          'issueInvoice' when datei == 'issue-error-return-disposition.json' => api.issueInvoice(IssueInvoiceRequest(
              idempotencyKey: anfrage['idempotencyKey'] as String,
              priceMode: anfrage['priceMode'] as String,
              serviceStart: anfrage['serviceStart'] as String,
              items: [for (final p in anfrage['items'] as List) CreditNoteItemInput.fromJson(p as Map<String, dynamic>)],
            )),
          'issueInvoice' => api.issueInvoice(IssueInvoiceRequest.fromJson(anfrage)),
          final x => throw StateError('kein Testweg für $x'),
        };
        final fehler = await aufruf.then<Object?>((_) => null, onError: (Object e) => e);
        expect(_params(log.single), anfrage, reason: datei);
        expect(invoiceErrorCode(fehler), (b['expected'] as Map)['code'], reason: datei);
        expect(invoiceFieldErrors(fehler).map((e) => e.field).toList(), felder, reason: datei);
      }
    });
  });

  group('Aufrufe', () {
    test('issueInvoice: Bearer ohne Kassen-Token, Ergebnis gelesen', () async {
      final (:api, :log) = _apiMit([_erfolg({'invoice': _rechnung, 'replayed': true})]);
      final ergebnis = await api.issueInvoice(const IssueInvoiceRequest(
        idempotencyKey: 'bestellung-4711',
        customerId: 'k1',
        taxScheme: 'normal',
        priceMode: 'net',
        serviceStart: '2026-09-15',
        items: [InvoiceItemInput(description: 'Beratung', quantity: 2, unitPriceCents: 5000, vatRate: 20)],
      ));
      expect(log.single.headers['Authorization'], 'Bearer $_apiKey');
      expect(log.single.headers.containsKey('cashregister-token'), isFalse);
      expect(ergebnis.replayed, isTrue);
      expect(ergebnis.invoice.number, '2026-0042');
      expect(ergebnis.invoice.totals.grossCents, 12000);
      expect(ergebnis.invoice.totals.byRate.single.rate, 20);
      expect(ergebnis.invoice.metadata, {'bestellung': '4711'});
      expect(ergebnis.invoice.einvoiceLevel, 'full');
    });

    test('eine Antwort ohne die zugesagte Rechnung ist ein Antwortfehler', () async {
      final (:api, log: _) = _apiMit([_erfolg({'replayed': false})]);
      await expectLater(
        api.issueInvoice(const IssueInvoiceRequest(
            idempotencyKey: 'k', taxScheme: 'normal', priceMode: 'net', serviceStart: '2026-09-15', items: [])),
        throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'response')),
      );
    });

    test('getInvoice: Detailfelder gelesen, genau eine Kennung verlangt', () async {
      final detail = {
        ..._rechnung,
        'items': [
          {'description': 'Beratung', 'subtitle': '', 'quantity': 2, 'unit': 'Std', 'unitPriceCents': 5000, 'vatRate': 20, 'discountPct': 0},
        ],
        'paidCents': 0,
        'openCents': 12000,
        'overdue': false,
        'creditNotes': [
          {'id': 'g1', 'number': '2026-0043', 'grossCents': 2400},
        ],
      };
      final (:api, :log) = _apiMit([_erfolg({'invoice': detail})]);
      final r = await api.getInvoice(number: '2026-0042');
      expect(_params(log.single), {'number': '2026-0042'});
      expect(r.items!.single.unitPriceCents, 5000);
      expect(r.openCents, 12000);
      expect(r.creditNotes!.single.grossCents, 2400);
      expect(() => api.getInvoice(), throwsA(isA<KasseneckValidationError>()));
      expect(() => api.getInvoice(invoiceId: 'a', number: 'b'), throwsA(isA<KasseneckValidationError>()));
    });

    test('cancelInvoice und createCreditNote lesen ihre Ergebnisse', () async {
      final (:api, log: _) = _apiMit([
        _erfolg({'creditNote': {..._rechnung, 'docType': 'credit_note'}, 'original': {'id': 'inv1', 'status': 'cancelled'}, 'originalPaidCents': 500, 'replayed': false}),
        _erfolg({'creditNote': {..._rechnung, 'docType': 'credit_note'}, 'remainingCents': 9600, 'replayed': false}),
      ]);
      final storno = await api.cancelInvoice(idempotencyKey: 's1', invoiceId: 'inv1', reason: 'cancellation');
      expect((storno.originalId, storno.originalStatus, storno.originalPaidCents), ('inv1', 'cancelled', 500));
      final gutschrift = await api.createCreditNote(const CreditNoteRequest(
        idempotencyKey: 'g1',
        invoiceId: 'inv1',
        reason: 'price_reduction',
        items: [InvoiceItemInput(description: 'Nachlass', quantity: 1, unitPriceCents: 2000, vatRate: 20)],
      ));
      expect(gutschrift.remainingCents, 9600);
      expect(gutschrift.creditNote.docType, 'credit_note');
    });

    test('Kunden: anlegen, suchen, ändern', () async {
      final kunde = {'id': 'k1', 'type': 'company', 'name': 'Café Muster GmbH', 'country': 'AT', 'vatId': 'ATU12345675', 'externalId': 'shop-4711'};
      final (:api, :log) = _apiMit([
        _erfolg({'customer': kunde}),
        _erfolg({'customers': [kunde], 'nextCursor': 'c2'}),
        _erfolg({'customer': {...kunde, 'city': 'Graz'}}),
      ]);
      final angelegt = await api.createCustomer(
        const CustomerInput(type: 'company', name: 'Café Muster GmbH', country: 'AT', externalId: 'shop-4711'),
        idempotencyKey: 'kunde-1',
      );
      expect(_params(log[0]), {
        'customer': {'type': 'company', 'name': 'Café Muster GmbH', 'country': 'AT', 'externalId': 'shop-4711'},
        'idempotencyKey': 'kunde-1',
      });
      expect(angelegt.vatId, 'ATU12345675');
      final seite = await api.searchCustomers(name: 'cafe', limit: 10);
      expect(_params(log[1]), {'name': 'cafe', 'limit': 10});
      expect((seite.customers.single.id, seite.nextCursor), ('k1', 'c2'));
      final geaendert = await api.updateCustomer('k1', {'city': 'Graz'});
      expect(_params(log[2]), {'customerId': 'k1', 'customer': {'city': 'Graz'}});
      expect(geaendert.city, 'Graz');
    });

    test('listInvoices schickt nur gesetzte Filter', () async {
      final (:api, :log) = _apiMit([_erfolg({'invoices': [_rechnung], 'nextCursor': null})]);
      final seite = await api.listInvoices(status: 'open', limit: 2);
      expect(_params(log.single), {'status': 'open', 'limit': 2});
      expect((seite.invoices.single.id, seite.nextCursor), ('inv1', null));
    });

    test('getInvoicePdf liefert die Bytes, ein Fehler kommt als Fachfehler', () async {
      final pdf = utf8.encode('%PDF-1.7\n…');
      final (:api, :log) = _apiMit([
        http.Response.bytes(pdf, 200, headers: {'content-type': 'application/pdf', 'kasseneck-api-version': 'v3'}),
        _fehler('Rechnung nicht gefunden.', 'invoice_not_found'),
      ]);
      final bytes = await api.getInvoicePdf('inv1');
      expect(utf8.decode(bytes.sublist(0, 4)), '%PDF');
      expect(_params(log.first), {'invoiceId': 'inv1'});
      await expectLater(api.getInvoicePdf('x'), throwsA(isA<KasseneckApiError>().having((e) => e.code, 'code', 'invoice_not_found')));
    });

    test('getInvoiceXml: xml, format und filename wie gesendet, Standardformat ubl', () async {
      final (:api, :log) = _apiMit([
        _erfolg({'xml': '<Invoice/>', 'format': 'ubl', 'filename': 'invoice-2026-0042.xml'}),
        _erfolg({'xml': '<rsm:CrossIndustryInvoice/>', 'format': 'cii', 'filename': 'invoice-2026-0042.xml'}),
      ]);
      final ubl = await api.getInvoiceXml('inv1');
      expect((ubl.xml, ubl.format, ubl.filename), ('<Invoice/>', 'ubl', 'invoice-2026-0042.xml'));
      expect(_params(log.first), {'invoiceId': 'inv1', 'format': 'ubl'});
      final cii = await api.getInvoiceXml('inv1', format: 'cii');
      expect((cii.format, cii.filename), ('cii', 'invoice-2026-0042.xml'));
      expect(_params(log.last), {'invoiceId': 'inv1', 'format': 'cii'});
    });

    test('getInvoiceXml: fehlt xml, format oder filename, ist die Antwort kaputt', () async {
      for (final kaputt in [
        {'format': 'ubl', 'filename': 'invoice-1.xml'},
        {'xml': '', 'format': 'ubl', 'filename': 'invoice-1.xml'},
        {'xml': '<Invoice/>', 'filename': 'invoice-1.xml'},
        {'xml': '<Invoice/>', 'format': 'UBL', 'filename': 'invoice-1.xml'},
        {'xml': '<Invoice/>', 'format': 'ubl'},
        {'xml': '<Invoice/>', 'format': 'ubl', 'filename': ''},
      ]) {
        final (:api, log: _) = _apiMit([_erfolg(kaputt)]);
        await expectLater(
          api.getInvoiceXml('inv1'),
          throwsA(isA<KasseneckValidationError>().having((e) => e.toString(), 'Meldung', contains('getInvoiceXml'))),
          reason: '$kaputt',
        );
      }
    });

    test('getInvoiceSetupStatus: ohne Parameter, Lücken gelesen', () async {
      final (:api, :log) = _apiMit([
        _erfolg({
          'ready': false,
          'environment': 'test',
          'missing': [
            {'requirement': 'bank_account', 'message': 'IBAN fehlt.'},
          ],
        }),
      ]);
      final stand = await api.getInvoiceSetupStatus();
      expect(_params(log.single), <String, dynamic>{});
      expect((stand.ready, stand.environment, stand.missing.single.requirement), (false, 'test', 'bank_account'));
    });
  });

  group('Fehler', () {
    test('Code und Details: am Code entscheiden, Nutzlast bleibt lesbar', () async {
      final (:api, log: _) = _apiMit([
        _fehler('Gutschrift übersteigt die Rechnung.', 'credit_exceeds_invoice', {'remainingCents': {'total': 6000}}),
        _fehler('Bitte Eingaben prüfen.', 'validation', {
          'errors': [
            {'field': 'items[0].vatRate', 'message': 'Bei diesem Steuerschema ist der USt-Satz 0.'},
          ],
        }),
        _fehler('Die Einrichtung ist unvollständig.', 'invoice_setup_incomplete', {
          'missing': [
            {'requirement': 'number_format', 'message': 'Nummernformat fehlt.'},
          ],
        }),
        {'status': 'error', 'message': 'Zu viele Anfragen.', 'code': 'rate_limited'},
      ]);
      const gutschrift = CreditNoteRequest(idempotencyKey: 'g', invoiceId: 'i', reason: 'other', items: []);

      final e1 = await api.createCreditNote(gutschrift).then<Object?>((_) => null, onError: (Object e) => e);
      expect(invoiceErrorCode(e1), 'credit_exceeds_invoice');
      expect((e1 as KasseneckApiError).details['remainingCents'], {'total': 6000});

      final e2 = await api.createCreditNote(gutschrift).then<Object?>((_) => null, onError: (Object e) => e);
      expect(invoiceErrorCode(e2), 'validation');
      expect(invoiceFieldErrors(e2).single.field, 'items[0].vatRate');

      final e3 = await api.createCreditNote(gutschrift).then<Object?>((_) => null, onError: (Object e) => e);
      expect(invoiceErrorCode(e3), 'invoice_setup_incomplete');
      expect(((e3 as KasseneckApiError).details['missing'] as List).single['requirement'], 'number_format');

      final e4 = await api.createCreditNote(gutschrift).then<Object?>((_) => null, onError: (Object e) => e);
      expect(e4, isA<KasseneckApiError>());
      expect(invoiceErrorCode(e4), isNull, reason: 'ein Code außerhalb des Katalogs ist kein Rechnungs-Fehlercode');
      expect(invoiceFieldErrors(Exception('fremd')), isEmpty);
    });

    test('Schlüssel: leer, Partner-Schlüssel und Kassen-Token werden ohne Netz abgewiesen, ohne den Wert zu nennen', () {
      for (final falsch in ['', 'pk_live_ABCDEFGHIJKLMNOPQRSTUVWXYZ012345', 'cb_live_ZmFsc2NoZXJUb2tlbg']) {
        expect(
          () => InvoiceApi(apiKey: falsch),
          throwsA(isA<KasseneckValidationError>().having((e) => '$e'.contains(falsch) && falsch.isNotEmpty, 'nennt Wert', isFalse)),
        );
      }
      expect(() => InvoiceApi(apiKey: '0a1b2c3d4e5f-uid123'), returnsNormally, reason: 'Altformate bleiben gültig');
    });

    test('Zeitablauf ist ein eigener Grund, kein Netzfehler', () async {
      final (:api, log: _) = _apiMit([
        () => Future<http.Response>.delayed(const Duration(milliseconds: 200), () => http.Response('{}', 200, headers: const {'kasseneck-api-version': 'v3'})),
      ], timeout: const Duration(milliseconds: 20));
      await expectLater(
        api.getInvoiceSetupStatus(),
        throwsA(isA<KasseneckHttpError>().having((e) => e.reason, 'reason', KasseneckHttpError.reasonTimeout)),
      );
    });
  });

  group('Sprache und Marke (Vertrag 0.17.0)', () {
    test('listBrands: ohne Parameter, liest die Marken', () async {
      final (:api, :log) = _apiMit([
        _erfolg({
          'brands': [
            {'id': 'm1', 'name': 'Haus', 'isDefault': true},
            {'id': 'm2', 'name': 'Zweit', 'isDefault': false},
          ],
        }),
      ]);
      final marken = await api.listBrands();
      expect(_params(log.single), <String, dynamic>{});
      expect(log.single.url.toString(), 'https://api.kasseneck.at/v3/listBrands');
      expect(marken.map((m) => (m.id, m.name, m.isDefault)).toList(), [('m1', 'Haus', true), ('m2', 'Zweit', false)]);
    });

    test('listBrands: eine Antwort ohne brands ist ein Antwortfehler', () async {
      final (:api, log: _) = _apiMit([_erfolg(<String, dynamic>{})]);
      await expectLater(api.listBrands(), throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'response')));
    });

    test('getInvoicePdf: language geht nur mit, wenn gesetzt', () async {
      final pdf = utf8.encode('%PDF-1.7\n');
      final (:api, :log) = _apiMit([
        http.Response.bytes(pdf, 200, headers: {'content-type': 'application/pdf', 'kasseneck-api-version': 'v3'}),
        http.Response.bytes(pdf, 200, headers: {'content-type': 'application/pdf', 'kasseneck-api-version': 'v3'}),
      ]);
      await api.getInvoicePdf('inv1');
      await api.getInvoicePdf('inv1', language: 'de');
      expect(_params(log[0]), {'invoiceId': 'inv1'});
      expect(_params(log[1]), {'invoiceId': 'inv1', 'language': 'de'});
    });

    test('Anfrage und Rechnung tragen Sprache und Marke; Altbestand ist Deutsch', () async {
      final (:api, :log) = _apiMit([
        _erfolg({'invoice': {..._rechnung, 'language': 'en', 'brand': {'id': 'm1', 'name': 'Haus'}}, 'replayed': false}),
        _erfolg({'invoice': _rechnung, 'replayed': false}),
      ]);
      final r = await api.issueInvoice(const IssueInvoiceRequest(
        idempotencyKey: 'k-en', taxScheme: 'normal', priceMode: 'net', serviceStart: '2026-09-15', language: 'en', brandId: 'm1',
        items: [InvoiceItemInput(description: 'Consulting', quantity: 1, unitPriceCents: 5000, vatRate: 20)],
      ));
      expect(_params(log[0])['language'], 'en');
      expect(_params(log[0])['brandId'], 'm1');
      expect((r.invoice.language, r.invoice.brandId, r.invoice.brandName), ('en', 'm1', 'Haus'));
      final alt = await api.issueInvoice(const IssueInvoiceRequest(
        idempotencyKey: 'k-alt', taxScheme: 'normal', priceMode: 'net', serviceStart: '2026-09-15', items: []));
      expect((alt.invoice.language, alt.invoice.brandId), ('de', null));
      expect(_params(log[1]).containsKey('language'), isFalse);
    });

    test('Kunde: language in beide Richtungen, fehlt = de', () {
      expect(const CustomerInput(type: 'company', name: 'X', country: 'AT', language: 'en').toJson()['language'], 'en');
      expect(const CustomerInput(type: 'company', name: 'X', country: 'AT').toJson().containsKey('language'), isFalse);
      expect(Customer.fromJson({'id': 'k1', 'type': 'company', 'name': 'X', 'country': 'AT'}).language, 'de');
      expect(Customer.fromJson({'id': 'k1', 'type': 'company', 'name': 'X', 'country': 'AT', 'language': 'en'}).language, 'en');
    });
  });

  group('Steuerfall (Vertrag 0.21.0)', () {
    test('taxScheme ist optional und geht nur mit, wenn gesetzt', () async {
      final (:api, :log) = _apiMit([
        _erfolg({'invoice': _rechnung, 'replayed': false}),
        _erfolg({'invoice': _rechnung, 'replayed': false}),
      ]);
      await api.issueInvoice(const IssueInvoiceRequest(
        idempotencyKey: 'k-ohne', priceMode: 'net', serviceStart: '2026-09-16',
        items: [InvoiceItemInput(description: 'A', quantity: 1, unitPriceCents: 5000, vatRate: 0, kind: 'service')],
      ));
      expect(_params(log[0]).containsKey('taxScheme'), isFalse, reason: 'der Server leitet ab');
      expect((_params(log[0])['items'] as List).first, containsPair('kind', 'service'));

      await api.issueInvoice(const IssueInvoiceRequest(
        idempotencyKey: 'k-mit', taxScheme: 'domesticReverseCharge', reverseChargeReason: 'construction',
        priceMode: 'net', serviceStart: '2026-09-16',
        items: [InvoiceItemInput(description: 'A', quantity: 1, unitPriceCents: 5000, vatRate: 0)],
      ));
      expect(_params(log[1])['taxScheme'], 'domesticReverseCharge');
      expect(_params(log[1])['reverseChargeReason'], 'construction');
    });

    test('Hinweise kommen als Liste — und ein Einzelobjekt wird trotzdem gelesen', () async {
      final zwei = [
        {'code': 'cash_receipt_required', 'message': 'Beleg nötig.'},
        {'code': 'recapitulative_statement_due', 'message': 'ZM nicht vergessen.'},
      ];
      final (:api, log: _) = _apiMit([
        _erfolg({'invoice': _rechnung, 'replayed': false, 'notice': zwei}),
        _erfolg({'invoice': _rechnung, 'replayed': false, 'notice': zwei.first}),
        _erfolg({'invoice': _rechnung, 'replayed': false}),
      ]);
      const anfrage = IssueInvoiceRequest(
        idempotencyKey: 'k', priceMode: 'net', serviceStart: '2026-09-16',
        items: [InvoiceItemInput(description: 'A', quantity: 1, unitPriceCents: 5000, vatRate: 0)],
      );
      final liste = await api.issueInvoice(anfrage);
      expect(liste.notice.map((h) => h.code).toList(), ['cash_receipt_required', 'recapitulative_statement_due']);
      for (final h in liste.notice) {
        expect(invoiceNoticeCodes, contains(h.code));
      }
      expect((await api.issueInvoice(anfrage)).notice.single.code, 'cash_receipt_required');
      expect((await api.issueInvoice(anfrage)).notice, isEmpty);
    });

    test('onSite geht an der Zahlung mit', () async {
      final (:api, :log) = _apiMit([_erfolg({
        'invoice': _rechnung,
        'payment': {'id': 'z1', 'amountCents': 12000, 'method': 'card'},
        'replayed': false,
      })]);
      await api.recordInvoicePayment(const RecordPaymentRequest(
        idempotencyKey: 'z', invoiceId: 'inv1', method: 'card', onSite: true));
      expect(_params(log.single)['onSite'], true);
    });

    test('die Kataloge des Vertrags sind vollständig', () {
      expect(taxSchemes, containsAll(['domesticReverseCharge', 'oss', 'outsideScope']));
      expect(reverseChargeReasons.length, 11);
      expect(reverseChargeReasons, contains('construction'));
      expect(invoiceErrorCodes, containsAll(['tax_scheme_mismatch', 'reverse_charge_reason_required']));
    });
  });

  group('Zahlungen (Vertrag 0.18.0)', () {
    test('Zahlung beim Ausstellen geht unverändert mit', () async {
      final (:api, :log) = _apiMit([_erfolg({'invoice': _rechnung, 'replayed': false})]);
      await api.issueInvoice(const IssueInvoiceRequest(
        idempotencyKey: 'k-bezahlt', taxScheme: 'normal', priceMode: 'net', serviceStart: '2026-09-16',
        items: [InvoiceItemInput(description: 'A', quantity: 1, unitPriceCents: 5000, vatRate: 20)],
        payment: PaymentInput(method: 'card', reference: 'pi_3Q'),
      ));
      expect(_params(log.single)['payment'], {'method': 'card', 'reference': 'pi_3Q'});
    });

    test('recordInvoicePayment: Parameter unverändert, Rechnung und Zahlung gelesen', () async {
      final (:api, :log) = _apiMit([_erfolg({
        'invoice': _rechnung,
        'payment': {'id': 'z1', 'amountCents': 12000, 'paidAt': '2026-09-20', 'method': 'transfer', 'reference': null},
        'replayed': false,
      })]);
      final r = await api.recordInvoicePayment(const RecordPaymentRequest(
        idempotencyKey: 'zahlung-1', invoiceId: 'inv1', method: 'transfer', amountCents: 12000, paidAt: '2026-09-20'));
      expect(log.single.url.toString(), 'https://api.kasseneck.at/v3/recordInvoicePayment');
      expect(_params(log.single), {
        'idempotencyKey': 'zahlung-1', 'invoiceId': 'inv1', 'method': 'transfer', 'amountCents': 12000, 'paidAt': '2026-09-20',
      });
      expect((r.payment.id, r.payment.amountCents, r.replayed), ('z1', 12000, false));
      expect(r.notice, isEmpty, reason: 'ohne Hinweis bleibt die Liste leer');
    });

    test('Bargeld: die Antwort trägt den Hinweis auf die Belegpflicht, als Liste', () async {
      final (:api, log: _) = _apiMit([_erfolg({
        'invoice': _rechnung,
        'payment': {'id': 'z2', 'amountCents': 12000, 'method': 'cash'},
        'replayed': false,
        'notice': [
          {'code': 'cash_receipt_required', 'message': 'Barzahlung braucht einen Beleg.'},
        ],
      })]);
      final r = await api.recordInvoicePayment(
        const RecordPaymentRequest(idempotencyKey: 'bar-1', invoiceId: 'inv1', method: 'cash'));
      expect(r.notice.map((h) => (h.code, h.message)).toList(),
          [('cash_receipt_required', 'Barzahlung braucht einen Beleg.')]);
      expect(invoiceNoticeCodes, contains(r.notice.single.code));
    });

    test('ein Server vor npm 0.22.0 schickt ein einzelnes Objekt — daraus wird eine Liste', () async {
      final (:api, log: _) = _apiMit([_erfolg({
        'invoice': _rechnung,
        'payment': {'id': 'z3', 'amountCents': 12000, 'method': 'cash'},
        'replayed': false,
        'notice': {'code': 'cash_receipt_required', 'message': 'Barzahlung braucht einen Beleg.'},
      })]);
      final r = await api.recordInvoicePayment(
        const RecordPaymentRequest(idempotencyKey: 'bar-2', invoiceId: 'inv1', method: 'cash'));
      expect(r.notice.map((h) => (h.code, h.message)).toList(),
          [('cash_receipt_required', 'Barzahlung braucht einen Beleg.')]);
    });

    test('eine Antwort ohne payment ist ein Antwortfehler', () async {
      final (:api, log: _) = _apiMit([_erfolg({'invoice': _rechnung, 'replayed': false})]);
      await expectLater(
        api.recordInvoicePayment(const RecordPaymentRequest(idempotencyKey: 'k', invoiceId: 'inv1', method: 'card')),
        throwsA(isA<KasseneckValidationError>()),
      );
    });

  });

  group('Probelauf, Hinweise und Brutto-Summen (Vertrag 0.22.0)', () {
    const anfrage = IssueInvoiceRequest(
      idempotencyKey: 'bestellung-9',
      customerId: 'k1',
      priceMode: 'gross',
      serviceStart: '2026-09-16',
      items: [
        InvoiceItemInput(description: 'Maniküre', quantity: 1, unitPriceCents: 1479, vatRate: 20),
        InvoiceItemInput(description: 'Lack', quantity: 1, unitPriceCents: 1500, vatRate: 20),
      ],
    );
    final vorschau = {
      'docType': 'invoice',
      'invoiceDate': '2026-09-16',
      'dueDate': '2026-09-30',
      'customerId': 'k1',
      'taxScheme': 'intraCommunitySupply',
      'taxSchemeReason': 'customer_country_eu_with_vat_id',
      'reverseChargeReason': null,
      'taxCountry': 'AT',
      'priceMode': 'gross',
      'language': 'en',
      'brand': {'id': 'm1', 'name': 'Haus'},
      'einvoice': {'level': 'full', 'formats': ['UBL', 'Factur-X'], 'missing': []},
      'totals': {
        'netCents': 2979,
        'vatCents': 0,
        'grossCents': 2979,
        'byRate': [
          {'rate': 0, 'netCents': 2979, 'vatCents': 0, 'grossCents': 2979},
        ],
      },
    };

    test('previewInvoice: dieselbe Anfrage mit dryRun an issueInvoice, Antwort mit preview und Hinweisen', () async {
      final (:api, :log) = _apiMit([
        _erfolg({
          'preview': vorschau,
          'notice': [
            {'code': 'recapitulative_statement_due', 'message': 'Zusammenfassende Meldung abgeben.'},
          ],
        }),
      ]);
      final ergebnis = await api.previewInvoice(anfrage);
      expect(log.single.url.toString(), 'https://api.kasseneck.at/v3/issueInvoice');
      expect(_params(log.single), {...anfrage.toJson(), 'dryRun': true});
      expect(anfrage.toJson().containsKey('dryRun'), isFalse, reason: 'die Anfrage selbst kennt kein dryRun');

      final p = ergebnis.preview;
      expect((p.docType, p.invoiceDate, p.dueDate, p.customerId), ('invoice', '2026-09-16', '2026-09-30', 'k1'));
      expect((p.taxScheme, p.taxSchemeReason, p.reverseChargeReason, p.taxCountry),
          ('intraCommunitySupply', 'customer_country_eu_with_vat_id', null, 'AT'));
      expect((p.priceMode, p.language, p.brandId, p.brandName), ('gross', 'en', 'm1', 'Haus'));
      expect(p.einvoice?.level, 'full');
      expect(p.einvoice?.formats, ['UBL', 'Factur-X']);
      expect(p.einvoice?.missing, isEmpty);
      expect(p.totals.toJson(), vorschau['totals']);
      expect(ergebnis.notice.map((h) => h.code).toList(), ['recapitulative_statement_due']);
    });

    test('previewInvoice: ohne Grund, E-Rechnung, Marke und Hinweis bleibt die Vorschau lesbar', () async {
      // Der Server schickt taxSchemeReason und einvoice als null, wenn er
      // nichts dazu weiss — das ist keine unbrauchbare Antwort.
      final (:api, log: _) = _apiMit([
        _erfolg({
          'preview': {...vorschau, 'taxSchemeReason': null, 'einvoice': null, 'brand': null, 'language': 'de'},
        }),
      ]);
      final ergebnis = await api.previewInvoice(anfrage);
      final p = ergebnis.preview;
      expect((p.taxSchemeReason, p.einvoice, p.brandId, p.brandName, p.language), (null, null, null, null, 'de'));
      expect(ergebnis.notice, isEmpty);
    });

    test('previewInvoice: eine Antwort ohne preview ist ein Antwortfehler', () async {
      // Etwa ein Server, der dryRun nicht kennt und eine Rechnung zurueckgibt.
      final (:api, log: _) = _apiMit([
        _erfolg({'invoice': _rechnung, 'replayed': false}),
        _erfolg({'preview': {...vorschau}..remove('totals')}),
      ]);
      for (var i = 0; i < 2; i++) {
        await expectLater(
          api.previewInvoice(anfrage),
          throwsA(isA<KasseneckValidationError>()
              .having((e) => e.kind, 'kind', 'response')
              .having((e) => e.functionName, 'functionName', 'issueInvoice')),
        );
      }
    });

    test('previewInvoice: ein Fachfehler kommt wie beim Ausstellen', () async {
      final (:api, log: _) = _apiMit([
        _fehler('Der Steuerfall passt nicht.', 'tax_scheme_mismatch', {'expected': 'intraCommunitySupply'}),
      ]);
      final e = await api.previewInvoice(anfrage).then<Object?>((_) => null, onError: (Object e) => e);
      expect(invoiceErrorCode(e), 'tax_scheme_mismatch');
      expect((e as KasseneckApiError).details['expected'], 'intraCommunitySupply');
    });

    test('dryRun steht im Vertrag von issueInvoice', () {
      final schema = _json('test/fixtures/vertrag/invoice-api.schema.json');
      final anfrageSchema = ((schema['endpoints'] as Map)['issueInvoice'] as Map)['request'] as Map;
      expect((anfrageSchema['properties'] as Map)['dryRun'], {'type': 'boolean'});
      expect(anfrageSchema['required'] as List, isNot(contains('dryRun')));
    });

    // Der Aufruf hat schon gewirkt, wenn die Antwort ankommt: ein kaputter
    // Hinweis darf die Rechnung (oder Zahlung) nicht verschlucken — er wird
    // uebergangen, die brauchbaren Hinweise kommen an.
    const gut = {'code': 'cash_receipt_required', 'message': 'Barumsatz: Beleg erteilen.'};
    final kaputt = <Object>[
      {'code': 'cash_receipt_required'},
      {'message': 'ohne Code'},
      {'code': 42, 'message': 'Code keine Zeichenkette'},
      {'code': 'cash_receipt_required', 'message': null},
      'cash_receipt_required',
      42,
    ];

    test('issueInvoice: ein kaputter Hinweis wird übergangen, der gute und die Rechnung kommen an', () async {
      final (:api, log: _) = _apiMit([
        _erfolg({'invoice': _rechnung, 'replayed': false, 'notice': [...kaputt.take(3), gut, ...kaputt.skip(3)]}),
        _erfolg({'invoice': _rechnung, 'replayed': false, 'notice': kaputt}),
        for (final k in kaputt) _erfolg({'invoice': _rechnung, 'replayed': false, 'notice': k}),
      ]);
      final gemischt = await api.issueInvoice(anfrage);
      expect(gemischt.invoice.number, '2026-0042');
      expect(gemischt.notice.map((h) => (h.code, h.message)).toList(), [('cash_receipt_required', 'Barumsatz: Beleg erteilen.')]);

      final nurKaputt = await api.issueInvoice(anfrage);
      expect(nurKaputt.invoice.number, '2026-0042');
      expect(nurKaputt.notice, isEmpty);

      // Auch als einzelnes Objekt (oder gar kein Objekt) wird nichts geworfen.
      for (final k in kaputt) {
        final r = await api.issueInvoice(anfrage);
        expect(r.invoice.number, '2026-0042', reason: '$k');
        expect(r.notice, isEmpty, reason: '$k');
      }
    });

    test('previewInvoice: ein kaputter Hinweis wird übergangen, die Vorschau kommt an', () async {
      final (:api, log: _) = _apiMit([
        _erfolg({'preview': vorschau, 'notice': [gut, ...kaputt]}),
        _erfolg({'preview': vorschau, 'notice': kaputt}),
      ]);
      final gemischt = await api.previewInvoice(anfrage);
      expect(gemischt.preview.totals.grossCents, 2979);
      expect(gemischt.notice.map((h) => h.code).toList(), ['cash_receipt_required']);
      final nurKaputt = await api.previewInvoice(anfrage);
      expect(nurKaputt.preview.totals.grossCents, 2979);
      expect(nurKaputt.notice, isEmpty);
    });

    test('recordInvoicePayment: ein kaputter Hinweis wird übergangen, die Zahlung kommt an', () async {
      Map<String, dynamic> antwort(Object notice) => _erfolg({
            'invoice': _rechnung,
            'payment': {'id': 'z1', 'amountCents': 12000, 'method': 'cash'},
            'replayed': false,
            'notice': notice,
          });
      final (:api, log: _) = _apiMit([
        antwort([...kaputt, gut]),
        antwort(kaputt),
        antwort({'code': 'cash_receipt_required'}),
      ]);
      const zahlung = RecordPaymentRequest(idempotencyKey: 'k', invoiceId: 'inv1', method: 'cash');
      final gemischt = await api.recordInvoicePayment(zahlung);
      expect(gemischt.payment.id, 'z1');
      expect(gemischt.notice.map((h) => h.code).toList(), ['cash_receipt_required']);
      for (var i = 0; i < 2; i++) {
        final r = await api.recordInvoicePayment(zahlung);
        expect((r.payment.id, r.invoice.id), ('z1', 'inv1'));
        expect(r.notice, isEmpty);
      }
    });

    test('InvoiceNotice.fromJson verlangt code und message', () {
      expect(InvoiceNotice.fromJson(Map<String, dynamic>.from(gut)).message, 'Barumsatz: Beleg erteilen.');
      expect(() => InvoiceNotice.fromJson({'code': 'cash_receipt_required'}), throwsFormatException);
      expect(() => InvoiceNotice.fromJson({'message': 'ohne Code'}), throwsFormatException);
    });

    test('byRate trägt grossCents; ein älterer Server ohne das Feld ergibt Netto + USt', () {
      final neu = InvoiceTotals.fromJson({
        'netCents': 2483,
        'vatCents': 496,
        'grossCents': 2979,
        'byRate': [
          {'rate': 20, 'netCents': 2483, 'vatCents': 496, 'grossCents': 2979},
        ],
      });
      expect(neu.byRate.single.grossCents, 2979);
      // Gesendet ist, was gilt — auch wenn es nicht Netto + USt waere.
      expect(VatRateTotal.fromJson({'rate': 20, 'netCents': 1, 'vatCents': 1, 'grossCents': 5}).grossCents, 5);
      final alt = InvoiceTotals.fromJson(_rechnung['totals'] as Map<String, dynamic>);
      expect(alt.byRate.single.grossCents, 12000);
      expect(alt.toJson(), {
        'netCents': 10000,
        'vatCents': 2000,
        'grossCents': 12000,
        'byRate': [
          {'rate': 20, 'netCents': 10000, 'vatCents': 2000, 'grossCents': 12000},
        ],
      });
    });
  });

  group('Lager-Felder (Vertrag 1.2.0, Issue 85)', () {
    const roggen = InvoiceItemInput(description: 'Roggenbrot', quantity: 2, unitPriceCents: 450, vatRate: 10);

    test('issueInvoice: stockLocationId und items[].articleId gehen nur mit, wenn gesetzt', () async {
      final (:api, :log) = _apiMit([_erfolg({'invoice': _rechnung}), _erfolg({'invoice': _rechnung})]);
      const ohne = IssueInvoiceRequest(
          idempotencyKey: 'l1', priceMode: 'gross', serviceStart: '2026-10-01', items: [roggen]);
      await api.issueInvoice(ohne);
      expect(_params(log[0]).containsKey('stockLocationId'), isFalse);
      expect((_params(log[0])['items'] as List).single, {
        'description': 'Roggenbrot',
        'quantity': 2,
        'unitPriceCents': 450,
        'vatRate': 10,
      });
      await api.issueInvoice(const IssueInvoiceRequest(
        idempotencyKey: 'l2',
        priceMode: 'gross',
        serviceStart: '2026-10-01',
        stockLocationId: 'van-1',
        items: [
          InvoiceItemInput(
              description: 'Roggenbrot', quantity: 2, unitPriceCents: 450, vatRate: 10, discountPct: 5, articleId: 'rye-bread'),
        ],
      ));
      final p = _params(log[1]);
      expect(p['stockLocationId'], 'van-1');
      // Reihenfolge wie im Vertrag: hinter brandId, vor payment; articleId als letztes Positionsfeld.
      expect(p.keys.toList(), ['idempotencyKey', 'priceMode', 'serviceStart', 'items', 'stockLocationId']);
      expect(((p['items'] as List).single as Map).keys.last, 'articleId');
      expect(((p['items'] as List).single as Map)['articleId'], 'rye-bread');
    });

    test('fromJson liest die Lager-Felder, toJson schreibt sie zurück', () {
      final rechnung = IssueInvoiceRequest.fromJson({
        'idempotencyKey': 'l3',
        'priceMode': 'gross',
        'serviceStart': '2026-10-01',
        'stockLocationId': 'van-1',
        'items': [
          {'description': 'Roggenbrot', 'quantity': 1, 'unitPriceCents': 450, 'vatRate': 10, 'articleId': 'rye-bread'},
        ],
      });
      expect(rechnung.stockLocationId, 'van-1');
      expect(rechnung.items.single.articleId, 'rye-bread');
      expect(rechnung.toJson()['stockLocationId'], 'van-1');

      final gutschrift = CreditNoteRequest.fromJson({
        'idempotencyKey': 'g1',
        'invoiceId': 'inv1',
        'reason': 'return',
        'returnDisposition': 'restock',
        'items': [
          {'description': 'Roggenbrot', 'quantity': 1, 'unitPriceCents': 450, 'vatRate': 10, 'articleId': 'rye-bread', 'returnDisposition': 'defective'},
          {'description': 'Nachlass', 'quantity': 1, 'unitPriceCents': 100, 'vatRate': 10},
        ],
      });
      expect(gutschrift.returnDisposition, 'restock');
      final erste = gutschrift.items.first as CreditNoteItemInput;
      expect((erste.articleId, erste.returnDisposition), ('rye-bread', 'defective'));
      expect((gutschrift.items.last as CreditNoteItemInput).returnDisposition, isNull);
      expect(gutschrift.items.last.toJson().containsKey('returnDisposition'), isFalse);
      expect(gutschrift.items.last.toJson().containsKey('articleId'), isFalse);
    });

    test('cancelInvoice: ohne Wahl die Anfrage von bisher, mit Wahl hinter note', () async {
      final storno = {'creditNote': {..._rechnung, 'docType': 'credit_note'}, 'original': {'id': 'inv1', 'status': 'cancelled'}};
      final (:api, :log) = _apiMit([_erfolg(storno), _erfolg(storno)]);
      await api.cancelInvoice(idempotencyKey: 's1', invoiceId: 'inv1', reason: 'return');
      expect(_params(log[0]), {'idempotencyKey': 's1', 'invoiceId': 'inv1', 'reason': 'return'});
      await api.cancelInvoice(idempotencyKey: 's2', invoiceId: 'inv1', reason: 'return', note: 'kaputt', returnDisposition: 'disposed');
      expect(_params(log[1]).keys.toList(), ['idempotencyKey', 'invoiceId', 'reason', 'note', 'returnDisposition']);
      expect(_params(log[1])['returnDisposition'], 'disposed');
    });

    test('createCreditNote: Vorgabe und Wahl je Position, gemischt mit Positionen ohne Wahl', () async {
      final (:api, :log) = _apiMit([
        _erfolg({'creditNote': {..._rechnung, 'docType': 'credit_note'}, 'remainingCents': 0}),
        _erfolg({'creditNote': {..._rechnung, 'docType': 'credit_note'}, 'remainingCents': 0}),
      ]);
      await api.createCreditNote(const CreditNoteRequest(
          idempotencyKey: 'g1', invoiceId: 'inv1', reason: 'return', items: [roggen]));
      expect(_params(log[0]).containsKey('returnDisposition'), isFalse);
      await api.createCreditNote(const CreditNoteRequest(
        idempotencyKey: 'g2',
        invoiceId: 'inv1',
        reason: 'return',
        returnDisposition: 'restock',
        items: [
          CreditNoteItemInput(
              description: 'Roggenbrot', quantity: 1, unitPriceCents: 450, vatRate: 10, articleId: 'rye-bread', returnDisposition: 'defective'),
          CreditNoteItemInput(description: 'Semmel', quantity: 1, unitPriceCents: 50, vatRate: 10, articleId: 'roll'),
          roggen,
        ],
      ));
      final p = _params(log[1]);
      expect(p.keys.toList(), ['idempotencyKey', 'invoiceId', 'reason', 'items', 'returnDisposition']);
      final items = (p['items'] as List).cast<Map>();
      expect(items[0].keys.toList().sublist(items[0].length - 2), ['articleId', 'returnDisposition']);
      expect(items[0]['returnDisposition'], 'defective');
      expect(items[1].containsKey('returnDisposition'), isFalse);
      expect(items[2].containsKey('articleId'), isFalse);
    });

    test('die Rückgabe-Wahl geht unverändert hinaus, an jeder Stelle (geprüft wird am Server)', () async {
      for (final wert in ['lager', 'broken', '', 'Restock', 'disposed']) {
        final (:api, :log) = _apiMit([
          _erfolg({'creditNote': {..._rechnung, 'docType': 'credit_note'}, 'original': {'id': 'i', 'status': 'cancelled'}}),
          _erfolg({'creditNote': {..._rechnung, 'docType': 'credit_note'}, 'remainingCents': 0}),
          _erfolg({'creditNote': {..._rechnung, 'docType': 'credit_note'}, 'remainingCents': 0}),
        ]);
        await api.cancelInvoice(idempotencyKey: 's', invoiceId: 'i', reason: 'return', returnDisposition: wert);
        await api.createCreditNote(CreditNoteRequest(
            idempotencyKey: 'g', invoiceId: 'i', reason: 'return', returnDisposition: wert, items: const [roggen]));
        await api.createCreditNote(CreditNoteRequest(
          idempotencyKey: 'g',
          invoiceId: 'i',
          reason: 'return',
          items: [
            roggen,
            CreditNoteItemInput(description: 'X', quantity: 1, unitPriceCents: 1, vatRate: 10, returnDisposition: wert),
          ],
        ));
        expect(log, hasLength(3), reason: wert);
        expect(_params(log[0])['returnDisposition'], wert);
        expect(_params(log[1])['returnDisposition'], wert);
        expect(_params(log[2]).containsKey('returnDisposition'), isFalse);
        expect((((_params(log[2])['items'] as List)[1]) as Map)['returnDisposition'], wert);
        expect(((_params(log[2])['items'] as List)[0] as Map).containsKey('returnDisposition'), isFalse);
      }
    });

    test('eine Gutschriftsposition an der Rechnung geht unverändert hinaus, mit und ohne Wahl', () async {
      final (:api, :log) = _apiMit([_erfolg({'invoice': _rechnung}), _erfolg({'invoice': _rechnung})]);
      await api.issueInvoice(const IssueInvoiceRequest(
        idempotencyKey: 'l4',
        priceMode: 'gross',
        serviceStart: '2026-10-01',
        items: [
          roggen,
          CreditNoteItemInput(description: 'X', quantity: 1, unitPriceCents: 1, vatRate: 10, returnDisposition: 'restock'),
        ],
      ));
      expect(((_params(log[0])['items'] as List)[1] as Map)['returnDisposition'], 'restock');
      await api.issueInvoice(const IssueInvoiceRequest(
        idempotencyKey: 'l5',
        priceMode: 'gross',
        serviceStart: '2026-10-01',
        items: [CreditNoteItemInput(description: 'X', quantity: 1, unitPriceCents: 1, vatRate: 10, articleId: 'a1')],
      ));
      expect((_params(log[1])['items'] as List).single, {
        'description': 'X',
        'quantity': 1,
        'unitPriceCents': 1,
        'vatRate': 10,
        'articleId': 'a1',
      });
    });

    test('jedes Anfragefeld des Vertrags kann das Modell senden', () {
      final schema = _json('test/fixtures/vertrag/invoice-api.schema.json');
      Map<String, dynamic> anfrage(String aufruf) =>
          ((schema['endpoints'] as Map)[aufruf] as Map)['request'] as Map<String, dynamic>;
      Set<String> felder(Map<String, dynamic> s) => (s['properties'] as Map).keys.cast<String>().toSet();
      Set<String> positionsFelder(String aufruf) =>
          felder(((anfrage(aufruf)['properties'] as Map)['items'] as Map)['items'] as Map<String, dynamic>);

      const voll = IssueInvoiceItemInput(
        description: 'a', subtitle: 'b', quantity: 1, unit: 'piece', kind: 'goods', unitPriceCents: 1, vatRate: 20,
        discountPct: 1, articleId: 'x', reservationId: 'r',
        deposit: InvoiceItemDepositInput(depositTypeId: 'd', depositFor: 0, gtin: '9012345000011', ownFilling: true),
      );
      const micro = InvoiceItemInput(description: 'a', quantity: 1, unitPriceMicros: 1, vatRate: 20);
      const gutschriftVoll = CreditNoteItemInput(
        description: 'a', subtitle: 'b', quantity: 1, unit: 'piece', kind: 'goods', unitPriceCents: 1, vatRate: 20,
        discountPct: 1, articleId: 'x', returnDisposition: 'restock',
        deposit: InvoiceItemDepositInput(depositTypeId: 'd', depositFor: 0),
      );
      expect({...voll.toJson().keys, ...micro.toJson().keys}, positionsFelder('issueInvoice'));
      expect({...gutschriftVoll.toJson().keys, ...micro.toJson().keys}, positionsFelder('createCreditNote'));

      final rechnung = IssueInvoiceRequest(
        idempotencyKey: 'k', customerId: 'c', taxScheme: 'normal', reverseChargeReason: 'construction', priceMode: 'net',
        serviceStart: '2026-10-01', serviceEnd: '2026-10-02', paymentTermDays: 14, orderReference: 'o',
        deliveryAddress: const DeliveryAddressInput(name: 'h', street: 's', houseNumber: '1', zip: '1010', city: 'c', country: 'AT'),
        intro: 'i', note: 'n',
        paymentReference: 'p', girocode: true, tracking: true, items: const [voll], metadata: const {'a': 'b'}, language: 'de',
        brandId: 'b', stockLocationId: 's', payment: const PaymentInput(method: 'card'), dryRun: false,
        acceptVatIdRisk: true,
      );
      expect(rechnung.toJson().keys.toSet(), felder(anfrage('issueInvoice')));
      const gutschrift = CreditNoteRequest(
          idempotencyKey: 'k', invoiceId: 'i', reason: 'return', note: 'n', returnDisposition: 'restock', items: [gutschriftVoll]);
      expect(gutschrift.toJson().keys.toSet(), felder(anfrage('createCreditNote')));
      expect(felder(anfrage('cancelInvoice')), {'idempotencyKey', 'invoiceId', 'reason', 'note', 'returnDisposition'});
    });
  });

  group('Lieferadresse (Vertrag 1.49.0)', () {
    const hafen = DeliveryAddressInput(name: 'Baustelle Hafen', street: 'Hafenstraße', houseNumber: '3', zip: '4020', city: 'Linz', country: 'AT');
    const anfrage = IssueInvoiceRequest(
      idempotencyKey: 'kornblum-rechnung-7',
      priceMode: 'net',
      serviceStart: '2026-12-10',
      items: [InvoiceItemInput(description: 'Roggenbrot', quantity: 2, unitPriceCents: 450, vatRate: 10)],
    );

    test('issueInvoice: ohne Angabe kein Schlüssel, mit Adresse das Objekt, noDeliveryAddress schickt null', () async {
      final (:api, :log) = _apiMit([for (var i = 0; i < 3; i++) _erfolg({'invoice': _rechnung, 'replayed': false})]);
      await api.issueInvoice(anfrage);
      await api.issueInvoice(IssueInvoiceRequest(
        idempotencyKey: 'kornblum-rechnung-8', priceMode: 'net', serviceStart: '2026-12-10', items: anfrage.items, deliveryAddress: hafen,
      ));
      await api.issueInvoice(IssueInvoiceRequest(
        idempotencyKey: 'kornblum-rechnung-9', priceMode: 'net', serviceStart: '2026-12-10', items: anfrage.items, noDeliveryAddress: true,
      ));
      expect(_params(log[0]).containsKey('deliveryAddress'), isFalse, reason: 'ohne Angabe nimmt der Server den Standard des Kunden');
      expect(_params(log[1])['deliveryAddress'], {
        'name': 'Baustelle Hafen', 'street': 'Hafenstraße', 'houseNumber': '3', 'zip': '4020', 'city': 'Linz', 'country': 'AT',
      });
      expect(_params(log[2]).containsKey('deliveryAddress'), isTrue);
      expect(_params(log[2])['deliveryAddress'], isNull);
    });

    test('IssueInvoiceRequest.fromJson unterscheidet fehlend und null', () {
      final basis = anfrage.toJson();
      expect(IssueInvoiceRequest.fromJson(basis).noDeliveryAddress, isFalse);
      final ohne = IssueInvoiceRequest.fromJson({...basis, 'deliveryAddress': null});
      expect((ohne.noDeliveryAddress, ohne.deliveryAddress), (true, null));
      expect(ohne.toJson()['deliveryAddress'], isNull);
      expect(ohne.toJson().containsKey('deliveryAddress'), isTrue);
      final mit = IssueInvoiceRequest.fromJson({...basis, 'deliveryAddress': hafen.toJson()});
      expect(mit.toJson()['deliveryAddress'], hafen.toJson());
    });

    test('Rechnung und Probelauf lesen deliveryAddress, fehlende Unterfelder als null', () async {
      final adresse = {'name': null, 'street': 'Hafenstraße', 'houseNumber': null, 'zip': '4020', 'city': 'Linz', 'country': 'AT'};
      final (:api, log: _) = _apiMit([
        _erfolg({'invoice': {..._rechnung, 'deliveryAddress': adresse}, 'replayed': false}),
        _erfolg({'invoice': {..._rechnung, 'deliveryAddress': null}, 'replayed': false}),
      ]);
      final mit = (await api.issueInvoice(anfrage)).invoice.deliveryAddress;
      expect((mit?.street, mit?.zip, mit?.city, mit?.country, mit?.name, mit?.houseNumber),
          ('Hafenstraße', '4020', 'Linz', 'AT', null, null));
      expect((await api.issueInvoice(anfrage)).invoice.deliveryAddress, isNull);
    });

    test('createCustomer schickt die Liste, der Kunde liest sie mit id und isDefault', () async {
      final kunde = {
        'id': 'k7', 'type': 'company', 'name': 'Bäckerei Kornblum', 'country': 'AT',
        'deliveryAddresses': [
          {'id': 'la1', 'name': 'Filiale', 'street': 'Hauptplatz', 'houseNumber': '1', 'zip': '4020', 'city': 'Linz', 'country': 'AT', 'isDefault': true},
          {'id': null, 'name': null, 'street': 'Lager', 'houseNumber': null, 'zip': '4030', 'city': 'Linz', 'country': 'AT', 'isDefault': false},
        ],
      };
      final (:api, :log) = _apiMit([_erfolg({'customer': kunde}), _erfolg({'customer': {...kunde, 'deliveryAddresses': []}})]);
      final angelegt = await api.createCustomer(
        const CustomerInput(type: 'company', name: 'Bäckerei Kornblum', country: 'AT', deliveryAddresses: [
          CustomerDeliveryAddressInput(name: 'Filiale', street: 'Hauptplatz', houseNumber: '1', zip: '4020', city: 'Linz', country: 'AT', isDefault: true),
          CustomerDeliveryAddressInput(street: 'Lager', zip: '4030', city: 'Linz', country: 'AT'),
        ]),
        idempotencyKey: 'kornblum-kunde',
      );
      expect((_params(log[0])['customer'] as Map)['deliveryAddresses'], [
        {'name': 'Filiale', 'street': 'Hauptplatz', 'houseNumber': '1', 'zip': '4020', 'city': 'Linz', 'country': 'AT', 'isDefault': true},
        {'street': 'Lager', 'zip': '4030', 'city': 'Linz', 'country': 'AT'},
      ]);
      expect(angelegt.deliveryAddresses.map((e) => (e.id, e.street, e.isDefault)).toList(),
          [('la1', 'Hauptplatz', true), (null, 'Lager', false)]);
      final geleert = await api.updateCustomer('k7', {'deliveryAddresses': null});
      expect(_params(log[1]), {'customerId': 'k7', 'customer': {'deliveryAddresses': null}});
      expect(geleert.deliveryAddresses, isEmpty);
    });

    test('ein Kunde ohne deliveryAddresses (Altbestand, /v1) liest als leere Liste', () {
      expect(Customer.fromJson(const {'id': 'k1', 'type': 'private', 'name': 'Mirela Weinzierl', 'country': 'AT'}).deliveryAddresses, isEmpty);
    });

    test('der Schema-Eintrag erlaubt null an der Rechnung und am Kunden', () {
      final schema = _json('test/fixtures/vertrag/invoice-api.schema.json');
      Map anfrage(String aufruf) => ((schema['endpoints'] as Map)[aufruf] as Map)['request'] as Map;
      expect(((anfrage('issueInvoice')['properties'] as Map)['deliveryAddress'] as Map)['type'], ['object', 'null']);
      final kunde = ((anfrage('createCustomer')['properties'] as Map)['customer'] as Map)['properties'] as Map;
      expect((kunde['deliveryAddresses'] as Map)['type'], ['array', 'null']);
      expect(invoiceErrorCodes, contains('invalid_delivery_address'));
    });
  });

  group('Abteilung und z. H. (Vertrag 1.50.0)', () {
    test('createCustomer schickt department und attention, der Kunde liest sie; updateCustomer löscht mit null', () async {
      final kunde = {
        'id': 'k8', 'type': 'company', 'name': 'Max Hollerer GmbH', 'country': 'AT',
        'department': 'Einkauf', 'attention': 'Mirela Weinzierl',
      };
      final (:api, :log) = _apiMit([_erfolg({'customer': kunde}), _erfolg({'customer': {...kunde, 'department': null}})]);
      final angelegt = await api.createCustomer(
        const CustomerInput(type: 'company', name: 'Max Hollerer GmbH', country: 'AT', department: 'Einkauf', attention: 'Mirela Weinzierl'),
        idempotencyKey: 'hollerer-kunde',
      );
      final gesendet = _params(log[0])['customer'] as Map;
      expect((gesendet['department'], gesendet['attention']), ('Einkauf', 'Mirela Weinzierl'));
      expect((angelegt.department, angelegt.attention), ('Einkauf', 'Mirela Weinzierl'));
      final geleert = await api.updateCustomer('k8', {'department': null});
      expect(_params(log[1]), {'customerId': 'k8', 'customer': {'department': null}});
      expect((geleert.department, geleert.attention), (null, 'Mirela Weinzierl'));
    });

    test('ohne Angabe kein Schlüssel; Altbestand ohne die Felder liest null', () {
      const ohne = CustomerInput(type: 'private', name: 'Mirela Weinzierl', country: 'AT');
      expect(ohne.toJson().containsKey('department'), isFalse);
      expect(ohne.toJson().containsKey('attention'), isFalse);
      final alt = Customer.fromJson(const {'id': 'k1', 'type': 'private', 'name': 'Mirela Weinzierl', 'country': 'AT'});
      expect((alt.department, alt.attention), (null, null));
      expect(CustomerInput.fromJson({...ohne.toJson(), 'attention': 'Frau Grabner'}).attention, 'Frau Grabner');
    });

    test('der Empfänger einer Rechnung trägt beide, wie beim Ausstellen eingefroren', () {
      final r = InvoiceRecipient.fromJson(const {
        'name': 'Max Hollerer GmbH', 'type': 'company', 'country': 'AT', 'isAuthority': false, 'department': 'Einkauf', 'attention': null,
      });
      expect((r.department, r.attention), ('Einkauf', null));
      expect(InvoiceRecipient.fields, containsAll(['department', 'attention']));
    });

    test('das Schema erlaubt null, der Code ist bekannt', () {
      final schema = _json('test/fixtures/vertrag/invoice-api.schema.json');
      Map anfrage(String aufruf) => ((schema['endpoints'] as Map)[aufruf] as Map)['request'] as Map;
      for (final aufruf in ['createCustomer', 'updateCustomer']) {
        final kunde = ((anfrage(aufruf)['properties'] as Map)['customer'] as Map)['properties'] as Map;
        for (final feld in ['department', 'attention']) {
          expect(kunde[feld], {'type': ['string', 'null'], 'maxLength': 100}, reason: '$aufruf.$feld');
        }
      }
      expect(invoiceErrorCodes, contains('invalid_recipient'));
    });
  });

  group('Reservierung einlösen (Vertrag 1.5.0)', () {
    test('items[].reservationId geht unverändert hinaus; Hinweis reservation_expired mit reservationId', () async {
      final (:api, :log) = _apiMit([
        _erfolg({
          'invoice': _rechnung,
          'replayed': false,
          'notice': [
            {'code': 'reservation_expired', 'reservationId': 'auto48', 'message': 'Die Reservierung war schon abgelaufen.'},
          ],
        }),
        _fehler('Die Reservierung passt nicht zur Position.', 'reservation_mismatch',
            {'field': 'items[0].reservationId', 'reservationId': 'auto48'}),
      ]);
      const anfrage = IssueInvoiceRequest(
        idempotencyKey: 'shop-rechnung-1001',
        priceMode: 'gross',
        serviceStart: '2026-10-06',
        stockLocationId: 'haupt',
        items: [
          IssueInvoiceItemInput(
              description: 'Roggenbrot', quantity: 2, unitPriceCents: 450, vatRate: 10, articleId: 'roggenbrot', reservationId: 'auto48'),
          InvoiceItemInput(description: 'Versand', quantity: 1, unitPriceCents: 490, vatRate: 20),
        ],
      );
      final r = await api.issueInvoice(anfrage);
      expect(_params(log[0]), {
        'idempotencyKey': 'shop-rechnung-1001',
        'priceMode': 'gross',
        'serviceStart': '2026-10-06',
        'stockLocationId': 'haupt',
        'items': [
          {
            'description': 'Roggenbrot',
            'quantity': 2,
            'unitPriceCents': 450,
            'vatRate': 10,
            'articleId': 'roggenbrot',
            'reservationId': 'auto48',
          },
          {'description': 'Versand', 'quantity': 1, 'unitPriceCents': 490, 'vatRate': 20},
        ],
      });
      expect(r.notice.single.code, 'reservation_expired');
      expect(r.notice.single.reservationId, 'auto48');
      expect(invoiceNoticeCodes, contains(r.notice.single.code));
      final e = await api.issueInvoice(anfrage).then<Object?>((_) => null, onError: (Object e) => e);
      expect(invoiceErrorCode(e), 'reservation_mismatch');
      expect((e! as KasseneckApiError).details['field'], 'items[0].reservationId');
    });

    test('ein Hinweis ohne reservationId liest sich wie bisher', () async {
      final (:api, log: _) = _apiMit([
        _erfolg({
          'invoice': _rechnung,
          'replayed': false,
          'notice': [
            {'code': 'place_of_supply_check', 'message': 'Leistungsort prüfen.'},
          ],
        }),
      ]);
      final r = await api.issueInvoice(
          const IssueInvoiceRequest(idempotencyKey: 'k', priceMode: 'net', serviceStart: '2026-10-06', items: []));
      expect(r.notice.single.reservationId, isNull);
    });

    test('fromJson liest reservationId nur an der Ausstellposition', () {
      final roh = {'description': 'X', 'quantity': 1, 'unitPriceCents': 1, 'vatRate': 10, 'articleId': 'a1', 'reservationId': 'r1'};
      final anfrage = IssueInvoiceRequest.fromJson({
        'idempotencyKey': 'k',
        'priceMode': 'net',
        'serviceStart': '2026-10-06',
        'items': [roh],
      });
      expect(anfrage.items.single, isA<IssueInvoiceItemInput>());
      expect((anfrage.items.single as IssueInvoiceItemInput).reservationId, 'r1');
      expect(anfrage.toJson()['items'], [roh]);
      expect(InvoiceItemInput.fromJson(roh).toJson().containsKey('reservationId'), isFalse);
      expect(CreditNoteItemInput.fromJson(roh).toJson().containsKey('reservationId'), isFalse,
          reason: 'an der Gutschrift weist der Server reservationId ab');
    });

    test('neue Codes hinten, in der Reihenfolge des Backends', () {
      final n = invoiceErrorCodes.length;
      expect(invoiceErrorCodes.sublist(n - 25, n - 23), ['einvoice_unavailable', 'amount_too_large']);
      expect(invoiceErrorCodes.sublist(n - 23, n - 21), ['vat_id_invalid', 'vat_id_check_pending']);
      expect(invoiceErrorCodes.sublist(n - 21, n - 18),
          ['reservation_not_found', 'reservation_mismatch', 'reservation_not_active']);
      // 11.7 (npm 1.16.0): Rechnungsnummer schon vergeben, hinter den Reservierungen.
      expect(invoiceErrorCodes[n - 18], 'invoice_number_taken');
      // 11.27 (npm 1.36.0): Pfand an Positionen, hinten angehaengt.
      expect(invoiceErrorCodes.sublist(n - 17, n - 12), [
        'deposit_not_enabled',
        'deposit_type_not_found',
        'deposit_set_by_server',
        'invalid_deposit_quantity',
        'invalid_deposit',
      ]);
      // 11.29 (npm 1.38.0): Kassenbeleg der Barzahlung noch nicht fertig, hinten angehaengt.
      expect(invoiceErrorCodes[n - 12], 'cash_receipt_pending');
      // 11.36 (npm 1.45.0): USt anderer Laender je Position (Stufe 1a), hinten angehaengt.
      expect(invoiceErrorCodes.sublist(n - 11, n - 4), [
        'vat_country_not_supported',
        'vat_country_not_registered',
        'vat_rate_date_not_covered',
        'vat_exemption_unknown',
        'foreign_vat_kind_not_supported',
        'mixed_tax_scheme',
        'customer_address_required',
      ]);
      // 11.40 (npm 1.49.0): Lieferadresse an Kunde und Rechnung, hinten angehaengt.
      expect(invoiceErrorCodes[n - 4], 'invalid_delivery_address');
      // 11.41 (npm 1.50.0): Abteilung und z. H. am Kunden, hinten angehaengt.
      expect(invoiceErrorCodes[n - 3], 'invalid_recipient');
      // 13.2 (npm 1.65.0): USt der Nachbarlaender, hinten angehaengt.
      expect(invoiceErrorCodes.sublist(n - 2), ['foreign_vat_customer_liable', 'vat_exemption_not_available']);
      expect(invoiceNoticeCodes.sublist(3), ['reservation_expired', 'einvoice_skipped', 'customs_single_trip_taxation']);
      for (final code in invoiceNoticeCodes) {
        expect(invoiceErrorCodes, isNot(contains(code)), reason: code);
      }
    });
  });
}
