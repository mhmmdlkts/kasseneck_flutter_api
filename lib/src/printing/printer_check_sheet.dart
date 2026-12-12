/// Der Pruefbon zum Verbinden eines Druckers. (Zwilling von
/// `printer-check-sheet.ts` im npm-Paket ab 1.53.0.)
///
/// Findet die Kasse im Netz einen Bondrucker und der Chef drueckt
/// „Verbinden“, druckt sie auf genau diesem Drucker einen Pruefbon mit einer
/// zufaelligen zweistelligen Zahl, doppelt hoch und doppelt breit. Der Chef
/// tippt die Zahl am Bildschirm ein; erst dann gilt der Drucker als
/// verbunden. Kommt kein Bon oder steht eine andere Zahl darauf, aendert sich
/// nichts an den Einstellungen.
///
/// Reihenfolge: Ueberschrift, Leerzeile, Zahl (zentriert, doppelt gross,
/// fett), Leerzeile, Pruefzeile mit den Umlauten, Modell (wenn bekannt), auf
/// Wunsch die Pruefzeile-Linie ueber die volle Breite mit ihrem Hinweis,
/// Schnitt. Die Pruefzeile steht in der Code-Tabelle des Druckers
/// (`codePage`): druckt sie falsch, passt die Tabelle nicht.
///
/// Bildschirm und Papier zeigen dasselbe Blatt: [printerCheckSheet] liefert
/// es im Zeilenmodell des Beleg-Blatts, [printerCheckSheetBytes] druckt genau
/// diese Zeilen.
///
/// Gemeinsamer Prueffall mit dem npm-Paket:
/// `expected/printer-check-sheet.{mm58,mm80}.hex` und `.lines.json`.
library;

import 'dart:math' show Random;
import 'dart:typed_data' show Uint8List;

import '../../enums/keck_paper_size.dart';
import '../../models/receipt_grid.dart' show wrapWords;
import '../../models/receipt_sheet.dart';
import '../kasse/texte.dart' show labelText, messageText;
import 'code_tables.dart';
import 'escpos/escpos.dart';

/// Die Pruefzeile: dieselben Zeichen wie die Vorlage des Zeichensatz-Testblatts.
const String _pruefzeile = 'Ä Ö Ü ä ö ü ß €';

const int _minZahl = 10;
const int _maxZahl = 99;

/// Ein Block mit der Ausrichtung, in der ihn der Drucker setzt.
typedef _Eintrag = ({SheetLine block, PosAlign align});

List<_Eintrag> _eintraege({required int number, required KeckPaperSize paperSize, required String? model, required bool checkLine}) {
  final breite = paperSize.defaultCharCount;
  _Eintrag zeile(String text, PosAlign align, {bool bold = false, int? doubleSizeLead}) {
    final rest = breite > text.length ? breite - text.length : 0;
    final links = align == PosAlign.center ? rest ~/ 2 : 0;
    return (
      block: SheetLine(
        text: ' ' * links + text + ' ' * (rest - links),
        bold: bold,
        blank: text.isEmpty,
        doubleSizeLead: doubleSizeLead,
      ),
      align: align,
    );
  }

  List<_Eintrag> mehrere(String text, PosAlign align, {bool bold = false}) =>
      [for (final t in wrapWords(text, breite)) zeile(t, align, bold: bold)];

  final liste = <_Eintrag>[
    ...mehrere(labelText('printer.check_title'), PosAlign.center, bold: true),
    zeile('', PosAlign.left),
    // Die ganze Zeile ist die Zelle der Zahl: doppelt breit und hoch, mittig.
    zeile('$number', PosAlign.center, bold: true, doubleSizeLead: breite),
    zeile('', PosAlign.left),
    zeile(_pruefzeile, PosAlign.center),
  ];
  final modell = model?.trim() ?? '';
  if (modell.isNotEmpty) liste.addAll(mehrere(modell, PosAlign.center));
  if (checkLine) {
    liste.add(zeile('|${'-' * (breite - 2)}|', PosAlign.left));
    liste.addAll(mehrere(messageText('print.test_ruler_hint'), PosAlign.center));
  }
  return liste;
}

/// Der Pruefbon im Zeilenmodell des Beleg-Blatts -- dieselben Zeilen wie am
/// Papier. [number] ist die zweistellige Pruefzahl, [model] das Modell des
/// Druckers (`null` laesst die Zeile weg), [checkLine] die Linie ueber die
/// volle Breite. [codePage] aendert das Blatt nicht, nur die Bytes.
///
/// Anders als npm (ein Objekt `input` mit denselben Feldern) sind es benannte
/// Parameter, der uebliche Weg in Dart; das Papier ist [KeckPaperSize] statt
/// `'mm58' | 'mm80'`. Gilt ebenso fuer [printerCheckSheetBytes].
ReceiptSheet printerCheckSheet({
  required int number,
  required KeckPaperSize paperSize,
  required CodeTableId codePage,
  required String? model,
  required bool checkLine,
}) =>
    ReceiptSheet(
      charsPerLine: paperSize.defaultCharCount,
      blocks: List.unmodifiable([
        for (final e in _eintraege(number: number, paperSize: paperSize, model: model, checkLine: checkLine)) e.block,
      ]),
    );

/// Der Pruefbon als ESC/POS-Bytes: Reset mit der Code-Tabelle des Druckers,
/// die Zeilen des Blatts (die Zahl mit `GS ! 0x11` doppelt breit und hoch,
/// fett, mittig), voller Schnitt.
Uint8List printerCheckSheetBytes({
  required int number,
  required KeckPaperSize paperSize,
  required CodeTableId codePage,
  required String? model,
  required bool checkLine,
}) {
  final gen = EscPosGenerator(paperSize.paperSize, CapabilityProfile());
  gen.setGlobalCodeTable(codePage.name);
  final bytes = <int>[...gen.reset()];
  for (final (:block, :align) in _eintraege(number: number, paperSize: paperSize, model: model, checkLine: checkLine)) {
    if (block.blank) {
      bytes.addAll(gen.emptyLines(1));
      continue;
    }
    final gross = block.doubleSizeLead != null;
    bytes.addAll(gen.text(
      block.text.trim(),
      styles: PosStyles(
        align: align,
        bold: block.bold,
        width: gross ? PosTextSize.size2 : PosTextSize.size1,
        height: gross ? PosTextSize.size2 : PosTextSize.size1,
      ),
    ));
  }
  bytes.addAll(gen.cut());
  return Uint8List.fromList(bytes);
}

/// Die naechste Pruefzahl: gleichverteilt von 10 bis 99, nie die vom vorigen
/// Versuch (sonst taeuscht ein alter Bon im Schacht). Ist [previous] keine
/// Zahl von 10 bis 99, wird nichts ausgenommen. [random] liefert Werte in
/// [0, 1) und ist fuer Tests austauschbar.
int nextPrinterCheckNumber(int? previous, {double Function()? random}) {
  final ausnahme = previous != null && previous >= _minZahl && previous <= _maxZahl ? previous : null;
  final anzahl = _maxZahl - _minZahl + 1 - (ausnahme == null ? 0 : 1);
  final wert = (random ?? Random().nextDouble)();
  final index = (wert * anzahl).floor().clamp(0, anzahl - 1);
  final n = _minZahl + index;
  return ausnahme != null && n >= ausnahme ? n + 1 : n;
}
