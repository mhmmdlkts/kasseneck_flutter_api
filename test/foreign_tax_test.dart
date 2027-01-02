import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/enums/keck_paper_size.dart';
import 'package:kasseneck_api/enums/stripe_link_mode.dart';
import 'package:kasseneck_api/kasseneck_api.dart';
import 'package:kasseneck_api/models/print_paper.dart';
import 'package:kasseneck_api/pos.dart';
import 'package:kasseneck_api/register.dart';
import 'package:kasseneck_api/src/printing/escpos/escpos.dart' show CapabilityProfile;
import 'package:kasseneck_api/src/receipt/rabattgutschein.dart';
import 'package:kasseneck_api/src/receipt/steuergruppe.dart';
import 'package:kasseneck_api/widgets/keck_receipt_widget.dart';

import 'helpers/test_receipts.dart';

/// Umsatzsteuer anderer Laender am Beleg (Fahrt ueber die Grenze, Server 2027-01), Zwilling von `test/foreign-tax.test.ts`
/// im npm-Paket. Die Rechnungen prueft foreign_tax_rechnung_test.dart gegen Faelle aus dem Backend.
typedef Json = Map<String, dynamic>;

Json _json(String pfad) => jsonDecode(File('test/fixtures/vertrag/$pfad').readAsStringSync()) as Json;

const Json _roh = {
  'receiptId': 'K1-ID-1', 'cashregisterId': 'K1', 'timeStamp': '2027-01-02T10:00:00', 'paymentMethod': 'cash', 'receiptType': 'standard',
  'turnoverCounterAES256ICM': 'U', 'signaturePreviousReceipt': 'V', 'certificateSerialNumber': 'Z', 'sig': 'a.b.c', 'qr': 'QR', 'fullReceiptId': 'F',
};
KasseneckReceipt _beleg(Json mehr) => KasseneckReceipt.fromJson({'receipt': {..._roh, ...mehr}, 'company': 'Reisebus Muster', 'is_small_business': false});
Json _zeile(int cents, num vatRate, [String? land, String? befreiung]) => {
      'name': 'Anteil', 'quantity': 1, 'unitPriceCents': cents, 'vatRate': vatRate, 'kind': 'passenger_transport',
      'vatCountry': ?land, 'vatExemption': ?befreiung,
    };
const List<Json> _de = [{'country': 'DE', 'method': 'registered', 'number': '181/815/08155'}];
List<Json>? _block(KasseneckReceipt r) => r.foreignTax?.map((f) => f.toJson()).toList();

const _goldens = ['foreign-tax-three-countries', 'foreign-tax-three-countries-58', 'foreign-tax-discount-tip', 'foreign-tax-promo-voucher',
  'foreign-tax-small-business', 'foreign-tax-cancellation-partial', 'foreign-tax-without-block'];
KasseneckReceipt _golden(String name) {
  final ein = _json('receipts/$name.json');
  final firma = ein['company'] as Json;
  return KasseneckReceipt.fromMetadata(ein['receipt'], {'company': firma['companyName'], 'is_small_business': firma['isSmallBusiness'] == true});
}

List<Json> _goldenZeilen(String name) => ((_json('expected/$name.lines.json')['lines']) as List).cast<Json>();
List<String> _spalten(Json zeile) => [for (final s in (zeile['columns'] as List).cast<Json>()) s['text'] as String];

/// Steuertabelle des Golden-Bons: `[Satz, MwSt, Netto, Brutto]` je Zeile, ohne Kopf.
List<List<String>> _goldenTabelle(String name) =>
    [for (final z in _goldenZeilen(name)) if (z['kind'] == 'columns' && (z['columns'] as List).length == 4) _spalten(z)].skip(1).toList();

Future<List<String>> _gedruckt(KasseneckReceipt beleg, {KeckPaperSize papier = KeckPaperSize.mm80}) async {
  final paper = PrintPaper(paperSize: papier, profile: CapabilityProfile());
  await paper.setKeckReceipt(beleg);
  return [
    for (final c in paper.myPosPaper.commands)
      switch (c['type']) {
        'doubleText' => '${c['leftValue']} | ${c['rightValue']}',
        'text' => c['value'] as String,
        _ => '',
      },
  ];
}

Future<List<int>> _bytes(KasseneckReceipt beleg, KeckPaperSize papier) async {
  final paper = PrintPaper(paperSize: papier, profile: CapabilityProfile());
  await paper.setKeckReceipt(beleg);
  return [for (final b in paper.bytes) ...b];
}

List<List<String>> _tabelle(List<String> zeilen) {
  final kopf = zeilen.indexWhere((z) => z.startsWith('MwSt%'));
  return [
    for (final z in zeilen.skip(kopf + 1).takeWhile((z) => z.contains('%')))
      if (RegExp(r'^(.+?)\s+(\S+)\s+(\S+)\s+(\S+)$').firstMatch(z) case final m?) [m[1]!, m[2]!, m[3]!, m[4]!],
  ];
}

Future<List<String>> _texte(WidgetTester tester, KasseneckReceipt beleg) async {
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: KeckReceiptWidget(receipt: beleg)))));
  return tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').toList();
}

http.Response _antwort(Object? data) => http.Response.bytes(utf8.encode(jsonEncode({'status': 'success', 'data': data})), 200,
    headers: {'content-type': 'application/json', 'kasseneck-api-version': 'v3'});
({KasseneckApi api, List<Json> gesendet}) _api(Object? data) {
  final gesendet = <Json>[];
  final api = KasseneckApi(
    apiKey: 'kr_test_x',
    cashregisterToken: base64Encode(utf8.encode('KASSE1:secret')),
    httpClient: MockClient((r) async {
      gesendet.add((jsonDecode(r.body) as Json)['params'] as Json);
      return _antwort(data);
    }),
  );
  return (api: api, gesendet: gesendet);
}

final Json _verkauf = (_json('v3/antworten/belege.json')['cases'] as List).cast<Json>().firstWhere((f) => f['name'] == 'sale_with_foreign_tax');
final Json _verkaufDaten = (_verkauf['response'] as Json)['data'] as Json;
KasseneckItem _ausParams(Json p) => KasseneckItem.passengerTransport(
    name: p['name'] as String, quantity: p['quantity'] as int, priceCents: p['unitPriceCents'] as int, vatRate: p['vatRate'] as num, vatCountry: p['vatCountry'] as String?);
List<KeckPaymentInput> _bar(int cents) => [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: cents)];

/// Die Hinweise stehen in ihrer Reihenfolge da; ohne Auslandszeile keiner.
Matcher _hinweise(KasseneckReceipt beleg) {
  final soll = foreignTaxNotices(beleg);
  return soll.isEmpty ? isNot(contains(startsWith('Streckenanteil'))) : containsAllInOrder(soll);
}

void main() {
  group('Gemeinsame Prueffaelle (stored/foreign-tax-cases.json)', () {
    for (final fall in (_json('stored/foreign-tax-cases.json')['cases'] as List).cast<Json>()) {
      test(fall['name'] as String, () async {
        // Die Faelle stehen in der Form des Servers; migrateStoredReceiptJson uebersetzt sie wie der Rand.
        final r = KasseneckReceipt.fromJson({
          'receipt': migrateStoredReceiptJson({..._roh, 'items': fall['items'], 'vouchers': fall['vouchers'], 'steuerAusland': ?fall['steuerAusland']}),
        });
        if ((fall['items'] as List).cast<Json>().any((p) => p['quantity'] is! int)) {
          // Eine gelesene Position fuehrt hier nur ganze Mengen und sagt es (`lossyRead`); Bruchmengen prueft der Zahlbetrag.
          expect(r.items.map((p) => p.lossyRead), contains(isNotNull));
          return;
        }
        expect(r.items.every((p) => p.lossyRead == null), isTrue);
        final rabatt = rabattwirkung(r.items, r.vouchers, storno: false);
        final gruppen = <SteuerGruppe, int>{};
        for (final p in r.items) {
          gruppen[steuerGruppe(p)] = (gruppen[steuerGruppe(p)] ?? 0) + p.totalCents;
        }
        rabatt.jeSatz.forEach((g, cents) => gruppen[g] = gruppen[g]! - cents);
        final zeilen = (fall['rows'] as List).cast<Json>();
        expect(gruppen, {
          for (final z in zeilen)
            (land: z['country'] == 'AT' ? null : z['country'] as String, satzBp: z['rateBp'] as int, befreiung: z['exemption'] as String?): z['grossCents'],
        });
        // Im Feld „Null“ liegen AT 0 % und alle Auslandszeilen.
        expect(gruppen.entries.where((e) => imFeldNull(e.key)).fold(0, (s, e) => s + e.value), fall['zeroCents']);
        String text(Object? cents) => formatCents(cents as int);
        expect(_tabelle(await _gedruckt(r)).map((z) => z[3]).toList()..sort(), zeilen.map((z) => text(z['grossCents'])).toList()..sort());
      });
    }
  });

  test('Nur der Block am Beleg macht die Position zur Auslandszeile', () {
    expect(KasseneckItem.fromJson(_zeile(100, 19, 'DE')).isForeignTax, isFalse);
    final ohne = _beleg({'items': [_zeile(100, 19, 'DE')]});
    expect((ohne.foreignTax, ohne.items.single.vatCountry, ohne.items.single.vat, ohne.items.single.foreignVatRate), (null, null, VatRate.vat19, null));
    final falsch = _beleg({'items': [_zeile(100, 19, 'DE')], 'foreignTax': [{'country': 'CH', 'method': 'registered'}]});
    expect((falsch.items.single.isForeignTax, falsch.items.single.vat), (false, VatRate.vat19));
    final mit = _beleg({
      'items': [_zeile(100, 7, 'DE'), _zeile(100, 0, 'IT', 'international_transport'), _zeile(100, 8.1, 'DE')],
      'foreignTax': [{'country': 'IT', 'method': 'neu'}, ..._de, {'country': 'AT', 'method': 'oss'}, {'country': 'xx'}, null, {'country': 'DE', 'method': 'oss'}],
    });
    expect(_block(mit), [..._de, {'country': 'IT', 'method': 'unknown'}]);
    expect(mit.items.map(steuerGruppe), [
      (land: 'DE', satzBp: 700, befreiung: null),
      (land: 'IT', satzBp: 0, befreiung: 'international_transport'),
      (land: 'DE', satzBp: 810, befreiung: null),
    ]);
    // Signiert liegt die Zeile im Feld „Null“: das sagt `vat`; den Satz des Landes sagt appliedVatRate. Gelesen ist sie ganz.
    expect(mit.items.map((p) => (p.vat, p.appliedVatRate, p.lossyRead)), [(VatRate.vat0, 7, null), (VatRate.vat0, 0, null), (VatRate.vat0, 8.1, null)]);
    expect(mit.vatCategories, [VatRate.vat0]);
    // Ein unlesbarer Satz an einer Auslandszeile wird gemeldet, nie still zu 0 %.
    expect(_beleg({'items': [{..._zeile(100, 7, 'DE'), 'vatRate': 'x'}], 'foreignTax': _de}).items.single.lossyRead, isNotNull);
  });

  test('Rundreise: gelesen und geschrieben dieselben Felder; ohne Auslandszeile kein Feld', () {
    final beleg = _beleg({'items': [_zeile(100, 7, 'DE'), _zeile(100, 10)], 'foreignTax': _de});
    final json = (jsonDecode(jsonEncode(beleg.toJson())) as Json)['receipt'] as Json;
    expect(json['foreignTax'], _de);
    expect([for (final i in (json['items'] as List).cast<Json>()) (i['vatRate'], i['kind'], i['vatCountry'])],
        [(7, 'passenger_transport', 'DE'), (10, 'passenger_transport', null)]);
    final wieder = KasseneckReceipt.fromJson(jsonDecode(jsonEncode(beleg.toJson())) as Json);
    expect(jsonEncode(wieder.toJson()), jsonEncode(beleg.toJson()));
    expect(((_beleg({'items': [_zeile(100, 10)]}).toJson())['receipt'] as Map).containsKey('foreignTax'), isFalse);
    // Negieren und Stornieren verlieren das Land nicht.
    final minus = beleg.items.first.negative;
    expect((minus.vatCountry, minus.appliedVatRate, minus.priceCents), ('DE', 7, -100));
  });

  test('Senden: Land, Satz und Befreiung gehen hinaus, wie sie angegeben sind; Oesterreich bleibt, wie es war', () {
    const felder = {'name': 'Anteil', 'quantity': 1, 'unitPriceCents': 100};
    Json senden(num satz, [String? land, String? befreiung]) =>
        KasseneckItem.passengerTransport(name: 'Anteil', priceCents: 100, vatRate: satz, vatCountry: land, vatExemption: befreiung).toJson();
    expect(senden(19, 'DE'), {...felder, 'vatRate': 19, 'kind': 'passenger_transport', 'vatCountry': 'DE'});
    expect(senden(0, 'IT', 'international_transport'),
        {...felder, 'vatRate': 0, 'kind': 'passenger_transport', 'vatCountry': 'IT', 'vatExemption': 'international_transport'});
    expect(senden(10, 'AT'), {...felder, 'vatRate': 10, 'kind': 'passenger_transport', 'vatCountry': 'AT'});
    expect(senden(10), {...felder, 'vatRate': 10, 'kind': 'passenger_transport'});
    expect(KasseneckItem(name: 'Anteil', quantity: 1, vat: VatRate.vat10, priceCents: 100).toJson(), {...felder, 'vatRate': 10});
    // In Oesterreich gibt es nur die Saetze aus VatRate.
    expect(() => senden(8.1), throwsArgumentError);
    expect(() => senden(22, 'AT'), throwsArgumentError);
  });

  group('Hinweise', () {
    List<String> nur(List<Json> items, [Object? foreignTax]) => foreignTaxNotices(_beleg({'items': items, 'foreignTax': ?foreignTax}));
    test('Weg nur bei Steuer, Nummer immer bei Registrierung, unbekanntes Land mit Kennzeichen', () {
      expect(nur([_zeile(100, 10)]), isEmpty);
      expect(nur([_zeile(100, 0, 'CH', 'international_transport')], [{'country': 'CH', 'method': 'registered', 'number': 'CHE-123.456.788'}]), [
        'Streckenanteil Schweiz: in Österreich nicht steuerbar (§ 3a Abs. 10 UStG 1994).',
        'Steuernummer Schweiz: CHE-123.456.788',
        'In der Schweiz steuerbefreit: internationaler Busverkehr (Art. 43 Abs. 1 MWSTV).',
      ]);
      expect(nur([_zeile(100, 25, 'HR')], [{'country': 'HR', 'method': 'registered', 'number': 'HR1'}]),
          ['Streckenanteil HR: in Österreich nicht steuerbar (§ 3a Abs. 10 UStG 1994).', 'Steuernummer HR: HR1']);
    });

    test('je Land, Weg, Nummer und Befreiung wortgleich mit dem npm-Paket', () {
      final faelle = ((jsonDecode(File('test/fixtures/zeichensatz/foreign-tax-notices.json').readAsStringSync()) as Json)['cases'] as List).cast<Json>();
      expect(faelle, hasLength(greaterThan(270)));
      expect([
        for (final f in faelle)
          if (nur([for (final p in (f['items'] as List).cast<Json>()) {'name': 'P', 'quantity': 1, 'unitPriceCents': 100, 'vatRate': 0, ...p}], f['foreignTax'])
              case final ist when !equals(f['notices']).matches(ist, {}))
            '${f['foreignTax']}: $ist statt ${f['notices']}',
      ], isEmpty);
    });

    for (final name in _goldens) {
      test('$name: wortgleich und in derselben Reihenfolge wie am Golden-Bon', () {
        final texte = [for (final z in _goldenZeilen(name)) if (z['kind'] == 'text') z['text'] as String];
        final ist = foreignTaxNotices(_golden(name));
        final start = texte.indexWhere((t) => t.startsWith('Streckenanteil'));
        expect(ist.isEmpty, start < 0);
        if (start >= 0) expect(texte.skip(start).take(ist.length), ist);
      });
    }
  });

  group('Bon ohne Zeilenmodell', () {
    for (final name in _goldens) {
      test('$name: Steuertabelle am Papier wie am Golden-Bon, Hinweise stehen da', () async {
        final beleg = _golden(name);
        for (final papier in [KeckPaperSize.mm80, KeckPaperSize.mm58]) {
          final t = await _gedruckt(beleg, papier: papier);
          expect(_tabelle(t), _goldenTabelle(name), reason: '$papier');
          // Auch im Bytestrom des Druckers: jeder Satz steht ganz da, nicht abgeschnitten.
          final bytes = latin1.decode(await _bytes(beleg, papier));
          for (final z in _goldenTabelle(name)) {
            expect(bytes, contains(z[0]), reason: '$papier');
            expect(bytes, contains(z[3]), reason: '$papier');
          }
          expect(t, _hinweise(beleg));
        }
      });

      testWidgets('$name: dieselben Saetze und Betraege am Bildschirm', (tester) async {
        final beleg = _golden(name);
        final t = await _texte(tester, beleg);
        expect(t, containsAllInOrder([for (final z in _goldenTabelle(name)) z[0]]));
        expect(t, containsAll([for (final z in _goldenTabelle(name)) ...z.skip(1)]));
        expect(t, _hinweise(beleg));
      });
    }

    Json trinkgeld(int cents, num vatRate, [Json mehr = const {}]) =>
        {'name': 'Trinkgeld', 'quantity': 1, 'unitPriceCents': cents, 'vatRate': vatRate, 'kind': 'tip', 'paymentMethod': 'cash', 'recipient': null, ...mehr};
    test('Trinkgeld des Personals ist in keinem Land Umsatz: „0%“ ohne Land, das des Inhabers folgt der Fahrt', () async {
      Future<List<String>> druck(List<Json> items) => _gedruckt(_beleg({'items': items, 'foreignTax': _de}));
      Future<List<String>> saetze(List<Json> items) async => [for (final z in _tabelle(await druck(items))) z[0]];
      Future<String> zeile(List<Json> items) async => (await druck(items)).firstWhere((z) => z.contains('Trinkgeld')).split(' | ').last;
      final nurPersonal = [_zeile(11900, 19, 'DE'), _zeile(11000, 10), trinkgeld(500, 0)];
      expect(await saetze(nurPersonal), ['DE 19%', 'AT 10%', '0%']);
      expect(await zeile(nurPersonal), '5,00 0%');
      // Daneben oesterreichischer Umsatz zu 0 %: eine Zeile, und sie nennt das Land, gleich in welcher Reihenfolge.
      expect(await saetze([_zeile(11900, 19, 'DE'), trinkgeld(500, 0), _zeile(1000, 0)]), ['DE 19%', 'AT 0%']);
      expect(await saetze([_zeile(11900, 19, 'DE'), _zeile(1000, 0), trinkgeld(500, 0)]), ['DE 19%', 'AT 0%']);
      const inhaber = {'recipient': {'registerUserId': 'i', 'name': 'Mirela', 'owner': true}};
      expect(await zeile([_zeile(11900, 19, 'DE'), trinkgeld(119, 19, {...inhaber, 'vatCountry': 'DE'})]), '1,19 DE 19%');
      expect(await zeile([_zeile(11900, 19, 'DE'), _zeile(1000, 0), trinkgeld(100, 0, inhaber)]), '1,00 AT 0%');
    });

    test('ohne Auslandszeile bleibt der Kategoriebuchstabe', () async {
      final t = await _gedruckt(_beleg({'items': [_zeile(11000, 10), _zeile(1000, 20)]}));
      expect(t.any((z) => z.endsWith('110,00 B')), isTrue);
      expect([for (final z in _tabelle(t)) z[0]], ['B 10%', 'A 20%']);
      expect(t.join(), isNot(contains('AT 10%')));
    });

    test('ein verkaufter Wertgutschein neben einer Auslandsfahrt liegt in Oesterreich zu 0 %', () async {
      final beleg = buildReceipt(
        items: [KasseneckItem.passengerTransport(name: 'Anteil', priceCents: 11900, vatRate: 19, vatCountry: 'DE')],
        vouchers: [...?cartB().vouchers?.take(1)],
      )..foreignTax = const [ForeignTax(country: 'DE', method: 'oss')];
      final t = await _gedruckt(beleg);
      expect([for (final z in _tabelle(t)) (z[0], z[3])], [('DE 19%', '119,00'), ('AT 0%', '10,00')]);
      expect(t.any((z) => z.endsWith('10,00 AT 0%')), isTrue);
    });

    test('Nacherfasst mit deutscher Steuer: auch beim Kleinunternehmer ein Duplikat fuer die USt', () async {
      Future<List<String>> klein(Json zeile) => _gedruckt(_beleg({
            'items': [zeile], 'foreignTax': _de, 'manualReceipt': {'type': 'single', 'reason': 'power_outage', 'number': '12', 'date': '2027-01-02'},
          })..isSmallBusiness = true);
      expect(await klein(_zeile(100, 19, 'DE')), contains('USt: Duplikat des Handbelegs'));
      expect(await klein(_zeile(100, 0)), isNot(contains('USt: Duplikat des Handbelegs')));
    });
  });

  test('Gespeicherter Beleg: jeder Weg uebersetzt, derselbe Beleg wie aus der Antwort von /v3', () {
    final stored = {
      ..._roh,
      'items': [
        {..._zeile(100, 19), 'steuerLand': 'DE'},
        {..._zeile(50, 0), 'steuerLand': 'IT', 'befreiung': 'international_transport'},
      ],
      'steuerAusland': {
        'SI': {'weg': 'kleinunternehmer'}, 'IT': {'weg': 'befreit'}, 'DE': {'weg': 'registriert', 'nummer': '181/815/08155'}, 'CZ': {'weg': 'oss'}, 'CH': {'weg': 'neu'},
      },
    };
    final kopie = jsonEncode(stored);
    final innen = KasseneckReceipt.fromJson({'receipt': migrateStoredReceiptJson(stored)});
    expect(_block(innen), [
      {'country': 'CH', 'method': 'unknown'}, {'country': 'CZ', 'method': 'oss'}, ..._de, {'country': 'IT', 'method': 'exempt'}, {'country': 'SI', 'method': 'small_business'},
    ]);
    final aussen = KasseneckReceipt.fromJson({
      'receipt': {..._roh, 'items': [_zeile(100, 19, 'DE'), _zeile(50, 0, 'IT', 'international_transport')], 'foreignTax': _block(innen)},
    });
    expect(jsonEncode(innen.toJson()), jsonEncode(aussen.toJson()));
    expect(jsonEncode(stored), kopie, reason: 'die Eingabe bleibt unberuehrt');
  });

  group('Aufrufe', () {
    test('sellReceipt: Land steht in der Anfrage, Hinweise und Block in der Antwort', () async {
      final items = [for (final p in (_verkauf['params']['items'] as List).cast<Json>()) _ausParams(p)];
      final a = _api(_verkaufDaten);
      final r = (await a.api.sellReceipt(items: items, payments: _bar(26000)))!;
      expect(a.gesendet.single['items'], _verkauf['params']['items']);
      expect([for (final n in r.notices) {'code': n.code, 'message': n.message}], _verkaufDaten['notices']);
      expect(receiptNoticeCodes, contains(r.notices.single.code));
      expect(_block(r), (_verkaufDaten['receipt'] as Json)['foreignTax']);
      // Nur an der ersten Antwort, nie gespeichert; eine kaputte Liste kostet nie den Beleg.
      expect(jsonEncode(r.toJson()), isNot(contains('notices')));
      for (final notices in <Object?>[null, [], 'x', [null, {'code': 5}]]) {
        expect((await _api({..._verkaufDaten, 'notices': notices}).api.sellReceipt(items: items, payments: _bar(26000)))!.notices, isEmpty);
      }
    });

    test('Saetze, die es in Oesterreich nicht gibt, gehen an beiden Verkaufswegen mit Land und Zahl hinaus', () async {
      for (final (satz, land) in [(8.1, 'CH'), (22, 'IT'), (27, 'HU'), (9.5, 'SI'), (21, 'CZ'), (23, 'SK')]) {
        final items = [KasseneckItem.passengerTransport(name: 'Anteil', priceCents: 1000, vatRate: satz, vatCountry: land)];
        final a = _api(_verkaufDaten);
        await a.api.sellReceipt(items: items, payments: _bar(1000));
        final kasse = <Json>[];
        await RegisterReceiptClient(RegisterTransport(
          idToken: () async => 'eyJ-ID', sessionId: () async => 'sess-1', cashregisterId: 'KASSE1',
          httpClient: MockClient((r) async {
            kasse.add((jsonDecode(r.body) as Json)['params'] as Json);
            return _antwort(_verkaufDaten);
          }),
        )).sell(items: items, payments: _bar(1000));
        for (final gesendet in [a.gesendet.single, kasse.single]) {
          final zeile = (gesendet['items'] as List).single as Json;
          expect((zeile['vatRate'], zeile['vatCountry'], zeile['kind'], zeile['unitPriceCents']), (satz, land, 'passenger_transport', 1000), reason: '$land $satz');
        }
      }
    });

    test('ein Satz ohne Land geht nie hinaus: er wuerde still zum oesterreichischen', () async {
      for (final item in [
        KasseneckItem(name: 'Anteil', quantity: 1, vat: VatRate.vat0, priceCents: 1000, kind: 'passenger_transport', foreignVatRate: 22),
        KasseneckItem(name: 'Anteil', quantity: 1, vat: VatRate.vat0, priceCents: 1000, kind: 'passenger_transport', foreignVatRate: 22, vatCountry: 'AT'),
        KasseneckItem(name: 'Anteil', quantity: 1, vat: VatRate.vat0, priceCents: 1000, kind: 'passenger_transport', foreignVatRate: -1, vatCountry: 'IT'),
        KasseneckItem(name: 'Anteil', quantity: 1, vat: VatRate.vat0, priceCents: 1000, kind: 'passenger_transport', foreignVatRate: double.nan, vatCountry: 'IT'),
      ]) {
        final a = _api(_verkaufDaten);
        await expectLater(a.api.sellReceipt(items: [item], payments: _bar(1000)), throwsA(isA<KasseneckValidationError>()));
        expect(a.gesendet, isEmpty);
      }
    });

    test('Zahlungslink: eine Fahrt mit der Steuer eines anderen Landes geht nie hinaus', () async {
      final a = _api(const {});
      await expectLater(
          a.api.createStripeLink(
              items: [KasseneckItem.passengerTransport(name: 'Anteil', priceCents: 100, vatRate: 19, vatCountry: 'DE')],
              createReceiptAfterPayment: false, mode: StripeLinkMode.payment),
          throwsA(isA<KasseneckValidationError>()));
      expect(a.gesendet, isEmpty);
    });

    test('listReceipts: Umsatz je Land in der Tagessumme, Block an der Zeile', () async {
      const zeile = {
        'receiptId': 'K1-ID-1', 'receiptType': 'standard', 'timeStamp': '2027-01-02T10:00:00', 'totalCents': 100, 'cancellationStatus': 'none',
        'grossByRateCents': {'standard': 0, 'reduced1': 0, 'reduced2': 0, 'zero': 100, 'special': 0},
      };
      const tag = {
        'date': '2027-01-02', 'receiptCount': 2, 'revenueCents': 300, 'revenueByRate': [{'rateBp': 1000, 'grossCents': 100}],
        'foreignRevenue': [
          {'country': 'DE', 'method': 'registered', 'rateBp': 1900, 'grossCents': 150},
          {'country': 'IT', 'method': 'neu', 'rateBp': 0, 'vatExemption': 'international_transport', 'grossCents': 50},
        ],
      };
      Future<ReceiptListPage<ReceiptListEntry>> seite(Json daySummary) =>
          _api({'receipts': [{...zeile, 'foreignTax': _de}, zeile], 'hasMore': false, 'nextCursor': null, 'daySummary': daySummary}).api.listReceipts(date: '2027-01-02');
      final mit = await seite(tag);
      expect([for (final z in mit.daySummary!.foreignRevenue) (z.country, z.method, z.rateBp, z.vatExemption, z.grossCents)],
          [('DE', 'registered', 1900, null, 150), ('IT', 'unknown', 0, 'international_transport', 50)]);
      expect([for (final r in mit.receipts) r.foreignTax?.single.country], ['DE', null]);
      expect((await seite({...tag}..remove('foreignRevenue'))).daySummary!.foreignRevenue, isEmpty);
      await expectLater(seite({...tag, 'foreignRevenue': [{'country': 'DE', 'method': 'oss', 'rateBp': 1900}]}), throwsA(isA<KasseneckValidationError>()));
    });

    test('Parken: eine Fahrt ins Ausland geht mit Land, Satz und Befreiung hin und zurueck', () {
      const korb = ParkedCartContent(items: [
        ParkedCartItem(name: 'Anteil', quantity: 1, unitPriceCents: 2000, vatRate: 8.1, isPassengerTransport: true, vatCountry: 'CH'),
        ParkedCartItem(name: 'Anteil', quantity: 1, unitPriceCents: 1000, vatRate: 0, isPassengerTransport: true, vatCountry: 'IT', vatExemption: 'international_transport'),
      ]);
      final zurueck = ParkedCartContent.fromStored(jsonDecode(jsonEncode(korb.toJson())))!;
      expect([for (final p in zurueck.items) (p.vatRate, p.isPassengerTransport, p.vatCountry, p.vatExemption)],
          [(8.1, true, 'CH', null), (0, true, 'IT', 'international_transport')]);
      expect(zurueck.toJson(), korb.toJson());
      expect(const ParkedCartItem(name: 'Rosen', quantity: 1, unitPriceCents: 1200, vatRate: 13).toJson().keys,
          isNot(anyOf(contains('vatCountry'), contains('kind'))));
    });
  });

  test('ReceiptDueLine.of: Satz und Land der Position', () {
    final z = ReceiptDueLine.of(KasseneckItem.passengerTransport(name: 'Anteil', priceCents: 100, vatRate: 8.1, vatCountry: 'CH'));
    expect((z.vatRate, z.vatCountry, z.vatExemption), (8.1, 'CH', null));
  });
}
