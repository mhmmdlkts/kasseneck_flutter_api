/// Transport der Lager-API: der `api_key` des Kontos als Bearer an
/// `api.kasseneck.at/v3`, Zwilling von `inventoryKeyAuth` + `createTransport`
/// im JS-Paket.
///
/// Wie `InvoiceTransport` **ohne** Kassen-Token: gelesen wird am Konto, nicht
/// an einer Kasse. **Der Schluessel gehoert auf einen Server**, etwa in das
/// Backend eines Online-Shops, nie in eine App, die Kunden installieren.
///
/// **Nichts wird wiederholt.** Lesen hat keine Wirkung und darf nach einem
/// Zeitlimit erneut gerufen werden; bei `rate_limited` vorher
/// `inventoryRetryAfterSec` warten. Jeder Aufruf mit Wirkung meldet nach
/// Zeitlimit, Netzfehler, HTTP 5xx oder unlesbarer Antwort Ausgang unklar.
/// Lager schreiben und Reservierungen tragen einen `idempotencyKey`: dann mit
/// **demselben** Schluessel erneut senden, nie mit einem neuen. Die
/// Webhook-Aufrufe haben keinen Schluessel: erst nachlesen (`listWebhooks`,
/// bei der Probesendung `listWebhookDeliveries`), nicht erneut senden.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../register/fehler.dart';
import '../v3.dart';

/// Standardadresse der Lager-API (die oeffentliche Basis).
const String kInventoryBaseUrl = kPublicBaseUrl;

class InventoryTransport {
  /// [baseUrl] muss auf `/v3` enden, sonst wirft schon das Anlegen.
  InventoryTransport({
    required String apiKey,
    String? baseUrl,
    http.Client? httpClient,
    Duration? timeout,
    String? clientHeader,
    bool omitKasseneckHeaders = false,
  })  : _apiKey = apiKey.trim(),
        baseUrl = v3BaseUrl('InventoryTransport', baseUrl, kInventoryBaseUrl),
        _kopf = V3Headers('InventoryTransport', clientHeader: clientHeader, omit: omitKasseneckHeaders),
        _http = httpClient ?? http.Client(),
        _timeout = timeout ?? const Duration(seconds: 30) {
    // Geprueft wird nur, was ohne Netz sicher falsch ist. Die Meldung nennt die
    // Art des Schluessels, nie seinen Wert.
    if (_apiKey.isEmpty) {
      throw const KasseneckValidationError('InventoryTransport', 'apiKey fehlt', 'request');
    }
    if (RegExp(r'^pk_(live|test)_', caseSensitive: false).hasMatch(_apiKey)) {
      throw const KasseneckValidationError('InventoryTransport',
          'das ist ein Partner-Schluessel (pk_…); die Lager-API nimmt den api_key des Kontos (kr_…)', 'request');
    }
    if (RegExp(r'^cb_(live|test)_', caseSensitive: false).hasMatch(_apiKey)) {
      throw const KasseneckValidationError('InventoryTransport',
          'das ist ein Kassen-Token (cb_…); die Lager-API nimmt den api_key des Kontos (kr_…)', 'request');
    }
  }

  final String _apiKey;
  final String baseUrl;
  final V3Headers _kopf;
  final http.Client _http;
  final Duration _timeout;

  /// Einen Aufruf absetzen; liefert `data` ohne Huelle.
  Future<Map<String, dynamic>> call(String name, Map<String, dynamic> params) async {
    // Ein Probelauf (`previewGoodsReceipt`, `previewStockLoss`) bleibt nach einem Zeitlimit
    // `rejected`, jeder Aufruf mit Wirkung `unknown`; entschieden an genau
    // den Parametern, die hinausgehen.
    final probelauf = isDryRun(name, params);
    final antwort = await _senden(name, params, probelauf);
    final huelle = readEnvelope(name, antwort, dryRun: probelauf);
    if (huelle['status'] == 'success') return envelopeData(name, huelle, antwort.statusCode, dryRun: probelauf);
    throw envelopeError(name, huelle);
  }

  /// Einen Aufruf absetzen, der eine Datei **oder** eine Nutzlast liefert
  /// (Inventurprotokoll `getStocktakePdf`: die Datei bis 9 MiB, darueber ein
  /// Lese-Link). Zwilling von `createPdfOrDataTransport` im JS-Paket, wie
  /// `InvoiceTransport.callBinary` als Methode des Transports.
  ///
  /// Die ersten Bytes entscheiden: `%PDF` ergibt [PdfOrDataFile], eine
  /// Erfolgshuelle [PdfOrDataPayload] mit ihrer `data`, eine Fehlerhuelle
  /// denselben fachlichen Fehler wie [call]. Leer, kein JSON oder ohne
  /// Statusfeld ist unlesbar mit denselben Gruenden wie dort.
  Future<PdfOrData> callPdfOrData(String name, Map<String, dynamic> params) async {
    final probelauf = isDryRun(name, params);
    final antwort = await _senden(name, params, probelauf);
    final bytes = antwort.bodyBytes;
    if (startsWithPdf(bytes)) return PdfOrDataFile(bytes);
    final huelle = readEnvelope(name, antwort, dryRun: probelauf);
    if (huelle['status'] == 'success') {
      return PdfOrDataPayload(envelopeData(name, huelle, antwort.statusCode, dryRun: probelauf));
    }
    throw envelopeError(name, huelle);
  }

  /// Einen Aufruf absetzen, der irgendeine Datei **oder** eine Nutzlast
  /// liefert (Monatsbericht der Abgaenge `getStockLossReport` als PDF, CSV
  /// oder Daten). Zwilling von `createFileOrDataTransport` im JS-Paket.
  ///
  /// Entschieden wird an der Kopfzeile `Content-Disposition` der Art
  /// `attachment` oder `inline` (so sendet die Lager-API ihre Dateien): eine
  /// Datei kann selbst JSON sein und liesse sich am Inhalt nicht von der
  /// Erfolgshuelle trennen, eine Huelle traegt die Kopfzeile nie. Die Datei
  /// kommt als [FileOrDataFile] mit den Bytes unveraendert, dem Namen aus der
  /// Kopfzeile (nur der letzte Pfadteil, ohne Steuerzeichen) und dem
  /// Inhaltstyp der Antwort. Ohne die Kopfzeile gilt der Rumpf als Huelle wie
  /// bei [call]: Erfolg ergibt [FileOrDataPayload], Fehler denselben
  /// fachlichen Fehler.
  ///
  /// [timeout] gilt nur fuer diesen Aufruf (Anfrage und Lesen des Rumpfs),
  /// in beide Richtungen anstelle des Zeitlimits des Transports; ohne Angabe
  /// gilt dieses.
  Future<FileOrData> callFileOrData(String name, Map<String, dynamic> params, {Duration? timeout}) async {
    final probelauf = isDryRun(name, params);
    final antwort = await _senden(name, params, probelauf, timeout: timeout);
    final art = antwort.headers['content-disposition'];
    if (art != null && _dateiArt.hasMatch(art)) {
      return FileOrDataFile(
        bytes: antwort.bodyBytes,
        fileName: _dateiname(art),
        contentType: antwort.headers['content-type'],
      );
    }
    final huelle = readEnvelope(name, antwort, dryRun: probelauf);
    if (huelle['status'] == 'success') {
      return FileOrDataPayload(envelopeData(name, huelle, antwort.statusCode, dryRun: probelauf));
    }
    throw envelopeError(name, huelle);
  }

  Future<http.Response> _senden(String name, Map<String, dynamic> params, bool probelauf, {Duration? timeout}) {
    // Vor dem Senden: ein nicht serialisierbarer Parameter ist ein
    // Programmierfehler und keine Netzstoerung.
    final rumpf = jsonEncode({'params': params});
    return v3Post(
      _http,
      functionName: name,
      basis: baseUrl,
      name: name,
      headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $_apiKey'},
      kasseneck: _kopf,
      body: rumpf,
      timeout: timeout ?? _timeout,
      dryRun: probelauf,
    );
  }
}

/// Ergebnis von [InventoryTransport.callPdfOrData]: die Datei als Bytes oder
/// die `data` einer Erfolgshuelle (etwa ein Lese-Link, wenn die Datei zu gross
/// fuer die Antwort ist). Zwilling von `PdfOrData` im JS-Paket.
sealed class PdfOrData {
  const PdfOrData();
}

/// Die Antwort war eine Datei (`%PDF`).
final class PdfOrDataFile extends PdfOrData {
  const PdfOrDataFile(this.pdf);

  final Uint8List pdf;
}

/// Die Antwort war eine Erfolgshuelle; [data] ohne Huelle.
final class PdfOrDataPayload extends PdfOrData {
  const PdfOrDataPayload(this.data);

  final Map<String, dynamic> data;
}

final RegExp _dateiArt = RegExp(r'^\s*(attachment|inline)\b', caseSensitive: false);
final RegExp _dateinameKopf = RegExp(r'filename\s*=\s*"([^"]*)"|filename\s*=\s*([^;\s]+)', caseSensitive: false);
final RegExp _steuerzeichen = RegExp(r'[\x00-\x1f\x7f]');

/// Dateiname aus `Content-Disposition`; `null`, wenn keiner da ist. Ein Name
/// vom Server wird nie als Pfad benutzt: nur der letzte Teil, ohne
/// Steuerzeichen, nie `.` oder `..`.
String? _dateiname(String kopf) {
  final treffer = _dateinameKopf.firstMatch(kopf);
  final roh = treffer == null ? '' : (treffer.group(1) ?? treffer.group(2) ?? '');
  final name = roh.split(RegExp(r'[\\/]')).last.replaceAll(_steuerzeichen, '').trim();
  return name.isEmpty || name == '.' || name == '..' ? null : name;
}

/// Ergebnis von [InventoryTransport.callFileOrData]: eine Datei mit Namen und
/// Inhaltstyp oder die `data` einer Erfolgshuelle. Zwilling von `FileOrData`
/// im JS-Paket.
sealed class FileOrData {
  const FileOrData();
}

/// Die Antwort war eine Datei (`Content-Disposition: attachment` oder `inline`).
final class FileOrDataFile extends FileOrData {
  const FileOrDataFile({required this.bytes, this.fileName, this.contentType});

  /// Unveraendert, wie gesendet (eine CSV behaelt ihr BOM).
  final Uint8List bytes;

  /// Aus der Kopfzeile, ohne Pfadanteil; `null`, wenn sie keinen nennt.
  final String? fileName;

  /// `Content-Type` der Antwort; `null`, wenn sie keinen nennt.
  final String? contentType;
}

/// Die Antwort war eine Erfolgshuelle; [data] ohne Huelle.
final class FileOrDataPayload extends FileOrData {
  const FileOrDataPayload(this.data);

  final Map<String, dynamic> data;
}
