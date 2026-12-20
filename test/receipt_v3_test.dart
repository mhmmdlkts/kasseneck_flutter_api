import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/enums/credit_card_provider.dart';
import 'package:kasseneck_api/enums/keck_payment_method.dart';
import 'package:kasseneck_api/pos.dart' show RegisterReceiptClient, CancellationState, ReceiptSummary, cardRefundReference;
import 'package:kasseneck_api/kasseneck_api.dart';
import 'package:kasseneck_api/models/kasseneck_item.dart';
import 'package:kasseneck_api/models/kasseneck_receipt.dart';
import 'package:kasseneck_api/register.dart' show RegisterTransport;

/// Der Beleg-, Storno- und Mailweg gegen den Vertrag `/v3`
/// (`test/fixtures/vertrag/v3/antworten/*.json`), Zwilling von
/// `test/receipts-v3.test.ts` im npm-Paket: jede Antwort wird mit den
/// englischen Namen gelesen, die Anbieterdaten bekommt der Betrieb in beiden
/// Kanaelen (der Vertrag entsteht mit seinem Schluessel), ein Partner-Zugang
/// nie ([_partnerSicht]), und was hinausgeht, ist genau das, was der Vertrag zeigt.
final _v3 = Directory('test/fixtures/vertrag/v3');

Map<String, dynamic> _json(String pfad) => jsonDecode(File('${_v3.path}/$pfad').readAsStringSync()) as Map<String, dynamic>;
List<Map<String, dynamic>> _faelle(String pfad) => (_json(pfad)['cases'] as List).cast<Map<String, dynamic>>();

final _belege = _faelle('antworten/belege.json');
final _kasseBelege = _faelle('antworten/kasse-belege.json');
final _storno = _faelle('antworten/storno.json');
final _mail = _faelle('antworten/belegmail.json');
final _vokabular = _json('v3-vokabular.json');

/// Ein Vertragsfall, wie ihn ein Partner-Zugang saehe: Belege ohne Anbieterdaten
/// der Zahlungen (dieselbe Regel wie das Backend, sonst nichts geaendert).
Map<String, dynamic> _partnerSicht(Map<String, dynamic> fall) {
  Map<String, dynamic> ohne(Map<String, dynamic> b) => {
        for (final e in b.entries)
          if (e.key != 'cardPaymentId' && e.key != 'cardPaymentData')
            e.key: e.key == 'payments' && e.value is List
                ? [
                    for (final z in (e.value as List).cast<Map<String, dynamic>>())
                      {for (final f in z.entries) if (f.key != 'providerPaymentId' && f.key != 'providerData') f.key: f.value},
                  ]
                : e.value,
      };
  final kopie = jsonDecode(jsonEncode(fall)) as Map<String, dynamic>;
  final daten = (kopie['response'] as Map<String, dynamic>)['data'] as Map<String, dynamic>;
  if (daten['receipt'] is Map) daten['receipt'] = ohne(daten['receipt'] as Map<String, dynamic>);
  return kopie;
}

Map<String, dynamic> _fall(List<Map<String, dynamic>> faelle, String name, {String? channel}) =>
    faelle.firstWhere((f) => f['name'] == name && (channel == null || f['channel'] == channel));

http.Response _antwort(Map<String, dynamic> fall) => http.Response(
      jsonEncode(fall['response']),
      fall['httpStatus'] as int,
      headers: {'content-type': 'application/json', 'kasseneck-api-version': 'v3'},
    );

KasseneckApi _api(http.Client client) =>
    KasseneckApi(apiKey: 'kr_test_x', cashregisterToken: base64Encode(utf8.encode('KECK-1:secret')), httpClient: client);

RegisterReceiptClient _kasse(http.Client client) => RegisterReceiptClient(RegisterTransport(
      idToken: () async => 'id-token',
      sessionId: () async => 'sess',
      cashregisterId: 'KECK-1',
      httpClient: client,
    ));

/// Ein Mock, der genau eine Antwort gibt und die Anfragen mitschreibt.
({MockClient client, List<http.Request> log}) _einmal(Map<String, dynamic> fall) {
  final log = <http.Request>[];
  return (
    client: MockClient((r) async {
      log.add(r);
      return _antwort(fall);
    }),
    log: log,
  );
}

Map<String, dynamic> _params(http.Request r) => (jsonDecode(r.body) as Map<String, dynamic>)['params'] as Map<String, dynamic>;

/// Die deutschen Namen, die `/v3` fuer [endpunkt] ersetzt (Werte der Schema-Zuordnung englisch -> deutsch).
Set<String> _deutscheNamen(String endpunkt) {
  final namen = <String>{};
  void lauf(Object? knoten) {
    if (knoten is Map) {
      for (final MapEntry(:key, :value) in knoten.entries) {
        if (key == '__' || key.startsWith(r'$')) continue;
        if (value is String && value != key) namen.add(value);
        if (value is Map && value['__'] is String && value['__'] != key) namen.add(value['__'] as String);
        lauf(value);
      }
    } else if (knoten is List) {
      for (final e in knoten) {
        lauf(e);
      }
    }
  }

  final schema = (_vokabular['schemas'] as Map)[endpunkt] as Map;
  lauf(schema['params']);
  lauf(schema['data']);
  return namen;
}

Set<String> _alleSchluessel(Object? knoten) => switch (knoten) {
      Map() => {for (final MapEntry(:key, :value) in knoten.entries) ...{key as String, ..._alleSchluessel(value)}},
      List() => {for (final e in knoten) ..._alleSchluessel(e)},
      _ => const <String>{},
    };

void _pruefeBeleg(KasseneckReceipt r, Map<String, dynamic> daten, String wo) {
  final roh = daten['receipt'] as Map<String, dynamic>;
  expect(r.receiptId, roh['receiptId'], reason: wo);
  expect(r.vatId, daten['vatId'], reason: wo);
  expect(r.taxNumber, daten['taxNumber'], reason: wo);
  expect(r.testCashregister, daten['testCashregister'], reason: wo);
  expect(r.testSignature, daten['testSignature'], reason: wo);
  expect(r.headerVersionId, daten['headerVersionId'], reason: wo);
  expect(r.logoScale.code, daten['logo_scale'], reason: wo);
  expect(r.registrationInfo, RegistrationInfo.fromJson(daten['registrationInfo']), reason: wo);
  expect(r.layoutRuleset, roh['layoutRuleset'], reason: wo);
  expect(r.layout, isNotNull, reason: wo);
  expect(r.layout!.toJson(), daten['layout'], reason: '$wo: Server-Layout Zeile fuer Zeile');
  expect(r.layout!.ruleset, 2, reason: wo);
  final zahlungen = (roh['payments'] as List?) ?? const [];
  expect(r.payments?.length ?? 0, zahlungen.length, reason: wo);
  for (final (i, z) in zahlungen.cast<Map<String, dynamic>>().indexed) {
    final ist = r.payments![i];
    expect(ist.providerPaymentId, z['providerPaymentId'], reason: '$wo Zahlung $i');
    expect(ist.providerData, z['providerData'], reason: '$wo Zahlung $i');
  }
  for (final (i, p) in ((roh['items'] as List?) ?? const []).cast<Map<String, dynamic>>().indexed) {
    if (p['kind'] == 'tip') expect(r.items[i].receivedImmediately, p['receivedImmediately'], reason: '$wo Position $i');
  }
  final bezug = roh['cancellationOf'] as Map<String, dynamic>?;
  expect(r.cancellationOf?.toJson(), bezug, reason: wo);
  if (roh['cancellationReason'] != null) {
    expect(cancellationReasons.containsKey(r.cancellationReason), isTrue, reason: '$wo: ${r.cancellationReason}');
  }
}

void main() {
  group('Beleg lesen (createReceipt, getReceipt) je Kanal', () {
    for (final (datei, faelle) in [('belege', _belege), ('kasse-belege', _kasseBelege)]) {
      for (final fall in faelle) {
        final resp = fall['response'] as Map<String, dynamic>;
        if (resp['status'] != 'success' || !['createReceipt', 'getReceipt'].contains(fall['endpoint'])) continue;
        test('$datei/${fall['name']}: englische Namen, Anbieterdaten wie am Draht, Rundreise ueber toJson', () {
          final daten = resp['data'] as Map<String, dynamic>;
          final r = KasseneckReceipt.fromJson(daten);
          _pruefeBeleg(r, daten, fall['name'] as String);
          final gespeichert = r.toJson();
          _pruefeBeleg(KasseneckReceipt.fromJson(gespeichert), daten, '${fall['name']} (gespeichert)');
          final deutsch = _deutscheNamen(fall['endpoint'] as String).intersection(_alleSchluessel(gespeichert));
          expect(deutsch, isEmpty, reason: 'deutsche 0.x-Namen in toJson');
        });
      }
    }
  });

  test('der Betrieb liest den Kartenbeleg mit Kennung in beiden Kanaelen, ein Partner-Zugang ohne', () async {
    final app = _fall(_kasseBelege, 'get_card_receipt_with_cancellation');
    final k = _einmal(app);
    final ueberKasse = await _kasse(k.client).get('KECK-1-ID-2');
    expect(_params(k.log.single), {...app['params'] as Map, 'cashregisterId': 'KECK-1'});
    expect(k.log.single.url.toString(), 'https://kasse.kasseneck.at/api/v3/getReceipt');
    expect(cardRefundReference(ueberKasse, 'p1'), 'tx-4711');
    expect(ueberKasse.cancellations.single['refundedByPayment'], {'p1': 700});

    final api = _fall(_belege, 'get_card_receipt_with_cancellation');
    final a = _einmal(api);
    final oeffentlich = (await _api(a.client).getReceipt('KECK-1-ID-2'))!;
    expect(_params(a.log.single), api['params']);
    expect(cardRefundReference(oeffentlich, 'p1'), 'tx-4711');

    final p = _einmal(_partnerSicht(api));
    final partner = (await _api(p.client).getReceipt('KECK-1-ID-2'))!;
    expect(
      () => cardRefundReference(partner, 'p1'),
      throwsA(isA<KasseneckValidationError>().having((e) => e.reason, 'reason', contains('ohne Anbieterdaten'))),
    );
    expect(() => cardRefundReference(partner, 'p9'), throwsA(isA<KasseneckValidationError>()));
  });

  test('Bericht (getReportV2): Metadaten mit taxNumber und vatId', () {
    final daten = (_fall(_belege, 'report')['response'] as Map)['data'] as Map<String, dynamic>;
    final meta = daten['metadata'] as Map<String, dynamic>;
    final r = KasseneckReceipt.fromMetadata((daten['receipts'] as List).first, meta);
    expect(r.taxNumber, meta['taxNumber']);
    expect(r.vatId, meta['vatId']);
    expect(r.taxInfo, meta['vatId']);
  });

  test('payments_sum_mismatch: expectedCents aus den Details, genau ein Aufruf, abgelehnt', () async {
    final fall = _fall(_belege, 'error_payments_sum_mismatch');
    final m = _einmal(fall);
    Object? fehler;
    try {
      await _api(m.client).sellReceipt(
        payments: const [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: 500)],
        items: [KasseneckItem.fromJson(((fall['params'] as Map)['items'] as List).first as Map<String, dynamic>)],
      );
    } catch (e) {
      fehler = e;
    }
    expect(fehler, isA<KasseneckApiError>().having((e) => e.code, 'code', 'payments_sum_mismatch'));
    expect(paymentsExpectedCents(fehler), 600);
    expect(isOutcomeUnknown(fehler), isFalse);
    expect(m.log, hasLength(1));
    expect(paymentsExpectedCents(const KasseneckApiError('createReceipt', 'x', code: 'validation', details: {'expectedCents': 1})), isNull);
  });

  group('Storno je Kanal (storno.json)', () {
    List<KeckPaymentInput>? zahlungen(Map params) => (params['payments'] as List?)
        ?.cast<Map<String, dynamic>>()
        .map((z) => KeckPaymentInput(
              method: KeckPaymentMethod.values.byName(z['method'] as String),
              amountCents: z['amountCents'] as int,
              refundOf: z['refundOf'] as String?,
              provider: z['provider'] == null ? null : CreditCardProvider.values.byName(z['provider'] as String),
              providerPaymentId: z['providerPaymentId'] as String?,
              providerData: (z['providerData'] as Map?)?.cast<String, dynamic>(),
            ))
        .toList();

    Future<CancelReceiptResult> stornieren(Map<String, dynamic> fall, http.Client client) {
      final p = fall['params'] as Map<String, dynamic>;
      final roh = (p['items'] as List?)?.cast<Map>();
      final positionen = [for (final e in roh ?? const <Map>[]) if (e['quantity'] != null) (index: e['index'] as int, quantity: e['quantity'] as int)];
      final betraege = {for (final e in roh ?? const <Map>[]) if (e['amountCents'] != null) e['index'] as int: e['amountCents'] as int};
      // Rueckgabe-Wahl je Position, falls ein Vertragsfall sie zeigt.
      final wahl = {
        for (final e in (p['items'] as List? ?? const []).cast<Map>())
          if (e['returnDisposition'] != null) e['index'] as int: e['returnDisposition'] as String,
      };
      return fall['channel'] == 'app'
          ? _kasse(client).cancelReceipt(
              originalReceiptId: p['originalReceiptId'] as String,
              reason: p['reason'] as String,
              items: positionen.isEmpty ? null : positionen,
              itemAmountsCents: betraege.isEmpty ? null : betraege,
              prorateDiscount: p['prorateDiscount'] as bool?,
              idempotencyKey: p['idempotencyKey'] as String?,
              manualReceipt: ManualReceipt.fromJson(p['manualReceipt']),
              returnDisposition: p['returnDisposition'] as String?,
              itemReturnDispositions: wahl.isEmpty ? null : wahl,
              payments: zahlungen(p),
            )
          : _api(client).cancelReceipt(
              cashregisterId: p['cashregisterId'] as String,
              originalReceiptId: p['originalReceiptId'] as String,
              reason: p['reason'] as String,
              items: positionen.isEmpty ? null : positionen,
              itemAmountsCents: betraege.isEmpty ? null : betraege,
              prorateDiscount: p['prorateDiscount'] as bool?,
              idempotencyKey: p['idempotencyKey'] as String?,
              manualReceipt: ManualReceipt.fromJson(p['manualReceipt']),
              returnDisposition: p['returnDisposition'] as String?,
              itemReturnDispositions: wahl.isEmpty ? null : wahl,
              payments: zahlungen(p),
            );
    }

    for (final fall in _storno) {
      test('${fall['channel']}/${fall['name']}', () async {
        final m = _einmal(fall);
        final resp = fall['response'] as Map<String, dynamic>;
        final reason = (fall['params'] as Map)['reason'];
        if (!cancellationReasons.containsKey(reason)) {
          // Unbekannter und alter deutscher Grund: faellt vor dem Senden.
          await expectLater(stornieren(fall, m.client), throwsA(isA<KasseneckValidationError>()));
          expect(m.log, isEmpty);
          return;
        }
        if (fall['name'] == 'error_amount_without_idempotency_key') {
          // Ein Betrag ohne Schluessel geht nicht hinaus (der Server antwortet idempotency_key_required).
          await expectLater(stornieren(fall, m.client), throwsA(isA<KasseneckValidationError>()));
          expect(m.log, isEmpty);
          expect(isCancellationErrorCode(resp['code']), isTrue);
          return;
        }
        if (resp['status'] == 'success') {
          final erg = await stornieren(fall, m.client);
          final daten = resp['data'] as Map<String, dynamic>;
          expect(erg.originalReceiptId, (daten['cancellationOf'] as Map)['receiptId']);
          expect(erg.originalFullReceiptId, (daten['cancellationOf'] as Map)['fullReceiptId']);
          expect(erg.originalTimeStamp, (daten['cancellationOf'] as Map)['timeStamp']);
          expect(erg.remaining, daten['remaining']);
          expect(erg.remainingCents, daten['remainingCents']);
          expect(erg.receipt.cancellationReason, (daten['receipt'] as Map)['cancellationReason']);
          expect(erg.receipt.cancellationOf?.timeStamp, isNotNull);
        } else {
          await expectLater(
            stornieren(fall, m.client),
            throwsA(isA<KasseneckApiError>()
                .having((e) => e.code, 'code', resp['code'])
                .having((e) => e.outcome, 'outcome', ErrorOutcome.rejected)),
          );
          expect(isCancellationErrorCode(resp['code']), isTrue);
        }
        expect(m.log, hasLength(1));
        expect(_params(m.log.single), fall['params'], reason: 'genau die Parameter des Vertrags');
      });
    }

    for (final kanal in ['api', 'app']) {
      test('$kanal: Storno vom Papier traegt seinen Zettel', () async {
        final m = _einmal(_storno.firstWhere((f) => f['channel'] == kanal && f['response']['status'] == 'success'));
        const zettel = ManualReceipt(number: 'P-2', date: '2026-12-19', time: '15:10', reason: 'network_outage');
        await (kanal == 'app'
            ? _kasse(m.client).cancelReceipt(originalReceiptId: 'KECK-1-ID-1', reason: 'other', manualReceipt: zettel)
            : _api(m.client).cancelReceipt(cashregisterId: 'KECK-1', originalReceiptId: 'KECK-1-ID-1', reason: 'other', manualReceipt: zettel));
        expect(_params(m.log.single)['manualReceipt'], {'number': 'P-2', 'date': '2026-12-19', 'time': '15:10', 'reason': 'network_outage'});
      });
    }

    test('Karten-Storno im Kanal api ohne Kennung der Erstattung, mit Original ohne Anbieterdaten (Partner): wirft, nichts geht hinaus',
        () async {
      final original = KasseneckReceipt.fromJson(
          (_partnerSicht(_fall(_belege, 'get_card_receipt_with_cancellation'))['response'] as Map)['data'] as Map<String, dynamic>);
      final m = _einmal(_fall(_storno, 'cancel_full_card_refund', channel: 'api'));
      await expectLater(
        _api(m.client).cancelReceipt(
          cashregisterId: 'KECK-1',
          originalReceiptId: 'KECK-1-ID-2',
          reason: 'input_error',
          original: original,
          payments: const [
            KeckPaymentInput(method: KeckPaymentMethod.creditCard, amountCents: -700, refundOf: 'p1', provider: CreditCardProvider.sumup),
          ],
        ),
        throwsA(isA<KasseneckValidationError>()),
      );
      expect(m.log, isEmpty);
    });

    test('Karten-Storno im Kanal app: das Original vom Kassenweg liefert den Bezug, genau ein Aufruf', () async {
      final original = KasseneckReceipt.fromJson(
          (_fall(_kasseBelege, 'get_card_receipt_with_cancellation')['response'] as Map)['data'] as Map<String, dynamic>);
      final m = _einmal(_fall(_storno, 'cancel_full_card_refund', channel: 'app'));
      await _kasse(m.client).cancelReceipt(
        originalReceiptId: 'KECK-1-ID-2',
        reason: 'input_error',
        original: original,
        payments: const [
          KeckPaymentInput(method: KeckPaymentMethod.creditCard, amountCents: -700, refundOf: 'p1', provider: CreditCardProvider.sumup),
        ],
      );
      expect(m.log, hasLength(1));
    });
  });

  group('Storno einer Gutschein-Auszahlung (cancel_payout_voucher)', () {
    // Das Geld kommt in die Lade zurueck: genau eine positive Barzahlung ohne refundOf. Alles andere
    // bleibt Rueckzahlung mit negativem Betrag; ob der Beleg eine Auszahlung war, entscheidet der Server.
    const bar = KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: 3000);

    ({Future<CancelReceiptResult> aufruf, List<http.Request> log}) storno(String kanal, List<KeckPaymentInput> payments,
        {KasseneckReceipt? original}) {
      final m = _einmal(_fall(_storno, 'cancel_payout_voucher', channel: kanal));
      final aufruf = kanal == 'app'
          ? _kasse(m.client).cancelReceipt(originalReceiptId: 'KECK-1-ID-9', reason: 'input_error', payments: payments, original: original)
          : _api(m.client).cancelReceipt(
              cashregisterId: 'KECK-1', originalReceiptId: 'KECK-1-ID-9', reason: 'input_error', payments: payments, original: original);
      return (aufruf: aufruf, log: m.log);
    }

    /// Der ausgezahlte Beleg aus dem Vertrag; [ohneAuszahlung] nimmt ihm den Auszahlungseintrag.
    KasseneckReceipt original({bool ohneAuszahlung = false}) {
      final daten =
          jsonDecode(jsonEncode((_fall(_kasseBelege, 'payout_multi_purpose_voucher')['response'] as Map)['data'])) as Map<String, dynamic>;
      if (ohneAuszahlung) (daten['receipt'] as Map)['vouchers'] = <Object>[];
      return KasseneckReceipt.fromJson(daten);
    }

    for (final kanal in ['api', 'app']) {
      test('$kanal: nur die eine positive Barzahlung darf positiv sein', () async {
        for (final zahlungen in [
          const [KeckPaymentInput(method: KeckPaymentMethod.creditCard, amountCents: 3000, provider: CreditCardProvider.custom)],
          const [bar, bar],
          const [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: 3000, refundOf: 'p1')],
        ]) {
          final s = storno(kanal, zahlungen);
          await expectLater(s.aufruf, throwsA(isA<KasseneckValidationError>()), reason: '${zahlungen.length} ${zahlungen.first.method.name}');
          expect(s.log, isEmpty);
        }
      });

      test('$kanal: eine negative Barrueckzahlung ohne refundOf geht unveraendert hinaus', () async {
        final s = storno(kanal, const [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: -100)]);
        await s.aufruf.then<void>((_) {}, onError: (_) {});
        expect(s.log, hasLength(1));
        expect(_params(s.log.single)['payments'], [
          {'method': 'cash', 'amountCents': -100}
        ]);
      });

      test('$kanal: mit Original ohne Auszahlung wird die positive Barzahlung vor dem Senden abgewiesen, mit Auszahlung geht sie hinaus',
          () async {
        final ohne = storno(kanal, const [bar], original: original(ohneAuszahlung: true));
        await expectLater(ohne.aufruf, throwsA(isA<KasseneckValidationError>()));
        expect(ohne.log, isEmpty);
        final mit = storno(kanal, const [bar], original: original());
        await mit.aufruf;
        expect(mit.log, hasLength(1));
        expect(_params(mit.log.single)['payments'], [
          {'method': 'cash', 'amountCents': 3000}
        ]);
      });
    }
  });

  group('Rueckgabe beim Storno (Lager, Issue 85)', () {
    // Teilstorno einer Artikelzeile aus dem Vertrag, je Kanal.
    Future<void> stornieren(
      String channel,
      http.Client client, {
      String? returnDisposition,
      Map<int, String>? itemReturnDispositions,
      List<CancellationItem>? items = const [(index: 0, quantity: 1)],
    }) {
      const zahlung = [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: -79, refundOf: 'p1')];
      return channel == 'app'
          ? _kasse(client).cancelReceipt(
              originalReceiptId: 'KECK-1-ID-3',
              reason: 'customer_cancelled',
              items: items,
              returnDisposition: returnDisposition,
              itemReturnDispositions: itemReturnDispositions,
              payments: zahlung,
            )
          : _api(client).cancelReceipt(
              cashregisterId: 'KECK-1',
              originalReceiptId: 'KECK-1-ID-3',
              reason: 'customer_cancelled',
              items: items,
              returnDisposition: returnDisposition,
              itemReturnDispositions: itemReturnDispositions,
              payments: zahlung,
            );
    }

    for (final channel in ['app', 'api']) {
      final fall = _fall(_storno, 'cancel_partial_items', channel: channel);

      test('$channel: ohne Wahl ist die Nutzlast byte-gleich zur bisherigen', () async {
        expect((fall['params'] as Map)['payments'], [
          {'method': 'cash', 'amountCents': -79, 'refundOf': 'p1'},
        ], reason: 'der Vertragsfall ist der, den dieser Test nachbaut');
        final m = _einmal(fall);
        await stornieren(channel, m.client);
        expect(jsonEncode(_params(m.log.single)), jsonEncode(fall['params']));
        expect(m.log.single.body, isNot(contains('returnDisposition')));
      });

      test('$channel: Vorgabe hinter items, Wahl je Position hinter quantity', () async {
        final m = _einmal(fall);
        await stornieren(channel, m.client, returnDisposition: 'defective', itemReturnDispositions: {0: 'disposed'});
        final erwartet = <String, dynamic>{};
        for (final MapEntry(:key, :value) in (fall['params'] as Map<String, dynamic>).entries) {
          if (key == 'items') {
            erwartet['items'] = [
              {'index': 0, 'quantity': 1, 'returnDisposition': 'disposed'},
            ];
            erwartet['returnDisposition'] = 'defective';
          } else {
            erwartet[key] = value;
          }
        }
        expect(jsonEncode(_params(m.log.single)), jsonEncode(erwartet));
      });

      test('$channel: eine unbekannte Wahl geht nicht hinaus (auch nicht die innere deutsche)', () async {
        final anfragefehler = throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'request'));
        for (final falsch in ['lager', 'broken', '', 'Restock']) {
          final m = _einmal(fall);
          await expectLater(stornieren(channel, m.client, returnDisposition: falsch), anfragefehler, reason: falsch);
          await expectLater(stornieren(channel, m.client, itemReturnDispositions: {0: falsch}), anfragefehler,
              reason: 'je Position: $falsch');
          expect(m.log, isEmpty, reason: falsch);
        }
      });

      test('$channel: eine Wahl je Position braucht die Position in items', () async {
        final anfragefehler = throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'request'));
        final m = _einmal(fall);
        await expectLater(stornieren(channel, m.client, itemReturnDispositions: {5: 'restock'}), anfragefehler);
        await expectLater(stornieren(channel, m.client, items: null, itemReturnDispositions: {0: 'restock'}), anfragefehler);
        expect(m.log, isEmpty);
      });
    }

    test('Liste, Pruefung und Enum am Vertrag', () {
      final vertrag = jsonDecode(File('test/fixtures/vertrag/surface.json').readAsStringSync()) as Map<String, dynamic>;
      expect(returnDispositions, vertrag['pos']['returnDispositions']);
      expect(ReturnDisposition.values.map((d) => d.name), returnDispositions);
      expect(returnDispositions.every(isReturnDisposition), isTrue);
      for (final kein in <Object?>['lager', 'defekt', 'entsorgt', '', null, 1, 'Restock']) {
        expect(isReturnDisposition(kein), isFalse, reason: '$kein');
      }
    });

    test('Stornozeile: originalIndex und returnDisposition gelesen, Unbekanntes faellt weg', () {
      KasseneckItem zeile(Map<String, dynamic> extra) =>
          KasseneckItem.fromJson({'name': 'Kaffee', 'quantity': -1, 'unitPriceCents': 280, 'vatRate': 20, 'articleId': 'a1', ...extra});
      final gut = zeile({'originalIndex': 2, 'returnDisposition': 'defective'});
      expect(gut.originalIndex, 2);
      expect(gut.returnDisposition, 'defective');
      for (final falsch in <Object?>[-1, 1.5, '2', null]) {
        expect(zeile({'originalIndex': falsch}).originalIndex, isNull, reason: '$falsch');
      }
      for (final falsch in <Object?>['defekt', 'kaputt', '', 3, null]) {
        expect(zeile({'returnDisposition': falsch}).returnDisposition, isNull, reason: '$falsch');
      }
      // Der Zwischenspeicher behaelt beides; eine Zeile ohne bleibt schlank.
      final zurueck = KasseneckItem.fromJson(gut.toJson());
      expect([zurueck.originalIndex, zurueck.returnDisposition], [2, 'defective']);
      expect(zeile({}).toJson().keys, ['name', 'quantity', 'unitPriceCents', 'vatRate', 'articleId']);
    });

    test('cancellations[] am Original: returnDisposition je Position gelesen wie npm', () {
      final daten = jsonDecode(jsonEncode((_fall(_kasseBelege, 'get_card_receipt_with_cancellation')['response'] as Map)['data']))
          as Map<String, dynamic>;
      final eintraege = (daten['receipt'] as Map)['cancellations'] as List;
      expect(eintraege, isNotEmpty, reason: 'der Vertragsfall traegt einen Storno-Eintrag');
      (eintraege.first as Map)['items'] = [
        {'index': 0, 'quantity': 1, 'returnDisposition': 'defective'},
        {'index': 1, 'quantity': 1, 'returnDisposition': 'kaputt'},
        {'index': 2, 'quantity': 1},
      ];
      final beleg = KasseneckReceipt.fromJson(daten);
      expect(beleg.cancellations.first['items'], [
        {'index': 0, 'quantity': 1, 'returnDisposition': 'defective'},
        {'index': 1, 'quantity': 1},
        {'index': 2, 'quantity': 1},
      ]);
    });
  });

  group('Belegmail (belegmail.json)', () {
    for (final fall in _mail) {
      final params = fall['params'] as Map<String, dynamic>;
      if (params.containsKey('sprache')) {
        test('${fall['name']}: der alte Parameter sprache geht nie hinaus', () async {
          final m = _einmal(_fall(_mail, 'via_own_mailbox'));
          await _api(m.client).sendReceiptEmail(fullReceiptId: 'voll', to: 'max@example.at', language: 'de');
          expect(_params(m.log.single).containsKey('sprache'), isFalse);
          expect(_params(m.log.single)['language'], 'de');
        });
        continue;
      }
      test('${fall['name']}: Parameter wie im Vertrag, via und Codes englisch', () async {
        final m = _einmal(fall);
        final resp = fall['response'] as Map<String, dynamic>;
        final aufruf = _api(m.client).sendReceiptEmail(
          fullReceiptId: params['fullReceiptId'] as String,
          to: params['to'] as String,
          language: params['language'] as String?,
        );
        if (resp['status'] == 'success') {
          final erg = await aufruf;
          expect(erg.via, (resp['data'] as Map)['via']);
          expect(erg.at, (resp['data'] as Map)['at']);
        } else {
          await expectLater(aufruf, throwsA(isA<KasseneckApiError>().having((e) => e.code, 'code', resp['code'])));
          expect(isReceiptEmailErrorCode(resp['code']), isTrue);
        }
        expect(_params(m.log.single), params);
      });
    }
  });

  test('Belegliste: cancellationStatus englisch, unbekannt bleibt unknown, fehlend bleibt null', () {
    for (final (roh, soll) in [
      ('none', CancellationState.none),
      ('partial', CancellationState.partial),
      ('full', CancellationState.full),
      ('voll', CancellationState.unknown),
      ('refunded', CancellationState.unknown),
    ]) {
      expect(ReceiptSummary.fromJson({'receiptId': 'X', 'cancellationStatus': roh}).cancellationState, soll, reason: roh);
    }
    expect(ReceiptSummary.fromJson({'receiptId': 'X'}).cancellationState, isNull);
    expect(ReceiptSummary.fromJson({'receiptId': 'X', 'stornoStand': 'voll'}).cancellationState, isNull, reason: 'alter Schluessel');
  });

  test('migrateStoredReceiptJson: ein in 9.x gespeicherter Beleg liest sich nach dem Update unveraendert', () {
    final daten = (_fall(_kasseBelege, 'get_zero_receipt')['response'] as Map)['data'] as Map<String, dynamic>;
    final neu = KasseneckReceipt.fromJson(daten);
    // Die Form, die 9.x mit toJson abgelegt hat (0.x-Namen).
    final gespeichert = neu.toJson();
    final layout = gespeichert.remove('layout') as Map<String, dynamic>;
    final alt = <String, dynamic>{
      for (final MapEntry(:key, :value) in gespeichert.entries)
        switch (key) {
          'vatId' => 'uid',
          'taxNumber' => 'taxnr',
          'logo_scale' => 'logo_skala',
          'testCashregister' => 'testKasse',
          'testSignature' => 'testSignatur',
          'headerVersionId' => 'kopfId',
          _ => key,
        }: value,
      'layout': {
        'paperSize': layout['paperSize'],
        'regelwerk': layout['ruleset'],
        'lines': [
          for (final z in (layout['lines'] as List).cast<Map<String, dynamic>>())
            if (z['kind'] == 'banner') {'kind': 'banner', 'text': z['text'], 'ton': z['tone'] == 'warning' ? 'warnung' : 'belegart'} else z,
        ],
      },
    }..remove('registrationInfo');
    alt['pruefangaben'] = {
      'karteRegistriertAm': neu.registrationInfo?.cardRegisteredAt,
      'kasseRegistriertAm': neu.registrationInfo?.cashregisterRegisteredAt,
    };
    final kopie = jsonDecode(jsonEncode(alt)) as Map<String, dynamic>;
    final gelesen = KasseneckReceipt.fromJson(migrateStoredReceiptJson(kopie));
    expect(jsonEncode(kopie), jsonEncode(alt), reason: 'die Eingabe bleibt unberuehrt');
    expect(gelesen.toJson(), neu.toJson());
    // Ohne Migration gingen UID, Test-Kennzeichen und Warnung still verloren.
    final ohne = KasseneckReceipt.fromJson(kopie);
    expect(ohne.vatId, isNull);
    expect(ohne.testCashregister, isFalse);
  });

  test('gespeicherter Gutschein-Beleg (Leistung eingeloest, Auszahlung): Layout bleibt das des Servers (0.38.0), nichts baut es neu', () {
    // Der Server gibt den Beleg seit Paket 0.34.0 roh an das Paket (keine Aufbereitung mehr). Hier wird
    // das Layout nie aus dem gespeicherten Beleg nachgebaut, sondern nur gelesen; das haelt diese Probe fest.
    expect((_json('antworten/kasse-belege.json')['_quelle'] as Map)['backendPackage'], '@kreiseck/kasseneck-api@0.44.0');
    for (final name in ['redeem_service_voucher', 'payout_multi_purpose_voucher']) {
      final daten = (_fall(_kasseBelege, name)['response'] as Map)['data'] as Map<String, dynamic>;
      final gespeichert = jsonDecode(jsonEncode(KasseneckReceipt.fromJson(daten).toJson())) as Map<String, dynamic>;
      final gelesen = KasseneckReceipt.fromJson(migrateStoredReceiptJson(gespeichert));
      expect(jsonEncode(gelesen.layout!.toJson()), jsonEncode(daten['layout']), reason: name);
    }
  });

  test('migrateStoredReceiptJson: Lager-Standort faellt weg, rueckgabe wird returnDisposition (wie npm stored)', () {
    final gespeichert = <String, dynamic>{
      'receiptId': 'KECK-1-ID-9',
      'receiptType': 'cancellation',
      'lagerStandortId': 'auto1',
      'items': [
        {'name': 'Kaffee', 'quantity': -1, 'unitPriceCents': 280, 'vatRate': 20, 'articleId': 'a1', 'originalIndex': 0, 'rueckgabe': 'defekt'},
        {'name': 'Tee', 'quantity': -1, 'unitPriceCents': 250, 'vatRate': 20, 'articleId': 'a2', 'rueckgabe': 'kaputt'},
        {'name': 'Saft', 'quantity': -1, 'unitPriceCents': 300, 'vatRate': 20, 'rueckgabe': 'entsorgt', 'returnDisposition': 'restock'},
      ],
      'cancellations': [
        {
          'at': 1,
          'items': [
            {'index': 0, 'quantity': 1, 'rueckgabe': 'lager'},
            {'index': 1, 'quantity': 1},
          ],
        },
      ],
    };
    final kopie = jsonDecode(jsonEncode(gespeichert)) as Map<String, dynamic>;
    final neu = migrateStoredReceiptJson(kopie);
    expect(jsonEncode(kopie), jsonEncode(gespeichert), reason: 'die Eingabe bleibt unberuehrt, auch tief');
    expect(neu.containsKey('lagerStandortId'), isFalse);
    expect(neu['items'], [
      {'name': 'Kaffee', 'quantity': -1, 'unitPriceCents': 280, 'vatRate': 20, 'articleId': 'a1', 'originalIndex': 0, 'returnDisposition': 'defective'},
      // Ein Wert ausserhalb des Katalogs faellt weg (wie am Rand des Servers).
      {'name': 'Tee', 'quantity': -1, 'unitPriceCents': 250, 'vatRate': 20, 'articleId': 'a2'},
      // Der englische Schluessel gewinnt gegen seinen deutschen Vorgaenger.
      {'name': 'Saft', 'quantity': -1, 'unitPriceCents': 300, 'vatRate': 20, 'returnDisposition': 'restock'},
    ]);
    expect((neu['cancellations'] as List).single['items'], [
      {'index': 0, 'quantity': 1, 'returnDisposition': 'restock'},
      {'index': 1, 'quantity': 1},
    ]);
    // Jeder Wert des Katalogs RUECKGABE wird so uebersetzt wie im Vertrag.
    final katalog = (_vokabular['catalogs'] as Map)['RUECKGABE'] as Map;
    for (final MapEntry(:key, :value) in katalog.entries) {
      final zeile = (migrateStoredReceiptJson({
        'items': [
          {'rueckgabe': key},
        ],
      })['items'] as List).single as Map;
      expect(zeile, {'returnDisposition': value}, reason: '$key');
    }
    // Ohne Lagerfelder bleibt alles, wie es war.
    expect(migrateStoredReceiptJson({'items': [{'name': 'A'}]}), {'items': [{'name': 'A'}]});
  });

  test('migrateStoredReceiptJson: Pfand, Leergut und Zusatz in der gespeicherten Form lesen wie /v3 (Ruling 22)', () {
    final katalog = (_vokabular['catalogs'] as Map).cast<String, dynamic>();
    final position = (katalog['PFAND_POSITION'] as Map).cast<String, String>();
    final kinds = (katalog['PFAND_KIND'] as Map).cast<String, String>();
    final arten = (katalog['PFAND_ART'] as Map).cast<String, String>();
    // Die Goldens des Vertrags in /v3-Form; daraus die gespeicherte Form (deutsche Namen) und zurueck.
    for (final name in ['deposit', 'deposit-return', 'add-ons']) {
      final ein = (jsonDecode(File('test/fixtures/vertrag/receipts/$name.json').readAsStringSync()) as Map<String, dynamic>);
      final v3 = (ein['receipt'] as Map).cast<String, dynamic>();
      final gespeichert = jsonDecode(jsonEncode(v3)) as Map<String, dynamic>;
      for (final p in (gespeichert['items'] as List).cast<Map<String, dynamic>>()) {
        for (final MapEntry(:key, :value) in position.entries) {
          if (p.containsKey(key)) p[value] = p.remove(key);
        }
        if (p.containsKey('addOnOf')) p['zusatzZu'] = p.remove('addOnOf');
        for (final MapEntry(:key, :value) in kinds.entries) {
          if (p['kind'] == value) p['kind'] = key;
        }
        for (final MapEntry(:key, :value) in arten.entries) {
          if (p['pfandArt'] == value) p['pfandArt'] = key;
        }
      }
      if (gespeichert.containsKey('onPremises')) gespeichert['vorOrt'] = gespeichert.remove('onPremises');
      if (gespeichert['sharedReturnPoint'] is Map) {
        final stelle = gespeichert.remove('sharedReturnPoint') as Map;
        gespeichert['pfandStelle'] = {'name': stelle['name'], 'adresse': stelle['address']};
      }
      final kopie = jsonDecode(jsonEncode(gespeichert)) as Map<String, dynamic>;
      final soll = KasseneckReceipt.fromMetadata(v3, const {'company': 'Baeckerei Kornblum'});
      final migriert = migrateStoredReceiptJson(kopie);
      expect(jsonEncode(kopie), jsonEncode(gespeichert), reason: '$name: die Eingabe bleibt unberuehrt');
      final gelesen = KasseneckReceipt.fromMetadata(migriert, const {'company': 'Baeckerei Kornblum'});
      expect(jsonEncode(gelesen.items.map((e) => e.toJson()).toList()), jsonEncode(soll.items.map((e) => e.toJson()).toList()), reason: name);
      expect(gelesen.onPremises, soll.onPremises, reason: name);
      expect(gelesen.sharedReturnPoint?.toJson(), soll.sharedReturnPoint?.toJson(), reason: name);
      // Ohne Migration gingen Pfandart, Verweis und Ruecknahmestelle still verloren.
      final ohne = KasseneckReceipt.fromMetadata(kopie, const {'company': 'Baeckerei Kornblum'});
      if (name == 'deposit') {
        expect(ohne.items[2].isDeposit, isFalse);
        expect(ohne.sharedReturnPoint, isNull);
        expect(gelesen.items[2].isDeposit, isTrue);
        expect(gelesen.items[2].depositKind, 'single_use');
        expect(gelesen.items[2].depositFor, 0);
        expect(gelesen.items[2].perUnit, 25);
        expect(gelesen.items[1].addOnOf, 0);
        expect(gelesen.onPremises, isFalse);
        expect(gelesen.sharedReturnPoint!.address, 'Mühlweg 9, 4600 Wels');
      }
      if (name == 'deposit-return') expect(gelesen.items.every((e) => e.isDepositReturn), isTrue);
    }
    // Jeder Wert der Kataloge wird so uebersetzt wie im Vertrag; ein englischer Schluessel gewinnt.
    for (final MapEntry(:key, :value) in arten.entries) {
      expect((migrateStoredReceiptJson({'items': [{'pfandArt': key}]})['items'] as List).single, {'depositKind': value});
    }
    for (final MapEntry(:key, :value) in kinds.entries) {
      expect((migrateStoredReceiptJson({'items': [{'kind': key}]})['items'] as List).single, {'kind': value});
    }
    expect((migrateStoredReceiptJson({'items': [{'pfandZu': 3, 'depositFor': 1, 'eigen': true}]})['items'] as List).single, {'depositFor': 1, 'ownFilling': true});
    // Schon /v3: bleibt, wie es ist.
    final v3 = {'items': [{'kind': 'deposit', 'depositFor': 0, 'depositKind': 'reusable'}], 'onPremises': true};
    expect(migrateStoredReceiptJson(v3), v3);
  });
}
