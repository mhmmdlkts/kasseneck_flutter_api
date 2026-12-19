import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/printing.dart';

/// Die Netzsuche nach Druckern: nur Verbindungsaufbau, kein Byte.
void main() {
  Future<List<LocalIpv4>> wlan() async =>
      const [LocalIpv4(name: 'wlan0', address: '192.168.0.7')];

  test('zwei offene Adressen im Netz: beide gefunden, nach Adresse sortiert',
      () async {
    final geprueft = <String>[];
    final ergebnis = await discoverNetworkPrinters(
      interfaces: wlan,
      probe: (host, port, _) async {
        geprueft.add('$host:$port');
        // Die hoehere Adresse antwortet zuerst.
        if (host == '192.168.0.50') {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return true;
        }
        return host == '192.168.0.120' || host == '192.168.0.9';
      },
    );
    expect(
      [for (final f in ergebnis.found) '${f.host}:${f.port}'],
      ['192.168.0.9:9100', '192.168.0.50:9100', '192.168.0.120:9100'],
    );
    expect(geprueft, hasLength(253));
    expect(geprueft, isNot(contains('192.168.0.7:9100')),
        reason: 'die eigene Adresse wird nie geprueft');
    expect(ergebnis.stopped, isFalse);
    expect(ergebnis.scanned.single.subnet, '192.168.0.0/24');
  });

  test('zwei Netze: numerisch sortiert ueber beide, nicht nach Text', () async {
    final ergebnis = await discoverNetworkPrinters(
      interfaces: () async => const [
        LocalIpv4(name: 'wlan0', address: '192.168.10.7'),
        LocalIpv4(name: 'eth0', address: '192.168.2.7'),
      ],
      probe: (host, port, _) async =>
          host == '192.168.10.5' || host == '192.168.2.80',
    );
    expect([for (final f in ergebnis.found) f.host],
        ['192.168.2.80', '192.168.10.5']);
  });

  test('Selbstvergabe-Adressen (169.254.x) werden nicht abgesucht', () async {
    var proben = 0;
    final ergebnis = await discoverNetworkPrinters(
      interfaces: () async =>
          const [LocalIpv4(name: 'en5', address: '169.254.10.20')],
      probe: (_, _, _) async {
        proben++;
        return true;
      },
    );
    expect(proben, 0);
    expect(ergebnis.found, isEmpty);
    expect(ergebnis.scanned, isEmpty);
  });

  test('das Budget beendet die Suche; was bis dahin gefunden ist, bleibt',
      () async {
    var proben = 0;
    final ergebnis = await discoverNetworkPrinters(
      interfaces: wlan,
      budget: const Duration(milliseconds: 60),
      concurrency: 1,
      probe: (host, _, _) async {
        proben++;
        await Future<void>.delayed(const Duration(milliseconds: 15));
        return host == '192.168.0.1';
      },
    );
    expect([for (final f in ergebnis.found) f.host], ['192.168.0.1']);
    expect(ergebnis.stopped, isFalse);
    expect(proben, lessThan(10), reason: 'nach dem Budget keine Probe mehr');
  });

  test('shouldStop: nach dem ersten Fund keine Probe mehr, stopped', () async {
    final geprueft = <String>[];
    final ergebnis = await discoverNetworkPrinters(
      interfaces: () async => const [
        LocalIpv4(name: 'wlan0', address: '192.168.0.7'),
        LocalIpv4(name: 'eth0', address: '10.0.0.7'),
      ],
      concurrency: 1,
      shouldStop: () => geprueft.contains('192.168.0.3'),
      probe: (host, _, _) async {
        geprueft.add(host);
        return host == '192.168.0.3';
      },
    );
    expect(geprueft, ['192.168.0.1', '192.168.0.2', '192.168.0.3']);
    expect(ergebnis.stopped, isTrue);
    expect([for (final f in ergebnis.found) f.host], ['192.168.0.3']);
    expect(ergebnis.scanned, hasLength(1),
        reason: 'das zweite Netz wird nicht mehr begonnen');
  });

  test('shouldStop schon vor dem Start: keine einzige Probe', () async {
    var proben = 0;
    final ergebnis = await discoverNetworkPrinters(
      interfaces: wlan,
      shouldStop: () => true,
      probe: (_, _, _) async {
        proben++;
        return true;
      },
    );
    expect(proben, 0);
    expect(ergebnis.stopped, isTrue);
  });

  test('wirft die Netzauskunft oder eine Probe, scheitert die Suche nicht',
      () async {
    final ohneNetz = await discoverNetworkPrinters(
      interfaces: () async => throw const SocketException('kein Netz'),
      probe: (_, _, _) async => true,
    );
    expect(ohneNetz.found, isEmpty);

    final eineWirft = await discoverNetworkPrinters(
      interfaces: wlan,
      probe: (host, _, _) async {
        if (host == '192.168.0.4') throw const SocketException('gestoert');
        return host == '192.168.0.50';
      },
    );
    expect([for (final f in eineWirft.found) f.host], ['192.168.0.50']);
  });

  test('die echte Probe baut nur die Verbindung auf: am Geraet kommen 0 Bytes an',
      () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final bytes = Completer<int>();
    server.listen((socket) {
      var anzahl = 0;
      socket.listen((b) => anzahl += b.length,
          onDone: () => bytes.complete(anzahl),
          onError: (_) => bytes.complete(anzahl),
          cancelOnError: true);
    });
    expect(
      await printerTcpReachable(
          '127.0.0.1', server.port, const Duration(seconds: 1)),
      isTrue,
    );
    expect(await bytes.future.timeout(const Duration(seconds: 5)), 0);
  });

  test('die echte Probe an einem geschlossenen Port: false, kein Fehler',
      () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    expect(
      await printerTcpReachable(
          '127.0.0.1', port, const Duration(milliseconds: 500)),
      isFalse,
    );
  });
}
