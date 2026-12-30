/// Verwaltung am Chef-Handy der Taxi-App (Backend-Spec 2026-12-29-taxi-chef-verwaltung):
/// Fahrer mit ihren PINs, Handys, Kopplungscodes und die Zahl der Autos.
///
/// Alle Aufrufe gehen mit der Sitzung des angemeldeten Fahrers hinaus. Der
/// Server ist die Grenze: an jedem anderen Handy als dem des Inhabers antwortet
/// er mit `manager_only`; dieses Paket prueft nur die Form der Angaben.
///
/// PIN und Code sind Geheimnisse: sie stehen nie in `toString`, nie in der
/// Meldung einer Ausnahme und nie in `details`, die das Paket selbst baut.
///
/// [TaxiManagerClient.drivers] schreibt bei jedem Aufruf „PINs angesehen“ ins
/// Kassen-Protokoll; das Paket ruft ihn nie von selbst und wiederholt ihn nie.
library;

import '../aufrufe.dart';
import 'fehler.dart';
import 'transport.dart';

/// Ein Fahrer in der Liste des Chefs.
class TaxiManagedDriver {
  const TaxiManagedDriver({
    required this.id,
    required this.name,
    required this.manager,
    required this.owner,
    required this.locked,
    this.pin,
  });

  final String id;
  final String name;

  /// Chef: sieht alle Belege und Berichte und darf Handys entfernen.
  final bool manager;

  /// Der Inhaber selbst; er bleibt immer (`owner_stays`).
  final bool owner;

  /// Gesperrt: kann sich nicht anmelden.
  final bool locked;

  /// Die PIN, sofern der Server sie zeigt. `null` heisst „nicht sichtbar“,
  /// nie „leer“.
  final String? pin;

  @override
  String toString() => 'TaxiManagedDriver($id, manager: $manager, owner: $owner, locked: $locked)';
}

/// Antwort von [TaxiManagerClient.saveDriver].
class TaxiSavedDriver {
  const TaxiSavedDriver({required this.id, this.pin});

  final String id;

  /// Die zufaellige PIN eines neuen Fahrers; sonst `null`.
  final String? pin;

  @override
  String toString() => 'TaxiSavedDriver($id)';
}

/// Antwort von [TaxiManagerClient.createDeviceCode].
class TaxiDeviceCode {
  const TaxiDeviceCode({required this.code, required this.expiresAt});

  /// Der Kopplungscode fuer ein neues Handy.
  final String code;

  /// Bis dahin (UTC) gilt der Code.
  final DateTime expiresAt;

  @override
  String toString() => 'TaxiDeviceCode(expiresAt: ${expiresAt.toIso8601String()})';
}

/// Ein gekoppeltes Handy oder Terminal.
class TaxiManagedDevice {
  const TaxiManagedDevice({
    required this.id,
    required this.name,
    required this.managerDevice,
    required this.self,
    this.driverId,
    this.plate,
    this.lastSeenAt,
  });

  final String id;
  final String name;

  /// Der Fahrer, der gerade an diesem Handy angemeldet ist, nur waehrend einer
  /// Sitzung; sonst `null` (auch nach dem Abmelden).
  final String? driverId;
  final String? plate;

  /// Zuletzt gesehen (UTC); `null`, wenn der Server keine Zeit nennt.
  final DateTime? lastSeenAt;

  /// Chef-Handy: darf die Verwaltung zeigen.
  final bool managerDevice;

  /// Dieses Handy ist das, von dem der Aufruf kam; es laesst sich nicht
  /// entfernen (`own_device`).
  final bool self;

  @override
  String toString() => 'TaxiManagedDevice($id, managerDevice: $managerDevice, self: $self)';
}

/// Ein Fahrer ohne PIN, wie ihn [TaxiManagerClient.devices] mitliefert. Eigene
/// Klasse, damit „keine PIN geladen“ nie wie „nicht sichtbar“ aussieht.
class TaxiDriverName {
  const TaxiDriverName({
    required this.id,
    required this.name,
    required this.manager,
    required this.owner,
    required this.locked,
  });

  final String id;
  final String name;
  final bool manager;
  final bool owner;
  final bool locked;

  @override
  String toString() => 'TaxiDriverName($id, manager: $manager, owner: $owner, locked: $locked)';
}

/// Antwort von [TaxiManagerClient.devices].
class TaxiDeviceList {
  const TaxiDeviceList({required this.devices, required this.drivers});

  final List<TaxiManagedDevice> devices;

  /// Die Fahrer der Kasse ohne PIN, zum Zuordnen. Leer bei einem aelteren
  /// Server, der das Feld nicht kennt.
  final List<TaxiDriverName> drivers;
}

/// Antwort von [TaxiManagerClient.requestCars].
class TaxiCarsRequest {
  const TaxiCarsRequest({required this.bookedCars, required this.requestedCars, required this.requestedAt});

  final int bookedCars;
  final int requestedCars;

  /// Seit wann die Anfrage offen ist (UTC).
  final DateTime requestedAt;
}

/// Verwaltung durch den Inhaber am Chef-Handy: Fahrer, PINs, Handys, Codes, Autos.
/// Nur dort geht sie auf; an jedem anderen Handy antwortet der Server mit
/// `manager_only`, das Paket prueft nur die Form der Angaben.
class TaxiManagerClient {
  const TaxiManagerClient(this.transport);
  final RegisterTransport transport;

  /// Alle Fahrer der Kasse, mit PIN, soweit der Server sie zeigt. Das Ansehen
  /// steht im Kassen-Protokoll des Betriebs.
  Future<List<TaxiManagedDriver>> drivers() async {
    const name = Aufrufe.listTaxiDrivers;
    final daten = await transport.call(name);
    return _liste(name, daten, 'drivers').map((d) => _fahrer(name, d, mitPin: true)).cast<TaxiManagedDriver>().toList();
  }

  /// Legt einen Fahrer an (ohne [id]) oder aendert ihn (mit [id]). Ohne [pin]
  /// vergibt der Server bei einem neuen Fahrer eine zufaellige und nennt sie in
  /// der Antwort. Eine neue PIN fuer einen bestehenden Fahrer geht nur ueber
  /// [resetDriverPin]; [id] und [pin] zugleich werden nie gesendet.
  ///
  /// Ohne [id] kann ein Netzfehler heissen, dass der Fahrer doch angelegt
  /// wurde: erst die Liste lesen, nicht neu senden.
  Future<TaxiSavedDriver> saveDriver({String? id, required String name, required bool manager, bool? locked, String? pin}) async {
    const aufruf = Aufrufe.saveTaxiDriver;
    _nichtLeer(aufruf, 'name', name);
    if (id != null) _nichtLeer(aufruf, 'id', id);
    if (pin != null) _vierZiffern(aufruf, 'pin', pin);
    if (id != null && pin != null) throw const KasseneckValidationError(aufruf, 'id und pin zugleich', 'request');
    final daten = await transport.call(aufruf, params: {'id': id, 'name': name, 'manager': manager, 'locked': locked, 'pin': pin});
    return TaxiSavedDriver(id: _pflichtfeld(aufruf, daten, 'id'), pin: _pinOderNull(daten['pin']));
  }

  /// Loescht einen Fahrer. Der Inhaber bleibt immer (`owner_stays`).
  Future<void> deleteDriver(String id) async {
    const name = Aufrufe.deleteTaxiDriver;
    _nichtLeer(name, 'id', id);
    await transport.call(name, params: {'id': id});
  }

  /// Setzt die PIN eines Fahrers neu: auf [pin] oder, ohne, auf eine zufaellige,
  /// die zurueckkommt. Mit [endSession] endet seine laufende Anmeldung.
  Future<String?> resetDriverPin(String id, {String? pin, bool endSession = false}) async {
    const name = Aufrufe.resetTaxiDriverPin;
    _nichtLeer(name, 'id', id);
    if (pin != null) _vierZiffern(name, 'pin', pin);
    final daten = await transport.call(name, params: {'id': id, 'pin': pin, if (endSession) 'endSession': true});
    return _pinOderNull(daten['pin']);
  }

  /// Erzeugt einen Kopplungscode fuer ein neues Handy. [days] ist 1 oder 14;
  /// 14 Tage nur fuer einen bestimmten Fahrer ([driverId]).
  Future<TaxiDeviceCode> createDeviceCode({required int days, String? driverId}) async {
    const name = Aufrufe.createTaxiDeviceCode;
    if (days != 1 && days != 14) throw const KasseneckValidationError(name, 'days muss 1 oder 14 sein', 'request');
    if (driverId != null) _nichtLeer(name, 'driverId', driverId);
    if (days == 14 && driverId == null) throw const KasseneckValidationError(name, 'driverId fehlt', 'request');
    final daten = await transport.call(name, params: {'days': days, 'driverId': driverId});
    return TaxiDeviceCode(code: _pflichtfeld(name, daten, 'code'), expiresAt: _zeitPflicht(name, daten, 'expiresAt'));
  }

  /// Die gekoppelten Handys und die Fahrer der Kasse (ohne PIN).
  Future<TaxiDeviceList> devices() async {
    const name = Aufrufe.listTaxiDevices;
    final daten = await transport.call(name);
    return TaxiDeviceList(
      devices: _liste(name, daten, 'devices').map((d) => _handy(name, d)).toList(),
      drivers: _liste(name, daten, 'drivers', pflicht: false).map((d) => _fahrerName(name, d)).toList(),
    );
  }

  /// Entfernt ein Handy; das eigene geht nicht (`own_device`).
  Future<void> removeDevice(String deviceId) async {
    const name = Aufrufe.removeTaxiDevice;
    _nichtLeer(name, 'deviceId', deviceId);
    await transport.call(name, params: {'deviceId': deviceId});
  }

  /// Bittet Kasseneck um [cars] Autos gleichzeitig; die Zahl setzt nur
  /// Kasseneck, die obere Grenze prueft der Server.
  Future<TaxiCarsRequest> requestCars(int cars) async {
    const name = Aufrufe.requestTaxiCars;
    if (cars < 1) throw const KasseneckValidationError(name, 'cars muss mindestens 1 sein', 'request');
    final daten = await transport.call(name, params: {'cars': cars});
    final gebucht = daten['bookedCars'];
    final beantragt = daten['requestedCars'];
    if (gebucht is! int) throw _fehlt(name, 'bookedCars');
    if (beantragt is! int) throw _fehlt(name, 'requestedCars');
    return TaxiCarsRequest(bookedCars: gebucht, requestedCars: beantragt, requestedAt: _zeitPflicht(name, daten, 'requestedAt'));
  }

  /// Prueft die PIN des Inhabers, wenn das Handy keine Bildschirmsperre hat.
  /// Wie bei der Anmeldung lehnt das Paket nur eine leere oder nicht aus Ziffern
  /// bestehende PIN ab; die Laenge prueft der Server (Vergleich mit dem Hash).
  /// Falsch: `login_failed`; zu oft falsch: `too_many_attempts` mit
  /// `details['retryAfterSec']`.
  Future<void> checkOwnerPin(String pin) async {
    const name = Aufrufe.checkTaxiOwnerPin;
    if (!RegExp(r'^[0-9]+$').hasMatch(pin)) throw const KasseneckValidationError(name, 'pin muss aus Ziffern bestehen', 'request');
    await transport.call(name, params: {'pin': pin});
  }
}

// Die Meldungen nennen nur das Feld, nie den Wert (fehler.dart).
void _nichtLeer(String name, String feld, String wert) {
  if (wert.trim().isEmpty) throw KasseneckValidationError(name, '$feld fehlt', 'request');
}

void _vierZiffern(String name, String feld, String wert) {
  if (!RegExp(r'^[0-9]{4}$').hasMatch(wert)) throw KasseneckValidationError(name, '$feld muss aus 4 Ziffern bestehen', 'request');
}

KasseneckValidationError _fehlt(String name, String feld) =>
    KasseneckValidationError(name, 'Antwort enthaelt kein Feld "$feld"', 'response');

String _pflichtfeld(String name, Map<String, dynamic> daten, String feld) {
  final wert = daten[feld];
  if (wert is! String || wert.isEmpty) throw _fehlt(name, feld);
  return wert;
}

/// `null` und alles, was keine nichtleere PIN ist, heisst „keine“.
String? _pinOderNull(Object? wert) => wert is String && wert.isNotEmpty ? wert : null;

DateTime _zeitPflicht(String name, Map<String, dynamic> daten, String feld) {
  final ms = daten[feld];
  if (ms is! int) throw _fehlt(name, feld);
  return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
}

DateTime? _zeit(Object? ms) => ms is int ? DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true) : null;

List<Map<String, dynamic>> _liste(String name, Map<String, dynamic> daten, String feld, {bool pflicht = true}) {
  final wert = daten[feld];
  if (wert == null && !pflicht) return const [];
  if (wert is! List) throw _fehlt(name, feld);
  return [
    for (final e in wert)
      if (e is Map) Map<String, dynamic>.from(e) else throw _fehlt(name, feld),
  ];
}

TaxiManagedDriver _fahrer(String name, Map<String, dynamic> d, {required bool mitPin}) => TaxiManagedDriver(
  id: _pflichtfeld(name, d, 'id'),
  name: d['name'] is String ? d['name'] as String : '',
  manager: d['manager'] == true,
  owner: d['owner'] == true,
  locked: d['locked'] == true,
  pin: mitPin ? _pinOderNull(d['pin']) : null,
);

TaxiDriverName _fahrerName(String name, Map<String, dynamic> d) => TaxiDriverName(
  id: _pflichtfeld(name, d, 'id'),
  name: d['name'] is String ? d['name'] as String : '',
  manager: d['manager'] == true,
  owner: d['owner'] == true,
  locked: d['locked'] == true,
);

TaxiManagedDevice _handy(String name, Map<String, dynamic> d) => TaxiManagedDevice(
  id: _pflichtfeld(name, d, 'id'),
  name: d['name'] is String ? d['name'] as String : '',
  driverId: d['driverId'] is String ? d['driverId'] as String : null,
  plate: d['plate'] is String ? d['plate'] as String : null,
  lastSeenAt: _zeit(d['lastSeenAt']),
  managerDevice: d['managerDevice'] == true,
  self: d['self'] == true,
);
