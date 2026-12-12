import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/kasseneck_api.dart' show SheetLine;
import 'package:kasseneck_api/pos.dart' show labelText, messageText;
import 'package:kasseneck_api/printing.dart';

/// Der Pruefbon zum Verbinden eines Druckers gegen die gemeinsamen
/// Pruefaelle des npm-Pakets
/// (`expected/printer-check-sheet.{lines.json,mm58.hex,mm80.hex}`) und
/// dieselben Einzelfaelle wie `printer-check-sheet.test.ts`.
void main() {
  const vertrag = 'test/fixtures/vertrag/expected';
  final lines = jsonDecode(File('$vertrag/printer-check-sheet.lines.json').readAsStringSync()) as Map<String, dynamic>;

  Map<String, dynamic> eingabe(String name) => (lines[name]['input'] as Map).cast<String, dynamic>();
  KeckPaperSize papier(String s) => s == 'mm80' ? KeckPaperSize.mm80 : KeckPaperSize.mm58;
  CodeTableId tabelle(String s) => CodeTableId.values.byName(s);

  ({int number, KeckPaperSize paperSize, CodeTableId codePage, String? model, bool checkLine}) fall(String name) {
    final e = eingabe(name);
    return (
      number: e['number'] as int,
      paperSize: papier(e['paperSize'] as String),
      codePage: tabelle(e['codePage'] as String),
      model: e['model'] as String?,
      checkLine: e['checkLine'] as bool,
    );
  }

  dynamic blatt(({int number, KeckPaperSize paperSize, CodeTableId codePage, String? model, bool checkLine}) f) => printerCheckSheet(
        number: f.number,
        paperSize: f.paperSize,
        codePage: f.codePage,
        model: f.model,
        checkLine: f.checkLine,
      );
  List<int> bytes(({int number, KeckPaperSize paperSize, CodeTableId codePage, String? model, bool checkLine}) f) =>
      printerCheckSheetBytes(number: f.number, paperSize: f.paperSize, codePage: f.codePage, model: f.model, checkLine: f.checkLine);
  List<String> texte(({int number, KeckPaperSize paperSize, CodeTableId codePage, String? model, bool checkLine}) f) =>
      [for (final b in blatt(f).blocks) (b as SheetLine).text.trim()];

  String hexZeilen(List<int> b) {
    final teile = <String>[];
    for (var i = 0; i < b.length; i += 32) {
      teile.add(b.sublist(i, i + 32 > b.length ? b.length : i + 32).map((x) => x.toRadixString(16).padLeft(2, '0')).join());
    }
    return '${teile.join('\n')}\n';
  }

  test('Zeilen wie der Prueffall des npm-Pakets (Bildschirm)', () {
    for (final name in ['mm80', 'mm58', 'mm58-umbruch']) {
      expect(jsonDecode(jsonEncode(blatt(fall(name)).toJson())), lines[name]['sheet'], reason: name);
    }
  });

  test('Bytes wie der Prueffall des npm-Pakets (Papier): 80 mm mit Linie, 58 mm ohne', () {
    for (final name in ['mm80', 'mm58', 'mm58-umbruch']) {
      expect(hexZeilen(bytes(fall(name))), File('$vertrag/printer-check-sheet.$name.hex').readAsStringSync(), reason: name);
    }
  });

  test('Umbruch: langer Modellname und Hinweis brechen auf 58 mm in mehrere Zeilen', () {
    expect(texte(fall('mm58-umbruch')), [
      labelText('printer.check_title'), '', '47', '', 'Ä Ö Ü ä ö ü ß €',
      'Bonblitz Kassendrucker Serie 58', 'Modell X', '|${'-' * 30}|',
      'Linie in einer Zeile? Sonst 58', 'mm wählen.',
    ]);
  });

  test('Ueberschrift aus dem Textkatalog, Zahl doppelt gross, Pruefzeile mit Umlauten', () {
    final f = fall('mm80');
    final zeilen = [for (final b in blatt(f).blocks) b as SheetLine];
    expect(blatt(f).charsPerLine, 48);
    expect(zeilen.first.text.trim(), labelText('printer.check_title'));
    final zahl = zeilen.where((z) => z.text.trim() == '47').single;
    expect(zahl.doubleSizeLead, greaterThan(0));
    expect(zeilen.where((z) => z.doubleSizeLead != null).length, 1);
    expect(texte(f), contains('Ä Ö Ü ä ö ü ß €'));
    for (final z in zeilen) {
      expect(z.text.length, 48, reason: z.text);
    }
  });

  test('Reihenfolge und Modell: ohne Modell fehlt die Zeile', () {
    final f58 = fall('mm58');
    expect(texte(f58), [labelText('printer.check_title'), '', '47', '', 'Ä Ö Ü ä ö ü ß €', 'TM-T20III']);
    expect(texte((number: 47, paperSize: KeckPaperSize.mm58, codePage: CodeTableId.wpc1252, model: null, checkLine: false)),
        [labelText('printer.check_title'), '', '47', '', 'Ä Ö Ü ä ö ü ß €']);
    expect(texte(fall('mm80')).sublist(6), ['|${'-' * 46}|', messageText('print.test_ruler_hint')]);
  });

  test('Linie: Zeichen je Zeile minus zwei Striche zwischen zwei Balken, je Papier', () {
    for (final (p, n) in [(KeckPaperSize.mm58, 30), (KeckPaperSize.mm80, 46)]) {
      final t = texte((number: 47, paperSize: p, codePage: CodeTableId.wpc1252, model: null, checkLine: true));
      expect(t, contains('|${'-' * n}|'));
    }
  });

  test('Zahl in doppelter Groesse (GS ! 0x11), Pruefzeile mit den Bytes der Tabelle', () {
    final b = bytes(fall('mm58'));
    int finde(List<int> nadel) {
      outer:
      for (var i = 0; i <= b.length - nadel.length; i++) {
        for (var j = 0; j < nadel.length; j++) {
          if (b[i + j] != nadel[j]) continue outer;
        }
        return i;
      }
      return -1;
    }

    expect(finde([0x1d, 0x21, 0x11]), greaterThanOrEqualTo(0));
    expect(finde([0x34, 0x37, 0x0a]), greaterThan(finde([0x1d, 0x21, 0x11])));
    expect(finde([0xc4, 0x20, 0xd6, 0x20, 0xdc, 0x20, 0xe4, 0x20, 0xf6, 0x20, 0xfc, 0x20, 0xdf, 0x20, 0x80]), greaterThanOrEqualTo(0));
  });

  test('nextPrinterCheckNumber: Grenzen', () {
    expect(nextPrinterCheckNumber(null, random: () => 0), 10);
    expect(nextPrinterCheckNumber(null, random: () => 0.999999), 99);
    expect(nextPrinterCheckNumber(10, random: () => 0), 11);
    expect(nextPrinterCheckNumber(99, random: () => 0.999999), 98);
  });

  test('nextPrinterCheckNumber: 10 bis 99, nie die vorige, gleichmaessig', () {
    for (var vorige = 10; vorige <= 99; vorige++) {
      final gesehen = <int>{};
      for (var i = 0; i < 200; i++) {
        final n = nextPrinterCheckNumber(vorige, random: () => i / 200);
        expect(n, inInclusiveRange(10, 99));
        expect(n, isNot(vorige));
        gesehen.add(n);
      }
      expect(gesehen.length, 89, reason: 'vorige $vorige');
    }
    for (final vorige in [null, 0, 9, 100, -3]) {
      for (var i = 0; i < 200; i++) {
        expect(nextPrinterCheckNumber(vorige, random: () => i / 200), inInclusiveRange(10, 99));
      }
    }
    for (var i = 0; i < 500; i++) {
      final n = nextPrinterCheckNumber(47);
      expect(n, inInclusiveRange(10, 99));
      expect(n, isNot(47));
    }
  });
}
