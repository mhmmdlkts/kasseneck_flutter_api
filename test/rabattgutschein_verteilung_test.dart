import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/enums/keck_paper_size.dart';
import 'package:kasseneck_api/enums/qr_print_mode.dart';
import 'package:kasseneck_api/enums/receipt_type.dart';
import 'package:kasseneck_api/enums/vat_rate.dart';
import 'package:kasseneck_api/enums/voucher_action.dart';
import 'package:kasseneck_api/enums/voucher_type.dart';
import 'package:kasseneck_api/models/kasseneck_item.dart';
import 'package:kasseneck_api/models/kasseneck_receipt.dart';
import 'package:kasseneck_api/models/keck_voucher.dart';
import 'package:kasseneck_api/models/print_paper.dart';
import 'package:kasseneck_api/src/printing/escpos/escpos.dart';
import 'package:kasseneck_api/src/receipt/due.dart';
import 'package:kasseneck_api/widgets/keck_receipt_widget.dart';

import 'helpers/test_receipts.dart';

/// Rabattgutschein am Bon = was der Server signiert (gemeinsam/beleg-toepfe.js): er mindert nur das Entgelt des
/// Betriebs, also weder Mitarbeiter-Trinkgeld noch Pfand, nie mehr als die Ware, und ein Rest-Cent zieht keinen Satz
/// unter null. Die erwarteten Werte sind von Hand gerechnet und dieselben wie im npm-Paket
/// (`test/rabattgutschein-verteilung.test.ts`). Jeder Fall prueft Papier und Bildschirm.
KasseneckItem ware(String name, int cents, VatRate vat, [int menge = 1]) =>
    KasseneckItem(name: name, quantity: menge, vat: vat, priceCents: cents);
KasseneckItem trinkgeld(int cents) =>
    KasseneckItem(name: 'Trinkgeld Personal', quantity: 1, vat: VatRate.vat0, priceCents: cents, kind: 'tip');
KasseneckItem einwegpfand(int cents, int menge) =>
    KasseneckItem(name: 'Pfand Einweg', quantity: menge, vat: VatRate.vat0, priceCents: cents, kind: 'deposit', depositKind: 'single_use');
KeckVoucher rabattgutschein(int cents) =>
    KeckVoucher(name: 'Aktion', action: VoucherAction.redeem, type: VoucherType.promo, valueCents: cents);
KasseneckReceipt beleg(List<KasseneckItem> items, List<int> gutscheine, [ReceiptType art = ReceiptType.standard]) =>
    buildReceipt(items: items, vouchers: [for (final c in gutscheine) rabattgutschein(c)], receiptType: art);

typedef Bon = ({Map<String, String> steuer, String? gesamt, List<String> gutscheine});

Future<Bon> papier(KasseneckReceipt r) async {
  final paper = PrintPaper(paperSize: KeckPaperSize.mm58, profile: CapabilityProfile());
  await paper.setKeckReceipt(r, qrMode: QrPrintMode.native);
  final zeile = RegExp(r'^([A-G]) \d+(?:,\d+)?%\s+[\d,.-]+\s+[\d,.-]+\s+([\d,.-]+)\s*$');
  final steuer = <String, String>{};
  for (final c in paper.myPosPaper.commands.where((c) => c['type'] == 'text')) {
    final m = zeile.firstMatch(c['value'] as String);
    if (m != null) steuer[m.group(1)!] = m.group(2)!;
  }
  final paare = paper.myPosPaper.commands.where((c) => c['type'] == 'doubleText').toList();
  return (
    steuer: steuer,
    gesamt: paare.where((c) => c['leftValue'] == 'Gesamt:').map((c) => c['rightValue'] as String).firstOrNull,
    gutscheine: [for (final c in paare) if ((c['leftValue'] as String).startsWith('Aktionsgutschein')) c['rightValue'] as String],
  );
}

Future<Bon> bildschirm(WidgetTester tester, KasseneckReceipt r) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: SingleChildScrollView(child: KeckReceiptWidget(key: UniqueKey(), receipt: r))),
  ));
  final texte = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').toList();
  // Steuertabelle: vier Spalten untereinander, je mit Ueberschrift; Satz und Brutto stehen an gleicher Stelle.
  List<String> spalte(String kopf) => texte.skip(texte.indexOf(kopf) + 1).toList();
  final saetze = spalte('MwSt%').takeWhile((t) => RegExp(r'^[A-G] \d+(,\d+)?%$').hasMatch(t)).toList();
  final brutto = spalte('Brutto').take(saetze.length).toList();
  return (
    steuer: {for (final (i, s) in saetze.indexed) s.substring(0, 1): brutto[i]},
    gesamt: texte[texte.indexOf('Gesamt:') + 1],
    gutscheine: [for (final (i, t) in texte.indexed) if (t.startsWith('Aktionsgutschein') && i + 1 < texte.length && texte[i + 1].endsWith('EUR')) texte[i + 1]],
  );
}

Future<void> erwarte(WidgetTester tester, KasseneckReceipt r,
    {required Map<String, String> steuer, required String gesamt, List<String>? gutscheine}) async {
  final p = (await tester.runAsync(() => papier(r)))!;
  final b = await bildschirm(tester, r);
  for (final (wo, bon) in [('Papier', p), ('Bildschirm', b)]) {
    expect(bon.steuer, steuer, reason: '$wo: Steuertabelle');
    expect(bon.gesamt, '$gesamt EUR', reason: '$wo: Gesamt');
    if (gutscheine != null) expect(bon.gutscheine, [for (final g in gutscheine) '$g EUR'], reason: '$wo: Gutscheinzeile');
  }
}

void main() {
  testWidgets('Trinkgeld für Mitarbeiter bleibt ungekürzt: 40,00 + 5,00 Trinkgeld, Gutschein 4,00', (tester) async {
    await erwarte(tester, beleg([ware('Haarschnitt', 4000, VatRate.vat20), trinkgeld(500)], [400]),
        steuer: {'A': '36,00', 'D': '5,00'}, gesamt: '41,00', gutscheine: ['-4,00']);
  });

  testWidgets('Trinkgeld des Inhabers ist Umsatz und wird wie Ware gemindert', (tester) async {
    final tip = KasseneckItem(name: 'Trinkgeld', quantity: 1, vat: VatRate.vat20, priceCents: 1000, kind: 'tip',
        recipient: {'registerUserId': 'ru1', 'name': 'Livia', 'owner': true});
    await erwarte(tester, beleg([ware('Haarschnitt', 4000, VatRate.vat20), tip], [500]),
        steuer: {'A': '45,00'}, gesamt: '45,00');
  });

  testWidgets('Gutschein über der Ware: die Ware geht auf null, das Trinkgeld bleibt zu zahlen', (tester) async {
    final r = beleg([ware('Haarschnitt', 4000, VatRate.vat20), trinkgeld(500)], [4500]);
    // Abgezogen wird, was der Gutschein wirklich mindert: sonst ginge die Rechnung am Bon nicht auf.
    await erwarte(tester, r, steuer: {'A': '0,00', 'D': '5,00'}, gesamt: '5,00', gutscheine: ['-40,00']);
    expect([r.subSumCents, r.sumCents], [500, 500]);
  });

  testWidgets('Gutschein über der Ware ohne Trinkgeld: Gesamt 0,00 statt eines Minusbetrags', (tester) async {
    await erwarte(tester, beleg([ware('Semmel', 1000, VatRate.vat10)], [1500]),
        steuer: {'B': '0,00'}, gesamt: '0,00', gutscheine: ['-10,00']);
  });

  testWidgets('zwei Gutscheine über der Ware: der zweite zählt nur noch mit dem Rest', (tester) async {
    await erwarte(tester, beleg([ware('Torte', 1000, VatRate.vat10)], [700, 500]),
        steuer: {'B': '0,00'}, gesamt: '0,00', gutscheine: ['-7,00', '-3,00']);
  });

  testWidgets('Pfand und Leergut bleiben ungekürzt, auch Mehrweg im Satz der Ware', (tester) async {
    await erwarte(tester, beleg([ware('Dose Zitrone', 100, VatRate.vat20, 6), einwegpfand(25, 6)], [300]),
        steuer: {'A': '3,00', 'D': '1,50'}, gesamt: '4,50');
    // Kiste 30,00 + Pfand 3,00 (20 %), Leergut -2,00 (20 %), Brot 10,00 (10 %), Gutschein 8,00:
    // Basis 40,00; 20 % gibt 6,00 ab, 10 % gibt 2,00 ab.
    final mehrweg = KasseneckItem(name: 'Pfand Kiste', quantity: 1, vat: VatRate.vat20, priceCents: 300, kind: 'deposit', depositKind: 'reusable');
    final leergut = KasseneckItem(name: 'Leergut Kiste', quantity: 1, vat: VatRate.vat20, priceCents: -200, kind: 'deposit_return', depositKind: 'reusable');
    await erwarte(tester, beleg([ware('Kiste Bier', 3000, VatRate.vat20), mehrweg, leergut, ware('Brot', 1000, VatRate.vat10)], [800]),
        steuer: {'A': '25,00', 'B': '8,00'}, gesamt: '33,00');
    // Deckt der Gutschein alles, bleibt das Pfand zu zahlen.
    await erwarte(tester, beleg([ware('Dose Zitrone', 100, VatRate.vat20, 6), einwegpfand(25, 6)], [1000]),
        steuer: {'A': '0,00', 'D': '1,50'}, gesamt: '1,50');
  });

  testWidgets('Rest-Cent: kein Satz geht unter null, der Überhang geht an den nächstgrößten', (tester) async {
    // 2 + 2 + 2 Cent, Gutschein 5: je 1 Cent, Rest 2. Der erste Satz trägt davon noch einen, der nächste den anderen.
    await erwarte(tester, beleg([ware('A', 2, VatRate.vat20), ware('B', 2, VatRate.vat10), ware('C', 2, VatRate.vat13)], [5]),
        steuer: {'A': '0,00', 'B': '0,00', 'C': '0,01'}, gesamt: '0,01');
  });

  testWidgets('Gleichstand entscheidet der Satz (20, 10, 13, 0 %), nicht die Reihenfolge am Beleg', (tester) async {
    await erwarte(tester, beleg([ware('Brot', 100, VatRate.vat10), ware('Seife', 100, VatRate.vat20)], [1]),
        steuer: {'B': '1,00', 'A': '0,99'}, gesamt: '1,99');
    await erwarte(tester, beleg([ware('Wein', 100, VatRate.vat13), ware('Brot', 100, VatRate.vat10)], [1]),
        steuer: {'C': '1,00', 'B': '0,99'}, gesamt: '1,99');
  });

  testWidgets('Rabattzeile drückt einen Satz unter null: geteilt wird wie am Server (abgerundet)', (tester) async {
    // 20 %: 10,00; 10 %: 1,00 - 1,50 = -0,50. Basis 9,50, Gutschein 1,00.
    // 20 % floor(100·1000/950) = 105, 10 % floor(100·-50/950) = -6, Rest 1 an 20 % = 106.
    final rabatt = KasseneckItem(name: 'Rabatt', quantity: 1, vat: VatRate.vat10, priceCents: -150, kind: 'discount');
    await erwarte(tester, beleg([ware('Seife', 1000, VatRate.vat20), ware('Brot', 100, VatRate.vat10), rabatt], [100]),
        steuer: {'A': '8,94', 'B': '-0,44'}, gesamt: '8,50');
  });

  testWidgets('Storno: der Rabattgutschein steht nur als Bezug und mindert nichts', (tester) async {
    final ausgleich = KasseneckItem(name: 'Gutschein-Ausgleich', quantity: 1, vat: VatRate.vat20, priceCents: 400, kind: 'discount');
    await erwarte(tester, beleg([ware('Haarschnitt', -4000, VatRate.vat20), ausgleich, trinkgeld(-500)], [400], ReceiptType.cancellation),
        steuer: {'A': '-36,00', 'D': '-5,00'}, gesamt: '-41,00');
  });

  // Derselbe Beleg, zwei Rechenwege: Steuertabelle und Gesamt am Papier gegen die Toepfe aus receiptDueBreakdown, die
  // ihrerseits gegen den echten Backend-Code geprueft sind (receipt-due-voucher-generated.json).
  testWidgets('400 zufällige Belege: Steuertabelle und Gesamt = Töpfe des Zahlbetrags', (tester) async {
    const topf = {
      'A': 'amountRateStandard', 'B': 'amountRateReduced1', 'C': 'amountRateReduced2', 'D': 'amountRateZero', 'G': 'amountRateSpecial',
    };
    const saetze = [VatRate.vat20, VatRate.vat10, VatRate.vat13, VatRate.vat0, VatRate.vat4_9];
    final z = Random(20261220);
    String euro(int c) => '${c < 0 ? '-' : ''}${c.abs() ~/ 100},${(c.abs() % 100).toString().padLeft(2, '0')}';
    var gemindert = 0;
    await tester.runAsync(() async {
      for (var n = 0; n < 400; n++) {
        final klein = z.nextInt(4) == 0;
        final items = <KasseneckItem>[
          for (var i = 0; i <= z.nextInt(4); i++) ware('W$i', 1 + z.nextInt(klein ? 5 : 3000), saetze[z.nextInt(5)], 1 + z.nextInt(3)),
          if (z.nextInt(3) == 0) einwegpfand(25, 1 + z.nextInt(6)),
          if (z.nextInt(3) == 0) trinkgeld(1 + z.nextInt(900)),
        ];
        final gutscheine = [for (var i = 0; i <= z.nextInt(2); i++) 1 + z.nextInt(klein ? 12 : 4000)];
        final r = beleg(items, gutscheine);
        final soll = receiptDueBreakdown(r.items, r.vouchers!, ReceiptType.standard);
        final ist = await papier(r);
        final lage = 'Beleg $n: ${[for (final i in items) '${i.quantity}x${i.priceCents}@${i.vat.rate}/${i.kind}']} Gutscheine $gutscheine';
        for (final MapEntry(key: k, value: brutto) in ist.steuer.entries) {
          expect(brutto.replaceAll('.', ''), euro(soll.bucketsCents![topf[k]]!), reason: '$lage, Satz $k');
        }
        expect(r.sumCents, soll.dueCents, reason: lage);
        expect(ist.gesamt!.replaceAll('.', ''), '${euro(soll.dueCents)} EUR', reason: lage);
        if (r.subSumCents < items.fold<int>(0, (s, i) => s + i.totalCents)) gemindert++;
      }
    });
    expect(gemindert, 400, reason: 'jeder Beleg trägt einen wirksamen Gutschein');
  });
}
