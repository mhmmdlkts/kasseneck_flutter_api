/// Der Kunde am Beleg, wie ihn der Server beim Erstellen eingefroren hat
/// (`customer`, Backend-Spec 2026-12-12-kasse-kunden): spaetere Aenderungen am
/// Kunden aendern keinen Beleg. Was nicht gedruckt wurde, fehlt. Gedruckt wird
/// er aus `KasseneckReceipt.customerDetails`; dieses Objekt ist zum Anzeigen
/// und Zuordnen da. Zwilling von `ReceiptCustomer` im npm-Paket (1.53.0).
class ReceiptCustomer {
  const ReceiptCustomer({
    required this.id,
    required this.printed,
    this.type,
    this.name,
    this.street,
    this.houseNumber,
    this.zip,
    this.city,
    this.country,
    this.vatId,
  });

  final String id;

  /// Stand der Kunde auf dem Beleg? `false`: dann gibt es nur die Kennung.
  final bool printed;

  /// `private` oder `company`; ein unbekannter kuenftiger Wert bleibt stehen.
  final String? type;
  final String? name;
  final String? street;
  final String? houseNumber;
  final String? zip;
  final String? city;

  /// ISO 3166-1, zwei Buchstaben.
  final String? country;
  final String? vatId;

  /// Den Kunden lesen; ohne Kennung `null` (kein Kunde, unlesbar).
  static ReceiptCustomer? fromJson(Object? raw) {
    if (raw is! Map) return null;
    String? text(String feld) => raw[feld] is String && (raw[feld] as String).isNotEmpty ? raw[feld] as String : null;
    final id = text('id');
    if (id == null) return null;
    return ReceiptCustomer(
      id: id,
      printed: raw['printed'] == true,
      type: text('type'),
      name: text('name'),
      street: text('street'),
      houseNumber: text('houseNumber'),
      zip: text('zip'),
      city: text('city'),
      country: text('country'),
      vatId: text('vatId'),
    );
  }

  /// Wie am Draht: fehlende Felder fehlen auch hier.
  Map<String, dynamic> toJson() => {
        'id': id,
        'printed': printed,
        'type': ?type,
        'name': ?name,
        'street': ?street,
        'houseNumber': ?houseNumber,
        'zip': ?zip,
        'city': ?city,
        'country': ?country,
        'vatId': ?vatId,
      };
}
