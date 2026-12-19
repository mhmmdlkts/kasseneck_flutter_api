import '../net/lan_scan.dart';

export '../net/lan_scan.dart' show LocalIpv4, ScannedHpsSubnet;

/// Ein Geraet, das am Druckerport eine Verbindung annimmt.
///
/// Mehr weiss die Suche nicht: auch ein Buero-Laserdrucker lauscht auf 9100.
/// Ob es ein Bondrucker ist, zeigt erst eine Abfrage oder ein Bon.
class DiscoveredNetworkPrinter {
  const DiscoveredNetworkPrinter({required this.host, required this.port});

  final String host;
  final int port;

  @override
  bool operator ==(Object other) =>
      other is DiscoveredNetworkPrinter &&
      other.host == host &&
      other.port == port;

  @override
  int get hashCode => Object.hash(host, port);

  @override
  String toString() => 'DiscoveredNetworkPrinter($host:$port)';
}

/// Ergebnis der Suche: Funde nach Adresse sortiert, dazu die abgesuchten Netze.
class NetworkPrinterDiscoveryResult {
  const NetworkPrinterDiscoveryResult({
    required this.found,
    required this.scanned,
    required this.stopped,
  });

  final List<DiscoveredNetworkPrinter> found;
  final List<ScannedHpsSubnet> scanned;

  /// `shouldStop` hat die Suche beendet: [found] ist nicht vollstaendig.
  final bool stopped;

  @override
  String toString() =>
      'NetworkPrinterDiscoveryResult(${found.length} gefunden, ${scanned.length} Netze${stopped ? ', abgebrochen' : ''})';
}

/// Prueft, ob sich an [host]:[port] eine TCP-Verbindung aufbauen laesst.
typedef PrinterTcpProbe = Future<bool> Function(
    String host, int port, Duration timeout);

/// Baut die Verbindung auf und beendet sie sofort, ohne ein Byte zu senden.
Future<bool> printerTcpReachable(String host, int port, Duration timeout) =>
    hpsTcpReachable(host, port, timeout);

/// Sucht im eigenen Netz nach Geraeten, die am Druckerport lauschen.
///
/// **Es geht kein Byte hinaus.** Ein Buero-Laserdrucker druckt, was auf 9100
/// ankommt; die Suche baut deshalb nur die Verbindung auf und schliesst sie.
///
/// [budget] deckelt den ganzen Durchlauf; was bis dahin gefunden wurde, bleibt
/// im Ergebnis. [shouldStop] wird vor jeder Probe gefragt und beendet die
/// Suche (z. B. weil eine Kartenzahlung beginnt).
///
/// Wirft nie: ohne Netz oder ohne Freigabe ist das Ergebnis leer. iOS ab 14
/// verlangt `NSLocalNetworkUsageDescription` in der `Info.plist`; ohne
/// Freigabe bleibt die Suche ohne Fehler leer.
///
/// [interfaces] und [probe] sind Naehte fuer Tests.
Future<NetworkPrinterDiscoveryResult> discoverNetworkPrinters({
  int port = 9100,
  Duration budget = const Duration(seconds: 8),
  Duration probeTimeout = const Duration(milliseconds: 800),
  int concurrency = 64,
  Future<List<LocalIpv4>> Function()? interfaces,
  PrinterTcpProbe probe = printerTcpReachable,
  bool Function()? shouldStop,
}) async {
  final clock = Stopwatch()..start();
  var stopped = false;
  bool abbrechen() => stopped = stopped || (shouldStop?.call() ?? false);

  List<LocalIpv4> eigene;
  try {
    eigene = await (interfaces ?? listLocalIpv4)();
  } catch (_) {
    eigene = const <LocalIpv4>[];
  }

  final scanned = <ScannedHpsSubnet>[];
  final hosts = <String>{};
  for (final netz in selectScanInterfaces(eigene)) {
    if (abbrechen() || clock.elapsed >= budget) break;
    final adressen = subnetHosts(netz.address);
    scanned.add(ScannedHpsSubnet(
      interface: netz.name,
      subnet: subnetOf(netz.address),
      hosts: adressen.length,
    ));
    hosts.addAll(await scanSubnet(
      hosts: adressen,
      port: port,
      timeout: probeTimeout,
      concurrency: concurrency,
      budget: budget - clock.elapsed,
      probe: (host, port, timeout) async {
        try {
          return await probe(host, port, timeout);
        } catch (_) {
          return false;
        }
      },
      shouldStop: abbrechen,
    ));
  }
  // Zwei Netze koennen dieselbe Adresse nie doppelt liefern, die eigene einer
  // zweiten Schnittstelle aber schon: das eigene Geraet ist kein Drucker.
  hosts.removeAll(<String>[for (final e in eigene) e.address]);

  return NetworkPrinterDiscoveryResult(
    found: List<DiscoveredNetworkPrinter>.unmodifiable(<DiscoveredNetworkPrinter>[
      for (final host in hosts.toList()..sort(_nachAdresse))
        DiscoveredNetworkPrinter(host: host, port: port),
    ]),
    scanned: List<ScannedHpsSubnet>.unmodifiable(scanned),
    stopped: stopped,
  );
}

/// `192.168.2.80` vor `192.168.10.5`: Teil fuer Teil als Zahl.
int _nachAdresse(String a, String b) {
  final x = a.split('.').map(int.parse).toList();
  final y = b.split('.').map(int.parse).toList();
  for (var i = 0; i < 4; i++) {
    if (x[i] != y[i]) return x[i].compareTo(y[i]);
  }
  return 0;
}
