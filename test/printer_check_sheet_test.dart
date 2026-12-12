import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/kasseneck_api.dart' show SheetLine;
import 'package:kasseneck_api/pos.dart' show PosCodePage, labelText, messageText;
import 'package:kasseneck_api/printing.dart';
import 'package:kasseneck_api/src/printing/printable.dart' show printableText;

/// Der Pruefbon zum Verbinden eines Druckers gegen die gemeinsamen
/// Pruefaelle des npm-Pakets
/// (`expected/printer-check-sheet.{lines.json,mm80,mm58,mm58-umbruch,mm58-pc437.hex}`)
/// und dieselben Einzelfaelle wie `printer-check-sheet.test.ts`.
void main() {
  const vertrag = 'test/fixtures/vertrag/expected';
  final lines = jsonDecode(File('$vertrag/printer-check-sheet.lines.json').readAsStringSync()) as Map<String, dynamic>;
  const faelle = ['mm80', 'mm58', 'mm58-umbruch', 'mm58-pc437'];

  /// Was auf dem Papier ausserhalb der Pruefzeile steht, ist ASCII.
  const ueberschrift = 'Kasseneck - Drucker verbinden';
  const hinweis = 'Linie in einer Zeile? Sonst 58 mm waehlen.';
  const pruefzeile = 'Ä Ö Ü ä ö ü ß €';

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

  /// Ein Fall wie [name], mit anderem Modell, anderer Zahl oder anderer Tabelle.
  ({int number, KeckPaperSize paperSize, CodeTableId codePage, String? model, bool checkLine}) wie(
    String name, {
    int? number,
    CodeTableId? codePage,
    String? model,
    bool ohneModell = false,
  }) {
    final f = fall(name);
    return (
      number: number ?? f.number,
      paperSize: f.paperSize,
      codePage: codePage ?? f.codePage,
      model: ohneModell ? null : (model ?? f.model),
      checkLine: f.checkLine,
    );
  }

  String hexZeilen(List<int> b) {
    final teile = <String>[];
    for (var i = 0; i < b.length; i += 32) {
      teile.add(b.sublist(i, i + 32 > b.length ? b.length : i + 32).map((x) => x.toRadixString(16).padLeft(2, '0')).join());
    }
    return '${teile.join('\n')}\n';
  }

  String flach(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  int finde(List<int> heu, List<int> nadel, [int ab = 0]) {
    outer:
    for (var i = ab; i <= heu.length - nadel.length; i++) {
      for (var j = 0; j < nadel.length; j++) {
        if (heu[i + j] != nadel[j]) continue outer;
      }
      return i;
    }
    return -1;
  }

  test('lines.json fuehrt genau diese Faelle', () {
    expect(lines.keys.toList(), faelle);
  });

  test('Zeilen wie der Prueffall des npm-Pakets (Bildschirm)', () {
    for (final name in faelle) {
      expect(jsonDecode(jsonEncode(blatt(fall(name)).toJson())), lines[name]['sheet'], reason: name);
    }
  });

  test('Bytes wie der Prueffall des npm-Pakets (Papier): 80 mm mit Linie, 58 mm ohne, Umbruch, PC437', () {
    for (final name in faelle) {
      expect(hexZeilen(bytes(fall(name))), File('$vertrag/printer-check-sheet.$name.hex').readAsStringSync(), reason: name);
    }
  });

  test('Umbruch: langer Modellname und Hinweis brechen auf 58 mm in mehrere Zeilen', () {
    expect(texte(fall('mm58-umbruch')), [
      ueberschrift, '', '47', '', pruefzeile,
      'Bonblitz Kassendrucker Serie 58', 'Modell X', '|${'-' * 30}|',
      'Linie in einer Zeile? Sonst 58', 'mm waehlen.',
    ]);
  });

  test('Ueberschrift aus dem Textkatalog als ASCII, Zahl doppelt gross, Pruefzeile mit Umlauten', () {
    final f = fall('mm80');
    final zeilen = [for (final b in blatt(f).blocks) b as SheetLine];
    expect(blatt(f).charsPerLine, 48);
    // Am Bildschirm bleibt der Katalogtext mit Halbgeviertstrich, auf dem Bon steht er als ASCII.
    expect(labelText('printer.check_title'), contains('–'));
    expect(printableText(labelText('printer.check_title'), codeTable: CodeTableId.replacement), ueberschrift);
    expect(zeilen.first.text.trim(), ueberschrift);
    final zahl = zeilen.where((z) => z.text.trim() == '47').single;
    expect(zahl.doubleSizeLead, greaterThan(0));
    expect(zeilen.where((z) => z.doubleSizeLead != null).length, 1);
    expect(texte(f), contains(pruefzeile));
    for (final z in zeilen) {
      expect(z.text.length, 48, reason: z.text);
    }
  });

  test('Reihenfolge und Modell: ohne Modell fehlt die Zeile', () {
    expect(printableText(messageText('print.test_ruler_hint'), codeTable: CodeTableId.replacement), hinweis);
    expect(texte(fall('mm58')), [ueberschrift, '', '47', '', pruefzeile, 'TM-T20III']);
    expect(texte(wie('mm58', ohneModell: true)), [ueberschrift, '', '47', '', pruefzeile]);
    expect(texte(wie('mm58', model: '   ')), [ueberschrift, '', '47', '', pruefzeile]);
    expect(texte(fall('mm80')).sublist(6), ['|${'-' * 46}|', hinweis]);
  });

  test('Linie: Zeichen je Zeile minus zwei Striche zwischen zwei Balken, je Papier', () {
    for (final (p, n) in [(KeckPaperSize.mm58, 30), (KeckPaperSize.mm80, 46)]) {
      final t = texte((number: 47, paperSize: p, codePage: CodeTableId.wpc1252, model: null, checkLine: true));
      expect(t, contains('|${'-' * n}|'));
    }
  });

  test('Zahl in doppelter Groesse (GS ! 0x11), danach die Zahl, Pruefzeile mit den Bytes der Tabelle', () {
    final b = bytes(fall('mm58'));
    final gross = finde(b, [0x1d, 0x21, 0x11]);
    expect(gross, greaterThanOrEqualTo(0));
    final zahl = finde(b, [0x34, 0x37, 0x0a], gross);
    expect(zahl, greaterThan(gross));
    // Dazwischen nur FS . und ESC t n, kein Text.
    expect(b.sublist(gross + 3, zahl), [0x1c, 0x2e, 0x1b, 0x74, 0x10]);
    expect(finde(b, [0xc4, 0x20, 0xd6, 0x20, 0xdc, 0x20, 0xe4, 0x20, 0xf6, 0x20, 0xfc, 0x20, 0xdf, 0x20, 0x80]), greaterThanOrEqualTo(0));
  });

  test('Zeichensatz: ausser ESC t n und der Pruefzeile sind die Bytes in jeder Tabelle gleich und ASCII', () {
    const sonderzeichen = 'Café Señor Øre – „Küche“ € § ° ™ 😀';
    for (final (name, modell) in [('mm80', null), ('mm58-umbruch', null), ('mm58-pc437', null), ('mm80', sonderzeichen)]) {
      String ohne(CodeTable t) {
        final b = flach(bytes(wie(name, codePage: t.id, model: modell)));
        final zeile = flach(encodeForCodeTable(pruefzeile, t.id));
        expect(b.split(zeile).length, 2, reason: 'Pruefzeile genau einmal in ${t.id.name}');
        final escT = '1b74${t.escT.toRadixString(16).padLeft(2, '0')}';
        return b.replaceFirst(zeile, '<pruefzeile>').split(escT).join('<esc t>');
      }

      final vorbild = ohne(codeTables.first);
      for (final t in codeTables) {
        expect(ohne(t), vorbild, reason: '$name ${t.id.name}');
      }
      // Jede Zeile ausser der Pruefzeile ist druckbares ASCII.
      for (final zeile in texte(wie(name, model: modell))) {
        if (zeile != pruefzeile) expect(zeile, matches(RegExp(r'^[\x20-\x7e]*$')), reason: zeile);
      }
    }
  });

  test('PC437: Modell und Hinweis werden vor dem Umbruch druckbar, die Pruefzeile steht in der Tabelle', () {
    expect(texte(fall('mm58-pc437')), [
      ueberschrift, '', '83', '', pruefzeile,
      'Bondrucker Groesse 58 Kuechenbon', 'Xae', '|${'-' * 30}|',
      'Linie in einer Zeile? Sonst 58', 'mm waehlen.',
    ]);
    final b = bytes(fall('mm58-pc437'));
    final escT = finde(b, [0x1b, 0x74]);
    expect(b.sublist(escT, escT + 3), [0x1b, 0x74, 0x00]);
    // Umlaute je ein Byte, das fehlende Euro als EUR.
    expect(finde(b, [0x8e, 0x20, 0x99, 0x20, 0x9a, 0x20, 0x84, 0x20, 0x94, 0x20, 0x81, 0x20, 0xe1, 0x20, 0x45, 0x55, 0x52, 0x0a]), greaterThanOrEqualTo(0));
  });

  test('codePage: die Einstellung der Kassen ergibt dieselben Tabellen wie in npm', () {
    // npm bildet 'CP1252' -> wpc1252 und 'CP437' -> pc437 ab; hier fuehrt codeTableFromSetting dorthin.
    expect(PosCodePage.cp1252.value, 'CP1252');
    expect(PosCodePage.cp437.value, 'CP437');
    expect(codeTableFromSetting(PosCodePage.cp1252), CodeTableId.wpc1252);
    expect(codeTableFromSetting(PosCodePage.cp437), CodeTableId.pc437);
    expect(hexZeilen(bytes(wie('mm80', codePage: codeTableFromSetting(PosCodePage.cp1252)))),
        File('$vertrag/printer-check-sheet.mm80.hex').readAsStringSync());
    expect(hexZeilen(bytes(wie('mm58-pc437', codePage: codeTableFromSetting(PosCodePage.cp437)))),
        File('$vertrag/printer-check-sheet.mm58-pc437.hex').readAsStringSync());
  });

  test('Modell: Steuerzeichen werden Leerzeichen, nie Befehle an den Drucker', () {
    final mitSteuerzeichen = wie('mm80', model: 'TM\nT20\x1bp');
    expect(texte(mitSteuerzeichen).sublist(5, 6), ['TM T20 p']);
    final b = bytes(mitSteuerzeichen);
    expect(finde(b, [0x1b, 0x70]), -1, reason: 'kein ESC p (Lade)');
    expect(b, bytes(wie('mm80', model: 'TM T20 p')));
    for (final c in [for (var i = 0; i < 0x20; i++) i, 0x7f]) {
      expect(texte(wie('mm58', model: 'A${String.fromCharCode(c)}B')).sublist(5), ['A B'], reason: '0x${c.toRadixString(16)}');
    }
    // Nur Steuerzeichen: keine Modellzeile.
    expect(texte(wie('mm58', model: '\x1b\x07\r\n\t')), [ueberschrift, '', '47', '', pruefzeile]);
  });

  test('Modell: ganz ASCII, „Café“ druckt auf jeder Tabelle dieselben Bytes', () {
    expect(texte(wie('mm58', model: 'Café')).sublist(5), ['Caf?']);
    expect(texte(wie('mm80', model: 'Café Señor Øre – „Küche“ € § ° ™ 😀')).sublist(5, 6), [
      'Caf? Se?or ?re - "Kueche" EUR Par. Grad TM',
    ]);
    String ohneEscT(CodeTable t) {
      final b = flach(bytes(wie('mm58', model: 'Café', codePage: t.id)));
      return b
          .replaceFirst(flach(encodeForCodeTable(pruefzeile, t.id)), '<pruefzeile>')
          .split('1b74${t.escT.toRadixString(16).padLeft(2, '0')}')
          .join('<esc t>');
    }

    for (final t in codeTables) {
      final b = ohneEscT(t);
      expect(b, ohneEscT(codeTables.first), reason: t.id.name);
      expect(b, contains('4361663f0a'), reason: 'Caf? in ${t.id.name}');
    }
  });

  test('Modell: auf 64 Zeichen gekappt, Bindestriche brechen wie im npm-Zwilling', () {
    // Gekappt wird nach dem Druckbarmachen: 64 mal ß sind 128 Zeichen ss, auf dem Papier stehen 64.
    final ss = texte(wie('mm80', model: 'ß' * 64));
    expect(ss.sublist(5, ss.length - 2), ['s' * 48, 's' * 16]);
    expect(ss.sublist(5, ss.length - 2).join().length, lessThanOrEqualTo(64));
    expect(texte(wie('mm80', model: 'X' * 70)).sublist(5, 7), ['X' * 48, 'X' * 16]);
    expect(texte(wie('mm58', model: 'X' * 70)).sublist(5), ['X' * 32, 'X' * 32]);
    expect(texte(wie('mm58', model: '  ${'Y' * 64}Z  ')).sublist(5), ['Y' * 32, 'Y' * 32]);
    expect(texte(wie('mm58', model: 'TM-T20III-Kassendrucker-Kuechenbon-Serie-58')).sublist(5), [
      'TM-T20III-Kassendrucker-', 'Kuechenbon-Serie-58',
    ]);
  });

  test('Zahl: nur 10 bis 99, sonst RangeError', () {
    for (final gut in [10, 47, 99]) {
      expect(() => blatt(wie('mm58', number: gut)), returnsNormally);
      expect(() => bytes(wie('mm58', number: gut)), returnsNormally);
    }
    for (final falsch in [9, 100, 0, -47]) {
      expect(() => blatt(wie('mm58', number: falsch)), throwsRangeError, reason: '$falsch');
      expect(() => bytes(wie('mm58', number: falsch)), throwsRangeError, reason: '$falsch');
    }
  });

  test('nextPrinterCheckNumber: Grenzen', () {
    expect(nextPrinterCheckNumber(null, random: () => 0), 10);
    expect(nextPrinterCheckNumber(null, random: () => 0.999999), 99);
    expect(nextPrinterCheckNumber(10, random: () => 0), 11);
    expect(nextPrinterCheckNumber(99, random: () => 0.999999), 98);
  });

  test('nextPrinterCheckNumber: Zufall ausserhalb von [0, 1) wird geklemmt, nicht Endliches wirft', () {
    expect(nextPrinterCheckNumber(null, random: () => -0.5), 10);
    expect(nextPrinterCheckNumber(null, random: () => 1), 99);
    expect(nextPrinterCheckNumber(null, random: () => 1.5), 99);
    expect(nextPrinterCheckNumber(10, random: () => -3), 11);
    expect(nextPrinterCheckNumber(99, random: () => 7), 98);
    for (final falsch in [double.nan, double.infinity, double.negativeInfinity]) {
      expect(() => nextPrinterCheckNumber(null, random: () => falsch), throwsRangeError, reason: '$falsch');
      expect(() => nextPrinterCheckNumber(47, random: () => falsch), throwsRangeError, reason: '$falsch');
    }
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
