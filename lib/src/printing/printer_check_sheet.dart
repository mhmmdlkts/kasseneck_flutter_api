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
/// Schnitt.
///
/// Nur die Pruefzeile steht in der Code-Tabelle des Druckers (`codePage`):
/// druckt sie falsch, passt die Tabelle nicht. Ueberschrift, Hinweis und
/// Modell gehen als ASCII hinaus, je Zeichen ein Byte: alle drei gehen vorher
/// durch `printableText(text, codeTable: CodeTableId.replacement)`
/// („Kasseneck - Drucker verbinden“, „waehlen“), das Modell wird danach ganz
/// auf ASCII gefaltet (jedes Zeichen ueber 0x7E wird `?`). So bleibt der Bon
/// auch auf einem Drucker mit anderer echter Tabelle lesbar, und npm und Dart
/// brechen dieselben Zeilen um. Am Bildschirm der Kasse bleibt der Katalogtext
/// unveraendert.
///
/// Bildschirm und Papier zeigen dasselbe Blatt: [printerCheckSheet] liefert
/// es im Zeilenmodell des Beleg-Blatts, [printerCheckSheetBytes] druckt genau
/// diese Zeilen.
///
/// Gemeinsamer Prueffall mit dem npm-Paket:
/// `expected/printer-check-sheet.{mm80,mm58,mm58-umbruch,mm58-pc437}.hex` und
/// `.lines.json`.
library;

import 'dart:math' show Random;
import 'dart:typed_data' show Uint8List;

import '../../enums/keck_paper_size.dart';
import '../../models/receipt_grid.dart' show wrapWords;
import '../../models/receipt_sheet.dart';
import '../kasse/texte.dart' show labelText, messageText;
import 'code_tables.dart';
import 'escpos/escpos.dart';
import 'printable.dart' show printableText;

/// Die Pruefzeile: dieselben Zeichen wie die Vorlage des Zeichensatz-Testblatts.
const String _pruefzeile = 'Ä Ö Ü ä ö ü ß €';

const int _minZahl = 10;
const int _maxZahl = 99;

/// Hoechstens so viele Zeichen des Modells kommen auf den Bon, gezaehlt nach
/// dem Druckbarmachen.
const int _modellMax = 64;

/// Die Zahl muss zweistellig sein: sie wird abgetippt und verglichen.
void _pruefeZahl(int number) {
  if (number < _minZahl || number > _maxZahl) {
    throw RangeError.range(number, _minZahl, _maxZahl, 'number', 'Die Pruefzahl muss von $_minZahl bis $_maxZahl gehen');
  }
}

final RegExp _steuerzeichen = RegExp(r'[\x00-\x1f\x7f]');
final RegExp _ueberAscii = RegExp(r'[^\x00-\x7e]', unicode: true);
final RegExp _randLeerzeichen = RegExp(r'^ +| +$');

/// Nur Leerzeichen an den Raendern weg (nicht `trim()`: npm und Dart sollen
/// gleich kuerzen).
String _ohneRandLeerzeichen(String text) => text.replaceAll(_randLeerzeichen, '');

/// Ueberschrift, Hinweis und Modell: ohne Zeichen, die nur einzelne Tabellen kennen.
String _druckbar(String text) => printableText(text, codeTable: CodeTableId.replacement);

/// Das Modell, wie es auf den Bon kommt: Steuerzeichen werden Leerzeichen
/// (ein `ESC p` im Namen oeffnete sonst die Lade), dann druckbar, dann ganz
/// ASCII (was danach noch ueber 0x7E liegt, etwa „é“, wird `?`: sonst stuende
/// es je Tabelle als anderes Byte da), zuletzt hoechstens 64 Zeichen.
String _modellZeile(String? model) {
  if (model == null) return '';
  final ascii = _druckbar(model.replaceAll(_steuerzeichen, ' ')).replaceAll(_ueberAscii, '?');
  final gekuerzt = _ohneRandLeerzeichen(ascii);
  return _ohneRandLeerzeichen(gekuerzt.length > _modellMax ? gekuerzt.substring(0, _modellMax) : gekuerzt);
}

/// Ein Block mit der Ausrichtung, in der ihn der Drucker setzt.
typedef _Eintrag = ({SheetLine block, PosAlign align});

List<_Eintrag> _eintraege({required int number, required KeckPaperSize paperSize, required String? model, required bool checkLine}) {
  _pruefeZahl(number);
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

  // Erst druckbar machen, dann umbrechen: der Umbruch zaehlt dann die Zeichen,
  // die auch gedruckt werden.
  List<_Eintrag> umbrochen(String text, PosAlign align, {bool bold = false}) =>
      [for (final t in wrapWords(text, breite)) zeile(t, align, bold: bold)];
  List<_Eintrag> mehrere(String text, PosAlign align, {bool bold = false}) => umbrochen(_druckbar(text), align, bold: bold);

  final liste = <_Eintrag>[
    ...mehrere(labelText('printer.check_title'), PosAlign.center, bold: true),
    zeile('', PosAlign.left),
    // Die ganze Zeile ist die Zelle der Zahl: doppelt breit und hoch, mittig.
    zeile('$number', PosAlign.center, bold: true, doubleSizeLead: breite),
    zeile('', PosAlign.left),
    zeile(_pruefzeile, PosAlign.center),
  ];
  final modell = _modellZeile(model);
  if (modell.isNotEmpty) liste.addAll(umbrochen(modell, PosAlign.center));
  if (checkLine) {
    liste.add(zeile('|${'-' * (breite - 2)}|', PosAlign.left));
    liste.addAll(mehrere(messageText('print.test_ruler_hint'), PosAlign.center));
  }
  return liste;
}

/// Der Pruefbon im Zeilenmodell des Beleg-Blatts -- dieselben Zeilen wie am
/// Papier. [number] ist die Pruefzahl von 10 bis 99 (sonst `RangeError`),
/// [model] das Modell des Druckers (`null` oder leer laesst die Zeile weg;
/// Steuerzeichen 0x00-0x1F und 0x7F werden Leerzeichen, dann druckbar und
/// ganz ASCII, „Café“ -> „Caf?“; gedruckt werden hoechstens 64 Zeichen),
/// [checkLine] die Linie ueber die volle Breite.
///
/// [codePage] ist Pflicht und aendert das Blatt nicht, nur die Bytes. Die
/// Geraete-Einstellung `codePage` (`PosCodePage`, Drahtwerte `CP1252`/`CP437`)
/// fuehrt [codeTableFromSetting] her: `cp1252` -> [CodeTableId.wpc1252],
/// `cp437` -> [CodeTableId.pc437], wie npm `'CP1252'`/`'CP437'` abbildet.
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
/// [0, 1) und ist fuer Tests austauschbar; Werte darunter oder darueber
/// werden auf diesen Bereich geklemmt (unter 0 die kleinste, ab 1 die
/// groesste Zahl), ein nicht endlicher Wert (`nan`, `infinity`) wirft
/// `RangeError`.
int nextPrinterCheckNumber(int? previous, {double Function()? random}) {
  final ausnahme = previous != null && previous >= _minZahl && previous <= _maxZahl ? previous : null;
  final anzahl = _maxZahl - _minZahl + 1 - (ausnahme == null ? 0 : 1);
  final wert = (random ?? Random().nextDouble)();
  if (!wert.isFinite) throw RangeError.value(wert, 'random', 'random muss eine endliche Zahl liefern');
  final index = (wert.clamp(0.0, 1.0) * anzahl).floor().clamp(0, anzahl - 1);
  final n = _minZahl + index;
  return ausnahme != null && n >= ausnahme ? n + 1 : n;
}
