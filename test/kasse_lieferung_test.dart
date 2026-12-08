import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/pos.dart';
import 'package:kasseneck_api/register.dart';

/// Wareneingang an der Kasse (Lieferungen, seit 11.38), Zwilling von
/// `test/pos-lieferung.test.ts` im npm-Paket 1.47.0: die acht Aufrufe des
/// Kassenwegs gegen `v3/antworten/kasse.json`, Fehler je Zaehlung im Erfolg,
/// Werte nur mit `stockCosts`, der unklare Ausgang beim Schreiben und die
/// Saetze. Dass jeder Fall mit seinen Parametern hinausgeht und sein Code
/// ankommt, prueft auch `kasse_v3_test.dart`.
///
/// Der Test liest nur `pos.dart` und `register.dart`: fehlt dort ein Modell
/// oder die Eingabe einer Zaehlung, wird er rot.

Map<String, dynamic> _json(String pfad) => jsonDecode(File(pfad).readAsStringSync()) as Map<String, dynamic>;

final _endpunkte = _json('test/fixtures/vertrag/v3/antworten/kasse.json')['endpoints'] as Map<String, dynamic>;

const _lieferung = [
  'listMyInboundDeliveries',
  'getMyInboundDelivery',
  'listMyInboundDeliveryCounts',
  'startMyInboundDelivery',
  'recordMyInboundDeliveryCounts',
  'voidMyInboundDeliveryCount',
  'closeMyInboundDelivery',
  'learnMyArticleCode',
];

Iterable<Map<String, dynamic>> _faelle(String endpunkt) => ((_endpunkte[endpunkt] as Map)['cases'] as List)
    .cast<Map<String, dynamic>>()
    .where((f) => f['method'] == 'POST' && f['params'] is Map && !(f['params'] as Map).containsKey(r'$body'));

Map<String, dynamic> _fall(String endpunkt, String name) => _faelle(endpunkt).firstWhere((f) => f['case'] == name);

/// Faelle, die das Paket schon vor dem Senden abweist (sicher falsch ohne
/// Netz): genau diese, wie `VOR_DEM_SENDEN` im npm-Paket.
const _vorDemSenden = {
  'getMyInboundDelivery/data_missing': 'inboundDeliveryId fehlt',
  'startMyInboundDelivery/key_missing': 'idempotencyKey fehlt',
  'recordMyInboundDeliveryCounts/counts_empty': 'counts ist leer',
  'recordMyInboundDeliveryCounts/key_missing': 'counts[0] ohne idempotencyKey',
  'voidMyInboundDeliveryCount/data_missing': 'countId fehlt',
  'voidMyInboundDeliveryCount/reason_missing': 'leerer Grund',
  'voidMyInboundDeliveryCount/key_missing': 'idempotencyKey fehlt',
  'closeMyInboundDelivery/data_missing': 'type fehlt',
  'closeMyInboundDelivery/key_missing': 'idempotencyKey fehlt',
  'learnMyArticleCode/data_missing': 'code fehlt',
  'learnMyArticleCode/key_missing': 'idempotencyKey fehlt',
};

/// Faelle, die sich in Dart gar nicht bauen lassen: `changedSince` ist im Typ
/// eine Ganzzahl. Im npm-Paket weist der Client sie vor dem Senden ab.
const _nichtBaubar = {'getMyInboundDelivery/since_invalid': 'changedSince "gestern" ist keine Ganzzahl'};

({RegisterReceiptClient client, List<http.Request> anfragen}) _kasse(
  Future<http.Response> Function(http.Request r) antwort, {
  Duration? timeout,
}) {
  final anfragen = <http.Request>[];
  final transport = RegisterTransport(
    idToken: () async => 'id-token',
    sessionId: () async => 'sess-1',
    cashregisterId: 'KASSE1',
    httpClient: MockClient((r) {
      anfragen.add(r);
      return antwort(r);
    }),
    timeout: timeout,
  );
  return (client: RegisterReceiptClient(transport), anfragen: anfragen);
}

http.Response _antwort(Map<String, dynamic> fall) => http.Response.bytes(
  utf8.encode(jsonEncode(fall['response'])),
  fall['httpStatus'] as int,
  headers: {
    'content-type': 'application/json',
    for (final e in (fall['headers'] as Map).cast<String, String>().entries) e.key.toLowerCase(): e.value,
  },
);

String _s(Object? v) => v is String ? v : '';

Map<String, dynamic> _gesendet(http.Request r) => (jsonDecode(r.body) as Map)['params'] as Map<String, dynamic>;

List<InboundDeliveryCountInput> _zaehlungen(Object? w) => [
  for (final z in (w as List? ?? const []).cast<Map<String, dynamic>>())
    InboundDeliveryCountInput(
      idempotencyKey: _s(z['idempotencyKey']),
      positionId: z['positionId'] as String?,
      articleId: z['articleId'] as String?,
      code: z['code'] as String?,
      quantity: z['quantity'] as int,
      batch: z['batch'] as String?,
      expiresOn: z['expiresOn'] as String?,
    ),
];

Future<Object?> _rufe(RegisterReceiptClient c, String endpunkt, Map<String, dynamic> p) => switch (endpunkt) {
  'listMyInboundDeliveries' => c.listMyInboundDeliveries(
    locationId: p['locationId'] as String?,
    status: p['status'] as String?,
    cursor: p['cursor'] as String?,
  ),
  'getMyInboundDelivery' => c.getMyInboundDelivery(
    inboundDeliveryId: _s(p['inboundDeliveryId']),
    changedSince: p['changedSince'] as int?,
  ),
  'listMyInboundDeliveryCounts' => c.listMyInboundDeliveryCounts(
    inboundDeliveryId: _s(p['inboundDeliveryId']),
    positionId: p['positionId'] as String?,
    cursor: p['cursor'] as String?,
  ),
  'startMyInboundDelivery' => c.startMyInboundDelivery(
    idempotencyKey: _s(p['idempotencyKey']),
    locationId: p['locationId'] as String?,
    note: p['note'] as String?,
  ),
  'recordMyInboundDeliveryCounts' => c.recordMyInboundDeliveryCounts(
    inboundDeliveryId: _s(p['inboundDeliveryId']),
    counts: _zaehlungen(p['counts']),
    cashregisterId: p['cashregisterId'] as String?,
  ),
  'voidMyInboundDeliveryCount' => c.voidMyInboundDeliveryCount(
    idempotencyKey: _s(p['idempotencyKey']),
    inboundDeliveryId: _s(p['inboundDeliveryId']),
    countId: _s(p['countId']),
    reason: _s(p['reason']),
  ),
  'closeMyInboundDelivery' => c.closeMyInboundDelivery(
    idempotencyKey: _s(p['idempotencyKey']),
    inboundDeliveryId: _s(p['inboundDeliveryId']),
    type: _s(p['type']),
  ),
  'learnMyArticleCode' => c.learnMyArticleCode(
    idempotencyKey: _s(p['idempotencyKey']),
    code: _s(p['code']),
    articleId: _s(p['articleId']),
    factor: p['factor'] as int?,
    inboundDeliveryId: p['inboundDeliveryId'] as String?,
  ),
  _ => throw StateError(endpunkt),
};

/// Das Modell als Draht, in der Form von `data`.
Object? _alsDraht(String endpunkt, Object? ergebnis) => switch (ergebnis) {
  InboundDelivery l when endpunkt == 'startMyInboundDelivery' => {'inboundDelivery': l.toJson()},
  InboundDeliveryPage s => s.toJson(),
  InboundDeliveryDetail s => s.toJson(),
  InboundDeliveryCountPage s => s.toJson(),
  InboundDeliveryCountResult s => s.toJson(),
  InboundDeliveryVoidResult s => s.toJson(),
  InboundDeliveryCloseResult s => s.toJson(),
  ArticleCodeLearnResult s => s.toJson(),
  _ => throw StateError('$endpunkt: unbekanntes Ergebnis $ergebnis'),
};

/// Jedes Feld des Drahts steht im Modell, mit demselben Wert (rekursiv); das
/// Modell darf mehr tragen, nie weniger (wie `traegt` im npm-Paket).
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

final Matcher _anfragefehler = isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'request');

void main() {
  group('Vertrag kasse.json', () {
    test('der Vertrag fuehrt die acht Endpunkte, jeden mit Erfolg und Fehlern; die Kataloge sind die des Pakets', () {
      for (final e in _lieferung) {
        final status = _faelle(e).map((f) => (f['response'] as Map)['status']).toSet();
        expect(status, containsAll(['success', 'error']), reason: e);
      }
      expect(inboundDeliveryStatuses, ['open', 'partial', 'completed', 'cancelled']);
      expect(inboundDeliveryCloseTypes, ['partial', 'complete']);
      expect(inboundDeliveryCountsMax, 50);
    });

    test('jeder Erfolgsfall sendet die Parameter des Falls und liest jedes Feld des Drahts', () async {
      var gelesen = 0;
      for (final endpunkt in _lieferung) {
        for (final fall in _faelle(endpunkt).where((f) => (f['response'] as Map)['status'] == 'success')) {
          final (:client, :anfragen) = _kasse((_) async => _antwort(fall));
          final p = fall['params'] as Map<String, dynamic>;
          final ergebnis = await _rufe(client, endpunkt, p);
          final gesendet = _gesendet(anfragen.single);
          if (!p.containsKey('cashregisterId')) gesendet.remove('cashregisterId');
          expect(gesendet, p, reason: '$endpunkt/${fall['case']}');
          expect(anfragen.single.url.toString(), 'https://kasse.kasseneck.at/api/v3/$endpunkt');
          _traegt(_alsDraht(endpunkt, ergebnis), (fall['response'] as Map)['data'], '$endpunkt/${fall['case']}');
          gelesen++;
        }
      }
      expect(gelesen, greaterThanOrEqualTo(25));
    });

    test('jeder Fehlerfall kommt am Code an; vor dem Senden abgewiesen nur die benannten', () async {
      final abgewiesen = <String>{};
      for (final endpunkt in _lieferung) {
        for (final fall in _faelle(endpunkt).where((f) => (f['response'] as Map)['status'] == 'error')) {
          final name = '$endpunkt/${fall['case']}';
          final p = fall['params'] as Map<String, dynamic>;
          if (_nichtBaubar.containsKey(name)) {
            expect(p['changedSince'], isA<String>(), reason: name);
            continue;
          }
          final (:client, :anfragen) = _kasse((_) async => _antwort(fall));
          Object? fehler;
          try {
            await _rufe(client, endpunkt, p);
          } catch (e) {
            fehler = e;
          }
          if (anfragen.isEmpty) {
            expect(fehler, _anfragefehler, reason: name);
            abgewiesen.add(name);
            continue;
          }
          final gesendet = _gesendet(anfragen.single);
          if (!p.containsKey('cashregisterId')) gesendet.remove('cashregisterId');
          expect(gesendet, p, reason: name);
          final code = (fall['response'] as Map)['code'] as String;
          expect(isPosError(fehler, code), isTrue, reason: '$name: $code');
        }
      }
      expect(abgewiesen, _vorDemSenden.keys.toSet());
      for (final c in [
        'inbound_delivery_not_found', 'inbound_delivery_closed', 'inbound_delivery_closing', 'invoice_missing',
        'position_not_found', 'count_already_booked', 'invalid_code', 'code_taken', 'too_many_codes',
        'serial_articles_not_supported', 'too_many_counts',
      ]) {
        expect(posErrorCodes, contains(c));
      }
    });
  });

  group('Zaehlen', () {
    test('Fehler je Zaehlung stehen im Ergebnis und werfen nie', () async {
      Future<InboundDeliveryCountResult> zaehle(String fall) async {
        final f = _fall('recordMyInboundDeliveryCounts', fall);
        final (:client, anfragen: _) = _kasse((_) async => _antwort(f));
        return await _rufe(client, 'recordMyInboundDeliveryCounts', f['params'] as Map<String, dynamic>)
            as InboundDeliveryCountResult;
      }

      final teils = await zaehle('success_partial_errors');
      expect([for (final r in teils.results) r.error?.code ?? r.result],
          ['article_not_found', 'invalid_quantity', 'invalid_expiry', 'position_not_found', 'counted']);
      expect(teils.results.first.countId, isNull);
      expect(teils.results.first.error!.message, 'Artikel nicht gefunden.');
      final konflikt = await zaehle('key_conflict');
      expect(konflikt.results.single.result, 'error');
      expect(konflikt.results.single.error!.code, 'idempotency_conflict');
      final unbekannt = await zaehle('success_unknown_code');
      expect(unbekannt.results.single.result, 'unknown_code');
      expect(unbekannt.positions, isEmpty);
    });

    test('ohne Angabe gilt die Kasse der Anmeldung; eine fremde geht hinaus, der Server weist sie ab', () async {
      final fremd = _fall('recordMyInboundDeliveryCounts', 'foreign_cashregister');
      final (:client, :anfragen) = _kasse((_) async => _antwort(fremd));
      Object? fehler;
      try {
        await client.recordMyInboundDeliveryCounts(
          inboundDeliveryId: 'lf_rechnung',
          counts: _zaehlungen((fremd['params'] as Map)['counts']),
          cashregisterId: 'KASSE2',
        );
      } catch (e) {
        fehler = e;
      }
      expect(_gesendet(anfragen.single)['cashregisterId'], 'KASSE2');
      expect(isPosError(fehler, 'cashregister_not_assigned'), isTrue);
      await client
          .recordMyInboundDeliveryCounts(
            inboundDeliveryId: 'lf_rechnung',
            counts: const [InboundDeliveryCountInput(idempotencyKey: 'z-1', articleId: 'art_kuchen', quantity: 1000)],
          )
          .catchError((Object _) => const InboundDeliveryCountResult(results: [], positions: [], serverMs: 0));
      final ohne = _gesendet(anfragen.last);
      expect(ohne['cashregisterId'], 'KASSE1');
      expect(ohne.containsKey('idempotencyKey'), isFalse, reason: 'der Stapel traegt keinen Schluessel oben');
      expect(ohne['counts'], [
        {'idempotencyKey': 'z-1', 'articleId': 'art_kuchen', 'quantity': 1000},
      ]);
    });

    test('vor dem Senden: leerer Stapel, Zaehlung ohne Schluessel, zu langer Schluessel, leere Kasse', () async {
      final (:client, :anfragen) = _kasse((_) async => throw StateError('darf nicht senden'));
      const kuchen = InboundDeliveryCountInput(idempotencyKey: 'z-1', articleId: 'art_kuchen', quantity: 1000);
      for (final aufruf in <Future<Object?> Function()>[
        () => client.recordMyInboundDeliveryCounts(inboundDeliveryId: 'lf_rechnung', counts: const []),
        () => client.recordMyInboundDeliveryCounts(
            inboundDeliveryId: 'lf_rechnung',
            counts: const [kuchen, InboundDeliveryCountInput(idempotencyKey: ' ', articleId: 'art_kuchen', quantity: 1000)]),
        () => client.recordMyInboundDeliveryCounts(
            inboundDeliveryId: 'lf_rechnung',
            counts: [InboundDeliveryCountInput(idempotencyKey: 'x' * 121, articleId: 'art_kuchen', quantity: 1000)]),
        () => client.recordMyInboundDeliveryCounts(inboundDeliveryId: 'lf_rechnung', counts: const [kuchen], cashregisterId: ' '),
        () => client.recordMyInboundDeliveryCounts(inboundDeliveryId: ' ', counts: const [kuchen]),
        () => client.getMyInboundDelivery(inboundDeliveryId: 'lf_rechnung', changedSince: 9007199254740992),
        () => client.listMyInboundDeliveryCounts(inboundDeliveryId: ''),
        () => client.voidMyInboundDeliveryCount(
            idempotencyKey: 's-1', inboundDeliveryId: 'lf_rechnung', countId: 'lz_kellner', reason: '  '),
        () => client.learnMyArticleCode(
            idempotencyKey: 'l-1', code: 'GW-KARTON-12', articleId: 'art_kuchen', inboundDeliveryId: ''),
      ]) {
        await expectLater(aufruf(), throwsA(_anfragefehler));
      }
      expect(anfragen, isEmpty);
    });
  });

  group('Werte und Ausgang', () {
    test('Werte nur mit stockCosts; ohne fehlen sie ganz, mit Recht stehen sie da (auch null bzw. leer)', () async {
      Future<Object?> rufe(String endpunkt, String name) async {
        final f = _fall(endpunkt, name);
        final (:client, anfragen: _) = _kasse((_) async => _antwort(f));
        return _rufe(client, endpunkt, f['params'] as Map<String, dynamic>);
      }

      final kassier = await rufe('getMyInboundDelivery', 'success_cashier') as InboundDeliveryDetail;
      expect([kassier.inboundDelivery.goodsValueCents, kassier.inboundDelivery.landedCosts], [null, null]);
      final kopf = kassier.inboundDelivery.toJson();
      expect(kopf.containsKey('goodsValueCents') || kopf.containsKey('landedCosts'), isFalse);
      for (final p in kassier.positions) {
        expect(p.toJson().containsKey('lineValueCents') || p.toJson().containsKey('bookedValueCents'), isFalse);
      }
      // Die offenen Codes kommen mit, auch fuer den Kassier.
      final offen = kassier.unknownCodes.first;
      expect([offen.unknownCode, offen.articleId, offen.parts], [true, null, isEmpty]);

      // Rot-Probe: die Inhaberin sieht die Felder, auch als null bzw. leer.
      final chefin = await rufe('closeMyInboundDelivery', 'success_completed_owner') as InboundDeliveryCloseResult;
      expect(chefin.inboundDelivery.goodsValueCents, isNull);
      expect(chefin.inboundDelivery.landedCosts, isEmpty);
      expect(chefin.inboundDelivery.toJson()['landedCosts'], isEmpty);
      final abschluss = chefin.inboundDelivery.closings.single;
      expect([for (final v in abschluss.operations!) v.toJson()], [
        {'id': 'lieferung_lf_rechnung_1_1', 'valueCents': 600},
      ]);
      expect(abschluss.missing, hasLength(2));
      final teil = await rufe('closeMyInboundDelivery', 'success_partial') as InboundDeliveryCloseResult;
      expect([teil.inboundDelivery.closings.single.operations, teil.inboundDelivery.closings.single.missing], [null, null]);
    });

    test('nach einem Zeitlimit: Schreiben unklar, Lesen abgelehnt', () async {
      Future<Object?> fehler(Future<Object?> Function(RegisterReceiptClient c) aufruf) async {
        final (:client, anfragen: _) = _kasse(
          (_) => Completer<http.Response>().future,
          timeout: const Duration(milliseconds: 20),
        );
        try {
          await aufruf(client);
        } catch (e) {
          return e;
        }
        return null;
      }

      for (final schreiben in <Future<Object?> Function(RegisterReceiptClient)>[
        (c) => c.recordMyInboundDeliveryCounts(
          inboundDeliveryId: 'lf_rechnung',
          counts: const [InboundDeliveryCountInput(idempotencyKey: 'z-1', code: '4006381333931', quantity: 1000)],
        ),
        (c) => c.startMyInboundDelivery(idempotencyKey: 'st-1'),
        (c) => c.voidMyInboundDeliveryCount(
          idempotencyKey: 's-1',
          inboundDeliveryId: 'lf_rechnung',
          countId: 'lz_kellner',
          reason: 'Doppelt gescannt',
        ),
        (c) => c.closeMyInboundDelivery(idempotencyKey: 'a-1', inboundDeliveryId: 'lf_rechnung', type: 'partial'),
        (c) => c.learnMyArticleCode(idempotencyKey: 'l-1', code: 'GW-KARTON-12', articleId: 'art_kuchen', factor: 12000),
      ]) {
        expect(isOutcomeUnknown(await fehler(schreiben)), isTrue);
      }
      for (final lesen in <Future<Object?> Function(RegisterReceiptClient)>[
        (c) => c.listMyInboundDeliveries(),
        (c) => c.getMyInboundDelivery(inboundDeliveryId: 'lf_rechnung'),
        (c) => c.listMyInboundDeliveryCounts(inboundDeliveryId: 'lf_rechnung'),
      ]) {
        expect(await fehler(lesen), isA<KasseneckHttpError>().having((e) => e.outcome, 'outcome', ErrorOutcome.rejected));
      }
    });

    test('listMyInboundDeliveries: leerer Standort geht nicht hinaus, Status wie gegeben', () async {
      final (:client, :anfragen) = _kasse(
        (_) async => _antwort({
          'httpStatus': 200,
          'headers': {'Kasseneck-Api-Version': 'v3'},
          'response': {
            'status': 'success',
            'message': '',
            'data': {'inboundDeliveries': [], 'nextCursor': null},
          },
        }),
      );
      final leer = await client.listMyInboundDeliveries(locationId: '');
      expect([leer.inboundDeliveries, leer.nextCursor], [isEmpty, null]);
      await client.listMyInboundDeliveries(locationId: 'haupt', status: 'partial');
      expect([for (final a in anfragen) _gesendet(a)..remove('cashregisterId')], [
        <String, dynamic>{},
        {'locationId': 'haupt', 'status': 'partial'},
      ]);
    });
  });

  test('Saetze des Wareneingangs: Wortlaut exakt, Platzhalter, beide Seiten', () {
    const meldungen = {
      'delivery.none_open': 'Gerade ist keine Lieferung offen. Lieferungen aus Rechnungen legt der Inhaber im Panel an.',
      'delivery.scan_or_search': 'Ware scannen oder Artikel suchen.',
      'delivery.counted': '{name}: {quantity} erfasst.',
      'delivery.not_expected': '{name} steht nicht auf der Rechnung – erfasst und als Abweichung vermerkt.',
      'delivery.unknown_code':
          'Zu „{code}“ gibt es keinen Artikel – erfasst und vermerkt. Bitte den Code einem Artikel zuordnen.',
      'delivery.count_failed': '{name}: nicht erfasst. {reason}',
      'delivery.outcome_unknown':
          'Unklar, ob die Zählungen angekommen sind. „Erneut senden“ schickt dieselben Zählungen – sie zählen auch dann nur einmal.',
      'delivery.reason_missing': 'Bitte einen Grund eingeben, warum die Zählung storniert wird.',
      'delivery.without_invoice_hint':
          'Ohne Rechnung wird nichts gebucht: die Zählungen bleiben festgehalten, bis der Inhaber die Rechnung verknüpft.',
      'delivery.close_complete_confirm':
          'Lieferung als erledigt abschließen? Was fehlt, wird als fehlend vermerkt; danach lässt sich nichts mehr zählen.',
      'delivery.closed_partial': 'Teil gebucht. Die Lieferung bleibt offen, weiterzählen geht.',
      'delivery.closed_complete': 'Lieferung erledigt und gebucht.',
      'delivery.booking_failed': 'Ein Teil wurde nicht gebucht und bleibt offen. Den Grund sieht der Inhaber im Panel.',
      'delivery.code_learned': '„{code}“ gehört jetzt zu {name}.',
    };
    const beschriftungen = {
      'delivery.title': 'Wareneingang',
      'delivery.list_title': 'Lieferungen',
      'delivery.start_without_invoice': 'Ohne Rechnung starten',
      'delivery.expected': 'Soll',
      'delivery.counted': 'Gezählt',
      'delivery.open': 'Offen',
      'delivery.not_expected': 'Nicht erwartet',
      'delivery.unknown_codes': 'Unbekannte Codes',
      'delivery.batch': 'Charge',
      'delivery.expires_on': 'Ablaufdatum',
      'delivery.close_partial': 'Teil abschließen',
      'delivery.close_complete': 'Erledigt abschließen',
      'delivery.assign_code': 'Code zuordnen',
      'delivery.void': 'Stornieren',
      'delivery.resend': 'Erneut senden',
      'delivery.last_scans': 'Letzte Scans',
      'delivery.unconfirmed': 'unbestätigt',
      'delivery.status_open': 'offen',
      'delivery.status_partial': 'teilweise geliefert',
      'delivery.status_completed': 'erledigt',
      'delivery.status_cancelled': 'storniert',
    };
    expect(posMessages.keys.where((k) => k.startsWith('delivery.')).toSet(), meldungen.keys.toSet());
    expect(posLabels.keys.where((k) => k.startsWith('delivery.')).toSet(), beschriftungen.keys.toSet());
    for (final e in meldungen.entries) {
      expect(posMessages[e.key]!.text, e.value, reason: e.key);
      expect(posMessages[e.key]!.only, isNull, reason: '${e.key}: gilt auf beiden Seiten');
    }
    for (final e in beschriftungen.entries) {
      expect(labelText(e.key), e.value, reason: e.key);
    }
    expect(messageText('delivery.counted', {'name': 'Kaffee', 'quantity': '12 Stk'}), 'Kaffee: 12 Stk erfasst.');
    expect(
      messageText('delivery.count_failed', {'name': 'Kuchen', 'reason': 'Das Ablaufdatum ist kein gültiger Tag (YYYY-MM-DD).'}),
      'Kuchen: nicht erfasst. Das Ablaufdatum ist kein gültiger Tag (YYYY-MM-DD).',
    );
    expect(messageText('delivery.code_learned', {'code': 'GW-KARTON-12', 'name': 'Kuchen'}), '„GW-KARTON-12“ gehört jetzt zu Kuchen.');
    expect(
      messageText('delivery.not_expected', {'name': 'Kuchen'}),
      'Kuchen steht nicht auf der Rechnung – erfasst und als Abweichung vermerkt.',
    );
    expect(messageText('delivery.unknown_code', {'code': 'GW-NEU-77'}), startsWith('Zu „GW-NEU-77“ gibt es keinen Artikel'));
    // Je Status der Lieferung eine Beschriftung.
    for (final s in inboundDeliveryStatuses) {
      expect(labelText('delivery.status_$s'), isNotEmpty, reason: s);
    }
  });
}
