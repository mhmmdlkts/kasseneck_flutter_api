import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:kasseneck_api/enums/cashbox_status.dart';
import 'package:kasseneck_api/enums/keck_paper_size.dart';
import 'package:kasseneck_api/models/invoice_payment_ref.dart';
import 'package:kasseneck_api/models/receipt_layout.dart' show ReceiptLayout;
import 'package:kasseneck_api/enums/receipt_print_type.dart';
import 'package:kasseneck_api/enums/stripe_link_mode.dart';
import 'package:kasseneck_api/models/hobex_receipt.dart';
import 'package:kasseneck_api/models/keck_voucher.dart';
import 'package:kasseneck_api/models/manual_receipt.dart';
import 'package:kasseneck_api/models/report_month.dart';
import 'package:kasseneck_api/models/stripe_url_session.dart';
import 'package:kasseneck_api/services/printer_service.dart';
import 'package:kasseneck_api/services/vienna_time.dart';

import 'enums/receipt_type.dart';
import 'enums/signature_status.dart';
import 'models/kasseneck_item.dart';
import 'models/keck_tip.dart';
import 'models/keck_tip_person.dart';
import 'models/kasseneck_receipt.dart';
import 'models/keck_payment.dart';
import 'src/aufrufe.dart';
import 'src/kasse/belege.dart' show CancelReceiptResult, CancellationItem;
import 'src/kasse/gutschein.dart' show IssuedVoucher, PosVoucherSettings, ReceiptWithVouchers, VoucherCheck, gutscheinNachdruck, gutscheinPruefen;
import 'src/kasse/beleg_ausgaben.dart' show LogReceiptOutputsResult, ReceiptOutputEntry, ausgabenGemeldet, ausgabenNutzlast;
import 'src/kasse/belegmail.dart' show SendReceiptEmailResult;
import 'src/kasse/gutschein_wunsch.dart';
import 'src/kasse/kunden.dart' show kundeAmVerkaufFehler;
import 'src/ewp.dart';
import 'src/kasse/pfand.dart' show DepositSettings;
import 'src/receipt/codes.dart' show receiptEmailErrorCodes, receiptOutputErrorCodes;
import 'src/dep/nachschau.dart';
import 'src/receipt/idempotenz.dart';
import 'src/receipt/liste.dart';
import 'src/receipt/steuergruppe.dart' show auslandszeilenFehler;
import 'src/kasse/storno.dart' show assertCardRefunds, cancellationReasons, isPayoutCancellation;
import 'src/kasse/storno_nutzlast.dart';
import 'src/terminal/zugang.dart';
import 'src/register/fehler.dart';
import 'src/v3.dart';

export 'src/hobex_cloud/hobex_cloud_payments.dart'
    show HobexCloudPayments, HobexCloudResult;
// Der Ausgangs-Enum und der Beleg sind Teil der oeffentlichen Signatur von
// HobexCloudResult -- ohne diese Exporte koennte ein Aufrufer, der nur dieses
// Barrel importiert, den Typ von HobexCloudResult.outcome nicht benennen.
export 'src/payments/card_payment_outcome.dart' show CardPaymentOutcome;
export 'models/hobex_receipt.dart' show HobexReceipt;
// Der Beleg-Lesefehler traegt die receiptId eines bereits signierten Belegs --
// ohne diesen Export koennte ein Aufrufer, der nur dieses Barrel importiert,
// ihn nicht fangen und den Faden zum Beleg nicht aufnehmen. Dieselbe
// Ueberlegung fuer die beiden Antwortfehler: eine kaputte Antwort nach der
// Signatur ist etwas anderes als ein fehlgeschlagener Verkauf, und
// unterscheiden kann das nur, wer den Typ benennen darf.
export 'src/register/fehler.dart'
    show
        ErrorOutcome,
        KasseneckApiError,
        KasseneckHttpError,
        KasseneckReceiptFormatError,
        KasseneckValidationError,
        clientErrorCodes,
        isOutcomeUnknown;
// Die beiden Basen der 10.x-Linie (nur /v3).
export 'src/v3.dart' show kPublicBaseUrl, kPosBaseUrl;
// Der Storno mit Bezug (KasseneckApi.stornieren) liefert und nimmt diese Typen
// -- ohne sie waere er aus diesem Barrel nicht benutzbar.
export 'src/kasse/belege.dart' show CancelReceiptResult, CancellationItem;
// Gutscheine mit API-Schluessel (11.46.0): Ergebnisse von listVoucherTypes,
// checkVoucher, sellReceiptWithVouchers und cancelReceipt (refundAs).
export 'src/kasse/gutschein.dart' show IssuedVoucher, PosVoucherSettings, PosVoucherType, PosVoucherReturnType, ReceiptWithVouchers, ReturnIssuedVoucher, VoucherCheck, VoucherValidity;
// DEP-Export fuer die Kassennachschau (KasseneckApi.createDepExport und
// Verwandte): Export, Befund, Pruefer-Link, Datei und die beiden Ausnahmen
// des Wartens.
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
// Kartenterminal-Zugang zentral (KasseneckApi.registerTerminalDevice und
// Verwandte): Anmeldung, Zugang, Code-Stand, Codes und der Helfer fuer den
// Knopf „Einfuegen“. Die Pruef- und Lesehelfer bleiben paketintern.
export 'src/terminal/zugang.dart'
    show
        TerminalAccess,
        TerminalAccessGranted,
        TerminalAccessUnavailable,
        TerminalCodeFormat,
        TerminalCodeState,
        TerminalDeviceRegistration,
        TerminalListEntry,
        TerminalSetup,
        parseTerminalCode,
        terminalCodeLabelsDefault,
        terminalCodeLengthDefault,
        terminalCodeSources,
        terminalCodeStatuses,
        terminalErrorCodes,
        terminalNoFreeTerminal,
        terminalPlatforms,
        terminalSetupStates;
// Pfandarten des Betriebs (KasseneckApi.listDepositTypes).
export 'src/kasse/pfand.dart' show DepositAmount, DepositSettings, DepositType;
// EWP-Meldung (KasseneckApi.getEwpReport, downloadEwpReport, setEwpExtraQuantities).
export 'src/ewp.dart'
    show
        EwpExtraQuantity,
        EwpExtraQuantityInput,
        EwpLine,
        EwpLineSources,
        EwpMasterData,
        EwpReport,
        EwpReportFile,
        EwpWarning,
        ewpReasons,
        ewpWarningCodes;
// Belege auflisten (KasseneckApi.listReceipts): Seite, Zeile, Tagessumme und
// Grenzen. Storno-Stand und Bediener der Zeile sind dieselben Typen wie in der
// Belegliste der Kasse (pos.dart), damit beide Listen gleich lesbar sind.
export 'src/kasse/belege.dart' show CancellationState, ReceiptOperator;
export 'src/receipt/liste.dart'
    show
        ReceiptDaySummary,
        ReceiptForeignRevenue,
        ReceiptGrossByRate,
        ReceiptListEntry,
        ReceiptListPage,
        receiptListDaysMax,
        receiptListErrorCodes,
        receiptListLimitMax,
        receiptListOrders,
        receiptListPagesMax;
// Der Belegversand per Mail (KasseneckApi.belegSenden) liefert sein Ergebnis
// und nennt seine Fehlercodes aus diesem Teil -- ohne die Exporte koennte ein
// Aufrufer, der nur dieses Barrel importiert, weder das Ergebnis benennen noch
// pruefen, ob ein Code zum Katalog gehoert.
export 'src/kasse/belegmail.dart'
    show SendReceiptEmailResult, isReceiptEmailErrorCode;
// Ausgaben eines Belegs (KasseneckApi.logReceiptOutputs, `outputs` am Beleg):
// Eintrag, Antwort und Codes; die Leser bleiben paketintern.
export 'src/kasse/beleg_ausgaben.dart'
    hide ausgabenGemeldet, ausgabenLesen, ausgabenNutzlast;
export 'src/kasse/storno.dart' show cancellationReasons, isCancellationErrorCode, cardRefundReference;
// Rueckgabe-Wahl beim Storno (Lager): KasseneckApi.cancelReceipt nimmt sie.
export 'src/kasse/rueckgabe.dart';
// Mehrere Zahlungen je Beleg: `sellReceipt(payments:)` und
// `cancel(zahlungen:)` nehmen KeckPaymentInput, der Beleg traegt
// KeckPayment, Ablehnungen kommen mit einem Code aus paymentErrorCodes.
export 'models/keck_payment.dart' show KeckPayment, KeckPaymentInput, paymentsError, maxPayments;
export 'src/kasse/zahlungen.dart' show isPaymentErrorCode, paymentsExpectedCents;
// Fehlercodes und Kataloge der Belegwelt unter /v3.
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
// Die Typen, die der Beleg unter /v3 traegt, und der Leser fuer gespeicherte 9.x-Belege.
export 'models/registration_info.dart' show CancellationOf, RegistrationInfo;
export 'models/invoice_payment_ref.dart' show ExternalInvoicePayment, InvoicePaymentRef;
export 'models/receipt_customer.dart' show ReceiptCustomer;
export 'models/ride_platform.dart' show ridePlatforms;
export 'models/foreign_tax.dart' show ForeignTax, ReceiptNotice, foreignTaxMethods, receiptNoticeCodes;
export 'src/receipt/foreign_tax_notices.dart' show foreignTaxNotices;
export 'models/manual_receipt.dart' show ManualReceipt, manualReceiptReasons, manualReceiptErrorCodes, isManualReceiptErrorCode;
export 'models/kasseneck_receipt.dart' show migrateStoredReceiptJson, storedLayoutJson;
// Nachdruck als Belegduplikat kennzeichnen (Erlass BMF-AV Nr. 2/2026, Abschnitt 4.5.6).
export 'models/receipt_layout.dart' show LayoutBannerTone, markAsDuplicate;
export 'services/print_logo.dart' show loadPrintLogo;
// Server-Layout zuerst, sonst Rueckfall in der gewaehlten Breite.
export 'src/receipt/layout_from_result.dart' show ReceiptPrintLayout, receiptLayoutFromResult;
// Zahlbetrag als Zwilling des Servers: was die Zahlungen eines Verkaufs
// zusammen ergeben muessen (unter /v3 ist payments Pflicht).
export 'src/receipt/due.dart'
    show
        ReceiptDueBreakdown,
        ReceiptDueError,
        ReceiptDueLine,
        ReceiptDueTip,
        ReceiptDueTipRecipient,
        ReceiptDueTipShare,
        VoucherDueArticle,
        VoucherDueInfo,
        VoucherDueType,
        receiptDueBreakdown,
        receiptDueBreakdownForLines,
        receiptDueCents,
        receiptDueErrorCode,
        receiptDueErrorReasons,
        isReceiptDueError,
        voucherRedeemMaxCents,
        voucherRedeemMaxCentsForLines,
        voucherZeroRateBucketFrom;
// HpsObserver ist zahlwegneutral und wird auch von HobexCloudPayments
// entgegengenommen -- ohne diesen Export waere sein Typ aus diesem Barrel
// nicht benennbar.
export 'src/hobex_hps/observer.dart' show HpsEvent, HpsEventKind, HpsObserver;

// Beleg-Blatt (npm 0.14.0): ein Beleg, der auf Bildschirm, Bon und PDF gleich aussieht.
// Mit `show`: Rechenhelfer wie `qrModuleCount`, `dotsPerChar` oder
// `clearPrintLogoCache` bleiben ausserhalb der Paket-Schnittstelle.
export 'models/receipt_sheet.dart'
    show
        ReceiptSheet,
        SheetBlock,
        SheetLine,
        SheetLogoBlock,
        SheetQr,
        SheetBrandMark,
        SheetLogo,
        LogoDimensions,
        SheetLogoSize,
        receiptSheet,
        logoDimensions,
        logoRasterSize,
        qrSheetWidthFraction;
export 'models/logo_raster.dart' show LogoRaster, logoRaster;
export 'models/brand_mark.dart' show brandMarkImage;
export 'models/print_paper.dart' show PrintLogo;
export 'widgets/keck_receipt_sheet_widget.dart' show KeckReceiptSheetWidget;

/// Client for the **Kasseneck** RKSV cash-register backend.
///
/// Create one instance with your [apiKey] and [cashregisterToken] (request both
/// from Kreiseck — office@kreiseck.com), then issue receipts, take card
/// payments, print and pull reports through it. Without a cash register, the
/// [apiKey] alone is enough for the calls that belong to the business and not
/// to a register ([listDepositTypes], [getEwpReport], [downloadEwpReport],
/// [setEwpExtraQuantities]); leave [cashregisterToken] out then.
///
/// ```dart
/// final kasseneck = KasseneckApi(apiKey: '…', cashregisterToken: '…');
/// final receipt = await kasseneck.sellReceipt(
///   payments: const [KeckPaymentInput(method: KeckPaymentMethod.cash, amountCents: 320)],
///   items: [KasseneckItem(name: 'Coffee', quantity: 1, vat: VatRate.vat20, priceCents: 320)],
/// );
///
/// // Only an API key, no register: business-level calls such as the deposit report.
/// final business = KasseneckApi(apiKey: '…');
/// final report = await business.getEwpReport(month: '2026-11');
/// ```
class KasseneckApi {
  /// Die oeffentliche Basis: alle Aufrufe dieses Clients sind oeffentlich,
  /// ausser denen in [_nurKassenweg].
  static const String _baseUrl = kPublicBaseUrl;

  /// Aufrufe, die es nur ueber den Kassenweg gibt (unter
  /// `api.kasseneck.at/v3` nicht): sie gehen an [kPosBaseUrl], mit demselben
  /// api_key und `cashregister-token` (wie `isPosOnlyCall` im npm-Paket).
  static const Set<String> _nurKassenweg = {Aufrufe.logReceiptOutputs};

  /// Was der Server fuer die Anmeldung eines Fahrers freigibt
  /// (`allowTaxiSession`), mit der Basis je Aufruf. Was hier fehlt, weist er ab;
  /// der Client sendet es gar nicht erst ([KasseneckApi.session]).
  static const Map<String, String> _sitzungsAufrufe = {
    Aufrufe.createReceipt: kPosBaseUrl,
    Aufrufe.cancelReceipt: kPosBaseUrl,
    Aufrufe.getReceipt: kPosBaseUrl,
    Aufrufe.sendReceiptEmail: kPosBaseUrl,
    Aufrufe.listReceipts: kPublicBaseUrl,
    Aufrufe.getCashregisterReport: kPublicBaseUrl,
    Aufrufe.getFirstReceiptDate: kPublicBaseUrl,
  };
  static final String downloadBaseUrl = 'https://beleg.kasseneck.at';
  final String apiKey;

  /// Kassen-Token der Kasse, an der gearbeitet wird (`cb_<env>_<...>`). Optional:
  /// Aufrufe, die dem Betrieb statt einer Kasse gelten, brauchen ihn nicht
  /// ([listDepositTypes], [getEwpReport], [downloadEwpReport],
  /// [setEwpExtraQuantities]); ohne Token geht die Kopfzeile `cashregister-token`
  /// nicht mit; ein leerer Text zaehlt als kein Token. Ein Aufruf, der eine
  /// Kasse braucht, antwortet ohne Token mit `cashregister_token_missing`.
  final String? cashregisterToken;

  /// Der Wert der Kopfzeile `cashregister-token`: ein leerer Text oder nur
  /// Leerraum zaehlt wie kein Token und wird nicht gesendet.
  String? get _kassenKopf {
    final token = cashregisterToken;
    return token == null || token.trim().isEmpty ? null : token;
  }
  final ReceiptPrintType? printType;
  String? printerAddress;

  /// HTTP-Client; im Konstruktor austauschbar (Tests/Mocking).
  ///
  /// **Kein `RetryClient` und kein anderer wiederholender Client.** Ein Beleg,
  /// ein Storno, eine Kartenbelastung (`hobexPay`), eine Erstattung und ein
  /// Stripe-Einzug sind nicht folgenlos wiederholbar; ein Client, der nach
  /// einem Netzfehler still ein zweites Mal sendet, erzeugt einen zweiten
  /// Beleg bzw. eine zweite Belastung, ohne dass dieses Paket es merkt. Bei
  /// `isOutcomeUnknown(e)` nachlesen, nie wiederholen.
  final http.Client _http;

  KasseneckApi({
    required this.apiKey,
    this.cashregisterToken,
    this.printType,
    http.Client? httpClient,
    this.readTimeout = const Duration(seconds: 30),
    this.cardTimeout = const Duration(minutes: 3),
    this.signatureTimeout = const Duration(seconds: 90),
    String? clientHeader,
    bool omitKasseneckHeaders = false,
  })  : _sitzung = null,
        _http = httpClient ?? http.Client(),
        _kopf = V3Headers('KasseneckApi', clientHeader: clientHeader, omit: omitKasseneckHeaders);

  /// Derselbe Client mit der **Anmeldung eines Fahrers** (Taxi-App,
  /// `taxi.dart`) statt mit Schluessel und Kassen-Token.
  ///
  /// [idToken] und [sessionId] werden je Aufruf frisch geholt (das Token laeuft
  /// nach einer Stunde ab); liefern sie nichts, wirft der Aufruf vor dem
  /// Senden, und was sie selbst werfen, kommt unveraendert an. [testEnvironment]
  /// (`PairedRegisterDevice.testEnvironment`): dann traegt jeder Storno-Beleg
  /// TESTKASSE, auch ohne das Original.
  ///
  /// Erlaubt sind [sellReceipt], [cancelReceipt], [zeroReceipt], [getReceipt],
  /// [sendReceiptEmail], die Beleglisten, [getCashregisterReport],
  /// [getCashregisterReportReceipt] und [getFirstReceiptDate]. Jeder andere
  /// Aufruf wirft [KasseneckValidationError] (`kind: request`), bevor etwas
  /// hinausgeht. Ein Fahrer ohne Chef-Rolle sieht nur seine Belege, Berichte
  /// weist der Server fuer ihn mit `not_permitted` ab.
  KasseneckApi.session({
    required Future<String?> Function() idToken,
    required Future<String?> Function() sessionId,
    required String cashregisterId,
    bool testEnvironment = false,
    this.printType,
    http.Client? httpClient,
    this.readTimeout = const Duration(seconds: 30),
    this.cardTimeout = const Duration(minutes: 3),
    this.signatureTimeout = const Duration(seconds: 90),
  })  : apiKey = '',
        cashregisterToken = null,
        _sitzung = (
          idToken: idToken,
          sessionId: sessionId,
          cashregisterId: cashregisterId,
          testEnvironment: testEnvironment,
        ),
        _http = httpClient ?? http.Client(),
        _kopf = V3Headers('KasseneckApi');

  /// Nur bei [KasseneckApi.session] gesetzt.
  final ({
    Future<String?> Function() idToken,
    Future<String?> Function() sessionId,
    String cashregisterId,
    bool testEnvironment,
  })? _sitzung;

  /// Kasseneck-Kopfzeilen der Anfragen ([clientHeader] nennt die App in der
  /// Zaehlung des Backends, Vorgabe `kasseneck_api/<version>`).
  final V3Headers _kopf;

  /// Frist fuer lesende Aufrufe und fuer schreibende ohne Signatur.
  final Duration readTimeout;

  /// Frist fuer Aufrufe, an denen die **Signatureinheit** haengt — also
  /// `createReceipt` in allen drei Gestalten (Verkauf, Storno, Nullbeleg).
  ///
  /// Getrennt von [readTimeout], weil hier etwas anderes auf dem Spiel steht:
  /// ein Abbruch beendet nur das Warten der Kasse, nicht die Arbeit des
  /// Servers. Laeuft die Frist ab, ist der Beleg womoeglich laengst signiert
  /// und in der Kette — der Aufrufer bekommt aber eine `TimeoutException` und
  /// liest sie als Fehlschlag. Je knapper die Frist, desto oefter passiert
  /// genau das. Der Kassen-Weg (`RegisterReceiptClient.signingTimeout`) gibt
  /// aus demselben Grund seit jeher 90 Sekunden; die pauschalen 30 Sekunden
  /// hier waren ein uebersehener Rest.
  final Duration signatureTimeout;

  /// Frist fuer Aufrufe, an denen ein Kartenterminal haengt. Deutlich laenger,
  /// weil der Karteninhaber am Geraet steht: Karte einstecken, PIN, Autorisierung.
  /// Die frueher pauschalen 30 s galten einem haengenden Belege-Cache und haben
  /// im Zahlweg eine durchgelaufene Zahlung als Fehlschlag gemeldet.
  final Duration cardTimeout;

  /// Ein Aufruf unter `/v3`, gepruefter Kopf (siehe `v3Post`): ohne
  /// Kennzeichen `dialect_mismatch`, HTML `route_missing`, HTTP != 200
  /// `server-error`. Netzfehler und Zeitlimit kommen als [KasseneckHttpError]
  /// mit `outcome`; die Frist ist je Aufruf waehlbar, ein Kartenaufruf braucht
  /// deutlich mehr Zeit als eine Belegabfrage.
  Future<http.Response> _senden(String name, String fehlerName, Map<String, dynamic> rumpf, Duration? deadline) async {
    final sitzung = _sitzung;
    final basis = sitzung == null ? (_nurKassenweg.contains(name) ? kPosBaseUrl : _baseUrl) : _sitzungsAufrufe[name];
    if (basis == null) {
      throw KasseneckValidationError(fehlerName, 'mit der Anmeldung eines Fahrers nicht moeglich', 'request');
    }
    final Map<String, String> ausweis;
    if (sitzung == null) {
      ausweis = {'Authorization': 'Bearer $apiKey', 'cashregister-token': ?_kassenKopf};
    } else {
      final token = await sitzung.idToken();
      final kennung = await sitzung.sessionId();
      if (token == null || token.isEmpty) {
        throw KasseneckValidationError(fehlerName, 'idToken lieferte kein Token', 'request');
      }
      if (kennung == null || kennung.isEmpty) {
        throw KasseneckValidationError(fehlerName, 'sessionId lieferte keine Sitzung', 'request');
      }
      ausweis = {'Authorization': 'Bearer $token', 'register-session': kennung};
      // Welche Kasse gemeint ist, sagt ohne Kassen-Token der Parameter. Nennt der
      // Aufrufer selbst eine (Storno), geht sie unveraendert hinaus: eine falsche
      // soll der Server abweisen, nicht dieser Client still berichtigen.
      rumpf = {
        ...rumpf,
        'params': {'cashregisterId': sitzung.cashregisterId, ...(rumpf['params'] as Map<String, dynamic>)},
      };
    }
    final body = jsonEncode(rumpf);
    return v3Post(
      _http,
      functionName: fehlerName,
      basis: basis,
      name: name,
      headers: {
        ...ausweis,
        'Content-Type': 'application/json',
      },
      kasseneck: _kopf,
      body: body,
      timeout: deadline ?? readTimeout,
    );
  }

  /// Der Rumpf einer Antwort mit HTTP 200 und Kennzeichen, strikt als UTF-8
  /// aus den Bytes (siehe `readBodyText`): leer `empty-body`, kein UTF-8
  /// `not-json`, bei wirkenden Aufrufen mit Ausgang unklar.
  static String _rumpf(String fehlerName, http.Response response) => readBodyText(fehlerName, response);

  /// Die Bytes einer Binaerantwort (Bericht-PDF), nie ueber eine Textdeutung;
  /// eine Ablehnung mit HTTP 200 wird zum Fehler mit Code ([readPdfBody]).
  Future<Uint8List> _bytes(String endpoint, Map<String, dynamic> params) async =>
      readPdfBody(endpoint, await _senden(endpoint, endpoint, {'params': params}, null));

  Future<dynamic> _kasseneckPostRequest(
      {required String endpoint, Map<String, dynamic> params = const {}, Duration? deadline}) async =>
      _rumpf(endpoint, await _senden(endpoint, endpoint, {'params': params}, deadline));

  Future<dynamic> _financeWebServicePostRequest(
      {required String method, Map<String, dynamic> params = const {}, Duration? deadline}) async {
    final fehlerName = '${Aufrufe.financeWebService}/$method';
    return _rumpf(
        fehlerName, await _senden(Aufrufe.financeWebService, fehlerName, {'params': params, 'method': method}, deadline));
  }

  /// Ruft [endpoint] und gibt die Huelle `{status, data}` **geprueft** zurueck.
  ///
  /// Der Umweg ueber diese Stelle ersetzt die implizite Zuweisung
  /// `final Map<String, dynamic> resJson = … json.decode(value)`, die an jeder
  /// Aufrufstelle stand. Sie erzeugte bei einem `200` mit Array, Skalar oder
  /// `null` einen rohen `TypeError` — im Verkauf **nach** der Signatur, mit
  /// einer Meldung, die kein Aufrufer anzeigen kann. Und ein `200` mit
  /// Nicht-JSON im Rumpf (HTML einer Captive-Portal- oder CDN-Fehlerseite)
  /// gab eine rohe `FormatException`.
  ///
  /// Wirft [KasseneckHttpError] — fangbar und ohne jeden Rumpfinhalt.
  Future<Map<String, dynamic>> _kasseneckJson({
    required String endpoint,
    Map<String, dynamic> params = const {},
    Duration? deadline,
  }) async =>
      _huelle(endpoint, await _kasseneckPostRequest(endpoint: endpoint, params: params, deadline: deadline));

  Future<Map<String, dynamic>> _financeJson({
    required String method,
    Map<String, dynamic> params = const {},
    Duration? deadline,
  }) async =>
      _huelle('financeWebService/$method',
          await _financeWebServicePostRequest(method: method, params: params, deadline: deadline));

  /// Geworfen wird [KasseneckHttpError] mit denselben `reason`-Werten, die der
  /// Kassen-Weg (`RegisterTransport.call`) fuer dieselben drei Lagen setzt.
  /// Ein blankes `Exception` waere hier zu wenig: im Verkauf, **nach** der
  /// Signatur, ist der Unterschied zwischen „die Antwort ist kaputt, der Beleg
  /// existiert" und „der Verkauf ist fehlgeschlagen" das, was der Aufrufer
  /// entscheiden muss — und gezielt fangen kann er nur einen eigenen Typ.
  ///
  /// Der Statuscode steht fest auf 200: was hier ankommt, hat
  /// [_kasseneckPostRequest] bereits als 200 mit Kennzeichen und nicht
  /// leerem Rumpf durchgelassen, alles andere wirft dort. Bei einem Aufruf
  /// mit Wirkung (`unknownOutcomeCalls`) ist eine unlesbare Antwort Ausgang
  /// unklar.
  static Map<String, dynamic> _huelle(String endpoint, dynamic rumpf) {
    final Object? roh;
    try {
      roh = json.decode(rumpf as String);
    } on FormatException {
      // Der Rumpf selbst bleibt draussen: er kann eine fremde Fehlerseite
      // sein und gehoert nicht ins Protokoll.
      throw KasseneckHttpError(endpoint, 200, 'not-json', outcome: unreadableOutcome(endpoint));
    }
    if (roh is! Map<String, dynamic> || !roh.containsKey('status')) {
      throw KasseneckHttpError(endpoint, 200, 'missing-status', outcome: unreadableOutcome(endpoint));
    }
    return roh;
  }

  /// Das `data`-Objekt einer erfolgreichen Antwort — geprueft statt gecastet.
  static Map<String, dynamic> _daten(String endpoint, Map<String, dynamic> huelle) {
    final daten = huelle['data'];
    if (daten is! Map) {
      throw KasseneckHttpError(endpoint, 200, 'data-not-object', outcome: unreadableOutcome(endpoint));
    }
    return Map<String, dynamic>.from(daten);
  }

  /// Die Belegkennung aus einer rohen Antwort — defensiv, wirft nie.
  ///
  /// Der Faden zum Beleg: geht das Einlesen schief, ist der Beleg trotzdem
  /// signiert und in der Kette, und `getReceipt(receiptId)` holt ihn nach.
  static String? _receiptIdAus(Object? daten) {
    if (daten is! Map) return null;
    final beleg = daten['receipt'];
    final wert = beleg is Map ? beleg['receiptId'] : daten['receiptId'];
    return wert is String && wert.isNotEmpty ? wert : null;
  }

  /// Downloads the daily report PDF for [dateTime] as raw bytes.
  @Deprecated('Use getCashregisterReport(...). Deprecated since 11.1.0; the endpoint keeps working until it is switched off.')
  Future<Uint8List?> downloadDailyReport(DateTime dateTime) async => _bytes(Aufrufe.downloadDailyReport, {
        'year': dateTime.year,
        'month': dateTime.month,
        'day': dateTime.day
      });

  /// Downloads the monthly report PDF for [reportMonth] as raw bytes.
  @Deprecated('Use getCashregisterReport(...). Deprecated since 11.1.0; the endpoint keeps working until it is switched off.')
  Future<Uint8List?> downloadMonthlyReport(ReportMonth reportMonth) async => _bytes(Aufrufe.downloadReport, {
        'month': reportMonth.month.id,
        'year': reportMonth.year
      });

  /// Cash register report PDF (v2) for a closed month (`year` + `month`), a
  /// closed day (yesterday or earlier; `year` + `month` + `day`) or a date
  /// range (`start` and `end` as YYYY-MM-DD, `end` exclusive, at most 366
  /// days). The current month and today are rejected by the server
  /// (`period_not_closed`), the future too (`period_in_future`); a rejection
  /// throws a [KasseneckApiError] with that code, only a PDF is returned.
  /// Successor of [downloadMonthlyReport] and [downloadDailyReport].
  ///
  /// Exactly one form: a mixed or partial input throws an [ArgumentError]
  /// before anything is sent.
  Future<Uint8List> getCashregisterReport({int? year, int? month, int? day, String? start, String? end}) async {
    final Map<String, dynamic> params;
    if (start != null || end != null) {
      if (start == null || end == null || year != null || month != null || day != null) {
        throw ArgumentError('getCashregisterReport: use either start and end, or year and month (and day), not a mix');
      }
      final datum = RegExp(r'^\d{4}-\d{2}-\d{2}$');
      for (final (feld, wert) in [('start', start), ('end', end)]) {
        if (!datum.hasMatch(wert)) {
          throw ArgumentError('getCashregisterReport: $feld must be YYYY-MM-DD, was "$wert"');
        }
      }
      params = {'start': start, 'end': end};
    } else {
      if (year == null || month == null) {
        throw ArgumentError('getCashregisterReport: year and month (or start and end) are required');
      }
      if (month < 1 || month > 12) {
        throw ArgumentError('getCashregisterReport: month must be 1-12, was "$month"');
      }
      if (day != null && (day < 1 || day > 31)) {
        throw ArgumentError('getCashregisterReport: day must be 1-31, was "$day"');
      }
      params = {'year': year, 'month': month, 'day': ?day};
    }
    return _bytes(Aufrufe.getCashregisterReport, params);
  }

  /// Monatsbericht eines abgeschlossenen Monats als Bon: `getCashregisterReport` mit `format: 'receipt'`
  /// (Backend-Spec 2026-11-21-monatsbericht-bon). Kurze Zusammenfassung fuer die Buchhaltung, Zeilen und Wortlaut
  /// vom Server; gedruckt wird [layout] wie ein Beleg-Layout ([KeckPrinterService.getPaperFromLayout]). Kein
  /// Registrierkassenbeleg. [reportNumber] ist die Pruefnummer des gespeicherten Monats-PDFs, `null`, wenn ein Monat
  /// von vor dem Bon neu berechnet wurde und vom PDF abweicht (das steht dann auf dem Bon). Laufender Monat:
  /// `period_not_closed`.
  Future<({ReceiptLayout layout, String? reportNumber, bool recalculated})> getCashregisterReportReceipt({
    required int year,
    required int month,
    KeckPaperSize paperSize = KeckPaperSize.mm58,
  }) async {
    if (month < 1 || month > 12) {
      throw ArgumentError('getCashregisterReportReceipt: month must be 1-12, was "$month"');
    }
    final resJson = await _kasseneckJson(
      endpoint: Aufrufe.getCashregisterReport,
      params: {'year': year, 'month': month, 'format': 'receipt', 'paperSize': paperSize.name},
    );
    if (resJson['status'] != 'success') throw envelopeError(Aufrufe.getCashregisterReport, resJson);
    final daten = resJson['data'];
    final layout = daten is Map ? ReceiptLayout.fromJson(daten['layout']) : null;
    if (daten is! Map || layout == null || layout.lines.isEmpty) {
      throw const FormatException('getCashregisterReportReceipt: Antwort ohne Layout');
    }
    final nummer = daten['reportNumber'];
    return (layout: layout, reportNumber: nummer is String ? nummer : null, recalculated: daten['recalculated'] == true);
  }

  Future<ReportMonth?> getFirstReceiptDate() async {
    final resJson = await _kasseneckJson(endpoint: Aufrufe.getFirstReceiptDate);

    if (resJson['status'] == 'success') {
      final roh = resJson['data'];
      if (roh is! String) {
        throw Exception('getFirstReceiptDate: data ist kein Datum');
      }
      DateTime dateTime = DateTime.parse(roh);
      return ReportMonth.fromDateTime(dateTime);
    } else {
      throw envelopeError(Aufrufe.getFirstReceiptDate, resJson);
    }
  }

  /// Storno-Beleg zu einem bestehenden Beleg ueber den Endpunkt
  /// `cancelReceipt` — **der Storno-Weg mit Bezug** fuer den API-Schluessel-
  /// Zugang (Zwilling von `cancelReceipt` im Client des npm-Pakets, Gegenstueck
  /// zu `RegisterReceiptClient.cancelReceipt` der Kassen-Anmeldung).
  ///
  /// Den alten Storno-Weg ohne Bezug (`createReceipt` mit Belegtyp Storno,
  /// die beiden alten Storno-Aufrufe aus 9.x) gibt es seit 10.0 nicht mehr.
  /// Hier negiert der **Server**: er prueft Restmengen
  /// und Rechte, verkettet Original und Storno (`cancellationOf` am Storno,
  /// `cancellations[]` am Original), nimmt Gutscheine und Rabatte zurueck und
  /// weist einen zweiten Storno desselben Restes mit `already_cancelled` ab.
  ///
  /// Ohne [items] ist es ein Vollstorno der Restmengen; eine **leere**
  /// Liste ist ein Fehler, sonst wuerde aus einem missglueckten Teilstorno still
  /// ein Vollstorno. [reason] ist ein Schluessel aus [cancellationReasons] – sein
  /// Anzeigetext steht am Bon.
  ///
  /// [payments] sind die Rueckzahlungen je Zahlung (Betraege negativ,
  /// `refundOf` = `id` der Originalzahlung); ohne Angabe spiegelt der Server
  /// die Restbetraege jeder Originalzahlung. Eine Einzel-Zahlungsart und
  /// Kartenfelder am Storno gibt es unter `/v3` nicht mehr: die Erstattung am
  /// Terminal beschreibt die Zahlung selbst (`provider`, `providerPaymentId`,
  /// `providerData`). Eine Karten-Rueckbuchung ueber einen Anbieter braucht
  /// einen Bezug: ihre eigene `providerPaymentId` oder, mit [original], die
  /// Kennung der erstatteten Kartenzahlung dort. Die bekommt der Betrieb mit
  /// diesem API-Schluessel seit dem Backend vom 30.10.2026 auch ueber diesen
  /// Weg ([getReceipt], [listFullReceipts]); ein Partner-Zugang nie
  /// (`cardRefundReference`). Fehlt beides, wirft der Aufruf vor dem Senden.
  ///
  /// Fachliche Ablehnungen kommen als [KasseneckApiError] mit `code` aus
  /// `cancellationErrorCodes` – daran entscheiden, nie am Text. Ist der Storno
  /// gebucht, die Antwort aber unlesbar, kommt `response_unreadable` mit
  /// Ausgang unklar (`isOutcomeUnknown`): nachlesen, nie wiederholen.
  ///
  /// [returnDisposition] sagt, wohin die Ware der stornierten Artikelzeilen
  /// geht (Lager): `restock`, `defective` oder `disposed` aus
  /// `returnDispositions`, fuer alle Positionen. [itemReturnDispositions]
  /// waehlt je Position abweichend (Schluessel = Index im Original, wie in
  /// [items]; nur fuer Positionen in [items]). Fehlt beides, bucht der Server
  /// `restock`; Zeilen ohne `articleId` bucht er nie. Ein unbekannter Wert
  /// wirft, bevor etwas hinausgeht. Ohne Wahl ist die Nutzlast dieselbe wie
  /// vor 10.2.
  ///
  /// **Teilerstattung:** [itemAmountsCents] gibt je Position (Schluessel =
  /// Index im Original) einen freien Betrag in Cent zurueck statt einer Menge;
  /// Mengen in [items] gehen daneben, nur nie an derselben Position. Braucht
  /// [idempotencyKey]. Was danach offen ist, steht in
  /// `CancelReceiptResult.remainingCents`.
  ///
  /// **Rabatt:** mit [prorateDiscount] `true` gehen die Rabattzeilen anteilig
  /// mit der stornierten Ware zurueck (3 x 10,00 mit 6,00 Rabatt: ein Stueck
  /// bringt 8,00). Wer [payments] selbst nennt, rechnet den Anteil mit
  /// `proratedDiscountCents`. Ohne das Feld gilt genau, was in [items] steht;
  /// ginge damit mehr zurueck als bezahlt, lehnt der Server ab
  /// (`cancellation_refund_exceeds_payment`).
  ///
  /// [manualReceipt]: Storno, der waehrend eines Ausfalls auf Papier
  /// geschrieben wurde. Der Zettel des Stornos mit eigener Nummer, immer
  /// einzeln (ohne `numberTo` und `count`), nicht zusammen mit [refundAs];
  /// zuerst den Verkauf nacherfassen, dann seinen Storno.
  Future<CancelReceiptResult> cancelReceipt({
    required String cashregisterId,
    required String originalReceiptId,
    required String reason,
    List<CancellationItem>? items,
    String? returnDisposition,
    Map<int, String>? itemReturnDispositions,
    String? note,
    List<KeckPaymentInput>? payments,
    KasseneckReceipt? original,
    bool? refundTip,
    String? tipRefundSource,
    String? refundAs,
    String? idempotencyKey,
    Map<int, int>? itemAmountsCents,
    bool? prorateDiscount,
    ManualReceipt? manualReceipt,
  }) async {
    const name = Aufrufe.cancelReceipt;
    // Rueckgabe als Gutschein, mit API-Schluessel seit dem Server vom Dezember 2026.
    refundAsPruefen(name, refundAs: refundAs, idempotencyKey: idempotencyKey, mitZahlungen: payments != null, mitBetrag: itemAmountsCents != null);
    if (cashregisterId.trim().isEmpty) {
      throw const KasseneckValidationError(name, 'cashregisterId fehlt', 'request');
    }
    if (originalReceiptId.trim().isEmpty) {
      throw const KasseneckValidationError(name, 'originalReceiptId fehlt', 'request');
    }
    if (!cancellationReasons.containsKey(reason)) {
      throw const KasseneckValidationError(name, 'Storno-Grund fehlt oder ist unbekannt', 'request');
    }
    final nutzlast = cancellationPayload(
      name,
      items: items,
      returnDisposition: returnDisposition,
      itemReturnDispositions: itemReturnDispositions,
      itemAmountsCents: itemAmountsCents,
    );
    if (note != null && note.length > 200) {
      throw const KasseneckValidationError(name, 'Anmerkung ist zu lang', 'request');
    }
    if (payments != null) {
      final fehler = paymentsError(payments, cancellation: true, payoutCancellation: isPayoutCancellation(payments, original));
      if (fehler != null) throw KasseneckValidationError(name, fehler, 'request');
    }
    if (original != null && (original.receiptId != originalReceiptId || original.cashregisterId != cashregisterId)) {
      throw KasseneckValidationError(
          name,
          'original (${original.cashregisterId}/${original.receiptId}) ist nicht der Beleg '
          '$cashregisterId/$originalReceiptId',
          'request');
    }
    if (payments != null) assertCardRefunds(payments, original);
    final trinkgeld = tipChoicePayload(name, refundTip: refundTip, tipRefundSource: tipRefundSource);

    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {
        'cashregisterId': cashregisterId,
        'originalReceiptId': originalReceiptId,
        'reason': reason,
        'items': ?nutzlast.items,
        'returnDisposition': ?nutzlast.returnDisposition,
        if (note != null && note.isNotEmpty) 'note': note,
        if (payments != null) 'payments': [for (final z in payments) z.toJson()],
        ...trinkgeld,
        'prorateDiscount': ?prorateDiscount,
        'refundAs': ?refundAs,
        'idempotencyKey': ?idempotencyKey,
        'manualReceipt': ?manualReceipt?.toJson(),
      },
      deadline: signatureTimeout,
    );

    if (resJson['status'] != 'success') {
      // Code (auch data.code) und Details bleiben erhalten: an `handled`
      // haengt, ob der Ausgang unklar ist.
      throw envelopeError(name, resJson, fallback: 'Storno fehlgeschlagen');
    }

    // Ab hier ist der Storno-Beleg ausgestellt und signiert: scheitert das
    // Lesen, kommt `response_unreadable` mit der Kennung, sofern die Antwort
    // sie mitbrachte; ein zweiter Storno waere eine zweite Ruecknahme.
    final CancelReceiptResult ergebnis = readSignedResponse(
      name,
      () {
        final daten = _daten(name, resJson);
        return CancelReceiptResult.fromResponse(name, daten, () => _belegAus(name, daten));
      },
      receiptId: () => _receiptIdAus(resJson['data']),
    );
    // Die Storno-Antwort traegt weder Layout noch Testkennzeichen. Damit der
    // Storno einer Testkasse nie wie ein gueltiger Beleg gedruckt wird, gelten
    // die Kennzeichen des Originals, und ein Test-Schluessel (`kr_test_`)
    // steht fuer eine Testumgebung.
    final beleg = ergebnis.receipt;
    if (original?.testCashregister == true || apiKey.startsWith('kr_test_') || _sitzung?.testEnvironment == true) beleg.testCashregister = true;
    if (original?.testSignature == true && !beleg.testCashregister) beleg.testSignature = true;
    await beleg.init();
    return ergebnis;
  }

  /// Einen bereits ausgestellten Beleg als **Link auf die oeffentliche
  /// Belegseite** an [to] schicken – Endpunkt `sendReceiptEmail`, Zwilling von
  /// `sendReceiptEmail` im Client des npm-Pakets und Gegenstueck zu
  /// `RegisterReceiptClient.sendReceiptEmail` der Kassen-Anmeldung.
  ///
  /// Verschickt wird ein Link, kein PDF im Anhang: die Belegseite setzt dasselbe
  /// Zeilenmodell wie Bildschirm und Bondrucker und gibt dort auf Wunsch ein PDF
  /// aus. Der Beleg selbst bleibt byteidentisch (DEP, BAO §131) — das Backend
  /// protokolliert den Versand daneben, nie am Beleg.
  ///
  /// **Welche Kasse gemeint ist, sagt der `cashregister-token` dieses Clients**
  /// — es gibt hier kein `cashregisterId`. Ein Beleg einer anderen Kasse
  /// beantwortet das Backend mit `receipt_not_found`, genau wie einen, den es
  /// nicht gibt: sonst waere der Endpunkt ein Auskunftsdienst ueber fremde
  /// Belege.
  ///
  /// [language] nimmt das Backend heute entgegen, ohne es auszuwerten (es gibt
  /// eine Fassung, Deutsch); der Parameter steht im Vertrag, damit eine zweite
  /// Sprache spaeter kein neuer Aufruf wird.
  ///
  /// Die Adresse wird hier **nicht** auf Form geprueft — siehe
  /// `RegisterReceiptClient.sendReceiptEmail`: es gibt genau eine Adresspruefung,
  /// und die steht im Backend. Fachliche Ablehnungen kommen als
  /// [KasseneckApiError] mit einem Code aus [receiptEmailErrorCodes]; daran
  /// entscheiden, nie am Text. Die Schleuse des Backends (fuenf Mails je Beleg
  /// in 24 Stunden, 30 je Kasse und Stunde) meldet sich als `too_many_requests`.
  Future<SendReceiptEmailResult> sendReceiptEmail({
    required String fullReceiptId,
    required String to,
    String? language,
  }) async {
    const name = Aufrufe.sendReceiptEmail;
    final beleg = fullReceiptId.trim();
    final adresse = to.trim();
    if (beleg.isEmpty) {
      throw const KasseneckValidationError(name, 'fullReceiptId fehlt', 'request');
    }
    if (adresse.isEmpty) {
      throw const KasseneckValidationError(name, 'to fehlt', 'request');
    }
    final gewuenschteSprache = language?.trim() ?? '';

    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {
        'fullReceiptId': beleg,
        'to': adresse,
        if (gewuenschteSprache.isNotEmpty) 'language': gewuenschteSprache,
      },
    );

    if (resJson['status'] != 'success') {
      throw envelopeError(name, resJson, fallback: 'Belegversand fehlgeschlagen');
    }

    // Ab hier ist die Mail draussen. Die einzelnen Felder werden deshalb
    // nachsichtig gelesen (siehe Belegmailergebnis.aus): ein Wurf ueber einem
    // fehlenden `at` saehe fuer die Kasse aus wie „nicht gesendet", und der
    // Kassier schickte sie ein zweites Mal an den Gast. Die Huelle selbst muss
    // trotzdem eine sein -- dieselbe Grenze zieht der Kassen-Weg im Transport.
    return SendReceiptEmailResult.fromResponse(_daten(name, resJson), sentTo: adresse);
  }

  /// Drucke und das Teilen eines Belegs an das Protokoll „Ausgaben“ melden –
  /// Endpunkt `logReceiptOutputs`, Zwilling von `logReceiptOutputs` im npm-Paket
  /// und Gegenstueck zu `RegisterReceiptClient.logReceiptOutputs` der
  /// Kassen-Anmeldung. Den Aufruf gibt es nur ueber den Kassenweg: er geht an
  /// [kPosBaseUrl], die Kasse sagt der `cashregister-token` dieses Clients.
  ///
  /// Dieselben Regeln wie dort: jeder Eintrag wird einzeln angenommen oder mit
  /// Code abgelehnt, Wiederholen mit denselben Schluesseln ist gefahrlos, vor
  /// dem Senden abgewiesen wird nur, was ohne Netz sicher falsch ist. Fehler
  /// der ganzen Anfrage kommen als [KasseneckApiError] mit einem Code aus
  /// [receiptOutputErrorCodes].
  Future<LogReceiptOutputsResult> logReceiptOutputs({required List<ReceiptOutputEntry> entries}) async {
    const name = Aufrufe.logReceiptOutputs;
    final nutzlast = ausgabenNutzlast(name, entries);
    final resJson = await _kasseneckJson(endpoint: name, params: {'entries': nutzlast});
    if (resJson['status'] != 'success') {
      throw envelopeError(name, resJson, fallback: 'Melden der Ausgaben fehlgeschlagen');
    }
    return ausgabenGemeldet(name, resJson['data']);
  }

  /// Issues a **zero** receipt (_Nullbeleg_), e.g. for the periodic RKSV check.
  Future<KasseneckReceipt?> zeroReceipt() async {
    return _createReceipt(receiptType: ReceiptType.zero);
  }

  /// Stellt einen **Normalbeleg** (Verkauf) nach RKSV fuer [items] aus,
  /// bezahlt mit [payments].
  ///
  /// [payments] ist unter `/v3` Pflicht und darf nur leer sein, wenn nichts
  /// zu zahlen ist (ein Rabatt deckt alles). Die Summe muss den Zahlbetrag
  /// treffen ([receiptDueCents], Trinkgeld ueber `ReceiptDueTip.fromKeckTip`),
  /// sonst weist der Server mit `payments_sum_mismatch` und dem erwarteten
  /// Betrag ab (`paymentsExpectedCents`). Kartenangaben stehen an der
  /// einzelnen Zahlung (`provider`, `providerPaymentId`, `providerData`); eine
  /// Einzel-Zahlungsart und die alten Kartenfelder gibt es nicht mehr. `mixed`
  /// geht nie hinaus, das vergibt der Server.
  ///
  /// Fehler behalten Code und Ausgang: bei `isOutcomeUnknown(e)` den Beleg
  /// nachlesen, nie ein zweites Mal verkaufen – ausser mit [idempotencyKey].
  ///
  /// [idempotencyKey] schuetzt vor einem zweiten Beleg, wenn die Antwort
  /// verloren geht. Gilt je Kasse: dieselbe Anfrage mit demselben Schluessel
  /// liefert den schon signierten Beleg zurueck (kein neuer Beleg, kein
  /// Zaehlerschritt; [KasseneckReceipt.replayed] ist dann `true`, Klartext-Codes
  /// neu verkaufter Gutscheine kommen nur beim ersten Mal). Derselbe Schluessel
  /// mit anderem Inhalt wird mit `idempotency_conflict` abgewiesen, geschrieben
  /// wird nichts. Empfohlen ist eine eigene, stabile Kennung des Vorgangs
  /// (Bestellnummer, Nummer des Ersatzbelegs), nie eine je Versuch neu
  /// erzeugte: nach einem unklaren Ausgang geht dieselbe Anfrage mit
  /// **demselben** Schluessel erneut hinaus, ein neuer waere ein zweiter
  /// Beleg. Bei der Nacherfassung ([manualReceipt]) sperrt der Server dieselbe
  /// Handbeleg-Nummer am selben Tag zusaetzlich mit `manual_receipt_duplicate`.
  /// Text mit 1 bis 120 Zeichen (`String.length`), geht unveraendert hinaus;
  /// leer, nur Leerraum oder laenger wirft vor dem Senden, nie gekuerzt. Ohne
  /// Angabe bleibt der Aufruf wie bisher.
  ///
  /// [customerId]: der gewaehlte Kunde (`RegisterReceiptClient.searchMyCustomers`,
  /// `InvoiceClient.searchCustomers`). Der Server liest ihn, friert ihn am Beleg
  /// ein ([KasseneckReceipt.customer]) und druckt, was die Rechnung braucht; nie
  /// zusammen mit [customerDetails]. Gibt es ihn nicht mehr, endet der Aufruf mit
  /// `customer_not_found`, ohne eine Belegnummer zu verbrauchen. [printCustomer]:
  /// steht er auf dem Beleg? Ohne Angabe gilt die am Kunden gemerkte Wahl.
  ///
  /// [invoicePayments]: Zahlung auf Rechnungen aus fremder Software, statt [items] (Server 2026-12, nur ueber
  /// `https://api.kasseneck.at/v3`). Nicht zusammen mit [items], [vouchers], [tip] oder [autoDeposits]; die Summe
  /// der Zahlungen ist die Summe der Betraege. Siehe [ExternalInvoicePayment].
  ///
  /// [platform]: Fahrt ueber eine Plattform, `uber`, `bolt` oder `freenow` ([ridePlatforms]; Server 2027-01). Bezahlt
  /// wird daneben wie immer ueber [payments], bar oder mit Karte. Ohne Angabe eine direkte Fahrt. Nicht mit `online`,
  /// [invoicePayments] oder den alten Zahlungsarten `uberApp` bis `boltCard`; das prueft der Server
  /// (`invalid_platform`, `platform_not_allowed`, `platform_payment_method_conflict`). Der Storno uebernimmt sie von selbst.
  Future<KasseneckReceipt?> sellReceipt({
    required List<KeckPaymentInput> payments,
    List<KasseneckItem>? items,
    List<KeckVoucher>? vouchers,
    List<String>? customerDetails,
    List<String>? legalMessage,
    String? customProjectId,
    KeckTip? tip,
    ManualReceipt? manualReceipt,
    String? idempotencyKey,
    bool? autoDeposits,
    bool? onPremises,
    String? customerId,
    bool? printCustomer,
    List<ExternalInvoicePayment>? invoicePayments,
    String? platform,
  }) async {
    return _createReceipt(
      customerId: customerId,
      printCustomer: printCustomer,
      invoicePayments: invoicePayments,
      platform: platform,
      autoDeposits: autoDeposits,
      onPremises: onPremises,
      receiptType: ReceiptType.standard,
      tip: tip,
      manualReceipt: manualReceipt,
      idempotencyKey: idempotencyKey,
      customerDetails: customerDetails,
      items: items,
      vouchers: vouchers,
      payments: payments,
      customProjectId: customProjectId,
      legalMessage: legalMessage,
    );
  }

  /// Wie [sellReceipt], liefert dazu die Klartext-Codes der verkauften
  /// Gutscheine ([ReceiptWithVouchers.issuedVouchers]) aus derselben Antwort:
  /// gleiche Parameter, gleicher Kern, gleiche Pruefungen. [sellReceipt]
  /// bleibt, wie es ist; der Code liegt nie am Beleg, denn ein Beleg wird
  /// gespeichert und gedruckt, ein Code nicht.
  ///
  /// Die Codes kommen nur beim ersten Mal: eine Wiederholung mit demselben
  /// [idempotencyKey] ([KasseneckReceipt.replayed]) traegt keine. Dann die
  /// `voucherId` am Beleg nehmen und [reprintVoucherLabel] rufen.
  Future<ReceiptWithVouchers> sellReceiptWithVouchers({
    required List<KeckPaymentInput> payments,
    List<KasseneckItem>? items,
    List<KeckVoucher>? vouchers,
    List<String>? customerDetails,
    List<String>? legalMessage,
    String? customProjectId,
    KeckTip? tip,
    ManualReceipt? manualReceipt,
    String? idempotencyKey,
    bool? autoDeposits,
    bool? onPremises,
    String? customerId,
    bool? printCustomer,
    String? platform,
  }) async {
    final ergebnis = await _belegAusstellen(
      platform: platform,
      customerId: customerId,
      printCustomer: printCustomer,
      autoDeposits: autoDeposits,
      onPremises: onPremises,
      receiptType: ReceiptType.standard,
      tip: tip,
      manualReceipt: manualReceipt,
      idempotencyKey: idempotencyKey,
      customerDetails: customerDetails,
      items: items,
      vouchers: vouchers,
      payments: payments,
      customProjectId: customProjectId,
      legalMessage: legalMessage,
    );
    return ReceiptWithVouchers(
      receipt: ergebnis.receipt,
      issuedVouchers: IssuedVoucher.listFromJson(ergebnis.daten['issuedVouchers']),
    );
  }

  /// Die Gutschein-Sorten des Betriebs und die Sorte fuer Rueckgaben
  /// (`listVoucherTypes`, nur /v3), gelesen mit dem API-Schluessel; ohne
  /// Parameter, ohne Kassen-Token. Eingerichtet werden die Sorten im
  /// Kundenbereich, hier wird nur gelesen.
  ///
  /// Derselbe Leser wie in den Kassen-Einstellungen ([PosVoucherSettings.fromJson]):
  /// `types` ist, was sich jetzt verkaufen laesst, `returnType` die Sorte fuer
  /// die Rueckgabe als Gutschein. Nichts zu verkaufen ist kein Fehler
  /// (`typeSale` aus). Fehlt der Block oder ist er kein Objekt, wirft der
  /// Aufruf [KasseneckValidationError] (`kind: response`) statt still
  /// "verkauft nichts" zu melden.
  Future<PosVoucherSettings> listVoucherTypes() async {
    const name = Aufrufe.listVoucherTypes;
    final daten = await _datenRufen(name, const {});
    final roh = daten['vouchers'];
    if (roh is! Map) {
      throw const KasseneckValidationError(name, 'Antwort ohne Gutscheinblock (data.vouchers fehlt oder ist kein Objekt)', 'response');
    }
    return PosVoucherSettings.fromJson(roh);
  }

  /// Gutschein am Code pruefen (`checkVoucher`, /v3, mit API-Schluessel und
  /// Kassen-Token): derselbe Kern wie am Kassenweg. Das Pruefzeichen wird vor
  /// dem Senden geprueft, der Code steht in keinem Fehlertext.
  Future<VoucherCheck> checkVoucher(String code) => gutscheinPruefen(_datenRufen, code);

  /// Klartext-Code eines Gutscheins fuer ein neues Etikett
  /// (`reprintVoucherLabel`, /v3, mit API-Schluessel und Kassen-Token); jeder
  /// Nachdruck steht im Protokoll des Betriebs. Der Code gehoert nur bis zum
  /// Druck in den Speicher.
  Future<String> reprintVoucherLabel(String id) => gutscheinNachdruck(_datenRufen, id);

  /// Aufruf ohne Wirkung auf Belege: Huelle pruefen, `data` liefern.
  Future<Map<String, dynamic>> _datenRufen(String name, Map<String, dynamic> params) async {
    final resJson = await _kasseneckJson(endpoint: name, params: params);
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    return _daten(name, resJson);
  }

  /// Kombinationen der Gutscheine eines Belegs, wie der Server sie annimmt
  /// (Altform und neue Form); `null`, wenn sie passen. Zwilling von
  /// `checkVoucherCombinationError` im npm-Paket.
  String? checkVoucherCombinationError(List<KeckVoucher> vouchers, List<KasseneckItem> items) =>
      voucherCombinationError(vouchers, items);

  /// Eingabefehler eines Belegs vor dem Senden: derselbe Typ wie im
  /// Kassenweg (`RegisterReceiptClient.sell`) und im npm-Paket, damit ein
  /// Aufrufer beide Wege mit einem `catch` abdeckt. Es ist nichts signiert.
  static KasseneckValidationError _belegEingabe(String grund) =>
      KasseneckValidationError(Aufrufe.createReceipt, grund, 'request');

  /// Gemeinsame Umsetzung von Verkauf und Nullbeleg (Zwilling von
  /// `createReceiptParams` im npm-Paket). Wirft, bevor etwas hinausgeht: ein
  /// Beleg ist nicht folgenlos wiederholbar. Ein Storno geht nur ueber
  /// [cancelReceipt] (Bezug, Grund, Restmengen).
  Future<KasseneckReceipt?> _createReceipt({
    required ReceiptType receiptType,
    List<KeckPaymentInput>? payments,
    String? customProjectId,
    List<KasseneckItem>? items,
    List<KeckVoucher>? vouchers,
    List<String>? customerDetails,
    List<String>? legalMessage,
    KeckTip? tip,
    ManualReceipt? manualReceipt,
    String? idempotencyKey,
    bool? autoDeposits,
    bool? onPremises,
    String? customerId,
    bool? printCustomer,
    List<ExternalInvoicePayment>? invoicePayments,
    String? platform,
  }) async =>
      (await _belegAusstellen(
        receiptType: receiptType,
        payments: payments,
        customProjectId: customProjectId,
        items: items,
        vouchers: vouchers,
        customerDetails: customerDetails,
        legalMessage: legalMessage,
        tip: tip,
        manualReceipt: manualReceipt,
        idempotencyKey: idempotencyKey,
        autoDeposits: autoDeposits,
        onPremises: onPremises,
        customerId: customerId,
        printCustomer: printCustomer,
        invoicePayments: invoicePayments,
        platform: platform,
      ))
          .receipt;

  /// Kern von [_createReceipt]: der gelesene Beleg und das `data`-Objekt der
  /// Antwort, damit [sellReceiptWithVouchers] die Codes aus derselben Antwort
  /// liest, ohne einen zweiten Weg fuer den Verkauf.
  Future<({KasseneckReceipt receipt, Map<String, dynamic> daten})> _belegAusstellen({
    required ReceiptType receiptType,
    List<KeckPaymentInput>? payments,
    String? customProjectId,
    List<KasseneckItem>? items,
    List<KeckVoucher>? vouchers,
    List<String>? customerDetails,
    List<String>? legalMessage,
    KeckTip? tip,
    ManualReceipt? manualReceipt,
    String? idempotencyKey,
    bool? autoDeposits,
    bool? onPremises,
    String? customerId,
    bool? printCustomer,
    List<ExternalInvoicePayment>? invoicePayments,
    String? platform,
  }) async {

    // Gutscheinzeilen setzt nur der Server; vor jeder anderen Positionspruefung.
    final zeilenFehler = voucherItemError(items ?? const []);
    if (zeilenFehler != null) throw _belegEingabe(zeilenFehler);
    final pfandFehler = depositItemError(items ?? const []);
    if (pfandFehler != null) throw _belegEingabe(pfandFehler);
    final auslandFehler = auslandszeilenFehler(items ?? const []);
    if (auslandFehler != null) throw _belegEingabe(auslandFehler);

    if (invoicePayments != null) {
      // Zahlung auf Rechnungen aus fremder Software: nichts anderes auf dem Beleg; die Zeilen schreibt der Server.
      if (receiptType != ReceiptType.standard && receiptType != ReceiptType.training) {
        throw _belegEingabe('invoicePayments ist nur bei receiptType standard oder training möglich, nicht bei "${receiptType.name}".');
      }
      if ((items ?? const []).isNotEmpty || (vouchers ?? const []).isNotEmpty || tip != null || autoDeposits == true
          || (payments ?? const []).any((z) => (z.tipCents ?? 0) != 0)) {
        throw _belegEingabe('invoice_payment_mixed: Eine Zahlung auf Rechnung steht allein auf dem Beleg, ohne items, vouchers, tip und autoDeposits.');
      }
      final fehler = ExternalInvoicePayment.listError(invoicePayments);
      if (fehler != null) throw _belegEingabe('invalid_invoice_payment: $fehler');
    } else if (receiptType.needsItems) {
      // Ein reiner Gutscheinverkauf (und eine Auszahlung) ist ein Umsatz ohne Positionen.
      final bool hasSellVoucher = vouchersWithoutItems(vouchers ?? const []);
      if ((items == null || items.isEmpty) && !hasSellVoucher) {
        throw _belegEingabe(
          'Items sind Pflicht bei receiptType "$receiptType" und dürfen nicht leer sein.',
        );
      }

      if (items?.any((item) => !item.isValid)??false) {
        throw _belegEingabe('Ungültige Items übergeben.');
      }
    }

    final Map<String, dynamic> params = {
      'receiptType': receiptType.name,
      if (invoicePayments != null) 'invoicePayments': [for (final r in invoicePayments) r.toJson()],
    };

    if (vouchers != null && vouchers.isNotEmpty) {
      if (!receiptType.allowsVouchers) {
        throw _belegEingabe('Vouchers sind nicht erlaubt bei receiptType "$receiptType".');
      }
      final voucherError = voucherWishError(vouchers, items ?? const [], training: receiptType == ReceiptType.training);
      if (voucherError != null) {
        throw _belegEingabe(voucherError);
      }
      params['vouchers'] = vouchers.map((e) => e.toPayload()).toList();
    }


    if (items != null && items.isNotEmpty) {
      params['items'] = items.map((e) => e.toJson()).toList();
    } else if (vouchers != null && vouchers.any((v) => v.isNewForm)) {
      // Verkauf/Auszahlung der neuen Form ohne Positionen: die leere Liste geht
      // mit, wie der Vertrag es zeigt (Altform ohne Positionen bleibt gleich).
      params['items'] = const <Map<String, dynamic>>[];
    }

    if (tip != null) {
      // Trinkgeld wird NICHT als Position geschickt: Das Backend baut sie aus
      // diesem Parameter, weil erst dort feststeht, ob der Empfaenger Inhaber
      // ist (Entgelt, anteilig auf die Steuersaetze) oder Mitarbeiter
      // (durchlaufender Posten, 0 %). Eine Position vom Client wird abgelehnt.
      if (!receiptType.allowsTip) {
        throw _belegEingabe(
            'Trinkgeld ist nur auf Standard- und Trainingsbelegen moeglich.');
      }
      // Ein Beleg nur mit Trinkgeld ist keiner — es haengt an einer Leistung.
      if (items == null || items.isEmpty) {
        throw _belegEingabe('Trinkgeld: Beleg braucht mindestens eine Position');
      }
      final tipFehler = tip.validationError;
      if (tipFehler != null) {
        throw _belegEingabe(tipFehler);
      }
      params['tip'] = tip.toJson();
    }
    final bool umsatz = receiptType == ReceiptType.standard || receiptType == ReceiptType.training;
    if (umsatz) {
      // Pflicht unter /v3 (payments_required); leer erlaubt, wenn nichts zu
      // zahlen ist.
      if (payments == null) {
        throw _belegEingabe('payments fehlt: unter /v3 ist die Zahlungsliste Pflicht (Summe = receiptDueCents).');
      }
      // Beleg nur aus Gutschein-Auszahlungen: genau eine negative Barzahlung.
      final auszahlung = isPayoutOnly(vouchers ?? const [], items ?? const [], withTip: tip != null);
      final leergut = depositPayoutCents(items ?? const [], payments);
      final fehler = paymentsError(payments, cancellation: false, payout: auszahlung || leergut != null, depositReturnCents: leergut);
      if (fehler != null) throw _belegEingabe(fehler);
      params['payments'] = [for (final p in payments) p.toJson()];
    } else if (payments != null) {
      // Null- und Startbeleg nehmen keine Zahlungsliste (payments_not_allowed).
      throw _belegEingabe('payments sind bei receiptType "${receiptType.name}" nicht erlaubt.');
    }
    if (customProjectId != null) {
      params['customProjectId'] = customProjectId;
    }
    if (customerDetails != null) {
      params['customerDetails'] = customerDetails.join('\n');
    }
    final kundenFehler = kundeAmVerkaufFehler(
        customerId: customerId, printCustomer: printCustomer, mitZeilen: customerDetails != null);
    if (kundenFehler != null) throw _belegEingabe(kundenFehler);
    if (customerId != null) params['customerId'] = customerId;
    if (printCustomer != null) params['printCustomer'] = printCustomer;
    if (legalMessage != null) {
      params['legalMessage'] = legalMessage.join('\n');
    }
    if (manualReceipt != null) {
      // Nacherfassung eines Handbelegs: nur am Verkaufsbeleg; den Rest prueft der Server.
      if (receiptType != ReceiptType.standard) {
        throw _belegEingabe('manualReceipt ist nur bei receiptType standard möglich, nicht bei "${receiptType.name}".');
      }
      params['manualReceipt'] = manualReceipt.toJson();
    }
    if (idempotencyKey != null) {
      final fehler = belegSchluesselFehler(idempotencyKey);
      if (fehler != null) throw _belegEingabe(fehler);
      params['idempotencyKey'] = idempotencyKey;
    }
    if (autoDeposits != null) params['autoDeposits'] = autoDeposits;
    if (onPremises != null) params['onPremises'] = onPremises;
    if (platform != null) {
      // Form hier, Werte und erlaubte Zahlungsarten prueft der Server.
      if (platform.trim().isEmpty) throw _belegEingabe('platform muss eine Plattform nennen, zum Beispiel uber (oder weglassen).');
      params['platform'] = platform;
    }

    // Ein Servertext, der einen Code wiederholt, wird geschwaerzt (wie bei checkVoucher).
    final geheim = voucherSecrets(vouchers ?? const []);
    final Map<String, dynamic> resJson;
    try {
      resJson = await _kasseneckJson(
        endpoint: Aufrufe.createReceipt,
        params: params,
        deadline: signatureTimeout,
      );
    } on KasseneckApiError catch (fehler) {
      throw redactVoucherCodes(fehler, geheim);
    }

    if (resJson['status'] == 'success') {
      // Ab hier ist der Beleg signiert und steht in der Kette. Alles, was
      // beim Einlesen noch schiefgeht, wird `response_unreadable` (Ausgang
      // unklar) mit der Kennung, sofern die Antwort sie trug: nachlesen, nie
      // ein zweiter Verkauf.
      late final Map<String, dynamic> daten;
      final KasseneckReceipt receipt = readSignedResponse(
        Aufrufe.createReceipt,
        () => _belegAus(Aufrufe.createReceipt, daten = _daten(Aufrufe.createReceipt, resJson)),
        receiptId: () => _receiptIdAus(resJson['data']),
      );
      await receipt.init();
      return (receipt: receipt, daten: daten);
    } else {
      // Mit Code und Details: `receipt_outcome_unknown` heisst Ausgang
      // unklar, dann nachlesen statt wiederholen.
      throw redactVoucherCodes(
          envelopeError(Aufrufe.createReceipt, resJson, fallback: 'Unbekannter Fehler'), geheim);
    }
  }

  /// Einen Beleg aus dem `data`-Objekt lesen, **ohne die Kennung zu verlieren**.
  ///
  /// Der Beleg ist an dieser Stelle bereits ausgestellt. Fliegt beim Einlesen
  /// noch ein Fehler, ist die `receiptId` das Einzige, womit er sich nachholen
  /// laesst (`getReceipt`): ohne sie ist ein Beleg, der in der Signaturkette
  /// steht, fuer die Kasse verloren — und der naheliegende zweite Versuch
  /// waere ein zweiter Umsatz. Deshalb wird hier **jede** Ausnahme in einen
  /// [KasseneckReceiptFormatError] mit Kennung uebersetzt, nicht nur die, die
  /// das Modell selbst wirft.
  static KasseneckReceipt _belegAus(String endpoint, Map<String, dynamic> daten) {
    try {
      return KasseneckReceipt.fromJson(daten);
    } on KasseneckReceiptFormatError catch (e) {
      if (e.receiptId != null) rethrow;
      throw KasseneckReceiptFormatError(e.field, receiptId: _receiptIdAus(daten));
    } catch (e) {
      throw KasseneckReceiptFormatError(
        'receipt',
        receiptId: _receiptIdAus(daten),
        causeType: e.runtimeType.toString(),
      );
    }
  }

  /// Personen, denen sich Trinkgeld zuweisen laesst.
  ///
  /// Es ist **dieselbe Menge, die [sellReceipt] akzeptiert**: Wer hier steht,
  /// wird beim Verkauf nicht zurueckgewiesen. Aus einer Person macht
  /// [KeckTipPerson.share] den Anteil fuer [KeckTip.recipients] – so kann keine
  /// Kennung danebengreifen, die der Server ablehnt.
  Future<List<KeckTipPerson>> listTipRecipients() async {
    final resJson = await _kasseneckJson(endpoint: Aufrufe.listMyTipRecipients);

    if (resJson['status'] != 'success') {
      throw envelopeError(Aufrufe.listMyTipRecipients, resJson);
    }
    final roh = resJson['data'] is Map ? resJson['data']['recipients'] : null;
    if (roh is! List) {
      // Keine Liste ist etwas anderes als eine leere Liste: „niemand
      // zuweisbar" darf nicht aussehen wie „Antwort kaputt".
      throw const KasseneckValidationError(
          Aufrufe.listMyTipRecipients, 'Antwort enthaelt keine Liste (data.recipients fehlt)', 'response');
    }
    return [
      for (final e in roh)
        if (e is Map) KeckTipPerson.fromJson(Map<String, dynamic>.from(e)),
    ];
  }

  /// Fetches a single receipt by its [receiptId].
  Future<KasseneckReceipt?> getReceipt(String receiptId) async {
    final resJson = await _kasseneckJson(endpoint: Aufrufe.getReceipt, params: {
      'receiptId': receiptId
    });

    if (resJson['status'] == 'success') {
      KasseneckReceipt receipt = _belegAus(Aufrufe.getReceipt, _daten(Aufrufe.getReceipt, resJson));
      await receipt.init();
      return receipt;
    } else {
      throw envelopeError(Aufrufe.getReceipt, resJson);
    }
  }

  /// Returns all receipts created between [start] and [end] ([end]
  /// exclusive), oldest first, each with the header data of the business
  /// (company, address, footer, logo).
  ///
  /// [start] and [end] are read as Vienna wall clock, without time zone, as
  /// before. Since 11.7 the receipts come from `listReceipts` (`view: full`,
  /// page by page) instead of `getReportV2`, which the server limits to 62
  /// days (`range_too_long`); a period longer than 31 days is fetched in
  /// consecutive windows of at most 31 calendar days. An error on any page
  /// throws: there is no partial result. A receipt that cannot be read is
  /// skipped, as before.
  Future<List<KasseneckReceipt>> getReceipts(DateTime start, DateTime end) async {
    if (start.isAfter(end)) {
      throw ArgumentError('start darf nicht nach end sein.');
    }
    // Wie bisher an getReportV2: die Felder des DateTime als Wanduhr, ohne
    // Bruchteile und ohne Zeitzone. Eine Umrechnung nach Wien fiele um
    // Mitternacht auf den falschen Tag, wenn der Aufrufer schon Wiener Zeit
    // uebergibt (karteck, Verlauf je Tag).
    final von = start.toIso8601String().split('.').first;
    final bis = end.toIso8601String().split('.').first;

    // Erst alle Fenster pruefen, dann holen: ein Formatfehler im letzten
    // Fenster soll nicht nach den Netzwegen der ersten auffallen.
    final fenster = receiptListWindows(von, bis);
    for (final f in fenster) {
      receiptListParams(view: 'full', from: f.from, to: f.to, order: 'asc');
    }
    final List<KasseneckReceipt> receipts = [];
    for (final f in fenster) {
      // `await for` reicht jeden Fehler einer Seite durch; die Belege davor
      // gehen mit der Liste verloren. Ein halber Zeitraum saehe in der App wie
      // ein ganzer aus, in dem Belege fehlen.
      await for (final r in listAllFullReceipts(from: f.from, to: f.to, order: 'asc')) {
        receipts.add(r);
      }
    }
    debugPrint('getReceipts $von–$bis: ${receipts.length} Belege in ${fenster.length} Fenstern');
    await Future.wait(receipts.map((r) => r.init()));
    return receipts;
  }

  /// One page of the receipts of this cash register (`listReceipts`, `view:
  /// summary`): a short line per receipt, amounts in cents.
  ///
  /// Either a Vienna day [date] (`YYYY-MM-DD`) or a period [from] to [to]
  /// (`YYYY-MM-DD` or `YYYY-MM-DDTHH:mm:ss`, local time in Vienna, [to]
  /// exclusive, at most 31 calendar days). [limit] 1-500 (server default
  /// 100), [order] `desc` (default, newest first) or `asc`. For the next
  /// page pass [cursor] = `nextCursor` with the same window and [order];
  /// [limit] may change. With [date] the first page carries `daySummary`.
  ///
  /// Invalid input throws a [KasseneckValidationError] (`kind: request`)
  /// before anything is sent; server errors come as [KasseneckApiError] with a
  /// code from [receiptListErrorCodes]. All pages at once: [listAllReceipts].
  Future<ReceiptListPage<ReceiptListEntry>> listReceipts({
    String? date,
    String? from,
    String? to,
    int? limit,
    String? order,
    String? cursor,
  }) =>
      _belegSeite(
          receiptListParams(view: 'summary', date: date, from: from, to: to, limit: limit, order: order, cursor: cursor),
          (roh, _) => [for (final (i, e) in roh.indexed) receiptListEntry(i, e)]);

  /// Like [listReceipts], but with the stored receipts (`view: full`, the
  /// shape of `getReportV2`) read into [KasseneckReceipt].
  ///
  /// Since 11.7 the page carries the header data of the business
  /// ([ReceiptListPage.metadata], as `metadata` of `getReportV2`), and every
  /// receipt is built with it like in [getReceipts] (company, address,
  /// footer, logo URL). A backend without `metadata` gives receipts without
  /// header ([KasseneckReceipt.companyName] empty), as before. The logo itself
  /// is loaded by [KasseneckReceipt.init]. Like [getReceipts], a single
  /// receipt that cannot be read is skipped instead of failing the page.
  ///
  /// Since the backend of 30.10.2026 every receipt is built like the one of
  /// [getReceipt]: the header of the receipt's own version
  /// ([ReceiptListPage.headers], not today's [ReceiptListPage.metadata]),
  /// `testCashregister`, `testSignature`, `logoScale`, `registrationInfo`.
  /// Never the server layout ([KasseneckReceipt.layout] stays `null`): it is
  /// the main cost driver of a page and comes only with [getReceipt], for the
  /// receipt someone opens or prints. Provider data of card payments
  /// (`payments[].providerPaymentId`) come with the business's own API key,
  /// never with a partner access.
  Future<ReceiptListPage<KasseneckReceipt>> listFullReceipts({
    String? date,
    String? from,
    String? to,
    int? limit,
    String? order,
    String? cursor,
  }) =>
      _belegSeite(
          receiptListParams(view: 'full', date: date, from: from, to: to, limit: limit, order: order, cursor: cursor),
          (roh, seite) => [for (final r in roh) ?_vollerBeleg(r, seite)]);

  /// All receipts of the window, page by page over `nextCursor`, as a stream
  /// (summary lines). [limit] is the page size, here 500 unless given:
  /// fewer calls for the same receipts. Stops with an error after 100 pages
  /// or when the server repeats a cursor; an error on a later page ends the
  /// stream after the receipts already delivered. `daySummary` is only on
  /// the first page of [listReceipts].
  Stream<ReceiptListEntry> listAllReceipts({String? date, String? from, String? to, int? limit, String? order}) {
    // Vor dem ersten Netzweg pruefen, nicht erst beim Abonnieren: ein
    // Eingabefehler soll an der Aufrufstelle fallen wie bei listReceipts.
    receiptListParams(view: 'summary', date: date, from: from, to: to, limit: limit, order: order);
    return _alleSeiten((c) => listReceipts(
        date: date, from: from, to: to, limit: limit ?? receiptListLimitMax, order: order, cursor: c));
  }

  /// Like [listAllReceipts], with the stored receipts (see [listFullReceipts]).
  Stream<KasseneckReceipt> listAllFullReceipts({String? date, String? from, String? to, int? limit, String? order}) {
    receiptListParams(view: 'full', date: date, from: from, to: to, limit: limit, order: order);
    return _alleSeiten((c) => listFullReceipts(
        date: date, from: from, to: to, limit: limit ?? receiptListLimitMax, order: order, cursor: c));
  }

  /// Die Pfandarten und Pfand-Einstellungen des Betriebs (`listDepositTypes`),
  /// gelesen mit dem API-Schluessel; ohne Parameter. Der Aufruf braucht keinen
  /// Kassen-Token: ohne [cashregisterToken] geht die Kopfzeile nicht mit.
  ///
  /// `null`, wenn der Betrieb Pfand nicht eingeschaltet hat. Eine Antwort ohne
  /// lesbaren Pfand-Block ist ein [KasseneckValidationError] (`kind: response`).
  Future<DepositSettings?> listDepositTypes() async {
    const name = Aufrufe.listDepositTypes;
    final resJson = await _kasseneckJson(endpoint: name);
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    final daten = _daten(name, resJson);
    final roh = daten['deposit'];
    if (roh == null && daten.containsKey('deposit')) return null;
    final pfand = DepositSettings.fromJson(roh);
    if (pfand == null) {
      throw const KasseneckValidationError(name, 'Antwort ohne lesbaren Pfand-Block (deposit)', 'response');
    }
    return pfand;
  }

  /// Die EWP-Meldung (Einwegpfand-Meldung) des Monats [month] (`JJJJ-MM`):
  /// Zeilen je GTIN mit Mengen im Inland und Ausland, Warnungen und die
  /// Zusatzmengen (`getEwpReport`, nur /v3, mit dem API-Schluessel, nur fuer
  /// Betriebe mit der Rolle Abfueller, ohne Kassen-Token).
  ///
  /// Ein leerer [month] wirft vor dem Senden ein [KasseneckValidationError]
  /// (`kind: request`), eine Antwort, die keine Meldung ist, eines mit
  /// `kind: response`. Der Aufruf ist wiederholbar, kein Fall fuer
  /// "Ausgang unklar".
  Future<EwpReport> getEwpReport({required String month}) async {
    const name = Aufrufe.getEwpReport;
    final m = ewpMonat(name, month);
    return EwpReport.fromJson(name, await _ewpDaten(name, {'month': m}));
  }

  /// Die CSV der EWP-Meldung fuer den Upload beim Pfandsystem (`getEwpReport`
  /// mit `format: 'csv'`). Ein abgeschlossener Monat gilt danach als
  /// heruntergeladen ([EwpReport.downloadedAt]).
  Future<EwpReportFile> downloadEwpReport({required String month}) async {
    const name = Aufrufe.getEwpReport;
    final m = ewpMonat('downloadEwpReport', month);
    return EwpReportFile.fromJson('downloadEwpReport', await _ewpDaten(name, {'month': m, 'format': 'csv'}));
  }

  /// Ersetzt die Zusatzmengen des Monats [month] (Haustrunk, Muster, Spende ...,
  /// `setEwpExtraQuantities`): die gesendete Liste ist die ganze Liste, eine
  /// leere leert sie. Unveraenderte Eintraege behalten `at` und `by`. Die
  /// Antwort ist die neu gerechnete Meldung.
  Future<EwpReport> setEwpExtraQuantities({
    required String month,
    required List<EwpExtraQuantityInput> extraQuantities,
  }) async {
    const name = Aufrufe.setEwpExtraQuantities;
    final m = ewpMonat(name, month);
    return EwpReport.fromJson(name, await _ewpDaten(name, {
      'month': m,
      'extraQuantities': [for (final e in extraQuantities) e.toJson()],
    }));
  }

  /// Das `data` einer erfolgreichen EWP-Antwort, roh: ob es eine Meldung ist,
  /// entscheidet der Leser (sonst `kind: response`, nie ein `TypeError`).
  Future<Object?> _ewpDaten(String name, Map<String, dynamic> params) async {
    final resJson = await _kasseneckJson(endpoint: name, params: params);
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    return resJson['data'];
  }

  Future<ReceiptListPage<T>> _belegSeite<T>(
      Map<String, dynamic> params, List<T> Function(List<Object?> roh, ReceiptListContext seite) eintraege) async {
    const name = Aufrufe.listReceipts;
    final resJson = await _kasseneckJson(endpoint: name, params: params);
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    return receiptListPage(_daten(name, resJson), eintraege);
  }

  /// Ein Beleg der vollen Ansicht oder `null`: wie [getReceipt] aus der Huelle,
  /// die die Seite fuer ihn traegt ([receiptListEnvelope]); von einem
  /// aelteren Backend ohne `headers` mit `metadata` wie frueher getReportV2,
  /// ohne beides ohne Kopf.
  static KasseneckReceipt? _vollerBeleg(Object? roh, ReceiptListContext seite) {
    try {
      final huelle = receiptListEnvelope(roh, seite);
      if (huelle != null) return KasseneckReceipt.fromJson(huelle);
      return KasseneckReceipt.fromMetadata(roh, seite.metadata ?? const {});
    } catch (e) {
      debugPrint('listFullReceipts: Beleg übersprungen (${roh is Map ? roh['receiptId'] : roh}): $e');
      return null;
    }
  }

  /// Blaettert ueber alle Seiten. Derselbe Cursor zweimal waere eine
  /// Endlosschleife, mehr als [receiptListPagesMax] Seiten ebenso verdaechtig
  /// (und teuer); beides endet mit einem Fehler statt still.
  static Stream<T> _alleSeiten<T>(Future<ReceiptListPage<T>> Function(String? cursor) seite) async* {
    const name = Aufrufe.listReceipts;
    final gesehen = <String>{};
    String? cursor;
    for (var n = 1;; n++) {
      final s = await seite(cursor);
      yield* Stream.fromIterable(s.receipts);
      final naechster = s.nextCursor;
      if (naechster == null) return;
      if (!gesehen.add(naechster)) {
        throw const KasseneckValidationError(name, 'Antwort nennt denselben nextCursor zweimal', 'response');
      }
      if (n >= receiptListPagesMax) {
        throw const KasseneckValidationError(
            name, 'mehr als $receiptListPagesMax Seiten; kleineren Zeitraum oder groesseres limit waehlen', 'request');
      }
      cursor = naechster;
    }
  }

  /// Legt einen DEP-Export fuer die Kassennachschau an (`createDepExport`,
  /// § 19 Abs 2 RKSV): das DEP, das Pruefprotokoll, die Positionen und ein ZIP
  /// dieser Kasse, optional fuer einen Zeitraum [from] bis [to] (Wiener Tage
  /// `YYYY-MM-DD`, beide einschliesslich).
  ///
  /// Ein neuer Export antwortet sofort mit `status: running`; der Server baut
  /// ihn im Hintergrund. Weiter mit [waitForDepExport]. Mit derselben
  /// [requestId] (bis 64 Zeichen `A-Za-z0-9_-`) und demselben Zeitraum liefert
  /// eine Wiederholung den schon angelegten Export mit seinem aktuellen Stand
  /// (auch `done` oder `failed`) statt eines zweiten -- nach einem Zeitlimit
  /// also mit der **gleichen** requestId nachfassen, nie mit einer neuen;
  /// dieselbe requestId mit anderem Zeitraum ist `idempotency_conflict`. Eine
  /// Kasse hat hoechstens einen laufenden Export (`export_running`, `data.exportId`
  /// nennt ihn), ein Konto 20 am Tag (`too_many_exports`); ein ungueltiger
  /// Zeitraum ist `invalid_period`. Tage und requestId prueft das Paket vor dem
  /// Senden ([KasseneckValidationError], `kind: request`).
  Future<DepExport> createDepExport({
    String? from,
    String? to,
    String? requestId,
  }) async {
    const name = Aufrufe.createDepExport;
    pruefeDepExportEingabe(name, from: from, to: to, requestId: requestId);
    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {'from': ?from, 'to': ?to, 'requestId': ?requestId},
    );
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    return depExportAus(name, _daten(name, resJson));
  }

  /// Der Stand eines Exports (`getDepExport`) mit Befund, Positionsdatei und
  /// Pruefer-Links. Nur Exporte der eigenen Kasse (`export_not_found`).
  Future<DepExport> getDepExport(String exportId) async {
    const name = Aufrufe.getDepExport;
    pruefeDepKennung(name, 'exportId', exportId);
    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {'exportId': exportId},
    );
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    return depExportAus(name, _daten(name, resJson));
  }

  /// Wartet, bis der Export fertig ist, und liefert ihn ([getDepExport]).
  ///
  /// Fragt sofort, dann nach 2 s und mit je 1,5-fachem Abstand, hoechstens alle 15 s.
  /// Ein fehlgeschlagener Export wirft [DepExportFailedException] (mit dem
  /// Code aus `error`), nach [timeout] ohne Ergebnis wirft
  /// [DepExportTimeoutException] -- der Export laeuft dann weiter, spaeter hilft
  /// [getDepExport]. Fehler der einzelnen Abfrage gehen unveraendert durch; auch
  /// ein Netzfehler beendet das Warten, der Export laeuft serverseitig weiter
  /// und ist mit [getDepExport] weiterzuverfolgen.
  Future<DepExport> waitForDepExport(
    String exportId, {
    Duration timeout = const Duration(minutes: 10),
  }) => depAbwarten(exportId, timeout, getDepExport);

  /// Eine Datei eines fertigen Exports: [file] ist `dep` (JSON), `protocol`
  /// (PDF), `items` (CSV) oder `zip` ([depExportFiles]).
  ///
  /// Kleine Dateien (bis 9 MiB) kommen direkt, grosse als Lese-Link
  /// (15 Minuten); dem Link folgt das Paket selbst und prueft Groesse und
  /// SHA-256, wo der Server sie nennt. [downloadTimeout] gilt je fuer den
  /// Aufruf selbst (eine direkte Datei kommt in seiner Antwort, darum nicht
  /// [readTimeout]) und fuer das Laden ueber den Link. Mit [sha256] (etwa
  /// [DepExport.sha256] fuer `dep`, [DepExportItems.sha256] fuer `items`) prueft
  /// es auch eine direkte Datei. Bei einer Abweichung wirft es
  /// [KasseneckValidationError] (`kind: response`) statt verdorbene Bytes zu
  /// liefern. Die Datei liegt ganz im Speicher.
  ///
  /// Ein Export, der noch laeuft, ist `export_not_ready`; eine Datei, die es zu
  /// diesem Export nicht gibt (etwa Positionen bei einem alten Export),
  /// `file_not_available`. Ein falscher [file]-Wert faellt vor dem Senden auf.
  Future<DepExportFile> getDepExportFile(
    String exportId,
    String file, {
    Duration downloadTimeout = const Duration(minutes: 10),
    String? sha256,
  }) async {
    const name = Aufrufe.getDepExportFile;
    final bekannt = pruefeDepDateiEingabe(
      name,
      exportId: exportId,
      file: file,
      sha256: sha256,
      downloadTimeout: downloadTimeout,
    );
    // Eine direkte Datei liest und prueft der Server ganz, bevor er antwortet: dieselbe Frist wie der Link.
    final antwort = await _senden(name, name, {
      'params': {'exportId': exportId, 'file': file},
    }, downloadTimeout);
    return depDateiAusAntwort(
      name,
      client: _http,
      exportId: exportId,
      file: file,
      antwort: antwort,
      erfolgsHuelle: () {
        final huelle = readEnvelope(name, antwort);
        if (huelle['status'] != 'success') throw envelopeError(name, huelle);
        return huelle;
      },
      frist: downloadTimeout,
      bekannt: bekannt,
    );
  }

  /// Erzeugt einen Pruefer-Link fuer einen fertigen Export
  /// (`createDepHandoverLink`): die Adresse fuer das Pruefungsorgan (QR-Code) und
  /// den 6-stelligen Code, den nur die Kasse zeigt. Der Link gilt 14 Tage.
  ///
  /// **Adresse und Code stehen nur in dieser Antwort** und gehoeren in kein
  /// Protokoll. Hoechstens 3 aktive Links je Export, 10 neue je Konto und Tag
  /// (`too_many_links`). Der Kontoinhaber bekommt eine Hinweis-Mail.
  Future<DepHandoverLink> createDepHandoverLink(String exportId) async {
    const name = Aufrufe.createDepHandoverLink;
    pruefeDepKennung(name, 'exportId', exportId);
    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {'exportId': exportId},
    );
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    return depHandoverLinkAus(name, _daten(name, resJson));
  }

  /// Widerruft einen Pruefer-Link (`revokeDepHandoverLink`); danach oeffnet er
  /// nichts mehr. Ein Link eines anderen Kontos oder einer anderen Kasse ist
  /// `link_not_found`; ein schon widerrufener ist kein Fehler (`revokedAt` nennt
  /// den ersten Widerruf).
  Future<DepHandoverRevocation> revokeDepHandoverLink(String linkId) async {
    const name = Aufrufe.revokeDepHandoverLink;
    pruefeDepKennung(name, 'linkId', linkId);
    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {'linkId': linkId},
    );
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    return depWiderrufAus(name, _daten(name, resJson));
  }

  // ---- Kartenterminal-Zugang (zentral) ---------------------------------------
  //
  // In `unknownOutcomeCalls` (wie npm 1.29.0) stehen nur zwei: die Anmeldung
  // (ihre verlorene Antwort laesst ein Geraet ohne Geheimnis zurueck, das gegen
  // die Obergrenze des Betriebs zaehlt) und getTerminalCode (auf Android gibt
  // der Server den Code genau einmal heraus). Die uebrigen fuenf sind mit
  // denselben Angaben folgenlos wiederholbar: der Zugang behaelt die
  // Terminal-ID des Geraets, eine offene Code-Anfrage antwortet mit ihrem
  // Stand, die Meldungen setzen nur einen Stand.

  /// Meldet dieses Geraet fuer den Kartenterminal-Zugang an
  /// (`registerTerminalDevice`, nur `/v3` mit api_key, nur Live-Umgebung).
  ///
  /// [label] (1 bis 60 Zeichen) ist der Name, unter dem Betrieb und Support
  /// das Geraet sehen; [platform] `android` oder `ios`; [app] (1 bis 40
  /// Zeichen) die App samt Version, etwa `kasse/1.0.12`; [requestedBy]
  /// (1 bis 80 Zeichen) wer die Anmeldung ausloest.
  ///
  /// **[TerminalDeviceRegistration.deviceSecret] kommt nur in dieser
  /// Antwort**: im sicheren Speicher ablegen, nie protokollieren. Eine erneute
  /// Anmeldung legt ein weiteres Geraet an; der Betrieb hat eine Obergrenze
  /// und hoechstens 10 Anmeldungen je Tag (`too_many_terminal_devices`).
  /// Nach Zeitlimit oder Netzfehler ist der Ausgang unklar (`isOutcomeUnknown`):
  /// das Geraet kann angelegt sein, sein Geheimnis ist verloren.
  /// Fehlercodes aus [terminalErrorCodes].
  Future<TerminalDeviceRegistration> registerTerminalDevice({
    required String label,
    required String platform,
    required String app,
    String? requestedBy,
  }) async {
    const name = Aufrufe.registerTerminalDevice;
    pruefeGeraetAnmeldung(name, label: label, platform: platform, app: app, requestedBy: requestedBy);
    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {'label': label, 'platform': platform, 'app': app, 'requestedBy': ?requestedBy},
    );
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    return geraetAnmeldungAus(name, _daten(name, resJson));
  }

  /// Zugang und Terminal-ID fuer dieses Geraet (`getTerminalAccess`): das
  /// Geraet behaelt seine Terminal-ID, sonst bekommt es eine freie des
  /// Betriebs ([TerminalAccessGranted]); ist keine frei, kommt die Liste des
  /// Betriebs ([TerminalAccessUnavailable], weiter mit [claimTerminal]).
  ///
  /// [platform], [app] und [label] aktualisieren die Angaben zum Geraet.
  /// Falsche Kennung oder falsches Geheimnis ergeben gleichermassen
  /// `terminal_device_unknown`. Das Passwort nie protokollieren.
  Future<TerminalAccess> getTerminalAccess({
    required String deviceId,
    required String deviceSecret,
    String? platform,
    String? app,
    String? label,
  }) async {
    const name = Aufrufe.getTerminalAccess;
    pruefeGeraet(name, deviceId, deviceSecret);
    pruefeZugangAngaben(name, platform: platform, app: app, label: label);
    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {
        'deviceId': deviceId,
        'deviceSecret': deviceSecret,
        'platform': ?platform,
        'app': ?app,
        'label': ?label,
      },
    );
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    return terminalZugangAus(name, _daten(name, resJson));
  }

  /// Uebernimmt die Terminal-ID [terminalId] des eigenen Betriebs fuer dieses
  /// Geraet (`claimTerminal`); das Geraet, das sie hielt, verliert sie. Danach
  /// der Zugang wie bei [getTerminalAccess]. Eine Terminal-ID eines fremden
  /// Betriebs (oder eine, die es nicht gibt) ist `terminal_not_in_business`.
  Future<TerminalAccessGranted> claimTerminal({
    required String deviceId,
    required String deviceSecret,
    required String terminalId,
    String? label,
  }) async {
    const name = Aufrufe.claimTerminal;
    pruefeGeraet(name, deviceId, deviceSecret);
    pruefeTerminalId(name, terminalId);
    pruefeZugangAngaben(name, label: label);
    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {'deviceId': deviceId, 'deviceSecret': deviceSecret, 'terminalId': terminalId, 'label': ?label},
    );
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    final zugang = terminalZugangAus(name, _daten(name, resJson));
    if (zugang is! TerminalAccessGranted) {
      throw const KasseneckValidationError(name, 'Antwort ist unbrauchbar (data.available ist nicht true)', 'response');
    }
    return zugang;
  }

  /// Fragt den Freigabecode an (`requestTerminalCode`), wenn die Terminal-ID
  /// auf dieses Geraet zieht. Nur mit [TerminalAccessGranted.autoCode]; sonst
  /// `terminal_code_manual` (die App laesst den Code eingeben,
  /// [parseTerminalCode]). Liefert den Stand aus [terminalCodeStatuses],
  /// meist `searching`; weiter mit [getTerminalCode]. Eine offene Anfrage
  /// antwortet mit ihrem Stand statt einer neuen; zu viele Anfragen je
  /// Stunde sind `terminal_code_rate_limited`.
  Future<String> requestTerminalCode({
    required String deviceId,
    required String deviceSecret,
    required String platform,
    String? requestedBy,
  }) async {
    const name = Aufrufe.requestTerminalCode;
    pruefeGeraet(name, deviceId, deviceSecret);
    pruefeCodeAnfrage(name, platform: platform, requestedBy: requestedBy);
    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {'deviceId': deviceId, 'deviceSecret': deviceSecret, 'platform': platform, 'requestedBy': ?requestedBy},
    );
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    return codeAnfrageStatusAus(name, _daten(name, resJson));
  }

  /// Stand der Code-Anfrage und der Einrichtung (`getTerminalCode`).
  ///
  /// `found` traegt den Code. Auf Android liefert der Server ihn **genau
  /// einmal** (danach `delivered` ohne Code): sofort verwenden, nie
  /// protokollieren. Auf iOS bleibt er bis [TerminalCodeState.validUntil]
  /// lesbar. Geht die Antwort verloren (Ausgang unklar, `isOutcomeUnknown`),
  /// kann der Code schon verbraucht sein; dann hilft eine neue Anfrage
  /// ([requestTerminalCode]).
  Future<TerminalCodeState> getTerminalCode({required String deviceId, required String deviceSecret}) async {
    const name = Aufrufe.getTerminalCode;
    pruefeGeraet(name, deviceId, deviceSecret);
    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {'deviceId': deviceId, 'deviceSecret': deviceSecret},
    );
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
    return codeStandAus(name, _daten(name, resJson));
  }

  /// Meldet den Ausgang der Anmeldung in der Terminal-App
  /// (`reportTerminalLogin`): [success] ob sie gelang, [newOnDevice] ob die
  /// Terminal-ID dafuer neu auf dieses Geraet zog (dann beginnt die
  /// Einrichtung). Eine Meldung fuer eine Terminal-ID, die das Geraet nicht
  /// mehr haelt, nimmt der Server an und uebergeht sie.
  Future<void> reportTerminalLogin({
    required String deviceId,
    required String deviceSecret,
    required String terminalId,
    required bool success,
    required bool newOnDevice,
  }) async {
    const name = Aufrufe.reportTerminalLogin;
    pruefeGeraet(name, deviceId, deviceSecret);
    pruefeTerminalId(name, terminalId);
    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {
        'deviceId': deviceId,
        'deviceSecret': deviceSecret,
        'terminalId': terminalId,
        'success': success,
        'newOnDevice': newOnDevice,
      },
    );
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
  }

  /// Meldet, dass die Terminal-App fertig eingerichtet ist
  /// (`reportTerminalReady`); eine zweite Meldung aendert nichts.
  Future<void> reportTerminalReady({required String deviceId, required String deviceSecret}) async {
    const name = Aufrufe.reportTerminalReady;
    pruefeGeraet(name, deviceId, deviceSecret);
    final resJson = await _kasseneckJson(
      endpoint: name,
      params: {'deviceId': deviceId, 'deviceSecret': deviceSecret},
    );
    if (resJson['status'] != 'success') throw envelopeError(name, resJson);
  }

  Future initWifiPrinter(String ipAddress, KeckPaperSize size) async {
    printerAddress = ipAddress;
    return KeckPrinterService.initWifiPrinter(ipAddress, size);
  }

  Future initBluetoothPrinter({KeckPaperSize size = KeckPaperSize.mm58, required String printerAddress}) async {
    return await KeckPrinterService.initBluetoothPrinter(size: size, printerAddress: printerAddress);
  }

  Future<CashboxStatus?> getCashboxStatus() async {
    final resJson = await _financeJson(method: 'status_cashbox');
    // Eine Fehlerhuelle geht mit Code und Ausgang hinaus, nicht als
    // Lesefehler verpackt.
    if (resJson['status'] != 'success') {
      throw envelopeError('${Aufrufe.financeWebService}/status_cashbox', resJson);
    }
    try {
      String res = resJson['data']['rkdbMessage']['status'];
      return CashboxStatus.values.where((element) => element.name == res).firstOrNull;
    } catch (e) {
      throw Exception('Fehler beim Parsen des Cashbox-Status: $e');
    }
  }

  Future<SignatureStatus?> getSignatureStatus(String certificateSerialHex) async {
    final resJson = await _financeJson(
      method: 'status_signature',
      params: {
        'zertifikatnr_hex': certificateSerialHex
      },
    );
    if (resJson['status'] != 'success') {
      throw envelopeError('${Aufrufe.financeWebService}/status_signature', resJson);
    }
    try {
      String rc = resJson['data']['rkdbMessage']['rc'];
      if (rc == 'B33') {
        return SignatureStatus.NOT_REGISTERED;
      }
      String res = resJson['data']['rkdbMessage']['status'];
      return SignatureStatus.values.where((element) => element.name == res).firstOrNull;
    } catch (e) {
      throw Exception('Fehler beim Parsen des Signature-Status: $e');
    }
  }

  static Future openCashDrawer() => KeckPrinterService.openCashDrawer();

  /// Creates a Stripe payment link for the given [items] (remote/online payment).
  Future<StripeUrlSession?> createStripeLink({
    required List<KasseneckItem> items,
    required bool createReceiptAfterPayment,
    required StripeLinkMode mode,
    String? webhookId,
    String? customerPhone,
    String? customerEmail,
  }) async {
    // Der Server kennt am Zahlungslink kein Land: er setzte fuer 19 % aus Deutschland den oesterreichischen Satz gleicher Hoehe an.
    if (items.any((p) => p.isForeignTax || p.foreignVatRate != null)) {
      throw const KasseneckValidationError(
          Aufrufe.createPaymentLinkStripe, 'Umsatzsteuer eines anderen Landes gibt es am Zahlungslink nicht.', 'request');
    }
    final resJson = await _kasseneckJson(
        endpoint: Aufrufe.createPaymentLinkStripe,
        params: {
          'items': items.map((e) => e.toJson()).toList(),
          'createReceiptAfterPayment': createReceiptAfterPayment,
          'mode': mode.name,
          'webhookId': ?webhookId,
          // Die Namen des Backends (createPaymentLinkStripe: customer_email,
          // customer_phone) -- camelCase fiel dort still unter den Tisch, der
          // Gast bekam nie eine Bestaetigung.
          'customer_phone': ?customerPhone,
          'customer_email': ?customerEmail
        },
    );
    if (resJson['status'] != 'success') {
      throw envelopeError(Aufrufe.createPaymentLinkStripe, resJson);
    }
    try {
      return StripeUrlSession.fromJson(resJson['data']);
    } catch (e) {
      throw Exception('Fehler beim Erstellen des Stripe-Links: $e');
    }
  }

  Future<StripeUrlSession?> stripeCaptureIntent({
    required String stripeSessionId,
  }) async {
    final resJson = await _kasseneckJson(
        endpoint: Aufrufe.stripeCaptureIntent,
        params: {
          'stripe_sessions_id': stripeSessionId
        },
    );
    if (resJson['status'] != 'success') {
      throw envelopeError(Aufrufe.stripeCaptureIntent, resJson);
    }
    // Erfolg gemeldet heisst: eingezogen. Eine unlesbare Nutzlast bleibt
    // Ausgang unklar (`response_unreadable`), nie ein gewoehnlicher Lesefehler.
    return readSignedResponse(
        Aufrufe.stripeCaptureIntent, () => StripeUrlSession.fromJson(resJson['data'] as Map<String, dynamic>));
  }

  /// Die Kassen-ID, gelesen aus [cashregisterToken]; ohne Token (`null`, Client
  /// ohne Kasse) wirft sie eine [FormatException]. Ein leerer Text liest wie
  /// bisher eine leere Kennung.
  ///
  /// Liest dieselben Formate wie `cashboxIdFromToken` im Backend
  /// (`functions/gemeinsam/keys.js`):
  ///
  /// * aktuell `cb_<env>_<base64url(id:zufall)>` ohne `=`-Padding,
  /// * alt `cb_<env>_<base64(id:zufall)>` mit Padding,
  /// * alt reines `base64(id:zufall)` ohne Praefix.
  ///
  /// Ein Token, das in keines dieser Formate passt, wirft wie bisher eine
  /// [FormatException].
  ///
  /// Mit [KasseneckApi.session] die Kasse der Anmeldung.
  String get cashregisterId {
    final sitzung = _sitzung;
    if (sitzung != null) return sitzung.cashregisterId;
    // Praefix cb_live_/cb_test_ abtrennen; base64.normalize gleicht das
    // base64url-Alphabet an und ergaenzt fehlendes Padding.
    final praefix = RegExp(r'^cb_(live|test)_', caseSensitive: false);
    final token = cashregisterToken;
    if (token == null) throw const FormatException('cashregisterToken fehlt');
    final rumpf = token.replaceFirst(praefix, '');
    final decoded = utf8.decode(base64.decode(base64.normalize(rumpf)));
    return decoded.split(':').first;
  }

  /// Belastet eine Karte ueber **Hobex Cloud** und liefert den [HobexReceipt].
  ///
  /// [amountCents] und [tipCents] sind ganze Cent (1234 = 12,34 Euro), wie im
  /// npm-Paket; in Euro umgerechnet wird genau einmal, an der Hobex-Grenze.
  /// Eine leere Kennung, ein Betrag unter 1 Cent oder ein negatives
  /// Trinkgeld werfen [KasseneckValidationError] (`kind: 'request'`), bevor
  /// etwas hinausgeht.
  ///
  /// Scheitert der Aufruf, entscheidet `isOutcomeUnknown(e)`: nur ein Code,
  /// der vor dem Anbieter entsteht (Anmeldung, Pflichtfeld, Modul), ist eine
  /// Ablehnung. Jede andere Fehlerhuelle, auch eine ohne Code, heisst Ausgang
  /// unklar: die Karte kann belastet sein. Dann mit `hobexGetStatus`
  /// nachlesen, nie mit neuer Kennung wiederholen.
  Future<HobexReceipt> hobexPay({required String transactionId, required int amountCents, int tipCents = 0, String? reference}) async {
    final nutzlast = _hobexNutzlast(Aufrufe.hobexPayApi, transactionId, amountCents, tipCents);
    final resJson = await _kasseneckJson(
        endpoint: Aufrufe.hobexPayApi,
        params: {
          ...nutzlast,
          'reference': reference
        },
        deadline: cardTimeout,
    );
    // Fehlerhuelle mit Code und Ausgang weiterreichen: eine Kartenbelastung
    // mit unklarem Ausgang darf nie blind wiederholt werden.
    if (resJson['status'] != 'success') {
      throw envelopeError(Aufrufe.hobexPayApi, resJson);
    }
    // Erfolg gemeldet heisst: die Karte ist belastet. Ist der Beleg dann
    // unlesbar, bleibt der Ausgang unklar (`response_unreadable`), damit keine
    // App ein zweites Mal belastet.
    return readSignedResponse(Aufrufe.hobexPayApi, () => HobexReceipt.fromJson(resJson['data'] as Map<String, dynamic>));
  }

  /// Erstattet eine fruehere **Hobex-Cloud**-Zahlung.
  ///
  /// Betraege in ganzen Cent wie bei [hobexPay]. Liefert `true`; jeder
  /// Fehlschlag wirft [KasseneckApiError]. Abgelehnt ist nur ein Code, der
  /// vor dem Anbieter entsteht; eine Fehlerhuelle ohne Code oder mit anderem
  /// Code heisst `isOutcomeUnknown(e) == true`: die Erstattung kann gelaufen
  /// sein. Dann nachlesen, nie blind wiederholen.
  Future<bool> hobexRefund({required String transactionId, required int amountCents, int tipCents = 0}) async {
    final nutzlast = _hobexNutzlast(Aufrufe.hobexRefundApi, transactionId, amountCents, tipCents);
    final resJson = await _kasseneckJson(
        endpoint: Aufrufe.hobexRefundApi,
        params: nutzlast,
        deadline: cardTimeout,
    );
    // Eine Fehlerhuelle wirft mit Code und Ausgang, statt still `false` zu
    // liefern: bei `isOutcomeUnknown` kann die Erstattung gelaufen sein, und
    // ein `false` luede zum zweiten Versuch ein (doppelte Erstattung).
    if (resJson['status'] != 'success') {
      throw envelopeError(Aufrufe.hobexRefundApi, resJson);
    }
    return true;
  }

  /// Gemeinsame Nutzlast von [hobexPay] und [hobexRefund] (Zwilling von
  /// `zahlungsNutzlast` im npm-Paket): geprueft, bevor etwas hinausgeht, und
  /// die Cent-Betraege genau hier in Euro umgerechnet, weil das Backend und
  /// Hobex Euro erwarten.
  static Map<String, dynamic> _hobexNutzlast(String name, String transactionId, int amountCents, int tipCents) {
    if (transactionId.trim().isEmpty) {
      throw KasseneckValidationError(name, 'transactionId fehlt', 'request');
    }
    if (amountCents < 1) {
      throw KasseneckValidationError(name, 'amountCents muss mindestens 1 Cent betragen.', 'request');
    }
    if (tipCents < 0) {
      throw KasseneckValidationError(name, 'tipCents muss mindestens 0 Cent betragen.', 'request');
    }
    return {
      'transactionId': transactionId,
      'amount': amountCents / 100,
      'tip': tipCents / 100,
    };
  }

  /// Fragt den Stand einer Hobex-Cloud-Transaktion ab.
  ///
  /// Das ist die Klaerstufe des Cloud-Wegs: nach einem Abbruch beantwortet sie
  /// die Frage, ob die Zahlung trotzdem durchgelaufen ist. Der Vertrag
  /// unterscheidet bewusst zwei Ausgaenge, die NICHT gleich behandelt werden
  /// duerfen:
  ///
  /// * Rueckgabe `null`: der Dienst hat geantwortet und kennt zu
  ///   [transactionId] nichts, oder der gelieferte Beleg war nicht lesbar.
  ///   Das ist eine Aussage -- weiter klaeren/pollen ist sinnvoll.
  /// * Eine geworfene Ausnahme: wir konnten den Dienst gar nicht erst fragen
  ///   (Server-Fehler, Netzwerk, unerwartetes Antwortformat). Das ist ein
  ///   Transportfehler und KEINE Aussage ueber den Vorgang -- er darf niemals
  ///   als "nicht belastet" gelesen werden. Genau diese Vermischung von
  ///   Nichtwissen und Aussage fuehrte zu einer durchgelaufenen Zahlung, die
  ///   als Fehlschlag gemeldet wurde.
  ///
  /// Eine Abfrage, kein Kartenfluss -- daher die kurze Lesefrist statt der
  /// Kartenfrist.
  Future<HobexReceipt?> hobexGetStatus({required String transactionId}) async {
    // Ueber dieselbe Huelle wie jeder andere Aufruf: ein unerwarteter Rumpf
    // (Array, Skalar, HTML einer Fehlerseite) ist ein Transportfehler -- wir
    // konnten den Dienst nicht sinnvoll befragen -- und wirft benannt. Die
    // frueher hier gebaute Meldung hing den ganzen Rumpf an; die Ausnahmen der
    // Klaerschleife landen im Nachweistext, und der wird im Belastungsstreit
    // gelesen. Auch das ungesicherte json.decode faellt damit weg.
    final Map<String, dynamic> resJson = await _kasseneckJson(
      endpoint: Aufrufe.hobexGetStatus,
      params: {'transactionId': transactionId},
      deadline: readTimeout,
    );

    if (resJson['status'] != 'success' || resJson['data'] == null) return null;
    try {
      return HobexReceipt.fromJson(resJson['data']);
    } catch (_) {
      return null;
    }
  }

  /// Zufallsquelle der Hobex-Transaktionskennung. Eine Quelle fuer alle
  /// Aufrufe: `Random()` je Aufruf neu zu bauen kostet, ohne die Folge besser
  /// zu machen.
  static final Random _hobexZufall = Random();

  /// Erzeugt eine Transaktionskennung fuer Hobex: 19 Stellen, rein numerisch.
  ///
  /// Aufbau mit fester Stellenzahl je Bestandteil, gerechnet nach **Wiener
  /// Wanduhrzeit**: Jahr (2, ohne Jahrhundert), Monat, Tag, Stunde, Minute,
  /// Sekunde (je 2), Millisekunde (3) und vier Zufallsziffern.
  ///
  /// **Dasselbe Verfahren wie `newHobexTransactionId` im JS-Zwilling**
  /// (@kreiseck/kasseneck-api, src/payments/hobex.ts). Beide Seiten pinnen
  /// dieselben Golden-Werte in ihrer Testsuite; weicht eine ab, faellt ihr
  /// Test.
  ///
  /// Wiener Zeit statt Geraetezeit: sonst haetten zwei Kassen desselben
  /// Betriebs in verschiedenen Zeitzonen Kennungen, die sich um Stunden
  /// unterscheiden, und der Tageswechsel in der Kennung faende nicht zum
  /// Geschaeftstag statt.
  ///
  /// [now] und [random] dienen dem Test; ohne Angabe gelten
  /// `DateTime.now()` und `Random.nextDouble`.
  static String newHobexTransactionId({DateTime? now, double Function()? random}) {
    final DateTime wand = ViennaTime.toWallClock(now ?? DateTime.now());
    final double Function() quelle = random ?? _hobexZufall.nextDouble;
    String zwei(int wert) => wert.toString().padLeft(2, '0');
    final StringBuffer kennung = StringBuffer()
      ..write(zwei(wand.year % 100))
      ..write(zwei(wand.month))
      ..write(zwei(wand.day))
      ..write(zwei(wand.hour))
      ..write(zwei(wand.minute))
      ..write(zwei(wand.second))
      ..write(wand.millisecond.toString().padLeft(3, '0'))
      // Vier Ziffern, immer vierstellig: eine kuerzere Zahl wuerde die Kennung
      // verkuerzen und damit ihre Form verlassen. Der Wert wird auf [0, 1)
      // begrenzt -- eine fremde Zufallsquelle koennte 1 liefern.
      ..write((_hobexBegrenzt(quelle()) * 10000).floor().toString().padLeft(4, '0'));
    return kennung.toString();
  }

  /// Auf `[0, 1)` begrenzen -- eine fremde Zufallsquelle haelt sich nicht daran.
  static double _hobexBegrenzt(double wert) =>
      wert.isFinite ? wert.clamp(0.0, 0.9999999) : 0.0;
}