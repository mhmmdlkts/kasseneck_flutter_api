import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/enums/keck_paper_size.dart';
import 'package:kasseneck_api/enums/receipt_type.dart';
import 'package:kasseneck_api/models/kasseneck_receipt.dart';
import 'package:kasseneck_api/services/printer_service.dart';
import 'package:kasseneck_api/widgets/keck_receipt_widget.dart';

import 'helpers/test_receipts.dart';

/// Geschaeftsname (Fantasiename) am Beleg, Zwilling von `ReceiptCompany.tradeName`
/// (npm 1.46.0, Backend-Spec 2026-12-04-beleg-geschaeftsname): steht fett ueber
/// dem rechtlichen Namen; nie auf Nullbelegen; gleich dem Firmennamen nur einmal.
KasseneckReceipt _beleg({String? tradeName, ReceiptType receiptType = ReceiptType.standard}) =>
    buildReceipt(receiptType: receiptType)
      ..companyName = 'Mirela Weinzierl'
      ..tradeName = tradeName;

Future<String> _gedruckt(KasseneckReceipt receipt) async {
  final paper = await KeckPrinterService.getPaperFromReceipt(receipt, KeckPaperSize.mm80);
  return latin1.decode(paper.bytes.expand((b) => b).toList(), allowInvalid: true);
}

/// Ob [text] im ESC/POS-Strom fett steht: der letzte Fett-Schalter (ESC E n) davor ist an.
bool _fett(String bytes, String text) {
  final i = bytes.indexOf(text);
  expect(i, greaterThanOrEqualTo(0), reason: '$text nicht gedruckt');
  final schalter = bytes.substring(0, i).lastIndexOf('\x1bE');
  return schalter >= 0 && bytes.codeUnitAt(schalter + 2) == 1;
}

void main() {
  group('Leser und Metadaten', () {
    test('fromJson liest trade_name; leer oder fehlend ergibt null', () {
      Map<String, dynamic> data(Object? tn) => {
            'receipt': buildReceipt().toReceiptJson(),
            'company': 'Mirela Weinzierl',
            'trade_name': ?tn,
          };
      expect(KasseneckReceipt.fromJson(data('Massage am Bach')).tradeName, 'Massage am Bach');
      expect(KasseneckReceipt.fromJson(data('')).tradeName, isNull);
      expect(KasseneckReceipt.fromJson(data(null)).tradeName, isNull);
    });

    test('toMetadataJson nennt trade_name nur, wenn gesetzt; fromMetadata liest ihn zurueck', () {
      expect(_beleg().toMetadataJson().containsKey('trade_name'), isFalse);
      final mit = _beleg(tradeName: 'Massage am Bach').toMetadataJson();
      expect(mit['trade_name'], 'Massage am Bach');
      expect(KasseneckReceipt.fromMetadata(buildReceipt().toReceiptJson(), mit).tradeName, 'Massage am Bach');
    });
  });

  group('Kopf-Regel', () {
    test('Geschaeftsname fuer den Kopf; gleich dem Firmennamen oder Nullbeleg: keiner', () {
      expect(_beleg(tradeName: 'Massage am Bach').tradeNameForHeader, 'Massage am Bach');
      expect(_beleg(tradeName: '  mirela   WEINZIERL ').tradeNameForHeader, isNull);
      expect(_beleg().tradeNameForHeader, isNull);
      expect(_beleg(tradeName: 'Massage am Bach', receiptType: ReceiptType.zero).tradeNameForHeader, isNull);
      expect(_beleg(tradeName: 'Massage am Bach', receiptType: ReceiptType.start).tradeNameForHeader, isNull);
    });
  });

  group('Rueckfall-Druck ohne Server-Layout (setKeckReceipt)', () {
    test('Geschaeftsname steht vor dem Firmennamen', () async {
      final bytes = await _gedruckt(_beleg(tradeName: 'Massage am Bach'));
      final gn = bytes.indexOf('Massage am Bach');
      expect(gn, greaterThanOrEqualTo(0));
      expect(gn, lessThan(bytes.indexOf('Mirela Weinzierl')));
    });

    test('Nullbeleg ohne Geschaeftsnamen', () async {
      final bytes = await _gedruckt(_beleg(tradeName: 'Massage am Bach', receiptType: ReceiptType.zero));
      expect(bytes.contains('Massage am Bach'), isFalse);
      expect(bytes.contains('Mirela Weinzierl'), isTrue);
    });

    test('Geschaeftsname fett, der Firmenname darunter normal; ohne Geschaeftsnamen bleibt der Firmenname fett', () async {
      final mit = await _gedruckt(_beleg(tradeName: 'Massage am Bach'));
      expect(_fett(mit, 'Massage am Bach'), isTrue);
      expect(_fett(mit, 'Mirela Weinzierl'), isFalse);
      final ohne = await _gedruckt(_beleg());
      expect(_fett(ohne, 'Mirela Weinzierl'), isTrue);
    });

    test('gleich dem Firmennamen: der Name steht nur einmal, fett wie ohne Geschaeftsnamen', () async {
      final bytes = await _gedruckt(_beleg(tradeName: '  mirela   WEINZIERL '));
      expect(RegExp('Mirela Weinzierl', caseSensitive: false).allMatches(bytes).length, 1);
      expect(_fett(bytes, 'Mirela Weinzierl'), isTrue);
    });
  });

  group('Ersatz-Bon (KeckReceiptWidget ohne Server-Layout)', () {
    Future<List<String>> texte(WidgetTester tester, KasseneckReceipt r) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: KeckReceiptWidget(receipt: r)))));
      return tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').toList();
    }

    testWidgets('Geschaeftsname vor dem Firmennamen', (tester) async {
      final t = await texte(tester, _beleg(tradeName: 'Massage am Bach'));
      expect(t.indexOf('Massage am Bach'), greaterThanOrEqualTo(0));
      expect(t.indexOf('Massage am Bach'), lessThan(t.indexOf('Mirela Weinzierl')));
    });

    testWidgets('ohne Geschaeftsnamen wie bisher', (tester) async {
      final t = await texte(tester, _beleg());
      expect(t.contains('Massage am Bach'), isFalse);
      expect(t.contains('Mirela Weinzierl'), isTrue);
    });

    testWidgets('Geschaeftsname fett, der Firmenname normal', (tester) async {
      await texte(tester, _beleg(tradeName: 'Massage am Bach'));
      expect(tester.widget<Text>(find.text('Massage am Bach')).style?.fontWeight, FontWeight.bold);
      expect(tester.widget<Text>(find.text('Mirela Weinzierl')).style?.fontWeight, isNot(FontWeight.bold));
    });

    testWidgets('Nullbeleg und gleich dem Firmennamen: kein Geschaeftsname', (tester) async {
      final nullbeleg = await texte(tester, _beleg(tradeName: 'Massage am Bach', receiptType: ReceiptType.zero));
      expect(nullbeleg.contains('Massage am Bach'), isFalse);
      final gleich = await texte(tester, _beleg(tradeName: '  mirela   WEINZIERL '));
      expect(gleich.where((s) => s.toLowerCase().contains('weinzierl')).length, 1);
    });
  });
}
