/// Kuechenbon einer Bestellung der Lieferplattformen (`slip` aus
/// `claimPlatformOrderSlip`): Nummer gross, Gerichte mit Zusaetzen, jede Notiz
/// fett und nie gekuerzt (Allergien). Kein Preis, kein Gast. Zwilling von
/// `receipt/kitchen-slip.ts` im JS-Paket (1.61.0), gemeinsame Prueffaelle in
/// `kitchen-slip-cases.json`.
library;

import '../../models/receipt_layout.dart';
import '../../services/vienna_time.dart';
import '../kasse/bestellungen.dart';
import '../kasse/einstellungen.dart' show PosPaperSize;
import '../kasse/texte.dart';

/// Version des Layout-Regelwerks, mit dem dieser Bon gebaut ist.
const int _regelwerk = 2;

const Map<String, String> _wer = {
  'delivery_by_merchant': 'orders.we_deliver',
  'delivery_by_courier': 'orders.courier',
  'pickup': 'orders.pickup',
  'dine_in': 'orders.dine_in',
};

LayoutTextLine _text(String t, {bool bold = false, LayoutAlign align = LayoutAlign.left}) =>
    LayoutTextLine(text: t, align: align, bold: bold);

LayoutColumnsLine _paar(String links, String rechts) => LayoutColumnsLine([
      LayoutColumn(text: links, width: 6, align: LayoutAlign.left),
      LayoutColumn(text: rechts, width: 6, align: LayoutAlign.right),
    ], bold: true);

/// Wiener Wanduhr; unlesbar -> `null` (die Angabe faellt weg, der Bon bleibt).
DateTime? _wien(String? iso) {
  final t = iso == null ? null : DateTime.tryParse(iso);
  return t == null ? null : ViennaTime.toWallClock(ViennaTime.parseServerTimeStamp(iso!));
}

String _zwei(int n) => n.toString().padLeft(2, '0');

/// `HH:mm`, an einem anderen Wiener Tag als [tag] mit Datum davor (`25.12. 12:00`).
String? _uhr(String? iso, DateTime? tag) {
  final t = _wien(iso);
  if (t == null) return null;
  final uhr = '${_zwei(t.hour)}:${_zwei(t.minute)}';
  final andererTag = tag != null && (t.year != tag.year || t.month != tag.month || t.day != tag.day);
  return andererTag ? '${_zwei(t.day)}.${_zwei(t.month)}. $uhr' : uhr;
}

List<LayoutLine> _gericht(KitchenSlipItem p, int tiefe) {
  final einzug = '    ' * tiefe;
  final name = tiefe == 0 ? '${p.quantity} x ${p.name}' : '$einzug+ ${p.quantity > 1 ? '${p.quantity} x ' : ''}${p.name}';
  return [
    _text(name, bold: tiefe == 0),
    for (final e in p.extras) ..._gericht(e, tiefe + 1),
    for (final n in p.notes ?? const <String>[]) _text('$einzug    $n', bold: true),
  ];
}

/// Der Kuechenbon im Zeilenmodell. [paperSize] ist die Breite des Bauplans
/// (Vorgabe `mm58`); die Druckbreite waehlt der Druckweg.
ReceiptLayout kitchenSlipLayout(KitchenSlip slip, {PosPaperSize paperSize = PosPaperSize.mm58}) {
  final zeilen = <LayoutLine>[_text(labelText('orders.kitchen').toUpperCase(), align: LayoutAlign.center, bold: true)];
  if (slip.reprint) zeilen.add(LayoutBannerLine(text: labelText('orders.slip_reprint').toUpperCase()));
  zeilen.add(const LayoutSpaceLine());
  if (slip.number case final nummer?) {
    zeilen.add(LayoutTextLine(text: nummer, align: LayoutAlign.center, bold: true, large: true));
  }

  final tag = _wien(slip.createdAt);
  final fertig = _uhr(slip.readyBy, tag);
  final bereit = fertig == null ? '' : '${labelText('orders.ready_at')} $fertig';
  // Mit Datum passt die Zeit nicht mehr in die halbe Zeile: dann steht sie allein.
  final allein = bereit.length > 15;
  final eingang = _uhr(slip.createdAt, tag);
  final wer = _wer[slip.fulfillment];
  zeilen.add(_paar(platformOrderNames[slip.platform] ?? labelText('orders.platform_other'), wer == null ? '' : labelText(wer)));
  if (eingang != null || (bereit.isNotEmpty && !allein)) {
    zeilen.add(_paar(eingang == null ? '' : '${labelText('orders.slip_received')} $eingang', allein ? '' : bereit));
  }
  if (_uhr(slip.scheduledFor, tag) case final bestellt?) zeilen.add(_text('${labelText('orders.preorder')} $bestellt', bold: true));
  if (allein) zeilen.add(_text(bereit, bold: true));

  zeilen.add(const LayoutRuleLine());
  for (final p in slip.items) {
    zeilen.addAll(_gericht(p, 0));
  }
  final notizen = [?slip.kitchenNote, ...?slip.otherNotes];
  if (notizen.isNotEmpty) zeilen.addAll([const LayoutRuleLine(), for (final n in notizen) _text(n, bold: true)]);
  if (slip.otherNotes == null) zeilen.addAll([const LayoutRuleLine(), _text(messageText('orders.notes_deleted'), bold: true)]);
  // Rand unten: der Zettel haengt an der Leiste, ohne dass etwas verdeckt ist.
  zeilen.add(const LayoutSpaceLine(lines: 4));
  return ReceiptLayout(lines: zeilen, paperSize: paperSize.value, ruleset: _regelwerk);
}
