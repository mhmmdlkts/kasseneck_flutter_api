/// Der gemeinsame Weg aller Aufrufe der **laufenden** Sitzung — der Zwilling
/// von `registerUserAuth` + `createTransport` im JS-Paket.
///
/// Anders als Kopplung und Anmeldung haben diese Aufrufe eine Identität: das
/// Firebase-ID-Token als Bearer, die laufende Sitzung als Kopfzeile
/// `register-session`, die Kasse als Parameter. Welche Sitzung gemeint ist,
/// steht also im Ausweis und nicht in der Nutzlast.
///
/// **Token und Sitzung werden bei jedem Aufruf frisch erfragt.** ID-Tokens
/// laufen nach einer Stunde ab, die Kassen-Sitzung lebt sogar nur 90 Sekunden;
/// ein einmal gemerkter Wert wäre bald tot.
///
/// **Nichts wird wiederholt.** Es gibt hier bewusst keine Wiederholung nach
/// Netzfehlern: ein Beleg ist nicht folgenlos wiederholbar, und ein zweiter
/// Versuch wäre ein zweiter Umsatz, den nur noch ein Storno aufhebt. Wer für
/// einen unschädlichen Aufruf eine Wiederholung will, baut sie über sich, nicht
/// hier drin.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../v3.dart';
import 'fehler.dart';

/// Basis-Adresse der Kassen-Aufrufe (Kassenweg, Kanal `app`).
///
/// **Nicht** die oeffentliche Basis: die Kassen-Aufrufe liegen hinter den
/// Hosting-Umschreibungen der Browser-Kasse; die App spricht dieselbe Adresse
/// an wie sie. Alle Aufrufe des Kassenwegs (`calls.pos` im Vertrag) laufen
/// mit der Kassen-Anmeldung hierhin.
const String kRegisterBaseUrl = kPosBaseUrl;

String ohneSchraegstrich(String url) => url.replaceAll(RegExp(r'/+$'), '');

class RegisterTransport {
  /// [baseUrl] muss auf `/v3` enden (die Web-Kasse: `/api/v3`), sonst wirft
  /// schon das Anlegen. [clientHeader] nennt die App in der Zaehlung des
  /// Backends (`kasse-app/<version+build>`), Vorgabe `kasseneck_api/<version>`.
  /// [omitKasseneckHeaders] laesst die beiden Kasseneck-Kopfzeilen weg; die
  /// Pruefung der Antwort bleibt.
  ///
  /// [httpClient] darf kein `RetryClient` (oder anderer wiederholender
  /// Client) sein: ein zweites stilles Senden waere ein zweiter Beleg.
  RegisterTransport({
    required this.idToken,
    required this.sessionId,
    required this.cashregisterId,
    String? baseUrl,
    http.Client? httpClient,
    Duration? timeout,
    String? clientHeader,
    bool omitKasseneckHeaders = false,
  })  : baseUrl = v3BaseUrl('RegisterTransport', baseUrl, kRegisterBaseUrl),
        _kopf = V3Headers('RegisterTransport', clientHeader: clientHeader, omit: omitKasseneckHeaders),
        _http = httpClient ?? http.Client(),
        _timeout = timeout ?? const Duration(seconds: 30);

  /// Liefert ein gültiges Firebase-ID-Token (darf erneuern).
  final Future<String?> Function() idToken;

  /// Liefert die laufende Sitzung.
  final Future<String?> Function() sessionId;

  /// Kasse, an der die Sitzung läuft.
  final String cashregisterId;

  final String baseUrl;
  final V3Headers _kopf;
  final http.Client _http;
  final Duration _timeout;

  /// Einen Endpunkt rufen. [params] kommt zur Kasse dazu; `null`-Werte fallen
  /// weg, damit das Backend „nicht gesetzt" nicht als ausdrückliche Angabe
  /// missversteht.
  ///
  /// [timeout] überschreibt die Vorgabe für diesen einen Aufruf – der Abschluss
  /// eines Belegs darf länger warten als eine Belegliste.
  ///
  /// Fehler tragen `outcome`: bei [ErrorOutcome.unknown] nie wiederholen,
  /// sondern nachlesen (siehe `v3Post`).
  Future<Map<String, dynamic>> call(
    String name, {
    Map<String, dynamic> params = const {},
    Duration? timeout,
  }) async {
    final antwort = await callRaw(name, params: params, timeout: timeout);
    // Fehlendes `data` ist erlaubt — nicht jeder Aufruf hat eine Nutzlast.
    // Ein `data`, das da ist und **kein Objekt** ist (Array, Zahl, Text), ist
    // dagegen kaputt und darf nicht als leeres Objekt durchgehen: aus dem
    // wurde weiter oben ein voller Standardsatz Einstellungen, und der
    // Bildschirm meldete „der Betrieb hat nichts eingestellt". Dieselbe
    // Grenze wie bei den Listen: leer ist etwas anderes als kaputt.
    return envelopeData(name, kassenErfolgsHuelle(name, antwort), antwort.statusCode);
  }

  /// Wie [call], liefert aber die Antwort selbst statt der gelesenen Huelle:
  /// fuer Aufrufe, die eine Datei **oder** eine Huelle senden
  /// (`getDepExportFile`). Gleiche Anmeldung, gleiche Pruefungen vor dem
  /// Senden, gleiche Pruefung des Kopfs (HTTP 200, Kennzeichen `v3`, keine
  /// HTML-Seite; siehe `v3Post`); den Rumpf liest der Aufrufer. Eine
  /// Fehlerhuelle mit HTTP 200 wirft hier **nicht**.
  Future<http.Response> callRaw(
    String name, {
    Map<String, dynamic> params = const {},
    Duration? timeout,
  }) async {
    // Beides frisch — siehe Klassenkommentar.
    final token = await idToken();
    final sitzung = await sessionId();
    if (token == null || token.isEmpty) {
      throw KasseneckValidationError(name, 'idToken lieferte kein Token', 'request');
    }
    if (sitzung == null || sitzung.isEmpty) {
      throw KasseneckValidationError(name, 'sessionId lieferte keine Sitzung', 'request');
    }

    final nutzlast = <String, dynamic>{'cashregisterId': cashregisterId};
    params.forEach((schluessel, wert) {
      if (identical(wert, nullAmDraht)) {
        nutzlast[schluessel] = null;
      } else if (wert != null) {
        nutzlast[schluessel] = wert;
      }
    });

    // Ausserhalb des Sendens: ein nicht serialisierbarer Parameter ist ein
    // Programmierfehler und keine Netzstoerung. Sonst haette ihn der
    // Sammelfang als `network` gemeldet — ein Fehler, der nie am Netz lag,
    // saehe aus wie einer, nach dem ein Beleg entstanden sein koennte.
    final String rumpf = jsonEncode({'params': nutzlast});

    // Zeitlimit getrennt vom Netzfehler: die Anfrage war draussen, ueber
    // `createReceipt` kann der Beleg laengst signiert sein. Nur der Typ der
    // Ursache, nie die Meldung: die kann eine Adresse tragen.
    return v3Post(
      _http,
      functionName: name,
      basis: baseUrl,
      name: name,
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
        'register-session': sitzung,
      },
      kasseneck: _kopf,
      body: rumpf,
      timeout: timeout ?? _timeout,
    );
  }
}

/// Ein ausdrueckliches `null` als Wert in `params`: geht als JSON-`null`
/// hinaus, waehrend ein gewoehnliches `null` wie bisher wegfaellt. Gebraucht
/// von `setDeviceCardReader` (`readerId: null` heisst „automatisch“, ein
/// fehlendes Feld waere am Server ein Eingabefehler).
///
/// Bewusst ein Wert in `params` und kein eigener Parameter von `call`: die
/// Kassen-App legt Huellen um den Transport (`implements RegisterTransport`
/// mit `call({params, timeout})`), und ein neuer Parameter haette sie nicht
/// mehr uebersetzen lassen bzw. waere beim Weiterreichen still verloren
/// gegangen. Ein Wert in `params` reist unveraendert hindurch. Paketintern:
/// der Barrel zeigt aus dieser Datei nur [RegisterTransport].
const Object nullAmDraht = _NullAmDraht();

final class _NullAmDraht {
  const _NullAmDraht();

  @override
  String toString() => 'null (ausdruecklich)';
}

/// Die Erfolgshuelle einer Antwort von [RegisterTransport.callRaw]; eine
/// Fehlerhuelle wirft mit Code und Details (`envelopeError`). Paketintern:
/// der Barrel zeigt aus dieser Datei nur [RegisterTransport].
Map<String, dynamic> kassenErfolgsHuelle(String name, http.Response antwort) {
  final huelle = readEnvelope(name, antwort);
  if (huelle['status'] == 'success') return huelle;
  throw envelopeError(name, huelle);
}

/// Wie [RegisterTransport.call], aber ein Erfolg ohne `data` (oder mit
/// `data: null`) ist ein Antwortfehler (`KasseneckValidationError`,
/// `response`, „Antwort ist leer“) statt eines leeren Objekts: fuer Aufrufe,
/// deren Erfolg ohne Nutzlast nichts bedeutet (Kartenleser: Einrichtung und
/// Zuweisung, wie `objekt(...) ?? throw` im npm-Paket). Sonst saehe die Kasse
/// ein nicht verbundenes Konto bzw. „automatisch“, obwohl der Server etwas
/// anderes zugewiesen haben kann. Ueber [RegisterTransport.callRaw], weil
/// `call` ein fehlendes `data` als leeres Objekt liefert; Kopf und Huelle
/// prueft es wie `call`, und Huellen der App reichen es weiter. Paketintern.
Future<Map<String, dynamic>> rufeMitDaten(RegisterTransport transport, String name, Map<String, dynamic> params) async {
  final antwort = await transport.callRaw(name, params: params);
  final huelle = kassenErfolgsHuelle(name, antwort);
  if (huelle['data'] == null) {
    throw KasseneckValidationError(name, 'Antwort ist leer (data fehlt)', 'response');
  }
  return envelopeData(name, huelle, antwort.statusCode);
}

/// Der HTTP-Client des Transports fuer Wege ohne Anmeldung (Lese-Link einer
/// DEP-Datei): derselbe Client, also auch dieselbe Attrappe im Test.
/// Paketintern wie [kassenErfolgsHuelle].
http.Client kassenHttpClient(RegisterTransport transport) => transport._http;

/// Ein Aufruf ohne jede Anmeldung, nur `{params: …}` im Rumpf: der Ausweis
/// (Kopplungs-Code oder Geraetegeheimnis) steht in den Parametern. Gemeinsam
/// fuer `RegisterClient` und die Taxi-App. Paketintern.
Future<Map<String, dynamic>> rufeOhneAnmeldung(
  http.Client client, {
  required String basis,
  required V3Headers kopf,
  required Duration timeout,
  required String name,
  required Map<String, dynamic> params,
}) async {
  // Ausserhalb des try: ein nicht serialisierbarer Parameter waere ein
  // Programmierfehler und keine Netzstoerung.
  final String rumpf = jsonEncode({'params': params});

  // Zeitlimit getrennt vom Netzfehler: die Anfrage war draussen. Bei
  // `pairRegisterDevice` heisst das, dass die Kopplung serverseitig
  // vollzogen und der Code verbraucht sein kann; ein neuer Versuch mit
  // demselben Code laeuft dann ins Leere. Von der Ursache nur der Typ: hier
  // fahren PIN und Geraetegeheimnis im Rumpf mit.
  final antwort = await v3Post(
    client,
    functionName: name,
    basis: basis,
    name: name,
    headers: const {'Content-Type': 'application/json'},
    kasseneck: kopf,
    body: rumpf,
    timeout: timeout,
  );

  final huelle = readEnvelope(name, antwort);
  if (huelle['status'] == 'success') {
    // Fehlendes `data` ist erlaubt; ein `data`, das da ist und kein Objekt
    // ist, ist kaputt und darf nicht als leeres Objekt durchgehen.
    return envelopeData(name, huelle, antwort.statusCode);
  }
  // Alles, was nicht ausdrücklich Erfolg ist, gilt als fachlicher Fehler —
  // ein unbekannter Statuswert darf nie stillschweigend durchgehen.
  throw envelopeError(name, huelle);
}
