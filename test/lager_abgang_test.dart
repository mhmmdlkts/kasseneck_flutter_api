import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/inventory.dart';

import 'helpers/lager_anfragen.dart';

/// Ware ausbuchen (seit 11.43, Zwilling von `test/inventory-abgang.test.ts` im
/// npm-Paket 1.52.0) gegen den Vertrags-Export `v3/antworten/lager.json`:
/// Abgang mit Empfaenger, gebucht von, Buchen ins Minus und Betriebsverbrauch;
/// die Vorschau (`dryRun: true`); die Liste der Abgaenge mit Steuerfeldern; der
/// Monatsbericht als Daten oder als Datei (PDF, CSV); die neuen Felder der
/// Bewegungen und die Mengen an `exceeds_stock`. Alle Daten erfunden
/// (Baeckerei Kornblum, Livia Lindmayr, Mirela Weinzierl).
///
/// Was in Dart schon der Typ ausschliesst, fehlt hier gegenueber npm: ein
/// Empfaenger, der kein Objekt ist, `allowNegativeStock` als Text, `dryRun` an
/// der Buchung (die Anfrage hat das Feld nicht), eine Menge als Bruch, ein
/// Monat als Zahl.

const _apiKey = 'kr_test_Beispielschluessel0123456789';

Map<String, dynamic> _json(String pfad) => jsonDecode(File(pfad).readAsStringSync()) as Map<String, dynamic>;

final _vokabular = _json('test/fixtures/vertrag/v3/v3-vokabular.json');
final _lager = _json('test/fixtures/vertrag/v3/antworten/lager.json');
final _faelle = (_lager['cases'] as List).cast<Map<String, dynamic>>();

Map<String, dynamic> _fall(String name) => _faelle.firstWhere((c) => c['name'] == name);
Map<String, dynamic> _params(String name) => _kopie(_fall(name)['params'] as Map<String, dynamic>);
Map<String, dynamic> _daten(String name) => _kopie((_fall(name)['response'] as Map)['data'] as Map<String, dynamic>);

/// Tiefe Kopie, damit ein Test die Vertragsdaten nie veraendert.
T _kopie<T>(T wert) => jsonDecode(jsonEncode(wert)) as T;

/// Ohne die genannten Schluessel (npm: `undefined`).
Map<String, dynamic> _ohne(Map<String, dynamic> m, List<String> weg) => {..._kopie(m)}..removeWhere((k, _) => weg.contains(k));

http.Response _antwort(Object? rumpf) => http.Response.bytes(utf8.encode(jsonEncode(rumpf)), 200,
    headers: {'content-type': 'application/json', 'kasseneck-api-version': 'v3'});
http.Response _vertrag(String name) => _antwort(_fall(name)['response']);
http.Response _erfolg(Object? data) => _antwort({'status': 'success', 'message': '', 'data': data});

/// Eine Datei, wie der Rand des Backends sie sendet: `inline`, Name ohne
/// Anfuehrungszeichen, mit dem Kennzeichen `/v3`.
http.Response _datei(List<int> bytes, Map<String, String> kopf) =>
    http.Response.bytes(bytes, 200, headers: {'kasseneck-api-version': 'v3', ...kopf});

({InventoryClient lager, List<http.Request> anfragen}) _client(List<Object> antworten, {Duration? timeout}) {
  final anfragen = <http.Request>[];
  var i = 0;
  final mock = MockClient((request) async {
    anfragen.add(request);
    if (i >= antworten.length) throw StateError('Attrappe: keine Antwort mehr vorbereitet');
    final a = antworten[i++];
    if (a is Exception) throw a;
    if (a is Future<http.Response>) return a;
    return a as http.Response;
  });
  return (lager: InventoryClient(apiKey: _apiKey, httpClient: mock, timeout: timeout), anfragen: anfragen);
}

Map<String, dynamic> _gesendet(http.Request r) => (jsonDecode(r.body) as Map<String, dynamic>)['params'] as Map<String, dynamic>;

final Matcher _antwortfehler = isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'response');
Matcher _anfragefehler([Pattern? grund]) => isA<KasseneckValidationError>()
    .having((e) => e.kind, 'kind', 'request')
    .having((e) => grund == null || e.reason.contains(grund), 'reason passt zu $grund', isTrue);

Future<Object?> _fang(Future<Object?> f) => f.then<Object?>((_) => null, onError: (Object e) => e);

/// Die aeusseren Schluessel eines Schema-Eintrags (ohne `__`).
List<String> _schluessel(Object? schema) => (schema as Map).keys.cast<String>().where((k) => k != '__').toList();

const _monat = '2026-10';
final _von = DateTime.utc(2026, 10, 1);
final _bis = DateTime.utc(2026, 10, 31, 23);

void main() {
  group('Buchen', () {
    test('recordStockLoss: Empfaenger, gebucht von und allowNegativeStock gehen unveraendert hinaus', () async {
      for (final name in ['record_stock_loss_gift', 'record_stock_loss_allow_negative_stock']) {
        final (:lager, :anfragen) = _client([_vertrag(name)]);
        final r = await lager.recordStockLoss(abgang(_params(name)));
        expect(anfragen.single.url.toString(), 'https://api.kasseneck.at/v3/recordStockLoss');
        expect(_gesendet(anfragen.single), _params(name), reason: name);
        expect(r.operationId, _daten(name)['operationId']);
        expect(r.toJson(), _daten(name), reason: '$name: verlustfrei');
      }
    });

    test('recordStockLoss: internal_use (Betriebsverbrauch) ist ein Grund wie jeder andere', () async {
      final (:lager, :anfragen) = _client([
        _erfolg({'operationId': 'op1', 'movementIds': ['op1_0'], 'lotIds': [], 'warnings': []}),
      ]);
      await lager.recordStockLoss(const RecordStockLossRequest(
          idempotencyKey: 'verbrauch-1', reason: 'internal_use', items: [StockItem(articleId: 'kipferl', quantity: 3000)]));
      expect(_gesendet(anfragen.single), {
        'idempotencyKey': 'verbrauch-1',
        'reason': 'internal_use',
        'items': [
          {'articleId': 'kipferl', 'quantity': 3000},
        ],
      });
      expect(stockLossReasons, contains('internal_use'));
    });

    test('recordStockLoss: Hinweise recipient_missing, exceeded_stock (mit missingQuantity) und recipient_link_conflict',
        () async {
      final ohne = await _client([_vertrag('record_stock_loss_withdrawal')])
          .lager
          .recordStockLoss(abgang(_params('record_stock_loss_withdrawal')));
      expect([for (final w in ohne.warnings) w.toJson()], [
        {
          'code': 'recipient_missing',
          'articleId': 'kipferl',
          'locationId': null,
          'message': 'Ohne Empfänger gebucht: bitte nachtragen, wem die Ware gegeben wurde.',
        },
      ]);
      expect(ohne.warnings.single.missingQuantity, isNull, reason: 'nur exceeded_stock nennt eine Fehlmenge');
      // Der echte Fall: 6 Stueck bei 4 vorhandenen, mit allowNegativeStock gebucht.
      const minusFall = 'record_stock_loss_allow_negative_stock';
      final minus = await _client([_vertrag(minusFall)]).lager.recordStockLoss(abgang(_params(minusFall)));
      expect([for (final w in minus.warnings) w.toJson()], [
        {
          'code': 'insufficient_stock',
          'articleId': 'roggenbrot',
          'locationId': 'haupt',
          'message': 'Roggenbrot 1 kg: Bestand am Standort ist negativ.',
        },
        {
          'code': 'below_minimum',
          'articleId': 'roggenbrot',
          'locationId': 'haupt',
          'message': 'Roggenbrot 1 kg: unter dem Mindestbestand.',
        },
        {
          'code': 'exceeded_stock',
          'articleId': 'roggenbrot',
          'locationId': 'haupt',
          'missingQuantity': 2000,
          'message': 'Roggenbrot 1 kg: mehr ausgebucht, als im System lag.',
        },
      ]);
      expect(minus.warnings.first.missingQuantity, isNull);
      expect(minus.warnings.last.missingQuantity, 2000);
      for (final w in minus.warnings) {
        expect(isInventoryWarningCode(w.code), isTrue, reason: w.code);
      }
      // recipient_link_conflict hat keinen Fall im Vertrag: ohne Artikel und Standort (null).
      final konflikt = await _client([
        _erfolg({
          'operationId': 'op2',
          'movementIds': ['op2_0'],
          'lotIds': [],
          'warnings': [
            {'code': 'recipient_link_conflict', 'message': 'Der Kassenbenutzer ist schon mit einer anderen Kennung verknuepft.'},
          ],
        }),
      ]).lager.recordStockLoss(const RecordStockLossRequest(
        idempotencyKey: 'k',
        reason: 'withdrawal',
        withdrawalType: 'staff',
        items: [StockItem(articleId: 'roggenbrot', quantity: 1000)],
        recipient: StockLossRecipientInput(kind: 'staff', registerUserId: 'kb1', externalSystem: 'shop', externalId: 'p-8'),
      ));
      expect(konflikt.warnings.single.toJson(), {
        'code': 'recipient_link_conflict',
        'articleId': null,
        'locationId': null,
        'message': 'Der Kassenbenutzer ist schon mit einer anderen Kennung verknuepft.',
      });
      expect(isInventoryWarningCode('recipient_link_conflict'), isTrue);
      // Eine Fehlmenge, die keine Ganzzahl ist, ist eine kaputte Antwort, nie still 0.
      for (final kaputt in <Object?>[1.5, '2000', null]) {
        final e = await _fang(_client([
          _erfolg({
            'operationId': 'op3',
            'warnings': [
              {'code': 'exceeded_stock', 'articleId': 'a', 'locationId': 'haupt', 'missingQuantity': kaputt, 'message': ''},
            ],
          }),
        ]).lager.recordStockLoss(const RecordStockLossRequest(
            idempotencyKey: 'k', reason: 'theft', items: [StockItem(articleId: 'a', quantity: 1000)])));
        expect(e, _antwortfehler, reason: '$kaputt');
      }
    });

    test('recordStockLoss: was ohne Netz sicher falsch ist, geht nicht hinaus', () async {
      RecordStockLossRequest mit({
        String idempotencyKey = 'k',
        StockLossRecipientInput? recipient,
        StockLossPerformerInput? performedBy,
        List<StockItem> items = const [StockItem(articleId: 'kipferl', quantity: 2000)],
      }) =>
          RecordStockLossRequest(
            idempotencyKey: idempotencyKey,
            reason: 'withdrawal',
            withdrawalType: 'gift',
            items: items,
            recipient: recipient,
            performedBy: performedBy,
          );
      final faelle = <String, (RecordStockLossRequest, String)>{
        'Empfaenger mit leerer Art': (mit(recipient: const StockLossRecipientInput(kind: '')), 'recipient.kind'),
        'Empfaenger mit Leerraum als Art': (mit(recipient: const StockLossRecipientInput(kind: '  ')), 'recipient.kind'),
        'externalSystem ohne externalId': (
          mit(recipient: const StockLossRecipientInput(kind: 'customer', externalSystem: 'shop')),
          'recipient.externalId'
        ),
        'externalId ohne externalSystem': (
          mit(recipient: const StockLossRecipientInput(kind: 'customer', externalId: 'c-7')),
          'recipient.externalSystem'
        ),
        'gebucht von ohne externalId': (
          mit(performedBy: const StockLossPerformerInput(externalSystem: 'shop', externalId: '')),
          'performedBy.externalId'
        ),
        'gebucht von ohne externalSystem': (
          mit(performedBy: const StockLossPerformerInput(externalSystem: ' ', externalId: 'm-3', name: 'Livia Lindmayr')),
          'performedBy.externalSystem'
        ),
        'ohne Schluessel': (mit(idempotencyKey: ''), 'idempotencyKey'),
        'ohne Artikel': (mit(items: const [StockItem(articleId: '', quantity: 1000)]), 'items[0].articleId'),
        'Menge jenseits von 2^53 - 1': (
          mit(items: const [StockItem(articleId: 'kipferl', quantity: 9007199254740992)]),
          'items[0].quantity'
        ),
      };
      for (final MapEntry(key: name, value: (anfrage, grund)) in faelle.entries) {
        final (:lager, :anfragen) = _client([]);
        expect(await _fang(lager.recordStockLoss(anfrage)), _anfragefehler(grund), reason: name);
        expect(anfragen, isEmpty, reason: name);
      }
      // Was der Server fachlich entscheidet (Art passt zum Grund, Kennung vorhanden), geht hinaus.
      const fachlich = 'error_record_stock_loss_recipient_kind_mismatch';
      final (:lager, :anfragen) = _client([_vertrag(fachlich)]);
      final e = await _fang(lager.recordStockLoss(abgang(_params(fachlich))));
      expect(isInventoryError(e, 'recipient_kind_mismatch'), isTrue);
      expect(anfragen, hasLength(1));
    });

    test('recordStockLoss: nach einem Zeitlimit ist der Ausgang offen, die Vorschau bleibt rejected', () async {
      final lager = InventoryClient(
        apiKey: _apiKey,
        httpClient: MockClient((_) => Completer<http.Response>().future),
        timeout: const Duration(milliseconds: 20),
      );
      final buchung = await _fang(lager.recordStockLoss(abgang(_params('record_stock_loss_gift'))));
      expect(
          buchung,
          isA<KasseneckHttpError>()
              .having((e) => e.reason, 'reason', KasseneckHttpError.reasonTimeout)
              .having((e) => e.outcome, 'outcome', ErrorOutcome.unknown));
      expect(isOutcomeUnknown(buchung), isTrue);
      final probe = await _fang(lager.previewStockLoss(abgangVorschau(_params('record_stock_loss_dry_run'))));
      expect(
          probe,
          isA<KasseneckHttpError>()
              .having((e) => e.reason, 'reason', KasseneckHttpError.reasonTimeout)
              .having((e) => e.outcome, 'outcome', ErrorOutcome.rejected));
    });
  });

  group('Vorschau', () {
    test('previewStockLoss: dryRun true an recordStockLoss, ohne Schluessel; Werte nur mit dem Recht costs', () async {
      const ohneFall = 'record_stock_loss_dry_run';
      const mitFall = 'record_stock_loss_dry_run_with_costs';
      final (:lager, :anfragen) = _client([_vertrag(ohneFall), _vertrag(mitFall)]);
      final v1 = await lager.previewStockLoss(abgangVorschau(_params(ohneFall)));
      expect(anfragen[0].url.toString(), 'https://api.kasseneck.at/v3/recordStockLoss');
      expect(_gesendet(anfragen[0]), _params(ohneFall));
      expect(_gesendet(anfragen[0])['dryRun'], isTrue);
      expect(v1.toJson(), {..._daten(ohneFall), 'giftLimit': null}, reason: 'verlustfrei');
      final z1 = v1.preview.single;
      // Ohne das Recht costs sagt der Server auch nicht, ob Steuer anfaellt: daraus liesse sich auf den
      // Einkaufswert schliessen.
      expect([z1.taxable, z1.reasonWithoutTax, z1.vatRateBp], [null, null, 1000]);
      expect([z1.hasValues, z1.hasWithdrawalValue], [false, false]);
      for (final k in ['valueCents', 'withdrawalValueCents', 'withdrawalValueSource', 'taxBaseCents', 'taxCents']) {
        expect(z1.toJson().containsKey(k), isFalse, reason: 'ohne Recht costs fehlt $k ganz');
      }
      expect(v1.giftLimit, isNull);
      final v2 = await lager.previewStockLoss(abgangVorschau(_params(mitFall)));
      expect(v2.toJson(), _daten(mitFall), reason: 'verlustfrei');
      expect(v2.preview.single.withdrawalValueCents, 83);
      expect(v2.preview.single.withdrawalValueSource, 'purchase_price');
      expect(v2.giftLimit!.limitCents, 4000);
      expect(v2.giftLimit!.usedAfterCents, 81);
    });

    test('previewStockLoss: Schluessel freigestellt (ein Text wird nur geprueft)', () async {
      final ohneProbe = _ohne(_params('record_stock_loss_dry_run'), ['dryRun']);
      final (:lager, :anfragen) = _client([_vertrag('record_stock_loss_dry_run'), _vertrag('record_stock_loss_dry_run')]);
      await lager.previewStockLoss(abgangVorschau(ohneProbe));
      expect(_gesendet(anfragen[0]), _params('record_stock_loss_dry_run'));
      expect(_gesendet(anfragen[0]).containsKey('idempotencyKey'), isFalse);
      await lager.previewStockLoss(abgangVorschau({...ohneProbe, 'idempotencyKey': 'shop-ab-6'}));
      expect(_gesendet(anfragen[1])['idempotencyKey'], 'shop-ab-6');
      expect(_gesendet(anfragen[1])['dryRun'], isTrue);
      expect(await _fang(lager.previewStockLoss(abgangVorschau({...ohneProbe, 'idempotencyKey': ''}))),
          _anfragefehler('idempotencyKey'));
      expect(
          await _fang(lager.previewStockLoss(abgangVorschau({
            ...ohneProbe,
            'recipient': {'kind': '', 'customerId': 'k1'},
          }))),
          _anfragefehler('recipient.kind'));
      expect(anfragen, hasLength(2));
    });

    test('previewStockLoss: ueberzogene Position im Zustand defective ohne Werte und Steuer (null, nie false); '
        'keine Geschenkgrenze ist null', () async {
      final (:lager, anfragen: _) = _client([
        _erfolg({
          'warnings': [],
          'preview': [
            {'articleId': 'kipferl', 'quantity': 5000, 'availableQuantity': 1000, 'exceedsStock': true},
          ],
          'giftLimit': null,
        }),
        _erfolg({
          'warnings': [],
          'preview': [
            {
              'articleId': 'kipferl',
              'quantity': 1000,
              'availableQuantity': 74000,
              'exceedsStock': false,
              'taxable': false,
              'taxBaseCents': 0,
              'vatRateBp': null,
              'taxCents': 0,
            },
          ],
        }),
      ]);
      final v = await lager.previewStockLoss(const StockLossPreviewRequest(
          reason: 'disposal', condition: 'defective', items: [StockItem(articleId: 'kipferl', quantity: 5000)]));
      final z = v.preview.single;
      expect([z.taxable, z.reasonWithoutTax, z.vatRateBp], [null, null, null]);
      expect(z.toJson(), {'articleId': 'kipferl', 'quantity': 5000, 'availableQuantity': 1000, 'exceedsStock': true});
      expect(v.giftLimit, isNull);
      final bruch = await lager.previewStockLoss(
          const StockLossPreviewRequest(reason: 'breakage', items: [StockItem(articleId: 'kipferl', quantity: 1000)]));
      expect(bruch.preview.single.taxable, isFalse);
      expect(bruch.preview.single.vatRateBp, isNull);
      expect(bruch.giftLimit, isNull, reason: 'fehlt die Geschenkgrenze, ist sie null');
    });

    test('previewStockLoss: kaputte Antwort ist ein Antwortfehler, nie ein Ersatzwert', () async {
      final zeile = (_daten('record_stock_loss_dry_run_with_costs')['preview'] as List).single as Map<String, dynamic>;
      final grenze = _daten('record_stock_loss_dry_run_with_costs')['giftLimit'] as Map<String, dynamic>;
      final kaputt = <Map<String, dynamic>>[
        {'preview': [{...zeile, 'quantity': 1.5}], 'giftLimit': grenze},
        {'preview': [_ohne(zeile, ['availableQuantity'])], 'giftLimit': grenze},
        {'preview': [{...zeile, 'exceedsStock': 'nein'}], 'giftLimit': grenze},
        {'preview': [{...zeile, 'taxable': 'false'}], 'giftLimit': grenze},
        {'preview': [{...zeile, 'withdrawalValueCents': 83.5}], 'giftLimit': grenze},
        {'preview': [{...zeile, 'articleId': ''}], 'giftLimit': grenze},
        {'preview': [zeile], 'giftLimit': {...grenze, 'usedAfterCents': '81'}},
        {'preview': [zeile], 'giftLimit': _ohne(grenze, ['exceeded'])},
        {'preview': [zeile], 'giftLimit': {...grenze, 'retroMonths': '2026-09'}},
        {'preview': [zeile], 'giftLimit': 'nein'},
        {'giftLimit': grenze},
      ];
      for (final d in kaputt) {
        final (:lager, anfragen: _) = _client([_erfolg({'warnings': [], ...d})]);
        expect(
            await _fang(lager.previewStockLoss(
                const StockLossPreviewRequest(reason: 'breakage', items: [StockItem(articleId: 'kipferl', quantity: 1000)]))),
            _antwortfehler,
            reason: jsonEncode(d));
      }
    });
  });

  group('exceeds_stock', () {
    test('inventoryStockExcesses: je Position angefragt und vorhanden; sonst leer', () async {
      const fall = 'error_record_stock_loss_exceeds_stock';
      final e = await _fang(_client([_vertrag(fall)]).lager.recordStockLoss(abgang(_params(fall))));
      expect(isInventoryError(e, 'exceeds_stock'), isTrue);
      expect([for (final x in inventoryStockExcesses(e)) x.toJson()], [
        {'articleId': 'roggenbrot', 'locationId': 'haupt', 'requestedQuantity': 6000, 'availableQuantity': 4000},
      ]);
      // Ein kaputter Eintrag faellt weg; ein anderer Fehler oder kein Fehler ergibt eine leere Liste.
      const gemischt = KasseneckApiError('recordStockLoss', 'Mehr als am Standort vorhanden.', code: 'exceeds_stock', details: {
        'code': 'exceeds_stock',
        'errors': [
          {'articleId': 'a', 'locationId': 'haupt', 'requestedQuantity': 1.5, 'availableQuantity': 0},
          null,
          {'articleId': 'b', 'locationId': 'haupt', 'requestedQuantity': 2000, 'availableQuantity': -1000},
        ],
      });
      expect([for (final x in inventoryStockExcesses(gemischt)) x.toJson()], [
        {'articleId': 'b', 'locationId': 'haupt', 'requestedQuantity': 2000, 'availableQuantity': -1000},
      ]);
      const anderer = 'error_record_stock_loss_customer_not_found';
      final f = await _fang(_client([_vertrag(anderer)]).lager.recordStockLoss(abgang(_params(anderer))));
      expect(isInventoryError(f, 'customer_not_found'), isTrue);
      expect(inventoryStockExcesses(f), isEmpty);
      expect(inventoryStockExcesses(Exception('x')), isEmpty);
    });
  });

  group('Bewegungen', () {
    test('listStockMovements: Grund, Entnahme-Art, Notiz, Empfaenger, gebucht von, ueberzogen; Entnahmewert nur mit costs',
        () async {
      const fall = 'list_stock_movements_losses_with_costs';
      final (:lager, :anfragen) = _client([_vertrag(fall), _vertrag('list_stock_movements')]);
      final p = _params(fall);
      final seite = await lager.listStockMovements(type: p['type'] as String, limit: p['limit'] as int);
      expect(_gesendet(anfragen[0]), p);
      expect([for (final m in seite.movements) m.toJson()], _daten(fall)['movements'], reason: 'verlustfrei');
      final [personal, geschenk] = seite.movements;
      expect(personal.recipient!.toJson(), {
        'kind': 'staff',
        'registerUserId': 'kb1',
        'customerId': null,
        'externalSystem': 'shop',
        'externalId': 'p-7',
        'name': 'Livia Lindmayr',
      });
      expect(personal.performedBy, isNull);
      // Ueberzogen gebucht (allowNegativeStock): 6 Stueck, davon 2 ueber den Bestand.
      expect(personal.quantityDelta, -6000);
      expect(personal.exceededStock, isTrue);
      expect(personal.missingQuantity, 2000);
      expect(personal.stockAfter!.sellable, -2000);
      expect(personal.withdrawalValueCents, 782);
      expect(personal.withdrawalValueSource, 'purchase_price');
      expect(geschenk.exceededStock, isFalse);
      expect(geschenk.missingQuantity, 0);
      expect(geschenk.performedBy!.toJson(),
          {'externalSystem': 'shop', 'externalId': 'm-3', 'name': 'Livia Lindmayr', 'registerUserId': 'kb1'});
      expect([geschenk.reason, geschenk.withdrawalType], ['withdrawal', 'gift']);
      // Ohne Recht costs fehlen die Werte ganz.
      final ohne = (await lager.listStockMovements()).movements.first;
      expect(ohne.hasWithdrawalValue, isFalse);
      expect(ohne.toJson().containsKey('withdrawalValueCents'), isFalse);
      expect([ohne.reason, ohne.exceededStock, ohne.missingQuantity], ['breakage', false, 0]);
    });

    test('listStockMovements: ein Server vor 11.43 sendet die neuen Felder nicht (null, false, 0)', () async {
      final alt = _ohne((_daten('list_stock_movements')['movements'] as List).first as Map<String, dynamic>,
          ['reason', 'withdrawalType', 'note', 'recipient', 'performedBy', 'exceededStock', 'missingQuantity']);
      final (:lager, anfragen: _) = _client([
        _erfolg({'movements': [alt], 'nextCursor': null}),
      ]);
      final b = (await lager.listStockMovements()).movements.single;
      expect([b.reason, b.withdrawalType, b.note, b.recipient, b.performedBy], everyElement(isNull));
      expect(b.exceededStock, isFalse);
      expect(b.missingQuantity, 0);
    });

    test('listStockMovements: kaputte neue Felder sind ein Antwortfehler', () async {
      final b = (_daten('list_stock_movements_losses_with_costs')['movements'] as List).first as Map<String, dynamic>;
      for (final kaputt in <Map<String, dynamic>>[
        {'missingQuantity': 0.5},
        {'missingQuantity': '0'},
        {'missingQuantity': null},
        {'exceededStock': 'nein'},
        {'recipient': 'staff:kb1'},
        {'performedBy': ['shop']},
        {'withdrawalValueCents': 130.5},
      ]) {
        final (:lager, anfragen: _) = _client([
          _erfolg({
            'movements': [{...b, ...kaputt}],
            'nextCursor': null,
          }),
        ]);
        expect(await _fang(lager.listStockMovements()), _antwortfehler, reason: jsonEncode(kaputt));
      }
    });
  });

  group('Abgaenge lesen', () {
    test('listStockLosses: Zeitraum und Filter wie gesendet; je Zeile die Bewegung mit Empfaenger-Schluessel und Steuer',
        () async {
      const fall = 'list_stock_losses';
      const mitFall = 'list_stock_losses_by_recipient_with_costs';
      final (:lager, :anfragen) = _client([_vertrag(fall), _vertrag(mitFall)]);
      final p = _params(fall);
      final seite = await lager.listStockLosses(
        from: DateTime.parse(p['from'] as String),
        to: DateTime.parse(p['to'] as String),
        withdrawalType: p['withdrawalType'] as String,
        limit: p['limit'] as int,
      );
      expect(anfragen[0].url.toString(), 'https://api.kasseneck.at/v3/listStockLosses');
      expect(_gesendet(anfragen[0]), p);
      expect([for (final l in seite.losses) l.toJson()], _daten(fall)['losses'], reason: 'verlustfrei');
      expect(seite.nextCursor, isNull);
      final StockLoss l = seite.losses.single;
      expect(l.recipientKey, 'customer:k1');
      expect(l.taxable, isFalse);
      expect(l.reasonWithoutTax, 'below_gift_limit');
      expect(l.taxMonth, '2026-10');
      expect(l.reversed, isFalse);
      expect([l.hasTaxValues, l.hasWithdrawalValue, l.hasValueDeltaCents], [false, false, false]);
      for (final k in ['taxBaseCents', 'taxCents', 'withdrawalValueCents', 'withdrawalValueSource', 'valueDeltaCents']) {
        expect(l.toJson().containsKey(k), isFalse, reason: 'ohne Recht costs fehlt $k ganz');
      }
      final q = _params(mitFall);
      final m = (await lager.listStockLosses(
        from: DateTime.parse(q['from'] as String),
        to: DateTime.parse(q['to'] as String),
        recipientKey: q['recipientKey'] as String,
      ))
          .losses
          .single;
      expect(_gesendet(anfragen[1]), q);
      expect(m.toJson(), (_daten(mitFall)['losses'] as List).single, reason: 'verlustfrei');
      expect([m.taxBaseCents, m.taxCents, m.withdrawalValueCents], [0, 0, 83]);
    });

    test('listStockLosses: vor dem Start null (nicht gerechnet), kein Entnahme-Abgang false und 0', () async {
      final zeile = (_daten('list_stock_losses_by_recipient_with_costs')['losses'] as List).single as Map<String, dynamic>;
      final vorStart = {
        ..._ohne(zeile, ['reasonWithoutTax']),
        'recipientKey': null,
        'recipient': null,
        'taxable': null,
        'taxBaseCents': null,
        'vatRateBp': null,
        'taxCents': null,
        'taxMonth': null,
      };
      final bruch = {
        ..._ohne(zeile, ['reasonWithoutTax']),
        'reason': 'breakage',
        'withdrawalType': null,
        'recipientKey': null,
        'recipient': null,
        'taxable': false,
        'taxBaseCents': 0,
        'vatRateBp': null,
        'taxCents': 0,
        'taxMonth': null,
      };
      final (:lager, anfragen: _) = _client([
        _erfolg({'losses': [vorStart, bruch], 'nextCursor': null}),
      ]);
      final [a, b] = (await lager.listStockLosses(from: _von, to: _bis)).losses;
      expect([a.taxable, a.taxBaseCents, a.taxCents, a.taxMonth, a.reasonWithoutTax], everyElement(isNull));
      expect(a.hasTaxValues, isTrue, reason: 'mit Recht costs gesendet, nur nicht gerechnet');
      expect([b.taxable, b.taxBaseCents, b.vatRateBp, b.taxCents], [false, 0, null, 0]);
      expect(b.toJson().containsKey('reasonWithoutTax'), isFalse);
    });

    test('listStockLosses: Zeitpunkte als ISO UTC; limit 1–200; Seiten ueber nextCursor', () async {
      final zeile = (_daten('list_stock_losses')['losses'] as List).single as Map<String, dynamic>;
      final (:lager, :anfragen) = _client([
        _erfolg({'losses': [zeile], 'nextCursor': 'c1'}),
        _erfolg({
          'losses': [{...zeile, 'id': 'auto99_0'}],
          'nextCursor': null,
        }),
      ]);
      final von = DateTime.utc(2026, 10, 1, 6);
      final ids = [
        await for (final l in lager.iterateStockLosses(from: von, to: _bis, recipientKey: 'external:shop:p-7')) l.id,
      ];
      expect(ids, ['auto45_0', 'auto99_0']);
      final soll = {'from': '2026-10-01T06:00:00.000Z', 'to': '2026-10-31T23:00:00.000Z', 'recipientKey': 'external:shop:p-7'};
      expect(_gesendet(anfragen[0]), soll);
      expect(_gesendet(anfragen[1]), {...soll, 'cursor': 'c1'});
      // Eine lokale Zeit geht als UTC hinaus, wie bei listStockMovements.
      final lokal = DateTime(2026, 10, 1, 8);
      final (lager: l2, anfragen: a2) = _client([
        _erfolg({'losses': [], 'nextCursor': null}),
      ]);
      await l2.listStockLosses(from: lokal, to: _bis);
      expect(_gesendet(a2.single)['from'], lokal.toUtc().toIso8601String());
      final (lager: leer, anfragen: keine) = _client([]);
      expect(await _fang(leer.listStockLosses(from: _von, to: _bis, limit: 0)), _anfragefehler('limit'));
      expect(await _fang(leer.listStockLosses(from: _von, to: _bis, limit: 201)), _anfragefehler('limit'));
      expect(await _fang(leer.listStockLosses(from: _von, to: _bis, cursor: ' ')), _anfragefehler('cursor'));
      expect(keine, isEmpty);
      // Die 366 Tage prueft der Server (validation an `to`).
      expect(stockLossPeriodMaxDays, 366);
      const fall = 'error_list_stock_losses_period';
      final p = _params(fall);
      final e = await _fang(_client([_vertrag(fall)])
          .lager
          .listStockLosses(from: DateTime.parse(p['from'] as String), to: DateTime.parse(p['to'] as String)));
      expect(isInventoryError(e, 'validation'), isTrue);
      expect(inventoryFieldErrors(e).single.field, 'to');
    });

    test('listStockLosses: kaputte Zeile ist ein Antwortfehler', () async {
      final zeile = (_daten('list_stock_losses_by_recipient_with_costs')['losses'] as List).single as Map<String, dynamic>;
      for (final kaputt in <Map<String, dynamic>>[
        {'taxBaseCents': 0.5},
        {'reversed': null},
        {'reversed': 'nein'},
        {'taxable': 'false'},
        {'vatRateBp': '1000'},
        {'id': ''},
      ]) {
        final (:lager, anfragen: _) = _client([
          _erfolg({
            'losses': [{...zeile, ...kaputt}],
            'nextCursor': null,
          }),
        ]);
        expect(await _fang(lager.listStockLosses(from: _von, to: _bis)), _antwortfehler, reason: jsonEncode(kaputt));
      }
      final (:lager, anfragen: _) = _client([
        _erfolg({'nextCursor': null}),
      ]);
      expect(await _fang(lager.listStockLosses(from: _von, to: _bis)), _antwortfehler);
    });

    test('jedes Feld der Schemata (Abgangsliste, Vorschau, Bericht) kommt im gelesenen Modell an', () async {
      final schemata = _vokabular['schemas'] as Map;
      final (:lager, anfragen: _) = _client([
        _vertrag('list_stock_losses_by_recipient_with_costs'),
        _vertrag('record_stock_loss_dry_run_with_costs'),
        _vertrag('get_stock_loss_report_with_costs'),
      ]);
      final l = (await lager.listStockLosses(from: _von, to: _bis)).losses.single.toJson();
      final s = ((schemata['listStockLosses'] as Map)['data']['losses'] as List).single as Map;
      for (final k in _schluessel(s)) {
        expect(l.containsKey(k), isTrue, reason: 'StockLoss.$k');
      }
      final v = (await lager.previewStockLoss(abgangVorschau(_params('record_stock_loss_dry_run_with_costs')))).toJson();
      final d = (schemata['recordStockLoss'] as Map)['data'] as Map;
      for (final k in _schluessel((d['preview'] as List).single)) {
        expect(((v['preview'] as List).single as Map).containsKey(k), isTrue, reason: 'StockLossPreviewLine.$k');
      }
      for (final k in _schluessel(d['giftLimit'])) {
        expect((v['giftLimit'] as Map).containsKey(k), isTrue, reason: 'StockLossGiftLimit.$k');
      }
      final r = (await lager.getStockLossReport(month: _monat)).toJson();
      final b = ((schemata['getStockLossReport'] as Map)['data'] as Map)['report'] as Map;
      // Eine Liste traegt jeden Schluessel des Schemas in mindestens einer Zeile (Kennzahl 001 hat
      // keinen Satz und keine eigene Steuer, die Schluessel fehlen dort auch am Draht).
      void pruefe(Map schema, List<Map> modelle, String pfad) {
        for (final k in _schluessel(schema)) {
          final mit = [for (final m in modelle) if (m.containsKey(k)) m];
          expect(mit, isNotEmpty, reason: '$pfad.$k');
          final unter = schema[k];
          if (unter is Map) pruefe(unter, [for (final m in mit) if (m[k] is Map) m[k] as Map], '$pfad.$k');
          if (unter is List && unter.isNotEmpty && unter.single is Map) {
            final zeilen = [for (final m in mit) if (m[k] is List) ...(m[k] as List).cast<Map>()];
            if (zeilen.isNotEmpty) pruefe(unter.single as Map, zeilen, '$pfad.$k[]');
          }
        }
      }

      pruefe(b, [r], 'StockLossReport');
    });
  });

  group('Monatsbericht', () {
    test('getStockLossReport: sendet nur den Monat; der Bericht kommt typisiert und verlustfrei', () async {
      const fall = 'get_stock_loss_report_with_costs';
      final (:lager, :anfragen) = _client([_vertrag(fall)]);
      final r = await lager.getStockLossReport(month: _monat);
      expect(anfragen.single.url.toString(), 'https://api.kasseneck.at/v3/getStockLossReport');
      expect(_gesendet(anfragen.single), {'month': _monat});
      expect(r.toJson(), _daten(fall)['report'], reason: 'verlustfrei');
      expect(r.provisional, isTrue);
      expect(r.notices, ['provisional', 'exceeded_stock', 'gifts_income_tax', 'staff_allowance']);
      // Kennzahl 001 (Eigenverbrauch) hat keinen Satz und keine eigene Steuer.
      final [k001, k029] = r.vatReturn.lines;
      expect([k001.box, k001.vatRateBp, k001.taxBaseCents, k001.taxCents], ['001', null, 83, null]);
      expect([k029.box, k029.vatRateBp, k029.taxBaseCents, k029.taxCents], ['029', 1000, 83, 8]);
      final bruch = r.items.first;
      expect(bruch.withdrawalValueCents, isNull);
      expect(bruch.recipient, isNull);
      expect(bruch.performedBy!.toJson(),
          {'kind': 'owner', 'name': null, 'registerUserId': null, 'externalSystem': null, 'externalId': null});
      expect(r.items[3].recipient!.toJson(), {'kind': 'customer', 'name': 'Mirela Weinzierl', 'recipientKey': 'customer:k1'});
      // Ueber /v3 gebucht: der mitgeschickte Kassenbenutzer steht bei gebucht von.
      expect(r.items[3].performedBy!.toJson(), {
        'kind': 'api',
        'name': 'Livia Lindmayr',
        'registerUserId': 'kb1',
        'externalSystem': 'shop',
        'externalId': 'm-3',
      });
      // Die ueberzogene, danach stornierte Entnahme: Fehlmenge und Storno als Kennzeichen, Steuer 0.
      final storniert = r.items[4];
      expect([storniert.exceededStock, storniert.missingQuantity, storniert.reversed, storniert.taxCents], [true, 2000, true, 0]);
      expect(r.staff.people, hasLength(1));
      expect(r.staff.people.single.recipientKey, isNull, reason: 'Personal ohne Zuordnung');
      expect(r.gifts.recipients.single.overLimit, isFalse);
      expect(r.stockValue.reductionCents, 3653);
      expect(r.checksum, hasLength(64));
    });

    test('getStockLossReport: nachtraegliche Aenderungen (im Vertragslauf leer) lesen jedes Feld des Schemas', () async {
      final r = _daten('get_stock_loss_report_with_costs')['report'] as Map<String, dynamic>;
      expect(r['laterChanges'], isEmpty, reason: 'sonst deckt der Vertragslauf die Zeile schon selbst');
      // Eine Nachversteuerung, gebucht nach Ende des Monats; die Schluessel genau die des Schemas.
      final zeile = <String, dynamic>{
        'lineId': 'auto120_st',
        'kind': 'retaxation',
        'bookedAt': '2026-11-03T09:15:00.000Z',
        'movementId': 'auto47_0',
        'operationId': 'auto47',
        'articleId': 'kipferl',
        'articleName': 'Butterkipferl',
        'withdrawalType': 'gift',
        'recipientKey': 'customer:k1',
        'vatRateBp': 1000,
        'box': '029',
        'taxBaseCents': 83,
        'taxCents': 8,
      };
      final schema = (((_vokabular['schemas'] as Map)['getStockLossReport'] as Map)['data'] as Map)['report'] as Map;
      expect(zeile.keys.toSet(), _schluessel((schema['laterChanges'] as List).single).toSet());
      final storno = {
        ...zeile,
        'lineId': 'auto121_st',
        'kind': 'reversal',
        'operationId': null,
        'vatRateBp': null,
        'box': null,
        'taxBaseCents': -83,
        'taxCents': null,
      };
      final (:lager, anfragen: _) = _client([
        _erfolg({
          'report': {
            ...r,
            'laterChanges': [zeile, storno],
          },
        }),
      ]);
      final bericht = await lager.getStockLossReport(month: _monat);
      expect([for (final n in bericht.laterChanges) n.toJson()], [zeile, storno]);
      expect([bericht.laterChanges.first.kind, bericht.laterChanges.last.taxCents], ['retaxation', null]);
      expect(stockLossTaxLineKinds, containsAll(['retaxation', 'reversal']));
      for (final kaputt in <Map<String, dynamic>>[
        {'lineId': ''},
        {'taxBaseCents': 8.5},
        {'taxBaseCents': null},
        {'vatRateBp': '1000'},
        {'taxCents': 0.5},
      ]) {
        final (:lager, anfragen: _) = _client([
          _erfolg({
            'report': {
              ...r,
              'laterChanges': [
                {...zeile, ...kaputt},
              ],
            },
          }),
        ]);
        expect(await _fang(lager.getStockLossReport(month: _monat)), _antwortfehler, reason: jsonEncode(kaputt));
      }
    });

    test('getStockLossReport: ohne Recht costs inventory_api_not_enabled; was sicher falsch ist, geht nicht hinaus', () async {
      final e = await _fang(_client([_vertrag('error_get_stock_loss_report_costs')]).lager.getStockLossReport(month: _monat));
      expect(isInventoryError(e, 'inventory_api_not_enabled'), isTrue);
      final (:lager, :anfragen) = _client([]);
      for (final month in ['2026-13', '2026-00', '2026-1', '26-10', '', '2026-10 ', '202610']) {
        expect(await _fang(lager.getStockLossReport(month: month)), _anfragefehler('month'), reason: month);
      }
      for (final frist in [Duration.zero, const Duration(seconds: -1)]) {
        expect(await _fang(lager.getStockLossReport(month: _monat, timeout: frist)), _anfragefehler('timeout'));
      }
      expect(anfragen, isEmpty);
    });

    test('getStockLossReport: kaputter Bericht ist ein Antwortfehler; eine Datei statt Daten auch', () async {
      final r = _daten('get_stock_loss_report_with_costs')['report'] as Map<String, dynamic>;
      final item = (r['items'] as List).first as Map<String, dynamic>;
      final kaputt = <Map<String, dynamic>>[
        {'provisional': 'ja'},
        {'ruleVersions': ['1']},
        {'giftLimitCents': 40.5},
        {'items': 'keine'},
        {'items': [{...item, 'stockValueCents': 9.6}]},
        {'items': [_ohne(item, ['priceMissing'])]},
        {'items': [{...item, 'movementId': ''}]},
        {
          'vatReturn': {
            ...(r['vatReturn'] as Map<String, dynamic>),
            'lines': [
              {'box': '001', 'taxBaseCents': '213'},
            ],
          },
        },
        {'gifts': {...(r['gifts'] as Map<String, dynamic>), 'withoutRecipient': null}},
        {'staff': _ohne(r['staff'] as Map<String, dynamic>, ['people'])},
        {'stockValue': _ohne(r['stockValue'] as Map<String, dynamic>, ['reductionCents'])},
        {'laterChanges': null},
        {'notices': [1]},
        {'checksum': 7},
        {'month': null},
      ];
      for (final k in kaputt) {
        final (:lager, anfragen: _) = _client([
          _erfolg({'report': {...r, ...k}}),
        ]);
        expect(await _fang(lager.getStockLossReport(month: _monat)), _antwortfehler, reason: jsonEncode(k));
      }
      expect(await _fang(_client([_erfolg({})]).lager.getStockLossReport(month: _monat)), _antwortfehler);
      final pdf = _datei(utf8.encode('%PDF-1.7'),
          {'content-type': 'application/pdf', 'content-disposition': 'inline; filename=stock-losses-2026-10.pdf'});
      expect(await _fang(_client([pdf]).lager.getStockLossReport(month: _monat)), _antwortfehler);
    });

    test('downloadStockLossReport: CSV und PDF als Datei mit Namen und Inhaltstyp des Servers; Bytes unveraendert (BOM bleibt)',
        () async {
      final csv = Uint8List.fromList([0xef, 0xbb, 0xbf, ...utf8.encode('Monat;2026-10\r\nArtikel;Butterkipferl\r\n')]);
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7\n%Beispiel\n'));
      final (:lager, :anfragen) = _client([
        _datei(csv, {'content-type': 'text/csv; charset=utf-8', 'content-disposition': 'inline; filename=stock-losses-2026-10.csv'}),
        _datei(pdf, {'content-type': 'application/pdf', 'content-disposition': 'inline; filename=stock-losses-2026-10.pdf'}),
      ]);
      final a = await lager.downloadStockLossReport(month: _monat, format: 'csv');
      expect(anfragen[0].url.toString(), 'https://api.kasseneck.at/v3/getStockLossReport');
      expect(_gesendet(anfragen[0]), {'month': _monat, 'format': 'csv'});
      expect([a.format, a.bytes, a.fileName, a.contentType], ['csv', csv, 'stock-losses-2026-10.csv', 'text/csv; charset=utf-8']);
      expect(a.bytes.sublist(0, 3), [0xef, 0xbb, 0xbf]);
      final b = await lager.downloadStockLossReport(month: _monat, format: 'pdf');
      expect(_gesendet(anfragen[1]), {'month': _monat, 'format': 'pdf'});
      expect([b.format, b.bytes, b.fileName, b.contentType], ['pdf', pdf, 'stock-losses-2026-10.pdf', 'application/pdf']);
      expect(stockLossReportFileFormats, ['pdf', 'csv']);
      // Der Name kommt wirklich aus der Kopfzeile, nicht aus der Vorgabe.
      final anders = await _client([
        _datei(csv, {'content-type': 'text/csv; charset=utf-8', 'content-disposition': 'inline; filename=abgaenge-oktober.csv'}),
      ]).lager.downloadStockLossReport(month: _monat, format: 'csv');
      expect(anders.fileName, 'abgaenge-oktober.csv');
    });

    test('downloadStockLossReport: ohne Namen und Typ im Kopf gelten stock-losses-<Monat> und der Typ des Formats', () async {
      final csv = utf8.encode('Monat;2026-10\r\n');
      for (final (format, typ) in [('csv', 'text/csv; charset=utf-8'), ('pdf', 'application/pdf')]) {
        final a = await _client([
          _datei(csv, {'content-disposition': 'inline'}),
        ]).lager.downloadStockLossReport(month: _monat, format: format);
        expect(a.fileName, 'stock-losses-2026-10.$format');
        expect(a.contentType, typ);
      }
    });

    test('downloadStockLossReport: Fehler als Huelle bleibt der Fehler; Daten statt Datei sind ein Antwortfehler; '
        'json und fremdes Format gehen nicht hinaus', () async {
      final e = await _fang(_client([_vertrag('error_get_stock_loss_report_costs')])
          .lager
          .downloadStockLossReport(month: _monat, format: 'pdf'));
      expect(isInventoryError(e, 'inventory_api_not_enabled'), isTrue);
      expect((e! as KasseneckApiError).outcome, ErrorOutcome.rejected);
      expect(
          await _fang(_client([_vertrag('get_stock_loss_report_with_costs')])
              .lager
              .downloadStockLossReport(month: _monat, format: 'csv')),
          _antwortfehler);
      final (:lager, :anfragen) = _client([]);
      for (final format in ['json', 'xlsx', '', 'PDF']) {
        expect(await _fang(lager.downloadStockLossReport(month: _monat, format: format)), _anfragefehler('format'),
            reason: format);
      }
      expect(await _fang(lager.downloadStockLossReport(month: '2026-1', format: 'csv')), _anfragefehler('month'));
      expect(anfragen, isEmpty);
    });

    test('Monatsbericht: eigenes Zeitlimit je Aufruf, Vorgabe 130 s; das Zeitlimit des Clients gilt nicht', () {
      expect(stockLossReportTimeout, const Duration(seconds: 130));
      fakeAsync((zeit) {
        // Das Zeitlimit des Clients (5 s) bricht den Bericht nicht ab; erst die 130 s.
        final (:lager, anfragen: _) =
            _client([Completer<http.Response>().future, Completer<http.Response>().future], timeout: const Duration(seconds: 5));
        Object? daten;
        Object? datei;
        lager.getStockLossReport(month: _monat).then((_) {}, onError: (Object e) {
          daten = e;
        });
        lager.downloadStockLossReport(month: _monat, format: 'pdf').then((_) {}, onError: (Object e) {
          datei = e;
        });
        zeit.elapse(const Duration(seconds: 129));
        expect([daten, datei], [null, null], reason: 'nach 129 s laeuft der Bericht noch');
        zeit.elapse(const Duration(seconds: 2));
        for (final e in [daten, datei]) {
          expect(
              e,
              isA<KasseneckHttpError>()
                  .having((x) => x.reason, 'reason', KasseneckHttpError.reasonTimeout)
                  .having((x) => x.timeout, 'timeout', const Duration(seconds: 130))
                  .having((x) => x.outcome, 'outcome', ErrorOutcome.rejected));
        }
      });
    });

    test('Monatsbericht: ein eigenes Zeitlimit gilt in beide Richtungen', () {
      fakeAsync((zeit) {
        // Kuerzer als das des Clients (30 s): nach 15 ms abgebrochen.
        final (lager: kurz, anfragen: _) =
            _client([Completer<http.Response>().future], timeout: const Duration(seconds: 30));
        Object? e;
        kurz
            .downloadStockLossReport(month: _monat, format: 'pdf', timeout: const Duration(milliseconds: 15))
            .then((_) {}, onError: (Object x) {
          e = x;
        });
        zeit.elapse(const Duration(milliseconds: 16));
        expect(e, isA<KasseneckHttpError>().having((x) => x.timeout, 'timeout', const Duration(milliseconds: 15)));
        // Laenger als das des Clients (1 s): die Antwort nach 60 s kommt an.
        final csv = utf8.encode('Monat;2026-10\r\n');
        final (lager: lang, anfragen: _) = _client([
          Future.delayed(const Duration(seconds: 60), () => _vertrag('get_stock_loss_report_with_costs')),
          Future.delayed(
              const Duration(seconds: 60),
              () => _datei(csv,
                  {'content-type': 'text/csv; charset=utf-8', 'content-disposition': 'inline; filename=stock-losses-2026-10.csv'})),
        ], timeout: const Duration(seconds: 1));
        StockLossReport? bericht;
        StockLossReportFile? datei;
        lang.getStockLossReport(month: _monat, timeout: const Duration(seconds: 90)).then((r) => bericht = r);
        lang.downloadStockLossReport(month: _monat, format: 'csv').then((r) => datei = r);
        zeit.elapse(const Duration(seconds: 61));
        expect(bericht?.month, _monat);
        expect(datei?.bytes, csv);
      });
    });
  });

  group('Datei-oder-Daten-Weg', () {
    InventoryTransport weg(http.Response antwort) =>
        InventoryTransport(apiKey: _apiKey, httpClient: MockClient((_) async => antwort));

    test('Content-Disposition inline oder attachment ist eine Datei; ohne die Kopfzeile bleibt es die Huelle', () async {
      final bytes = utf8.encode('{"status":"success","data":{}}');
      for (final art in ['INLINE; filename="bericht.json"', 'attachment; filename="bericht.json"', ' inline;filename=bericht.json']) {
        final r = await weg(_datei(bytes, {'content-type': 'application/json', 'content-disposition': art}))
            .callFileOrData('getStockLossReport', {'month': _monat});
        expect(r, isA<FileOrDataFile>(), reason: art);
        final f = r as FileOrDataFile;
        expect([f.bytes, f.fileName, f.contentType], [bytes, 'bericht.json', 'application/json'], reason: art);
      }
      final huelle = await weg(_datei(bytes, {'content-type': 'application/json'}))
          .callFileOrData('getStockLossReport', {'month': _monat});
      expect((huelle as FileOrDataPayload).data, isEmpty);
      // Ein anderer Typ (form-data u. ae.) ist keine Datei.
      final fremd = await weg(_datei(bytes, {'content-type': 'application/json', 'content-disposition': 'form-data; name="x"'}))
          .callFileOrData('getStockLossReport', {'month': _monat});
      expect(fremd, isA<FileOrDataPayload>());
    });

    test('der Dateiname ist nie ein Pfad: letzter Teil, ohne Steuerzeichen, nie . oder ..', () async {
      Future<String?> name(String art) async =>
          ((await weg(_datei([1, 2], {'content-disposition': art})).callFileOrData('getStockLossReport', {})) as FileOrDataFile)
              .fileName;
      expect(await name('inline; filename="../../etc/passwd"'), 'passwd');
      expect(await name(r'inline; filename="C:\temp\bericht.csv"'), 'bericht.csv');
      expect(await name('inline; filename="ber\u0007icht.csv"'), 'bericht.csv');
      expect(await name('inline; filename=".."'), isNull);
      expect(await name('inline; filename="."'), isNull);
      expect(await name('inline; filename=""'), isNull);
      expect(await name('inline'), isNull);
    });
  });
}
