import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/register.dart';
import 'package:kasseneck_api/taxi.dart';

/// Anmeldung der Taxi-App (Backend-Spec 2026-12-18-taxi-anmeldung, Stufe 1): die Faelle des Vertrags-Exports
/// laufen durch den Client, dazu die Pruefungen vor dem Senden.

final Map<String, dynamic> _endpunkte =
    (jsonDecode(File('test/fixtures/taxi-antworten.json').readAsStringSync()) as Map<String, dynamic>)['endpoints']
        as Map<String, dynamic>;

List<Map<String, dynamic>> _faelle(String name) =>
    ((_endpunkte[name] as Map)['cases'] as List).cast<Map<String, dynamic>>();

Map<String, dynamic> _fall(String name, String fall) => _faelle(name).singleWhere((f) => f['case'] == fall);

const _geheimnis = 'EXAMPLE-GEHEIM-0123456789abcdef';
const _pin = '73918264';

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

TaxiDeviceClient _geraet(Map<String, dynamic> fall, List<http.Request> log, {Map<String, dynamic>? ausweis}) =>
    TaxiDeviceClient(
      ownerUid: ausweis?['ownerUid'] as String? ?? 'kw_betrieb1',
      deviceId: ausweis?['deviceId'] as String? ?? 'dev_taxi',
      deviceSecret: ausweis?['deviceSecret'] as String? ?? _geheimnis,
      httpClient: _antwortet(fall, log),
    );

TaxiSessionClient _sitzung(Map<String, dynamic> fall, List<http.Request> log, {String kasse = 'KASSE1'}) =>
    TaxiSessionClient(RegisterTransport(
      idToken: () async => 'EXAMPLE-ID-TOKEN',
      sessionId: () async => 'EXAMPLE-SITZUNG',
      cashregisterId: kasse,
      httpClient: _antwortet(fall, log),
    ));

Map<String, dynamic> _params(http.Request r) => (jsonDecode(r.body) as Map)['params'] as Map<String, dynamic>;

Matcher _mitCode(String code) => throwsA(isA<KasseneckApiError>().having((e) => e.code, 'code', code));

/// Faelle, die der Client so nie sendet (falsche Methode, fehlende Angaben, Vorabfrage des Browsers).
const _nieGesendet = {'get', 'data_missing', 'preflight_options', 'without_driver_invalid'};

void main() {
  group('Koppeln', () {
    test('deviceKind geht hinaus, Fahrer und Art kommen zurueck', () async {
      final fall = _fall('pairRegisterDevice', 'taxi_success');
      final log = <http.Request>[];
      final d = await RegisterClient(httpClient: _antwortet(fall, log))
          .pairRegisterDevice(code: 'EXMPXV29', label: 'Handy', deviceKind: 'taxi');
      expect(_params(log.single), {'code': 'EXMPXV29', 'label': 'Handy', 'deviceKind': 'taxi'});
      expect((d.deviceKind, d.driverName, d.cashregisterId), ('taxi', 'Ben Kellner', 'KASSE1'));
    });

    test('ohne deviceKind sendet die normale Kasse dasselbe wie bisher', () async {
      final fall = {..._fall('pairRegisterDevice', 'taxi_success')};
      final antwort = {...(fall['response'] as Map)};
      antwort['data'] = {...(antwort['data'] as Map)}
        ..remove('deviceKind')
        ..remove('driverName');
      final log = <http.Request>[];
      final d = await RegisterClient(httpClient: _antwortet({...fall, 'response': antwort}, log))
          .pairRegisterDevice(code: 'EXMPXV29');
      expect(_params(log.single), {'code': 'EXMPXV29'});
      expect((d.deviceKind, d.driverName), (null, null));
    });
  });

  group('Ausweis ist das Geraet', () {
    final aufrufe = <String, Future<Object?> Function(TaxiDeviceClient c, Map<String, dynamic> p)>{
      'checkTaxiPin': (c, p) => c.checkPin(p['pin'] as String? ?? ''),
      'openTaxiSession': (c, p) => c.openSession(pin: p['pin'] as String?, withoutDriver: p['withoutDriver'] == true),
      'unpairTaxiDevice': (c, p) async {
        await c.unpair(p['pin'] as String? ?? '');
        return true;
      },
    };

    for (final MapEntry(key: name, value: rufe) in aufrufe.entries) {
      test('$name: jeder Fall des Servers sendet genau die Angaben und wird richtig gelesen', () async {
        var erfolge = 0;
        var fehler = 0;
        for (final fall in _faelle(name).where((f) => !_nieGesendet.contains(f['case']))) {
          final p = (fall['params'] as Map).cast<String, dynamic>();
          final log = <http.Request>[];
          final c = _geraet(fall, log, ausweis: p);
          final antwort = fall['response'] as Map;
          if (antwort['status'] == 'success') {
            expect(await rufe(c, p), isNotNull, reason: '${fall['case']}');
            erfolge++;
          } else {
            await expectLater(rufe(c, p), _mitCode(antwort['code'] as String), reason: '${fall['case']}');
            expect(taxiErrorCodes, contains(antwort['code']), reason: '${fall['case']}');
            fehler++;
          }
          expect(log.single.url.toString(), 'https://kasse.kasseneck.at/api/v3/$name');
          expect(log.single.headers.containsKey('authorization'), isFalse);
          expect(_params(log.single), p, reason: '${fall['case']}');
        }
        expect(erfolge, greaterThanOrEqualTo(1));
        expect(fehler, greaterThanOrEqualTo(4));
      });
    }

    test('checkPin liefert den Namen, openSession Ausweis, Sitzung und Fahrer', () async {
      expect(await _geraet(_fall('checkTaxiPin', 'success'), []).checkPin('0001'), 'Anna Chef');
      final s = await _geraet(_fall('openTaxiSession', 'success'), []).openSession(pin: '0001');
      expect(s.customToken, startsWith('EXAMPLE-custom-token'));
      expect(s.sessionId, '11111111-2222-4333-8444-555555555555');
      expect(s.expiresAt, 1790409720000);
      expect(s.driver, const TaxiDriver(id: 'ru_chef', name: 'Anna Chef', manager: true));
    });

    test('openSession ohne PIN sendet kein Feld pin', () async {
      final log = <http.Request>[];
      await _geraet(_fall('openTaxiSession', 'code_success'), log).openSession();
      expect(_params(log.single).keys, ['ownerUid', 'deviceId', 'deviceSecret']);
    });

    test('ohne Fahrer: das Geraet ist angemeldet und heisst auch so; mit PIN zusammen geht es nicht hinaus', () async {
      final log = <http.Request>[];
      final c = _geraet(_fall('openTaxiSession', 'without_driver_success'), log);
      final s = await c.openSession(withoutDriver: true);
      expect(s.driver, const TaxiDriver(id: 'taxi_device_dev_taxi', name: 'Ohne Anmeldung', manager: false, anonymous: true));
      expect(s.driver == const TaxiDriver(id: 'taxi_device_dev_taxi', name: 'Ohne Anmeldung', manager: false), isFalse);
      await expectLater(c.openSession(pin: '0001', withoutDriver: true), throwsA(isA<KasseneckValidationError>()));
      expect(log, hasLength(1));
    });

    test('die Sperre nennt die Sekunden', () async {
      Object? fehler;
      try {
        await _geraet(_fall('checkTaxiPin', 'lock'), []).checkPin('0001');
      } catch (e) {
        fehler = e;
      }
      expect(registerErrorDetails(fehler).retryAfterSec, greaterThan(0));
    });

    test('Leeres wird vor dem Senden abgewiesen; Geheimnis und PIN stehen in keiner Meldung', () async {
      final log = <http.Request>[];
      final fall = _fall('checkTaxiPin', 'pin_wrong');
      final meldungen = <String>[];
      Future<void> scheitert(Future<Object?> Function() f) async {
        try {
          await f();
          fail('haette scheitern muessen');
        } on KasseneckValidationError catch (e) {
          meldungen.add('$e');
        } on KasseneckApiError catch (e) {
          meldungen.add('$e ${e.details}');
        }
      }

      final gut = _geraet(fall, log);
      await scheitert(() => gut.checkPin(''));
      await scheitert(() => gut.checkPin('  '));
      await scheitert(() => gut.openSession(pin: ' '));
      await scheitert(() async => gut.unpair(''));
      for (final feld in ['ownerUid', 'deviceId', 'deviceSecret']) {
        await scheitert(() => _geraet(fall, log, ausweis: {feld: ' '}).checkPin(_pin));
      }
      expect(log, isEmpty);
      await scheitert(() => gut.checkPin(_pin));
      expect(log, hasLength(1));
      expect(meldungen, hasLength(8));
      for (final m in meldungen) {
        expect(m, allOf(isNot(contains(_geheimnis)), isNot(contains(_pin))));
      }
    });

    test('eine unvollstaendige Antwort ist ein Fehler, nie eine halbe Anmeldung', () async {
      final voll = _fall('openTaxiSession', 'success');
      final daten = (voll['response'] as Map)['data'] as Map;
      for (final feld in ['customToken', 'sessionId', 'expiresAt', 'driver']) {
        final rest = {...daten}..remove(feld);
        final fall = {...voll, 'response': {...(voll['response'] as Map), 'data': rest}};
        await expectLater(
          _geraet(fall, []).openSession(pin: '0001'),
          throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'response')),
          reason: feld,
        );
      }
      final ohneId = {
        ...voll,
        'response': {
          ...(voll['response'] as Map),
          'data': {...daten, 'driver': {'name': 'Anna Chef', 'manager': true}},
        },
      };
      await expectLater(_geraet(ohneId, []).openSession(pin: '0001'), throwsA(isA<KasseneckValidationError>()));
    });
  });

  group('Ausweis ist die Anmeldung', () {
    final aufrufe = <String, Future<Object?> Function(TaxiSessionClient c, Map<String, dynamic> p)>{
      'activateTaxiSession': (c, p) => c.activate(),
      'getTaxiContext': (c, p) => c.context(),
      'reportTaxiDuty': (c, p) => c.reportDuty(
          plate: p['plate'] as String?, vehicleId: p['vehicleId'] as String?, vehicleName: p['vehicleName'] as String?, app: p['app'] as String?),
      'closeTaxiSession': (c, p) async {
        await c.close();
        return true;
      },
      'changeTaxiPin': (c, p) async {
        await c.changePin(current: p['pin'] as String, next: p['newPin'] as String);
        return true;
      },
    };

    for (final MapEntry(key: name, value: rufe) in aufrufe.entries) {
      test('$name: Kopf, Kasse und jeder Fall des Servers', () async {
        var gelaufen = 0;
        for (final fall in _faelle(name).where((f) => !_nieGesendet.contains(f['case']))) {
          final p = (fall['params'] as Map).cast<String, dynamic>();
          final log = <http.Request>[];
          final c = _sitzung(fall, log, kasse: p['cashregisterId'] as String);
          final antwort = fall['response'] as Map;
          if (antwort['status'] == 'success') {
            expect(await rufe(c, p), isNotNull);
          } else {
            await expectLater(rufe(c, p), _mitCode(antwort['code'] as String), reason: '${fall['case']}');
          }
          final r = log.single;
          expect(r.url.toString(), 'https://kasse.kasseneck.at/api/v3/$name');
          expect(r.headers['authorization'], 'Bearer EXAMPLE-ID-TOKEN');
          expect(r.headers['register-session'], 'EXAMPLE-SITZUNG');
          expect(_params(r), p, reason: '${fall['case']}');
          gelaufen++;
        }
        expect(gelaufen, greaterThanOrEqualTo(6));
      });
    }

    test('gelesene Werte', () async {
      const ben = TaxiDriver(id: 'ru_kellner', name: 'Ben Kellner', manager: false);
      expect(await _sitzung(_fall('activateTaxiSession', 'success_already'), []).activate(), ben);
      final k = await _sitzung(_fall('getTaxiContext', 'success_already'), []).context();
      expect((k.ownerUid, k.company, k.cashregisterId, k.deviceId, k.driver, k.severalDrivers),
          ('kw_betrieb1', 'Café Welt', 'KASSE1', 'dev_taxi', ben, true));
      final d = await _sitzung(_fall('reportTaxiDuty', 'success'), []).reportDuty(plate: 'SL-5678TX');
      expect((d.driver, d.severalDrivers, d.bookedCars, d.activeCars, d.pinLength), (ben, true, 2, 1, 4));
    });

    test('getTaxiContext: Chef-Handy verwaltet, Fahrer-Handy nicht, aelterer Server ohne die Felder auch nicht', () async {
      final chef = await _sitzung(_fall('getTaxiContext', 'success_manager_phone'), []).context();
      expect((chef.canManage, chef.driverCount, chef.bookedCars, chef.requestedCars), (true, 5, 2, null));
      final fahrer = await _sitzung(_fall('getTaxiContext', 'success_already'), []).context();
      expect((fahrer.canManage, fahrer.driverCount, fahrer.bookedCars, fahrer.requestedCars), (false, null, 2, null));

      final voll = _fall('getTaxiContext', 'success');
      final daten = {...((voll['response'] as Map)['data'] as Map)}
        ..remove('canManage')
        ..remove('bookedCars')
        ..remove('requestedCars');
      final alt = {...voll, 'response': {...(voll['response'] as Map), 'data': daten}};
      final k = await _sitzung(alt, []).context();
      expect((k.canManage, k.driverCount, k.bookedCars, k.requestedCars), (false, null, 0, null));

      final offen = {...daten, 'requestedCars': 3};
      final mitAnfrage = {...voll, 'response': {...(voll['response'] as Map), 'data': offen}};
      expect((await _sitzung(mitAnfrage, []).context()).requestedCars, 3);
    });

    test('welches Auto bei gleichem Kennzeichen: Kennung und Name gehen mit, ohne sie ist die Anfrage wie bisher', () async {
      for (final (kennung, name, soll) in [
        ('auto_2', 'Kombi', {'vehicleId': 'auto_2', 'vehicleName': 'Kombi'}),
        ('auto_2', null, {'vehicleId': 'auto_2'}),
        (null, null, <String, dynamic>{}),
      ]) {
        final log = <http.Request>[];
        await _sitzung(_fall('reportTaxiDuty', 'success'), log).reportDuty(plate: 'SL-1234TX', vehicleId: kennung, vehicleName: name);
        expect(_params(log.single), {'cashregisterId': 'KASSE1', 'plate': 'SL-1234TX', ...soll});
      }
    });

    test('platesInUse: was gerade an anderen Geraeten faehrt; fehlt es (aelterer Server) oder ist es unbrauchbar, leer', () async {
      final voll = _fall('reportTaxiDuty', 'success');
      for (final (wert, soll) in [
        (['SL-1234TX', 'SL-9012TX'], ['SL-1234TX', 'SL-9012TX']),
        (['SL-1234TX', 7, null], ['SL-1234TX']),
        (null, <String>[]),
        ('SL-1234TX', <String>[]),
      ]) {
        final daten = {...((voll['response'] as Map)['data'] as Map), 'platesInUse': wert};
        if (wert == null) daten.remove('platesInUse');
        final fall = {...voll, 'response': {...(voll['response'] as Map), 'data': daten}};
        expect((await _sitzung(fall, []).reportDuty()).platesInUse, soll, reason: '$wert');
      }
    });

    test('pinLength fehlt (aelterer Server), ist null oder unbrauchbar: null, dann bestaetigt der Fahrer selbst', () async {
      final voll = _fall('reportTaxiDuty', 'success');
      for (final wert in [null, '4', 0, 4.5]) {
        final daten = {...((voll['response'] as Map)['data'] as Map), 'pinLength': wert};
        if (wert == null) daten.remove('pinLength');
        final fall = {...voll, 'response': {...(voll['response'] as Map), 'data': daten}};
        expect((await _sitzung(fall, []).reportDuty()).pinLength, isNull, reason: '$wert');
      }
    });

    test('PIN aendern: Leeres geht nicht hinaus, keine PIN steht in einer Meldung', () async {
      final log = <http.Request>[];
      final c = _sitzung(_fall('changeTaxiPin', 'pin_taken'), log);
      for (final (alt, neu) in [('', _pin), (' ', _pin), (_pin, ''), (_pin, '  ')]) {
        await expectLater(c.changePin(current: alt, next: neu),
            throwsA(isA<KasseneckValidationError>().having((e) => '$e', 'Text', isNot(contains(_pin)))));
      }
      expect(log, isEmpty);
      await expectLater(c.changePin(current: _pin, next: '00017391'),
          throwsA(isA<KasseneckApiError>().having((e) => '$e ${e.details}', 'Text', allOf(isNot(contains(_pin)), isNot(contains('00017391'))))));
    });

    test('ohne Fahrer in der Antwort ist sie ein Fehler', () async {
      for (final name in ['activateTaxiSession', 'getTaxiContext', 'reportTaxiDuty']) {
        final voll = _fall(name, 'success');
        final daten = {...((voll['response'] as Map)['data'] as Map)}..remove('driver');
        final fall = {...voll, 'response': {...(voll['response'] as Map), 'data': daten}};
        await expectLater(aufrufe[name]!(_sitzung(fall, []), const {}), throwsA(isA<KasseneckValidationError>()), reason: name);
      }
    });
  });

  test('taxiPinLength liest die Laenge aus „PIN noetig“ und „PIN falsch“, sonst null', () async {
    Future<int?> laenge(String fall) async {
      try {
        await _geraet(_fall('openTaxiSession', fall), []).openSession(pin: '0001');
      } catch (e) {
        return taxiPinLength(e);
      }
      return fail('haette scheitern muessen');
    }

    expect(await laenge('pin_missing'), 4);
    expect(await laenge('pin_wrong'), 4);
    expect(await laenge('device_unknown'), isNull);
    expect(taxiPinLength(const SocketException('aus')), isNull);
    expect(taxiPinLength(null), isNull);

    // Beim Aendern: so viele Stellen braucht die neue PIN.
    final absage = await _sitzung(_fall('changeTaxiPin', 'pin_new_invalid'), [])
        .changePin(current: '0001', next: '12')
        .then<Object?>((_) => null, onError: (Object e) => e);
    expect(taxiPinLength(absage), 4);
  });

  test('taxiErrorCodes: genau die Codes, mit denen diese Aufrufe antworten', () {
    final codes = <String>{
      for (final name in _endpunkte.keys)
        for (final f in _faelle(name))
          if ((f['response'] as Map)['status'] == 'error') (f['response'] as Map)['code'] as String,
    };
    // Diese gibt es nur als Ausfall; der Vertrags-Export stellt sie nicht nach.
    const nurAusfall = {'server_error', 'register_user_only', 'register_user_not_found', 'user_disabled'};
    expect(codes.difference(taxiErrorCodes.toSet()), isEmpty);
    // Diese nennt der Server (KASSEN_FEHLERCODES in functions-kasse/taxi-chef-endpoints.js),
    // der Export hat aber keinen Fall dafuer.
    const ohnePruefFall = {'last_manager'};
    expect(taxiErrorCodes.toSet().difference(codes), {...nurAusfall, ...ohnePruefFall});
  });
}
