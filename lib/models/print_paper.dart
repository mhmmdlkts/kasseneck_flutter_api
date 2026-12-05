import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:kasseneck_api/enums/keck_paper_size.dart';
import 'package:kasseneck_api/models/receipt_sheet.dart';
import 'package:kasseneck_api/models/receipt_layout.dart';
import 'package:kasseneck_api/models/kasseneck_receipt.dart';
import 'package:kasseneck_api/models/logo_raster.dart';
import 'package:kasseneck_api/models/brand_mark.dart';
import 'package:kasseneck_api/src/printing/escpos/escpos.dart';
import 'package:my_pos/models/my_pos_paper.dart';
import 'package:qr/qr.dart';

import '../enums/credit_card_provider.dart';
import '../enums/qr_print_mode.dart';
import '../enums/vat_rate.dart';
import '../enums/voucher_action.dart';
import '../enums/voucher_type.dart';
import '../services/vienna_time.dart';
import '../src/printing/code_tables.dart' show CodeTableId;
import '../src/printing/printable.dart' show printableText;
import '../src/printing/qr_groesse.dart';
import '../src/receipt/aufdruck.dart'
    show belegartBlock, steuerhinweisText, istNurRechnungszahlung, nacherfassungBlock, rechnungszahlungBezuege, signaturausfallBlock, warnrahmen;
import '../src/receipt/einzug.dart';
import '../src/receipt/pfand_bon.dart';
import '../src/receipt/sumup_cloud.dart' show sumupCloudLines;
import '../src/kasse/gutschein_wunsch.dart' show artOderNull;
import '../src/kasse/zusaetze.dart' show isValidAddOnAt;
import '../src/receipt/gutschein_bon.dart';
import '../src/vat_math.dart';
import 'kasseneck_item.dart';
import 'receipt_grid.dart' show wrapWords;

import 'keck_voucher.dart';


/// Firmenlogo fuer den Druck: Stufe, Pixelmass des Originals und das fertige
/// Rasterbild aus [logoRaster] (Zwilling von `PrintLogo` im npm-Paket).
class PrintLogo {
  final SheetLogoSize size;
  final int pixelWidth;
  final int pixelHeight;
  final LogoRaster raster;
  const PrintLogo({required this.size, required this.pixelWidth, required this.pixelHeight, required this.raster});
}

class PrintPaper {
  final KeckPaperSize paperSize;
  final List<Map<String, dynamic>> commands = [];
  final EscPosGenerator generator;
  List<Uint8List> bytes = [];
  final MyPosPaper myPosPaper = MyPosPaper();

  /// Die im Drucker-Wizard gewaehlte Code-Tabelle dieses Druckers. `null`
  /// (keine Wahl) druckt wie bis 10.0: Tabelle 16 und `EUR` statt `€`, Byte
  /// fuer Byte gleich. Mit Wahl sagt jede Zeile `ESC t` dieser Tabelle an und
  /// traegt ihre Bytes (Zwilling von `escPosLayoutBytes(..., { codeTable })`).
  final CodeTableId? codeTable;

  PrintPaper({required this.paperSize, required CapabilityProfile profile, this.codeTable})
      : generator = EscPosGenerator(paperSize.paperSize, profile) {
    // Nur einmal im Erzeuger hinterlegen (dessen `_codeTable`-Feld) --
    // `generator.reset()` liest sie von dort und schickt sie bei jedem
    // Reset von selbst wieder mit. Die Rueckgabe hier wird bewusst
    // verworfen: `reset()` gleich danach leert `bytes` ohnehin.
    generator.setGlobalCodeTable(codeTable?.name ?? 'CP1252');
    reset();
  }

  void addBytes(Uint8List byte) {
    bytes.add(byte);
    // myPosPaper does not support raw bytes
  }

  void addText(String text, {PosStyles styles = const PosStyles()}) {
    // ESC/POS kodiert per latin1 -> Zeichen > 0xFF wuerden werfen und den
    // gesamten Druck abbrechen. Daher fuer den Generator entschaerfen; MyPos
    // vertraegt Unicode und bekommt den Originaltext.
    bytes.add(Uint8List.fromList(generator.text(_printable(text), styles: styles)));
    myPosPaper.addText(text, alignment: styles.myposAlign);
  }

  /// Macht Text fuer den ESC/POS-Drucker sicher (siehe [printableText]):
  /// gaengige Zeichen auf ein ASCII-Aequivalent, Latin-1 bleibt, alles andere
  /// '?' -- der Druck laeuft durch statt komplett auszufallen. Mit gewaehlter
  /// [codeTable] bleibt `€`, wo die Tabelle es hat, und fehlende Zeichen
  /// werden Ersatzbuchstaben.
  String _printable(String text) => printableText(text, codeTable: codeTable);

  /// Papierschnitt: fuenf Leerzeilen, dann `GS V 0` ([PosCutMode.full]) bzw.
  /// `GS V 1` ([PosCutMode.partial]) -- wie `escPosCut` im npm-Paket.
  void addCut({PosCutMode mode = PosCutMode.full}) {
    bytes.add(Uint8List.fromList(generator.cut(mode: mode)));
    // myPosPaper does not support cut
  }

  void addFeed({int lines = 1}) {
    if (lines < 1) {
      lines = 1;
    }
    bytes.add(Uint8List.fromList(generator.feed(lines)));
    myPosPaper.addSpace(lines);
  }

  void addReverseFeed({int lines = 1}) {
    if (lines < 1) {
      lines = 1;
    }
    bytes.add(Uint8List.fromList(generator.reverseFeed(lines)));
    // myPosPaper does not support reverse feed
  }

  void addFullHorizontalLine({String ch = '-'}) {
    bytes.add(Uint8List.fromList(generator.hr(ch: ch)));
    myPosPaper.addText(ch * 32, alignment: PrinterAlignment.left);
  }

  Future<void> addImage(RasterImage image, {PosAlign align = PosAlign.center}) async {
    final RasterImage flat = compositeOnWhite(image);
    bytes.add(Uint8List.fromList(generator.imageRaster(flat)));
    final pngBytes = await encodePng(flat);
    myPosPaper.addImage(pngBytes);
  }

  Future<void> addBase64Image(String base64, {PosAlign align = PosAlign.center}) async {
    final image = await decodePng(base64Decode(base64));
    await addImage(image, align: align);
  }

  Future<void> addUint8ListImage(Uint8List image, {PosAlign align = PosAlign.center}) async {
    final img = await decodePng(image);
    await addImage(img, align: align);
  }

  /// Der QR-Code, der auf diesem Beleg nicht entstehen konnte — `null`, solange
  /// alles gut ging. Der QR ist gesetzlich gefordert; ein Aufrufer, der den
  /// Bon nachdrucken oder den Beleg elektronisch ausgeben will, muss davon
  /// erfahren, ohne den Bytestrom zu durchsuchen. Wird von [reset] geleert.
  String? qrError;

  /// Der QR steht auf dem Papier, aber nicht so, wie eingestellt -- `null`,
  /// solange nichts abgewichen ist. Zwei Faelle, beide mit Grund im Text:
  /// das Symbol war fuer den nativen Befehl zu breit und wurde als **Bild**
  /// gedruckt, oder es passte nur unter der Mindest-Modulgroesse.
  ///
  /// Getrennt von [qrError], weil die beiden verschiedene Handlungen
  /// ausloesen: [qrError] heisst "Beleg ohne QR, nachdrucken oder
  /// elektronisch ausgeben", [qrFallback] heisst "gedruckt, aber der
  /// eingestellte Weg taugt fuer dieses Geraet nicht" -- die Kasse kann es dem
  /// Chef sagen und den Weg dauerhaft umstellen. Wird von [reset] geleert.
  String? qrFallback;

  /// Nativer QR-Befehl. Die Nutzlast wird ausdruecklich **nicht** durch
  /// [_printable] geschickt: der QR traegt Daten, keine Schrift. Ein durch '?'
  /// ersetztes Zeichen ergaebe einen QR, der sich sauber lesen laesst und
  /// trotzdem nicht mehr zum signierten Beleg passt — falsche Daten sind
  /// schlimmer als keine. Kodiert wird UTF-8 (siehe [QRCode]).
  /// Den QR im eingestellten Modus setzen -- die **eine** Stelle, an der aus
  /// einer Nutzlast Druckbefehle werden. Beide Wege (Zeilenmodell und der alte
  /// Bauer) gehen hier durch, damit ein neuer Modus nicht an einem von beiden
  /// vorbeigeht.
  ///
  /// [blattAnteil] ist die Breite, die das Blatt dem QR gibt ([SheetQr]).
  /// Gesetzt misst der Bildweg daran statt an festen 280 Pixeln:
  /// [renderQrMatrix] rastert samt Ruhezone (4 Module je Seite) mit
  /// `floor(size / (module + 8))` Punkten je Modul, und das Blatt rechnet
  /// `(module + 8) * punkte` -- mit `size = round(anteil * druckPunkte)` ist
  /// die GS-v-0-Breite also genau die des Blatts, wie npm `escPosQrRaster`.
  /// Die Untergrenze von 2 Punkten in [renderQrMatrix] greift dabei nie: ein
  /// Punkt je Modul hiesse mehr als 192 Module samt Ruhezone, das groesste
  /// QR-Symbol hat 177.
  Future<void> _qrNachModus(String nutzlast, QrPrintMode modus,
      {QrModuleSize groesse = QrModuleSize.auto, double? blattAnteil}) async {
    final int bildGroesse = blattAnteil == null ? 280 : (blattAnteil * paperSize.printWidthDots).round();
    switch (modus) {
      case QrPrintMode.imageRaster:
        await addQrCodeAsImage(nutzlast, raster: true, size: bildGroesse);
      case QrPrintMode.imageBitImage:
        await addQrCodeAsImage(nutzlast, raster: false, size: bildGroesse);
      case QrPrintMode.native:
      case QrPrintMode.nativeModel1:
        // Der Notausgang: passt das Symbol nativ auch mit der Ausnahmegroesse
        // nicht aufs Papier, druckt der Drucker es GAR NICHT -- er schneidet
        // nicht ab, er laesst weg. Ein Pflichtbeleg ohne QR ist der
        // schlechteste aller Ausgaenge, also geht der QR hier als Bild hinaus
        // und der Aufrufer erfaehrt es ueber [qrFallback].
        final QrSizing mass = QrMetrics.forPayload(
          payload: nutzlast,
          paperWidthDots: paperSize.printWidthDots,
          moduleSize: groesse,
        );
        if (nutzlast.isNotEmpty && !mass.fits) {
          qrFallback = 'QR mit ${mass.modules} Modulen passt nativ nicht auf '
              '${paperSize.mm} mm (${paperSize.printWidthDots} Punkte) -- als Bild gedruckt';
          // Mit Blatt-Anteil so gross, wie das Blatt den Ausweich setzt
          // (npm: `escPosQrRaster` mit demselben Deckel).
          await addQrCodeAsImage(nutzlast, raster: true, size: bildGroesse);
          return;
        }
        addQrCode(nutzlast,
            moduleSize: groesse, model1: modus == QrPrintMode.nativeModel1, myPosSize: bildGroesse);
    }
  }

  /// Nativer QR-Befehl mit **gerechneter** Modulgroesse.
  ///
  /// [size] setzt die Groesse fest und schaltet die Rechnung ab -- fuer
  /// Aufrufer, die genau wissen, was ihr Geraet kann. Ohne [size] entscheidet
  /// [QrMetrics]: so gross wie moeglich, gedeckelt durch [moduleSize]. Vorher stand
  /// hier fest `QRSize.size6`, unabhaengig von der Papierbreite; ein Beleg-QR
  /// mit realer Nutzlast (57 Module) wurde damit 390 Punkte breit und
  /// verschwand auf jedem 58-mm-Drucker (384 Punkte) spurlos.
  ///
  /// [model1] waehlt den aelteren Symboltyp, siehe [QRCode].
  ///
  /// Fehlerkorrektur ist **M** -- dieselbe Stufe wie Blatt, ePOS und Bildweg.
  /// Mit der Generator-Vorgabe L haette der Drucker bei mancher Nutzlast ein
  /// kleineres Symbol gesetzt, als das Blatt ihm Platz gibt.
  ///
  /// [myPosSize] ist die Bildbreite fuer den myPOS-Terminaldruck, der den
  /// QR selbst rendert; Vorgabe 280 wie bisher.
  void addQrCode(String data,
      {QRSize? size,
      QrModuleSize moduleSize = QrModuleSize.auto,
      bool model1 = false,
      int myPosSize = 280}) {
    if (data.isEmpty) {
      _qrAusfall(data, 'leere Nutzlast');
      return;
    }
    QRSize gewaehlt;
    if (size != null) {
      gewaehlt = size;
    } else {
      final QrSizing mass = QrMetrics.forPayload(
        payload: data,
        paperWidthDots: paperSize.printWidthDots,
        moduleSize: moduleSize,
      );
      if (!mass.fits) {
        // Synchron gerufen bleibt hier kein Bildweg -- der Aufrufer bekommt
        // den Ausfall gemeldet und die Belegdaten in Klarschrift. Ueber
        // [_qrNachModus] kommt es dazu nicht, der weicht vorher aufs Bild aus.
        _qrAusfall(data,
            'QR mit ${mass.modules} Modulen ist fuer ${paperSize.mm} mm zu breit');
        return;
      }
      if (mass.belowMinimum) {
        qrFallback = 'QR mit ${mass.modules} Modulen passt nur mit '
            '${mass.moduleDots} Punkten je Modul -- unter dem Mindestmass von '
            '${QrMetrics.minModuleDots}';
      }
      gewaehlt = QRSize(mass.moduleDots!);
    }
    try {
      bytes.add(Uint8List.fromList(
          generator.qrcode(data, size: gewaehlt, cor: QRCorrection.M, model1: model1)));
      myPosPaper.addQrCode(data, size: myPosSize);
    } catch (e) {
      _qrAusfall(data, e);
    }
  }

  /// Ein QR, der nicht entstehen konnte, wird **sichtbar** — nicht
  /// verschwiegen und nicht mit einem Abbruch bezahlt.
  ///
  /// Abwaegung: Ein Abbruch haelt die Kasse an, waehrend ein Kunde davor
  /// steht, und hilft dem Beleg nicht — der ist an dieser Stelle laengst
  /// signiert und im DEP, kein Papier macht ihn nicht rechtmaessiger. Ein
  /// stiller Ausfall wiederum liefert einen Pflichtbeleg, der vollstaendig
  /// aussieht und keiner ist; er faellt niemandem auf und laesst sich hinterher
  /// nicht mehr zuordnen. Also: der Bon laeuft durch, traegt aber einen
  /// Aufdruck und die Belegdaten in Klarschrift, sodass der Kassier den Ausfall
  /// sieht und der Inhalt trotzdem auf dem Papier steht. [qrError] meldet
  /// dasselbe an den Aufrufer.
  void _qrAusfall(String data, Object grund) {
    qrError = grund.toString();
    if (kDebugMode) print('QR-Code nicht druckbar: $grund');
    addFeed();
    addText('!! QR-CODE FEHLT !!', styles: PosStyles(align: PosAlign.center, bold: true));
    if (data.isEmpty) return;
    addText('Belegdaten:', styles: PosStyles(align: PosAlign.center));
    final int breite = paperSize.defaultCharCount;
    for (int i = 0; i < data.length; i += breite) {
      final int ende = i + breite;
      addText(data.substring(i, ende > data.length ? data.length : ende));
    }
  }

  /// QR als Bild. [raster] true → GS v 0 (imageRaster), false → ESC * (image).
  /// Welcher Befehl funktioniert, hängt vom Drucker ab — daher umschaltbar.
  ///
  /// Der QR wird direkt aus der Modul-Matrix gerastert: jedes Modul wird auf ein
  /// ganzzahliges `scale×scale`-Quadrat abgebildet (rein schwarz/weiss, kein
  /// Anti-Aliasing). Dadurch sind die Kanten scharf per Konstruktion und das
  /// Bild ist deutlich kleiner/schneller ueber Bluetooth als der fruehere
  /// QrPainter→PNG-Roundtrip.
  Future<void> addQrCodeAsImage(String data, {int size = 280, bool raster = true}) async {
    if (data.isEmpty) {
      _qrAusfall(data, 'leere Nutzlast');
      return;
    }
    try {
      final RasterImage img = renderQrMatrix(data, size: size);
      bytes.add(Uint8List.fromList(
        raster ? generator.imageRaster(img) : generator.image(img),
      ));
      myPosPaper.addImage(await encodePng(img));
    } catch (e) {
      // Frueher endete der Fehler hier in einem kDebugMode-print: im Release
      // entstand ein Pflichtbeleg ohne QR, ohne jedes Signal.
      _qrAusfall(data, e);
    }
  }

  /// Rastert die QR-Modul-Matrix von [data] in ein reines schwarz/weiss-Bild
  /// (RGBA, Werte nur 0 oder 255 — kein Anti-Aliasing, keine Graustufen).
  ///
  /// Quiet-Zone = 4 Module rundum. Der ganzzahlige Modul-Scale wird aus [size]
  /// abgeleitet (`floor`, mind. 2, max. 64), sodass jedes Modul exakt
  /// `scale×scale` Pixel belegt. Ergebnis ist quadratisch mit Kantenlaenge
  /// `(moduleCount + 8) * scale`.
  static RasterImage renderQrMatrix(String data, {int size = 280}) {
    final QrCode qr = QrCode.fromData(
      data: data,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final QrImage qi = QrImage(qr);
    final int n = qr.moduleCount;
    const int quiet = 4; // Module Quiet-Zone rundum
    final int full = n + quiet * 2;
    final int scale = (size / full).floor().clamp(2, 64);
    final int dim = full * scale;

    final RasterImage img = RasterImage.filled(dim, dim, 255, 255, 255, 255);
    for (int r = 0; r < n; r++) {
      for (int c = 0; c < n; c++) {
        if (!qi.isDark(r, c)) continue;
        final int x0 = (c + quiet) * scale;
        final int y0 = (r + quiet) * scale;
        for (int dy = 0; dy < scale; dy++) {
          int idx = ((y0 + dy) * dim + x0) * 4;
          for (int dx = 0; dx < scale; dx++) {
            img.rgba[idx] = 0; // R
            img.rgba[idx + 1] = 0; // G
            img.rgba[idx + 2] = 0; // B
            img.rgba[idx + 3] = 255; // A (voll deckend schwarz)
            idx += 4;
          }
        }
      }
    }
    return img;
  }

  void reset() {
    bytes.clear();
    qrError = null;
    qrFallback = null;
    // `generator.reset()` schickt die Codepage schon von selbst mit (sie
    // steht seit dem Konstruktor im `_codeTable`-Feld des Erzeugers) -- ein
    // zweiter, expliziter `setGlobalCodeTable`-Aufruf hier verdoppelte sie im
    // Vorspann bei jedem Reset nach dem allerersten (letzter Byte-
    // Unterschied zum JS-Zwilling).
    bytes.add(Uint8List.fromList(generator.reset()));
    myPosPaper.commands.clear();
  }

  /// Eine Zeile des Aufdrucks im Rueckfall: Banner zwischen zwei
  /// `=`-Rahmenzeilen (wie im Raster), Text zentriert.
  void _aufdruckZeile(LayoutLine z) {
    switch (z) {
      case LayoutBannerLine():
        addFullHorizontalLine(ch: '=');
        addText(z.text, styles: PosStyles(align: PosAlign.center, bold: true));
        addFullHorizontalLine(ch: '=');
      case LayoutTextLine():
        addText(z.text, styles: PosStyles(align: PosAlign.center, bold: z.bold));
      case LayoutSpaceLine():
        addFeed();
      default:
        break;
    }
  }

  /// Veraltet: nur noch Rueckfall fuer Backends vor npm 0.9.0; neue Oberflaechen nutzen [setReceiptSheet] bzw. `KeckReceiptSheetWidget`.
  ///
  /// [cut] und [cutMode] wie bei [setReceiptSheet].
  Future setKeckReceipt(KasseneckReceipt receipt,
      {QrPrintMode qrMode = QrPrintMode.imageRaster,
      QrModuleSize qrModuleSize = QrModuleSize.auto,
      bool cut = true,
      PosCutMode cutMode = PosCutMode.full}) async {
    reset();

    // Warnrahmen ueber allem (wie im Server-Layout): ein Beleg einer
    // Testkasse oder mit Test-Signatur darf nie wie ein gueltiger aussehen.
    for (final b in warnrahmen(receipt)) {
      _aufdruckZeile(b);
    }

    if (receipt.logo != null) {
      // Ein Logo ist Zierde, der Beleg ist Pflicht. Die Bytes stammen aus
      // einem HTTP-Abruf, der nur den Status prueft (LogoService) -- eine
      // Fehlerseite vom CDN, ein abgebrochener Download oder ein falscher
      // Content-Type kamen bisher ungefangen aus decodePng zurueck und rissen
      // den gesamten Beleg mit, samt des gesetzlich vorgeschriebenen
      // QR-Codes, der erst viel weiter unten entsteht.
      try {
        final RasterImage image = await decodePng(receipt.logo!);
        final RasterImage resized = resizeWidth(image, paperSize.imageWidth);
        await addImage(resized);
        addFeed();
      } catch (e) {
        if (kDebugMode) print('Logo nicht druckbar, Beleg laeuft ohne: $e');
      }
    }

    // Geschaeftsname fett ueber dem rechtlichen Namen, der dann normal steht (wie das Server-Layout).
    final geschaeftsname = receipt.tradeNameForHeader;
    if (geschaeftsname != null) addText(geschaeftsname, styles: PosStyles(align: PosAlign.center, bold: true));
    addText(receipt.companyName, styles: PosStyles(align: PosAlign.center, bold: geschaeftsname == null));
    addText(receipt.street, styles: PosStyles(align: PosAlign.center));
    addText('${receipt.zip} ${receipt.city}', styles: PosStyles(align: PosAlign.center));
    addText(receipt.taxInfo, styles: PosStyles(align: PosAlign.center));
    addText(receipt.phone, styles: PosStyles(align: PosAlign.center));

    // Belegart (STORNOBELEG, TRAININGSBELEG, Nullbeleg-Arten) unter dem Kopf.
    final belegart = belegartBlock(receipt);
    if (belegart.isNotEmpty) {
      addFeed();
      for (final z in belegart) {
        _aufdruckZeile(z);
      }
    }

    // Reiner Leergutbeleg: Ueberschrift unter dem Kopf.
    if (isReturnOnlyReceipt(receipt) && belegart.isEmpty) {
      addFeed();
      addText(returnHeading, styles: PosStyles(align: PosAlign.center, bold: true));
    }

    // Nacherfassung eines Handbelegs unter dem Kopf, vor den Pflichtangaben.
    final nacherfassung = nacherfassungBlock(receipt);
    if (nacherfassung.isNotEmpty) {
      addFeed();
      for (final z in nacherfassung) {
        _aufdruckZeile(z);
      }
    }

    if (receipt.customerDetails.isNotEmpty) {
      addFeed();

      for (int i = 0; i < receipt.customerDetails.length; i++) {
        if (i == 0) {
          addDoubleText('Kunde:', receipt.customerDetails[i], leftWidth: 5, rightWidth: 7);
        } else {
          addDoubleText('', receipt.customerDetails[i], leftWidth: 1, rightWidth: 11);
        }
      }
    }

    addFeed();
    addDoubleText('Datum:', receipt.readableTime, leftWidth: 4, rightWidth: 8);
    addDoubleText('Kassen-ID:', receipt.cashregisterId);
    addDoubleText('Beleg-ID:', receipt.receiptId);
    addFeed();

    Map<VatRate, List<KasseneckItem>> itemsByVat = {};
    // Gutscheine der neuen Form stehen als Position (Spec 2026-10-14): die
    // Zeilen dazu wie im Server-Layout, siehe gutschein_bon.dart.
    final gutscheinZuordnung = voucherItemMatches(receipt.items, receipt.vouchers ?? const []);
    // Zusatz-Kacheln: Zusaetze direkt unter ihrer Hauptposition, eingerueckt
    // (wie buildReceiptLayout ab npm 1.27.0); ohne Verweise Belegreihenfolge.
    // Pfand (npm 1.32.0): die Pfandzeile steht als Unterzeile unter ihrer
    // Position, nach deren Zusaetzen, ebenso eingerueckt.
    final anzeige = receiptDisplayOrder(receipt.items);
    final rechnungszahlungen = rechnungszahlungBezuege(receipt);
    for (final i in anzeige.order) {
      final item = receipt.items[i];
      // Zahlung auf Rechnung: eigene Zeilen, nicht in der Steuertabelle (die Umsatzsteuer steht auf der
      // Rechnung); ohne Menge und ohne Satzkennzeichen, Steuerhinweis je `taxNote` der Rechnung.
      if (item.isInvoicePayment) {
        addDoubleText(item.name.check(), '${formatCents(item.totalCents)}  ', leftWidth: 8, rightWidth: 4);
        final hinweis = steuerhinweisText(rechnungszahlungen[i]?.taxNote);
        if (hinweis != null) addText(hinweis);
        continue;
      }
      final zusatz = isValidAddOnAt(receipt.items, i) || anzeige.boundDeposit.contains(i);
      if (itemsByVat[item.vat] == null) {
        itemsByVat[item.vat] = [];
      }
      itemsByVat[item.vat]!.add(item);
      final String betrag = '${formatCents(item.totalCents)} ${item.vat.category}';
      final gutschein = gutscheinZuordnung[i];
      if (gutschein != null) {
        for (final z in voucherItemLines(item, gutschein, amount: betrag, formatCents: formatCents, currency: 'EUR')) {
          switch (z) {
            case VoucherBonItemLine():
              _positionsZeile(item, z.name, betrag);
            case VoucherBonPairLine():
              addDoubleText(z.left, z.right, leftWidth: 8, rightWidth: 4);
            case VoucherBonTextLine():
              _einzugText(z.text);
          }
        }
        continue;
      }
      _positionsZeile(item, item.name, betrag, zusatz: zusatz);
    }

    int totalPromoVoucherValueCents = 0;
    for (KeckVoucher voucher in receipt.vouchers??[]) {
      // Betrag steht als Position (Einzweck, Leistung, 0-%-Topf): weder Zeile
      // noch 0-%-Zeile aus dem Eintrag, sonst zaehlte er doppelt.
      if (voucherStandsAsItem(voucher)) continue;
      // Am Storno-Beleg wird ein verkaufter Wertgutschein zurueckgezahlt.
      final int vz = artOderNull(voucher) == VoucherType.value ? receipt.valueVoucherSign : 1;

      if (voucherEntryValid(voucher) && voucher.action == VoucherAction.sell) {
        itemsByVat[VatRate.vat0] ??= [];
        itemsByVat[VatRate.vat0]!.add(KasseneckItem(
          name: voucher.receiptText,
          quantity: 1,
          priceCents: vz * (voucher.valueCents ?? 0),
          vat: VatRate.vat0
        ));
      }
      if (voucher.action == VoucherAction.sell && artOderNull(voucher) == VoucherType.value) {
        String amount = '1  x ';
        // Mehrzweck mit Code (vor dem Stichtag nur als Eintrag): wie die Position im 0-%-Topf.
        final bool mehrzweck = isMultiPurposeWithCode(voucher);
        final String text = voucherSaleText(voucher);
        addDoubleText('$amount$text', '${formatCents(vz * (voucher.valueCents??0))} ${VatRate.vat0.category}', leftWidth: 7, rightWidth: 5);
        if (mehrzweck) _einzugText(multiPurposeVatNote);
      }
      if (voucher.action == VoucherAction.redeem && artOderNull(voucher) == VoucherType.promo) {
        // Am Storno-Beleg nur als Bezug: den Rabatt nimmt die Position
        // „Gutschein-Ausgleich“ zurueck (siehe subSumCents).
        final bool storno = receipt.valueVoucherSign == -1;
        if (!storno) totalPromoVoucherValueCents += voucher.valueCents ?? 0;
        addDoubleText(voucher.receiptText, storno ? '' : '-${formatCents(voucher.valueCents??0)} EUR', leftWidth: 7, rightWidth: 5);
      }
    }

    final Map<VatRate, int> vatTableBruttoByVatCents = {
      for (final VatRate key in itemsByVat.keys) key: 0,
    };

    itemsByVat.forEach((key, value) {
      int bruttoCents = 0;
      for (final KasseneckItem element in value) {
        bruttoCents += element.totalCents;
      }
      vatTableBruttoByVatCents[key] = bruttoCents;
    });

    final int totalAmountCents = vatTableBruttoByVatCents.values.fold(0, (sum, value) => sum + value);
    final int usablePromoVoucherValueCents =
        totalPromoVoucherValueCents > totalAmountCents ? totalAmountCents : totalPromoVoucherValueCents;

    if (usablePromoVoucherValueCents > 0 && totalAmountCents > 0) {
      final Map<VatRate, int> promoByVatCents = {
        for (final VatRate key in vatTableBruttoByVatCents.keys) key: 0,
      };

      int usedPromoCents = 0;
      vatTableBruttoByVatCents.forEach((key, bruttoCents) {
        final int proportionalCents = (usablePromoVoucherValueCents * bruttoCents) ~/ totalAmountCents;
        promoByVatCents[key] = proportionalCents;
        usedPromoCents += proportionalCents;
      });

      final int remainingPromoCents = usablePromoVoucherValueCents - usedPromoCents;
      if (remainingPromoCents > 0) {
        final List<MapEntry<VatRate, int>> sortedGroups = vatTableBruttoByVatCents.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));

        if (sortedGroups.isNotEmpty && sortedGroups.first.value > 0) {
          promoByVatCents[sortedGroups.first.key] =
              (promoByVatCents[sortedGroups.first.key] ?? 0) + remainingPromoCents;
        }
      }

      promoByVatCents.forEach((key, promoCents) {
        vatTableBruttoByVatCents[key] = (vatTableBruttoByVatCents[key] ?? 0) - promoCents;
      });
    }

    // Ein Zahlungsbeleg hat keine Steuertabelle (seine Umsatzsteuer steht auf der Rechnung).
    final bool ohneSteuertabelle = istNurRechnungszahlung(receipt) && vatTableBruttoByVatCents.isEmpty;
    if (!ohneSteuertabelle) {
      addFeed();

      _addTable('MwSt%', 'MwSt', 'Netto', 'Brutto');
    }

    vatTableBruttoByVatCents.forEach((key, bruttoCents) {
      // Ganzzahlig zerlegen und die MwSt als Differenz nehmen -- getrennt aus
      // Gleitkommazahlen gerundet ging die gedruckte Zeile nicht auf (39 Cent
      // zu 20 % druckten 0,07 + 0,33 zu 0,39). Dieselbe Regel und dieselbe
      // Funktion wie im Beleg-Widget, sonst laufen Papier und Bildschirm
      // wieder auseinander.
      final int nettoCents = netCentsFromGross(bruttoCents, key.rate);
      final int mwstCents = bruttoCents - nettoCents;

      _addTable('${key.category} ${key.rate.toString().replaceAll('.', ',')}%', formatCents(mwstCents), formatCents(nettoCents), formatCents(bruttoCents));
    });
    // Einwegpfand liegt auf dem 0-%-Satz, ist aber kein Entgelt.
    final einwegCents = singleUseDepositCents(receipt.items);
    if (einwegCents != null) addDoubleText(depositNotTaxableLabel, formatCents(einwegCents), leftWidth: 9, rightWidth: 3);

    addFullHorizontalLine();

    final int gesamtCents = displayedTotalCents(receipt);
    if (gesamtCents != receipt.subSumCents) {
      addDoubleText('Zwischensumme', '${formatCents(receipt.subSumCents)} EUR');

      for (KeckVoucher voucher in receipt.vouchers??[]) {
        // Am Storno-Beleg geht der Wert auf den Gutschein zurueck: ohne Minus.
        final zeilen = voucherPaymentLines(voucher, sign: receipt.valueVoucherSign, currency: 'EUR', formatCents: formatCents);
        if (zeilen == null) continue;
        // Altform wie bisher (6:6), Mehrzweck mit Code und Auszahlung 8:4 wie im Server-Layout.
        final bool neu = isMultiPurposeWithCode(voucher) || voucher.action == VoucherAction.payout;
        for (final z in zeilen) {
          addDoubleText(z.left, z.right, leftWidth: neu ? 8 : 6, rightWidth: neu ? 4 : 6);
        }
      }

      addFullHorizontalLine();
    }
    addDoubleText('Gesamt:', '${formatCents(gesamtCents)} EUR');
    // Reiner Leergutbeleg: die negative Barzahlung ist eine Auszahlung an den Kunden.
    final auszahlung = returnOnlyPayoutLines(receipt, formatCents: formatCents);
    // Rueckgabe als Gutschein: der neue Gutschein (und ein Bar-Trinkgeld) als Zahlwege mit Betrag, 8:4 wie
    // im npm-Layout; sonst die Zahlungsart, voll vom Gutschein gedeckt keine (paymentMethodText).
    final rueckgabe = auszahlung ?? returnPaymentLines(receipt, currency: 'EUR', formatCents: formatCents);
    if (rueckgabe != null) {
      for (final z in rueckgabe) {
        addDoubleText(z.left, z.right, leftWidth: 8, rightWidth: 4);
      }
    } else {
      final String? zahlungsart = paymentMethodText(receipt);
      if (zahlungsart != null) addDoubleText('Zahlungsart:', zahlungsart);
    }

    addFeed();

    if (receipt.legalMessage.isNotEmpty) {
      for (String line in receipt.legalMessage) {
        addText(line, styles: PosStyles(align: PosAlign.center));
      }
      addFeed();
    }
    final ausfall = signaturausfallBlock(receipt);
    if (ausfall.isNotEmpty) {
      for (final z in ausfall) {
        _aufdruckZeile(z);
      }
      addFeed();
    }


    await _qrNachModus(receipt.qr, qrMode, groesse: qrModuleSize);

    addFeed();

    // Ein Block je Kartenzahlung, in Zahlungsreihenfolge (bei mehreren
    // Zahlungen je Beleg auch zwei desselben Anbieters); ohne Zahlungsliste
    // genau der bisherige Block aus den Einzelfeldern.
    for (final karte in receipt.cardPayments) {
      try {
        switch (karte.provider) {
          case CreditCardProvider.gpTomAndroid:
          case CreditCardProvider.gpTomIos:
            _gpTom(karte.data);
            break;
          case CreditCardProvider.hobexCloudApi:
            _hobexApi(karte.data);
            break;
          case CreditCardProvider.hobexHps:
            _hobexHps(karte.data);
            break;
          case CreditCardProvider.sumup:
            _sumup(karte.data);
            break;
          case CreditCardProvider.custom:
            break;
          case CreditCardProvider.myposPro:
            _mypos(karte.data);
            break;
          case CreditCardProvider.stripe:
            _stripe(karte.data, karte.paymentId);
            break;
        }
        addFeed();
      } catch (_) {
        // Fehlerhafte Terminaldaten duerfen den Beleg-Druck nicht abbrechen
      }
    }

    if (receipt.thanksMessage.isNotEmpty) {
      addFeed();
      for (String message in receipt.thanksMessage) {
        addText(message, styles: PosStyles(align: PosAlign.center));
      }
    }

    addText(receipt.footer1, styles: PosStyles(align: PosAlign.center));
    addText(receipt.footer2, styles: PosStyles(align: PosAlign.center));
    if (receipt.footer3 != null) {
      addText(receipt.footer3!, styles: PosStyles(align: PosAlign.center));
    }
    if (receipt.footer4 != null) {
      addText(receipt.footer4!, styles: PosStyles(align: PosAlign.center));
    }

    // Gemeinsame Ruecknahmestelle fuer Leergut (nur, wenn der Server sie gestempelt hat).
    final ruecknahme = returnPointLine(receipt);
    if (ruecknahme != null) addText(ruecknahme, styles: PosStyles(align: PosAlign.center));

    // Warnrahmen unten wie im Server-Layout.
    final warnungen = warnrahmen(receipt);
    if (warnungen.isNotEmpty) {
      addFeed();
      for (final b in warnungen) {
        _aufdruckZeile(b);
      }
    }

    if (receipt.showKreiseckLogo) {
      await _addKreiseckBranding();
    }

    if (cut) addCut(mode: cutMode);
  }

  /// Das Kasseneck-Logo als allerletzter Block vor dem Cut -- der alte Weg
  /// (vor [setReceiptSheet]) zeigt jetzt dasselbe Raster wie das Blatt, statt
  /// des frueheren Kreiseck-Logos mit "powered by" darunter. Das war der
  /// letzte Ort, an dem auf einem Kasseneck-Beleg noch ein Kreiseck-Logo
  /// stand (docs/specs/2026-09-21-marke-einheitlich-design.md, § 4.2).
  Future<void> _addKreiseckBranding() async {
    try {
      addFeed();
      await addImage(brandMarkImage(paperSize).toRasterImage(), align: PosAlign.center);
    } catch (_) {
      // Branding darf den Druck nie verhindern.
    }
  }

  /// Positionszeile des Rueckfalls (7:5): Menge, Name, Einzelpreis ab zwei
  /// Stueck; ein Zusatz eingerueckt mit "+ ".
  void _positionsZeile(KasseneckItem item, String name, String betrag, {bool zusatz = false}) {
    String amount = item.quantity.toString().padRight(2);
    if (item.quantity
        .toString()
        .length > 2) {
      amount += ' x';
    } else {
      amount += ' x ';
    }
    addDoubleText('${zusatz ? '  + ' : ''}$amount${name.check()}${item.quantity > 1 ? ' je ${formatAmount(item.singlePrice)}' : ''}', betrag, leftWidth: 7, rightWidth: 5);
  }

  /// Linksbuendiger Text mit haengendem Einzug wie im Zeichenraster: der
  /// Drucker braeche selbst ohne Einzug um, darum hier vorab je Zeile.
  void _einzugText(String text) {
    for (final t in wrapWithIndent(text, paperSize.defaultCharCount, wrapWords)) {
      addText(t);
    }
  }

  void _addTable(String val1, String val2, String val3, String val4) {
    bool isBig = paperSize >= KeckPaperSize.mm80;
    List<int> bytes = generator.row([
      PosColumn(
        text: _printable(val1),
        width: 3,
        styles: PosStyles(align: PosAlign.left),
      ),
      PosColumn(
        text: _printable(val2),
        width: isBig ? 4 : 3,
        styles: PosStyles(align: PosAlign.left),
      ),
      PosColumn(
        text: _printable(val3),
        width: 3,
        styles: PosStyles(align: PosAlign.left),
      ),
      PosColumn(
        text: _printable(val4),
        width: isBig ? 2 : 3,
        styles: PosStyles(align: PosAlign.right),
      ),
    ]);

    this.bytes.add(Uint8List.fromList(bytes));
    // Spaltenbreite aus der Papierbreite statt fest 32 -- auf 80 mm blieb der
    // MyPos-Text sonst in einer 58-mm-Aufteilung stehen. Und aufgefuellt wird
    // nur, nie gekuerzt: das fruehere substring(0, len) schnitt ab 100.000,00
    // die letzte Stelle des Betrags ab ("100000,00" -> "100000,0"). Eine Zeile,
    // die zu breit wird, ist unschoen; ein gekuerzter Betrag ist falsch.
    final int len = paperSize.defaultCharCount ~/ 4;
    myPosPaper.addText(
        '${val1.padRight(len)}${val2.padLeft(len)}${val3.padLeft(len)}${val4.padLeft(len)}');
  }

  /// Druckt ein Beleg-Zeilenmodell des Backends (`KasseneckReceipt.layout`)
  /// über das **Zeichenraster** ([ReceiptGrid], Zwilling von `renderReceiptGrid`
  /// im JS-Paket): jede Rasterzeile geht als fertige, exakt N Zeichen breite
  /// Textzeile raus (58 mm = 32, 80 mm = 48) — keine eigene Spaltenrechnung,
  /// dieselben Zeilen wie Browser-Kasse, Labor und Beleg-PDF. Bevorzugt
  /// gegenüber [setKeckReceipt], sobald ein Layout vorliegt.
  ///
  /// Druckt ohne Logo und Marke -- siehe [setReceiptSheet].
  Future<void> setReceiptLayout(
    ReceiptLayout layout, {
    bool cut = true,
    PosCutMode cutMode = PosCutMode.full,
    QrPrintMode qrMode = QrPrintMode.imageRaster,
    QrModuleSize qrModuleSize = QrModuleSize.auto,
  }) => setReceiptSheet(layout, cut: cut, cutMode: cutMode, qrMode: qrMode, qrModuleSize: qrModuleSize);

  /// Druckt das **Blatt** (Zwilling von `escPosLayoutBytes` ab npm 0.14.0):
  /// Rasterzeilen, Firmenlogo nach dem fuehrenden Rahmen, QR im eingestellten
  /// Modus, Marke am Ende -- dieselbe Folge wie Bildschirm und PDF.
  ///
  /// Wirft [ArgumentError], wenn das Rasterbild von [logo] nicht so gross ist,
  /// wie das Blatt das Logo setzt -- vor dem ersten Byte, das Papier bleibt
  /// dann unangetastet.
  ///
  /// Papierschnitt am Ende, Zwilling der Option `cut` von
  /// `escPosLayoutBytes`: Vorgabe ein voller Schnitt (npm `true`/`'full'`),
  /// [cutMode] [PosCutMode.partial] schneidet teilweise (npm `'partial'`),
  /// [cut] `false` laesst Leerzeilen und Schnittbefehl ganz weg (npm `false`;
  /// die Geraete-Einstellung `cut: none`, Drucker ohne Messer). Alles andere
  /// bleibt Byte fuer Byte gleich (Prueffaelle `print-cut-cases.json`).
  Future<void> setReceiptSheet(ReceiptLayout layout,
      {PrintLogo? logo,
      bool brandMark = false,
      bool cut = true,
      PosCutMode cutMode = PosCutMode.full,
      QrPrintMode qrMode = QrPrintMode.imageRaster,
      QrModuleSize qrModuleSize = QrModuleSize.auto}) async {
    final blatt = receiptSheet(
      _druckbaresLayout(layout),
      charsPerLine: paperSize.defaultCharCount,
      logo: logo == null ? null : SheetLogo(size: logo.size, pixelWidth: logo.pixelWidth, pixelHeight: logo.pixelHeight),
      brandMark: brandMark,
      qrModuleSize: qrModuleSize,
    );
    if (logo != null) {
      // Das Rasterbild muss so gross sein, wie das Blatt das Logo setzt --
      // sonst stuende am Bon ein anderes Logo als am Schirm. Vor dem ersten Byte.
      final block = blatt.blocks.whereType<SheetLogoBlock>().single;
      final soll = logoRasterSize(LogoDimensions(widthFraction: block.widthFraction, heightLines: block.heightLines), blatt.charsPerLine);
      if (logo.raster.width != soll.width || logo.raster.height != soll.height) {
        throw ArgumentError('Logo-Raster ${logo.raster.width}x${logo.raster.height} passt nicht zum Blatt (${soll.width}x${soll.height})');
      }
    }
    reset();
    for (final b in blatt.blocks) {
      switch (b) {
        case SheetLine():
          if (b.blank) {
            addFeed(lines: 1);
          } else {
            addText(b.text.trimRight(), styles: PosStyles(align: PosAlign.left, bold: b.bold));
          }
        case SheetLogoBlock():
          await addImage(logo!.raster.toRasterImage(), align: PosAlign.center);
        case SheetBrandMark():
          await addImage(brandMarkImage(paperSize).toRasterImage(), align: PosAlign.center);
        case SheetQr():
          // Das Layout liefert beim QR NUR die Nutzlast; wie daraus ein QR
          // wird, entscheidet der Renderer -- am Drucker also der Modus, den
          // der Chef fuer sein Geraet eingestellt hat. Fest `addQrCode` zu
          // rufen hiesse `native` fuer alle, und Drucker ohne `GS ( k` drucken
          // dann GAR KEINEN QR. Auf einer oesterreichischen Kassa ist der QR
          // die maschinenlesbare Signatur -- er darf nie stillschweigend
          // wegfallen, nur weil das Blatt aus dem Zeilenmodell kommt.
          // Anteil 0 bei nicht leerer Nutzlast: der Inhalt passt in keine
          // QR-Version -- weder Befehl noch Bild koennen ihn setzen. Der Beleg
          // geht ohne QR hinaus und meldet es ueber [qrError] (npm: `qrError`).
          if (b.payload.isNotEmpty && b.widthFraction <= 0) {
            _qrAusfall(b.payload, 'QR-Inhalt passt in keine QR-Version -- Beleg ohne QR');
            break;
          }
          await _qrNachModus(b.payload, qrMode, groesse: qrModuleSize, blattAnteil: b.widthFraction);
      }
    }
    if (cut) addCut(mode: cutMode);
  }

  /// Erst druckbar machen (Codepage, EUR statt Euro-Zeichen), DANN rastern —
  /// damit das Raster mit den Zeichen rechnet, die aufs Papier gehen.
  ReceiptLayout _druckbaresLayout(ReceiptLayout layout) {
    return ReceiptLayout(
      lines: layout.lines.map((z) => switch (z) {
        LayoutTextLine() => LayoutTextLine(text: _printable(z.text), align: z.align, bold: z.bold),
        LayoutBannerLine() => LayoutBannerLine(text: _printable(z.text), tone: z.tone),
        LayoutColumnsLine() =>
          LayoutColumnsLine(z.columns.map((c) => LayoutColumn(text: _printable(c.text), width: c.width, align: c.align)).toList(), bold: z.bold),
        LayoutRuleLine() => LayoutRuleLine(char: _printable(z.char).isEmpty ? '-' : _printable(z.char)),
        // BelegQr bleibt bewusst unangetastet: die QR-Nutzlast ist Datum,
        // nicht Schrift — ein Ersatzzeichen ergaebe einen lesbaren QR mit
        // falschem Inhalt. Sie ueberlebt den Druck trotzdem, seit der native
        // Befehl UTF-8 statt Latin-1 kodiert (siehe [addQrCode]).
        _ => z,
      }).toList(),
      paperSize: layout.paperSize,
      ruleset: layout.ruleset,
    );
  }

  void addDoubleText(String leftValue, String rightValue, {int leftWidth = 6, int rightWidth = 6}) {
    List<int> bytes = generator.row([
      PosColumn(
        text: _printable(leftValue),
        width: leftWidth,
        styles: PosStyles(align: PosAlign.left),
      ),
      PosColumn(
        text: _printable(rightValue),
        width: rightWidth,
        styles: PosStyles(align: PosAlign.right),
      ),
    ]);

    this.bytes.add(Uint8List.fromList(bytes));
    myPosPaper.addDoubleText(leftValue, rightValue);
  }



  void _hobexHps(Map<String, dynamic> data) {
    addText(cardBlockHeadings[CreditCardProvider.hobexHps]!, styles: PosStyles(align: PosAlign.center, bold: true));
    addDoubleText('Datum:', data['date']);
    addDoubleText('TID:', data['tid']);
    addDoubleText('Nr.:', data['no']);
    addDoubleText('Art:', data['type']);
    addDoubleText('Karte:', data['cardBrand']);
    addDoubleText('PAN:', data['cardNumber']);
    if ((data['cardExpiry'] ?? '').toString().isNotEmpty) {
      addDoubleText('Gueltig:', data['cardExpiry']);
    }
    if ((data['approvalCode'] ?? '').toString().isNotEmpty) {
      addDoubleText('Genehmigung:', data['approvalCode']);
    }
    addDoubleText('RC:', data['responseCode']);
    if (data['cvm'] == '1') {
      addFeed(lines: 2);
      addText('------------------', styles: PosStyles(align: PosAlign.center));
      addText('Unterschrift', styles: PosStyles(align: PosAlign.center));
    }
    addFeed();
  }

  void _hobexApi(Map<String, dynamic> data) {
    addText(cardBlockHeadings[CreditCardProvider.hobexHps]!, styles: PosStyles(align: PosAlign.center, bold: true));
    addDoubleText('Datum:', data['date']);
    addDoubleText('TID:', data['tid']);
    addDoubleText('Nr.:', data['no']);
    addDoubleText('Art:', data['type']);
    addDoubleText('Karte:', data['cardBrand']);
    addDoubleText('PAN:', data['cardNumber']);
    addDoubleText('RC:', data['responseCode']);
    if (data['cvm'] == '1') {
      addFeed(lines: 2);
      addText('------------------', styles: PosStyles(align: PosAlign.center));
      addText('Unterschrift', styles: PosStyles(align: PosAlign.center));
    }
    addFeed();
  }

  void _sumup(Map<String, dynamic> data) {
    // Cloud-Zahlung (SumUp Solo): nur die Zeilen, deren Wert sie kennt; ohne Code und Endziffern kein Block.
    final cloud = sumupCloudLines(data);
    if (cloud != null && cloud.isEmpty) return;
    addText(cardBlockHeadings[CreditCardProvider.sumup]!, styles: PosStyles(align: PosAlign.center, bold: true));
    if (cloud != null) {
      for (final z in cloud) {
        addDoubleText(z.label, z.value);
      }
      addFeed();
      return;
    }
    addDoubleText('Kartentyp:', data['cardType'] ?? 'n/a');
    addDoubleText('Kartennummer:', '**** **** **** ${data['cardLastDigits'] ?? ''}');
    addDoubleText('Zahlungstyp:', data['paymentType'] ?? 'n/a');
    addDoubleText('Gesamtbetrag:', '${data['amount'] != null ? formatAmount(data['amount'] as num) : '-'} ${data['currency'] ?? ''}');
    addDoubleText('Transaktionscode:', data['transactionCode'] ?? '-');
    addDoubleText('Modus:', (data['entryMode'] ?? '').toUpperCase());
    addFeed();
  }

  void _mypos(Map<String, dynamic> data) {
    addText(cardBlockHeadings[CreditCardProvider.myposPro]!, styles: PosStyles(align: PosAlign.center, bold: true));
    addDoubleText('TERMINAL ID:', data['TID'] ?? '-');
    String dateTime = data['date_time'];
    String day = dateTime.substring(4, 6);
    String month = dateTime.substring(2, 4);
    String year = '20${dateTime.substring(0, 2)}';
    String hour = dateTime.substring(6, 8);
    String minute = dateTime.substring(8, 10);
    String second = dateTime.substring(10, 12);
    String formattedDate = '$day.$month.$year $hour:$minute:$second';
    addDoubleText('DATUM:', formattedDate);
    addText(data['application_name'] ?? '', styles: PosStyles(align: PosAlign.center, bold: true));
    addDoubleText('KARTE:', data['pan'] ?? '-');
    if (data['signature_required'] == true) {
      addFeed(lines: 2);
      addText('------------------', styles: PosStyles(align: PosAlign.center));
      addText('Unterschrift', styles: PosStyles(align: PosAlign.center));
    }
    addDoubleText('STAN:', data['STAN']?.toString().padLeft(6, '0') ?? '-');
    addDoubleText('AUTH. CODE:', data['authorization_code'] ?? '-');
    addDoubleText('RRN:', data['reference_number'] ?? '-');
    addDoubleText('AID:', data['AID'] ?? '-');
  }

  void _gpTom(Map<String, dynamic> data) {
    final String transactionType = gpTomTransactionType(data);
    addText(cardBlockHeadings[CreditCardProvider.gpTomAndroid]!, styles: PosStyles(align: PosAlign.center, bold: true));
    addText('Batch: ${data['batchNumber']}', styles: PosStyles(align: PosAlign.center));
    addText('Receipt: ${data['externalTransactionID']}', styles: PosStyles(align: PosAlign.center));
    addText('TID: ${data['terminalID']}', styles: PosStyles(align: PosAlign.center));
    addText('${data['emvAid']}', styles: PosStyles(align: PosAlign.center));
    if (data['emvAppLable'] != null || data['cardDataEntry'] != null) {
      addText('${data['emvAppLable'] ?? ''} ${data['cardDataEntry'] ?? ''}', styles: PosStyles(align: PosAlign.center));
    }
    if (data['cardNumber'] != null) {
      addText('${data['cardNumber']}', styles: PosStyles(align: PosAlign.center));
    }
    addText('${transactionType!=''?'$transactionType ':''}Amount ${data['currencyCode']} ${formatGpTomAmount(data['amount'])}', styles: PosStyles(align: PosAlign.center));
    // `== true` statt einer Ternary auf dem Rohwert: `InquireResult.pinOk` ist
    // `bool?` und fehlt bei jeder kontaktlosen Zahlung ohne PIN. Der Rohwert
    // warf dann, und der `catch (_)` um den Kartenblock verschluckte es —
    // gedruckt wurde bis hierher, die drei Zeilen danach fehlten. Das Widget
    // entscheidet seit jeher so.
    addText(data['pinOk'] == true ? 'PIN OK' : 'PIN NOT OK', styles: PosStyles(align: PosAlign.center));
    addText('Authorization Code ${data['approvedCode']}', styles: PosStyles(align: PosAlign.center));
    addText('Sequence Number: ${data['sequenceNumber']}', styles: PosStyles(align: PosAlign.center));
  }

  void _stripe(Map<String, dynamic> data, String? cardPaymentId) {
    addText(cardBlockHeadings[CreditCardProvider.stripe]!, styles: PosStyles(align: PosAlign.center, bold: true));
    for (final String line in stripeReceiptLines(data, cardPaymentId)) {
      addText(line, styles: PosStyles(align: PosAlign.center));
    }
  }
}

extension on PosStyles {
  PrinterAlignment get myposAlign {
    switch (align) {
      case PosAlign.left:
        return PrinterAlignment.left;
      case PosAlign.center:
        return PrinterAlignment.center;
      case PosAlign.right:
        return PrinterAlignment.right;
    }
  }
}

extension CP437Checker on String {
  // Offizielle CP437-Zeichen als Set für schnelle Überprüfung
  static final Set<int> cp437Set = {
    0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x2D, 0x2E, 0x2F,
    0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F,
    0x40, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4A, 0x4B, 0x4C, 0x4D, 0x4E, 0x4F,
    0x50, 0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5A, 0x5B, 0x5C, 0x5D, 0x5E, 0x5F,
    0x60, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6A, 0x6B, 0x6C, 0x6D, 0x6E, 0x6F,
    0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x7B, 0x7C, 0x7D, 0x7E, 0xA0,
    0xC7, 0xFC, 0xE9, 0xE2, 0xE4, 0xE0, 0xE5, 0xE7, 0xEA, 0xEB, 0xE8, 0xEF, 0xEE, 0xEC, 0xC4, 0xC5,
    0xC9, 0xE6, 0xC6, 0xF4, 0xF6, 0xF2, 0xFB, 0xF9, 0xFF, 0xD6, 0xDC, 0xA2, 0xA3, 0xA5, 0x20A7, 0x192,
    0xE1, 0xED, 0xF3, 0xFA, 0xF1, 0xD1, 0xAA, 0xBA, 0xBF, 0x2310, 0xAC, 0xBD, 0xBC, 0xA1, 0xAB, 0xBB,
    0x2591, 0x2592, 0x2593, 0x2502, 0x2524, 0x2561, 0x2562, 0x2556, 0x2555, 0x2563, 0x2551, 0x2557, 0x255D,
    0x255C, 0x255B, 0x2510, 0x2514, 0x2534, 0x252C, 0x251C, 0x2500, 0x253C, 0x255E, 0x255F, 0x255A, 0x2554,
    0x2569, 0x2566, 0x2560, 0x2550, 0x256C, 0x2567, 0x2568, 0x2564, 0x2565, 0x2559, 0x2558, 0x2552, 0x2553,
    0x256B, 0x256A, 0x2518, 0x250C, 0x2588, 0x2584, 0x258C, 0x2590, 0x2580, 0x3B1, 0xDF, 0x393, 0x3C0, 0x3A3,
    0x3C3, 0xB5, 0x3C4, 0x3A6, 0x398, 0x3A9, 0x3B4, 0x221E, 0x3C6, 0x3B5, 0x2229, 0x2261, 0xB1, 0x2265,
    0x2264, 0x2320, 0x2321, 0xF7, 0x2248, 0xB0, 0x2219, 0xB7, 0x221A, 0x207F, 0xB2, 0x25A0
  };

  String check() {
    return runes.map((r) => cp437Set.contains(r) ? String.fromCharCode(r) : '?').join();
  }
}

int euroToCent(num value) {
  return (value * 100).round();
}

double centToEuro(int value) {
  return value / 100;
}

String formatAmount(num value) {
  return value.toStringAsFixed(2).replaceAll('.', ',');
}

/// Formatiert einen Cent-Betrag als Euro-String (z. B. 1999 -> "19,99").
String formatCents(int cents) {
  return formatAmount(cents / 100);
}

/// Betrag aus GP-Tom-`cardPaymentData`: das Plugin liefert ab 0.1.0 Cent
/// (int), auf älteren gespeicherten Belegen steht Euro (double).
/// null/Nicht-Zahl → '-'.
///
/// Der Cast war ein zweiter Weg, den Kartenblock abzuschneiden: eine Zahl als
/// Text (fremde Antwort, Umweg über JSON) warf, und der `catch (_)` um den
/// Block verschluckte es. Das Backend-PDF antwortet auf denselben Wert seit
/// jeher mit '-' (`functions/helper.js`, „null/Nicht-Zahl -> '-'") — die
/// zugesagte Parität galt für diesen Fall also nicht.
String formatGpTomAmount(dynamic value) {
  if (value is! num || !value.isFinite) return '-';
  return value is int ? formatCents(value) : formatAmount(value);
}

/// GP-Tom-`transactionType` aus `cardPaymentData`: das Plugin-`toMap`
/// schreibt den Key mit Tippfehler (`transacitonType`), ältere Daten ohne.
String gpTomTransactionType(Map<String, dynamic> data) {
  switch (data['transactionType'] ?? data['transacitonType']) {
    case 1: return 'Sale';
    case 2: return 'Void';
    case 3: return 'Refund';
    case 4: return 'Close Batch';
  }
  return '';
}

/// Stripe-`cardPaymentData` (Online-Zahlung via Payment-Link) als Anzeige-Zeilen.
/// Gemeinsam fuer Druck (`PrintPaper._stripe`) und Beleg-Widget
/// (`_KeckReceiptWidgetState._stripePart`), damit beide Pfade zwingend
/// denselben Betrag/dieselben Kernwerte zeigen (siehe
/// stripe_render_consistency_test.dart). Jedes Feld kann fehlen/null sein —
/// die jeweilige Zeile wird dann einfach ausgelassen. `receiptUrl` wird nie
/// gerendert.
List<String> stripeReceiptLines(Map<String, dynamic> data, String? cardPaymentId) {
  final List<String> lines = [];
  final String? type = data['paymentMethodType']?.toString();

  if (type == 'card') {
    final String brandLine = _stripeCardBrandLine(data);
    if (brandLine.isNotEmpty) {
      lines.add(brandLine);
    }
    if (data['cardLastDigits'] != null) {
      lines.add('**** **** **** ${data['cardLastDigits']}');
    }
    if (data['threeDSecure'] == 'authenticated') {
      lines.add('3-D Secure: ja');
    }
  } else if (type == 'eps') {
    if (data['epsBank'] != null) {
      lines.add('EPS - ${_stripeEpsBankLabel(data['epsBank'].toString())}');
    }
  } else if (type != null) {
    lines.add(type.toUpperCase());
  }

  final dynamic amount = data['amount'];
  if (amount is int) {
    final String currency = data['currency']?.toString().toUpperCase() ?? 'EUR';
    lines.add('Gesamtbetrag ${formatCents(amount)} $currency');
  }

  final dynamic paidAt = data['paidAt'];
  if (paidAt is int) {
    lines.add('Bezahlt: ${_formatStripePaidAt(paidAt)}');
  }

  if (data['statementDescriptor'] != null) {
    lines.add('Abrechnung: ${data['statementDescriptor']}');
  }

  if (cardPaymentId != null) {
    lines.add('Referenz: $cardPaymentId');
  }

  return lines;
}

const Map<String, String> _stripeFundingLabels = {
  'debit': 'Debitkarte',
  'credit': 'Kreditkarte',
  'prepaid': 'Prepaid-Karte',
};

const Map<String, String> _stripeWalletLabels = {
  'apple_pay': 'Apple Pay',
  'google_pay': 'Google Pay',
};

String _stripeCardBrandLine(Map<String, dynamic> data) {
  final List<String> parts = [];
  if (data['cardBrand'] != null) {
    parts.add(data['cardBrand'].toString());
  }
  final String? fundingLabel = _stripeFundingLabels[data['cardFunding']];
  if (fundingLabel != null) {
    parts.add(fundingLabel);
  }
  String line = parts.join(' ');
  if (data['wallet'] != null) {
    final String walletLabel = _stripeWalletLabels[data['wallet']] ?? data['wallet'].toString();
    line = line.isEmpty ? '($walletLabel)' : '$line ($walletLabel)';
  }
  return line;
}

/// EPS-Bank-Slug (z. B. 'bank_austria') -> Anzeigename ('Bank Austria').
String _stripeEpsBankLabel(String slug) {
  return slug
      .split('_')
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');
}

/// Unix-Sekunden -> 'DD.MM.YYYY HH:mm' in WIENER Zeit (Geschaeftszeitzone,
/// identisch zum Backend-Beleg-PDF — nicht Geraete-Lokalzeit).
String _formatStripePaidAt(int paidAtSeconds) {
  final DateTime dt = ViennaTime.toWallClock(
      DateTime.fromMillisecondsSinceEpoch(paidAtSeconds * 1000, isUtc: true));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(dt.day)}.${two(dt.month)}.${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
}