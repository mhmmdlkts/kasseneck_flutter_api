import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/pos.dart';
import 'package:kasseneck_api/register.dart';
import 'package:kasseneck_api/src/v3.dart' show isUnknownOutcomeCall;

/// Warenkorb parken (Backend-Spec 2026-12-24-warenkorb-parken), Zwilling von
/// npm 1.60.0 (`test/pos-parken.test.ts`): die fuenf Aufrufe gegen den
/// Vertrags-Export, Summe und Stueckzahl gegen die Prueffaelle des Servers.

typedef Json = Map<String, dynamic>;

Json _json(String datei) => jsonDecode(File('test/fixtures/vertrag/$datei').readAsStringSync()) as Json;

final _kasse = _json('v3/antworten/kasse.json')['endpoints'] as Json;
final _korbFaelle = (_json('parked-cart-cases.json')['valid'] as List).cast<Json>();

const _endpunkte = ['listParkedCarts', 'parkCart', 'fetchParkedCart', 'completeParkedCart', 'discardParkedCart'];
const _schluessel = 'geraet-hauptkasse-01';
const _korb = ParkedCartContent(items: [ParkedCartItem(name: 'Rosen', quantity: 1, unitPriceCents: 1200, vatRate: 13)]);
const _parken = ParkCartInput(cart: _korb, idempotencyKey: 'v1');

List<Json> _faelle(String endpunkt, String status) => ((_kasse[endpunkt] as Json)['cases'] as List)
    .cast<Json>()
    .where((f) => (f['response'] as Json)['status'] == status && !(f['params'] as Map).containsKey(r'$body'))
    .toList();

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

/// Der Korb eines Falls als Modell: ueber das Lesen einer Antwort, damit auch das geprueft ist.
Future<ParkedCartContent> _alsKorb(Object? cart) async =>
    (await _client((_) async => _antwort(_erfolg({'version': 1, 'id': 'i1', 'cart': cart, 'customer': null, 'parked': null})))
            .fetchParkedCart(holdKey: _schluessel, cartId: 'i1'))
        .cart;

Future<ParkCartInput> _alsEingabe(Json p) async => ParkCartInput(
      cart: await _alsKorb(p['cart']),
      idempotencyKey: p['idempotencyKey'] as String,
      source: p['source'] as String?,
      cartId: p['cartId'] as String?,
    );

Future<Object?> _rufe(RegisterReceiptClient c, String endpunkt, Json p) async {
  final h = p['holdKey'] as String;
  switch (endpunkt) {
    case 'listParkedCarts':
      return (await c.listParkedCarts(holdKey: h, since: p['since'] as int?)).toJson();
    case 'parkCart':
      return (await c.parkCart(holdKey: h, park: await _alsEingabe(p))).toJson();
    case 'fetchParkedCart':
      return (await c.fetchParkedCart(
        holdKey: h,
        cartId: p['cartId'] as String,
        park: p['park'] == null ? null : await _alsEingabe(p['park'] as Json),
        takeOver: p['takeOver'] as bool?,
      ))
          .toJson();
    case 'completeParkedCart':
      return {'version': await c.completeParkedCart(holdKey: h, cartId: p['cartId'] as String)};
    default:
      return {'version': await c.discardParkedCart(holdKey: h, cartId: p['cartId'] as String)};
  }
}

Matcher _pruefFehler(String art) =>
    throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', art));

void main() {
  test('jeder Erfolgsfall des Vertrags sendet die Parameter des Falls und liest die Antwort', () async {
    var n = 0;
    for (final endpunkt in _endpunkte) {
      for (final f in _faelle(endpunkt, 'success')) {
        final wo = '$endpunkt/${f['case']}';
        final gesendet = <Json>[];
        final c = _client((r) async {
          expect(r.url.path, endsWith('/api/v3/$endpunkt'), reason: wo);
          final p = (jsonDecode(r.body) as Json)['params'] as Json;
          if (!(f['params'] as Json).containsKey('cashregisterId')) p.remove('cashregisterId');
          gesendet.add(p);
          return _antwort(f);
        });
        expect(await _rufe(c, endpunkt, f['params'] as Json), (f['response'] as Json)['data'], reason: wo);
        expect(gesendet, [f['params']], reason: wo);
        n++;
      }
    }
    expect(n, greaterThanOrEqualTo(11));
    expect(parkedCartSources, ['register', 'phone']);
    expect(parkedCartStatuses, ['waiting', 'in_progress']);
  });

  test('jeder Fachfehler wird am Code erkannt; wer den Korb hat, steht am Fehler', () async {
    var mitHalter = 0;
    for (final endpunkt in _endpunkte) {
      for (final f in _faelle(endpunkt, 'error')) {
        final code = (f['response'] as Json)['code'] as String;
        final c = _client((_) async => _antwort(f));
        Object? fehler;
        try {
          // Ein gueltiger Aufruf: hier zaehlt die Antwort, nicht die Eingabe des Falls.
          await switch (endpunkt) {
            'listParkedCarts' => c.listParkedCarts(holdKey: _schluessel),
            'parkCart' => c.parkCart(holdKey: _schluessel, park: _parken),
            'fetchParkedCart' => c.fetchParkedCart(holdKey: _schluessel, cartId: 'i1'),
            'completeParkedCart' => c.completeParkedCart(holdKey: _schluessel, cartId: 'i1'),
            _ => c.discardParkedCart(holdKey: _schluessel, cartId: 'i1'),
          };
        } catch (e) {
          fehler = e;
        }
        final wo = '$endpunkt/${f['case']}: $fehler';
        expect(isPosError(fehler, code), isTrue, reason: wo);
        if (code == 'parked_cart_in_use') {
          expect(parkedCartHolder(fehler)!.toJson(), ((f['response'] as Json)['data'] as Json)['heldBy'], reason: wo);
          mitHalter++;
        } else {
          expect(parkedCartHolder(fehler), isNull, reason: wo);
        }
      }
    }
    expect(mitHalter, greaterThanOrEqualTo(2));
    expect(parkedCartHolder(Exception('x')), isNull);
    expect(posErrorCodes, containsAll(
        ['parked_carts_disabled', 'parked_cart_not_found', 'parked_cart_in_use', 'parked_cart_done', 'parked_carts_limit']));
  });

  test('was ohne Netz sicher falsch ist, geht nicht hinaus', () async {
    var gesendet = 0;
    final c = _client((_) async {
      gesendet++;
      return _antwort(_erfolg({'version': 1}));
    });
    const leer = ParkCartInput(cart: ParkedCartContent(items: []), idempotencyKey: 'v1');
    final falsch = <String, Future<Object?> Function()>{
      'Schluessel zu kurz': () => c.listParkedCarts(holdKey: 'kurz'),
      'Schluessel mit Zeilenende': () => c.listParkedCarts(holdKey: '$_schluessel\n'),
      'ohne Vorgang': () => c.parkCart(holdKey: _schluessel, park: const ParkCartInput(cart: _korb, idempotencyKey: '')),
      'Vorgang zu lang': () => c.parkCart(holdKey: _schluessel, park: ParkCartInput(cart: _korb, idempotencyKey: 'x' * 121)),
      'leerer Korb': () => c.parkCart(holdKey: _schluessel, park: leer),
      'Holen ohne Korb': () => c.fetchParkedCart(holdKey: _schluessel, cartId: ''),
      'Tausch mit leerem Korb': () => c.fetchParkedCart(holdKey: _schluessel, cartId: 'i1', park: leer),
      'Erledigen ohne Korb': () => c.completeParkedCart(holdKey: _schluessel, cartId: ''),
      'Verwerfen ohne Korb': () => c.discardParkedCart(holdKey: _schluessel, cartId: ''),
    };
    for (final e in falsch.entries) {
      await expectLater(e.value(), _pruefFehler('request'), reason: e.key);
    }
    expect(gesendet, 0);
  });

  test('eine unbrauchbare Antwort wirft, nie fehlt still eine Position; ein neuer Stand nicht', () async {
    final position = _korb.items.single.toJson();
    final gut = <String, dynamic>{'version': 3, 'id': 'i1', 'cart': _korb.toJson(), 'customer': null, 'parked': null};
    Future<FetchParkedCartResult> holen(Json daten) =>
        _client((_) async => _antwort(_erfolg(daten))).fetchParkedCart(holdKey: _schluessel, cartId: 'i1');
    expect((await holen(gut)).toJson(), gut);
    for (final daten in <Json>[
      {...gut, 'id': null},
      {...gut, 'cart': null},
      {...gut, 'cart': {'items': <Object>[]}},
      {...gut, 'cart': {'items': [position, null]}},
      {...gut, 'cart': {'items': [{...position, 'unitPriceCents': 12.5}]}},
      {...gut, 'version': null},
    ]) {
      await expectLater(holen(daten), _pruefFehler('response'), reason: '$daten');
    }
    Future<ParkedCartList> liste(Json korb) =>
        _client((_) async => _antwort(_erfolg({'version': 1, 'unchanged': false, 'carts': [korb]}))).listParkedCarts(holdKey: _schluessel);
    const korb = {'id': 'i1', 'status': 'neu', 'positionCount': 1, 'itemCount': 1};
    await expectLater(liste(korb), _pruefFehler('response'), reason: 'ohne Summe');
    expect((await liste({...korb, 'totalCents': 5, 'spaeter': 1})).carts.single.status, 'neu');
  });

  test('nach einem Abbruch oder server_error ist der Ausgang unklar, bei der Liste und einem Fachfehler nicht', () async {
    final weg = _client((_) async => throw http.ClientException('weg'));
    await expectLater(weg.parkCart(holdKey: _schluessel, park: _parken), throwsA(predicate(isOutcomeUnknown)));
    await expectLater(weg.listParkedCarts(holdKey: _schluessel), throwsA(predicate((e) => !isOutcomeUnknown(e))));
    for (final (code, unklar) in [('server_error', true), ('parked_carts_limit', false)]) {
      final c = _client((_) async => _antwort(_fehler(code)));
      final passt = throwsA(predicate((e) => isOutcomeUnknown(e) == unklar));
      await expectLater(c.parkCart(holdKey: _schluessel, park: _parken), passt, reason: code);
      await expectLater(c.fetchParkedCart(holdKey: _schluessel, cartId: 'i1'), passt, reason: code);
      await expectLater(c.completeParkedCart(holdKey: _schluessel, cartId: 'i1'), passt, reason: code);
      await expectLater(c.discardParkedCart(holdKey: _schluessel, cartId: 'i1'), passt, reason: code);
    }
    expect([for (final e in _endpunkte) isUnknownOutcomeCall(e)], [false, true, true, true, true]);
  });

  test('Summe und Stueckzahl wie am Server; der Korb geht unveraendert wieder hinaus', () async {
    expect(_korbFaelle.length, greaterThanOrEqualTo(5));
    for (final f in _korbFaelle) {
      final korb = await _alsKorb(f['cart']);
      expect(parkedCartTotalCents(korb), f['totalCents'], reason: '${f['name']}');
      expect(parkedCartItemCount(korb), f['itemCount'], reason: '${f['name']}');
      expect(korb.toJson(), f['cart'], reason: '${f['name']}');
      expect(ParkedCartContent.fromStored(jsonDecode(jsonEncode(korb.toJson())))!.toJson(), f['cart'], reason: '${f['name']}');
    }
    for (final kaputt in <Object?>[null, 'x', <String, dynamic>{}, {'items': <Object>[]}, {'items': [{'name': 'Rose'}]}]) {
      expect(ParkedCartContent.fromStored(kaputt), isNull, reason: '$kaputt');
    }
  });

  test('Schalter „Warenkorb parken“: optional, fehlt er, gilt aus', () {
    expect(posBusinessOptionalFields, contains('parkCarts'));
    expect(const PosBusinessSettings().toJson().containsKey('parkCarts'), isFalse);
    expect(posParkCartsEnabled(null), isFalse);
    for (final (w, an) in [(null, false), (false, false), ('ja', false), (true, true)]) {
      expect(posParkCartsEnabled(PosBusinessSettings.fromJson({'parkCarts': w})), an, reason: '$w');
    }
    expect(posParkCartsEnabled(const PosBusinessSettings().merge(const {'parkCarts': true})), isTrue);
    expect(() => const PosBusinessSettings().merge(const {'parkCarts': 'ja'}), throwsArgumentError);
  });
}
