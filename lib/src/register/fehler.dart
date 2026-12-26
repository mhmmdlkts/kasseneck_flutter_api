/// Die Fehler der Kassen-Aufrufe — geteilt von Kopplung, Sitzung und allem,
/// was danach ueber den [RegisterTransport] laeuft, sowie vom Einlesen eines
/// Belegs (der auf beiden Wegen dasselbe Modell fuellt).
///
/// Sie stehen in einer eigenen Datei, weil sonst jede neue Aufrufgruppe
/// entweder `pairing.dart` importieren muesste (obwohl sie mit Kopplung nichts
/// zu tun hat) oder sich eigene Fehler ausdaechte — und die Kasse dann zwei
/// Arten haette, dieselbe abgelaufene Sitzung zu melden.
library;

/// Der Aufrufer hat etwas nicht mitgegeben, oder die Antwort trug nicht, was
/// der Aufruf zusagt. Die Meldung nennt immer nur das **Feld**, nie seinen
/// Wert — sonst stuende ein Geraetegeheimnis im Protokoll.
class KasseneckValidationError implements Exception {
  const KasseneckValidationError(this.functionName, this.reason, this.kind, {this.receiptId});

  final String functionName;
  final String reason;

  /// `request` = der Aufruf war unvollstaendig, `response` = die Antwort.
  final String kind;

  /// Die Belegkennung, **sofern** der Vorgang schon einen Beleg erzeugt hatte
  /// und die Antwort ihn mitbrachte.
  ///
  /// Betrifft die veraendernden Aufrufe: bei `cancelReceipt` ist der gesetzlich
  /// vorgeschriebene Storno-Beleg zu diesem Zeitpunkt bereits signiert und in
  /// der Kette. Ohne die Kennung bliebe dem Aufrufer nichts zum Nachholen —
  /// derselbe Faden wie in [KasseneckReceiptFormatError].
  final String? receiptId;

  @override
  String toString() => 'KasseneckValidationError($functionName, $kind): $reason'
      '${receiptId == null ? '' : ' [receiptId: $receiptId]'}';
}

/// Ausgang eines gescheiterten Aufrufs. [rejected]: nichts geschehen.
/// [unknown]: der Vorgang kann ausgefuehrt sein (ein Beleg signiert, ein
/// Storno gebucht, Ware gebucht, eine Rechnung ausgestellt); **nie blind
/// wiederholen**. Belege, Stornos und Zahlungen nachlesen; ein Aufruf mit
/// `idempotencyKey` nur mit **demselben** Schluessel erneut senden (wirkt
/// genau einmal, ein neuer buchte doppelt); ohne Schluessel erst nachlesen.
enum ErrorOutcome { unknown, rejected }

/// Codes, deren Ausgang unklar ist. `response_translation_failed` nur, wenn
/// der Rand nicht ausdruecklich `handled: false` meldet (Handler lief und
/// lehnte ab); `handled: true` oder `null` heisst ausgefuehrt bzw. unbekannt.
const Set<String> _ausgangUnklarCodes = {
  'dialect_mismatch',
  'receipt_outcome_unknown',
  'cancellation_outcome_unknown',
  'response_unreadable',
};

/// Die Geldwege: `hobexPayApi` belastet eine Karte, `hobexRefundApi`
/// erstattet, `stripeCaptureIntent` zieht eine vorgemerkte Zahlung ein.
const Set<String> _geldwege = {'hobexPayApi', 'hobexRefundApi', 'stripeCaptureIntent'};

/// Codes, bei denen ein Geldweg sicher abgelehnt ist: sie entstehen, bevor
/// das Backend den Zahlungsanbieter anspricht.
///
/// * Anmeldung und Pruefung in `checkRequest`, die vor jeder Zeile des
///   Handlers laufen (`errorCodes.auth` im Vertrag, soweit sie einen
///   `api_key`-Aufruf mit Kassen-Token treffen): `method_not_allowed`,
///   `validation` (Pflichtfeld fehlt oder falscher Typ), die
///   Kassen-Token-Codes, `account_not_found`, `live_not_enabled`,
///   `unauthorized`, `mfa_required`, `user_verification_failed`,
///   `admin_required`, `api_not_approved`, `app_check_missing`,
///   `app_check_invalid`, `password_change_required` sowie die Codes der Kassen-Benutzer und ihrer Sitzung.
/// * Der `/v3`-Rand vor dem Handler (`errorCodes.edge`): `not_found`
///   (unbekannter Endpunkt) und `internal_translation_error` (die Anfrage
///   liess sich nicht uebersetzen, es wurde nichts ausgefuehrt).
/// * `module_inactive` und `not_permitted`: das Modul- bzw. Rechte-Tor steht
///   ebenfalls vor dem Anbieter.
/// * `route_missing`: vergibt das Paket selbst, keine Function sah den Aufruf.
///
/// Alles andere, auch eine Fehlerhuelle ganz ohne Code, gilt hier als
/// Ausgang unklar: der Sammelfang des Backends (`Error hobex details`,
/// `Fehler beim Capturing`) antwortet ohne Code auch dann, wenn der Anbieter
/// die Belastung oder Erstattung schon angenommen hat.
const Set<String> paymentCallRejectedCodes = {
  'method_not_allowed',
  'validation',
  'cashregister_token_missing',
  'cashregister_token_invalid',
  'cashregister_not_found',
  'account_not_found',
  'live_not_enabled',
  'unauthorized',
  // Pflichtwechsel des Passworts offen (seit 10.8, Vertrag npm 1.9.0): vor dem Handler abgewiesen.
  'password_change_required',
  // Bestaetigung in der Kasseneck-App offen (seit 11.2, Vertrag npm 1.11.0): vor dem Handler abgewiesen.
  'second_factor_required',
  'action_confirmation_required',
  'terms_acceptance_required',
  'mfa_required',
  'user_verification_failed',
  'admin_required',
  'api_not_approved',
  // Admin-App ohne bzw. mit ungueltigem App Check (seit 10.7, Vertrag npm 1.8.0):
  // vor dem Handler abgewiesen. Kein Aufruf dieses Pakets bekommt sie heute.
  'app_check_missing',
  'app_check_invalid',
  'register_user_not_allowed',
  'register_user_no_business',
  'register_user_not_found',
  'user_disabled',
  'session_expired',
  'cashregister_not_assigned',
  'session_other_cashregister',
  'not_found',
  'internal_translation_error',
  'module_inactive',
  'not_permitted',
  'route_missing',
};

/// Kartenleser (SumUp Solo): Start und Rueckbuchung. Ihre Handler antworten
/// bei jeder unerwarteten Ausnahme mit `server_error`, auch NACH dem
/// Anbieteraufruf (Start: der Uebergang nach dem Checkout; Rueckbuchung: nach
/// dem Erstatten). Darum gilt dort `server_error` und eine Huelle ohne Code
/// als Ausgang unklar; jeder andere Code bleibt abgelehnt
/// (`card_reader_busy`, `card_reader_choice_needed` usw. entstehen vor dem
/// Anbieteraufruf). Bei unklarem Ausgang fragt die Kasse
/// `getCardReaderPayment` bzw. `getCardReaderRefund` mit DERSELBEN Kennung,
/// nie mit einer neuen. Bewusst nicht in [_geldwege]: dort gilt „alles
/// ausserhalb der Ablehnliste ist unklar“, das ordnete `card_reader_busy`
/// falsch ein. Zwilling von `KARTENLESER_UNKLAR_BEI_SERVERFEHLER` (npm 1.43.0).
const Set<String> _kartenleserUnklarBeiServerfehler = {'startCardReaderPayment', 'refundCardReaderPayment'};

/// Warenkorb parken: `server_error` kann nach dem Speichern kommen. Hielte die
/// Kasse das fuer abgelehnt, laege derselbe Verkauf im Korb und geparkt. Noch
/// einmal senden ist sicher (gleicher `idempotencyKey` bzw. gleiche `cartId`).
/// Zwilling von `PARKEN_UNKLAR_BEI_SERVERFEHLER` (npm 1.60.0).
const Set<String> _parkenUnklarBeiServerfehler = {'parkCart', 'fetchParkedCart', 'completeParkedCart', 'discardParkedCart'};

/// Bestellungen der Lieferplattformen: `server_error` kann nach dem Speichern
/// der Entscheidung kommen. Noch einmal senden ist sicher (gleicher
/// `idempotencyKey`), es zaehlt nur einmal. Zwilling von
/// `BESTELLUNG_UNKLAR_BEI_SERVERFEHLER` (npm 1.61.0).
const Set<String> _bestellungUnklarBeiServerfehler = {'decidePlatformOrder', 'advancePlatformOrder', 'claimPlatformOrderSlip'};

const Set<String> _unklarBeiServerfehler = {
  ..._kartenleserUnklarBeiServerfehler,
  ..._parkenUnklarBeiServerfehler,
  ..._bestellungUnklarBeiServerfehler,
};

ErrorOutcome _ausgangAusCode(String functionName, String? code, Map<String, dynamic> details) {
  if (_geldwege.contains(functionName.split('/').first)) {
    return code != null && paymentCallRejectedCodes.contains(code) ? ErrorOutcome.rejected : ErrorOutcome.unknown;
  }
  if (_unklarBeiServerfehler.contains(functionName) && (code == null || code == 'server_error')) {
    return ErrorOutcome.unknown;
  }
  if (code == null) return ErrorOutcome.rejected;
  if (_ausgangUnklarCodes.contains(code)) return ErrorOutcome.unknown;
  if (code == 'response_translation_failed' && details['handled'] != false) return ErrorOutcome.unknown;
  return ErrorOutcome.rejected;
}

/// Codes, die das Paket selbst vergibt, nicht der Server: `route_missing`
/// (HTML statt Backend, der Aufruf kam nie an) und `response_unreadable`
/// (ein signierender Aufruf meldete Erfolg, die Antwort ist aber unlesbar).
/// `dialect_mismatch` vergibt das Paket ebenfalls, der Code gehoert aber zum
/// Rand des Servers.
const Set<String> clientErrorCodes = {'route_missing', 'response_unreadable'};

/// Ist der Ausgang dieses Fehlers unklar? Dann den Aufruf **nicht blind
/// wiederholen**: Belege, Stornos und Zahlungen nachlesen; einen Aufruf mit
/// `idempotencyKey` nur mit **demselben** Schluessel erneut senden; ohne
/// Schluessel erst nachlesen (siehe [ErrorOutcome]). Gilt fuer jede
/// Fehlerart; nur [KasseneckApiError] und [KasseneckHttpError] koennen unklar
/// sein.
bool isOutcomeUnknown(Object? error) =>
    (error is KasseneckApiError && error.outcome == ErrorOutcome.unknown) ||
    (error is KasseneckHttpError && error.outcome == ErrorOutcome.unknown);

/// Fachlicher Fehler des Backends (PIN falsch, Kasse belegt, Geraet gesperrt …).
///
/// Das Paket vergibt selbst zwei Codes: `route_missing` (HTTP 200 mit einer
/// HTML-Seite, die Auffangregel des Hostings hat geantwortet, keine Function
/// sah den Aufruf) und `dialect_mismatch` (die Antwort traegt das
/// `/v3`-Kennzeichen nicht; ein Rand ohne `/v3` hat geantwortet, Ausgang
/// unklar). Entscheidend ist [outcome].
class KasseneckApiError implements Exception {
  const KasseneckApiError(this.functionName, this.message, {this.code, this.details = const {}});

  final String functionName;
  final String message;

  /// Stabiler Fehlercode des Backends (`code` aus der Antworthuelle), wenn der
  /// Endpunkt einen legt – heute `cancelReceipt` (siehe `cancellationErrorCodes`).
  /// **Daran entscheiden, nie an [message]:** der Text darf sich aendern, der
  /// Code nicht. Null bei Endpunkten ohne Codes und bei Auth-/Parameterfehlern.
  final String? code;

  /// Die uebrige Nutzlast der Fehlerantwort (`data`), immer ein Objekt: etwa
  /// `errors` bei `validation`, `missing` bei `invoice_setup_incomplete` oder
  /// `remainingCents` bei `credit_exceeds_invoice` (Rechnungs-API). Zwilling
  /// von `KasseneckApiError.details` im JS-Paket.
  final Map<String, dynamic> details;

  /// [ErrorOutcome.unknown] bei `dialect_mismatch`, `receipt_outcome_unknown`,
  /// `cancellation_outcome_unknown`, `response_unreadable` und
  /// `response_translation_failed` (ausser mit `details.handled == false`);
  /// sonst [ErrorOutcome.rejected]. Die Geldwege (`hobexPay`, `hobexRefund`,
  /// `stripeCaptureIntent`) sind umgekehrt: dort ist nur ein Code aus
  /// `paymentCallRejectedCodes` rejected, jeder andere und eine Huelle ohne
  /// Code unknown. Bei `startCardReaderPayment` und `refundCardReaderPayment`
  /// ist `server_error` (und eine Huelle ohne Code) unknown, jeder andere Code
  /// rejected. Bei unknown nie wiederholen, nachlesen.
  ErrorOutcome get outcome => _ausgangAusCode(functionName, code, details);

  @override
  String toString() => 'KasseneckApiError($functionName): $message${code == null ? '' : ' [$code]'}';
}

/// Der `code` einer Antworthuelle — nur ein nicht leerer Text zaehlt, alles
/// andere waere ein geratener Vertrag.
String? errorCodeFrom(Map<dynamic, dynamic> envelope) {
  final code = envelope['code'];
  return code is String && code.isNotEmpty ? code : null;
}

/// Ein Beleg kam an, liess sich aber nicht lesen — ein Pflichtfeld fehlt oder
/// hat den falschen Typ.
///
/// **Der Beleg existiert an dieser Stelle bereits.** Er ist signiert, steht in
/// der Signaturkette und im DEP; unbrauchbar ist nur die Antwort darueber. Ein
/// roher `TypeError` waere hier der schlimmste Fall: fuer den Aufrufer nicht von
/// „Verkauf fehlgeschlagen" zu unterscheiden, und mit der verworfenen Antwort
/// ginge die [receiptId] verloren — dann bliebe nichts, womit sich der Beleg
/// nachholen liesse, und der naheliegende zweite Versuch waere ein zweiter
/// Umsatz in der Signaturkette.
///
/// Deshalb traegt dieser Fehler die Kennung mit, sooft sie in der Antwort
/// stand. Sie ist der Faden zum Beleg: `KasseneckApi.getReceipt(receiptId)`
/// bzw. `RegisterReceiptClient.get(receiptId)` holt ihn nach.
class KasseneckReceiptFormatError implements Exception {
  const KasseneckReceiptFormatError(this.field, {this.receiptId, this.causeType});

  /// Das Feld, das fehlt oder den falschen Typ hat — nie sein Wert.
  final String field;

  /// Die Belegkennung, **sofern** sie in der Antwort stand. `null` heisst: der
  /// Beleg ist von hier aus nicht mehr auffindbar.
  final String? receiptId;

  /// Die **Art** der zugrunde liegenden Ausnahme (`TypeError`,
  /// `FormatException` …), wenn das Einlesen an einer anderen Stelle scheiterte.
  ///
  /// Nur der Typname, nie die Meldung: eine `FormatException` traegt ihre
  /// Eingabe im Text, und Antwortinhalte gehoeren nicht ins Protokoll — dieselbe
  /// Regel, die [KasseneckHttpError] befolgt.
  final String? causeType;

  @override
  String toString() => 'KasseneckReceiptFormatError('
      '${receiptId ?? 'ohne receiptId'}): '
      'Feld "$field" fehlt oder hat den falschen Typ'
      '${causeType == null ? '' : ' ($causeType)'}';
}

/// Die Antwort war keine brauchbare Huelle `{status, data}` oder der HTTP-Weg
/// scheiterte. Traegt bewusst **nichts** aus dem Rumpf: dort koennten Werte
/// stehen, die wir gerade nicht ins Protokoll lassen wollen.
class KasseneckHttpError implements Exception {
  const KasseneckHttpError(this.functionName, this.statusCode, this.reason,
      {this.causeType, this.outcome = ErrorOutcome.rejected, this.timeout});

  /// Die Frist ist abgelaufen. Die Anfrage war **draussen**; der Zeitablauf
  /// beendet nur das Warten, nicht die Arbeit des Servers. Ueber einem
  /// veraendernden Aufruf heisst das: der Beleg kann laengst signiert und in der
  /// Kette sein.
  static const String reasonTimeout = 'timeout';

  /// Der Transport ist gescheitert — Verbindung nicht zustande gekommen,
  /// abgebrochen, DNS, TLS.
  ///
  /// **Das ist keine Aussage, dass nichts passiert ist.** `package:http`
  /// trennt „Verbindung wurde nie hergestellt" nicht von „Verbindung riss,
  /// nachdem die Anfrage draussen war" — beides kommt als `ClientException`
  /// bzw. `SocketException` an. Wer daraus „der Beleg existiert sicher nicht"
  /// liest, macht denselben Fehler wie am 24.08. am Terminal: aus Nichtwissen
  /// eine Behauptung. Fuer einen veraendernden Aufruf gilt deshalb auch hier:
  /// nachsehen, nicht wiederholen.
  static const String reasonNetwork = 'network';

  final String functionName;
  final int statusCode;

  /// Warum es scheiterte: [reasonTimeout], [reasonNetwork], `'server-error'` (HTTP
  /// nicht 200), `'empty-body'`, `'not-json'`, `'missing-status'`,
  /// `'data-not-object'`.
  ///
  /// Die Unterscheidung [reasonTimeout] gegen [reasonNetwork] wird **erhalten**, nicht
  /// verworfen: sie ist die einzige Handhabe, die der Aufrufer hat. Welche
  /// Folge er daraus zieht, entscheidet er — dieses Paket entscheidet sie
  /// nicht fuer ihn, weil keiner der beiden Faelle beweist, dass nichts
  /// passiert ist (siehe [reasonNetwork]).
  final String reason;

  /// Die **Art** der zugrunde liegenden Ausnahme (`TimeoutException`,
  /// `SocketException`, `ClientException` …), sofern es eine gab.
  ///
  /// Nur der Typname, nie die Meldung — die kann Werte aus dem Rumpf tragen.
  /// Nach dem 24.08. war fehlendes Protokoll ausdruecklich das Problem; ein
  /// restlos verworfener Ursprungsfehler laesst sich hinterher nicht mehr
  /// rekonstruieren.
  final String? causeType;

  /// [ErrorOutcome.unknown] auf einem Aufruf mit Wirkung (signieren, Geld
  /// bewegen, buchen, ausstellen, anlegen, aendern, loeschen, senden; die
  /// Liste `unknownOutcomeCalls` in `lib/src/v3.dart`), wenn die Anfrage
  /// unterwegs war: Netzfehler oder Zeitlimit nach dem Senden, HTTP 5xx, oder
  /// eine unlesbare Antwort mit HTTP 200 und `/v3`-Kennzeichen (leer, kein
  /// JSON, ohne Statusfeld, HTML). Sonst [ErrorOutcome.rejected], auch 4xx,
  /// Lesen und Probelauf (siehe [ErrorOutcome]).
  final ErrorOutcome outcome;

  /// Die abgelaufene Frist, wenn [reason] [reasonTimeout] ist.
  final Duration? timeout;

  @override
  String toString() => 'KasseneckHttpError($functionName): HTTP $statusCode ($reason)'
      '${causeType == null ? '' : ' [$causeType]'}'
      '${outcome == ErrorOutcome.unknown ? ' [Ausgang unklar]' : ''}';
}

/// TLS- und Zertifikatsausnahmen (Typname, `causeType`).
const Set<String> _tlsUrsachen = {'HandshakeException', 'TlsException', 'CertificateException'};

/// Codes des Rands (`errorCodes.edge` ohne `validation`) und `route_missing`
/// (HTML statt Backend): die Anfrage blieb vor dem Handler.
const Set<String> _randCodes = {'not_found', 'internal_translation_error', 'dialect_mismatch', 'response_translation_failed', 'route_missing'};

/// Klasse eines gescheiterten Aufrufs fuer das Verbindungsprotokoll der Kasse
/// (`reportRegisterConnectionLog`, Feld `errorClass`); Zwilling von
/// `connectionErrorClass` im npm-Paket. Liest nur Art, Grund und Code des
/// Fehlers, nie Meldungstexte.
///
/// - [KasseneckHttpError] mit Grund [KasseneckHttpError.reasonTimeout] →
///   `timeout`; mit [KasseneckHttpError.reasonNetwork] und TLS-Ursache
///   (`HandshakeException`, `TlsException`, `CertificateException`) → `tls`,
///   sonst `no_connection`; jeder andere Grund → `http_<Status>`.
/// - [KasseneckApiError] mit einem Code des Rands → `edge`.
/// - alles andere → `other`.
///
/// Anders als im npm-Paket gibt es hier kein `dns` (eine fehlgeschlagene
/// Namensaufloesung ist wie jede andere eine `SocketException`, und die
/// Meldung wird nie gelesen) und kein `token` (wirft der Token-Geber, kommt
/// seine eigene Ausnahme durch; die Kasse ordnet sie selbst ein).
String connectionErrorClass(Object error) {
  if (error is KasseneckHttpError) {
    if (error.reason == KasseneckHttpError.reasonTimeout) return 'timeout';
    if (error.reason == KasseneckHttpError.reasonNetwork) {
      return _tlsUrsachen.contains(error.causeType) ? 'tls' : 'no_connection';
    }
    return 'http_${error.statusCode}';
  }
  if (error is KasseneckApiError && _randCodes.contains(error.code)) return 'edge';
  return 'other';
}

/// Liest die Erfolgsantwort eines **wirkenden** Aufrufs (Beleg, Storno,
/// Kartenbelastung). Scheitert das Lesen (fehlender Beleg, fehlender Bezug,
/// unbrauchbares Feld oder ein Laufzeitfehler beim Umwandeln), hat der Server
/// trotzdem Erfolg gemeldet: der Beleg ist signiert und im DEP, die Karte
/// belastet. Das darf nie als gewoehnlicher Fehler enden, sonst kassiert die
/// Kasse ein zweites Mal. Darum wird daraus [KasseneckApiError] mit Code
/// `response_unreadable` und Ausgang unklar (Zwilling von `signiertGelesen`
/// im npm-Paket).
///
/// Der Grund stammt vom Paket; aus der Antwort wird nichts uebernommen ausser
/// der Kennung des Belegs, soweit [receiptId] sie findet: `details.receiptId`
/// ist der Faden zum Beleg (`getReceipt`), `details.field` das Feld, an dem
/// das Lesen scheiterte.
T readSignedResponse<T>(String functionName, T Function() read, {String? Function()? receiptId}) {
  try {
    return read();
  } on KasseneckApiError {
    rethrow;
  } catch (ursache) {
    String? id;
    try {
      id = receiptId?.call();
    } catch (_) {
      id = null;
    }
    final (String grund, String? feld) = switch (ursache) {
      KasseneckValidationError(:final reason) => (reason, null),
      KasseneckReceiptFormatError(:final field) => ('Feld "$field" fehlt oder hat den falschen Typ', field),
      KasseneckHttpError(:final reason) => (reason, null),
      _ => ('Antwort nicht lesbar', null),
    };
    if (ursache is KasseneckReceiptFormatError) id ??= ursache.receiptId;
    if (ursache is KasseneckValidationError) id ??= ursache.receiptId;
    throw KasseneckApiError(
      functionName,
      'Erfolg gemeldet, Antwort aber unlesbar ($grund). Der Vorgang kann ausgefuehrt sein: '
      'nicht wiederholen, sondern nachlesen.',
      code: 'response_unreadable',
      details: {'receiptId': ?id, 'field': ?feld},
    );
  }
}
