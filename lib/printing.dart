/// Oeffentliches Barrel fuer den vendierten ESC/POS-Druck-Stack.
///
/// Integratoren, die selbst Bytes bauen wollen, importieren dieses Barrel und
/// senden das Ergebnis via [KeckPrinterService.printRawBytes]:
///
/// ```dart
/// import 'package:kasseneck_api/printing.dart';
///
/// final gen = EscPosGenerator(EscPaperSize.mm80, CapabilityProfile());
/// final bytes = <int>[
///   ...gen.text('Hallo', styles: const PosStyles(align: PosAlign.center)),
///   ...gen.cut(),
/// ];
/// await KeckPrinterService.printRawBytes(bytes);
/// ```
library;

export 'src/printing/escpos/generator.dart' show EscPosGenerator;
export 'src/printing/escpos/enums.dart'
    show
        PosAlign,
        PosCutMode,
        PosFontType,
        PosDrawer,
        PosImageFn,
        PosTextSize,
        EscPaperSize,
        BarcodeType,
        BarcodeHri;
export 'src/printing/escpos/pos_styles.dart' show PosStyles;
export 'src/printing/escpos/pos_column.dart' show PosColumn;
export 'src/printing/escpos/qrcode.dart' show QRSize, QRCorrection, QRCode;
export 'src/printing/escpos/capability_profile.dart' show CapabilityProfile;
// Katalog der Code-Tabellen (Zeichensatz-Test im Drucker-Wizard): welche
// Tabelle ein Drucker fuer Umlaute braucht, waehlt der Kassier am Testblatt.
export 'src/printing/code_tables.dart'
    show CodeTableId, CodeTable, codeTables, codeTableById, codeTableFromSetting, encodeForCodeTable;
export 'src/printing/code_table_test_sheet.dart'
    show
        CodeTableTestSheet,
        CodeTableTestSheetRow,
        codeTableTestSheet,
        codeTableTestSheetBytes,
        codeTableTestSheetChars,
        codeTableReferenceImage;
export 'src/printing/printer_check_sheet.dart'
    show printerCheckSheet, printerCheckSheetBytes, nextPrinterCheckNumber;
export 'src/printing/code_table_preview.dart' show codeTablePreviewText;
export 'src/printing/raster/raster_image.dart' show RasterImage;
export 'services/printer_service.dart' show KeckPrinterService, CustomPrintJob;
export 'services/keck_printer.dart'
    show KeckPrinter, PrinterTransport, WifiTransport, BluetoothTransport;
export 'models/keck_print_result.dart' show KeckPrintResult;
// Rueckgabetyp von KeckPrinterService.getPaperFromReceipt -- das fertig
// gesetzte Papier, das neben den Bytes den QR-Ausfall traegt. Ohne diesen
// Export waere der Typ aus diesem Barrel nicht benennbar.
// DruckLogo mit seinem Ladeweg und den Massen: wer druckt, laedt das Logo
// passend zur Papierbreite und reicht es an getPaperFromReceipt weiter.
export 'models/print_paper.dart' show PrintPaper, PrintLogo;
export 'services/print_logo.dart' show loadPrintLogo;
export 'models/receipt_sheet.dart'
    show SheetLogoSize, SheetLogo, logoDimensions, logoRasterSize;
export 'models/logo_raster.dart' show LogoRaster, logoPixelMax, isLogoPixelSizeAllowed;
// Das Papierformat gehoert zur Schnittstelle: wer Bytes baut, muss die Breite
// nennen -- 58 mm sind 32 Zeichen, 80 mm sind 48.
export 'enums/keck_paper_size.dart' show KeckPaperSize;
// Der QR-Modus gehoert zur Schnittstelle: wer Belegbytes baut, entscheidet
// damit, ob der Signatur-QR als Rasterbild oder ueber den nativen ESC/POS-
// Befehl entsteht -- und welchen davon ein Drucker versteht, weiss nur das
// Geraet. `PosQrModePrint` uebersetzt die Geraete-Einstellung dorthin.
export 'enums/qr_print_mode.dart' show QrPrintMode, PosQrModePrint;
// Die Modulgroesse des Beleg-QR gehoert zur Schnittstelle: wer Belegbytes
// baut, waehlt hier den Deckel, und `QrMetrics` ist die eine Stelle, an der
// gerechnet wird, ob ein Symbol samt Ruhezone aufs Papier passt.
export 'src/printing/qr_groesse.dart' show QrModuleSize, QrSizing, QrMetrics;
// Netzsuche nach Druckern: nur Verbindungsaufbau, kein gesendetes Byte.
export 'src/printing/network_printer_discovery.dart'
    show
        DiscoveredNetworkPrinter,
        LocalIpv4,
        NetworkPrinterDiscoveryResult,
        PrinterTcpProbe,
        ScannedHpsSubnet,
        discoverNetworkPrinters,
        printerTcpReachable;
