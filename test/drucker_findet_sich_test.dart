import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/pos.dart';
import 'package:kasseneck_api/register.dart';

/// Drucker findet sich (Backend-Spec 2026-12-11-drucker-findet-sich, keck#1178),
/// Zwilling von npm 1.52.0 (`test/drucker-findet-sich.test.ts` und die
/// Druckerfaelle in `test/kasse-v3.test.ts`): Installationskennung und
/// Uebernahme beim Koppeln, `reportMyPrinterAddress`, die Kennung des Druckers
/// in den Geraete-Einstellungen und der Betriebs-Schalter
/// `printerSuggestionOff`. Namen und Werte kommen aus dem Vertrags-Export,
/// nicht aus der Umsetzung.

Map<String, dynamic> _json(String pfad) => jsonDecode(File(pfad).readAsStringSync()) as Map<String, dynamic>;

final _kasse = _json('test/fixtures/vertrag/v3/antworten/kasse.json')['endpoints'] as Map<String, dynamic>;
final _vokabular = _json('test/fixtures/vertrag/v3/v3-vokabular.json');
final _surface = _json('test/fixtures/vertrag/surface.json')['pos'] as Map<String, dynamic>;

/// Die Faelle eines Endpunkts, die der Client senden kann (POST, Parameter als Objekt).
List<Map<String, dynamic>> _faelle(String endpunkt) => ((_kasse[endpunkt] as Map)['cases'] as List)
    .cast<Map<String, dynamic>>()
    .where((f) => f['method'] == 'POST' && f['params'] is Map && !(f['params'] as Map).containsKey(r'$body'))
    .toList();

Map<String, dynamic> _fall(String endpunkt, String name) =>
    ((_kasse[endpunkt] as Map)['cases'] as List).cast<Map<String, dynamic>>().firstWhere((f) => f['case'] == name);

const _geheimnis = 'EXAMPLE-GEHEIM-0123456789abcdef';
const _installation = '3f6c2a9e-8b1d-4c7a-9e2f-5a0b1c2d3e4f';
final _serie64 = 'X' * 64;

/// Ein RegisterClient, der jede Anfrage mit dem Fall beantwortet.
RegisterClient _client(Map<String, dynamic> fall, List<http.Request> log) => RegisterClient(
      httpClient: MockClient((request) async {
        log.add(request);
        return http.Response.bytes(
          utf8.encode(jsonEncode(fall['response'])),
          fall['httpStatus'] as int,
          headers: {
            'content-type': 'application/json',
            for (final e in (fall['headers'] as Map).cast<String, String>().entries) e.key.toLowerCase(): e.value,
          },
        );
      }),
    );

/// Derselbe Fall mit anderer `data` in der Erfolgsantwort.
Map<String, dynamic> _mitDaten(Map<String, dynamic> fall, Object? daten) => {
      ...fall,
      'response': {'status': 'success', 'message': '', 'data': daten},
    };

Map<String, dynamic> _params(http.Request r) => (jsonDecode(r.body) as Map)['params'] as Map<String, dynamic>;

Future<ReportedPrinterAddress> _melden(
  RegisterClient c, {
  String ownerUid = 'kw_betrieb1',
  String deviceId = 'dev_pin',
  String secret = _geheimnis,
  String serial = 'X5ZT000123',
  String host = '192.168.1.60',
  int port = 9100,
}) =>
    c.reportMyPrinterAddress(
      ownerUid: ownerUid,
      deviceId: deviceId,
      deviceSecret: secret,
      serial: serial,
      host: host,
      port: port,
    );

/// Einstellungs-Client, dessen Server immer mit [daten] antwortet.
({PosSettingsClient client, List<http.Request> log}) _einstellungen(Map<String, dynamic> daten) {
  final log = <http.Request>[];
  final client = PosSettingsClient(
    RegisterTransport(
      idToken: () async => 'id-token',
      sessionId: () async => 'sess-1',
      cashregisterId: 'KASSE1',
      httpClient: MockClient((request) async {
        log.add(request);
        return http.Response.bytes(
          utf8.encode(jsonEncode({'status': 'success', 'message': '', 'data': daten})),
          200,
          headers: {'content-type': 'application/json', 'kasseneck-api-version': 'v3'},
        );
      }),
    ),
    deviceId: 'dev_pin',
  );
  return (client: client, log: log);
}

Matcher _anfragefehler(String pfad) => throwsA(
      isA<KasseneckValidationError>()
          .having((e) => e.kind, 'kind', 'request')
          .having((e) => e.reason, 'reason', contains(pfad)),
    );

void main() {
  group('pairRegisterDevice: Installation und Uebernahme', () {
    test('jede Erfolgsantwort traegt inherited; ohne Uebernahme null', () async {
      var gelaufen = 0;
      for (final f in _faelle('pairRegisterDevice').where((f) => f['response']['status'] == 'success')) {
        expect((f['response']['data'] as Map).containsKey('inherited'), isTrue, reason: f['case']);
        final p = f['params'] as Map;
        final geraet = await _client(f, []).pairRegisterDevice(
          code: p['code'] as String,
          label: p['label'] as String?,
          takeover: p['takeover'] == true,
        );
        expect(geraet.inherited, isNull, reason: f['case']);
        gelaufen++;
      }
      expect(gelaufen, greaterThanOrEqualTo(4));
    });

    test('inherited liest printer und all wie im Vokabular, ein neuer Text kommt durch, alles andere ist null',
        () async {
      final f = _fall('pairRegisterDevice', 'success');
      final werte = ((_vokabular['schemas'] as Map)['pairRegisterDevice']['werte']['inherited'] as Map).values.toList();
      expect(werte, ['printer', 'all']);
      expect(pairingInherited, werte);
      final daten = Map<String, dynamic>.from(f['response']['data'] as Map);
      Future<String?> lesen(Map<String, dynamic> d) async =>
          (await _client(_mitDaten(f, d), []).pairRegisterDevice(code: 'EXMPXV29')).inherited;
      for (final w in werte) {
        expect(await lesen({...daten, 'inherited': w}), w);
      }
      // Ein kuenftiger Wert des Servers bleibt lesbar; er bricht die Kopplung nie ab.
      expect(await lesen({...daten, 'inherited': 'terminal'}), 'terminal');
      final ohne = {...daten}..remove('inherited');
      for (final kaputt in <Object?>[null, 7, '', true, ['printer'], {'printer': true}]) {
        expect(await lesen({...ohne, 'inherited': kaputt}), isNull, reason: '$kaputt');
      }
      expect(await lesen(ohne), isNull);
    });

    test('installationId geht nur mit, wenn sie uebergeben ist, und unveraendert', () async {
      final f = _fall('pairRegisterDevice', 'success_lowercase');
      final mit = <http.Request>[];
      await _client(f, mit).pairRegisterDevice(code: ' exmpxv29 ', installationId: _installation);
      expect(_params(mit.single), {'code': ' exmpxv29 ', 'installationId': _installation});
      final ohne = <http.Request>[];
      await _client(f, ohne).pairRegisterDevice(code: ' exmpxv29 ');
      expect(_params(ohne.single).containsKey('installationId'), isFalse);
      // Die Form prueft der Server (er uebergeht eine falsche still); das Paket schickt sie wie uebergeben.
      final schief = <http.Request>[];
      await _client(f, schief).pairRegisterDevice(code: ' exmpxv29 ', installationId: 'keine-uuid');
      expect(_params(schief.single)['installationId'], 'keine-uuid');
    });
  });

  group('reportMyPrinterAddress', () {
    test('jeder Erfolgsfall sendet genau Ausweis, Seriennummer und Adresse und liest changed und devices', () async {
      var gelaufen = 0;
      for (final f in _faelle('reportMyPrinterAddress').where((f) => f['response']['status'] == 'success')) {
        final log = <http.Request>[];
        final p = (f['params'] as Map).cast<String, dynamic>();
        final r = await _melden(
          _client(f, log),
          ownerUid: p['ownerUid'],
          deviceId: p['deviceId'],
          secret: p['deviceSecret'],
          serial: p['serial'],
          host: p['host'],
          port: p['port'],
        );
        final daten = f['response']['data'] as Map;
        expect(r, ReportedPrinterAddress(changed: daten['changed'] as bool, devices: daten['devices'] as int),
            reason: f['case']);
        expect(log, hasLength(1));
        expect(log.single.url.toString(), 'https://kasse.kasseneck.at/api/v3/reportMyPrinterAddress');
        // Die Seriennummer geht wie uebergeben hinaus (der Server vergleicht ohne Gross/klein und Leerzeichen).
        expect(_params(log.single), p, reason: f['case']);
        gelaufen++;
      }
      expect(gelaufen, greaterThanOrEqualTo(2));
      // devices zaehlt das meldende Geraet mit: zwei Geraete an diesem Drucker, beide umgestellt.
      expect(_fall('reportMyPrinterAddress', 'success_changed')['response']['data'], {'changed': true, 'devices': 2});
      expect(_fall('reportMyPrinterAddress', 'success_changed')['params']['serial'], 'x5zt 000123');
    });

    test('die Fachfehler kommen am Code an und sind Codes der Anmeldung', () async {
      for (final (name, code) in [
        ('serial_matches_not', 'printer_serial_mismatch'),
        ('without_printer', 'printer_serial_mismatch'),
        ('address_invalid', 'invalid_printer_address'),
        ('too_many_changes', 'too_many_changes'),
        ('device_unknown', 'device_not_paired'),
      ]) {
        final p = (_fall('reportMyPrinterAddress', name)['params'] as Map).cast<String, dynamic>();
        Object? fehler;
        try {
          await _melden(_client(_fall('reportMyPrinterAddress', name), []), deviceId: p['deviceId'], host: p['host']);
        } catch (e) {
          fehler = e;
        }
        expect(fehler, isA<KasseneckApiError>().having((e) => e.code, 'code', code), reason: name);
        expect(isRegisterError(fehler, code), isTrue, reason: code);
        expect(registerErrorCode(fehler), code, reason: name);
      }
      expect(registerErrorCodes, containsAll(['printer_serial_mismatch', 'invalid_printer_address']));
    });

    test('der Fall port_invalid (Port 70000) bleibt im Paket: abgewiesen vor dem Senden', () async {
      final f = _fall('reportMyPrinterAddress', 'port_invalid');
      expect(f['params']['port'], 70000);
      final log = <http.Request>[];
      await expectLater(
        _melden(_client(f, log), port: f['params']['port'] as int),
        throwsA(isA<KasseneckValidationError>().having((e) => e.kind, 'kind', 'request')),
      );
      expect(log, isEmpty);
    });

    test('Unbrauchbares wird vor dem Senden abgewiesen, ohne Wert in der Meldung', () async {
      final log = <http.Request>[];
      final c = _client(_fall('reportMyPrinterAddress', 'success_changed'), log);
      final falsche = <Future<Object?> Function()>[
        () => _melden(c, ownerUid: ''),
        () => _melden(c, deviceId: ' '),
        () => _melden(c, secret: ''),
        () => _melden(c, serial: ''),
        () => _melden(c, serial: '  '),
        () => _melden(c, host: ''),
        () => _melden(c, port: 0),
        () => _melden(c, port: 65536),
      ];
      for (final f in falsche) {
        await expectLater(
          f(),
          throwsA(
            isA<KasseneckValidationError>()
                .having((e) => e.kind, 'kind', 'request')
                .having((e) => e.toString(), 'text', isNot(contains(_geheimnis))),
          ),
        );
      }
      expect(log, isEmpty);
    });

    test('eine Antwort ohne changed oder ohne gueltiges devices ist ein Antwortfehler', () async {
      final f = _fall('reportMyPrinterAddress', 'success_changed');
      for (final daten in <Map<String, dynamic>>[
        {},
        {'changed': true},
        {'devices': 2},
        {'changed': 'ja', 'devices': 2},
        {'changed': true, 'devices': -1},
        {'changed': true, 'devices': 1.5},
        {'changed': true, 'devices': '2'},
        {'changed': true, 'devices': null},
      ]) {
        await expectLater(
          _melden(_client(_mitDaten(f, daten), [])),
          throwsA(
            isA<KasseneckValidationError>()
                .having((e) => e.kind, 'kind', 'response')
                .having((e) => e.toString(), 'text', isNot(contains(_geheimnis))),
          ),
          reason: '$daten',
        );
      }
    });

    test('Wertgleichheit und Text des Ergebnisses', () {
      expect(const ReportedPrinterAddress(changed: true, devices: 2), const ReportedPrinterAddress(changed: true, devices: 2));
      expect(const ReportedPrinterAddress(changed: true, devices: 2) == const ReportedPrinterAddress(changed: true, devices: 1),
          isFalse);
      expect(const ReportedPrinterAddress(changed: false, devices: 0).toString(),
          'ReportedPrinterAddress(changed: false, devices: 0)');
    });
  });

  group('Einstellungen: Kennung des Druckers und Vorschlag aus', () {
    test('Vertrag: die vier Felder stehen im Schema, innen deutsch; Listen wie surface.json', () {
      final schema = (_vokabular['schemas'] as Map)['getKasseSettings'] as Map;
      final data = schema['data'] as Map;
      expect(data['business']['printerSuggestionOff'], 'druckerVorschlagAus');
      expect(data['device']['printerModel'], 'druckerModell');
      expect(data['device']['printerSerial'], 'druckerSerie');
      expect(data['device']['printerIdentitySource'], 'druckerKennungQuelle');
      // Die Quelle hat keinen Katalog: innen und aussen dieselben Werte.
      expect((schema['werte'] as Map).containsKey('device.printerIdentitySource'), isFalse);
      expect(legacyValues.containsKey('printerIdentitySource'), isFalse);

      expect(posDeviceOptionalTexts, _surface['posDeviceOptionalTexts']);
      expect(posDeviceOptionalTexts, ['printerModel', 'printerSerial']);
      expect([for (final w in PosPrinterIdentitySource.values) w.value], _surface['printerIdentitySource']);
      expect(posDeviceValues['printerIdentitySource'], ['escpos', 'mdns']);
      expect(posDeviceOptionalChoices, contains('printerIdentitySource'));
      expect(posBusinessOptionalFields, contains('printerSuggestionOff'));
      final geraet = const PosDeviceSettings().toJson();
      for (final k in ['printerModel', 'printerSerial', 'printerIdentitySource']) {
        expect(geraet.containsKey(k), isFalse, reason: k);
      }
      expect(const PosBusinessSettings().toJson().containsKey('printerSuggestionOff'), isFalse);
    });

    test('posPrinterSuggestionOff: fehlt die Einstellung, schlaegt die Kasse Drucker vor', () {
      expect(posPrinterSuggestionOff(null), isFalse);
      expect(posPrinterSuggestionOff(const PosBusinessSettings()), isFalse);
      expect(posPrinterSuggestionOff(PosBusinessSettings.fromJson(const {'printerSuggestionOff': false})), isFalse);
      final aus = PosBusinessSettings.fromJson(const {'printerSuggestionOff': true});
      expect(aus.printerSuggestionOff, isTrue);
      expect(posPrinterSuggestionOff(aus), isTrue);
      expect(aus.toJson()['printerSuggestionOff'], isTrue);
      for (final kaputt in <Object?>['ja', 1, null]) {
        final b = PosBusinessSettings.fromJson({'printerSuggestionOff': kaputt});
        expect(b.printerSuggestionOff, isNull, reason: '$kaputt');
        expect(b.toJson().containsKey('printerSuggestionOff'), isFalse, reason: '$kaputt');
        expect(posPrinterSuggestionOff(b), isFalse, reason: '$kaputt');
      }
    });

    test('Lesen: Modell und Seriennummer nur als druckbarer ASCII-Text bis 64 Zeichen, die Quelle als Wert', () {
      final d = PosDeviceSettings.fromJson({
        'printerModel': 'TM-T20III (LAN)',
        'printerSerial': _serie64,
        'printerIdentitySource': 'escpos',
      });
      expect(d.printerModel, 'TM-T20III (LAN)');
      expect(d.printerSerial, _serie64);
      expect(d.printerIdentitySource, PosPrinterIdentitySource.escpos);
      expect(d.toJson(), containsPair('printerModel', 'TM-T20III (LAN)'));
      expect(d.toJson(), containsPair('printerSerial', _serie64));
      expect(d.toJson(), containsPair('printerIdentitySource', 'escpos'));
      expect(PosDeviceSettings.fromJson(const {'printerIdentitySource': 'mdns'}).printerIdentitySource,
          PosPrinterIdentitySource.mdns);
      // Leer ist ein gueltiger Text (der Server sendet ihn so, '' setzt zurueck).
      final leer = PosDeviceSettings.fromJson(const {'printerModel': '', 'printerSerial': ''});
      expect([leer.printerModel, leer.printerSerial], ['', '']);
      expect(leer.toJson(), containsPair('printerModel', ''));
      expect(leer.toJson(), containsPair('printerSerial', ''));
      // Ein neuer Wert des Servers fuer die Quelle bleibt woertlich stehen, die Kasse kennt ihn nicht.
      final neu = PosDeviceSettings.fromJson(const {'printerIdentitySource': 'usb'});
      expect(neu.printerIdentitySource, isNull);
      expect(neu.unknownValues['printerIdentitySource'], 'usb');
      expect(neu.toJson()['printerIdentitySource'], 'usb');
      for (final kaputt in <Object?>['X' * 65, 'TM-T20Ä', 'TM\tT20', 'TM\u007fT20', 7, null, true]) {
        final k = PosDeviceSettings.fromJson({'printerModel': kaputt, 'printerSerial': kaputt});
        expect([k.printerModel, k.printerSerial], [null, null], reason: '$kaputt');
        expect(k.toJson().containsKey('printerModel'), isFalse, reason: '$kaputt');
        expect(k.toJson().containsKey('printerSerial'), isFalse, reason: '$kaputt');
      }
      for (final kaputt in <Object?>['', 7, null]) {
        final k = PosDeviceSettings.fromJson({'printerIdentitySource': kaputt});
        expect(k.printerIdentitySource, isNull, reason: '$kaputt');
        expect(k.toJson().containsKey('printerIdentitySource'), isFalse, reason: '$kaputt');
      }
      expect(isPosPrinterIdentityText(''), isTrue);
      expect(isPosPrinterIdentityText(' ~'), isTrue);
      expect(isPosPrinterIdentityText(_serie64), isTrue);
      expect(isPosPrinterIdentityText('X' * 65), isFalse);
      expect(isPosPrinterIdentityText('Ä'), isFalse);
      expect(isPosPrinterIdentityText(null), isFalse);
    });

    test('der ganze Stand: load und PosSettings.fromJson lesen die vier Felder, toJson gibt sie zurueck', () async {
      final daten = {
        'business': {...const PosBusinessSettings().toJson(), 'printerSuggestionOff': true},
        'device': {
          ...const PosDeviceSettings().toJson(),
          'printerModel': 'TM-T20III (LAN)',
          'printerSerial': '',
          'printerIdentitySource': 'escpos',
        },
      };
      final (:client, :log) = _einstellungen(daten);
      for (final stand in [await client.load(), PosSettings.fromJson(daten)]) {
        expect(stand.business.printerSuggestionOff, isTrue);
        expect(posPrinterSuggestionOff(stand.business), isTrue);
        expect(stand.device.printerModel, 'TM-T20III (LAN)');
        expect(stand.device.printerSerial, '');
        expect(stand.device.printerIdentitySource, PosPrinterIdentitySource.escpos);
        final json = stand.toJson();
        expect(json['business'], containsPair('printerSuggestionOff', true));
        expect(json['device'], containsPair('printerModel', 'TM-T20III (LAN)'));
        expect(json['device'], containsPair('printerSerial', ''));
        expect(json['device'], containsPair('printerIdentitySource', 'escpos'));
      }
      expect(log.single.url.path, '/api/v3/getKasseSettings');
    });

    test('merge: setzen, behalten, leer zuruecksetzen, mit null entfernen; Unsinn wirft', () {
      final d = const PosDeviceSettings()
          .merge({'printerModel': 'TM-T20III', 'printerSerial': 'X5ZT000123', 'printerIdentitySource': 'mdns'});
      expect([d.printerModel, d.printerSerial, d.printerIdentitySource],
          ['TM-T20III', 'X5ZT000123', PosPrinterIdentitySource.mdns]);
      final weiter = d.merge(const {'touch': true});
      expect([weiter.printerModel, weiter.printerSerial, weiter.printerIdentitySource],
          ['TM-T20III', 'X5ZT000123', PosPrinterIdentitySource.mdns]);
      expect(d.merge(const {'printerSerial': ''}).printerSerial, '');
      expect(d.merge(const {'printerModel': null}).printerModel, isNull);
      expect(d.merge(const {'printerIdentitySource': null}).printerIdentitySource, isNull);
      expect(d.merge(const {'printerIdentitySource': 'escpos'}).printerIdentitySource, PosPrinterIdentitySource.escpos);
      for (final schlecht in <Map<String, dynamic>>[
        {'printerSerial': 'Seriennr. Ä1'},
        {'printerModel': 'X' * 65},
        {'printerModel': 7},
        {'printerIdentitySource': 7},
        {'printerIdentitySource': ''},
      ]) {
        expect(() => d.merge(schlecht), throwsArgumentError, reason: '$schlecht');
      }
      final b = const PosBusinessSettings().merge(const {'printerSuggestionOff': true});
      expect(b.printerSuggestionOff, isTrue);
      expect(b.merge(const {'printerSuggestionOff': null}).printerSuggestionOff, isNull);
      expect(() => b.merge(const {'printerSuggestionOff': 'ja'}), throwsArgumentError);
    });

    test('saveDevice: die Kennung des Druckers geht hinaus, auch allein und leer; Unbrauchbares wirft vor dem Senden',
        () async {
      const geraet = {'printerModel': 'TM-T20III (LAN)', 'printerSerial': 'X5ZT000123', 'printerIdentitySource': 'mdns'};
      final (:client, :log) = _einstellungen({
        'device': {...const PosDeviceSettings().toJson(), ...geraet},
      });
      final stand = await client.saveDevice(geraet);
      expect(_params(log.last)['device'], geraet);
      expect(stand.printerSerial, 'X5ZT000123');
      expect(stand.printerIdentitySource, PosPrinterIdentitySource.mdns);
      // Nur die Texte; leer setzt zurueck, 64 Zeichen sind erlaubt.
      await client.saveDevice({'printerModel': '', 'printerSerial': _serie64});
      expect(_params(log.last)['device'], {'printerModel': '', 'printerSerial': _serie64});
      await client.saveDevice(const {'printerIdentitySource': 'escpos'});
      expect(_params(log.last)['device'], {'printerIdentitySource': 'escpos'});
      await client.saveDevice(const {'printerSerial': 'X5ZT000123', 'touch': true});
      expect(_params(log.last)['device'], {'printerSerial': 'X5ZT000123', 'touch': true});
      final gesendet = log.length;
      for (final (schlecht, pfad) in <(Map<String, dynamic>, String)>[
        ({'printerModel': 'X' * 65}, 'device.printerModel'),
        ({'printerSerial': 'Seriennr. Ä1'}, 'device.printerSerial'),
        ({'printerSerial': null}, 'device.printerSerial'),
        ({'printerModel': 7}, 'device.printerModel'),
        ({'printerSerial': 'X5ZT000123', 'printerModel': 'TM\tT20'}, 'device.printerModel'),
        ({'printerIdentitySource': 'usb'}, 'device.printerIdentitySource'),
        ({'printerIdentitySource': null}, 'device.printerIdentitySource'),
        ({'printerIdentitySource': ''}, 'device.printerIdentitySource'),
      ]) {
        await expectLater(client.saveDevice(schlecht), _anfragefehler(pfad), reason: '$schlecht');
      }
      expect(log, hasLength(gesendet));
    });

    test('saveBusiness: printerSuggestionOff geht als Wahrheitswert hinaus, alles andere wirft vor dem Senden',
        () async {
      final (:client, :log) = _einstellungen({
        'business': {...const PosBusinessSettings().toJson(), 'printerSuggestionOff': true},
      });
      final stand = await client.saveBusiness(const {'printerSuggestionOff': true});
      expect(_params(log.single)['business'], {'printerSuggestionOff': true});
      expect(posPrinterSuggestionOff(stand), isTrue);
      for (final schlecht in <Object?>['ja', null, 1]) {
        await expectLater(client.saveBusiness({'printerSuggestionOff': schlecht}),
            _anfragefehler('business.printerSuggestionOff'),
            reason: '$schlecht');
      }
      expect(log, hasLength(1));
    });
  });
}
