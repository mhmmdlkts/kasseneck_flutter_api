import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/pos.dart';
import 'package:kasseneck_api/register.dart';
import 'package:kasseneck_api/src/kasse/bestellungen.dart' show bestellungLesen;
import 'package:kasseneck_api/src/v3.dart' show isUnknownOutcomeCall;

/// Bestellungen der Lieferplattformen (Backend-Spec 2026-12-15), Zwilling von
/// npm 1.61.0 (`test/pos-bestellungen.test.ts`): die Aufrufe gegen den
/// Vertrags-Export, die Rechnung fuers Kaestchen gegen die Prueffaelle, die
/// Server, npm- und Dart-Paket teilen.

typedef Json = Map<String, dynamic>;

Json _json(String datei) => jsonDecode(File('test/fixtures/vertrag/$datei').readAsStringSync()) as Json;

final _kasse = _json('v3/antworten/kasse.json')['endpoints'] as Json;
final _faelleDatei = _json('platform-order-cases.json');

const _endpunkte = ['listPlatformOrders', 'getPlatformOrder', 'decidePlatformOrder', 'advancePlatformOrder', 'claimPlatformOrderSlip'];
const _geraet = {'ownerUid': 'kornblum', 'deviceId': 'dev_1', 'deviceSecret': 'ganz-geheim'};

List<Json> _faelle(String endpunkt, String status) => ((_kasse[endpunkt] as Json)['cases'] as List)
    .cast<Json>()
    .where((f) => (f['response'] as Json)['status'] == status)
    .toList();

Json _fall(String endpunkt, String name) =>
    ((_kasse[endpunkt] as Json)['cases'] as List).cast<Json>().singleWhere((f) => f['case'] == name);

http.Response _antwort(Json f) => http.Response.bytes(utf8.encode(jsonEncode(f['response'])), f['httpStatus'] as int, headers: {
      'content-type': 'application/json',
      for (final e in (f['headers'] as Map).cast<String, String>().entries) e.key.toLowerCase(): e.value,
    });

Json _huelle(Json response) => {'httpStatus': 200, 'headers': {'Kasseneck-Api-Version': 'v3'}, 'response': response};
Json _erfolg(Json daten) => _huelle({'status': 'success', 'message': '', 'data': daten});
Json _fehler(String code) => _huelle({'status': 'error', 'message': 'x', 'code': code, 'data': {'code': code}});

RegisterReceiptClient _client(Future<http.Response> Function(http.Request) antworten) => RegisterReceiptClient(RegisterTransport(
      idToken: () async => 'eyJ-ID',
      sessionId: () async => 'sess-1',
      cashregisterId: 'KASSE1',
      httpClient: MockClient(antworten),
    ));

Future<Object?> _rufe(RegisterReceiptClient c, String endpunkt, Json p) {
  final id = p['id'] as String? ?? 'po_1';
  final vorgang = p['idempotencyKey'] as String? ?? 'v1';
  return switch (endpunkt) {
    'listPlatformOrders' => c.listPlatformOrders(since: p['since'] as int?, locationId: p['locationId'] as String?),
    'getPlatformOrder' => c.getPlatformOrder(id: id),
    'decidePlatformOrder' => c.decidePlatformOrder(id: id, accept: p['decision'] != 'reject', idempotencyKey: vorgang),
    'advancePlatformOrder' => c.advancePlatformOrder(id: id, step: 'ready', idempotencyKey: vorgang),
    _ => c.claimPlatformOrderSlip(id: id, idempotencyKey: vorgang, reprint: p['reprint'] as bool?),
  };
}

Matcher _pruefFehler(String art) => throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', art));

/// Nur die Felder, die das Modell kennt: der Server darf mehr senden.
Object? _wieModell(Object? roh, Object? modell) => switch ((roh, modell)) {
      (final Map r, final Map m) => {for (final k in m.keys) k: _wieModell(r[k], m[k])},
      (final List r, final List m) => [for (final (i, e) in r.indexed) _wieModell(e, i < m.length ? m[i] : null)],
      _ => roh,
    };

void main() {
  test('jeder Erfolgsfall sendet die Parameter des Falls und liest die Antwort', () async {
    var n = 0;
    for (final endpunkt in _endpunkte) {
      for (final f in _faelle(endpunkt, 'success')) {
        final wo = '$endpunkt/${f['case']}';
        final params = f['params'] as Json;
        Json? gesendet;
        final c = _client((r) async {
          expect(r.url.path, endsWith('/api/v3/$endpunkt'), reason: wo);
          gesendet = (jsonDecode(r.body) as Json)['params'] as Json;
          return _antwort(f);
        });
        final ergebnis = await _rufe(c, endpunkt, params);
        expect(gesendet, {'cashregisterId': 'KASSE1', ...params}, reason: wo);
        final daten = (f['response'] as Json)['data'] as Json;
        switch (ergebnis) {
          case PlatformOrder o:
            expect(o.toJson(), _wieModell(daten['order'], o.toJson()), reason: wo);
          case PlatformOrderList l:
            expect(l.connected, daten['connected'], reason: wo);
            expect([for (final o in l.orders) o.id], [for (final o in daten['orders'] as List) (o as Map)['id']], reason: wo);
            expect([for (final x in l.locations) x.toJson()], daten['locations'], reason: wo);
          case KitchenSlip b:
            expect(b.toJson(), daten['slip'], reason: wo);
          case null:
            expect(daten['granted'], isFalse, reason: wo);
          default:
            fail('$wo: $ergebnis');
        }
        n++;
      }
    }
    expect(n, greaterThanOrEqualTo(13));
  });

  test('jeder Fehlerfall kommt am Code an', () async {
    for (final endpunkt in _endpunkte) {
      final faelle = _faelle(endpunkt, 'error');
      expect(faelle.length, greaterThan(3));
      for (final f in faelle) {
        Object? fehler;
        try {
          await _rufe(_client((_) async => _antwort(f)), endpunkt, const {});
        } catch (e) {
          fehler = e;
        }
        expect(isPosError(fehler, (f['response'] as Json)['code'] as String), isTrue, reason: '$endpunkt/${f['case']}: $fehler');
      }
    }
  });

  test('„unveraendert“ nur, wenn die Fassung gleich blieb und das Lokal verbunden ist', () async {
    Future<PlatformOrderList> liste(Json daten, {int? since}) =>
        _client((_) async => _antwort(_erfolg(daten))).listPlatformOrders(since: since);
    final leer = {'connected': true, 'version': 7, 'locations': <Object>[], 'orders': <Object>[]};
    expect((await liste(leer, since: 7)).unchanged, isTrue);
    expect((await liste({...leer, 'version': 8}, since: 7)).unchanged, isFalse);
    expect((await liste(leer)).unchanged, isFalse);
    expect((await liste({...leer, 'connected': false}, since: 7)).unchanged, isFalse);
  });

  test('unbekannter Betrag bleibt null, nie 0; ein unbekannter Stand bleibt lesbar', () {
    final o = bestellungLesen('getPlatformOrder', {
      'id': 'po_1', 'status': 'etwas_neues', 'toCollectCents': null,
      'items': [{'id': 'a', 'name': 'Suppe', 'quantity': 2.0, 'unitPriceCents': null, 'extras': <Object>[]}],
    });
    expect([o.toCollectCents, o.totalCents, o.items.single.unitPriceCents], [null, null, null]);
    expect([o.status, o.fulfillment, o.platform, '${o.items.single.quantity}'], ['etwas_neues', 'unknown', 'other', '2']);
  });

  test('eine kaputte Antwort ist ein Antwortfehler, keine leere Liste', () async {
    for (final (endpunkt, daten) in <(String, Json)>[
      ('listPlatformOrders', {'version': 1, 'orders': <Object>[]}),
      ('listPlatformOrders', {'connected': true, 'orders': <Object>[]}),
      ('listPlatformOrders', {'connected': true, 'version': 1, 'orders': [{'id': 'po_1'}]}),
      ('getPlatformOrder', {}),
      ('getPlatformOrder', {'order': {'id': 'po_1', 'status': 'pending', 'items': [{'name': 'Suppe'}]}}),
      ('claimPlatformOrderSlip', {}),
      ('claimPlatformOrderSlip', {'granted': true}),
    ]) {
      await expectLater(_rufe(_client((_) async => _antwort(_erfolg(daten))), endpunkt, const {}), _pruefFehler('response'),
          reason: '$endpunkt $daten');
    }
  });

  test('ohne Kennung oder Vorgangsschluessel geht nichts hinaus', () async {
    var gesendet = 0;
    final c = _client((_) async {
      gesendet++;
      return _antwort(_erfolg({}));
    });
    for (final f in <Future<Object?> Function()>[
      () => c.getPlatformOrder(id: ''),
      () => c.decidePlatformOrder(id: 'po_1', accept: true, idempotencyKey: ''),
      () => c.decidePlatformOrder(id: 'po_1', accept: true, idempotencyKey: 'x' * 101),
      () => c.advancePlatformOrder(id: 'po_1', step: 'ready', idempotencyKey: ' '),
      () => c.claimPlatformOrderSlip(id: '', idempotencyKey: 'v1'),
    ]) {
      await expectLater(f(), _pruefFehler('request'));
    }
    expect(gesendet, 0);
  });

  test('Ablehnen mit Grund und Annehmen mit Zeit gehen so hinaus', () async {
    final gesendet = <Json>[];
    final c = _client((r) async {
      gesendet.add((jsonDecode(r.body) as Json)['params'] as Json);
      return _antwort(_erfolg({'order': {'id': 'po_1', 'status': 'pending'}}));
    });
    await c.decidePlatformOrder(id: 'po_1', accept: false, idempotencyKey: 'v1', reason: 'Ofen kaputt');
    await c.decidePlatformOrder(
        id: 'po_1', accept: true, idempotencyKey: 'v2', times: const PlatformOrderTimes(readyAt: '2026-12-24T17:20:00.000Z'));
    expect(gesendet, [
      {'cashregisterId': 'KASSE1', 'id': 'po_1', 'decision': 'reject', 'idempotencyKey': 'v1', 'reason': 'Ofen kaputt'},
      {'cashregisterId': 'KASSE1', 'id': 'po_1', 'decision': 'accept', 'idempotencyKey': 'v2', 'readyAt': '2026-12-24T17:20:00.000Z'},
    ]);
  });

  test('server_error beim Entscheiden, Weitermelden und Bon ist unklar, beim Lesen nicht', () async {
    Future<bool> unklar(String endpunkt, String code) async {
      try {
        await _rufe(_client((_) async => _antwort(_fehler(code))), endpunkt, const {});
      } catch (e) {
        return isOutcomeUnknown(e);
      }
      fail('kein Fehler');
    }

    for (final e in _endpunkte.skip(2)) {
      expect(await unklar(e, 'server_error'), isTrue, reason: e);
    }
    expect(await unklar('listPlatformOrders', 'server_error'), isFalse);
    expect(await unklar('decidePlatformOrder', 'platform_order_expired'), isFalse);
    expect([for (final e in _endpunkte) isUnknownOutcomeCall(e)], [false, false, true, true, true]);
  });

  test('nach der Loeschfrist sind die Notizen null, nicht leer', () async {
    final slip = await _client((_) async => _antwort(_erfolg({
          'granted': true,
          'slip': {'platform': 'wolt', 'items': [{'name': 'Suppe', 'quantity': 1, 'notes': null, 'extras': <Object>[]}], 'otherNotes': null, 'reprint': true},
        }))).claimPlatformOrderSlip(id: 'po_1', idempotencyKey: 'v1');
    expect([slip!.items.single.notes, slip.otherNotes, slip.reprint], [null, null, true]);
  });

  test('Zahl fuer die abgemeldete Kasse: Vertrag, Fehler, kein Geheimnis im Fehler', () async {
    Future<PlatformOrderCount> zahl(Json f) => RegisterClient(httpClient: MockClient((r) async {
          expect(r.url.path, endsWith('/api/v3/countPlatformOrdersForDevice'));
          expect((jsonDecode(r.body) as Json)['params'], _geraet);
          return _antwort(f);
        })).countPlatformOrdersForDevice(
            ownerUid: _geraet['ownerUid']!, deviceId: _geraet['deviceId']!, deviceSecret: _geraet['deviceSecret']!);

    final gut = _faelle('countPlatformOrdersForDevice', 'success');
    expect(gut.length, 2);
    for (final f in gut) {
      expect((await zahl(f)).toJson(), (f['response'] as Json)['data'], reason: '${f['case']}');
    }
    for (final f in _faelle('countPlatformOrdersForDevice', 'error')) {
      final code = (f['response'] as Json)['code'] as String;
      await expectLater(zahl(f), throwsA(predicate((e) => isRegisterError(e, code) && !'$e'.contains('ganz-geheim'))), reason: '${f['case']}');
    }
    for (final kaputt in <Json>[{}, {'connected': true, 'pending': -1}, {'connected': true, 'pending': '1'}]) {
      await expectLater(zahl(_erfolg(kaputt)), _pruefFehler('response'), reason: '$kaputt');
    }
  });

  group('Rechnung fuers Kaestchen', () {
    final jetzt = DateTime.parse(_faelleDatei['now'] as String);
    final basis = _faelleDatei['base'] as Json;
    // `items` der Faelle nennen nur die Menge.
    PlatformOrder bestellung(Object? mehr) => bestellungLesen('Fall', {...basis, ...(mehr as Map).cast<String, dynamic>()});
    final lokale = [
      for (final l in (_faelleDatei['locations'] as List).cast<Json>())
        PlatformOrderLocation(
            locationId: l['locationId'] as String?,
            kitchenMinutes: l['kitchenMinutes'] as int?,
            deliveryMinutes: l['deliveryMinutes'] as int?),
    ];
    List<Json> faelle(String art) => (_faelleDatei[art] as List).cast<Json>();

    for (final f in faelle('clock')) {
      test('Uhr: ${f['name']}', () => expect(platformOrderClock(bestellung(f['order']), jetzt).toJson(), f['expected']));
    }
    for (final f in faelle('timeProposal')) {
      test('Vorschlag: ${f['name']}', () {
        final v = platformOrderTimeProposal(bestellung(f['order']), lokale.first);
        expect({'fixed': v.fixed, 'kitchenMinutes': v.kitchenMinutes, 'deliveryMinutes': v.deliveryMinutes}, f['expected']);
        expect(v.choices, v.fixed ? isEmpty : platformOrderKitchenChoices);
      });
    }
    for (final f in faelle('times')) {
      test('Zeit: ${f['name']}', () {
        final wahl = f['choice'] as Json;
        expect(
            platformOrderTimes(bestellung(f['order']),
                    kitchenMinutes: wahl['kitchenMinutes'] as int?, deliveryMinutes: wahl['deliveryMinutes'] as int?, now: jetzt)
                .toJson(),
            f['expected']);
      });
    }
    for (final f in faelle('groups')) {
      test('Gruppen: ${f['name']}', () {
        final g = platformOrderGroups((f['orders'] as List).map(bestellung), lokale, DateTime.parse(f['now'] as String),
            keepCancelled: (f['keepCancelled'] as List).cast<String>().toSet());
        List<String> ids(List<PlatformOrder> l) => [for (final o in l) o.id];
        expect({
          'fresh': ids(g.fresh), 'inProgress': ids(g.inProgress), 'later': ids(g.later), 'waiting': ids(g.waiting),
          'inDelivery': ids(g.inDelivery), 'done': ids(g.done),
        }, f['expected']);
      });
    }

    for (final f in faelle('nextSteps')) {
      test('Knopf: ${f['name']}', () => expect([for (final s in platformOrderNextSteps(bestellung(f['order']))) s.step], f['expected']));
    }

    test('gleich gereihte Bestellungen behalten ihre Reihenfolge', () {
      final viele = [for (var i = 0; i < 60; i++) bestellung({'id': 'o$i', 'status': 'accepted'})];
      expect([for (final o in platformOrderGroups(viele, lokale, jetzt).inProgress) o.id], [for (final o in viele) o.id]);
    });

    test('neu ist nur, was noch niemand entschieden hat', () {
      expect([
        platformOrderIsNew(bestellung(const <String, dynamic>{})),
        platformOrderIsNew(bestellung({'report': 'pending'})),
        platformOrderIsNew(bestellung({'status': 'accepted'})),
      ], [true, false, false]);
    });

    test('withGuest aendert nur den Gast', () {
      final o = bestellung(_fall('getPlatformOrder', 'success_owner')['response']['data']['order']);
      expect(o.guest, isNotNull);
      expect(o.withGuest(null).toJson(), {...o.toJson(), 'guest': null});
    });
  });

  test('Kataloge wie im Vertrag', () {
    final pos = _json('surface.json')['pos'] as Json;
    expect(platformOrderStatuses, pos['platformOrderStatuses']);
    expect(platformOrderSteps, pos['platformOrderSteps']);
    expect(platformOrderKitchenChoices, pos['platformOrderKitchenChoices']);
  });
}
