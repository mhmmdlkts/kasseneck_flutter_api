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
/// Taxi-Anmeldung **nie** ab und braucht keine Erneuerung. Sie endet mit dem
/// naechsten Wechsel, mit [TaxiSessionClient.close] oder dem Entfernen des
/// Geraets.
library;

import 'package:http/http.dart' as http;

import '../aufrufe.dart';
import '../v3.dart';
import 'fehler.dart';
import 'transport.dart';

/// Die Codes, mit denen die Aufrufe dieser Datei und die der Verwaltung am
/// Chef-Handy (`taxi_manager.dart`) antworten. Eigene Liste:
/// `registerErrorCodes` ist Vertrag mit dem npm-Paket, das die Taxi-App nicht
/// kennt. Ein Code, der hier nicht steht, bleibt ueber
/// [KasseneckApiError.code] lesbar.
const List<String> taxiErrorCodes = [
  'cashregister_not_assigned',
  'cashregister_token_missing',
  'device_not_paired',
  'driver_not_found',
  'last_manager',
  'login_failed',
  'login_unavailable',
  'manager_only',
  'method_not_allowed',
  'own_device',
  'owner_stays',
  'pin_not_available',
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

/// Wer angemeldet ist, wie ihn der Server nennt.
class TaxiDriver {
  const TaxiDriver({required this.id, required this.name, required this.manager, this.anonymous = false});

  /// Kennung des Kassen-Benutzers; steht auch als `operator.uid` am Beleg.
  final String id;
  final String name;

  /// Chef: sieht alle Belege und Berichte und darf das Geraet entfernen.
  final bool manager;

  /// Niemand: das Geraet kassiert ohne Anmeldung
  /// ([TaxiDeviceClient.openSession] mit `withoutDriver`).
  final bool anonymous;

  @override
  bool operator ==(Object other) =>
      other is TaxiDriver && other.id == id && other.name == name && other.manager == manager && other.anonymous == anonymous;

  @override
  int get hashCode => Object.hash(id, name, manager, anonymous);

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
    this.canManage = false,
    this.driverCount,
    this.bookedCars = 0,
    this.requestedCars,
  });

  final String ownerUid;
  final String company;
  final String cashregisterId;
  final String deviceId;
  final TaxiDriver driver;

  /// Fahren an dieser Kasse mehrere? Nur dann braucht es „Wechseln“.
  final bool severalDrivers;

  /// Darf dieses Handy die Taxi-Verwaltung zeigen (Chef-Handy)? Fehlt das
  /// Feld (aelterer Server), gilt `false`.
  final bool canManage;

  /// Zahl der Fahrer dieser Kasse. Nur am Chef-Handy, sonst `null`.
  final int? driverCount;

  /// Vereinbarte Autos; fehlt das Feld (aelterer Server), `0`.
  final int bookedCars;

  /// Beantragte Autos einer offenen Anfrage, `null` ohne offene Anfrage.
  final int? requestedCars;
}

/// Antwort von [TaxiSessionClient.reportDuty].
class TaxiDuty {
  const TaxiDuty({
    required this.driver,
    required this.severalDrivers,
    required this.bookedCars,
    required this.activeCars,
    this.pinLength,
    this.platesInUse = const [],
  });

  /// Wer laut Server angemeldet ist, mit heutigem Namen und heutiger Rolle.
  final TaxiDriver driver;
  final bool severalDrivers;

  /// Vereinbarte und gerade fahrende Autos. Gezaehlt wird nur, gesperrt nie.
  final int bookedCars;
  final int activeCars;

  /// So viele Ziffern hat die PIN jedes Fahrers dieser Kasse: nach der letzten
  /// darf die App gleich anmelden. `null`, wenn sie verschieden sind,
  /// Buchstaben haben koennen oder der Server es nicht weiss; dann bestaetigt
  /// der Fahrer selbst. Nie raten: eine zu frueh gesendete PIN zaehlt als
  /// Fehlversuch.
  final int? pinLength;

  /// Kennzeichen, die gerade an anderen Geraeten fahren, ohne die eigenen des
  /// Fahrers. Nur ein Hinweis: waehlen darf er das Auto trotzdem.
  final List<String> platesInUse;
}

/// [TaxiDuty.pinLength] aus einer Absage (`pin_required`, `login_failed`):
/// solange niemand angemeldet ist, kennt die App sie nur von dort. Aus
/// `validation` von [TaxiSessionClient.changePin]: so viele Stellen braucht die
/// neue PIN.
int? taxiPinLength(Object? error) => error is KasseneckApiError ? _pinLaenge(error.details['pinLength']) : null;

int? _pinLaenge(Object? wert) => wert is int && wert > 0 ? wert : null;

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
  ///
  /// Mit [withoutDriver] kassiert das Geraet ohne Anmeldung, auch waehrend
  /// einer PIN-Sperre: wer seine PIN vergessen hat, soll trotzdem kassieren
  /// koennen. Stornieren, Berichte und fremde Belege gehen dann nicht.
  Future<TaxiSession> openSession({String? pin, bool withoutDriver = false}) async {
    const name = Aufrufe.openTaxiSession;
    if (withoutDriver && pin != null) throw KasseneckValidationError(name, 'pin und withoutDriver zugleich', 'request');
    final daten = await _rufen(name, pin: pin, pinPflicht: pin != null, dazu: {if (withoutDriver) 'withoutDriver': true});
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

  Future<Map<String, dynamic>> _rufen(String name,
      {required String? pin, required bool pinPflicht, Map<String, dynamic> dazu = const {}}) async {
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
      ...dazu,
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
      canManage: daten['canManage'] == true,
      driverCount: daten['driverCount'] is int ? daten['driverCount'] as int : null,
      bookedCars: daten['bookedCars'] is int ? daten['bookedCars'] as int : 0,
      requestedCars: daten['requestedCars'] is int ? daten['requestedCars'] as int : null,
    );
  }

  /// Meldet das gewaehlte Auto: es steht am naechsten Beleg und zaehlt als
  /// fahrend. Immer der ganze Stand: ohne [plate] faehrt hier kein gewaehltes
  /// Auto (mehr). [app] ist die Fassung, `taxi-app/<version+build>`.
  ///
  /// Zwei Autos koennen dasselbe Kennzeichen tragen (Wechselkennzeichen).
  /// [vehicleId] (hoechstens 64 Zeichen, Buchstaben, Ziffern, `-`, `_`) und
  /// der kurze [vehicleName] sagen, welches es ist. Beides steht nur im
  /// gespeicherten Beleg und im Bericht, gedruckt wird nur das Kennzeichen.
  /// Ein aelterer Server uebergeht beides.
  Future<TaxiDuty> reportDuty({String? plate, String? vehicleId, String? vehicleName, String? app}) async {
    const name = Aufrufe.reportTaxiDuty;
    final daten = await transport.call(name, params: {'plate': plate, 'vehicleId': vehicleId, 'vehicleName': vehicleName, 'app': app});
    int zahl(Object? v) => v is int ? v : 0;
    return TaxiDuty(
      driver: _fahrer(name, daten['driver']),
      severalDrivers: daten['severalDrivers'] == true,
      bookedCars: zahl(daten['bookedCars']),
      activeCars: zahl(daten['activeCars']),
      pinLength: _pinLaenge(daten['pinLength']),
      platesInUse: switch (daten['platesInUse']) { final List<dynamic> l => l.whereType<String>().toList(), _ => const [] },
    );
  }

  /// Meldet den Fahrer an diesem Geraet ab. Das Geraet bleibt gekoppelt, sein
  /// Auto gemerkt; weiter geht es mit [TaxiDeviceClient.openSession] und einer
  /// PIN. `session_ended` und `session_expired` heissen: er war es schon.
  Future<void> close() => transport.call(Aufrufe.closeTaxiSession);

  /// Der angemeldete Fahrer aendert seine PIN und bleibt angemeldet.
  /// [current] falsch: `login_failed`. [next] passt nicht zur Regel des
  /// Betriebs: `validation`, die Stellenzahl liest [taxiPinLength]. [next] ist
  /// vergeben: `pin_not_available`, ohne Hinweis, an wen; das zaehlt wie eine
  /// falsche PIN, zu oft heisst `too_many_attempts`.
  Future<void> changePin({required String current, required String next}) async {
    const name = Aufrufe.changeTaxiPin;
    for (final (feld, wert) in [('pin', current), ('newPin', next)]) {
      if (wert.trim().isEmpty) throw KasseneckValidationError(name, '$feld fehlt', 'request');
    }
    await transport.call(name, params: {'pin': current, 'newPin': next});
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
    anonymous: daten['anonymous'] == true,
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
