/// Verbindungsprotokoll der Kasse (seit 11.39.0, Zwilling von
/// `register/verbindung.ts` im npm-Paket 1.48.0, nur unter `/api/v3`): die
/// Kasse schreibt lokal mit, wie es um ihre Verbindung steht, und schickt es
/// gesammelt an den Server (`reportRegisterConnectionLog`). Der Server legt es
/// je Geraet 30 Tage ab; der Admin liest es, um Probleme vor Ort zu klaeren.
///
/// Inhalt nur Technik: keine Kundendaten, keine Betraege, keine IP-Adresse,
/// kein Token. Fehlerhafte Ereignisse verwirft der Server einzeln
/// (`dropped`), der Rest wird angenommen (`accepted`).
///
/// Grenzen (Vertrag v3): 1 bis 200 Ereignisse je Bericht; `at` in
/// Millisekunden, hoechstens 72 h alt und hoechstens 5 min in der Zukunft;
/// `endpoint` nur Buchstaben (bis 64); `code` nur `a-z` und `_` (bis 48).
library;

/// Arten eines Ereignisses (Feld `kind`).
const List<String> connectionLogKinds = [
  'call_failed',
  'calls',
  'foreground',
  'background',
  'offline',
  'online',
  'session_resumed',
  'session_ended',
];

/// Ein Ereignis. Welche Felder gelten, haengt an [kind]: `call_failed` braucht
/// [endpoint] und [errorClass], `calls` braucht [total] und [failed]; der
/// Server verwirft ein Ereignis ohne seine Pflichtfelder.
class ConnectionLogEvent {
  const ConnectionLogEvent({
    required this.at,
    required this.kind,
    this.endpoint,
    this.errorClass,
    this.durationMs,
    this.retryOkAfterMs,
    this.total,
    this.failed,
    this.medianMs,
    this.maxMs,
    this.code,
    this.afterMs,
  });

  /// Zeitpunkt in Millisekunden seit 1970.
  final int at;

  /// Eine der [connectionLogKinds].
  final String kind;
  final String? endpoint;

  /// Siehe `connectionErrorClass`.
  final String? errorClass;
  final int? durationMs;
  final int? retryOkAfterMs;
  final int? total;
  final int? failed;
  final int? medianMs;
  final int? maxMs;
  final String? code;
  final int? afterMs;

  /// Aus der Drahtform, etwa aus dem lokalen Puffer der Kasse. Ohne `at`
  /// (Ganzzahl) oder `kind` (Text) ist es kein Ereignis ([FormatException]);
  /// ein anderes Feld mit falschem Typ faellt still weg.
  factory ConnectionLogEvent.fromJson(Map<String, dynamic> json) {
    final at = json['at'];
    final kind = json['kind'];
    if (at is! int || kind is! String) throw const FormatException('ConnectionLogEvent: at und kind erwartet');
    int? ganz(String k) => json[k] is int ? json[k] as int : null;
    String? text(String k) => json[k] is String ? json[k] as String : null;
    return ConnectionLogEvent(
      at: at,
      kind: kind,
      endpoint: text('endpoint'),
      errorClass: text('errorClass'),
      durationMs: ganz('durationMs'),
      retryOkAfterMs: ganz('retryOkAfterMs'),
      total: ganz('total'),
      failed: ganz('failed'),
      medianMs: ganz('medianMs'),
      maxMs: ganz('maxMs'),
      code: text('code'),
      afterMs: ganz('afterMs'),
    );
  }

  Map<String, dynamic> toJson() => {
        'at': at,
        'kind': kind,
        'endpoint': ?endpoint,
        'errorClass': ?errorClass,
        'durationMs': ?durationMs,
        'retryOkAfterMs': ?retryOkAfterMs,
        'total': ?total,
        'failed': ?failed,
        'medianMs': ?medianMs,
        'maxMs': ?maxMs,
        'code': ?code,
        'afterMs': ?afterMs,
      };

  @override
  String toString() => 'ConnectionLogEvent(${toJson()})';
}

/// Ein Bericht: Kopf des Geraets und die Ereignisse seit dem letzten Bericht.
class ConnectionLogReport {
  const ConnectionLogReport({
    required this.appVersion,
    required this.platform,
    this.osVersion,
    this.model,
    required this.events,
  });

  /// Fassung der Kasse (bis 32 Zeichen).
  final String appVersion;

  /// `android`, `ios` oder `web`.
  final String platform;

  /// Fassung des Betriebssystems (bis 32 Zeichen).
  final String? osVersion;

  /// Geraetemodell (bis 64 Zeichen).
  final String? model;
  final List<ConnectionLogEvent> events;

  Map<String, dynamic> toJson() => {
        'appVersion': appVersion,
        'platform': platform,
        'osVersion': ?osVersion,
        'model': ?model,
        'events': [for (final e in events) e.toJson()],
      };
}

/// Ergebnis eines Berichts: angenommene und verworfene Ereignisse.
class ConnectionLogResult {
  const ConnectionLogResult({required this.accepted, required this.dropped});
  final int accepted;
  final int dropped;

  @override
  bool operator ==(Object other) => other is ConnectionLogResult && other.accepted == accepted && other.dropped == dropped;

  @override
  int get hashCode => Object.hash(accepted, dropped);

  @override
  String toString() => 'ConnectionLogResult(accepted: $accepted, dropped: $dropped)';
}
