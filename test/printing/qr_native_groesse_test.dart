import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/enums/keck_paper_size.dart';
import 'package:kasseneck_api/enums/qr_print_mode.dart';
import 'package:kasseneck_api/models/print_paper.dart';
import 'package:kasseneck_api/models/receipt_layout.dart';
import 'package:kasseneck_api/src/printing/escpos/escpos.dart';
import 'package:kasseneck_api/src/printing/qr_groesse.dart';

import '../helpers/test_receipts.dart';

/// Der native QR-Weg mit gerechneter Modulgroesse.
///
/// Reale RKSV-Nutzlast, 57 Module, Ruhezone: mit den bisherigen sechs Punkten
/// je Modul 390 Druckpunkte breit — auf einem 58-mm-Drucker (384) druckte das
/// Geraet **gar nichts**. Genau dieser Fall ist hier festgenagelt.

/// Ein Beleg-QR in der Groessenordnung, die im Betrieb wirklich vorkommt.
const String echterQr =
    '_R1-AT1_Demo-Kassa-01_AT0_2026-09-11T12:34:56_10,00_0,00_0,00_0,00_0,00_'
    'qVTG5xZ8kQA=_a1b2c3d4_wO4NfGk2pLQ=_hIRFbbuAUUk9j7t0lwdZQtVUqbLfOyvF6Qr8zZ3+'
    'kTs5bwWJmn0PxYuAeD2cRiVgKlNpHXtMEoS4UvCa7dIB==';

PrintPaper papier([KeckPaperSize size = KeckPaperSize.mm58]) =>
    PrintPaper(paperSize: size, profile: CapabilityProfile());

List<int> flach(PrintPaper p) => p.bytes.expand((e) => e).toList();

/// Das Argument des Befehls "Modulgroesse" (`GS ( k … 31 43 n`).
int? modulgroesseByte(PrintPaper p) {
  final List<int> b = flach(p);
  for (int i = 0; i + 1 < b.length; i++) {
    if (b[i] == 0x31 && b[i + 1] == 0x43) return b[i + 2];
  }
  return null;
}

bool enthaelt(List<int> heu, List<int> nadel) {
  for (int i = 0; i + nadel.length <= heu.length; i++) {
    bool treffer = true;
    for (int j = 0; j < nadel.length; j++) {
      if (heu[i + j] != nadel[j]) {
        treffer = false;
        break;
      }
    }
    if (treffer) return true;
  }
  return false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('gerechnete Modulgroesse am nativen Befehl', () {
    test('kurze Nutzlast: ohne Wahl 4, mit medium der fruehere Wert 6', () {
      final PrintPaper p = papier();
      p.addQrCode('TESTQRDATA');
      expect(modulgroesseByte(p), 4);
      expect(p.qrError, isNull);
      expect(p.qrFallback, isNull);

      final PrintPaper mittel = papier();
      mittel.addQrCode('TESTQRDATA', moduleSize: QrModuleSize.medium);
      expect(modulgroesseByte(mittel), 6);
    });

    test('realer Beleg-QR auf 58 mm: ohne Wahl 4; mit medium 5 statt 6 — und damit ueberhaupt ein QR', () {
      final PrintPaper p = papier();
      p.addQrCode(echterQr);
      expect(modulgroesseByte(p), 4);
      expect(p.qrError, isNull);
      expect(p.qrFallback, isNull);

      final PrintPaper mittel = papier();
      mittel.addQrCode(echterQr, moduleSize: QrModuleSize.medium);
      expect(modulgroesseByte(mittel), 5);
      expect(mittel.qrError, isNull);
      expect(mittel.qrFallback, isNull);
    });

    test('derselbe QR auf 80 mm: ohne Wahl 4, mit medium 6', () {
      final PrintPaper p = papier(KeckPaperSize.mm80);
      p.addQrCode(echterQr);
      expect(modulgroesseByte(p), 4);

      final PrintPaper mittel = papier(KeckPaperSize.mm80);
      mittel.addQrCode(echterQr, moduleSize: QrModuleSize.medium);
      expect(modulgroesseByte(mittel), 6);
    });

    test('ausdruecklich gewaehlte Groesse deckelt, hebt aber nicht an', () {
      final PrintPaper klein = papier();
      klein.addQrCode('TESTQRDATA', moduleSize: QrModuleSize.small);
      expect(modulgroesseByte(klein), 4);

      final PrintPaper gross = papier();
      gross.addQrCode('TESTQRDATA', moduleSize: QrModuleSize.large);
      expect(modulgroesseByte(gross), 8);

      // Auf 58 mm passt der echte QR auch mit `gross` nur mit 5.
      final PrintPaper eng = papier();
      eng.addQrCode(echterQr, moduleSize: QrModuleSize.large);
      expect(modulgroesseByte(eng), 5);
    });

    test('eine fest uebergebene QRSize wird nicht angetastet', () {
      // Der Weg fuer Aufrufer, die genau wissen, was sie tun — er darf nicht
      // heimlich nachrechnen, sonst waere er wertlos.
      final PrintPaper p = papier();
      p.addQrCode(echterQr, size: QRSize.size6);
      expect(modulgroesseByte(p), 6);
    });

    test('unter der Mindestgroesse wird gedruckt und gemeldet', () {
      final PrintPaper p = papier();
      p.addQrCode('X' * 600); // 93 Module -> 3 Punkte
      expect(modulgroesseByte(p), 3);
      expect(p.qrError, isNull);
      expect(p.qrFallback, isNotNull);
      expect(p.qrFallback, contains('3'));
    });

    test('nativ unmoeglich: kein stiller Ausfall, sondern ein gemeldeter', () {
      // Direkt gerufen kann dieser Weg kein Bild drucken (synchron) — er sagt
      // es und legt die Belegdaten in Klarschrift aufs Papier.
      final PrintPaper p = papier();
      p.addQrCode('X' * 1000); // 121 Module -> passt auch mit 3 nicht
      expect(modulgroesseByte(p), isNull);
      expect(p.qrError, isNotNull);
    });
  });

  group('Notausgang am Beleg', () {
    test('zu breites Symbol wird als Bild gedruckt statt gar nicht', () async {
      final PrintPaper p = papier();
      await p.setKeckReceipt(buildReceipt(qr: 'X' * 1000), qrMode: QrPrintMode.native);
      // GS v 0 — der Rasterbild-Befehl. Kein GS ( k.
      expect(enthaelt(flach(p), [0x1D, 0x76, 0x30]), isTrue);
      expect(enthaelt(flach(p), [0x1D, 0x28, 0x6B]), isFalse);
      expect(p.qrFallback, isNotNull, reason: 'die Kasse muss den Wechsel erfahren');
      expect(p.qrError, isNull, reason: 'der QR steht ja auf dem Papier');
    });

    test('passt es nativ, wird nicht ausgewichen', () async {
      final PrintPaper p = papier();
      await p.setKeckReceipt(buildReceipt(qr: echterQr), qrMode: QrPrintMode.native);
      expect(enthaelt(flach(p), [0x1D, 0x28, 0x6B]), isTrue);
      expect(p.qrFallback, isNull);
      expect(p.qrError, isNull);
    });

    test('reset raeumt den Ausweich-Hinweis mit ab', () async {
      final PrintPaper p = papier();
      await p.setKeckReceipt(buildReceipt(qr: 'X' * 1000), qrMode: QrPrintMode.native);
      expect(p.qrFallback, isNotNull);
      await p.setKeckReceipt(buildReceipt(), qrMode: QrPrintMode.native);
      expect(p.qrFallback, isNull, reason: 'sonst klebt der Hinweis am naechsten Beleg');
    });
  });

  group('Modell 1', () {
    test('nativeModel1 stellt den Modellbefehl voran', () async {
      final PrintPaper p = papier();
      await p.setKeckReceipt(buildReceipt(), qrMode: QrPrintMode.nativeModel1);
      // GS ( k 04 00 31 41 49 00 — Funktion 165, Modell 1.
      expect(enthaelt(flach(p), [0x1D, 0x28, 0x6B, 0x04, 0x00, 0x31, 0x41, 0x31, 0x00]), isTrue);
    });

    test('der bisherige native Weg schickt weiterhin gar keinen Modellbefehl', () async {
      // Haette `native` ploetzlich Modell 2 gewaehlt, waere das eine stille
      // Umstellung an jedem Bestandsgeraet.
      final PrintPaper p = papier();
      await p.setKeckReceipt(buildReceipt(), qrMode: QrPrintMode.native);
      expect(enthaelt(flach(p), [0x1D, 0x28, 0x6B, 0x04, 0x00, 0x31, 0x41]), isFalse);
    });

    test('Modell 1 nimmt dieselbe gerechnete Modulgroesse', () {
      final PrintPaper p = papier();
      p.addQrCode(echterQr, model1: true);
      expect(modulgroesseByte(p), 4);

      final PrintPaper mittel = papier();
      mittel.addQrCode(echterQr, model1: true, moduleSize: QrModuleSize.medium);
      expect(modulgroesseByte(mittel), 5);
    });
  });

  group('Vorgabe = klein (Dezember 2026)', () {
    // Die Kassen bieten `klein` als Probedruck an; die Vorgabe muss genau
    // dieselben Bytes ergeben, nativ wie als Bild, auf beiden Papieren.
    ReceiptLayout layoutMit(String nutzlast, KeckPaperSize size) {
      final Map<String, dynamic> roh = jsonDecode(
          File('test/fixtures/vertrag/expected/sale-cash.lines.json').readAsStringSync()) as Map<String, dynamic>;
      for (final dynamic z in roh['lines'] as List<dynamic>) {
        if ((z as Map<String, dynamic>)['kind'] == 'qr') z['data'] = nutzlast;
      }
      roh['paperSize'] = size.name;
      return ReceiptLayout.fromJson(roh)!;
    }

    Future<List<int>> blattBytes(ReceiptLayout layout, KeckPaperSize size, QrPrintMode modus,
        {QrModuleSize? groesse}) async {
      final PrintPaper p = papier(size);
      if (groesse == null) {
        await p.setReceiptSheet(layout, qrMode: modus);
      } else {
        await p.setReceiptSheet(layout, qrMode: modus, qrModuleSize: groesse);
      }
      return flach(p);
    }

    for (final KeckPaperSize size in [KeckPaperSize.mm58, KeckPaperSize.mm80]) {
      test('${size.name}: auto druckt Byte fuer Byte wie small, nativ und als Bild', () async {
        final String rksv = 'X' * 193;
        final ReceiptLayout layout = layoutMit(rksv, size);
        for (final QrPrintMode modus in [QrPrintMode.native, QrPrintMode.imageRaster]) {
          expect(await blattBytes(layout, size, modus),
              await blattBytes(layout, size, modus, groesse: QrModuleSize.small),
              reason: '${size.name} ${modus.name}');
        }
        final PrintPaper nativ = papier(size);
        await nativ.setReceiptSheet(layout, qrMode: QrPrintMode.native);
        expect(modulgroesseByte(nativ), 4);
        // Als Bild ganze 4 Punkte je Modul: (57 + 8) * 4 = 260, kein krummer Massstab.
        final List<int> bild = await blattBytes(layout, size, QrPrintMode.imageRaster);
        int i = -1;
        for (int k = 0; k + 3 < bild.length; k++) {
          if (bild[k] == 0x1D && bild[k + 1] == 0x76 && bild[k + 2] == 0x30 && bild[k + 3] == 0x00) {
            i = k;
            break;
          }
        }
        expect(i, greaterThanOrEqualTo(0), reason: 'GS v 0 fehlt');
        expect(bild[i + 6] + (bild[i + 7] << 8), 260);
        expect(bild[i + 4] + (bild[i + 5] << 8), (260 / 8).ceil());
      });
    }
  });

  group('Durchreichen bis zum Aufrufer', () {
    test('die gewaehlte Groesse kommt am QR an', () async {
      final PrintPaper p = papier();
      await p.setKeckReceipt(buildReceipt(),
          qrMode: QrPrintMode.native, qrModuleSize: QrModuleSize.small);
      expect(modulgroesseByte(p), 4);
    });
  });
}
