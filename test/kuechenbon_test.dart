import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/enums/keck_paper_size.dart';
import 'package:kasseneck_api/models/print_paper.dart';
import 'package:kasseneck_api/models/receipt_grid.dart';
import 'package:kasseneck_api/models/receipt_layout.dart';
import 'package:kasseneck_api/models/receipt_sheet.dart';
import 'package:kasseneck_api/pos.dart';
import 'package:kasseneck_api/src/printing/escpos/capability_profile.dart';
import 'package:kasseneck_api/src/kasse/bestellungen.dart' show kuechenbonLesen;

/// Kuechenbon der Lieferplattformen: `kitchen-slip-cases.json` haelt Eingabe
/// und Papier (32/48 Zeichen), Zwilling von `kuechenbon-layout.test.ts`.

final _faelle = ((jsonDecode(File('test/fixtures/vertrag/kitchen-slip-cases.json').readAsStringSync()) as Map)['cases'] as List)
    .cast<Map<String, dynamic>>();

KitchenSlip _slip(String name, [Map<String, dynamic> mehr = const {}]) => kuechenbonLesen('Fall', {
      'granted': true,
      'slip': {..._faelle.singleWhere((f) => f['name'] == name)['slip'] as Map<String, dynamic>, ...mehr},
    })!;

List<String> _zeilen(KitchenSlip s, int n) =>
    [for (final z in ReceiptGrid.render(kitchenSlipLayout(s), charsPerLine: n).lines) z.text.trimRight()];

List<SheetLine> _grosse(KitchenSlip s) =>
    receiptSheet(kitchenSlipLayout(s)).blocks.whereType<SheetLine>().where((b) => b.doubleSizeLead != null).toList();

int _stelle(List<int> bytes, List<int> teil, [int ab = 0]) {
  for (var i = ab; i <= bytes.length - teil.length; i++) {
    if (List.generate(teil.length, (k) => bytes[i + k] == teil[k]).every((x) => x)) return i;
  }
  return -1;
}

void main() {
  for (final f in _faelle) {
    test('${f['name']}: 32 und 48 Zeichen wie aufgenommen', () {
      final s = _slip(f['name'] as String);
      expect(_zeilen(s, 32), f['grid32']);
      expect(_zeilen(s, 48), f['grid48']);
    });
  }

  test('kein Wort einer Notiz geht verloren, auf beiden Papieren', () {
    final s = _slip('long_notes');
    final soll = [s.kitchenNote!, ...s.otherNotes!, for (final p in s.items) ...[p.name, ...p.notes!]].join(' ').split(RegExp(r'\s+'));
    for (final n in [32, 48]) {
      final papier = _zeilen(s, n).join(' ').replaceAll(RegExp(r'\s+'), ' ');
      for (final wort in soll) {
        expect(papier, contains(wort), reason: '$n');
      }
    }
  });

  test('Notizen stehen fett, Zusaetze nicht', () {
    final zeilen = kitchenSlipLayout(_slip('own_driver')).lines.whereType<LayoutTextLine>();
    bool fett(String t) => zeilen.firstWhere((z) => z.text.contains(t)).bold;
    expect([fett('ohne Zwiebel'), fett('Bitte ohne Koriander'), fett('Extra Hummus')], [true, true, false]);
  });

  test('die Nummer steht doppelt gross, auf dem Blatt und am Bondrucker', () async {
    final s = _slip('own_driver');
    expect([for (final b in _grosse(s)) (b.text.trim(), b.doubleSizeLead)], [('4821', 32)]);
    final papier = PrintPaper(paperSize: KeckPaperSize.mm80, profile: CapabilityProfile());
    await papier.setReceiptSheet(kitchenSlipLayout(s, paperSize: PosPaperSize.mm80));
    final bytes = [for (final b in papier.bytes) ...b];
    final an = _stelle(bytes, [0x1d, 0x21, 0x11]);
    expect(an, greaterThan(0));
    final nummer = _stelle(bytes, ascii.encode('4821'), an);
    expect(nummer, greaterThan(an));
    expect(_stelle(bytes, [0x1d, 0x21, 0x00], nummer), greaterThan(nummer), reason: 'danach wieder einfach');
  });

  test('eine lange Nummer bricht um, statt ueber den Rand zu laufen', () {
    expect([for (final b in _grosse(_slip('own_driver', {'number': 'ABCDEFGHIJKLMNOPQRSTUVWX'}))) b.text.trim()],
        ['ABCDEFGHIJKLMNOP', 'QRSTUVWX']);
  });

  test('„gross“ steht im Bauplan nur, wenn es gilt, und wird wieder gelesen', () {
    expect(const LayoutTextLine(text: 'x').toJson().containsKey('large'), isFalse);
    final z = LayoutLine.fromJson(const LayoutTextLine(text: 'x', large: true).toJson())! as LayoutTextLine;
    expect(z.large, isTrue);
  });
}
