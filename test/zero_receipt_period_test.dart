import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/enums/receipt_type.dart';
import 'package:kasseneck_api/models/receipt_layout.dart';
import 'package:kasseneck_api/services/vienna_time.dart';
import 'package:kasseneck_api/src/receipt/aufdruck.dart';

import 'helpers/test_receipts.dart';

/// Monats- und Jahresbeleg nennen den Zeitraum, den sie abschließen, nicht den
/// Tag der Ausstellung. Die Fälle sind der Vertrag mit dem npm-Paket.
void main() {
  final datei = jsonDecode(File('test/fixtures/vertrag/zero-receipt-period-cases.json').readAsStringSync()) as Map<String, dynamic>;
  final faelle = (datei['cases'] as List).cast<Map<String, dynamic>>();

  test('es sind die 13 Fälle aus dem npm-Paket', () => expect(faelle, hasLength(13)));

  for (final f in faelle) {
    test('${f['name']}', () {
      final beleg = buildReceipt(
        receiptType: ReceiptType.zero,
        timeStamp: ViennaTime.parseServerTimeStamp(f['timeStamp'] as String),
      )..zeroKind = f['zeroKind'] as String;
      final zeilen = belegartBlock(beleg);
      expect((zeilen.first as LayoutBannerLine).text, f['title']);
      final unter = zeilen.skip(1).cast<LayoutTextLine>().toList();
      expect([for (final z in unter) z.text], f['lines']);
      expect(unter.every((z) => z.align == LayoutAlign.center), isTrue);
    });
  }
}
