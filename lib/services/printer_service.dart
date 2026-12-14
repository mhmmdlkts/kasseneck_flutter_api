import 'dart:io';

import 'package:kasseneck_api/src/printing/escpos/escpos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:kasseneck_api/models/receipt_sheet.dart';
import 'package:kasseneck_api/models/kasseneck_receipt.dart';
import 'package:kasseneck_api/models/receipt_layout.dart';
import 'package:kasseneck_api/models/print_paper.dart';
import 'package:kasseneck_api/models/keck_print_result.dart';
import 'package:kasseneck_api/services/print_logo.dart';
import 'package:my_pos/models/my_pos_paper.dart';
import 'package:my_pos/enums/my_pos_print_response.dart';
import 'package:my_pos/my_pos.dart';

import '../enums/keck_paper_size.dart';
import '../enums/qr_print_mode.dart';
import '../src/printing/code_tables.dart' show CodeTableId;
import '../src/printing/qr_groesse.dart';
import '../src/receipt/layout_from_result.dart' show receiptLayoutFromResult;

class KeckPrinterService {

  static CapabilityProfile? _profile;
  static KeckPaperSize paperSize = KeckPaperSize.mm58;
  static BluetoothDevice? _devicePrinter;
  static String? ipAddress;
  static int port = 9100;

  static Future<bool> initWifiPrinter(String ipAddress, KeckPaperSize size, {int port = 9100}) async {
    paperSize = size;
    KeckPrinterService.ipAddress = ipAddress;
    KeckPrinterService.port = port;
    _profile = CapabilityProfile();
    return true;
  }

  static Future<bool> initBluetoothPrinter({KeckPaperSize size = KeckPaperSize.mm58, required String printerAddress}) async {
    paperSize = size;
    _profile ??= CapabilityProfile();

    if (_devicePrinter == null || !_devicePrinter!.isConnected) {
      await FlutterBluePlus.adapterState
          .firstWhere((s) => s == BluetoothAdapterState.on)
          .timeout(const Duration(seconds: 10));
      _devicePrinter = BluetoothDevice.fromId(printerAddress);
      await _devicePrinter!.connect(autoConnect: false, license: License.nonprofit);
    }

    return true;
  }

  static CapabilityProfile? get profile => _profile;

  /// Holt das Firmenlogo fuer den Druck -- austauschbar fuer Tests.
  ///
  /// Das gedruckte Logo kommt IMMER aus dem, was am Konto liegt
  /// (`receipt.logoUrl`): Bon, PDF und Online-Ansicht sollen dasselbe zeigen.
  /// Darum nimmt dieser Weg kein Logo mehr von aussen entgegen.
  static Future<PrintLogo?> Function(String? url, SheetLogoSize size, KeckPaperSize paper)
      logoLoader = loadPrintLogo;

  static Future<List<int>> _getListIntBytesFromReceipt(KasseneckReceipt receipt, KeckPaperSize paperSize) async {
    List<Uint8List> bytes = await getBytesFromReceipt(receipt, paperSize);
    return List<int>.from(bytes.expand((Uint8List uint8List) => uint8List));
  }

  /// Der QR-Ausfall des **zuletzt gesetzten** Belegs — `null`, solange alles
  /// gut ging. Der QR ist gesetzlich gefordert; ein Bon ohne ihn muss beim
  /// Aufrufer ankommen, damit der nachdrucken oder den Beleg elektronisch
  /// ausgeben kann.
  ///
  /// Warum ein Feld und kein erweiterter Rueckgabetyp: [getBytesFromReceipt]
  /// gibt Bytes zurueck, [getMyPosPaperFromReceipt] ein fremdes `MyPosPaper`
  /// und [printReceiptMypos] eine fremde `PrintResponse` -- keiner dieser drei
  /// Typen kann den Ausfall tragen, ohne dass jede aufrufende App ihre
  /// Druckstellen umschreibt. Und dieser Dienst ist ohnehin durchgehend
  /// statisch: Papiergroesse, Drucker-IP und Bluetooth-Geraet stehen global,
  /// zwei Belege gleichzeitig kann er nicht drucken.
  ///
  /// Gesetzt wird bei jedem Bau ueber [getBytesFromReceipt] oder
  /// [getMyPosPaperFromReceipt], auch auf `null` -- der Wert gehoert immer zum
  /// letzten so gebauten Beleg und bleibt nie von einem frueheren stehen.
  ///
  /// [getPaperFromReceipt] schreibt ihn ausdruecklich **nicht**, und damit
  /// auch [KeckPrinter.printReceipt] nicht: wer das Papier selbst in der Hand
  /// haelt, liest den Ausfall daran ab. Wuerde dieser Weg mitschreiben,
  /// ueberschriebe ein Druck auf Drucker A das Signal, das ein gleichzeitig
  /// laufender Terminaldruck auf Geraet B gerade auslesen will.
  ///
  /// Nur lesbar. Ein Aufrufer, der ihn zuruecksetzen koennte, koennte damit
  /// auch den Ausfall eines fremden Druckvorgangs loeschen.
  ///
  /// Wer den Ausfall ohne globalen Zustand braucht, nimmt
  /// [getPaperFromReceipt] oder den transportbasierten [KeckPrinter], dessen
  /// [KeckPrintResult] ihn mitfuehrt.
  static String? get lastQrError => _letzterQrFehler;
  static String? _letzterQrFehler;

  /// Der QR des zuletzt gebauten Belegs musste auf anderem Weg entstehen --
  /// `null`, solange nichts abgewichen ist. Gilt dieselbe Buchfuehrung wie
  /// fuer [lastQrError]: gesetzt bei jedem Bau ueber
  /// [getBytesFromReceipt] oder [getMyPosPaperFromReceipt], auch auf `null`,
  /// und von [getPaperFromReceipt] ausdruecklich nicht angeruehrt.
  ///
  /// Anders als [lastQrError] heisst ein Wert hier nicht "Beleg
  /// unvollstaendig", sondern "der eingestellte Druckweg taugt fuer dieses
  /// Geraet nicht" -- er gehoert dem Chef gesagt, nicht dem Kunden.
  static String? get lastQrFallback => _letzterQrAusweich;
  static String? _letzterQrAusweich;

  /// Setzt [receipt] als Beleg und gibt das fertige Papier zurueck -- die
  /// **eine** Stelle, an der [PrintPaper] fuer einen Beleg entsteht.
  ///
  /// Der Rueckgabewert traegt neben `bytes` und `myPosPaper` auch
  /// [PrintPaper.qrError]; dieser Weg ruehrt [lastQrError] nicht an und
  /// ist damit frei von globalem Zustand.
  ///
  /// Das Logo kommt aus [receipt.logoUrl] -- [logo] greift nur noch als
  /// Rueckfallebene fuer Belege ohne Logo-Adresse. Fuer [paperSize] muss es
  /// gerastert sein (`loadPrintLogo(url, size, paperSize)`); passt ein
  /// `PrintLogo` nicht (z. B. fuer eine andere Papierbreite gerastert), gilt:
  /// kommt es selbst aus [receipt.logoUrl], druckt der Beleg ohne Logo weiter --
  /// ein Datenfehler am Konto darf den Bon nicht verhindern. Nur ein
  /// ausdruecklich uebergebenes [logo] laesst den Druck mit [ArgumentError]
  /// abbrechen, bevor ein Byte entsteht.
  ///
  /// [codeTable] ist die im Drucker-Wizard gewaehlte Tabelle dieses Druckers
  /// (siehe [PrintPaper.codeTable]); ohne Wahl bleibt der Bon byte-gleich.
  ///
  /// [cut] und [cutMode]: Papierschnitt am Ende wie bei
  /// [PrintPaper.setReceiptSheet] (Zwilling der Option `cut` von
  /// `escPosLayoutBytes`). Vorgabe ein voller Schnitt wie bisher; `cut: false`
  /// fuer die Geraete-Einstellung `cut: none` (Drucker ohne Messer).
  static Future<PrintPaper> getPaperFromReceipt(
    KasseneckReceipt receipt,
    KeckPaperSize paperSize, {
    QrPrintMode qrMode = QrPrintMode.imageRaster,
    QrModuleSize qrModuleSize = QrModuleSize.auto,
    CodeTableId? codeTable,
    bool cut = true,
    PosCutMode cutMode = PosCutMode.full,
    @Deprecated('Das Logo kommt aus dem Beleg (logoUrl); dieser Parameter greift nur ohne Adresse.')
    PrintLogo? logo,
    @Deprecated('Das Logo kommt aus dem Beleg (logoUrl); dieser Parameter greift nur ohne Adresse.')
    bool brandMark = false,
  }) async {
    final PrintPaper paper =
        PrintPaper(paperSize: paperSize, profile: KeckPrinterService.profile ?? CapabilityProfile(), codeTable: codeTable);
    // Ein Server-Layout gewinnt immer (receiptLayoutFromResult), auch wenn
    // ihm ein Kartenblock zu fehlen scheint: Aufdruck (TESTKASSE, Belegart)
    // und QR wiegen schwerer, und Bildschirm, Bon und PDF zeigen so denselben
    // Beleg. Nur ohne Layout zeichnet der Rueckfall.
    final ReceiptLayout? layout = receiptLayoutFromResult(receipt, fallbackPaperSize: paperSize).layout;
    if (layout != null) {
      final bool belegTraegtLogo = receipt.logoUrl != null && receipt.logoUrl!.isNotEmpty;
      PrintLogo? logoAusBeleg;
      if (belegTraegtLogo) {
        try {
          logoAusBeleg = await logoLoader(receipt.logoUrl, receipt.logoScale, paperSize);
        } catch (_) {
          // Ein Logo, das nicht kommt, ist kein Druckfehler: der Beleg steht
          // laengst in der Signaturkette, der Bon muss hinaus.
          logoAusBeleg = null;
        }
      }
      // Traegt der Beleg eine Adresse, entscheidet AUSSCHLIESSLICH sie -- auch
      // wenn der Abruf scheiterte. Sonst stuende auf dem Bon ein anderes Logo
      // als im PDF und in der Online-Ansicht, und genau das soll nie wieder
      // auseinanderlaufen.
      final PrintLogo? wirksamesLogo = belegTraegtLogo ? logoAusBeleg : logo;
      final bool wirksameMarke = receipt.showKreiseckLogo || brandMark;
      // [wirksamesLogo] und [wirksameMarke] gelten nur fuer das Blatt; der
      // Altweg kennt sein eigenes Logo (`receipt.logo`) und Branding
      // (`showKreiseckLogo`).
      try {
        await paper.setReceiptSheet(layout,
            logo: wirksamesLogo,
            brandMark: wirksameMarke,
            cut: cut,
            cutMode: cutMode,
            qrMode: qrMode,
            qrModuleSize: qrModuleSize);
      } on ArgumentError {
        // [setReceiptSheet] wirft nur ueber ein gesetztes Logo -- diese Pruefung
        // war fuer den AUFRUFER gedacht, der ein eigenes Raster mitbringt. Kommt
        // das Logo hier stattdessen selbst aus dem Beleg (Kontodaten), darf ein
        // Datenfehler dort nicht den ganzen Bon verhindern, den gesetzlich
        // vorgeschriebenen QR eingeschlossen: der Bon druckt dann ohne Logo.
        // Ein ausdruecklich uebergebenes [logo] (die veraltete Rueckfallebene)
        // bleibt hart -- wer ein Raster mitbringt, soll erfahren, dass es nicht passt.
        if (!belegTraegtLogo) rethrow;
        await paper.setReceiptSheet(layout,
            brandMark: wirksameMarke, cut: cut, cutMode: cutMode, qrMode: qrMode, qrModuleSize: qrModuleSize);
      }
    } else {
      await paper.setKeckReceipt(receipt, qrMode: qrMode, qrModuleSize: qrModuleSize, cut: cut, cutMode: cutMode);
    }
    return paper;
  }

  /// Die Bytes aus [getPaperFromReceipt]; setzt dazu [lastQrError] und
  /// [lastQrFallback]. Das Logo kommt aus `receipt.logoUrl` -- [logo]
  /// greift nur noch als Rueckfallebene fuer Belege ohne Logo-Adresse. Passt
  /// das Logo aus `receipt.logoUrl` nicht zum Blatt, druckt der Bon ohne Logo
  /// weiter; ein fuer eine andere Papierbreite gerastertes, ausdruecklich
  /// uebergebenes [logo] wirft weiterhin [ArgumentError], bevor ein Byte entsteht.
  static Future<List<Uint8List>> getBytesFromReceipt(KasseneckReceipt receipt, KeckPaperSize paperSize,
      {QrPrintMode qrMode = QrPrintMode.imageRaster,
      QrModuleSize qrModuleSize = QrModuleSize.auto,
      CodeTableId? codeTable,
      bool cut = true,
      PosCutMode cutMode = PosCutMode.full,
      @Deprecated('Das Logo kommt aus dem Beleg (logoUrl); dieser Parameter greift nur ohne Adresse.')
      PrintLogo? logo,
      @Deprecated('Das Logo kommt aus dem Beleg (logoUrl); dieser Parameter greift nur ohne Adresse.')
      bool brandMark = false}) async {
    final PrintPaper paper = await getPaperFromReceipt(receipt, paperSize,
        qrMode: qrMode,
        qrModuleSize: qrModuleSize,
        codeTable: codeTable,
        cut: cut,
        cutMode: cutMode,
        logo: logo,
        brandMark: brandMark);
    _letzterQrFehler = paper.qrError;
    _letzterQrAusweich = paper.qrFallback;
    return paper.bytes;
  }

  /// Das Papier fuer den myPOS-Terminaldruck. Gesetzt wird auf dem statischen
  /// [paperSize] (aus `initWifiPrinter`/`initBluetoothPrinter`, sonst 58 mm) --
  /// das Logo kommt aus `receipt.logoUrl`, [logo] greift nur noch als
  /// Rueckfallebene fuer Belege ohne Logo-Adresse. Passt das Logo aus
  /// `receipt.logoUrl` nicht zu dieser Breite, druckt der Bon ohne Logo weiter;
  /// ein ausdruecklich uebergebenes [logo] wirft weiterhin [ArgumentError],
  /// bevor ein Byte entsteht.
  static Future<MyPosPaper> getMyPosPaperFromReceipt(KasseneckReceipt receipt,
      {@Deprecated('Das Logo kommt aus dem Beleg (logoUrl); dieser Parameter greift nur ohne Adresse.')
      PrintLogo? logo,
      @Deprecated('Das Logo kommt aus dem Beleg (logoUrl); dieser Parameter greift nur ohne Adresse.')
      bool brandMark = false}) async {
    // MyPos hat seinen eigenen QR-Renderer → nativer Pfad (myPosPaper.addQrCode).
    final PrintPaper paper = await getPaperFromReceipt(receipt, paperSize,
        qrMode: QrPrintMode.native, logo: logo, brandMark: brandMark);
    _letzterQrFehler = paper.qrError;
    _letzterQrAusweich = paper.qrFallback;
    return paper.myPosPaper;
  }

  /// Öffnet eine kurzlebige TCP-Verbindung zu [ip]:[port], sendet [bytes] und
  /// schließt wieder. Wirft bei Verbindungs-/Sendefehler. Gemeinsame Basis für
  /// den WLAN-Beleg-Druck und [printRawBytesWifi].
  static Future<void> _rawSocketSend(List<int> bytes, String ip, int port, Duration timeout) async {
    Socket? socket;
    try {
      socket = await Socket.connect(ip, port, timeout: timeout);
      socket.add(bytes);
      await socket.flush().timeout(timeout);
    } finally {
      try {
        await socket?.close();
      } catch (_) {/* Schließen-Fehler ignorieren — gesendet ist gesendet. */}
    }
  }

  static Future<void> _sendToSocketPrinter(List<int> bytes) async {
    final String? ip = ipAddress;
    if (ip == null || ip.isEmpty) {
      // Kein WLAN-Drucker konfiguriert -> WLAN-Druck ueberspringen, statt mit
      // null in Socket.connect zu crashen ("Null is not a subtype of String").
      return;
    }
    await _rawSocketSend(bytes, ip, port, const Duration(seconds: 5));
  }

  /// Sendet fertige ESC/POS-Bytes direkt an einen WiFi-Drucker — ohne den
  /// globalen aktiven Drucker zu verändern. Liefert Erfolg/Fehler zurück.
  ///
  /// Stateless: nutzt eine eigene, kurzlebige Socket-Verbindung zu [ip]:[port]
  /// und rührt weder [ipAddress]/[port] noch den initialisierten Drucker an.
  /// Wirft nicht — das Ergebnis kommt im [KeckPrintResult]. `success` heißt
  /// **gesendet**, nicht garantiert *gedruckt* (kein TCP-ACK; siehe [KeckPrintResult]).
  static Future<KeckPrintResult> printRawBytesWifi(
    List<int> bytes, {
    required String ip,
    int port = 9100,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (bytes.isEmpty) return const KeckPrintResult.failure('Keine Bytes zum Drucken.');
    if (ip.trim().isEmpty) return const KeckPrintResult.failure('Keine Drucker-IP angegeben.');
    try {
      await _rawSocketSend(bytes, ip, port, timeout);
      return const KeckPrintResult.success();
    } catch (e) {
      return KeckPrintResult.failure('WiFi-Druck fehlgeschlagen ($ip:$port): $e');
    }
  }

  static Future<PrintResponse> printReceiptMypos(KasseneckReceipt receipt) async {
    MyPosPaper paper = await getMyPosPaperFromReceipt(receipt);
    if (kDebugMode) print('Printing receipt with MyPos: ${paper.commands.length} lines');
    return await MyPos.printPaper(paper);
  }

  /// Ein fertiges Layout ohne Beleg drucken (z. B. Monatsbericht als Bon, [KasseneckApi.getCashregisterReportReceipt]):
  /// dasselbe Blatt wie bei einem Beleg mit Server-Layout ([getPaperFromReceipt]), ohne Logo und Marke. Das Blatt
  /// traegt Bytes (Bluetooth/WLAN) und das myPOS-Papier zugleich.
  static Future<PrintPaper> getPaperFromLayout(
    ReceiptLayout layout,
    KeckPaperSize paperSize, {
    CodeTableId? codeTable,
    bool cut = true,
    PosCutMode cutMode = PosCutMode.full,
    bool brandMark = false,
    QrPrintMode qrMode = QrPrintMode.native,
    QrModuleSize qrModuleSize = QrModuleSize.auto,
  }) async {
    final PrintPaper paper =
        PrintPaper(paperSize: paperSize, profile: KeckPrinterService.profile ?? CapabilityProfile(), codeTable: codeTable);
    // myPOS zeichnet den QR-Code immer selbst (natives Papier); fuer Bytes gilt die Einstellung des Druckers.
    await paper.setReceiptSheet(layout,
        brandMark: brandMark, cut: cut, cutMode: cutMode, qrMode: qrMode, qrModuleSize: qrModuleSize);
    return paper;
  }

  /// Papierbreite, fuer die das Layout gebaut ist (`mm58`, sonst `mm80`).
  static KeckPaperSize _breiteVon(ReceiptLayout layout) =>
      layout.paperSize == KeckPaperSize.mm80.name ? KeckPaperSize.mm80 : KeckPaperSize.mm58;

  /// Fertiges Layout auf dem myPOS-Drucker; [brandMark] setzt das Kasseneck-Zeichen ans Ende.
  static Future<PrintResponse> printLayoutMyPos(ReceiptLayout layout, {bool brandMark = false}) async =>
      MyPos.printPaper((await getPaperFromLayout(layout, _breiteVon(layout), brandMark: brandMark)).myPosPaper);

  /// Fertiges Layout auf dem verbundenen Bluetooth-Drucker (gleicher Sende-Pfad wie [printReceiptBluetooth]).
  static Future printLayoutBluetooth(ReceiptLayout layout, {bool brandMark = false}) async {
    final PrintPaper paper = await getPaperFromLayout(layout, _breiteVon(layout), brandMark: brandMark);
    return _sendToBluetoothPrinter(<int>[for (final p in paper.bytes) ...p]);
  }

  /// Fertiges Layout auf dem WLAN-Drucker (gleicher Sende-Pfad wie [printReceiptWifi]).
  static Future printLayoutWifi(ReceiptLayout layout, {bool brandMark = false}) async {
    final PrintPaper paper = await getPaperFromLayout(layout, _breiteVon(layout), brandMark: brandMark);
    await _sendToSocketPrinter(<int>[for (final p in paper.bytes) ...p]);
  }

  static Future printReceiptWifi(KasseneckReceipt receipt) async {
    await _sendToSocketPrinter(await _getListIntBytesFromReceipt(receipt, paperSize));
  }

  static BluetoothDevice get devicePrinter => _devicePrinter!;

  static Future printReceiptBluetooth(KasseneckReceipt receipt,
      {QrPrintMode qrMode = QrPrintMode.imageRaster,
      QrModuleSize qrModuleSize = QrModuleSize.auto}) async {
    final List<Uint8List> parts =
        await receipt.getPrintBytes(paperSize: paperSize, qrMode: qrMode, qrModuleSize: qrModuleSize);
    // Ein durchgehender Byte-Strom -> einheitliches Chunking ueber den ganzen Beleg.
    final List<int> data = <int>[for (final p in parts) ...p];
    return _sendToBluetoothPrinter(data);
  }

  /// Fertige Bytes an den verbundenen Bluetooth-Drucker, ueber denselben Sende-Pfad wie [printReceiptBluetooth].
  /// Ohne Verbindung ein Fehler -- anders als [printRawBytes], das dann still den WLAN-Weg nimmt.
  static Future<void> printBytesBluetooth(List<int> bytes) async {
    final d = _devicePrinter;
    if (d == null || !d.isConnected) throw StateError('Kein Bluetooth-Drucker verbunden.');
    await _sendToBluetoothPrinter(bytes);
  }

  /// Sendet einen fertigen Byte-Strom an den aktuell verbundenen Bluetooth-Drucker.
  /// Nutzt exakt den Sende-Pfad (MTU-Aushandlung, Flow-Control/Pacing) von
  /// [printReceiptBluetooth] — ausgelagert nach [writeToBluetoothDevice].
  static Future _sendToBluetoothPrinter(List<int> data) async {
    await writeToBluetoothDevice(_devicePrinter!, data);
  }

  static Future openCashDrawer() async {
    final generator = EscPosGenerator(paperSize.paperSize, CapabilityProfile());
    final drawerBytes = generator.drawer();
    await _sendToSocketPrinter(drawerBytes);
  }

  // ************************ Custom-Print-API ************************
  // Additive, generische Druck-Schnittstelle auf Basis des vendierten
  // [EscPosGenerator]. Bricht die RKSV-Beleglogik nicht — sie nutzt denselben
  // Sende-Pfad wie printReceiptBluetooth/printReceiptWifi.

  /// Frischer Generator mit aktueller Papiergroesse und dem initialisierten
  /// CapabilityProfile (Fallback: Default-Profil).
  static EscPosGenerator _generator() =>
      EscPosGenerator(paperSize.paperSize, _profile ?? CapabilityProfile());

  /// Sendet einen fertigen Byte-Strom an den aktuell initialisierten Drucker.
  ///
  /// Wenn ein Bluetooth-Drucker verbunden ist, geht es ueber den BT-Pfad
  /// (MTU/Chunking/Flow-Control wie beim Beleg-Druck); sonst ueber den
  /// WLAN-Socket-Pfad. So funktionieren die Custom-Befehle unabhaengig davon,
  /// welcher Drucker gerade aktiv ist.
  static Future<void> _sendToActivePrinter(List<int> bytes) async {
    if (bytes.isEmpty) return;
    if (_devicePrinter != null && _devicePrinter!.isConnected) {
      await _sendToBluetoothPrinter(bytes);
    } else {
      await _sendToSocketPrinter(bytes);
    }
  }

  /// Sendet beliebige, bereits fertige ESC/POS-Bytes an den aktiven Drucker.
  static Future<void> printRawBytes(List<int> bytes) => _sendToActivePrinter(bytes);

  /// Druckt einen Text (mit optionalen [styles]) und sendet ihn sofort.
  static Future<void> printText(String text, {PosStyles? styles}) async {
    final gen = _generator();
    await _sendToActivePrinter(
      gen.text(text, styles: styles ?? const PosStyles()),
    );
  }

  /// Druckt einen QR-Code und sendet ihn sofort. [size] entspricht den
  /// nativen ESC/POS-QR-Groessen 1–8.
  static Future<void> printQr(String data, {int size = 4}) async {
    final gen = _generator();
    await _sendToActivePrinter(gen.qrcode(data, size: _qrSize(size)));
  }

  /// Schneidet das Papier ab (falls vom Drucker unterstuetzt).
  static Future<void> cut() async {
    await _sendToActivePrinter(_generator().cut());
  }

  /// Oeffnet die Kassenlade am aktiven Drucker.
  static Future<void> openDrawer() async {
    await _sendToActivePrinter(_generator().drawer());
  }

  /// Papiervorschub um [n] Zeilen.
  static Future<void> feed(int n) async {
    await _sendToActivePrinter(_generator().feed(n));
  }

  /// Druckt einen zusammengesetzten Auftrag in EINEM Sendevorgang
  /// (bevorzugt fuer Bluetooth — ein einziger Byte-Strom statt vieler Writes).
  static Future<void> printJob(CustomPrintJob job) async {
    await _sendToActivePrinter(job.build(_generator()));
  }

  /// Mappt eine Groessenzahl 1–8 auf die passende [QRSize].
  static QRSize _qrSize(int size) {
    switch (size.clamp(1, 8)) {
      case 1:
        return QRSize.size1;
      case 2:
        return QRSize.size2;
      case 3:
        return QRSize.size3;
      case 5:
        return QRSize.size5;
      case 6:
        return QRSize.size6;
      case 7:
        return QRSize.size7;
      case 8:
        return QRSize.size8;
      case 4:
      default:
        return QRSize.size4;
    }
  }
  // ************************ (end) Custom-Print-API ************************
}

/// Sammelt mehrere Custom-Druckbefehle und baut daraus EINEN Byte-Strom, der
/// mit [KeckPrinterService.printJob] in einem einzigen Sendevorgang gedruckt
/// wird (fuer Bluetooth deutlich robuster als viele Einzel-Sends).
///
/// Fluent-API — die Aufrufe lassen sich verketten:
/// ```dart
/// final job = CustomPrintJob()
///   ..text('Hallo')
///   ..qr('https://kasseneck.at')
///   ..feed(2)
///   ..cut();
/// await KeckPrinterService.printJob(job);
/// ```
class CustomPrintJob {
  // Die Befehle werden erst beim [build] gegen einen konkreten Generator
  // aufgeloest — so gilt immer die aktuelle Papiergroesse/das Profil.
  final List<List<int> Function(EscPosGenerator)> _ops =
      <List<int> Function(EscPosGenerator)>[];

  /// Text (mit optionalen [styles]).
  CustomPrintJob text(String text, {PosStyles? styles}) {
    _ops.add((gen) => gen.text(text, styles: styles ?? const PosStyles()));
    return this;
  }

  /// QR-Code. [size] = native ESC/POS-QR-Groesse 1–8.
  CustomPrintJob qr(String data, {int size = 4}) {
    _ops.add((gen) => gen.qrcode(data, size: KeckPrinterService._qrSize(size)));
    return this;
  }

  /// 1D-Barcode (GS k, Form 2). [type] waehlt die Symbologie, [data] den
  /// Inhalt; [height]/[width]/[hri] steuern Hoehe, Modulbreite und Klartext.
  CustomPrintJob barcode(
    BarcodeType type,
    String data, {
    PosAlign align = PosAlign.center,
    int height = 100,
    int width = 3,
    BarcodeHri hri = BarcodeHri.below,
  }) {
    _ops.add((gen) => gen.barcode(
          type,
          data,
          align: align,
          height: height,
          width: width,
          hri: hri,
        ));
    return this;
  }

  /// Papier abschneiden.
  CustomPrintJob cut({PosCutMode mode = PosCutMode.full}) {
    _ops.add((gen) => gen.cut(mode: mode));
    return this;
  }

  /// Kassenlade oeffnen.
  CustomPrintJob drawer({PosDrawer pin = PosDrawer.pin2}) {
    _ops.add((gen) => gen.drawer(pin: pin));
    return this;
  }

  /// Papiervorschub um [n] Zeilen.
  CustomPrintJob feed(int n) {
    _ops.add((gen) => gen.feed(n));
    return this;
  }

  /// Beliebige, bereits fertige ESC/POS-Bytes.
  CustomPrintJob raw(List<int> bytes) {
    _ops.add((_) => bytes);
    return this;
  }

  /// Loest alle gesammelten Befehle gegen [gen] auf und liefert EINEN
  /// zusammenhaengenden Byte-Strom.
  List<int> build(EscPosGenerator gen) {
    final List<int> bytes = <int>[];
    for (final op in _ops) {
      bytes.addAll(op(gen));
    }
    return bytes;
  }
}

/// Bluetooth-Dienste, die nie ein Druckkanal sind, auch wenn man dort schreiben
/// kann: Geraetename (1800), Bluetooth-Verwaltung (1801), Geraeteinfo (180A),
/// Ladestand (180F), Tastatur (1812), Firmware-Update (FE59).
///
/// Gemessen: ein Bondrucker zeigt unter Android den Geraetenamen 2A00 als
/// erstes beschreibbares Merkmal und bestaetigt jedes Paket. Der Bon galt als
/// gesendet, Papier kam keines. iOS blendet 1800 und 1801 aus. 18F0 gehoert
/// nicht hierher, das ist bei vielen Druckern der Druckdienst.
final Set<Guid> _neverPrintServices = {
  for (final id in const ['1800', '1801', '180a', '180f', '1812', 'fe59']) Guid(id),
};

/// Schreibt einen fertigen Byte-Strom an ein konkretes [device] — die
/// geraeteverifizierte Sendelogik (MTU-Aushandlung, Discover, Chunking,
/// Flow-Control/Pacing) an einer Stelle.
///
/// Ausgelagert aus `KeckPrinterService._sendToBluetoothPrinter`, damit sowohl
/// der statische, globale Pfad ([KeckPrinterService.printReceiptBluetooth]) als
/// auch die transport-basierte [BluetoothTransport] dieselbe, in der Praxis
/// bewaehrte Logik nutzen — verhaltensgleich, nur unabhaengig vom globalen
/// [KeckPrinterService._devicePrinter].
///
/// Gedruckt wird ueber das erste beschreibbare Merkmal in der Reihenfolge des
/// Geraets, ausser es gehoert zu einem Dienst aus [_neverPrintServices].
///
/// Wirft, wenn kein schreibbares Charakteristikum gefunden wird.
Future<void> writeToBluetoothDevice(BluetoothDevice device, List<int> data) async {
  // Groessere MTU aushandeln, wo unterstuetzt (Android); sonst aktuellen Wert nehmen.
  int mtu;
  try {
    mtu = await device.requestMtu(512);
  } catch (_) {
    mtu = device.mtuNow;
  }
  final int chunkSize = (mtu - 3).clamp(20, 182).toInt();

  final List<BluetoothService> services = await device.discoverServices();

  for (final service in services) {
    if (_neverPrintServices.contains(service.serviceUuid)) continue;
    for (final characteristic in service.characteristics) {
      final bool canWrite = characteristic.properties.write;
      final bool canWriteNoResp = characteristic.properties.writeWithoutResponse;
      if (!canWrite && !canWriteNoResp) continue;

      // Kernproblem war fehlendes Flow-Control: grosse Raster (QR/Logo) wurden mit
      // withoutResponse ohne Backpressure rausgeblasen -> der Drucker-Puffer laeuft
      // ueber -> Zeichensalat + Abbruch. Loesung: write-with-response (wartet aufs
      // ACK = Backpressure) wo moeglich, sonst withoutResponse mit Pacing.
      final bool withoutResponse = !canWrite;
      try {
        for (int i = 0; i < data.length; i += chunkSize) {
          final int end = (i + chunkSize < data.length) ? i + chunkSize : data.length;
          await characteristic.write(data.sublist(i, end), withoutResponse: withoutResponse);
          if (withoutResponse) {
            await Future.delayed(const Duration(milliseconds: 20));
          }
        }
        return; // erfolgreich gesendet
      } catch (e) {
        if (kDebugMode) {
          print("Fehler beim Senden an ${characteristic.uuid}: $e");
        }
      }
    }
  }

  throw Exception("Kein geeignetes Bluetooth-Charakteristikum zum Schreiben gefunden.");
}
