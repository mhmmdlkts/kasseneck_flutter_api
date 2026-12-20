/// Positionen und Rueckgabe-Wahl eines Stornos fuer die Nutzlast – der eine
/// Bau fuer beide Storno-Wege (`RegisterReceiptClient.cancelReceipt` und
/// `KasseneckApi.cancelReceipt`). Zwilling von `pruefeRueckgabeWahl` und dem
/// Nutzlastbau in `cancelReceipt` des JS-Pakets. Paketintern.
library;

import '../register/fehler.dart' show KasseneckValidationError;
import 'belege.dart' show CancellationItem;
import 'rueckgabe.dart';
import 'storno.dart' show isTipRefundSource, tipRefundSources;

/// `items` und `returnDisposition` der Storno-Nutzlast, geprueft **bevor**
/// etwas hinausgeht.
///
/// Ohne Wahl ist die Nutzlast genau die von bisher (`{index, quantity}` je
/// Position, kein `returnDisposition`). Eine Wahl je Position haengt hinter
/// `quantity`; sie braucht ihre Position in [items] (ohne [items] ist es ein
/// Vollstorno, dann gilt allein [returnDisposition]). Ein Wert ausserhalb von
/// [returnDispositions] wirft [KasseneckValidationError] (`request`).
///
/// [itemAmountsCents] sind Teilerstattungen: Index im Original -> Cent. Sie
/// haengen hinter den Mengen; eine Position traegt entweder eine Menge oder
/// einen Betrag.
({List<Map<String, Object>>? items, String? returnDisposition}) cancellationPayload(
  String name, {
  List<CancellationItem>? items,
  String? returnDisposition,
  Map<int, String>? itemReturnDispositions,
  Map<int, int>? itemAmountsCents,
}) {
  if (items != null && items.isEmpty) {
    throw KasseneckValidationError(name, 'positionen muss eine nicht leere Liste sein', 'request');
  }
  if (items != null && items.any((p) => p.index < 0 || p.quantity < 1)) {
    throw KasseneckValidationError(name, 'Storno-Menge muss eine ganze Zahl >= 1 sein', 'request');
  }
  if (itemAmountsCents != null) {
    if (itemAmountsCents.isEmpty) {
      throw KasseneckValidationError(name, 'itemAmountsCents darf nicht leer sein (weglassen)', 'request');
    }
    if (itemAmountsCents.entries.any((e) => e.key < 0 || e.value < 1)) {
      throw KasseneckValidationError(name, 'itemAmountsCents: je Position ganze Cent ab 1', 'request');
    }
    if ((items ?? const []).any((p) => itemAmountsCents.containsKey(p.index))) {
      throw KasseneckValidationError(name, 'itemAmountsCents: eine Position traegt entweder eine Menge oder einen Betrag', 'request');
    }
  }
  if (returnDisposition != null) _gueltig(name, returnDisposition, 'returnDisposition');
  final wahl = itemReturnDispositions ?? const <int, String>{};
  if (wahl.isNotEmpty) {
    if (items == null) {
      throw KasseneckValidationError(
          name, 'itemReturnDispositions gibt es nur mit items; fuer den ganzen Beleg returnDisposition angeben', 'request');
    }
    final indizes = {for (final p in items) p.index};
    for (final index in wahl.keys) {
      if (!indizes.contains(index)) {
        throw KasseneckValidationError(name, 'itemReturnDispositions[$index]: die Position steht nicht in items', 'request');
      }
    }
  }
  final positionen = items == null && itemAmountsCents == null
      ? null
      : [
          for (final (i, p) in (items ?? const <CancellationItem>[]).indexed)
            {
              'index': p.index,
              'quantity': p.quantity,
              if (wahl[p.index] case final w?) 'returnDisposition': _gueltig(name, w, 'items[$i].returnDisposition'),
            },
          for (final MapEntry(key: index, value: cents) in (itemAmountsCents ?? const <int, int>{}).entries)
            {'index': index, 'amountCents': cents},
        ];
  return (items: positionen, returnDisposition: returnDisposition);
}

/// [wert] unveraendert, wenn er eine Rueckgabe-Wahl ist; sonst wirft es.
String _gueltig(String name, String wert, String pfad) {
  if (!isReturnDisposition(wert)) {
    throw KasseneckValidationError(name, '$pfad: erlaubt sind ${returnDispositions.join(', ')}', 'request');
  }
  return wert;
}

/// `refundTip` und `tipRefundSource` der Storno-Nutzlast (Schichten-Spec,
/// Nachtrag 5), geprueft **bevor** etwas hinausgeht: eine Quelle nur aus
/// `tipRefundSources` und nicht zusammen mit `refundTip: false`. Ohne beides
/// bleibt die Nutzlast die von bisher. Zwilling der Pruefung in
/// `cancelReceipt` des JS-Pakets. Paketintern.
Map<String, Object> tipChoicePayload(String name, {bool? refundTip, String? tipRefundSource}) {
  if (tipRefundSource != null && !isTipRefundSource(tipRefundSource)) {
    throw KasseneckValidationError(name, 'tipRefundSource: erlaubt sind ${tipRefundSources.join(', ')}', 'request');
  }
  if (tipRefundSource != null && refundTip == false) {
    throw KasseneckValidationError(name, 'tipRefundSource nur, wenn das Trinkgeld zurueckgeht (refundTip nicht false)', 'request');
  }
  return {'refundTip': ?refundTip, 'tipRefundSource': ?tipRefundSource};
}

/// Rueckgabe als Gutschein (npm 1.25.0, mit API-Schluessel seit npm 1.55.0):
/// nur `voucher`, nie mit Zahlungen, immer mit Schluessel (1 bis 120 Zeichen).
/// Den Schluessel braucht auch eine Teilerstattung ([mitBetrag]): anders als
/// eine Menge ginge ein Betrag bei einer Wiederholung sonst zweimal durch.
/// Wirft vor dem Senden; ohne [refundAs], [mitBetrag] und [idempotencyKey]
/// passiert nichts. Gilt fuer Kassenweg und Fassade gleich.
void refundAsPruefen(String name, {String? refundAs, String? idempotencyKey, required bool mitZahlungen, bool mitBetrag = false}) {
  if (refundAs != null) {
    if (refundAs != 'voucher') throw KasseneckValidationError(name, 'refundAs: erlaubt ist nur voucher (oder weglassen)', 'request');
    if (mitZahlungen) {
      throw KasseneckValidationError(name, 'refundAs und payments gehen nicht zusammen: die Rueckzahlung baut der Server', 'request');
    }
  }
  if (refundAs != null || mitBetrag || idempotencyKey != null) {
    final k = idempotencyKey;
    if (k == null || k.trim().isEmpty || k.length > 120) {
      throw KasseneckValidationError(name, 'idempotencyKey muss ein Text mit 1 bis 120 Zeichen sein (Pflicht mit refundAs und mit Betraegen)', 'request');
    }
  }
}
