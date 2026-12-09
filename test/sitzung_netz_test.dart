import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kasseneck_api/pos.dart';
import 'package:kasseneck_api/register.dart';

/// Kasse und schlechtes Netz (Backend-Spec 2026-12-08-kasse-sitzung-netz):
/// Sitzung fortsetzen (`resume`), Verbindungsbericht, Fehlerklasse fuer das
/// Protokoll, Geraete-Einstellung `keepScreenOn`. Dieselben Faelle wie im
/// npm-Zwilling (`test/sitzung-netz.test.ts`).

({RegisterSessionClient client, List<http.Request> log}) clientWith(Object antwort) {
  final log = <http.Request>[];
  final mock = MockClient((request) async {
    log.add(request);
    return http.Response(
      jsonEncode(antwort),
      200,
      headers: {'content-type': 'application/json', 'kasseneck-api-version': 'v3'},
    );
  });
  return (
    client: RegisterSessionClient(
      idToken: () async => 'id-token-1',
      sessionId: () async => 'sess-1',
      cashregisterId: 'KASSE1',
      httpClient: mock,
    ),
    log: log,
  );
}

Map<String, dynamic> params(http.Request r) => (jsonDecode(r.body) as Map<String, dynamic>)['params'] as Map<String, dynamic>;

void main() {
  test('renew mit resume schickt params.resume true, ohne lässt es weg', () async {
    final mit = clientWith({'status': 'success', 'data': {'expiresAt': 1776000090000, 'resumed': true}});
    expect(await mit.client.renewRegisterSession(resume: true), 1776000090000);
    expect(mit.log.single.url.toString(), 'https://kasse.kasseneck.at/api/v3/renewRegisterSession');
    expect(params(mit.log.single), {'cashregisterId': 'KASSE1', 'resume': true});

    final ohne = clientWith({'status': 'success', 'data': {'expiresAt': 1776000090000}});
    await ohne.client.renewRegisterSession();
    expect(params(ohne.log.single), {'cashregisterId': 'KASSE1'});
  });

  test('renewRegisterSessionResult liest expiresAt und resumed aus dem Vertrag; renewRegisterSession bleibt bei der Zahl', () async {
    final faelle = ((jsonDecode(File('test/fixtures/vertrag/v3/antworten/kasse.json').readAsStringSync()) as Map)['endpoints']
        as Map)['renewRegisterSession']['cases'] as List;
    Map<String, dynamic> antwort(String fall) =>
        ((faelle.firstWhere((c) => (c as Map)['case'] == fall) as Map)['response'] as Map).cast<String, dynamic>();

    final fortgesetzt = antwort('resume_success');
    final bis = (fortgesetzt['data'] as Map)['expiresAt'] as int;
    final mit = clientWith(fortgesetzt);
    expect(await mit.client.renewRegisterSessionResult(resume: true), RegisterSessionRenewal(expiresAt: bis, resumed: true));
    expect(params(mit.log.single), {'resume': true, 'cashregisterId': 'KASSE1'});

    final einfach = antwort('success');
    final bisEinfach = (einfach['data'] as Map)['expiresAt'] as int;
    expect(await clientWith(einfach).client.renewRegisterSessionResult(),
        RegisterSessionRenewal(expiresAt: bisEinfach, resumed: false));
    // Ein unerwarteter Wert macht aus der Verlängerung keinen Fehler: nur true zählt als fortgesetzt.
    final krumm = clientWith({'status': 'success', 'data': {'expiresAt': bisEinfach, 'resumed': 'ja'}});
    expect(await krumm.client.renewRegisterSessionResult(), RegisterSessionRenewal(expiresAt: bisEinfach, resumed: false));
    expect(await clientWith(fortgesetzt).client.renewRegisterSession(resume: true), bis);
    await expectLater(
      clientWith({'status': 'success', 'data': {'resumed': true}}).client.renewRegisterSessionResult(resume: true),
      throwsA(isA<KasseneckValidationError>()),
    );
  });

  test('reportRegisterConnectionLog schickt events und liest accepted/dropped', () async {
    final f = clientWith({'status': 'success', 'data': {'accepted': 3, 'dropped': 1}});
    const bericht = ConnectionLogReport(
      appVersion: '1.0.28',
      platform: 'android',
      osVersion: '14',
      model: 'Tab A9',
      events: [
        ConnectionLogEvent(at: 1776000000000, kind: 'call_failed', endpoint: 'renewRegisterSession', errorClass: 'no_connection', durationMs: 10000, retryOkAfterMs: 5000),
        ConnectionLogEvent(at: 1776000001000, kind: 'calls', total: 40, failed: 2, medianMs: 180, maxMs: 9000),
        ConnectionLogEvent(at: 1776000002000, kind: 'session_resumed', afterMs: 95000),
        ConnectionLogEvent(at: 1776000003000, kind: 'session_ended', code: 'session_ended'),
      ],
    );
    final ergebnis = await f.client.reportRegisterConnectionLog(bericht);
    expect(ergebnis.accepted, 3);
    expect(ergebnis.dropped, 1);
    expect(f.log.single.url.toString(), 'https://kasse.kasseneck.at/api/v3/reportRegisterConnectionLog');
    expect(params(f.log.single), {
      'cashregisterId': 'KASSE1',
      'appVersion': '1.0.28',
      'platform': 'android',
      'osVersion': '14',
      'model': 'Tab A9',
      'events': [
        {'at': 1776000000000, 'kind': 'call_failed', 'endpoint': 'renewRegisterSession', 'errorClass': 'no_connection', 'durationMs': 10000, 'retryOkAfterMs': 5000},
        {'at': 1776000001000, 'kind': 'calls', 'total': 40, 'failed': 2, 'medianMs': 180, 'maxMs': 9000},
        {'at': 1776000002000, 'kind': 'session_resumed', 'afterMs': 95000},
        {'at': 1776000003000, 'kind': 'session_ended', 'code': 'session_ended'},
      ],
    });
  });

  test('ConnectionLogEvent.fromJson liest die Drahtform verlustfrei (lokaler Puffer der Kasse)', () {
    const e = ConnectionLogEvent(at: 1776000000000, kind: 'call_failed', endpoint: 'createReceipt', errorClass: 'http_503', durationMs: 900, retryOkAfterMs: 5000);
    expect(ConnectionLogEvent.fromJson(e.toJson()).toJson(), e.toJson());
    const z = ConnectionLogEvent(at: 1, kind: 'calls', total: 4, failed: 1, medianMs: 120, maxMs: 900);
    expect(ConnectionLogEvent.fromJson(z.toJson()).toJson(), z.toJson());
    // Falsche Typen fallen still weg; ohne at oder kind ist es kein Ereignis.
    expect(ConnectionLogEvent.fromJson({'at': 1, 'kind': 'offline', 'durationMs': 'lang'}).toJson(), {'at': 1, 'kind': 'offline'});
    expect(() => ConnectionLogEvent.fromJson({'kind': 'offline'}), throwsFormatException);
    expect(() => ConnectionLogEvent.fromJson({'at': 1}), throwsFormatException);
  });

  test('reportRegisterConnectionLog: eine Antwort ohne Zahlen ist ein Antwortfehler', () async {
    final f = clientWith({'status': 'success', 'data': {'accepted': 'drei'}});
    await expectLater(
      f.client.reportRegisterConnectionLog(const ConnectionLogReport(appVersion: '1', platform: 'web', events: [])),
      throwsA(isA<KasseneckValidationError>()),
    );
  });

  test('connectionErrorClass: je Klasse ein Fall', () {
    KasseneckHttpError netz(String reason, [String? causeType]) => KasseneckHttpError('renewRegisterSession', 0, reason, causeType: causeType);
    expect(connectionErrorClass(netz(KasseneckHttpError.reasonTimeout, 'TimeoutException')), 'timeout');
    for (final t in ['HandshakeException', 'TlsException', 'CertificateException']) {
      expect(connectionErrorClass(netz(KasseneckHttpError.reasonNetwork, t)), 'tls', reason: t);
    }
    expect(connectionErrorClass(netz(KasseneckHttpError.reasonNetwork, 'SocketException')), 'no_connection');
    expect(connectionErrorClass(netz(KasseneckHttpError.reasonNetwork, 'ClientException')), 'no_connection');
    expect(connectionErrorClass(netz(KasseneckHttpError.reasonNetwork)), 'no_connection');
    expect(connectionErrorClass(const KasseneckHttpError('createReceipt', 503, 'server-error')), 'http_503');
    expect(connectionErrorClass(const KasseneckHttpError('createReceipt', 200, 'not-json')), 'http_200');
    for (final code in ['not_found', 'internal_translation_error', 'dialect_mismatch', 'response_translation_failed', 'route_missing']) {
      expect(connectionErrorClass(KasseneckApiError('createReceipt', 'x', code: code)), 'edge', reason: code);
    }
    expect(connectionErrorClass(const KasseneckApiError('createReceipt', 'x', code: 'session_expired')), 'other');
    expect(connectionErrorClass(const KasseneckApiError('createReceipt', 'x', code: 'validation')), 'other');
    expect(connectionErrorClass(StateError('irgendwas')), 'other');
  });

  test('posKeepScreenOn ohne Wert → signedIn', () {
    expect(PosKeepScreenOn.values.map((w) => w.value), ['always', 'signed_in', 'never']);
    expect(posDeviceOptionalChoices, contains('keepScreenOn'));
    expect(posKeepScreenOn(null), PosKeepScreenOn.signedIn);
    expect(posKeepScreenOn(const PosDeviceSettings()), PosKeepScreenOn.signedIn);
    for (final w in PosKeepScreenOn.values) {
      final d = PosDeviceSettings.fromJson({'keepScreenOn': w.value});
      expect(d.keepScreenOn, w);
      expect(posKeepScreenOn(d), w);
      expect(d.toJson()['keepScreenOn'], w.value);
    }
    expect(const PosDeviceSettings().toJson().containsKey('keepScreenOn'), isFalse);
    expect(const PosDeviceSettings().merge({'keepScreenOn': 'never'}).keepScreenOn, PosKeepScreenOn.never);
    expect(PosDeviceSettings.fromJson({'keepScreenOn': 'never'}).merge({'keepScreenOn': null}).keepScreenOn, isNull);
  });

  test('Texte: network.offline_retrying und die Beschriftungen von keepScreenOn', () {
    expect(messageText('network.offline_retrying'), 'Keine Verbindung – die Kasse versucht es weiter.');
    for (final k in ['settings.keep_screen_on', 'settings.keep_screen_on_always', 'settings.keep_screen_on_signed_in', 'settings.keep_screen_on_never']) {
      expect(labelText(k), isNotEmpty, reason: k);
    }
  });
}
