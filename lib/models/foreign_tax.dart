/// Umsatzsteuer anderer Laender am Beleg (Fahrt ueber die Grenze, Server 2027-01), Zwilling von
/// `src/models/foreign-tax.ts` im npm-Paket.
///
/// Nur der Block `KasseneckReceipt.foreignTax` macht eine Position eines Belegs zur Auslandszeile, nie ihr eigenes Feld
/// allein: die Schnittstelle nahm frueher jedes Feld an der Position ungeprueft an. Ein alter Beleg mit `vatCountry` und
/// ohne Block wurde oesterreichisch signiert und bleibt es auch am Bon.
library;

/// Wie der Betrieb die Steuer eines Landes erklaert ([ForeignTax.method]): dort registriert, ueber den One-Stop-Shop,
/// dort Kleinunternehmer, nur befreite Fahrten, nicht bekannt.
const List<String> foreignTaxMethods = ['registered', 'oss', 'small_business', 'exempt', 'unknown'];

/// Ein Land des Belegs: wie der Betrieb die Umsatzsteuer dort erklaert und unter welcher Nummer. Der Server friert es
/// beim Ausstellen ein; der Storno uebernimmt es.
class ForeignTax {
  const ForeignTax({required this.country, required this.method, this.number});

  /// ISO-Kennzeichen, zwei Grossbuchstaben (`DE`).
  final String country;

  /// Ein Wert aus [foreignTaxMethods]; was dieses Paket nicht kennt, ist `unknown`.
  final String method;

  /// Steuernummer bzw. Kennung in diesem Land, falls vorhanden.
  final String? number;

  Map<String, dynamic> toJson() => {
        'country': country,
        'method': method,
        if (number != null && number!.isNotEmpty) 'number': number,
      };
}

/// Hinweise des Servers neben einem ausgestellten Beleg (`KasseneckReceipt.notices`), kein Fehler:
/// `customer_address_recommended` (ueber 250 € mit deutscher Umsatzsteuer und ohne Name und Anschrift: ein Firmenkunde
/// braucht eine Rechnung) und `customs_single_trip_taxation` (Fahrt durch Deutschland und die Schweiz ohne deutsche
/// Zulassung: der deutsche Zoll kann die Umsatzsteuer je Fahrt erheben).
const List<String> receiptNoticeCodes = ['customer_address_recommended', 'customs_single_trip_taxation'];

/// Ein Hinweis zum ausgestellten Beleg; [message] ist der deutsche Text des Servers zum Anzeigen. [code] kann auch ein
/// kuenftiger sein, der in [receiptNoticeCodes] noch fehlt.
class ReceiptNotice {
  const ReceiptNotice({required this.code, required this.message});

  final String code;
  final String message;
}
