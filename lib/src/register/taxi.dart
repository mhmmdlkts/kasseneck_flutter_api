/// Anmeldung der Taxi-App: ein Geraet wird einmal gekoppelt
/// (`RegisterClient.pairRegisterDevice(deviceKind: 'taxi')`) und bleibt es,
/// Fahrer wechseln mit ihrer PIN (Backend-Spec 2026-12-18-taxi-anmeldung).
///
/// Ein Wechsel hat zwei Schritte, damit ein Abbruch nie jemanden ohne
/// Anmeldung zuruecklaesst:
///
/// 1. [TaxiDeviceClient.openSession] bereitet die Anmeldung vor (2 Minuten);
///    der bisherige Fahrer bleibt angemeldet.
/// 2. [TaxiSessionClient.activate] macht sie gueltig und beendet die bisherige
///    dieses Geraets. Wiederholbar: ging nur die Antwort verloren, liefert der
///    zweite Aufruf dasselbe.
///
/// Anders als die Sitzung der normalen Kasse laeuft eine aktive
/// Taxi-Anmeldung **nie** ab und braucht keine Erneuerung.
library;

import 'package:http/http.dart' as http;

import '../aufrufe.dart';
import '../v3.dart';
import 'fehler.dart';
import 'transport.dart';

/// Die Codes, mit denen die Aufrufe dieser Datei antworten. Eigene Liste:
/// `registerErrorCodes` ist Vertrag mit dem npm-Paket, das die Taxi-App nicht
/// kennt. Ein Code, der hier nicht steht, bleibt ueber
/// [KasseneckApiError.code] lesbar.
const List<String> taxiErrorCodes = [
  'cashregister_not_assigned',
  'cashregister_token_missing',
  'device_not_paired',
  'login_failed',
  'login_unavailable',
  'manager_only',
  'method_not_allowed',
  'pin_required',
  'register_user_not_allowed',
  'register_user_not_found',
  'register_user_only',
  'server_error',
  'session_ended',
  'session_expired',
  'session_other_cashregister',
  'too_many_attempts',
  'unauthorized',
  'user_disabled',
  'validation',
];

/// Ein Fahrer, wie ihn der Server nennt.
class TaxiDriver {
  const TaxiDriver({required this.id, required this.name, required this.manager});

  /// Kennung des Kassen-Benutzers; steht auch als `operator.uid` am Beleg.
  final String id;
  final String name;

  /// Chef: sieht alle Belege und Berichte und darf das Geraet entfernen.
  final bool manager;

  @override
  bool operator ==(Object other) =>
      other is TaxiDriver && other.id == id && other.name == name && other.manager == manager;

  @override
  int get hashCode => Object.hash(id, name, manager);

  @override
  String toString() => 'TaxiDriver($id, manager: $manager)';
}

/// Antwort von [TaxiDeviceClient.openSession]: eine vorbereitete Anmeldung.
class TaxiSession {
  const TaxiSession({
    required this.customToken,
    required this.sessionId,
    required this.expiresAt,
    required this.driver,
  });

  /// Firebase-Custom-Token des Projekts `kasseneck`.
  final String customToken;

  /// Kopfzeile `register-session` jedes weiteren Aufrufs.
  final String sessionId;

  /// Bis dahin (Millisekunden seit 1970) muss [TaxiSessionClient.activate]
  /// gelungen sein. Danach gilt die Anmeldung ohne Ablauf.
  final int expiresAt;
  final TaxiDriver driver;

  @override
  String toString() => 'TaxiSession($driver)';
}

/// Antwort von [TaxiSessionClient.context].
class TaxiContext {
  const TaxiContext({
    required this.ownerUid,
    required this.company,
    required this.cashregisterId,
    required this.deviceId,
    required this.driver,
    required this.severalDrivers,
  });

  final String ownerUid;
  final String company;
  final String cashregisterId;
  final String deviceId;
  final TaxiDriver driver;

  /// Fahren an dieser Kasse mehrere? Nur dann braucht es „Wechseln“.
  final bool severalDrivers;
}

/// Antwort von [TaxiSessionClient.reportDuty].
class TaxiDuty {
  const TaxiDuty({
    required this.driver,
    required this.severalDrivers,
    required this.bookedCars,
    required this.activeCars,
  });

  /// Wer laut Server angemeldet ist, mit heutigem Namen und heutiger Rolle.
  final TaxiDriver driver;
  final bool severalDrivers;

  /// Vereinbarte und gerade fahrende Autos. Gezaehlt wird nur, gesperrt nie.
  final int bookedCars;
  final int activeCars;
}

/// Aufrufe, bei denen sich das gekoppelte Geraet ausweist.
class TaxiDeviceClient {
  /// [baseUrl] und [httpClient] wie bei `RegisterClient`.
  TaxiDeviceClient({
    required this.ownerUid,
    required this.deviceId,
    required this.deviceSecret,
    String? baseUrl,
    http.Client? httpClient,
    Duration? timeout,
  })  : _baseUrl = v3BaseUrl('TaxiDeviceClient', baseUrl, kRegisterBaseUrl),
        _kopf = V3Headers('TaxiDeviceClient'),
        _http = httpClient ?? http.Client(),
        _timeout = timeout ?? const Duration(seconds: 30);

  final String ownerUid;
  final String deviceId;
  final String deviceSecret;
  final String _baseUrl;
  final V3Headers _kopf;
  final http.Client _http;
  final Duration _timeout;

  /// Der Name des Fahrers zu dieser PIN, zum Bestaetigen („Bist du das?“).
  /// Aendert keine Anmeldung. Falsch: `login_failed`; zu oft falsch:
  /// `too_many_attempts` mit `registerErrorDetails(e).retryAfterSec`. Eine
  /// Sperre haelt nur den Wechsel auf, nie den angemeldeten Fahrer.
  Future<String> checkPin(String pin) async {
    const name = Aufrufe.checkTaxiPin;
    final daten = await _rufen(name, pin: pin, pinPflicht: true);
    return _text(daten['driverName']);
  }

  /// Bereitet die Anmeldung eines Fahrers vor. Ohne [pin] nur, wenn der Server
  /// weiss, wer faehrt: die erste Anmeldung mit einem Code fuer einen Fahrer,
  /// oder der einzige Fahrer dieser Kasse; sonst `pin_required`.
  Future<TaxiSession> openSession({String? pin}) async {
    const name = Aufrufe.openTaxiSession;
    final daten = await _rufen(name, pin: pin, pinPflicht: pin != null);
    final ablauf = daten['expiresAt'];
    if (ablauf is! int) throw _fehlt(name, 'expiresAt');
    return TaxiSession(
      customToken: _pflichtfeld(name, daten, 'customToken'),
      sessionId: _pflichtfeld(name, daten, 'sessionId'),
      expiresAt: ablauf,
      driver: _fahrer(name, daten['driver']),
    );
  }

  /// Entfernt dieses Geraet. [pin] muss die eines Chefs sein (`manager_only`).
  /// Danach nimmt der Server nichts mehr von ihm an.
  Future<void> unpair(String pin) => _rufen(Aufrufe.unpairTaxiDevice, pin: pin, pinPflicht: true);

  Future<Map<String, dynamic>> _rufen(String name, {required String? pin, required bool pinPflicht}) async {
    for (final (feld, wert) in [('ownerUid', ownerUid), ('deviceId', deviceId), ('deviceSecret', deviceSecret)]) {
      if (wert.trim().isEmpty) throw KasseneckValidationError(name, '$feld fehlt', 'request');
    }
    if (pinPflicht && (pin == null || pin.trim().isEmpty)) {
      throw KasseneckValidationError(name, 'pin fehlt', 'request');
    }
    return rufeOhneAnmeldung(_http, basis: _baseUrl, kopf: _kopf, timeout: _timeout, name: name, params: {
      'ownerUid': ownerUid,
      'deviceId': deviceId,
      'deviceSecret': deviceSecret,
      'pin': ?pin,
    });
  }
}

/// Aufrufe, bei denen sich der angemeldete (oder vorbereitete) Fahrer ausweist.
class TaxiSessionClient {
  const TaxiSessionClient(this.transport);
  final RegisterTransport transport;

  /// Macht die vorbereitete Anmeldung gueltig. `session_ended`, wenn ein
  /// anderer Wechsel an diesem Geraet schneller war; `session_expired`, wenn
  /// die zwei Minuten um sind.
  Future<TaxiDriver> activate() async {
    const name = Aufrufe.activateTaxiSession;
    return _fahrer(name, (await transport.call(name))['driver']);
  }

  /// Betrieb, Kasse, Geraet und Fahrer zur Anmeldung, auch zur vorbereiteten.
  Future<TaxiContext> context() async {
    const name = Aufrufe.getTaxiContext;
    final daten = await transport.call(name);
    return TaxiContext(
      ownerUid: _pflichtfeld(name, daten, 'ownerUid'),
      company: _text(daten['company']),
      cashregisterId: _pflichtfeld(name, daten, 'cashregisterId'),
      deviceId: _pflichtfeld(name, daten, 'deviceId'),
      driver: _fahrer(name, daten['driver']),
      severalDrivers: daten['severalDrivers'] == true,
    );
  }

  /// Meldet das gewaehlte Auto: es steht am naechsten Beleg und zaehlt als
  /// fahrend. Immer der ganze Stand: ohne [plate] faehrt hier kein gewaehltes
  /// Auto (mehr). [app] ist die Fassung, `taxi-app/<version+build>`.
  Future<TaxiDuty> reportDuty({String? plate, String? app}) async {
    const name = Aufrufe.reportTaxiDuty;
    final daten = await transport.call(name, params: {'plate': plate, 'app': app});
    int zahl(Object? v) => v is int ? v : 0;
    return TaxiDuty(
      driver: _fahrer(name, daten['driver']),
      severalDrivers: daten['severalDrivers'] == true,
      bookedCars: zahl(daten['bookedCars']),
      activeCars: zahl(daten['activeCars']),
    );
  }
}

/// Ohne Fahrer ist jede dieser Antworten unbrauchbar: die App wuesste nicht,
/// auf wen sie bucht.
TaxiDriver _fahrer(String name, Object? wert) {
  if (wert is! Map) throw _fehlt(name, 'driver');
  final daten = Map<String, dynamic>.from(wert);
  return TaxiDriver(
    id: _pflichtfeld(name, daten, 'id'),
    name: _text(daten['name']),
    manager: daten['manager'] == true,
  );
}

KasseneckValidationError _fehlt(String name, String feld) =>
    KasseneckValidationError(name, 'Antwort enthaelt kein Feld "$feld"', 'response');

String _pflichtfeld(String name, Map<String, dynamic> daten, String feld) {
  final wert = daten[feld];
  if (wert is! String || wert.isEmpty) throw _fehlt(name, feld);
  return wert;
}

String _text(Object? wert) => wert is String ? wert : '';
