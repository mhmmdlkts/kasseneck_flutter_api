import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/inventory.dart';

import 'helpers/lager_anfragen.dart';

/// Lieferungen der Lager-API (Wareneingang gegen erwartete Lieferung, seit
/// 11.38), Zwilling von `test/inventory-lieferung.test.ts` im npm-Paket
/// 1.47.0, gegen den Vertrags-Export `v3/antworten/lager.json` (erfundene
/// Daten: Baeckerei Kornblum, Muehle Sonnfeld). Dass jeder Fall mit seinen
/// Parametern hinausgeht und sein Code ankommt, prueft `lager_api_test.dart`;
/// hier stehen das Lesen der Modelle, Fehler je Zaehlung, der Abschluss, der
/// als Teil endet, Werte nur mit Kosten-Recht und die Pruefung vor dem Senden.
///
/// Verlustfrei heisst hier wie im npm-Paket: jedes Feld des Drahts steht mit
/// demselben Wert im Modell (`toJson()`), rekursiv. Das Modell darf mehr
/// tragen (eine leere Liste `operationIds` am laufenden Abschluss, `null` an
/// einem Ergebnis ohne Fehler), nie weniger. Was ohne Recht fehlen muss,
/// pruefen eigene Tests ausdruecklich.

const _apiKey = 'kr_test_Beispielschluessel0123456789';

Map<String, dynamic> _json(String pfad) => jsonDecode(File(pfad).readAsStringSync()) as Map<String, dynamic>;

final _faelle = (_json('test/fixtures/vertrag/v3/antworten/lager.json')['cases'] as List).cast<Map<String, dynamic>>();
final _vokabular = _json('test/fixtures/vertrag/v3/v3-vokabular.json');

/// Dieselben Antworten am Kassenweg (gleiche Positivlisten nach aussen); hier nur als Drahtbeispiel.
final _kasse = _json('test/fixtures/vertrag/v3/antworten/kasse.json')['endpoints'] as Map<String, dynamic>;

Map<String, dynamic> _fall(String name) => _faelle.firstWhere((c) => c['name'] == name);
Map<String, dynamic> _daten(String name) => (_fall(name)['response'] as Map)['data'] as Map<String, dynamic>;
Map<String, dynamic> _kassenFall(String endpunkt, String name) =>
    ((_kasse[endpunkt] as Map)['cases'] as List).cast<Map<String, dynamic>>().firstWhere((c) => c['case'] == name);

/// Tiefe Kopie, damit ein Test die Vertragsdaten nie veraendert.
T _kopie<T>(T wert) => jsonDecode(jsonEncode(wert)) as T;

final _lieferFaelle =
    _faelle.where((c) => RegExp('InboundDeliver|ArticleCode').hasMatch(c['endpoint'] as String)).toList();

http.Response _antwort(Object? rumpf) => http.Response.bytes(
  utf8.encode(jsonEncode(rumpf)),
  200,
  headers: {'content-type': 'application/json', 'kasseneck-api-version': 'v3'},
);
http.Response _erfolg(Object? data) => _antwort({'status': 'success', 'message': '', 'data': data});
http.Response _fehler(String code) =>
    _antwort({'status': 'error', 'message': 'Bitte Eingaben prüfen.', 'code': code, 'data': {'code': code}});

({InventoryClient lager, List<http.Request> anfragen}) _client(List<http.Response> antworten) {
  final anfragen = <http.Request>[];
  var i = 0;
  final mock = MockClient((request) async {
    anfragen.add(request);
    if (i >= antworten.length) throw StateError('Attrappe: keine Antwort mehr vorbereitet');
    return antworten[i++];
  });
  return (lager: InventoryClient(apiKey: _apiKey, httpClient: mock), anfragen: anfragen);
}

Map<String, dynamic> _params(http.Request r) =>
    (jsonDecode(r.body) as Map<String, dynamic>)['params'] as Map<String, dynamic>;

final Matcher _antwortfehler = isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'response');
final TypeMatcher<KasseneckValidationError> _anfragefehler =
    isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'request');

/// Jedes Feld des Drahts steht im Modell, mit demselben Wert (rekursiv).
void _traegt(Object? modell, Object? draht, String pfad) {
  if (draht is Map) {
    expect(modell, isA<Map>(), reason: '$pfad: kein Objekt');
    for (final e in draht.entries) {
      expect((modell as Map).containsKey(e.key) || e.value == null, isTrue, reason: '$pfad.${e.key} fehlt im Modell');
      _traegt(modell[e.key], e.value, '$pfad.${e.key}');
    }
    return;
  }
  if (draht is List) {
    expect(modell, isA<List>(), reason: '$pfad: keine Liste');
    expect((modell as List).length, draht.length, reason: '$pfad: Laenge');
    for (final (i, x) in draht.indexed) {
      _traegt(modell[i], x, '$pfad[$i]');
    }
    return;
  }
  expect(modell, draht, reason: pfad);
}

/// Das Modell als Draht: was der Aufruf liefert, in der Form von `data`.
Object? _alsDraht(String endpunkt, Object? ergebnis) => switch (ergebnis) {
  InboundDelivery l when endpunkt == 'startInboundDelivery' => {'inboundDelivery': l.toJson()},
  InboundDeliveryPage s => s.toJson(),
  InboundDeliveryDetail s => s.toJson(),
  InboundDeliveryCountPage s => s.toJson(),
  InboundDeliveryCountResult s => s.toJson(),
  InboundDeliveryVoidResult s => s.toJson(),
  InboundDeliveryCloseResult s => s.toJson(),
  ArticleCodeLearnResult s => s.toJson(),
  _ => throw StateError('$endpunkt: unbekanntes Ergebnis $ergebnis'),
};

void main() {
  group('Vertrag', () {
    test('jeder der acht Endpunkte kommt vor, mit Erfolg und Fehlern', () {
      expect(_lieferFaelle.map((c) => c['endpoint']).toSet(), {
        'listInboundDeliveries', 'getInboundDelivery', 'listInboundDeliveryCounts', 'startInboundDelivery',
        'recordInboundDeliveryCounts', 'voidInboundDeliveryCount', 'closeInboundDelivery', 'learnArticleCode',
      });
      expect(_lieferFaelle.length, greaterThanOrEqualTo(14));
      // Seit 11.43 stehen dahinter die zwei Lese-Aufrufe der Abgaenge (im Vertrag am Ende der Liste).
      expect(inventoryEndpoints.sublist(inventoryEndpoints.length - 10, inventoryEndpoints.length - 2), [
        'listInboundDeliveries', 'getInboundDelivery', 'listInboundDeliveryCounts', 'startInboundDelivery',
        'recordInboundDeliveryCounts', 'voidInboundDeliveryCount', 'closeInboundDelivery', 'learnArticleCode',
      ]);
    });

    test('Status und Abschlussarten sind die Werte des Vertrags (paramWerte), in Vertragsreihenfolge', () {
      List<Object?> werte(String schema, String feld) =>
          ((((_vokabular['schemas'] as Map)[schema] as Map)['paramWerte'] as Map)[feld] as Map).values.toList();
      expect(inboundDeliveryStatuses, ['open', 'partial', 'completed', 'cancelled']);
      expect(inboundDeliveryStatuses, werte('listInboundDeliveries', 'status'));
      expect(inboundDeliveryStatuses, werte('listMyInboundDeliveries', 'status'));
      expect(inboundDeliveryCloseTypes, ['partial', 'complete']);
      expect(inboundDeliveryCloseTypes, werte('closeInboundDelivery', 'type'));
      expect(inboundDeliveryCloseTypes, werte('closeMyInboundDelivery', 'type'));
      expect(inboundDeliveryCountsMax, 50);
      // Die Codes der Lieferungen stehen im Katalog des Lagers, in Vertragsreihenfolge hinten; die Codes von
      // Ware ausbuchen (11.43) stehen im Vertrag vor code_not_found.
      const abgang = [
        'recipient_not_allowed', 'recipient_kind_mismatch', 'recipient_id_required', 'purchase_price_required',
        'customer_not_found', 'gift_limit_entries',
      ];
      expect(inventoryErrorCodes.sublist(inventoryErrorCodes.length - 25).where((c) => !abgang.contains(c)), [
        'inbound_delivery_not_found', 'inbound_delivery_closed', 'inbound_delivery_closing', 'inbound_delivery_has_bookings',
        'invoice_has_no_lines', 'invoice_already_linked', 'invoice_missing', 'position_not_found', 'count_already_booked',
        'deviation_not_found', 'deviation_already_resolved', 'price_required', 'invalid_code', 'too_many_codes',
        'serial_articles_not_supported', 'invalid_expiry', 'invoice_not_found', 'too_many_clarifications', 'code_not_found',
      ]);
      expect(inventoryErrorCodes.sublist(inventoryErrorCodes.length - 7, inventoryErrorCodes.length - 1), abgang);
      expect(isInventoryWarningCode('booking_failed'), isTrue);
    });

    test('jeder Erfolgsfall liest jedes Feld des Drahts', () async {
      var gelesen = 0;
      for (final c in _lieferFaelle.where((c) => (c['response'] as Map)['status'] == 'success')) {
        final endpunkt = c['endpoint'] as String;
        final (:lager, :anfragen) = _client([_antwort(c['response'])]);
        final ergebnis = await schreibAufruf(lager, endpunkt, _kopie(c['params'] as Map<String, dynamic>));
        expect(_params(anfragen.single), c['params'], reason: '${c['name']}: Parameter');
        _traegt(_alsDraht(endpunkt, ergebnis), (c['response'] as Map)['data'], c['name'] as String);
        gelesen++;
      }
      expect(gelesen, greaterThanOrEqualTo(10));
    });

    test('jeder Fehlerfall ergibt den Code des Falls', () async {
      for (final c in _lieferFaelle.where((c) => (c['response'] as Map)['status'] == 'error')) {
        if (c['name'] == 'error_record_inbound_delivery_counts_validation') continue; // nicht baubar, siehe lager_api_test
        final (:lager, anfragen: _) = _client([_antwort(c['response'])]);
        Object? fehler;
        try {
          await schreibAufruf(lager, c['endpoint'] as String, _kopie(c['params'] as Map<String, dynamic>));
        } catch (e) {
          fehler = e;
        }
        expect(inventoryErrorCode(fehler), (c['response'] as Map)['code'], reason: c['name'] as String);
      }
      Future<Object?> fehler(String name) async {
        final (:lager, anfragen: _) = _client([_antwort(_fall(name)['response'])]);
        try {
          await schreibAufruf(lager, _fall(name)['endpoint'] as String, _kopie(_fall(name)['params'] as Map<String, dynamic>));
        } catch (e) {
          return e;
        }
        return null;
      }

      // code_taken nennt den Artikel, dem der Code schon gehoert; invoice_missing: ohne Rechnung nur als Teil.
      expect(isInventoryError(await fehler('error_learn_article_code_taken'), 'code_taken'), isTrue);
      expect(isInventoryError(await fehler('error_close_inbound_delivery_invoice_missing'), 'invoice_missing'), isTrue);
    });
  });

  group('Zaehlen', () {
    test('Fehler je Zaehlung stehen im Ergebnis und werfen nicht; die uebrigen Zaehlungen gelten', () async {
      // Dieselbe Antwortform wie am Kassenweg; der Lager-Export hat keinen Fall mit Fehlern je Zaehlung.
      final teils = _kassenFall('recordMyInboundDeliveryCounts', 'success_partial_errors');
      final konflikt = _kassenFall('recordMyInboundDeliveryCounts', 'key_conflict');
      final (:lager, :anfragen) = _client([_antwort(teils['response']), _antwort(konflikt['response'])]);
      final r = await lager.recordInboundDeliveryCounts(RecordInboundDeliveryCountsRequest(
        inboundDeliveryId: 'lf_rechnung',
        counts: lieferungZaehlungen((teils['params'] as Map)['counts']),
      ));
      _traegt(r.toJson(), (teils['response'] as Map)['data'], 'teils');
      expect([for (final e in r.results) (e.result, e.error?.code)], [
        ('error', 'article_not_found'),
        ('error', 'invalid_quantity'),
        ('error', 'invalid_expiry'),
        ('error', 'position_not_found'),
        ('counted', null),
      ]);
      // Ein Fehler hat keine Zaehlung: countId ist null, nie ein leerer Text.
      expect(r.results.first.countId, isNull);
      expect(r.results.first.error!.message, 'Artikel nicht gefunden.');
      expect(r.results.last.error, isNull);
      expect(_params(anfragen.first)['counts'], (teils['params'] as Map)['counts']);
      // Derselbe Schluessel mit anderem Inhalt: Fehler dieser Zaehlung, kein Wurf.
      final k = await lager.recordInboundDeliveryCounts(RecordInboundDeliveryCountsRequest(
        inboundDeliveryId: 'lf_rechnung',
        counts: lieferungZaehlungen((konflikt['params'] as Map)['counts']),
      ));
      expect(k.results.single.result, 'error');
      expect(k.results.single.error!.code, 'idempotency_conflict');
    });

    test('eine Wiederholung bestaetigt mit repeated und derselben Zaehlung', () async {
      final (:lager, anfragen: _) = _client([
        _antwort(_fall('record_inbound_delivery_counts')['response']),
        _antwort(_fall('record_inbound_delivery_counts_replayed')['response']),
      ]);
      final erst = await schreibAufruf(lager, 'recordInboundDeliveryCounts',
          _kopie(_fall('record_inbound_delivery_counts')['params'] as Map<String, dynamic>)) as InboundDeliveryCountResult;
      final wieder = await schreibAufruf(lager, 'recordInboundDeliveryCounts',
          _kopie(_fall('record_inbound_delivery_counts_replayed')['params'] as Map<String, dynamic>)) as InboundDeliveryCountResult;
      expect(wieder.results.map((r) => r.result), ['repeated', 'repeated', 'repeated']);
      expect(wieder.results.map((r) => r.countId), erst.results.map((r) => r.countId));
      expect(erst.results[2].result, 'unknown_code');
      expect(erst.serverMs, _daten('record_inbound_delivery_counts')['serverMs']);
    });

    test('der Stapel traegt keinen Schluessel oben; jede Zaehlung ihren eigenen', () async {
      final c = _fall('record_inbound_delivery_counts');
      final (:lager, :anfragen) = _client([_antwort(c['response'])]);
      await schreibAufruf(lager, 'recordInboundDeliveryCounts', _kopie(c['params'] as Map<String, dynamic>));
      final gesendet = _params(anfragen.single);
      expect(gesendet.containsKey('idempotencyKey'), isFalse);
      expect([for (final z in gesendet['counts'] as List) (z as Map)['idempotencyKey']],
          ['shop-lf-scan-1', 'shop-lf-scan-2', 'shop-lf-scan-3']);
      expect(gesendet['operatorName'], 'Lena Lager');
    });
  });

  group('Abschluss', () {
    test('complete kann als partial enden (booking_failed je Position), Mengen bleiben offen', () async {
      // Gebaut aus close_inbound_delivery_partial nach den Positivlisten des Backends; der Vertrag
      // fuehrt diesen Ausgang nicht als Fall.
      final vorlage = _fall('close_inbound_delivery_partial');
      final warnungen = [
        {'code': 'booking_failed', 'positionId': '002', 'articleId': 'kipferl', 'reason': 'article_not_found'},
        {'code': 'booking_failed', 'operationId': 'lieferung_sonnfeld1_1_2', 'reason': 'article_not_found'},
      ];
      final kopf = _kopie(_daten('close_inbound_delivery_partial')['inboundDelivery'] as Map<String, dynamic>);
      final daten = {
        'inboundDelivery': {
          ...kopf,
          'status': 'partial',
          'closings': [
            {...((kopf['closings'] as List).first as Map), 'type': 'complete', 'warnings': warnungen},
          ],
        },
        'operationIds': ['lieferung_sonnfeld1_1_1'],
        'warnings': warnungen,
      };
      final (:lager, :anfragen) = _client([_erfolg(daten), _antwort(vorlage['response'])]);
      final r = await lager.closeInboundDelivery(const CloseInboundDeliveryRequest(
        idempotencyKey: 'shop-lf-schluss-1',
        inboundDeliveryId: 'sonnfeld1',
        type: 'complete',
      ));
      expect(_params(anfragen.first)['type'], 'complete');
      _traegt(r.toJson(), daten, 'complete_teils');
      expect(r.inboundDelivery.status, 'partial', reason: 'erledigt verlangt, als Teil geendet');
      expect(r.inboundDelivery.closings.single.type, 'complete');
      expect(r.inboundDelivery.closings.single.missing, isNull, reason: 'kein fehlt bei einem abgewiesenen Teil');
      final erste = r.warnings.first;
      expect([erste.code, erste.positionId, erste.articleId, erste.operationId, erste.reason],
          ['booking_failed', '002', 'kipferl', null, 'article_not_found']);
      final zweite = r.warnings.last;
      expect([zweite.positionId, zweite.articleId, zweite.operationId], [null, null, 'lieferung_sonnfeld1_1_2']);
      expect(isInventoryWarningCode('booking_failed'), isTrue);
      // Ohne Hinweise: leere Liste, nie null.
      final ohne = await schreibAufruf(lager, 'closeInboundDelivery', _kopie(vorlage['params'] as Map<String, dynamic>))
          as InboundDeliveryCloseResult;
      expect(ohne.warnings, isEmpty);
      expect(ohne.operationIds, ['lieferung_sonnfeld1_1_1']);
    });

    test('ein laufender Abschluss steht am Kopf (closing), ohne Ende und ohne Vorgaenge', () async {
      final liste = _kassenFall('listMyInboundDeliveries', 'success_cashier');
      final (:lager, anfragen: _) = _client([_antwort(liste['response'])]);
      final seite = await lager.listInboundDeliveries();
      final laeuft = seite.inboundDeliveries.firstWhere((x) => x.id == 'lf_laeuft');
      expect(laeuft.closing!.number, 1);
      expect(laeuft.closing!.parts, 1);
      expect(laeuft.closing!.completedAt, isNull);
      expect(laeuft.closing!.operationIds, isEmpty);
      expect(laeuft.closing!.by!.name, 'Anna Chef');
      // Die Liste traegt Positionen und offene Menge, der Einzelabruf nicht.
      expect(seite.inboundDeliveries[1].positionCount, 2);
      expect(seite.inboundDeliveries[1].openQuantity, 13000);
    });
  });

  group('Werte und Artikel', () {
    test('Werte nur mit Kosten-Recht: ohne fehlen sie (null, nicht im Draht), mit Recht stehen sie da', () async {
      final owner = _kassenFall('closeMyInboundDelivery', 'success_completed_owner');
      final (:lager, anfragen: _) = _client([
        _antwort(_fall('get_inbound_delivery')['response']),
        _antwort(_fall('get_inbound_delivery_with_costs')['response']),
        _antwort(_fall('close_inbound_delivery_partial')['response']),
        _antwort(owner['response']),
      ]);
      final ohne = await lager.getInboundDelivery('sonnfeld1');
      expect([ohne.inboundDelivery.goodsValueCents, ohne.inboundDelivery.landedCosts], [null, null]);
      expect([ohne.inboundDelivery.positionCount, ohne.inboundDelivery.openQuantity], [null, null]);
      final ohneDraht = ohne.inboundDelivery.toJson();
      for (final k in ['goodsValueCents', 'landedCosts', 'positionCount', 'openQuantity']) {
        expect(ohneDraht.containsKey(k), isFalse, reason: k);
      }
      for (final p in ohne.positions) {
        expect([p.lineValueCents, p.bookedValueCents], [null, null]);
        expect(p.toJson().keys, isNot(contains('lineValueCents')));
        expect(p.toJson().keys, isNot(contains('bookedValueCents')));
      }
      final mit = await lager.getInboundDelivery('sonnfeld1');
      expect(mit.inboundDelivery.goodsValueCents, 4600);
      expect([for (final n in mit.inboundDelivery.landedCosts!) n.toJson()], [
        {'type': 'freight', 'line': 2, 'amountCents': 500, 'text': 'Zustellung'},
      ]);
      expect([for (final v in mit.inboundDelivery.closings.single.operations!) (v.id, v.valueCents)],
          [('lieferung_sonnfeld1_1_1', 2400)]);
      expect(mit.positions.first.lineValueCents, 2400);
      expect(mit.positions[1].bookedValueCents, 0);
      // Rot-Probe: ohne Recht traegt der Abschluss keine Vorgaenge mit Wert.
      final teil = await lager.closeInboundDelivery(const CloseInboundDeliveryRequest(
          idempotencyKey: 'shop-lf-schluss-1', inboundDeliveryId: 'sonnfeld1', type: 'partial'));
      expect(teil.inboundDelivery.closings.single.operations, isNull);
      expect(teil.inboundDelivery.closings.single.toJson().containsKey('operations'), isFalse);
      // Mit Recht und ohne Wert: null bleibt null, die Liste ist leer (Inhaberin, erledigt ohne Warenwert).
      final r = await lager.closeInboundDelivery(
          const CloseInboundDeliveryRequest(idempotencyKey: 'a-1', inboundDeliveryId: 'lf_rechnung', type: 'complete'));
      expect(r.inboundDelivery.goodsValueCents, isNull);
      expect(r.inboundDelivery.landedCosts, isEmpty);
      expect(r.inboundDelivery.toJson()['landedCosts'], isEmpty);
      expect([for (final f in r.inboundDelivery.closings.single.missing!) (f.positionId, f.quantity)],
          [('001', 8000), ('002', 5000)]);
    });

    test('Positionen: Artikel mit gelernten Codes samt Faktor; ein fehlender Artikel ist null', () async {
      final d = _kopie(_daten('get_inbound_delivery'));
      final ohneArtikel = {
        ...d,
        'positions': [
          {...((d['positions'] as List).first as Map), 'article': null},
        ],
      };
      final (:lager, anfragen: _) = _client([_antwort(_fall('learn_article_code')['response']), _erfolg(ohneArtikel)]);
      final gelernt = await schreibAufruf(
          lager, 'learnArticleCode', _kopie(_fall('learn_article_code')['params'] as Map<String, dynamic>)) as ArticleCodeLearnResult;
      expect([gelernt.code.code, gelernt.code.factor, gelernt.code.created], ['MS-KARTON-10', 10000, true]);
      expect([for (final z in gelernt.positions.first.article!.additionalCodes) (z.code, z.factor)], [('MS-KARTON-10', 10000)]);
      final r = await lager.getInboundDelivery('sonnfeld1');
      expect(r.positions.single.article, isNull);
      expect(r.serverMs, d['serverMs']);
    });

    test('Lesen ist streng: Bruchzahl, leere Kennung und fehlende Serverzeit sind Antwortfehler', () async {
      final d = _kopie(_daten('get_inbound_delivery'));
      final position = (d['positions'] as List).first as Map;
      for (final kaputt in [
        {...d, 'positions': [{...position, 'countedQuantity': 1.5}]},
        {...d, 'inboundDelivery': {...(d['inboundDelivery'] as Map), 'id': ''}},
        {...d}..remove('serverMs'),
        {...d, 'serverMs': '1791274028000'},
        {...d, 'unknownCodes': [{'countId': 'z1', 'factor': 1000}]},
      ]) {
        final (:lager, anfragen: _) = _client([_erfolg(kaputt)]);
        await expectLater(lager.getInboundDelivery('sonnfeld1'), throwsA(_antwortfehler));
      }
      // Ein Ergebnis `error` ohne Fehler waere ein stiller Erfolg.
      final (:lager, anfragen: _) = _client([
        _erfolg({
          'results': [{'idempotencyKey': 'k', 'result': 'error', 'countId': null}],
          'positions': [],
          'serverMs': 1,
        }),
      ]);
      await expectLater(
        lager.recordInboundDeliveryCounts(const RecordInboundDeliveryCountsRequest(
          inboundDeliveryId: 'sonnfeld1',
          counts: [InboundDeliveryCountInput(idempotencyKey: 'k', articleId: 'kipferl', quantity: 1000)],
        )),
        throwsA(_antwortfehler),
      );
    });
  });

  group('Senden', () {
    test('changedSince ist das serverMs der letzten Antwort: eine Ganzzahl im sicheren Bereich', () async {
      final d = _daten('get_inbound_delivery');
      final (:lager, :anfragen) = _client([_erfolg(d)]);
      await lager.getInboundDelivery('sonnfeld1', changedSince: d['serverMs'] as int);
      expect(_params(anfragen.single), {'inboundDeliveryId': 'sonnfeld1', 'changedSince': d['serverMs']});
      final leer = _client([]);
      await expectLater(leer.lager.getInboundDelivery('sonnfeld1', changedSince: 9007199254740992), throwsA(_anfragefehler));
      await expectLater(leer.lager.getInboundDelivery(''), throwsA(_anfragefehler));
      await expectLater(leer.lager.getInboundDelivery(' '), throwsA(_anfragefehler));
      expect(leer.anfragen, isEmpty);
    });

    test('vor dem Senden nur sicher Falsches; Fachliches (Menge 0, Faktor 0, falscher Tag) geht hinaus', () async {
      Future<void> abgewiesen(Future<Object?> Function(InventoryClient l) f, String grund) async {
        final (:lager, :anfragen) = _client([]);
        await expectLater(
            f(lager), throwsA(_anfragefehler.having((e) => e.reason, 'reason', contains(grund))));
        expect(anfragen, isEmpty, reason: grund);
      }

      const kipferl = InboundDeliveryCountInput(idempotencyKey: 'k', articleId: 'kipferl', quantity: 1000);
      await abgewiesen(
          (l) => l.recordInboundDeliveryCounts(const RecordInboundDeliveryCountsRequest(inboundDeliveryId: 'sonnfeld1', counts: [])),
          'counts');
      await abgewiesen(
          (l) => l.recordInboundDeliveryCounts(const RecordInboundDeliveryCountsRequest(
              inboundDeliveryId: 'sonnfeld1',
              counts: [InboundDeliveryCountInput(idempotencyKey: ' ', articleId: 'kipferl', quantity: 1000)])),
          'counts[0].idempotencyKey');
      await abgewiesen(
          (l) => l.recordInboundDeliveryCounts(RecordInboundDeliveryCountsRequest(
              inboundDeliveryId: 'sonnfeld1',
              counts: [kipferl, InboundDeliveryCountInput(idempotencyKey: 'x' * 121, articleId: 'kipferl', quantity: 1000)])),
          'counts[1].idempotencyKey');
      await abgewiesen(
          (l) => l.recordInboundDeliveryCounts(const RecordInboundDeliveryCountsRequest(
              inboundDeliveryId: 'sonnfeld1',
              counts: [InboundDeliveryCountInput(idempotencyKey: 'k', articleId: 'kipferl', quantity: 9007199254740992)])),
          'counts[0].quantity');
      await abgewiesen(
          (l) => l.recordInboundDeliveryCounts(const RecordInboundDeliveryCountsRequest(inboundDeliveryId: '', counts: [kipferl])),
          'inboundDeliveryId');
      await abgewiesen((l) => l.startInboundDelivery(const StartInboundDeliveryRequest(idempotencyKey: '')), 'idempotencyKey');
      await abgewiesen(
          (l) => l.voidInboundDeliveryCount(const VoidInboundDeliveryCountRequest(
              idempotencyKey: 'k', inboundDeliveryId: 'sonnfeld1', countId: 'z1', reason: ' ')),
          'reason');
      await abgewiesen(
          (l) => l.voidInboundDeliveryCount(const VoidInboundDeliveryCountRequest(
              idempotencyKey: 'k', inboundDeliveryId: 'sonnfeld1', countId: '', reason: 'doppelt')),
          'countId');
      await abgewiesen(
          (l) => l.closeInboundDelivery(
              const CloseInboundDeliveryRequest(idempotencyKey: 'k', inboundDeliveryId: 'sonnfeld1', type: '')),
          'type');
      await abgewiesen(
          (l) => l.closeInboundDelivery(
              const CloseInboundDeliveryRequest(idempotencyKey: '', inboundDeliveryId: 'sonnfeld1', type: 'partial')),
          'idempotencyKey');
      await abgewiesen(
          (l) => l.learnArticleCode(const LearnArticleCodeRequest(idempotencyKey: 'k', code: '', articleId: 'roggenbrot')),
          'code');
      await abgewiesen(
          (l) => l.learnArticleCode(const LearnArticleCodeRequest(idempotencyKey: 'k', code: 'MS-1', articleId: ' ')),
          'articleId');
      await abgewiesen(
          (l) => l.learnArticleCode(const LearnArticleCodeRequest(
              idempotencyKey: 'k', code: 'MS-1', articleId: 'roggenbrot', inboundDeliveryId: '')),
          'inboundDeliveryId');
      await abgewiesen((l) => l.listInboundDeliveryCounts(inboundDeliveryId: ''), 'inboundDeliveryId');
      await abgewiesen((l) => l.listInboundDeliveries(cursor: ''), 'cursor');

      // Was nur der Server beurteilt, geht hinaus: Menge 0, ungueltiger Tag, Faktor 0, zwei Ziele,
      // mehr als 50 Zaehlungen, ein unbekannter Status oder eine unbekannte Abschlussart.
      Future<void> erlaubt(Future<Object?> Function(InventoryClient l) f) async {
        final (:lager, :anfragen) = _client([_fehler('validation')]);
        Object? fehler;
        try {
          await f(lager);
        } catch (e) {
          fehler = e;
        }
        expect(inventoryErrorCode(fehler), 'validation');
        expect(anfragen, hasLength(1));
      }

      await erlaubt((l) => l.recordInboundDeliveryCounts(const RecordInboundDeliveryCountsRequest(
          inboundDeliveryId: 'sonnfeld1',
          counts: [InboundDeliveryCountInput(idempotencyKey: 'k', articleId: 'kipferl', quantity: 0, expiresOn: '2027-02-30')])));
      await erlaubt((l) => l.recordInboundDeliveryCounts(const RecordInboundDeliveryCountsRequest(
          inboundDeliveryId: 'sonnfeld1',
          counts: [InboundDeliveryCountInput(idempotencyKey: 'k', articleId: 'kipferl', code: '4006381333931', quantity: 1000)])));
      await erlaubt((l) => l.recordInboundDeliveryCounts(RecordInboundDeliveryCountsRequest(
          inboundDeliveryId: 'sonnfeld1',
          counts: [
            for (var i = 0; i <= inboundDeliveryCountsMax; i++)
              InboundDeliveryCountInput(idempotencyKey: 'k-$i', articleId: 'kipferl', quantity: 1000),
          ])));
      await erlaubt((l) => l.learnArticleCode(
          const LearnArticleCodeRequest(idempotencyKey: 'k', code: 'ab', articleId: 'roggenbrot', factor: 0)));
      await erlaubt((l) => l.closeInboundDelivery(
          const CloseInboundDeliveryRequest(idempotencyKey: 'k', inboundDeliveryId: 'sonnfeld1', type: 'halb')));
      await erlaubt((l) => l.listInboundDeliveries(status: 'gibtsnicht'));
    });

    test('Schreiben hat Wirkung: Zeitlimit beim Zaehlen, Abschliessen und Code lernen ist unklar, Lesen abgelehnt', () async {
      final lager = InventoryClient(
        apiKey: _apiKey,
        httpClient: MockClient((_) => Completer<http.Response>().future),
        timeout: const Duration(milliseconds: 20),
      );
      Future<Object?> fehler(Future<Object?> aufruf) async {
        try {
          await aufruf;
        } catch (e) {
          return e;
        }
        return null;
      }

      const zaehlung = InboundDeliveryCountInput(idempotencyKey: 'k-1', articleId: 'kipferl', quantity: 1000);
      for (final schreiben in [
        () => lager.recordInboundDeliveryCounts(
            const RecordInboundDeliveryCountsRequest(inboundDeliveryId: 'sonnfeld1', counts: [zaehlung])),
        () => lager.startInboundDelivery(const StartInboundDeliveryRequest(idempotencyKey: 'st-1')),
        () => lager.voidInboundDeliveryCount(const VoidInboundDeliveryCountRequest(
            idempotencyKey: 's-1', inboundDeliveryId: 'sonnfeld1', countId: 'z1', reason: 'Doppelt gescannt')),
        () => lager.closeInboundDelivery(
            const CloseInboundDeliveryRequest(idempotencyKey: 'a-1', inboundDeliveryId: 'sonnfeld1', type: 'partial')),
        () => lager.learnArticleCode(
            const LearnArticleCodeRequest(idempotencyKey: 'l-1', code: 'MS-KARTON-10', articleId: 'roggenbrot')),
      ]) {
        expect(isOutcomeUnknown(await fehler(schreiben())), isTrue);
      }
      for (final lesen in [
        () => lager.getInboundDelivery('sonnfeld1'),
        () => lager.listInboundDeliveries(),
        () => lager.listInboundDeliveryCounts(inboundDeliveryId: 'sonnfeld1'),
      ]) {
        expect(await fehler(lesen()), isA<KasseneckHttpError>().having((e) => e.outcome, 'outcome', ErrorOutcome.rejected));
      }
    });

    test('Blaettern: iterateInboundDeliveries und iterateInboundDeliveryCounts folgen nextCursor', () async {
      final kopf = _kopie((_daten('list_inbound_deliveries')['inboundDeliveries'] as List).first as Map<String, dynamic>);
      final (:lager, :anfragen) = _client([
        _erfolg({'inboundDeliveries': [kopf], 'nextCursor': 'c1'}),
        _erfolg({
          'inboundDeliveries': [
            {...kopf, 'id': 'sonnfeld2'},
          ],
          'nextCursor': null,
        }),
      ]);
      final ids = await lager.iterateInboundDeliveries(status: 'open').map((l) => l.id).toList();
      expect(ids, ['sonnfeld1', 'sonnfeld2']);
      expect(anfragen.map(_params), [
        {'status': 'open'},
        {'status': 'open', 'cursor': 'c1'},
      ]);
      final zaehlung = _kopie((_daten('list_inbound_delivery_counts')['counts'] as List).first as Map<String, dynamic>);
      final z = _client([
        _erfolg({'counts': [zaehlung], 'nextCursor': 'z1'}),
        _erfolg({'counts': [zaehlung], 'nextCursor': null}),
      ]);
      final counts = await z.lager.iterateInboundDeliveryCounts(inboundDeliveryId: 'sonnfeld1', positionId: '001').toList();
      expect(counts, hasLength(2));
      expect(z.anfragen.map(_params), [
        {'inboundDeliveryId': 'sonnfeld1', 'positionId': '001'},
        {'inboundDeliveryId': 'sonnfeld1', 'positionId': '001', 'cursor': 'z1'},
      ]);
      // Derselbe Cursor zweimal waere eine Endlosschleife.
      final schleife = _client([
        _erfolg({'counts': [zaehlung], 'nextCursor': 'z1'}),
        _erfolg({'counts': [zaehlung], 'nextCursor': 'z1'}),
      ]);
      await expectLater(
          schleife.lager.iterateInboundDeliveryCounts(inboundDeliveryId: 'sonnfeld1').toList(), throwsA(_antwortfehler));
    });
  });
}
