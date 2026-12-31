/// Zahlung auf Rechnung (`invoicePayments` am Beleg, Backend `rechnungszahlung`): Ein Zahlungsbeleg
/// nimmt in der Kasse Geld fuer eine oder mehrere Rechnungen entgegen (bar oder mit Karte vor Ort) bzw.
/// gibt es zu einer Gutschrift zurueck. Seine Positionen tragen `kind: 'invoice_payment'` und zaehlen im
/// RKSV-Feld „Null“; die Umsatzsteuer steht auf der Rechnung, nicht am Beleg.
///
/// Je Rechnung ein Bezug, in der Reihenfolge der Positionen (eine Zeile je Rechnung). Der Bezug ist nicht
/// signiert (wie `cancellationOf`), die Rechnungsnummer steht zusaetzlich im Text der Position.
///
/// Zu einer Rechnung aus Kasseneck legt nur der Server solche Belege an. Stammt die Rechnung aus fremder
/// Software ([external]), entsteht der Beleg mit `sellReceipt` und `invoicePayments`
/// ([ExternalInvoicePayment]); Kasseneck kennt dann weder Rechnung noch Zahlungseintrag, [invoiceId],
/// [paymentId] und [paidOn] sind `null`, alles andere gilt gleich. Zwilling von `InvoicePaymentRef` im
/// npm-Paket (1.38.0, [external] seit 1.63.0).
class InvoicePaymentRef {
  const InvoicePaymentRef({
    this.external = false,
    this.invoiceId,
    required this.invoiceNumber,
    this.paymentId,
    this.customerId,
    required this.amountCents,
    this.partial = false,
    this.paidOn,
    this.taxNote,
  });

  /// Rechnung aus fremder Software. Am Draht steht das Feld nur mit `true`.
  final bool external;

  /// Kennung der Rechnung; `null` bei [external].
  final String? invoiceId;

  /// Nummer der Rechnung bzw. Gutschrift aus ihrem Rechnungskreis (`2026-0042`).
  final String invoiceNumber;

  /// Kennung des Zahlungseintrags an der Rechnung; `null` bei [external].
  final String? paymentId;
  final String? customerId;

  /// Betrag dieser Zeile in Cent; bei einer Rueckzahlung zu einer Gutschrift negativ.
  final int amountCents;

  /// Teilzahlung: weniger als der Rechnungsbetrag.
  final bool partial;

  /// Zahlungstag `YYYY-MM-DD` (Wiener Tag), `null` wenn unbekannt.
  final String? paidOn;

  /// Steuerhinweis der Rechnung am Beleg: `incl_vat` („inkl. USt“), `zero_percent` („0 % USt“) oder
  /// `see_invoice` („Steuerangaben siehe Rechnung“); `null` = kein Hinweis (fehlender oder unbekannter Wert).
  final String? taxNote;

  /// Erlaubte Werte von [taxNote].
  static const List<String> taxNotes = ['incl_vat', 'zero_percent', 'see_invoice'];

  /// Liest `invoicePayments` vom Draht. Ein Eintrag ohne Rechnungs-ID, Nummer, Zahlungs-ID oder
  /// ganzzahligen Betrag faellt weg (lesen tolerant, der Beleg bleibt anzeigbar); bei `external: true`
  /// genuegen Nummer und Betrag, Kennungen zaehlen dort nicht. Ohne brauchbaren
  /// Eintrag gibt es keinen Bezug (`null`). `taxNote` gilt nur mit einem der drei bekannten Werte, sonst
  /// `null` (kein Hinweis): ein Beleg behauptet nie eine Steuer, die er nicht kennt.
  static List<InvoicePaymentRef>? fromJsonList(Object? raw) {
    if (raw is! List) return null;
    String? text(Object? w) => w is String && w.isNotEmpty ? w : null;
    final raus = <InvoicePaymentRef>[];
    for (final e in raw) {
      if (e is! Map) continue;
      final external = e['external'] == true;
      final id = external ? null : text(e['invoiceId']);
      final nummer = text(e['invoiceNumber']);
      final zahlung = external ? null : text(e['paymentId']);
      final betrag = e['amountCents'];
      if (nummer == null || (!external && (id == null || zahlung == null))) continue;
      if (betrag is! num || betrag != betrag.truncate()) continue;
      raus.add(InvoicePaymentRef(
        external: external,
        invoiceId: id,
        invoiceNumber: nummer,
        paymentId: zahlung,
        customerId: text(e['customerId']),
        amountCents: betrag.toInt(),
        partial: e['partial'] == true,
        paidOn: text(e['paidOn']),
        taxNote: e['taxNote'] is String && taxNotes.contains(e['taxNote']) ? e['taxNote'] as String : null,
      ));
    }
    return raus.isEmpty ? null : raus;
  }

  Map<String, dynamic> toJson() => {
        if (external) 'external': true,
        'invoiceId': invoiceId,
        'invoiceNumber': invoiceNumber,
        'paymentId': paymentId,
        'customerId': customerId,
        'amountCents': amountCents,
        'partial': partial,
        'paidOn': paidOn,
        'taxNote': taxNote,
      };
}

/// Zahlung auf eine Rechnung aus fremder Software, Eingabe von `sellReceipt` (`invoicePayments`, statt
/// `items`). Die Positionen schreibt der Server; der Beleg ist signiert, aber kein Umsatz und traegt
/// keine Umsatzsteuer, beides steht auf der Rechnung. Eine Rechnung, die in Kasseneck ausgestellt ist,
/// lehnt der Server ab (`invoice_issued_in_kasseneck`): ihre Zahlung gehoert an die Rechnung. Geld
/// zurueck geht ueber `cancelReceipt`. Zwilling von `ExternalInvoicePaymentInput` im npm-Paket (1.63.0).
class ExternalInvoicePayment {
  const ExternalInvoicePayment({required this.invoiceNumber, required this.amountCents, this.partial = false, required this.taxNote});

  /// Rechnungsnummer, wie sie auf der Rechnung steht: 1 bis 50 Zeichen, eine Zeile.
  final String invoiceNumber;

  /// Auf diese Rechnung bezahlt, ganze Cent ab 1.
  final int amountCents;

  /// Am Bon steht „Teilzahlung auf Rechnung …“ statt „Zahlung auf Rechnung …“.
  final bool partial;

  /// Was die Rechnung zur Umsatzsteuer sagt, einer von [InvoicePaymentRef.taxNotes]. Pflicht: Kasseneck
  /// kennt die Rechnung nicht und nimmt nichts an.
  final String taxNote;

  /// Hoechstens so viele Rechnungen an einem Beleg (wie am Server).
  static const int maxPerReceipt = 20;

  /// Grund, warum der Server diese Liste ablehnt, oder `null`.
  static String? listError(List<ExternalInvoicePayment> entries) {
    if (entries.isEmpty || entries.length > maxPerReceipt) return 'invoicePayments braucht 1 bis $maxPerReceipt Rechnungen.';
    final nummern = <String>{};
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      final nummer = e.invoiceNumber.trim();
      if (nummer.isEmpty || nummer.length > 50 || nummer.contains(RegExp(r'[\r\n]'))) {
        return 'invoicePayments[$i].invoiceNumber braucht 1 bis 50 Zeichen in einer Zeile.';
      }
      if (e.amountCents < 1) return 'invoicePayments[$i].amountCents muss ein ganzer Betrag ab 1 Cent sein.';
      if (!InvoicePaymentRef.taxNotes.contains(e.taxNote)) {
        return 'invoicePayments[$i].taxNote ist unbekannt (${InvoicePaymentRef.taxNotes.join(', ')}).';
      }
      if (!nummern.add(nummer)) return 'invoicePayments[$i]: jede Rechnung nur einmal.';
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'invoiceNumber': invoiceNumber.trim(),
        'amountCents': amountCents,
        'partial': partial,
        'taxNote': taxNote,
      };
}
