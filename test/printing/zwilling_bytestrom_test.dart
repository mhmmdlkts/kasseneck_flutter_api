import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/enums/keck_paper_size.dart';
import 'package:kasseneck_api/enums/qr_print_mode.dart';
import 'package:kasseneck_api/models/receipt_layout.dart';
import 'package:kasseneck_api/models/print_paper.dart';
import 'package:kasseneck_api/src/printing/escpos/escpos.dart';

/// **Der Zwilling am Bytestrom.** Die bindende Zusage der beiden Pakete lautet:
/// derselbe Beleg, derselbe Bytestrom -- egal ob ihn das npm- oder das
/// Dart-Paket setzt. Geprueft wurde das bisher nur von Hand, mit einem Skript
/// neben dem Repo; damit war die Gleichheit eine Behauptung, die jede spaetere
/// Aenderung still brechen konnte. `tool/zwillinge.sh pruefen` deckt die
/// Vertragsdateien ab, nicht den Strom, und die gemeinsamen Pruef-Faelle
/// vergleichen Raster, Zeilen und Blatt -- alles Stufen VOR den Bytes.
///
/// Darum stehen die vier Digests unten **wortgleich** im npm-Paket
/// (`test/qr-bestandsschutz.test.ts` fuer die beiden ohne Marke,
/// `test/zwilling-bytestrom.test.ts` fuer alle vier). Wer in einem der beiden
/// Pakete am Druckweg dreht, macht dort oder hier rot -- und die CI beider
/// Repos faehrt diese Datei.
///
/// Die vier Digests sind mit dieser Fassung einmal neu gezogen worden: seither
/// traegt der Vorspann den Druckbereich des Blatts (`GS L` / `GS W`, acht
/// Bytes) -- ohne ihn mittelte der Drucker Bilder in SEINER Flaeche.
///
/// Ersatzdaten (23.10.2026, npm 1.14.0): der Golden-Beleg traegt statt
/// `ATU12345678` die pruefziffernrichtige `ATU12345675`; die vier Digests sind
/// darum mit dem npm-Paket neu gezogen (nur die UID-Zeile aendert sich).
///
/// Kleiner Beleg-QR (Dezember 2026): `auto` deckelt bei 4 statt 6; die vier
/// Digests sind mit dem npm-Paket neu gezogen. Gegenprobe dort: jeder Strom
/// unterscheidet sich vom vorherigen in genau einem Byte, der Modulgroesse
/// (`GS ( k 03 00 31 43 n`, 6 -> 4); mit `medium` kommen die alten heraus.
///
/// Grundlage ist die gezogene Vertragsdatei `sale-cash.lines.json`, also
/// buchstaeblich dasselbe Layout auf beiden Seiten. Der QR laeuft im nativen
/// Modus, weil nur der ohne gerastertes Bild auskommt und damit in beiden
/// Paketen aus derselben Quelle entsteht (das gerasterte Symbol baut jede Seite
/// mit ihrer eigenen QR-Bibliothek -- dort ist Byte-Gleichheit weder zugesagt
/// noch moeglich).
///
/// Die Marke ist bewusst mit dabei: ihr Raster entsteht beim Bauen im
/// npm-Paket und reist als Vertragsdatei ins Dart-Paket. Die Kette hat zwei
/// Glieder, und jedes hat seine eigene Pruefung -- hier steht das zweite:
/// `test/marke_test.dart` haelt Vertragsdatei gegen `lib/models/marke_daten.dart`
/// (verbiegt man `marke.json` um ein Bit, wird DORT rot, hier nicht -- selbst
/// nachgestellt), und dieser Digest haelt das Raster, das der Druckweg
/// wirklich benutzt, gegen das npm-Paket. Belegt: ein einzelnes gekipptes Bit
/// in `marke_daten.dart` macht genau den betroffenen Fall (80 mm mit Marke)
/// rot, die anderen drei bleiben gruen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final ReceiptLayout layout = ReceiptLayout.fromJson(jsonDecode(
      File('test/fixtures/vertrag/expected/sale-cash.lines.json').readAsStringSync()))!;

  Future<String> digest(KeckPaperSize size, {required bool marke}) async {
    final PrintPaper paper = PrintPaper(paperSize: size, profile: CapabilityProfile());
    await paper.setReceiptSheet(layout, brandMark: marke, qrMode: QrPrintMode.native);
    return sha256.convert(paper.bytes.expand((e) => e).toList()).toString();
  }

  test('58 mm ohne Marke: Byte fuer Byte wie das npm-Paket', () async {
    expect(await digest(KeckPaperSize.mm58, marke: false),
        '9f0d9a570d0b6ac0235c5171555e5632e07f70cccae93891372710e7a1e08fa7');
  });

  test('80 mm ohne Marke: Byte fuer Byte wie das npm-Paket', () async {
    expect(await digest(KeckPaperSize.mm80, marke: false),
        'e8c56b3c95c2148d534bd117576f9696dee717f0e5b90668813539d1aca6734f');
  });

  test('58 mm mit Marke: Byte fuer Byte wie das npm-Paket', () async {
    expect(await digest(KeckPaperSize.mm58, marke: true),
        '04cc0d3a12b5490a8c889ffb62f9c1a5b8bfd1d378f1593a3423147eac17c9a1');
  });

  // Marke auf 80 mm (11.47.0): dasselbe Mass wie auf 58 mm, 234 x 34 statt 352 x 51; nur dieser
  // Digest ist neu gezogen. Derselbe Wert steht in `test/zwilling-bytestrom.test.ts` (npm 1.56.0).
  test('80 mm mit Marke: Byte fuer Byte wie das npm-Paket', () async {
    expect(await digest(KeckPaperSize.mm80, marke: true),
        '710c9dc18958cad4566bfde148c6eeec32213dc751c23e5fb96038b2cb8511ad');
  });

  // Bon der Schicht mit fetter Spaltenzeile („Bleibt in der Kassenlade“, Wechselgeld 11.2.0):
  // der einzige Weg, auf dem eine Spaltenzeile fett gedruckt wird. Ohne Marke;
  // dieselben Digests stehen im npm-Paket.
  //
  // Trinkgeld „genommen“ statt „schon genommen“ (npm 1.37.0, Inhaber
  // 12.11.2026): der Bon traegt die kuerzere Zeile, beide Digests sind mit dem
  // Vertrag neu gezogen (`test/zwilling-bytestrom.test.ts` im npm-Paket).
  final ReceiptLayout schichtBon = ReceiptLayout.fromJson(jsonDecode(
      File('test/fixtures/vertrag/expected/shift-close-take-out.lines.json').readAsStringSync()))!;

  Future<String> schichtDigest(KeckPaperSize size) async {
    final PrintPaper paper = PrintPaper(paperSize: size, profile: CapabilityProfile());
    await paper.setReceiptSheet(schichtBon, brandMark: false, qrMode: QrPrintMode.native);
    return sha256.convert(paper.bytes.expand((e) => e).toList()).toString();
  }

  test('Z-Bon mit Entnahme, 58 mm: Byte fuer Byte wie das npm-Paket', () async {
    expect(await schichtDigest(KeckPaperSize.mm58), '68c12b1750eb7b0b919ccbbc22ee59ba6e5345251ffa192d7325caaab46b3bac');
  });

  test('Z-Bon mit Entnahme, 80 mm: Byte fuer Byte wie das npm-Paket', () async {
    expect(await schichtDigest(KeckPaperSize.mm80), '465e61f5d112a2268a3273aa69a7df2a18a947f07ac2ce6aeb7f43969266751c');
  });
}
