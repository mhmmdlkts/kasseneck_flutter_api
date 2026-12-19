/// Das eigene Netz absuchen: die Helfer der Terminal-Suche
/// (`hobex_hps/discovery.dart`) und der Drucker-Suche
/// (`printing/network_printer_discovery.dart`).
library;

import 'dart:async';
import 'dart:io';

/// Hoechstzahl abgesuchter Netze.
const int hpsMaxScanInterfaces = 4;

/// Ein abgesuchtes Netz -- fuer die Anzeige in der Kasse und die Fehlersuche.
class ScannedHpsSubnet {
  const ScannedHpsSubnet({
    required this.interface,
    required this.subnet,
    required this.hosts,
  });

  final String interface;

  /// Netz in Schreibweise `192.168.0.0/24`.
  final String subnet;

  /// Zahl der eingeplanten Adressen. Bricht das Budget den Scan ab, wurden es
  /// weniger -- die Zahl sagt, wie gross das Netz ist, nicht wie weit man kam.
  final int hosts;

  @override
  String toString() => 'ScannedHpsSubnet($interface, $subnet, $hosts)';
}

/// Eine IPv4-Adresse dieses Geraets auf einer Schnittstelle.
class LocalIpv4 {
  const LocalIpv4({required this.name, required this.address});

  final String name;
  final String address;

  @override
  String toString() => 'LocalIpv4($name, $address)';
}

/// Prueft, ob sich an [host]:[port] eine TCP-Verbindung aufbauen laesst.
typedef HpsTcpProbe = Future<bool> Function(
    String host, int port, Duration timeout);

/// Klopft [hosts] auf einen offenen [port] ab und liefert die erreichbaren,
/// in der Reihenfolge von [hosts].
///
/// [shouldStop] wird vor jeder Probe gefragt: meldet es `true`, beginnt keine
/// weitere. Laufende Proben enden fuer sich.
Future<List<String>> scanSubnet({
  required List<String> hosts,
  required int port,
  required Duration timeout,
  required int concurrency,
  required Duration budget,
  required HpsTcpProbe probe,
  bool Function()? shouldStop,
}) async {
  final erreichbar = <String>{};
  final clock = Stopwatch()..start();
  var next = 0;

  Future<void> worker() async {
    while (true) {
      if (next >= hosts.length) return;
      if (clock.elapsed >= budget) return;
      if (shouldStop != null && shouldStop()) return;
      final host = hosts[next++];
      if (await probe(host, port, timeout)) erreichbar.add(host);
    }
  }

  final arbeiter = concurrency < hosts.length ? concurrency : hosts.length;
  if (arbeiter <= 0) return const <String>[];
  await Future.wait(List<Future<void>>.generate(arbeiter, (_) => worker()));

  return hosts.where(erreichbar.contains).toList();
}

/// Prueft, ob sich an [host]:[port] eine TCP-Verbindung aufbauen laesst.
Future<bool> hpsTcpReachable(String host, int port, Duration timeout) async {
  try {
    final socket = await Socket.connect(host, port, timeout: timeout);
    socket.destroy();
    return true;
  } on SocketException {
    return false;
  } on TimeoutException {
    return false;
  }
}

/// Die IPv4-Adressen dieses Geraets, ohne Loopback.
Future<List<LocalIpv4>> listLocalIpv4() async {
  final interfaces = await NetworkInterface.list(
    includeLoopback: false,
    type: InternetAddressType.IPv4,
  );
  return <LocalIpv4>[
    for (final interface in interfaces)
      for (final address in interface.addresses)
        LocalIpv4(name: interface.name, address: address.address),
  ];
}

/// Waehlt aus, welche Netze abgeklopft werden.
///
/// Draussen bleiben die Selbstvergabe-Adressen (`169.254.x` -- dort steht nie
/// ein eingerichtetes Terminal) und unbrauchbare Adressen. Zwei
/// Schnittstellen im selben /24 ergeben einen Scan, und mehr als [max] Netze
/// werden nicht abgesucht.
///
/// Loopback wird hier bewusst NICHT aussortiert: [listLocalIpv4] liefert es
/// gar nicht erst, und so kann ein Test das Loopback-Netz einschieben und
/// gegen einen wirklich lauschenden Port scannen.
List<LocalIpv4> selectScanInterfaces(
  List<LocalIpv4> all, {
  int max = hpsMaxScanInterfaces,
}) {
  final chosen = <LocalIpv4>[];
  final seen = <String>{};
  for (final interface in all) {
    final address = interface.address;
    if (subnetHosts(address).isEmpty) continue;
    if (address.startsWith('169.254.')) continue;
    if (!seen.add(subnetOf(address))) continue;
    chosen.add(interface);
    if (chosen.length >= max) break;
  }
  return chosen;
}

/// Das /24 zu einer Adresse in Schreibweise `192.168.0.0/24`.
///
/// Eine unbrauchbare Adresse kommt unveraendert zurueck -- der Wert steht nur
/// im Bericht, er darf die Suche nicht kippen.
String subnetOf(String address) {
  final parts = address.split('.');
  if (parts.length != 4) return address;
  return '${parts.take(3).join('.')}.0/24';
}

/// Alle Adressen des /24 zu [address], ohne die eigene.
List<String> subnetHosts(String address) {
  final parts = address.split('.');
  if (parts.length != 4) return const <String>[];
  final prefix = parts.take(3).join('.');
  final own = int.tryParse(parts[3]);
  if (own == null) return const <String>[];

  final hosts = <String>[];
  for (var i = 1; i <= 254; i++) {
    if (i == own) continue;
    hosts.add('$prefix.$i');
  }
  return hosts;
}
