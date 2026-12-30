import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/register.dart';
import 'package:kasseneck_api/taxi.dart';

/// Anmeldung als Inhaber mit dem Kasseneck-Konto: die handgeschriebenen Faelle (`taxi-konto-antworten.json`, abgeleitet
/// aus dem Backend, kein Vertrags-Export) laufen durch den Client; dazu Adresse, Kopf, Rumpf und die Geheimnisse.

// Jeder Aufruf liest die Datei neu und kopiert tief: kein Test teilt veraenderbaren Zustand mit einem anderen.
List<Map<String, dynamic>> _alleFaelle() =>
    ((jsonDecode(File('test/fixtures/taxi-konto-antworten.json').readAsStringSync()) as Map)['cases'] as List)
        .map((f) => Map<String, dynamic>.from(f as Map))
        .toList();

Map<String, dynamic> _fall(String call, String fall) =>
    _alleFaelle().singleWhere((f) => f['call'] == call && f['case'] == fall);

const _idToken = 'EXAMPLE-ID-TOKEN';
const _pin = '4821';
const _code = 'K7QM4XP2';
const _customToken = 'EXAMPLE-CUSTOM-TOKEN';

http.Client _antwortet(Map<String, dynamic> fall, List<http.Request> log) => MockClient((request) async {
  log.add(request);
  return http.Response.bytes(
    utf8.encode(jsonEncode(fall['response'])),
    fall['httpStatus'] as int,
    headers: {'content-type': 'application/json'},
  );
});

TaxiAccountClient _konto(Map<String, dynamic> fall, List<http.Request> log) =>
    TaxiAccountClient(idToken: () async => _idToken, httpClient: _antwortet(fall, log));

TaxiAccountClient _mitNetz(http.Client c) => TaxiAccountClient(idToken: () async => _idToken, httpClient: c);

Map<String, dynamic> _params(http.Request r) => (jsonDecode(r.body) as Map)['params'] as Map<String, dynamic>;

Matcher _mitCode(String code) => throwsA(isA<KasseneckApiError>().having((e) => e.code, 'code', code));

void _keinGeheimnis(Object? o, {List<String> geheimnisse = const [_idToken, _pin, _code, _customToken]}) {
  final text = o.toString();
  for (final g in geheimnisse) {
    expect(text, isNot(contains(g)), reason: 'Geheimnis in "$text"');
  }
}

void main() {
  final aufrufe = <String, Future<Object?> Function(TaxiAccountClient c, Map<String, dynamic> p)>{
    'listMyTaxiRegisters': (c, p) => c.registers(),
    'getMyTaxiStatus': (c, p) => c.status(p['cashregisterId'] as String),
    'setMyTaxiOwner': (c, p) => c.setOwner(p['cashregisterId'] as String, driverId: p['driverId'] as String?),
    'createMyTaxiCode': (c, p) =>
        c.createCode(p['cashregisterId'] as String, driverId: p['driverId'] as String, days: p['days'] as int),
    'startAppFreigabe': (c, p) => c.startLoginApproval(p['browserGeheimnisHash'] as String),
    'pollAppFreigabe': (c, p) => c.pollLoginApproval(p['freigabeId'] as String, p['browserGeheimnis'] as String),
  };

  group('jeder Fall', () {
    for (final MapEntry(key: name, value: rufe) in aufrufe.entries) {
      test('$name: Adresse, Kopf, Rumpf, Abbildung und Fehler', () async {
        var erfolge = 0;
        var fehler = 0;
        var httpFehler = 0;
        for (final fall in _alleFaelle().where((f) => f['call'] == name)) {
          final log = <http.Request>[];
          final p = (fall['params'] as Map).cast<String, dynamic>();
          final c = _konto(fall, log);
          final antwort = fall['response'] as Map;
          final grund = '${fall['case']}';
          if (fall['httpStatus'] != 200) {
            await expectLater(
              rufe(c, p),
              throwsA(isA<KasseneckHttpError>().having((e) => e.statusCode, 'status', fall['httpStatus'])),
              reason: grund,
            );
            httpFehler++;
          } else if (antwort['status'] == 'success') {
            expect(await rufe(c, p), isNotNull, reason: grund);
            erfolge++;
          } else if (grund == 'confirmation_expired') {
            // Beim Abfragen heisst das „abgelaufen“, kein Fehler (eigener Test unten).
            expect(await rufe(c, p), isNotNull, reason: grund);
            erfolge++;
          } else {
            await expectLater(rufe(c, p), throwsA(isA<KasseneckApiError>()), reason: grund);
            if (antwort['code'] != null) await expectLater(rufe(c, p), _mitCode(antwort['code'] as String), reason: grund);
            fehler++;
          }
          final r = log.first;
          expect(r.method, 'POST');
          expect(r.url.toString(), 'https://mein.kasseneck.at/api/$name');
          expect(r.headers['authorization'], 'Bearer $_idToken');
          expect(r.headers['content-type'], startsWith('application/json'));
          expect(r.headers.keys.map((k) => k.toLowerCase()), isNot(contains('kasseneck-api-version')));
          expect(_params(r), p, reason: grund);
        }
        expect(erfolge, greaterThanOrEqualTo(1), reason: name);
        expect(httpFehler, greaterThanOrEqualTo(1), reason: name);
        expect(fehler + erfolge, greaterThanOrEqualTo(2), reason: name);
      });
    }
  });

  group('Abbildung', () {
    test('registers: Liste und leere Liste', () async {
      final liste = await _konto(_fall('listMyTaxiRegisters', 'success'), []).registers();
      expect(liste.map((r) => (r.id, r.label)), [('KECK-1', 'Taxi Wagen 1'), ('KECK-2', 'KECK-2')]);
      expect(await _konto(_fall('listMyTaxiRegisters', 'empty'), []).registers(), isEmpty);
    });

    test('status: nur active, bookedCars und drivers werden gelesen', () async {
      final s = await _konto(_fall('getMyTaxiStatus', 'success'), []).status('KECK-1');
      expect(s.active, isTrue);
      expect(s.bookedCars, 2);
      expect(s.drivers.map((d) => (d.id, d.name, d.manager, d.owner, d.locked)), [
        ('fahrer_owner', 'Livia Lindmayr', true, true, false),
        ('fahrer_2', 'Mirela Weinzierl', false, false, false),
        ('fahrer_3', 'Max Hollerer', false, false, true),
      ]);
      expect(s.drivers.first, isA<TaxiDriverName>());
    });

    test('status: ausgeschaltetes Taxi ist ein Erfolg mit active false, kein Fehler', () async {
      final s = await _konto(_fall('getMyTaxiStatus', 'success_taxi_aus'), []).status('KECK-2');
      expect((s.active, s.bookedCars), (false, 1));
      expect(s.drivers.map((d) => d.id), ['fahrer_2']);
    });

    test('status: unbekannte Kasse heisst kasse_unbekannt', () async {
      await expectLater(
        _konto(_fall('getMyTaxiStatus', 'kasse_unbekannt'), []).status('KECK-1'),
        _mitCode('kasse_unbekannt'),
      );
    });

    test('jeder Fehlercode der Prueffaelle steht in taxiAccountErrorCodes', () {
      final codes = {
        for (final f in _alleFaelle())
          if ((f['response'] as Map)['code'] is String) (f['response'] as Map)['code'] as String,
      };
      expect(codes, isNotEmpty);
      for (final code in codes) {
        expect(taxiAccountErrorCodes, contains(code), reason: code);
      }
      expect(taxiAccountErrorCodes, containsAll(['device_not_found', 'too_many_requests', 'validation']));
    });

    test('setOwner: neue PIN beim Anlegen, sonst null; ohne driverId wird keins gesendet', () async {
      final log = <http.Request>[];
      final neu = await _konto(_fall('setMyTaxiOwner', 'created'), log).setOwner('KECK-1');
      expect((neu.id, neu.pin), ('fahrer_owner', _pin));
      expect(_params(log.single), {'cashregisterId': 'KECK-1'});
      final da = await _konto(_fall('setMyTaxiOwner', 'exists'), []).setOwner('KECK-1', driverId: 'fahrer_owner');
      expect((da.id, da.pin), ('fahrer_owner', null));
    });

    test('setOwner: inhaber_andere_kasse bleibt als Code lesbar', () async {
      await expectLater(
        _konto(_fall('setMyTaxiOwner', 'inhaber_andere_kasse'), []).setOwner('KECK-1'),
        _mitCode('inhaber_andere_kasse'),
      );
      expect(taxiAccountErrorCodes, contains('inhaber_andere_kasse'));
    });

    test('createCode: TaxiDeviceCode aus Aufgabe 3, Zeit in UTC', () async {
      final c = await _konto(_fall('createMyTaxiCode', 'success'), []).createCode('KECK-1', driverId: 'fahrer_owner');
      expect(c, isA<TaxiDeviceCode>());
      expect(c.code, _code);
      expect(c.expiresAt, DateTime.fromMillisecondsSinceEpoch(1767086400000, isUtc: true));
      expect(c.expiresAt.isUtc, isTrue);
    });

    test('startLoginApproval: id, Zahl, Ablauf', () async {
      final a = await _konto(_fall('startAppFreigabe', 'success'), []).startLoginApproval('a' * 64);
      expect((a.id, a.number), ('frg_EXAMPLE1', 47));
      expect(a.expiresAt, DateTime.fromMillisecondsSinceEpoch(1767000120000, isUtc: true));
    });

    test('status() mit second_factor_required: der Code bleibt lesbar', () async {
      await expectLater(
        _konto(_fall('getMyTaxiStatus', 'second_factor_required'), []).status('KECK-1'),
        _mitCode('second_factor_required'),
      );
      expect(taxiAccountErrorCodes, containsAll(['benutzer_grenze', 'second_factor_required', 'password_change_required', 'erster_zugang_offen', 'confirmation_expired']));
    });

    test('Live-Gate ohne Code: Text lesbar, code null', () async {
      await expectLater(
        _konto(_fall('listMyTaxiRegisters', 'live_gate'), []).registers(),
        throwsA(isA<KasseneckApiError>()
            .having((e) => e.code, 'code', isNull)
            .having((e) => e.message, 'message', startsWith('Live-Umgebung noch nicht freigeschaltet.'))),
      );
    });
  });

  group('pollLoginApproval', () {
    Future<TaxiApprovalState> poll(String fall) =>
        _konto(_fall('pollAppFreigabe', fall), []).pollLoginApproval('frg_EXAMPLE1', 'b' * 64);

    test('alle vier Ausgaenge', () async {
      expect((await poll('offen')).status, TaxiApprovalStatus.pending);
      expect((await poll('abgelaufen')).status, TaxiApprovalStatus.expired);
      expect((await poll('abgelehnt')).status, TaxiApprovalStatus.declined);
      final ok = await poll('bestaetigt');
      expect(ok.status, TaxiApprovalStatus.confirmed);
      expect(ok.customToken, _customToken);
    });

    test('confirmation_expired wird abgelaufen, kein Fehler', () async {
      expect((await poll('confirmation_expired')).status, TaxiApprovalStatus.expired);
    });

    test('nur confirmed traegt ein Token', () async {
      for (final f in ['offen', 'abgelaufen', 'abgelehnt']) {
        expect((await poll(f)).customToken, isNull);
      }
    });

    test('bestaetigt ohne Token ist eine kaputte Antwort', () async {
      final fall = _fall('pollAppFreigabe', 'bestaetigt');
      ((fall['response'] as Map)['data'] as Map).remove('customToken');
      await expectLater(
        _konto(fall, []).pollLoginApproval('frg_EXAMPLE1', 'b' * 64),
        throwsA(isA<KasseneckValidationError>()),
      );
    });

    test('unbekannter Status ist eine kaputte Antwort, nie still „offen“', () async {
      final fall = _fall('pollAppFreigabe', 'offen');
      ((fall['response'] as Map)['data'] as Map)['status'] = 'seltsam';
      await expectLater(
        _konto(fall, []).pollLoginApproval('frg_EXAMPLE1', 'b' * 64),
        throwsA(isA<KasseneckValidationError>()),
      );
    });

    test('andere Fehler bleiben Fehler', () async {
      final fall = _fall('pollAppFreigabe', 'confirmation_expired');
      (fall['response'] as Map)
        ..['code'] = 'second_factor_required'
        ..['data'] = {'code': 'second_factor_required'};
      await expectLater(_konto(fall, []).pollLoginApproval('frg_EXAMPLE1', 'b' * 64), _mitCode('second_factor_required'));
    });
  });

  group('Angaben vor dem Senden', () {
    final nie = MockClient((r) async => throw StateError('darf nicht gesendet werden'));
    final c = _mitNetz(nie);

    test('leere Kennungen und falsche Tage', () async {
      await expectLater(c.status(' '), throwsA(isA<KasseneckValidationError>()));
      await expectLater(c.setOwner('KECK-1', driverId: ''), throwsA(isA<KasseneckValidationError>()));
      await expectLater(c.createCode('KECK-1', driverId: ' '), throwsA(isA<KasseneckValidationError>()));
      await expectLater(c.createCode('KECK-1', driverId: 'x', days: 2), throwsA(isA<KasseneckValidationError>()));
      await expectLater(c.startLoginApproval('zu kurz'), throwsA(isA<KasseneckValidationError>()));
      await expectLater(c.startLoginApproval('A' * 64), throwsA(isA<KasseneckValidationError>()));
      await expectLater(c.pollLoginApproval('', 'b' * 64), throwsA(isA<KasseneckValidationError>()));
      await expectLater(c.pollLoginApproval('frg', ''), throwsA(isA<KasseneckValidationError>()));
    });

    test('14 Tage gehen mit Fahrer', () async {
      final log = <http.Request>[];
      await _konto(_fall('createMyTaxiCode', 'success'), log).createCode('KECK-1', driverId: 'fahrer_owner', days: 14);
      expect(_params(log.single)['days'], 14);
    });

    test('ein Token-Rueckruf ohne Token wird abgewiesen, ohne zu senden', () async {
      final leer = TaxiAccountClient(idToken: () async => '', httpClient: nie);
      await expectLater(leer.registers(), throwsA(isA<KasseneckValidationError>()));
    });

    test('das ID-Token wird bei jedem Aufruf frisch erfragt', () async {
      var n = 0;
      final log = <http.Request>[];
      final k = TaxiAccountClient(idToken: () async => 'T${++n}', httpClient: _antwortet(_fall('listMyTaxiRegisters', 'empty'), log));
      await k.registers();
      await k.registers();
      expect(log.map((r) => r.headers['authorization']), ['Bearer T1', 'Bearer T2']);
    });

    test('eigene Basis-Adresse wird genutzt (ohne Schraegstrich am Ende)', () async {
      final log = <http.Request>[];
      final k = TaxiAccountClient(
        idToken: () async => _idToken,
        httpClient: _antwortet(_fall('listMyTaxiRegisters', 'empty'), log),
        baseUrl: Uri.parse('https://example.test/api/'),
      );
      await k.registers();
      expect(log.single.url.toString(), 'https://example.test/api/listMyTaxiRegisters');
      expect(kAccountBaseUrl, 'https://mein.kasseneck.at/api');
    });
  });

  group('Netzfehler und Ausgang', () {
    Future<Object> fange(Future<Object?> Function(TaxiAccountClient) f, Object fehler) async {
      final c = _mitNetz(MockClient((r) => fehler is TimeoutException ? Completer<http.Response>().future : Future.error(fehler)));
      try {
        await f(c);
      } on Object catch (e) {
        return e;
      }
      throw StateError('kein Fehler');
    }

    test('lesend: Netzfehler ist rejected, nur der Typ der Ursache steht im Fehler', () async {
      final e = await fange((c) => c.registers(), const SocketException('geheim.example:443 EXAMPLE-ID-TOKEN'))
          as KasseneckHttpError;
      expect(e.reason, KasseneckHttpError.reasonNetwork);
      expect(e.causeType, 'SocketException');
      expect(e.outcome, ErrorOutcome.rejected);
      _keinGeheimnis(e);
      expect(e.toString(), isNot(contains('geheim.example')));
    });

    test('ändernd: Netzfehler ist unknown', () async {
      for (final f in <Future<Object?> Function(TaxiAccountClient)>[
        (c) => c.setOwner('KECK-1'),
        (c) => c.createCode('KECK-1', driverId: 'fahrer_owner'),
        (c) => c.startLoginApproval('a' * 64),
      ]) {
        final e = await fange(f, http.ClientException('weg')) as KasseneckHttpError;
        expect(e.outcome, ErrorOutcome.unknown);
        expect(e.causeType, 'ClientException');
      }
    });

    test('Zeitlimit: reasonTimeout, Ausgang nach Art des Aufrufs', () async {
      final c = TaxiAccountClient(
        idToken: () async => _idToken,
        httpClient: MockClient((r) => Completer<http.Response>().future),
        timeout: const Duration(milliseconds: 20),
      );
      final lesen = await c.registers().then<Object>((_) => 0).catchError((Object e) => e) as KasseneckHttpError;
      expect((lesen.reason, lesen.outcome), (KasseneckHttpError.reasonTimeout, ErrorOutcome.rejected));
      final schreiben = await c.setOwner('KECK-1').then<Object>((_) => 0).catchError((Object e) => e) as KasseneckHttpError;
      expect((schreiben.reason, schreiben.outcome), (KasseneckHttpError.reasonTimeout, ErrorOutcome.unknown));
    });

    test('HTTP 5xx: ändernd unknown, lesend rejected; 4xx immer rejected', () async {
      Future<KasseneckHttpError> mit(int status, Future<Object?> Function(TaxiAccountClient) f) async {
        final c = _mitNetz(MockClient((r) async => http.Response('{"x":1}', status)));
        try {
          await f(c);
        } on KasseneckHttpError catch (e) {
          return e;
        }
        throw StateError('kein Fehler');
      }

      expect((await mit(503, (c) => c.setOwner('KECK-1'))).outcome, ErrorOutcome.unknown);
      expect((await mit(503, (c) => c.registers())).outcome, ErrorOutcome.rejected);
      expect((await mit(401, (c) => c.setOwner('KECK-1'))).outcome, ErrorOutcome.rejected);
    });

    test('unlesbare Antwort mit HTTP 200: ändernd unknown, lesend rejected', () async {
      Future<KasseneckHttpError> mit(String rumpf, Future<Object?> Function(TaxiAccountClient) f) async {
        final c = _mitNetz(MockClient((r) async => http.Response(rumpf, 200)));
        try {
          await f(c);
        } on KasseneckHttpError catch (e) {
          return e;
        }
        throw StateError('kein Fehler');
      }

      final a = await mit('<html></html>', (c) => c.setOwner('KECK-1'));
      expect((a.reason, a.outcome), ('not-json', ErrorOutcome.unknown));
      final b = await mit('', (c) => c.registers());
      expect((b.reason, b.outcome), ('empty-body', ErrorOutcome.rejected));
    });
  });

  group('Geheimnisse', () {
    test('keine toString nennt ID-Token, PIN, Code, Geheimnis oder Custom Token', () async {
      final owner = await _konto(_fall('setMyTaxiOwner', 'created'), []).setOwner('KECK-1');
      final code = await _konto(_fall('createMyTaxiCode', 'success'), []).createCode('KECK-1', driverId: 'fahrer_owner');
      final ok = await _konto(_fall('pollAppFreigabe', 'bestaetigt'), []).pollLoginApproval('frg_EXAMPLE1', 'b' * 64);
      final geheim = TaxiAccountClient.newApprovalSecret();
      for (final o in [
        owner,
        code,
        ok,
        geheim,
        await _konto(_fall('getMyTaxiStatus', 'success'), []).status('KECK-1'),
        await _konto(_fall('startAppFreigabe', 'success'), []).startLoginApproval('a' * 64),
      ]) {
        _keinGeheimnis(o);
        _keinGeheimnis(o, geheimnisse: [geheim.value, geheim.hash]);
      }
      expect(ok.toString(), isNot(contains('EXAMPLE')));
    });

    test('Fehler des Pakets nennen weder Token noch Geheimnis noch Hash', () async {
      final geheim = TaxiAccountClient.newApprovalSecret();
      final fehler = <Object>[];
      for (final f in <Future<Object?> Function(TaxiAccountClient)>[
        (c) => c.status(''),
        (c) => c.startLoginApproval('kein-hash-$_pin'),
        (c) => c.pollLoginApproval('', geheim.value),
        (c) => c.createCode('KECK-1', driverId: _pin, days: 7),
      ]) {
        try {
          await f(_mitNetz(MockClient((r) async => http.Response('', 500))));
        } on Object catch (e) {
          fehler.add(e);
        }
      }
      expect(fehler, hasLength(4));
      for (final e in fehler) {
        _keinGeheimnis(e, geheimnisse: [_idToken, _pin, geheim.value, geheim.hash]);
      }
    });

    test('API- und HTTP-Fehler tragen nur Meldung des Servers und Typ, nie Token oder Rumpf', () async {
      final e = await _konto(_fall('getMyTaxiStatus', 'second_factor_required'), [])
          .status('KECK-1')
          .then<Object>((_) => 0)
          .catchError((Object e) => e);
      _keinGeheimnis(e);
      final h = await _konto(_fall('getMyTaxiStatus', 'http_error'), [])
          .status('KECK-1')
          .then<Object>((_) => 0)
          .catchError((Object e) => e);
      _keinGeheimnis(h);
    });

    test('der Rumpf einer Netzantwort mit Token landet nicht im Fehler', () async {
      final c = _mitNetz(MockClient((r) async => http.Response('{"token":"$_customToken"}', 500)));
      final e = await c.setOwner('KECK-1').then<Object>((_) => 0).catchError((Object e) => e);
      _keinGeheimnis(e);
    });
  });

  group('newApprovalSecret', () {
    test('64 Hex-Zeichen, Hash ist SHA-256 der UTF-8-Bytes dieser Zeichenkette', () {
      final s = TaxiAccountClient.newApprovalSecret();
      expect(s.value, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(s.hash, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(s.hash, sha256.convert(utf8.encode(s.value)).toString());
    });

    test('zwei Aufrufe liefern verschiedene Geheimnisse', () {
      expect(TaxiAccountClient.newApprovalSecret().value, isNot(TaxiAccountClient.newApprovalSecret().value));
    });

    test('feste Pruefzahl: 32 Nullbytes', () {
      final s = TaxiApprovalSecret.fromBytes(List.filled(32, 0));
      expect(s.value, '0' * 64);
      // sha256("000...0" mit 64 Zeichen)
      expect(s.hash, '60e05bd1b195af2f94112fa7197a5c88289058840ce7c6df9693756bc6250f55');
    });

    test('fromBytes verlangt genau 32 Bytes', () {
      expect(() => TaxiApprovalSecret.fromBytes([1, 2, 3]), throwsA(isA<ArgumentError>()));
    });

    test('Geheimnis und Hash gehen genau so in die Aufrufe', () async {
      final s = TaxiApprovalSecret.fromBytes(List.generate(32, (i) => i));
      final log = <http.Request>[];
      final k = _konto(_fall('startAppFreigabe', 'success'), log);
      await k.startLoginApproval(s.hash);
      expect(_params(log.single), {'zweck': 'anmeldung', 'browserGeheimnisHash': s.hash});
      final log2 = <http.Request>[];
      await _konto(_fall('pollAppFreigabe', 'offen'), log2).pollLoginApproval('frg_EXAMPLE1', s.value);
      expect(_params(log2.single), {'freigabeId': 'frg_EXAMPLE1', 'browserGeheimnis': s.value});
    });
  });
}
