import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/register.dart';
import 'package:kasseneck_api/taxi.dart';

/// Verwaltung am Chef-Handy (Backend-Spec 2026-12-29-taxi-chef-verwaltung): die Faelle des Vertrags-Exports laufen
/// durch den Client, dazu die Pruefungen vor dem Senden und die Geheimnisse (PIN, Code).

final Map<String, dynamic> _endpunkte =
    (jsonDecode(File('test/fixtures/taxi-antworten.json').readAsStringSync()) as Map<String, dynamic>)['endpoints']
        as Map<String, dynamic>;

List<Map<String, dynamic>> _faelle(String name) =>
    ((_endpunkte[name] as Map)['cases'] as List).cast<Map<String, dynamic>>();

Map<String, dynamic> _fall(String name, String fall) => _faelle(name).singleWhere((f) => f['case'] == fall);

const _pin = '4821';
const _code = 'K7QM4XP2';

http.Client _antwortet(Map<String, dynamic> fall, List<http.Request> log) => MockClient((request) async {
  log.add(request);
  return http.Response.bytes(
    utf8.encode(jsonEncode(fall['response'])),
    fall['httpStatus'] as int,
    headers: {
      'content-type': 'application/json',
      for (final e in (fall['headers'] as Map).cast<String, String>().entries) e.key.toLowerCase(): e.value,
    },
  );
});

TaxiManagerClient _chef(Map<String, dynamic> fall, List<http.Request> log, {String kasse = 'KASSE1'}) =>
    TaxiManagerClient(RegisterTransport(
      idToken: () async => 'EXAMPLE-ID-TOKEN',
      sessionId: () async => 'EXAMPLE-SITZUNG',
      cashregisterId: kasse,
      httpClient: _antwortet(fall, log),
    ));

Map<String, dynamic> _params(http.Request r) => (jsonDecode(r.body) as Map)['params'] as Map<String, dynamic>;

Matcher _mitCode(String code) => throwsA(isA<KasseneckApiError>().having((e) => e.code, 'code', code));

/// Faelle, die der Client so nie sendet (falsche Methode, fehlende Angaben, Vorabfrage des Browsers) oder schon vor dem
/// Senden abweist (Werte, die der Server als ungueltig kennt).
const _nieGesendet = {'get', 'data_missing', 'preflight_options', 'days_invalid', 'number_invalid'};

void main() {
  final aufrufe = <String, Future<Object?> Function(TaxiManagerClient c, Map<String, dynamic> p)>{
    'listTaxiDrivers': (c, p) => c.drivers(),
    'saveTaxiDriver': (c, p) => c.saveDriver(
        id: p['id'] as String?,
        name: p['name'] as String,
        manager: p['manager'] as bool,
        locked: p['locked'] as bool?,
        pin: p['pin'] as String?),
    'deleteTaxiDriver': (c, p) async {
      await c.deleteDriver(p['id'] as String);
      return true;
    },
    'resetTaxiDriverPin': (c, p) async => (await c.resetDriverPin(p['id'] as String, pin: p['pin'] as String?)) ?? 'keine',
    'createTaxiDeviceCode': (c, p) => c.createDeviceCode(days: p['days'] as int, driverId: p['driverId'] as String?),
    'listTaxiDevices': (c, p) => c.devices(),
    'removeTaxiDevice': (c, p) async {
      await c.removeDevice(p['deviceId'] as String);
      return true;
    },
    'requestTaxiCars': (c, p) => c.requestCars(p['cars'] as int),
    'checkTaxiOwnerPin': (c, p) async {
      await c.checkOwnerPin(p['pin'] as String);
      return true;
    },
  };

  group('jeder Fall des Servers', () {
    for (final MapEntry(key: name, value: rufe) in aufrufe.entries) {
      test('$name: Adresse, Kopf, Angaben und Lesen der Antwort', () async {
        var erfolge = 0;
        var fehler = 0;
        for (final fall in _faelle(name).where((f) => !_nieGesendet.contains(f['case']))) {
          final p = (fall['params'] as Map).cast<String, dynamic>();
          final log = <http.Request>[];
          final c = _chef(fall, log, kasse: p['cashregisterId'] as String);
          final antwort = fall['response'] as Map;
          final gesendet = {...p}..remove('cashregisterId');
          if (antwort['status'] == 'success') {
            expect(await rufe(c, gesendet), isNotNull, reason: '${fall['case']}');
            erfolge++;
          } else {
            await expectLater(rufe(c, gesendet), _mitCode(antwort['code'] as String), reason: '${fall['case']}');
            expect(taxiErrorCodes, contains(antwort['code']), reason: '${fall['case']}');
            fehler++;
          }
          final r = log.single;
          expect(r.url.toString(), 'https://kasse.kasseneck.at/api/v3/$name');
          expect(r.headers['authorization'], 'Bearer EXAMPLE-ID-TOKEN');
          expect(r.headers['register-session'], 'EXAMPLE-SITZUNG');
          expect(_params(r), p, reason: '${fall['case']}');
        }
        expect(erfolge, 1);
        expect(fehler, greaterThanOrEqualTo(6));
      });
    }

    test('ein Fahrer-Handy bekommt manager_only, nie ein Ergebnis', () async {
      for (final name in aufrufe.keys) {
        for (final fall in ['driver_phone', 'no_manager_phone']) {
          final f = _fall(name, fall);
          final p = {...(f['params'] as Map).cast<String, dynamic>()}..remove('cashregisterId');
          await expectLater(aufrufe[name]!(_chef(f, [], kasse: 'KASSE1'), p), _mitCode('manager_only'), reason: '$name $fall');
        }
      }
    });
  });

  group('Antworten', () {
    test('Fahrer: PIN null bleibt null, Rollen und Sperre werden gelesen', () async {
      final liste = await _chef(_fall('listTaxiDrivers', 'success'), []).drivers();
      expect(liste, hasLength(6));
      expect((liste.first.id, liste.first.name, liste.first.manager, liste.first.owner, liste.first.locked, liste.first.pin),
          ('ru_chef', 'Anna Chef', true, true, false, null));
      expect(liste[2].locked, isTrue);
    });

    test('eine PIN in der Liste wird gelesen und steht in keiner toString', () async {
      final fall = {
        ..._fall('listTaxiDrivers', 'success'),
        'response': {
          'status': 'success',
          'message': '',
          'data': {
            'drivers': [
              {'id': 'ru_a', 'name': 'Anna Chef', 'manager': true, 'owner': true, 'locked': false, 'pin': _pin},
            ],
          },
        },
      };
      final d = (await _chef(fall, []).drivers()).single;
      expect(d.pin, _pin);
      expect('$d', allOf(isNot(contains(_pin)), contains('ru_a')));
    });

    test('gespeicherter Fahrer: id und Zufalls-PIN, toString ohne PIN', () async {
      final fall = {
        ..._fall('saveTaxiDriver', 'success'),
        'response': {'status': 'success', 'message': '', 'data': {'id': 'auto1', 'pin': _pin}},
      };
      final s = await _chef(fall, []).saveDriver(name: 'Hanna Probe', manager: false);
      expect((s.id, s.pin), ('auto1', _pin));
      expect('$s', allOf(isNot(contains(_pin)), contains('auto1')));
      final ohne = await _chef(_fall('saveTaxiDriver', 'success'), []).saveDriver(name: 'Hanna Probe', manager: false, pin: '0011');
      expect(ohne.pin, isNull);
    });

    test('resetDriverPin liefert die Zufalls-PIN oder null', () async {
      final fall = {
        ..._fall('resetTaxiDriverPin', 'success'),
        'response': {'status': 'success', 'message': '', 'data': {'pin': _pin}},
      };
      expect(await _chef(fall, []).resetDriverPin('ru_kellner', endSession: true), _pin);
      expect(await _chef(_fall('resetTaxiDriverPin', 'success'), []).resetDriverPin('ru_kellner', pin: '0011'), isNull);
    });

    test('resetDriverPin und endSession gehen nur hinaus, wenn gesetzt', () async {
      final log = <http.Request>[];
      await _chef(_fall('resetTaxiDriverPin', 'success'), log).resetDriverPin('ru_kellner');
      await _chef(_fall('resetTaxiDriverPin', 'success'), log).resetDriverPin('ru_kellner', endSession: true);
      expect(_params(log[0]), {'cashregisterId': 'KASSE1', 'id': 'ru_kellner'});
      expect(_params(log[1]), {'cashregisterId': 'KASSE1', 'id': 'ru_kellner', 'endSession': true});
    });

    test('Code: Ablauf als UTC-Zeit aus Millisekunden, toString ohne Code', () async {
      final fall = {
        ..._fall('createTaxiDeviceCode', 'success'),
        'response': {'status': 'success', 'message': '', 'data': {'code': _code, 'expiresAt': 1790496000000}},
      };
      final c = await _chef(fall, []).createDeviceCode(days: 14, driverId: 'ru_chef');
      expect(c.code, _code);
      expect(c.expiresAt, DateTime.fromMillisecondsSinceEpoch(1790496000000, isUtc: true));
      expect(c.expiresAt.isUtc, isTrue);
      expect('$c', isNot(contains(_code)));
    });

    test('driverId geht nur mit, wenn gesetzt', () async {
      final log = <http.Request>[];
      await _chef(_fall('createTaxiDeviceCode', 'success'), log).createDeviceCode(days: 14, driverId: 'ru_chef');
      expect(_params(log.single), {'cashregisterId': 'KASSE1', 'days': 14, 'driverId': 'ru_chef'});
    });

    test('Handys und Fahrer-Namen; ohne drivers (aelterer Server) eine leere Liste', () async {
      final l = await _chef(_fall('listTaxiDevices', 'success'), []).devices();
      expect(l.devices, hasLength(2));
      expect(l.drivers, hasLength(6));
      expect((l.drivers[1].id, l.drivers[1].name, l.drivers[1].manager, l.drivers[1].owner, l.drivers[1].locked),
          ('ru_kellner', 'Ben Kellner', false, false, false));
      final h = l.devices.first;
      expect((h.id, h.name, h.driverId, h.plate, h.managerDevice, h.self), ('dev_taxi', 'Handy', 'ru_chef', 'SL-1234TX', true, true));
      expect(h.lastSeenAt, DateTime.fromMillisecondsSinceEpoch(1790323200000, isUtc: true));
      expect((l.devices[1].driverId, l.devices[1].plate), (null, null));

      final alt = _fall('listTaxiDevices', 'success');
      final daten = {...((alt['response'] as Map)['data'] as Map)}..remove('drivers');
      final ohne = await _chef({
        ...alt,
        'response': {'status': 'success', 'message': '', 'data': daten},
      }, []).devices();
      expect(ohne.drivers, isEmpty);
      expect(ohne.devices, hasLength(2));
    });

    test('ein Handy ohne lesbare Zeit hat lastSeenAt null', () async {
      final fall = {
        ..._fall('listTaxiDevices', 'success'),
        'response': {
          'status': 'success',
          'message': '',
          'data': {
            'devices': [
              {'id': 'd1', 'name': 'Handy', 'driverId': null, 'plate': null, 'lastSeenAt': 'gestern', 'managerDevice': false, 'self': false},
            ],
          },
        },
      };
      final l = await _chef(fall, []).devices();
      expect(l.devices.single.lastSeenAt, isNull);
      expect(l.drivers, isEmpty);
    });

    test('Autos: gebucht, beantragt, Zeit in UTC', () async {
      final r = await _chef(_fall('requestTaxiCars', 'success'), []).requestCars(3);
      expect((r.bookedCars, r.requestedCars), (2, 3));
      expect(r.requestedAt, DateTime.fromMillisecondsSinceEpoch(1790409600000, isUtc: true));
    });

    test('unvollstaendige Antworten sind ein Fehler, nie ein halbes Ergebnis', () async {
      Future<void> kaputt(String name, Map<String, dynamic> daten, Future<Object?> Function(TaxiManagerClient) f) async {
        final fall = {
          ..._fall(name, 'success'),
          'response': {'status': 'success', 'message': '', 'data': daten},
        };
        await expectLater(f(_chef(fall, [])), throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'response')), reason: name);
      }

      await kaputt('listTaxiDrivers', {}, (c) => c.drivers());
      await kaputt('listTaxiDrivers', {'drivers': [{'name': 'ohne id'}]}, (c) => c.drivers());
      await kaputt('saveTaxiDriver', {}, (c) => c.saveDriver(name: 'A', manager: false));
      await kaputt('createTaxiDeviceCode', {'code': _code}, (c) => c.createDeviceCode(days: 1));
      await kaputt('createTaxiDeviceCode', {'expiresAt': 1}, (c) => c.createDeviceCode(days: 1));
      await kaputt('listTaxiDevices', {}, (c) => c.devices());
      await kaputt('listTaxiDevices', {'drivers': []}, (c) => c.devices());
      await kaputt('listTaxiDevices', {'devices': [{'name': 'ohne id'}]}, (c) => c.devices());
      await kaputt('requestTaxiCars', {'bookedCars': 2}, (c) => c.requestCars(3));
    });
  });

  group('Inhaber-PIN', () {
    test('eine PIN mit anderer Laenge als 4 geht unveraendert hinaus, wie bei der Anmeldung', () async {
      for (final pin in ['123456', '12', '0001']) {
        final log = <http.Request>[];
        await _chef(_fall('checkTaxiOwnerPin', 'success'), log).checkOwnerPin(pin);
        expect(_params(log.single)['pin'], pin);
      }
    });
  });

  group('Sperre', () {
    test('too_many_attempts nennt die Sekunden', () async {
      Object? fehler;
      try {
        await _chef(_fall('checkTaxiOwnerPin', 'lock'), []).checkOwnerPin('0001');
      } catch (e) {
        fehler = e;
      }
      expect(fehler, isA<KasseneckApiError>().having((e) => e.code, 'code', 'too_many_attempts'));
      expect((fehler as KasseneckApiError).details['retryAfterSec'], 25);
      expect(registerErrorDetails(fehler).retryAfterSec, 25);
    });
  });

  group('vor dem Senden abgewiesen', () {
    final fall = _fall('saveTaxiDriver', 'success');
    final meldungen = <String>[];

    Future<void> weist(Future<Object?> Function(TaxiManagerClient) f, List<http.Request> log) async {
      try {
        await f(_chef(fall, log));
        fail('haette scheitern muessen');
      } on KasseneckValidationError catch (e) {
        expect(e.kind, 'request');
        meldungen.add('$e ${e.reason}');
      }
    }

    test('jede Regel, ohne dass etwas hinausgeht; keine PIN und kein Code in der Meldung', () async {
      final log = <http.Request>[];
      await weist((c) => c.saveDriver(name: '', manager: false), log);
      await weist((c) => c.saveDriver(name: '  ', manager: false), log);
      await weist((c) => c.saveDriver(name: 'Anna', manager: false, pin: _pin.substring(0, 3)), log);
      await weist((c) => c.saveDriver(name: 'Anna', manager: false, pin: '${_pin}5'), log);
      await weist((c) => c.saveDriver(name: 'Anna', manager: false, pin: '48a1'), log);
      await weist((c) => c.saveDriver(id: 'ru_x', name: 'Anna', manager: false, pin: _pin), log);
      await weist((c) => c.saveDriver(id: ' ', name: 'Anna', manager: false), log);
      await weist((c) => c.deleteDriver(''), log);
      await weist((c) => c.resetDriverPin(' '), log);
      await weist((c) => c.resetDriverPin('ru_x', pin: '12'), log);
      await weist((c) => c.createDeviceCode(days: 3), log);
      await weist((c) => c.createDeviceCode(days: 0), log);
      await weist((c) => c.createDeviceCode(days: 14), log);
      await weist((c) => c.createDeviceCode(days: 14, driverId: ' '), log);
      await weist((c) => c.removeDevice(''), log);
      await weist((c) => c.requestCars(0), log);
      await weist((c) => c.requestCars(-1), log);
      await weist((c) => c.checkOwnerPin(''), log);
      await weist((c) => c.checkOwnerPin('12a45'), log);
      await weist((c) => c.checkOwnerPin(' 123'), log);
      expect(log, isEmpty);
      expect(meldungen, hasLength(20));
      for (final m in meldungen) {
        expect(m, allOf(isNot(contains(_pin)), isNot(contains(_code)), isNot(contains('48a1'))));
      }
    });

    test('gueltige Randwerte gehen hinaus', () async {
      final log = <http.Request>[];
      await _chef(fall, log).saveDriver(name: 'Anna', manager: true, locked: false, pin: '0001');
      await _chef(_fall('createTaxiDeviceCode', 'success'), log).createDeviceCode(days: 1);
      await _chef(_fall('requestTaxiCars', 'success'), log).requestCars(1);
      expect(log, hasLength(3));
      expect(_params(log[0]), {'cashregisterId': 'KASSE1', 'name': 'Anna', 'manager': true, 'locked': false, 'pin': '0001'});
    });
  });

  group('keine PIN, kein Code in Fehlern des Servers', () {
    test('die Ausnahme zu pin_taken traegt nur, was der Server sagte', () async {
      Object? fehler;
      try {
        await _chef(_fall('saveTaxiDriver', 'pin_taken'), []).saveDriver(name: 'Hanna Probe', manager: false, pin: '0002');
      } catch (e) {
        fehler = e;
      }
      expect(fehler, isA<KasseneckApiError>().having((e) => e.code, 'code', 'pin_not_available'));
    });
  });
}
