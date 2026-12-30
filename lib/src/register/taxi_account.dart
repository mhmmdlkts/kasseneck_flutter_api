/// Anmeldung der Taxi-App als Inhaber mit dem Kasseneck-Konto (Backend-Spec
/// 2026-12-29-taxi-chef-verwaltung): Kasse waehlen, Inhaber-Eintrag bestimmen,
/// Kopplungscode holen. Gekoppelt wird danach mit dem bekannten Weg
/// (`RegisterClient`).
///
/// Anders als der Rest dieses Pakets spricht dieser Client **nicht** `/v3`,
/// sondern die Endpunkte des Kundenbereichs unter `mein.kasseneck.at/api`: das
/// Firebase-ID-Token des Kontos (Projekt `kasseneck`) als Bearer, Rumpf
/// `{"params": …}`, Antwort `{status, message, data}`. Das Token holt die App
/// (E-Mail und Passwort); das Paket kennt kein Firebase.
///
/// Hat das Konto die Kasseneck-App als zweiten Faktor (Claim `kk_2f`), antwortet
/// jeder Aufruf mit `second_factor_required`. Dann laeuft die Bestaetigung ueber
/// [TaxiAccountClient.startLoginApproval] und
/// [TaxiAccountClient.pollLoginApproval]; das zurueckkommende Custom Token
/// tauscht die App selbst gegen ein neues ID-Token. Abgefragt wird im Takt von
/// der App, nie von hier.
///
/// ID-Token, PIN, Code, Freigabe-Geheimnis und Custom Token stehen nie in
/// `toString`, nie in der Meldung einer Ausnahme und nie in `details`, die das
/// Paket selbst baut.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../aufrufe.dart';
import '../v3.dart';
import 'fehler.dart';
import 'taxi_manager.dart' show TaxiDeviceCode, TaxiDriverName;
import 'transport.dart' show ohneSchraegstrich;

/// Basis-Adresse des Kundenbereichs (nicht `/v3`).
const String kAccountBaseUrl = 'https://mein.kasseneck.at/api';

/// Fehlercodes, die die Konto-Aufrufe erreichen koennen: die deutschen Codes aus
/// `FEHLER` in `taxi-verwaltung-endpoints.js`, soweit `registers`, `status`,
/// `setOwner` und `createCode` sie liefern, die der Pruefkette (zweiter Faktor,
/// Passwortwechsel, erster Zugang, abgelaufene Bestaetigung) und die englischen
/// von `startLoginApproval`. Ein Konto, das noch nicht freigeschaltet ist, bekommt
/// die Meldung des Live-Gates **ohne** Code; sie beginnt mit `Live-Umgebung noch
/// nicht freigeschaltet.` und bleibt als Text lesbar. Unbekannte Codes bleiben ueber
/// `KasseneckApiError.code` lesbar.
const List<String> taxiAccountErrorCodes = [
  // Kassen-Benutzer-Grenze des Kontos erreicht (setOwner beim Neuanlegen).
  'benutzer_grenze',
  'confirmation_expired',
  // Erreichbar von startAppFreigabe: kein eingerichtetes Geraet, zu viele Anfragen, ungueltige Angaben.
  'device_not_found',
  'eingabe',
  'erster_zugang_offen',
  'fahrer_unbekannt',
  'inhaber_andere_kasse',
  'inhaber_bleibt',
  'kasse_unbekannt',
  'letzter_chef',
  'password_change_required',
  'pin_vergeben',
  'second_factor_required',
  'taxi_aus',
  'too_many_requests',
  'validation',
  'zu_oft',
];

/// Eine Kasse des Kontos mit eingeschalteter Taxi-App.
class TaxiAccountRegister {
  const TaxiAccountRegister({required this.id, required this.label});

  final String id;
  final String label;

  @override
  String toString() => 'TaxiAccountRegister($id)';
}

/// Antwort von [TaxiAccountClient.status]; gelesen wird nur, was die Anmeldung braucht.
class TaxiAccountStatus {
  const TaxiAccountStatus({required this.active, required this.bookedCars, required this.drivers});

  /// Die Taxi-App ist an dieser Kasse eingeschaltet.
  final bool active;
  final int bookedCars;

  /// Die Fahrer der Kasse, ohne PIN.
  final List<TaxiDriverName> drivers;

  @override
  String toString() => 'TaxiAccountStatus(active: $active, bookedCars: $bookedCars, drivers: ${drivers.length})';
}

/// Antwort von [TaxiAccountClient.setOwner].
class TaxiAccountOwner {
  const TaxiAccountOwner({required this.id, this.pin});

  /// Der Inhaber-Eintrag.
  final String id;

  /// Die PIN, nur wenn der Eintrag eben neu angelegt wurde; sonst `null`.
  final String? pin;

  @override
  String toString() => 'TaxiAccountOwner($id)';
}

/// Eine angeforderte Bestaetigung in der Kasseneck-App.
class TaxiLoginApproval {
  const TaxiLoginApproval({required this.id, required this.number, required this.expiresAt});

  final String id;

  /// Die Zahl, die die Person in der Kasseneck-App antippt.
  final int number;

  /// Bis dahin (UTC) laeuft die Anfrage.
  final DateTime expiresAt;

  @override
  String toString() => 'TaxiLoginApproval($id, expiresAt: ${expiresAt.toIso8601String()})';
}

enum TaxiApprovalStatus { pending, expired, declined, confirmed }

/// Stand einer Bestaetigung; nur [TaxiApprovalStatus.confirmed] traegt das Custom Token.
class TaxiApprovalState {
  const TaxiApprovalState._(this.status, this.customToken);

  const TaxiApprovalState.pending() : this._(TaxiApprovalStatus.pending, null);
  const TaxiApprovalState.expired() : this._(TaxiApprovalStatus.expired, null);
  const TaxiApprovalState.declined() : this._(TaxiApprovalStatus.declined, null);
  const TaxiApprovalState.confirmed(String customToken) : this._(TaxiApprovalStatus.confirmed, customToken);

  final TaxiApprovalStatus status;

  /// Das Custom Token des Projekts `kasseneck`, nur bei `confirmed`; die App tauscht es gegen ein ID-Token.
  final String? customToken;

  @override
  String toString() => 'TaxiApprovalState(${status.name})';
}

/// Das Geheimnis einer Bestaetigung und dessen Hash. [value] bleibt in der App
/// und geht nur an [TaxiAccountClient.pollLoginApproval]; [hash] geht an
/// [TaxiAccountClient.startLoginApproval].
class TaxiApprovalSecret {
  const TaxiApprovalSecret._(this.value, this.hash);

  /// Aus genau 32 Bytes: [value] ist ihre Hex-Schreibweise (64 Zeichen), [hash] das SHA-256
  /// der UTF-8-Bytes dieser Zeichenkette, ebenfalls Hex.
  factory TaxiApprovalSecret.fromBytes(List<int> bytes) {
    if (bytes.length != 32) throw ArgumentError('Das Geheimnis braucht genau 32 Bytes');
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return TaxiApprovalSecret._(hex, sha256.convert(utf8.encode(hex)).toString());
  }

  final String value;
  final String hash;

  @override
  String toString() => 'TaxiApprovalSecret(…)';
}

class TaxiAccountClient {
  /// [idToken] liefert bei jedem Aufruf ein gueltiges ID-Token des Kontos (darf erneuern).
  /// [baseUrl] ist vorgabegemaess [kAccountBaseUrl]. [httpClient] darf kein
  /// wiederholender Client sein: ein zweites stilles Senden kann ein zweites Anlegen sein.
  TaxiAccountClient({
    required this.idToken,
    http.Client? httpClient,
    Uri? baseUrl,
    Duration? timeout,
  })  : _basis = ohneSchraegstrich((baseUrl ?? Uri.parse(kAccountBaseUrl)).toString()),
        _http = httpClient ?? http.Client(),
        _timeout = timeout ?? const Duration(seconds: 30);

  final Future<String> Function() idToken;
  final String _basis;
  final http.Client _http;
  final Duration _timeout;

  /// 32 Zufallsbytes aus `Random.secure()` als Geheimnis einer Bestaetigung, dazu sein Hash
  /// (wie `neuesBrowserGeheimnis` im Kundenbereich).
  static TaxiApprovalSecret newApprovalSecret() {
    final zufall = Random.secure();
    return TaxiApprovalSecret.fromBytes(List<int>.generate(32, (_) => zufall.nextInt(256)));
  }

  /// Die Kassen des Kontos mit eingeschalteter Taxi-App; leer, wenn es keine gibt.
  Future<List<TaxiAccountRegister>> registers() async {
    const name = Aufrufe.listMyTaxiRegisters;
    final daten = await _rufe(name, const {});
    return _liste(name, daten, 'registers')
        .map((r) => TaxiAccountRegister(
              id: _pflicht(name, r, 'id'),
              label: r['label'] is String && (r['label'] as String).isNotEmpty ? r['label'] as String : _pflicht(name, r, 'id'),
            ))
        .toList();
  }

  /// Stand der Taxi-App an einer Kasse: eingeschaltet, Zahl der Autos, Fahrer ohne PIN.
  Future<TaxiAccountStatus> status(String cashregisterId) async {
    const name = Aufrufe.getMyTaxiStatus;
    _nichtLeer(name, 'cashregisterId', cashregisterId);
    final daten = await _rufe(name, {'cashregisterId': cashregisterId});
    final aktiv = daten['active'];
    final autos = daten['bookedCars'];
    if (aktiv is! bool) throw _fehlt(name, 'active');
    if (autos is! int) throw _fehlt(name, 'bookedCars');
    return TaxiAccountStatus(
      active: aktiv,
      bookedCars: autos,
      drivers: _liste(name, daten, 'drivers')
          .map((d) => TaxiDriverName(
                id: _pflicht(name, d, 'id'),
                name: d['name'] is String ? d['name'] as String : '',
                manager: d['manager'] == true,
                owner: d['owner'] == true,
                locked: d['locked'] == true,
              ))
          .toList(),
    );
  }

  /// Bestimmt den Inhaber-Eintrag der Kasse. Ohne [driverId] nimmt der Server den
  /// vorhandenen Inhaber-Eintrag oder legt ihn neu an (dann kommt eine PIN zurueck);
  /// mit [driverId] macht er genau diesen Eintrag zum Inhaber und nimmt das Merkmal
  /// jedem anderen Eintrag des Kontos (es gibt genau einen). Ein Netzfehler heisst „Ausgang unklar“:
  /// erst den Stand lesen, nicht neu senden.
  Future<TaxiAccountOwner> setOwner(String cashregisterId, {String? driverId}) async {
    const name = Aufrufe.setMyTaxiOwner;
    _nichtLeer(name, 'cashregisterId', cashregisterId);
    if (driverId != null) _nichtLeer(name, 'driverId', driverId);
    final daten = await _rufe(name, {'cashregisterId': cashregisterId, 'driverId': driverId});
    final pin = daten['pin'];
    return TaxiAccountOwner(id: _pflicht(name, daten, 'id'), pin: pin is String && pin.isNotEmpty ? pin : null);
  }

  /// Erzeugt einen Kopplungscode fuer das Handy des Fahrers [driverId] ([days] ist 1 oder 14).
  Future<TaxiDeviceCode> createCode(String cashregisterId, {required String driverId, int days = 1}) async {
    const name = Aufrufe.createMyTaxiCode;
    _nichtLeer(name, 'cashregisterId', cashregisterId);
    _nichtLeer(name, 'driverId', driverId);
    if (days != 1 && days != 14) throw const KasseneckValidationError(name, 'days muss 1 oder 14 sein', 'request');
    final daten = await _rufe(name, {'cashregisterId': cashregisterId, 'days': days, 'driverId': driverId});
    final ms = daten['expiresAt'];
    if (ms is! int) throw _fehlt(name, 'expiresAt');
    return TaxiDeviceCode(code: _pflicht(name, daten, 'code'), expiresAt: DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true));
  }

  /// Bittet die Kasseneck-App des Kontos um Bestaetigung der Anmeldung. [secretHash] ist
  /// der Hash aus [newApprovalSecret]. Ein Netzfehler heisst „Ausgang unklar“.
  Future<TaxiLoginApproval> startLoginApproval(String secretHash) async {
    const name = Aufrufe.startAppFreigabe;
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(secretHash)) {
      throw const KasseneckValidationError(name, 'secretHash muss 64 Hex-Zeichen in Kleinbuchstaben sein', 'request');
    }
    final daten = await _rufe(name, {'zweck': 'anmeldung', 'browserGeheimnisHash': secretHash});
    final zahl = daten['zahl'];
    final ms = daten['laeuftAb'];
    if (zahl is! int) throw _fehlt(name, 'zahl');
    if (ms is! int) throw _fehlt(name, 'laeuftAb');
    return TaxiLoginApproval(
      id: _pflicht(name, daten, 'freigabeId'),
      number: zahl,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
    );
  }

  /// Fragt den Stand einer Bestaetigung ab; [secret] ist [TaxiApprovalSecret.value]. Das
  /// Custom Token kommt genau einmal. Der Takt (etwa alle 2 s) ist Sache der App: nach dem
  /// Zurueckkehren weiter fragen, bis der Server entscheidet; hoechstens bis `expiresAt` plus
  /// 2 Minuten, solange gibt er eine bestaetigte Freigabe noch heraus.
  /// `abgelaufen` und der Fehler `confirmation_expired` werden beide [TaxiApprovalStatus.expired].
  Future<TaxiApprovalState> pollLoginApproval(String id, String secret) async {
    const name = Aufrufe.pollAppFreigabe;
    _nichtLeer(name, 'id', id);
    _nichtLeer(name, 'secret', secret);
    final Map<String, dynamic> daten;
    try {
      daten = await _rufe(name, {'freigabeId': id, 'browserGeheimnis': secret});
    } on KasseneckApiError catch (e) {
      if (e.code == 'confirmation_expired') return const TaxiApprovalState.expired();
      rethrow;
    }
    switch (daten['status']) {
      case 'offen':
        return const TaxiApprovalState.pending();
      case 'abgelaufen':
        return const TaxiApprovalState.expired();
      case 'abgelehnt':
        return const TaxiApprovalState.declined();
      case 'bestaetigt':
        return TaxiApprovalState.confirmed(_pflicht(name, daten, 'customToken'));
      default:
        throw _fehlt(name, 'status');
    }
  }

  /// Ein POST an `<basis>/<name>` mit `{"params": …}` ohne `null`-Werte. Kein `/v3`-Kopf, keine
  /// Wiederholung. Netzfehler und Zeitlimit wie `v3Post`: nur der Typ der Ursache, nie ihre
  /// Meldung; der Ausgang folgt [outcomeAfterSending].
  Future<Map<String, dynamic>> _rufe(String name, Map<String, dynamic> params) async {
    final token = await idToken();
    if (token.isEmpty) throw KasseneckValidationError(name, 'idToken lieferte kein Token', 'request');
    final nutzlast = <String, dynamic>{
      for (final e in params.entries)
        if (e.value != null) e.key: e.value,
    };
    final String rumpf = jsonEncode({'params': nutzlast});
    final nachDemSenden = outcomeAfterSending(name);

    final abbruch = Completer<void>();
    final anfrage = http.AbortableRequest('POST', Uri.parse('$_basis/$name'), abortTrigger: abbruch.future)
      ..headers['Content-Type'] = 'application/json'
      ..headers['Authorization'] = 'Bearer $token'
      ..body = rumpf;

    Future<http.Response> ablauf() async {
      try {
        final antwort = await _http.send(anfrage);
        if (antwort.statusCode != 200) {
          // Rumpf bleibt ungelesen.
          throw KasseneckHttpError(name, antwort.statusCode, 'server-error',
              outcome: antwort.statusCode >= 500 ? nachDemSenden : ErrorOutcome.rejected);
        }
        return await http.Response.fromStream(antwort);
      } on KasseneckHttpError {
        rethrow;
      } on Object catch (e) {
        throw _Netzfehler(e);
      }
    }

    final http.Response antwort;
    try {
      antwort = await ablauf().timeout(_timeout, onTimeout: () {
        if (!abbruch.isCompleted) abbruch.complete();
        throw TimeoutException(null, _timeout);
      });
    } on TimeoutException catch (e) {
      throw KasseneckHttpError(name, 0, KasseneckHttpError.reasonTimeout,
          causeType: '${e.runtimeType}', outcome: nachDemSenden, timeout: _timeout);
    } on _Netzfehler catch (e) {
      throw KasseneckHttpError(name, 0, KasseneckHttpError.reasonNetwork,
          causeType: '${e.ursache.runtimeType}', outcome: nachDemSenden);
    }

    final huelle = readEnvelope(name, antwort);
    if (huelle['status'] == 'success') return envelopeData(name, huelle, antwort.statusCode);
    throw envelopeError(name, huelle);
  }
}

class _Netzfehler implements Exception {
  _Netzfehler(this.ursache);
  final Object ursache;
}

// Die Meldungen nennen nur das Feld, nie den Wert (fehler.dart).
void _nichtLeer(String name, String feld, String wert) {
  if (wert.trim().isEmpty) throw KasseneckValidationError(name, '$feld fehlt', 'request');
}

KasseneckValidationError _fehlt(String name, String feld) =>
    KasseneckValidationError(name, 'Antwort enthaelt kein Feld "$feld"', 'response');

String _pflicht(String name, Map<String, dynamic> daten, String feld) {
  final wert = daten[feld];
  if (wert is! String || wert.isEmpty) throw _fehlt(name, feld);
  return wert;
}

List<Map<String, dynamic>> _liste(String name, Map<String, dynamic> daten, String feld) {
  final wert = daten[feld];
  if (wert is! List) throw _fehlt(name, feld);
  return [
    for (final e in wert)
      if (e is Map) Map<String, dynamic>.from(e) else throw _fehlt(name, feld),
  ];
}
