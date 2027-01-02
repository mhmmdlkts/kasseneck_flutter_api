/// Die Kasse am Tresen: Einstellungen, Warenkorb, Kassieren und Belege —
/// gemeinsam von Browser-Kasse und App.
///
/// Zwilling von `kasse/settings.ts` bzw. `client/receipts.ts` im JS-Paket und
/// von `functions/kasse-settings-core.js` im Backend. Die Golden-Datei
/// `fixtures/pos-settings-defaults.json` hält die Standardwerte deckungsgleich.
library;

// Die Typen, die in dieser Schnittstelle vorkommen, gehoeren mit dazu: wer den
// Warenkorb benutzt, braucht Steuersatz, Belegposition und Zahlungsart.
export 'enums/keck_payment_method.dart';
export 'enums/vat_rate.dart';
// Wer mit Karte kassiert, benennt den Anbieter am Verkauf — ohne diesen Export
// braeuchte die Kasse einen zweiten Import fuer ein einziges Argument.
export 'enums/credit_card_provider.dart';
export 'models/kasseneck_item.dart';
export 'models/kasseneck_receipt.dart';
export 'models/manual_receipt.dart';
export 'models/receipt_customer.dart' show ReceiptCustomer;
export 'models/ride_platform.dart' show ridePlatforms;
export 'models/foreign_tax.dart' show ForeignTax, ReceiptNotice, foreignTaxMethods, receiptNoticeCodes;
export 'src/receipt/foreign_tax_notices.dart' show foreignTaxNotices;
export 'models/registration_info.dart';
export 'src/receipt/codes.dart'
    show
        cancellationErrorCodes,
        cancellationStatuses,
        isReceiptErrorCode,
        paymentErrorCodes,
        receiptEmailErrorCodes,
        receiptEmailSendErrorCodes,
        receiptEmailVias,
        receiptErrorCodes,
        receiptOutputEntriesMax,
        receiptOutputEntryErrorCodes,
        receiptOutputErrorCodes,
        receiptOutputKinds,
        receiptOutputLogKinds,
        receiptOutputResults;
// Wer einen Beleg einliest, muss den Lesefehler fangen koennen: er traegt die
// receiptId eines bereits signierten Belegs.
export 'src/register/fehler.dart' show KasseneckReceiptFormatError;
// Welcher Fehler welchen Satz bekommt, entscheidet der Ausgang: ohne diese
// beiden Namen liesse sich [messageOutcome] aus diesem Barrel nicht lesen.
export 'src/register/fehler.dart' show ErrorOutcome, isOutcomeUnknown;
// Wer Trinkgeld zuweist, braucht die Personenliste und den Anteil, der daraus
// entsteht.
export 'models/keck_tip.dart';
export 'models/keck_tip_person.dart';
// Mehrere Zahlungen je Beleg: Eingabe am Verkauf/Storno, Zahlung am Beleg.
export 'models/keck_payment.dart' show KeckPayment, KeckPaymentInput, paymentsError, maxPayments;
// Die Storno-Regeln fragen nach der Reichweite eines Rechts; wer sie benutzt,
// braucht den Typ.
export 'src/register/pairing.dart' show RegisterScope;
// Ob die Kasse Lager zeigt, entscheidet ein Recht mit eigener Regel (fehlt =
// erteilt); wer die Lager-Aufrufe benutzt, braucht sie hier.
export 'src/register/pairing.dart' show stockViewOf;
// Gutscheine der neuen Form (seit 11.3): pruefen, Etikett, Einstellung,
// Rechte und das Modell, das ein Verkauf mitgibt.
export 'src/register/pairing.dart' show VoucherPerms, voucherPermsOf;
// Leergut annehmen (Pfand & Leergut, 1.32.0): das Recht fehlt = erteilt.
export 'src/register/pairing.dart' show depositReturnOf;
export 'src/kasse/gutschein.dart' hide GutscheinRufen, gutscheinPruefen, gutscheinNachdruck;
export 'enums/voucher_type.dart';
export 'enums/voucher_action.dart';
export 'models/keck_voucher.dart';
export 'src/kasse/artikel.dart';
// Pfand & Leergut (Vertrag 1.32.0): Modelle, Vorschau-Rechnung, Leergut-Scan.
export 'src/kasse/pfand.dart' hide returnCodeNutzlast;
export 'src/kasse/kachel_referenz.dart';
export 'src/kasse/fremdgutschein_artikel.dart';
export 'src/kasse/aufrunden.dart';
export 'src/kasse/zusaetze.dart';
export 'src/kasse/testkennzeichen.dart';
export 'src/kasse/belege.dart';
export 'src/kasse/belegliste.dart';
export 'src/kasse/belegmail.dart';
// Pruefung (DEP) an der Kasse (seit 11.13): die Aufrufe stehen an
// RegisterReceiptClient, hier ihre Typen (dieselben wie in kasseneck_api.dart)
// und der Ordnername fuer den USB-Stick.
export 'src/dep/nachschau.dart'
    show
        DepChainBreak,
        DepCounterRange,
        DepDownloadLink,
        DepExport,
        DepExportFailedException,
        DepExportFile,
        DepExportItems,
        DepExportTimeoutException,
        DepFindings,
        DepHandoverLink,
        DepHandoverLinkInfo,
        DepHandoverRevocation,
        depExportDone,
        depExportErrorCodes,
        depExportFailed,
        depExportFiles,
        depExportRunning;
export 'src/kasse/dep.dart';
// Kasseninfo fuer die Pruefung (seit 11.15): Modell, Zeilen fuer Bildschirm
// und Bondrucker; der Aufruf steht an RegisterReceiptClient.
export 'src/kasse/kasseninfo.dart';
// Kunden an der Kasse (11.44.0, npm 1.53.0): Modelle, Zeilen am Beleg, Hinweis
// ueber 400 Euro; die sechs Aufrufe stehen an RegisterReceiptClient, Pruefen und
// Lesen bleiben paketintern.
export 'src/kasse/kunden.dart'
    hide kundeAmVerkaufFehler, kundeLesen, kundenNotizLesen, kundenNotizPruefen, kundenSchluesselPruefen, uidFundLesen;
// Warenkorb parken (12.5.0, npm 1.60.0): Modelle, Summe und Halter; die fuenf
// Aufrufe stehen an RegisterReceiptClient, Pruefen und Lesen bleiben paketintern.
export 'src/kasse/parken.dart'
    hide geholtLesen, geparkteLesen, parkEingabePruefen, parkErgebnisLesen, parkFassungLesen, parkHalterPruefen;
// Bestellungen der Lieferplattformen (12.6.0, npm 1.61.0): Modelle und die
// Rechnung fuers Kaestchen; die fuenf Aufrufe stehen an RegisterReceiptClient,
// Pruefen und Lesen bleiben paketintern.
export 'src/kasse/bestellungen.dart'
    hide bestellungLesen, bestellungPruefen, bestellungenLesen, bestellzahlLesen, kuechenbonLesen, PlatformOrderCount;
export 'src/kasse/connect_bestand.dart' show ConnectStateReport;
// Kartenleser SumUp Solo ueber die Cloud (11.34.0, npm 1.43.0): Kataloge,
// Modelle und Helfer; die dreizehn Aufrufe stehen an RegisterReceiptClient,
// Pruefen und Lesen bleiben paketintern.
export 'src/kasse/kartenleser.dart'
    hide
        kartenleserAnmeldelink,
        kartenleserAntwort,
        kartenleserEntscheidung,
        kartenleserGeldweg,
        kartenleserGeraet,
        kartenleserKennung,
        kartenleserLeser,
        kartenzahlungBetrag,
        kartenzahlungLesen,
        rueckbuchungBetrag,
        rueckbuchungLesen;
// Ausgaben eines Belegs (logReceiptOutputs, `outputs` am Beleg); die Leser
// bleiben paketintern.
export 'src/kasse/beleg_ausgaben.dart' hide ausgabenGemeldet, ausgabenLesen, ausgabenNutzlast;
export 'src/kasse/codes.dart';
export 'src/kasse/drucker.dart';
// Druckerkatalog (Connect-Einrichtung mit einem Klick, Vertrag 1.35.0): nach
// aussen nur das Erkennen und die vorgeschlagenen Einstellungen; Normierung,
// Pruefung und der Katalog selbst bleiben paketintern.
export 'src/kasse/drucker_katalog.dart'
    show
        PrinterCatalogApproval,
        PrinterCatalogDeviceSettings,
        PrinterCatalogEntry,
        PrinterCatalogSettings,
        PrinterCatalogValueField,
        PrinterCatalogValues,
        PrinterDeviceTest,
        printerCatalogEntry,
        printerCatalogSettings;
export 'src/kasse/einstellungen.dart';
export 'src/kasse/farbe.dart';
export 'src/kasse/thema.dart';
export 'src/kasse/einstellungen_client.dart';
export 'src/kasse/rabatt_vorlagen.dart';
export 'src/kasse/kacheln.dart';
export 'src/kasse/kassieren.dart';
// Die Leser bleiben paketintern; sie gehoeren zu RegisterReceiptClient.
export 'src/kasse/lager.dart'
    show
        CashregisterStockLocation,
        StockLevel,
        StockList,
        StockLocation,
        StockLocationAddress,
        StockLocationType,
        StockValue,
        parseQuantityMilli,
        stockLocationTypes;
// Inventur zaehlen: die Modelle sind dieselben wie in inventory.dart (wer
// beide Bibliotheken einbindet, bekommt denselben Typ, keinen Konflikt).
export 'src/lager/modelle.dart'
    show
        Stocktake,
        StocktakeActor,
        StocktakeCancellation,
        StocktakeClosing,
        StocktakeCount,
        StocktakeCountPage,
        StocktakeCountResult,
        StocktakeCountVoided,
        StocktakeInventoryLine,
        StocktakeItem,
        StocktakeItemPage,
        StocktakeNotBooked,
        StocktakePdfInfo,
        StocktakeProgress,
        StocktakeRecount,
        StocktakeReview,
        StocktakeScope,
        StocktakeSeal,
        StocktakeTotals,
        StocktakeWarning;
export 'src/lager/vertrag.dart' show stocktakeStatuses;
// Wareneingang an der Kasse (Lieferungen, seit 11.38): dieselben Modelle wie
// in inventory.dart, dazu die Eingabe einer Zaehlung und die Grenzen.
export 'src/lager/anfragen.dart' show InboundDeliveryCountInput;
export 'src/lager/modelle.dart'
    show
        ArticleAdditionalCode,
        ArticleCodeLearnResult,
        InboundDelivery,
        InboundDeliveryActor,
        InboundDeliveryArticle,
        InboundDeliveryCancellation,
        InboundDeliveryCloseResult,
        InboundDeliveryClosing,
        InboundDeliveryCount,
        InboundDeliveryCountError,
        InboundDeliveryCountOutcome,
        InboundDeliveryCountPage,
        InboundDeliveryCountPart,
        InboundDeliveryCountResult,
        InboundDeliveryCountVoided,
        InboundDeliveryDetail,
        InboundDeliveryInvoice,
        InboundDeliveryLandedCost,
        InboundDeliveryMissing,
        InboundDeliveryOperationValue,
        InboundDeliveryPage,
        InboundDeliveryPosition,
        InboundDeliverySource,
        InboundDeliverySupplier,
        InboundDeliveryVoidResult,
        InboundDeliveryWarning,
        LearnedArticleCode;
export 'src/lager/vertrag.dart' show inboundDeliveryCloseTypes, inboundDeliveryCountsMax, inboundDeliveryStatuses;
// Schicht, Kassenstand und Lade-Protokoll (seit 11.1): Kataloge, Modelle und
// Helfer; die Leser bleiben paketintern, die sechs Aufrufe stehen an
// RegisterReceiptClient.
export 'src/kasse/schicht.dart'
    hide
        abschlussLesen,
        berichtLesen,
        bewegungsBonPruefen,
        gebuchtLesen,
        gezaehltLesen,
        gemeldetLesen,
        geoeffnetLesen,
        ladeStand,
        tipStand,
        zBonPruefen;
// Die Bons der Schicht als Zeilenmodell (Z-Bon, X-Bon, Kassenbewegung).
export 'src/printing/kitchen_slip.dart';
export 'src/printing/shift_sheet.dart';
// Rueckgabe-Wahl beim Storno (Lager).
export 'src/kasse/rueckgabe.dart';
export 'src/kasse/storno.dart';
export 'src/kasse/texte.dart';
export 'src/kasse/warenkorb.dart';
export 'src/kasse/zahlungen.dart';
