/// Der gemeinsame Rand aller Kasseneck-Aufrufe unter `/v3`: Basen, Anfrage-
/// Kopfzeilen und die Pruefung der Antwort, **bevor** ihr Rumpf gelesen wird.
/// Zwilling von `src/client/transport.ts` im npm-Paket 1.0.
///
/// **Nur `/v3`, fail closed.** Jede Antwort muss das Kennzeichen
/// `Kasseneck-Api-Version: v3` tragen. Fehlt es, wirft der Transport
/// `dialect_mismatch` und liest nichts: ein Rand ohne `/v3` haette die
/// englischen Parameter deutsch gedeutet, und ob dabei ein Beleg entstand,
/// weiss niemand (Ausgang unklar). Eine HTML-Seite bei HTTP 200 ist
/// `route_missing`: die Auffangregel des Hostings hat geantwortet, keine
/// Function hat den Aufruf gesehen.
///
/// **Die beiden Kopfzeilen nur an Kasseneck-Basen.** Terminals, Drucker,
/// Connect und Bildabrufe bekommen sie nie; sie binden diese Datei nicht ein.
///
/// **Nichts wird wiederholt.** Bei Ausgang unklar nie blind ein zweites Mal
/// senden: ein Beleg ist nicht folgenlos wiederholbar. Belege, Stornos und
/// Zahlungen nachlesen; ein Aufruf mit `idempotencyKey` darf mit **demselben**
/// Schluessel erneut hinaus (wirkt genau einmal), ohne Schluessel erst
/// nachlesen.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'register/fehler.dart';

/// Basis der oeffentlichen API.
const String kPublicBaseUrl = 'https://api.kasseneck.at/v3';

/// Basis des Kassenwegs (Kanal `app`). Die Web-Kasse ruft denselben Weg im
/// gleichen Ursprung als `/api/v3`.
const String kPosBaseUrl = 'https://kasse.kasseneck.at/api/v3';

/// Version dieses Pakets, wie in `pubspec.yaml` (ein Test haelt beide gleich).
const String kPackageVersion = '12.7.0';

const String _versionKopf = 'Kasseneck-Api-Version';
const String _clientKopf = 'Kasseneck-Client';
const String _versionWert = 'v3';

/// Hosts, die als Kasseneck-Basis gelten: nur https, ohne Port und ohne
/// Zugangsdaten. Proxys, Emulator und `127.0.0.1` bekommen keine Kopfzeilen.
const Set<String> _kasseneckHosts = {'api.kasseneck.at', 'kasse.kasseneck.at'};

/// Aufrufe mit Wirkung: Scheitert einer, nachdem die Anfrage unterwegs war
/// (Netz, Zeitlimit, HTTP 5xx, unlesbare Erfolgsantwort, HTML mit
/// Kennzeichen), ist sein Ausgang offen. Bis 10.4.0 waren das nur die sechs,
/// die signieren, FinanzOnline ansprechen oder Geld bewegen; ein Wareneingang,
/// eine Reservierung oder `issueInvoice` kam nach einem Zeitlimit als
/// `rejected` zurueck, obwohl der Server gebucht haben konnte, und wer dem
/// glaubte und mit einem **neuen** `idempotencyKey` nachsandte, buchte doppelt.
///
/// Zwilling von `UNKNOWN_OUTCOME_CALLS` im npm-Paket (seit 1.5.1), dort im Vertrag
/// als `unknownOutcomeCalls` in `surface.json`; test/ausgang_einordnung_test.dart
/// haelt beide gleich, bis auf die Aufrufe, die es nur in diesem Paket gibt
/// (Taxi-Verwaltung und Konto-Anmeldung, unten). Darum stehen hier auch Partner-Aufrufe, die dieses
/// Paket nie absetzt: die Liste ist eine Einordnung, keine Aufrufliste.
///
/// Bewusst nicht darin (Ausgang bleibt `rejected`): Lesen, die Probelaeufe
/// ([dryRunCalls]), die Sitzungsaufrufe der Kasse (`registerUserLogin`,
/// `registerPinLogin`, `renewRegisterSession`, `endRegisterSession`: eine
/// Wiederholung legt hoechstens eine weitere kurzlebige Sitzung an, und es
/// gibt nichts nachzulesen) sowie `createPaymentLinkStripe` (der Link ist nur
/// der verlorenen Antwort bekannt und wird nie bezahlt).
///
/// Taxi-Verwaltung am Chef-Handy: mit Wirkung sind Fahrer speichern, loeschen und neue PIN, Code, Handy entfernen
/// und Autos anfragen; `saveTaxiDriver` ohne `id` kann trotz Netzfehler angelegt haben (Fahrer aus
/// `TaxiManagerClient.devices` lesen, nie neu senden).
///
/// Anmeldung als Inhaber mit dem Kasseneck-Konto (Kundenbereich): mit Wirkung sind `setMyTaxiOwner`
/// (legt den Inhaber-Eintrag an oder uebertraegt das Amt), `createMyTaxiCode` und `startAppFreigabe`.
/// Bei den beiden letzten gibt es nichts nachzulesen: nach einem Netzfehler holt die App einen neuen Code
/// bzw. startet eine neue Freigabe, statt zu wiederholen (der alte Code oder die alte Freigabe verfaellt).
///
/// Kartenleser (SumUp Solo, 11.34.0): mit Wirkung sind Koppeln, Umbenennen,
/// Entfernen, Trennen, Starten, Abbrechen, Aufloesen und Rueckbuchen. Fuer
/// `startCardReaderPayment` und `refundCardReaderPayment` gilt dazu
/// `server_error` als unklar (`register/fehler.dart`); bei unklarem Ausgang
/// fragt die Kasse mit DERSELBEN Kennung nach, nie mit einer neuen.
///
/// Lieferungen (11.38.0): mit Wirkung sind Starten, Zaehlen, Stornieren,
/// Abschliessen und Code lernen, je an der Lager-API und an der Kasse (`…My…`);
/// ein Zaehl-Stapel wird mit denselben Schluesseln je Zaehlung wiederholt.
///
/// Die Liste sagt nur, ob der **Ausgang** offen ist, nicht dass ein Beleg
/// entstanden sein kann: was der Kassier liest, waehlt `messageOutcome` in
/// `kasse/texte.dart`, und der Satz dort spricht vom Vorgang, nicht vom Beleg.
const Set<String> unknownOutcomeCalls = {
  'activateCashregister',
  'addMyCustomerNote',
  'addVariant',
  'advancePlatformOrder',
  'cancelCardReaderPayment',
  'cancelInvoice',
  'cancelReceipt',
  'cancelStocktake',
  'changeStockCondition',
  'claimPlatformOrderSlip',
  'closeInboundDelivery',
  'closeMyInboundDelivery',
  'closeMyShift',
  'closeStocktake',
  'completeParkedCart',
  'createArticle',
  'createCreditNote',
  'createCustomer',
  'createCustomerCashregister',
  'createInvoiceItem',
  'createMyTaxiCode',
  'createPartnerCustomer',
  'createPartnerWebhook',
  'createPrintJob',
  'createReceipt',
  'createReservation',
  'createStocktake',
  'createTaxiDeviceCode',
  'createVariantGroup',
  'createWebhook',
  'deactivateArticle',
  'decidePlatformOrder',
  'deleteMyCustomerNote',
  'deletePartnerWebhook',
  'deleteTaxiDriver',
  'deleteWebhook',
  'discardParkedCart',
  'disconnectCardAccount',
  'extendReservation',
  'fetchParkedCart',
  'financeWebService',
  'getTerminalCode',
  'hobexPayApi',
  'hobexRefundApi',
  'issueInvoice',
  'learnArticleCode',
  'learnMyArticleCode',
  'learnMyLeergutCode',
  'logMyDrawerOpenings',
  'logReceiptOutputs',
  'openMyShift',
  'orderSignatureCard',
  'pairCardReader',
  'pairRegisterDevice',
  'parkCart',
  'receiveGoods',
  'recordInboundDeliveryCounts',
  'recordInvoicePayment',
  'recordMyCashMovement',
  'recordMyInboundDeliveryCounts',
  'recordMyShiftCount',
  'recordMyStocktakeCount',
  'recordStockLoss',
  'recordStocktakeCount',
  'recountStocktake',
  'refundCardReaderPayment',
  'registerTerminalDevice',
  'releaseReservation',
  'removeCardReader',
  'removeTaxiDevice',
  'renameCardReader',
  'reportConnectState',
  'reportCustomerContract',
  'requestCustomerSignature',
  'requestTaxiCars',
  'resetTaxiDriverPin',
  'resolveCardReaderPayment',
  'reverseStockMovement',
  'reviewStocktake',
  'revokeCustomerMandate',
  'rotatePartnerWebhookSecret',
  'rotateWebhookSecret',
  'saveMyCustomer',
  'saveTaxiDriver',
  'sendPartnerCustomerFonLink',
  'sendPartnerWebhookTest',
  'sendReceiptEmail',
  'sendWebhookTest',
  'setCustomerMandate',
  'setMyCashregisterStockLocation',
  'setMyKasseLogo',
  'setMyKasseSettings',
  'setMyRegisterDeviceSettings',
  'setMyTaxiOwner',
  'startAppFreigabe',
  'startCardReaderPayment',
  'startInboundDelivery',
  'startMyInboundDelivery',
  'stripeCaptureIntent',
  'transferStock',
  'unpairRegisterDevice',
  'updateArticle',
  'updateCustomer',
  'updateInvoiceItem',
  'updatePartnerWebhook',
  'updateVariantGroup',
  'updateWebhook',
  'voidInboundDeliveryCount',
  'voidMyInboundDeliveryCount',
  'voidMyStocktakeCount',
  'voidStocktakeCount',
  'withdrawInvoiceItem',
};

/// Aufrufe, die das Backend mit `dryRun: true` als Probelauf ausfuehrt, ohne
/// etwas zu schreiben: `issueInvoice` (`previewInvoice`), `receiveGoods`
/// (`previewGoodsReceipt`) und seit 11.43 `recordStockLoss`
/// (`previewStockLoss`). Alle drei Handler pruefen streng
/// `p.dryRun === true`. Nur fuer sie senkt ein gesendetes `dryRun: true` den
/// Ausgang auf `rejected`; bei jedem anderen Aufruf liefe das Feld am Handler
/// vorbei, und der Vorgang waere echt.
const Set<String> dryRunCalls = {'issueInvoice', 'receiveGoods', 'recordStockLoss'};

/// Produkte, die das Backend in `Kasseneck-Client` zaehlt (Positivliste).
const Set<String> _clientProdukte = {'kasse-web', 'kasse-app', 'kasseneck-api', 'kasseneck_api'};
final RegExp _clientVersion = RegExp(r'^[0-9A-Za-z.+-]{1,40}$');
const int _clientMax = 64;

/// Ist [functionName] (auch mit Vorgang, `financeWebService/status_cashbox`)
/// ein Aufruf aus [unknownOutcomeCalls]?
bool isUnknownOutcomeCall(String functionName) => unknownOutcomeCalls.contains(functionName.split('/').first);

/// Ist der Aufruf [functionName] mit diesen [params] ein Probelauf? Nur, wenn
/// er in [dryRunCalls] steht **und** in den gesendeten Parametern `dryRun`
/// genau `true` ist (`'true'` oder `1` sind es nicht, das Backend prueft
/// ebenso streng). `identical` statt `==`: ein eigener Typ mit
/// ueberschriebenem `==` kann sich nicht als `true` ausgeben. Der Ausgang haengt so allein an dem, was hinausgeht: es
/// gibt keinen Schalter, mit dem ein Aufrufer einen echten Vorgang zum
/// Probelauf erklaeren koennte.
bool isDryRun(String functionName, Map<String, dynamic> params) =>
    dryRunCalls.contains(functionName.split('/').first) && identical(params['dryRun'], true);

/// Ausgang eines Scheiterns, nachdem die Anfrage unterwegs war: offen bei
/// einem Aufruf mit Wirkung, ausser er ist ein Probelauf ([isDryRun]).
/// [dryRun] kommt nur aus [isDryRun] und zaehlt ohnehin nur fuer
/// [dryRunCalls].
ErrorOutcome outcomeAfterSending(String functionName, {bool dryRun = false}) {
  final probelauf = dryRun && dryRunCalls.contains(functionName.split('/').first);
  return isUnknownOutcomeCall(functionName) && !probelauf ? ErrorOutcome.unknown : ErrorOutcome.rejected;
}

/// Ausgang einer unlesbaren Antwort, die der `/v3`-Rand mit HTTP 200 und
/// Kennzeichen geschickt hat: bei einem Aufruf mit Wirkung kann der Handler
/// gelaufen sein.
ErrorOutcome unreadableOutcome(String functionName, {bool dryRun = false}) =>
    outcomeAfterSending(functionName, dryRun: dryRun);

/// Prueft eine eigene Basis beim Anlegen: sie muss nach Abschneiden
/// abschliessender Schraegstriche auf `/v3` enden (`/api/v3` eingeschlossen).
/// Ohne Angabe gilt [vorgabe].
String v3BaseUrl(String owner, String? basis, String vorgabe) {
  if (basis == null) return vorgabe;
  final ohne = basis.replaceAll(RegExp(r'/+$'), '');
  if (!ohne.endsWith('/v3')) {
    throw KasseneckValidationError(
      owner,
      'baseUrl muss auf /v3 oder /api/v3 enden (10.x spricht nur /v3; z. B. /api/v3 statt /api, /v3 statt /v1)',
      'request',
    );
  }
  return ohne;
}

/// Die Anfrage-Kopfzeilen eines Wegs, beim Anlegen einmal festgelegt.
class V3Headers {
  /// Prueft [clientHeader] gegen Positivliste und Form; wirft sonst
  /// [KasseneckValidationError] im Namen von [owner].
  V3Headers(String owner, {String? clientHeader, bool omit = false})
      : _kennung = clientHeader ?? 'kasseneck_api/$kPackageVersion',
        _weglassen = omit {
    final text = _kennung;
    final trenner = text.indexOf('/');
    final produkt = trenner > 0 ? text.substring(0, trenner) : '';
    final version = trenner > 0 ? text.substring(trenner + 1) : '';
    if (text.length > _clientMax || !_clientProdukte.contains(produkt) || !_clientVersion.hasMatch(version)) {
      throw KasseneckValidationError(
        owner,
        'clientHeader muss <produkt>/<version> sein (Produkt: kasse-web, kasse-app, kasseneck-api, kasseneck_api)',
        'request',
      );
    }
  }

  final String _kennung;
  final bool _weglassen;

  /// Die beiden Kasseneck-Kopfzeilen fuer [basis], oder keine.
  Map<String, String> fuer(String basis) =>
      !_weglassen && isKasseneckBase(basis) ? {_versionKopf: _versionWert, _clientKopf: _kennung} : const {};
}

/// Ist [basis] eine Kasseneck-Basis? Relativ (gleicher Ursprung) immer, ausser
/// `//host`; absolut nur die beiden https-Hosts ohne Port und Zugangsdaten.
bool isKasseneckBase(String basis) {
  if (basis.startsWith('//')) return false;
  final adresse = Uri.tryParse(basis);
  if (adresse == null) return false;
  if (!adresse.hasScheme) return true;
  return adresse.scheme == 'https' &&
      !adresse.hasPort &&
      adresse.userInfo.isEmpty &&
      _kasseneckHosts.contains(adresse.host);
}

/// Traegt die Antwort das Kennzeichen `v3`?
bool _traegtKennzeichen(http.BaseResponse antwort) =>
    (antwort.headers[_versionKopf.toLowerCase()] ?? '').trim().toLowerCase() == _versionWert;

/// Ein POST an `<basis>/<name>` samt Pruefung der Antwort. Liefert die
/// gelesene Antwort nur bei HTTP 200 mit Kennzeichen; sonst wirft er:
///
/// 1. HTTP != 200: [KasseneckHttpError] `server-error` (5xx auf einem
///    Aufruf mit Wirkung mit Ausgang unklar, siehe [outcomeAfterSending]).
///    Einzige Ausnahme ist die 404-Huelle des Rands mit Kennzeichen und Code
///    (`not_found`).
/// 2. HTTP 200 mit HTML ohne Kennzeichen: `route_missing`. Mit Kennzeichen
///    bei einem Aufruf mit Wirkung: unlesbar, Ausgang unklar.
/// 3. Kein Kennzeichen: `dialect_mismatch`, Ausgang unklar.
///
/// In allen drei Faellen bleibt der Rumpf ungelesen (ausser der 404-Huelle).
/// Netzfehler und Zeitlimit werden [KasseneckHttpError] mit
/// [KasseneckHttpError.reasonNetwork] bzw. [KasseneckHttpError.reasonTimeout]; die Frist
/// deckt Senden **und** Lesen des Rumpfs.
///
/// [dryRun] setzt der Transport allein aus [isDryRun] ueber genau die
/// Parameter, die er in [body] schreibt; ein Probelauf bleibt `rejected`.
Future<http.Response> v3Post(
  http.Client client, {
  required String functionName,
  required String basis,
  required String name,
  required Map<String, String> headers,
  required V3Headers kasseneck,
  required String body,
  required Duration timeout,
  bool dryRun = false,
}) async {
  // Laeuft die Frist ab, bricht der Abbruch die Anfrage wirklich ab (auch
  // einen noch nicht vollstaendig gesendeten Rumpf) und schliesst die
  // Verbindung; ohne ihn endete nur das Warten.
  final abbruch = Completer<void>();
  final request = http.AbortableRequest('POST', Uri.parse('$basis/$name'), abortTrigger: abbruch.future);
  request.headers.addAll(_ohneKasseneckKopfzeilen(headers));
  request.headers.addAll(kasseneck.fuer(basis));
  request.body = body;
  // Einmal je Aufruf und fuer alle Wege nach dem Senden gleich: Netz,
  // Zeitlimit, 5xx und HTML mit Kennzeichen.
  final nachDemSenden = outcomeAfterSending(functionName, dryRun: dryRun);

  // Liest gerade die 404-Huelle des Rands? Laeuft dabei die Frist ab, bleibt
  // es wie in npm beim HTTP-Fehler (404, abgelehnt), nicht beim Zeitlimit.
  var liest404 = false;

  Future<http.Response> ablauf() async {
    final http.StreamedResponse antwort;
    try {
      antwort = await client.send(request);
    } on Object catch (e) {
      throw _Netzfehler(e);
    }
    final inhaltstyp = antwort.headers['content-type'];
    if (antwort.statusCode != 200) {
      if (antwort.statusCode == 404 && _traegtKennzeichen(antwort)) {
        liest404 = true;
        final fehler = await _randFehler404(functionName, antwort);
        liest404 = false;
        if (fehler != null) throw fehler;
      }
      throw KasseneckHttpError(functionName, antwort.statusCode, 'server-error',
          outcome: antwort.statusCode >= 500 ? nachDemSenden : ErrorOutcome.rejected);
    }
    if (inhaltstyp != null && RegExp(r'^\s*text/html\b', caseSensitive: false).hasMatch(inhaltstyp)) {
      if (nachDemSenden == ErrorOutcome.unknown && _traegtKennzeichen(antwort)) {
        throw KasseneckHttpError(functionName, 200, 'not-json', outcome: ErrorOutcome.unknown);
      }
      throw KasseneckApiError(functionName, 'Route fehlt: die Antwort ist eine HTML-Seite statt des Backends',
          code: 'route_missing');
    }
    if (!_traegtKennzeichen(antwort)) {
      throw KasseneckApiError(
          functionName, 'Server spricht nicht /v3 (Kennzeichen fehlt); Antwort verworfen',
          code: 'dialect_mismatch');
    }
    try {
      return await http.Response.fromStream(antwort);
    } on Object catch (e) {
      throw _Netzfehler(e);
    }
  }

  try {
    return await ablauf().timeout(timeout, onTimeout: () {
      if (!abbruch.isCompleted) abbruch.complete();
      throw TimeoutException(null, timeout);
    });
  } on TimeoutException catch (e) {
    if (liest404) {
      throw KasseneckHttpError(functionName, 404, 'server-error');
    }
    // Die Anfrage war draussen; das Zeitlimit beendet nur das Warten, nicht
    // die Arbeit des Servers.
    throw KasseneckHttpError(functionName, 0, KasseneckHttpError.reasonTimeout,
        causeType: '${e.runtimeType}', outcome: nachDemSenden, timeout: timeout);
  } on _Netzfehler catch (e) {
    // Nur der Typ, nie die Meldung: die kann Werte des Rumpfs tragen.
    throw KasseneckHttpError(functionName, 0, KasseneckHttpError.reasonNetwork,
        causeType: '${e.ursache.runtimeType}', outcome: nachDemSenden);
  }
}

class _Netzfehler implements Exception {
  _Netzfehler(this.ursache);
  final Object ursache;
}

/// Liest die 404-Huelle des Rands; liefert den fachlichen Fehler nur, wenn
/// es eine Fehlerhuelle mit Code ist.
Future<KasseneckApiError?> _randFehler404(String functionName, http.StreamedResponse antwort) async {
  try {
    final roh = jsonDecode(utf8.decode(await antwort.stream.toBytes()));
    if (roh is! Map || !roh.containsKey('status') || roh['status'] == 'success') return null;
    final fehler = envelopeError(functionName, Map<String, dynamic>.from(roh));
    return fehler.code == null ? null : fehler;
  } on Object {
    return null;
  }
}

/// Die Kasseneck-Kopfzeilen setzt allein der Transport; von aussen gelieferte
/// gleichnamige fallen weg (jede Schreibweise).
Map<String, String> _ohneKasseneckKopfzeilen(Map<String, String> kopfzeilen) {
  final gesperrt = {_versionKopf.toLowerCase(), _clientKopf.toLowerCase()};
  return {
    for (final e in kopfzeilen.entries)
      if (!gesperrt.contains(e.key.toLowerCase())) e.key: e.value,
  };
}

/// Der Rumpf als Text: immer strikt UTF-8 aus den Bytes, gleich welchen
/// Zeichensatz der Inhaltstyp nennt (ein kaputter Inhaltstyp darf nach der
/// Signatur keine rohe Ausnahme werfen, ein falscher keinen Artikelnamen
/// verstuemmeln). Leer -> `empty-body`, kein UTF-8 -> `not-json`; beides bei
/// einem Aufruf mit Wirkung mit Ausgang unklar ([unreadableOutcome]).
String readBodyText(String functionName, http.Response antwort, {bool dryRun = false}) {
  final ausgang = unreadableOutcome(functionName, dryRun: dryRun);
  final String text;
  try {
    text = utf8.decode(antwort.bodyBytes);
  } on FormatException {
    throw KasseneckHttpError(functionName, antwort.statusCode, 'not-json', outcome: ausgang);
  }
  if (text.trim().isEmpty) {
    throw KasseneckHttpError(functionName, antwort.statusCode, 'empty-body', outcome: ausgang);
  }
  return text;
}

/// Die Huelle `{status, message, data, code}` einer gelesenen Antwort; wirft
/// [KasseneckHttpError] `empty-body`, `not-json` bzw. `missing-status`, bei
/// einem Aufruf mit Wirkung mit Ausgang unklar ([unreadableOutcome]).
Map<String, dynamic> readEnvelope(String functionName, http.Response antwort, {bool dryRun = false}) {
  final ausgang = unreadableOutcome(functionName, dryRun: dryRun);
  final text = readBodyText(functionName, antwort, dryRun: dryRun);
  final Object? roh;
  try {
    roh = jsonDecode(text);
  } on FormatException {
    // Der Rumpf selbst bleibt draussen: er gehoert nicht ins Protokoll.
    throw KasseneckHttpError(functionName, antwort.statusCode, 'not-json', outcome: ausgang);
  }
  if (roh is! Map || !roh.containsKey('status')) {
    throw KasseneckHttpError(functionName, antwort.statusCode, 'missing-status', outcome: ausgang);
  }
  return Map<String, dynamic>.from(roh);
}

/// Das `data`-Objekt einer Erfolgshuelle: fehlend ist leer, alles andere als
/// ein Objekt ist kaputt (`data-not-object`).
Map<String, dynamic> envelopeData(String functionName, Map<String, dynamic> huelle, int statusCode,
    {bool dryRun = false}) {
  final daten = huelle['data'];
  if (daten == null) return <String, dynamic>{};
  if (daten is! Map) {
    throw KasseneckHttpError(functionName, statusCode, 'data-not-object',
        outcome: unreadableOutcome(functionName, dryRun: dryRun));
  }
  return Map<String, dynamic>.from(daten);
}

/// Der fachliche Fehler einer Huelle: Code neben `message`, sonst `data.code`;
/// `data` als Details (dort steht etwa `handled`).
KasseneckApiError envelopeError(String functionName, Map<String, dynamic> huelle, {String? fallback}) {
  final meldung = huelle['message'];
  final daten = huelle['data'];
  final datenCode = daten is Map && daten['code'] is String && (daten['code'] as String).isNotEmpty
      ? daten['code'] as String
      : null;
  return KasseneckApiError(
    functionName,
    meldung is String && meldung.isNotEmpty ? meldung : (fallback ?? 'Der Aufruf ist fehlgeschlagen.'),
    code: errorCodeFrom(huelle) ?? datenCode,
    details: daten is Map ? Map<String, dynamic>.from(daten) : const {},
  );
}

/// `%PDF` am Anfang: die Kennung jeder PDF-Datei, die das Backend erzeugt
/// (pdf-lib). Zwilling von `istPdf` im npm-Paket.
bool startsWithPdf(List<int> bytes) =>
    bytes.length >= 4 && bytes[0] == 0x25 && bytes[1] == 0x50 && bytes[2] == 0x44 && bytes[3] == 0x46;

/// Die Bytes einer Binaerantwort (PDF), der eine Weg fuer Berichte und
/// Rechnungs-PDF; Zwilling von `pdfAuswerten` im npm-Paket.
///
/// Das Backend lehnt auch hier mit HTTP 200 und seiner JSON-Huelle ab
/// (`getCashregisterReport` im laufenden Monat: `period_not_closed`). Bis
/// 11.8.0 reichte der Geraete-Client diese Bytes als Bericht durch, und der
/// Betrachter oeffnete die Fehlermeldung. Entschieden wird an den ersten
/// Bytes, nicht am Inhaltstyp: den kann ein Proxy verlieren oder falsch
/// setzen, `%PDF` steht in jeder Datei. Alles andere ist ein Fehler mit
/// denselben Gruenden wie auf dem JSON-Weg ([readEnvelope], [envelopeError]);
/// eine Erfolgshuelle ohne Datei traegt nicht, was der Aufruf zusagt.
Uint8List readPdfBody(String functionName, http.Response antwort) {
  final bytes = antwort.bodyBytes;
  if (startsWithPdf(bytes)) return bytes;
  final huelle = readEnvelope(functionName, antwort);
  if (huelle['status'] == 'success') {
    throw KasseneckValidationError(functionName, 'Antwort ist ein Erfolgsrumpf statt eines PDF', 'response');
  }
  throw envelopeError(functionName, huelle);
}
