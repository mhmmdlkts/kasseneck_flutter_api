/// Lesen der Angaben zur Umsatzsteuer anderer Laender vom Draht (`foreignTax`, `notices`); nur paketintern.
library;

import '../../models/foreign_tax.dart';

/// Traegt [land] die Umsatzsteuer eines anderen Landes? `AT` ist wie kein Land.
bool istAusland(String? land) => land != null && land.isNotEmpty && land != 'AT';

/// Weg eines Landes vom Draht, auch in der Tagessumme; ein anderer Wert ist `unknown`.
String wegLesen(Object? method) => method is String && foreignTaxMethods.contains(method) ? method : 'unknown';

/// Liest `foreignTax`, nach Land sortiert; ohne brauchbaren Eintrag `null`. Ein unbekannter Weg wird `unknown`, der
/// Eintrag bleibt: fiele das Land weg, zaehlte seine Position als oesterreichisch und der Bon wiche von der Signatur ab.
List<ForeignTax>? auslandLesen(Object? roh) {
  if (roh is! List) return null;
  final jeLand = <String, ForeignTax>{};
  for (final e in roh) {
    if (e is! Map) continue;
    final land = e['country'];
    if (land is! String || !RegExp(r'^[A-Z]{2}$').hasMatch(land) || land == 'AT' || jeLand.containsKey(land)) continue;
    final nummer = e['number'];
    jeLand[land] = ForeignTax(country: land, method: wegLesen(e['method']), number: nummer is String && nummer.isNotEmpty ? nummer : null);
  }
  if (jeLand.isEmpty) return null;
  return List.unmodifiable(jeLand.values.toList()..sort((a, b) => a.country.compareTo(b.country)));
}

/// Liest `notices`; ohne brauchbaren Eintrag leer, nie ein Wurf (der Beleg ist schon signiert).
List<ReceiptNotice> hinweiseLesen(Object? roh) => List.unmodifiable([
      if (roh is List)
        for (final e in roh)
          if (e is Map && e['code'] is String && (e['code'] as String).isNotEmpty)
            ReceiptNotice(code: e['code'] as String, message: e['message'] is String ? e['message'] as String : ''),
    ]);
