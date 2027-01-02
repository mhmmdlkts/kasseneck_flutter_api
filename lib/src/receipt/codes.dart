/// Fehlercodes der Belegwelt unter `/v3`, Zwilling der Kataloge in
/// `@kreiseck/kasseneck-api` 1.0 (`RECEIPT_ERROR_CODES`,
/// `CANCELLATION_ERROR_CODES`, `PAYMENT_ERROR_CODES`,
/// `RECEIPT_EMAIL_ERROR_CODES`), gleiche Codes, gleiche Reihenfolge.
///
/// Jede Liste nennt zuerst die Codes des Endpunkts, dahinter (sortiert, ohne
/// Doppel) die, die Anmeldung und Rand auf jedem Endpunkt des Kassenwegs
/// erzeugen koennen (`errorCodes.auth` ohne den Partner-Zugang und
/// `errorCodes.edge` des Vokabulars), zuletzt die Codes des Pakets
/// (`route_missing` ueberall, `response_unreadable` nur an den signierenden
/// Aufrufen). Die Codes sind klein und englisch; ein grosser Code aus `/v1`
/// ist keiner. **Entscheide am Code, nie am Text.**
library;

/// Anmeldung und Rand, sortiert: auf jedem Endpunkt des Kassenwegs moeglich.
const List<String> anmeldungUndRandCodes = [
  'account_not_found',
  'action_confirmation_required',
  'admin_required',
  'api_not_approved',
  'app_check_invalid',
  'app_check_missing',
  'cashregister_not_assigned',
  'cashregister_not_found',
  'cashregister_token_invalid',
  'cashregister_token_missing',
  'dialect_mismatch',
  'internal_translation_error',
  'live_not_enabled',
  'method_not_allowed',
  'mfa_required',
  'not_found',
  'password_change_required',
  'register_user_no_business',
  'register_user_not_allowed',
  'register_user_not_found',
  'response_translation_failed',
  'second_factor_required',
  'session_expired',
  'session_other_cashregister',
  'terms_acceptance_required',
  'unauthorized',
  'user_disabled',
  'user_verification_failed',
  'validation',
];

List<String> _mitRand(List<String> eigen, List<String> paket) => List.unmodifiable([
      ...eigen,
      for (final c in anmeldungUndRandCodes)
        if (!eigen.contains(c)) c,
      ...paket,
    ]);

const _signierend = ['route_missing', 'response_unreadable'];

/// Codes von `createReceipt` und `getReceipt` (ohne die Zahlungscodes, die
/// stehen in `paymentErrorCodes`). `receipt_outcome_unknown` heisst: der
/// Beleg ist moeglicherweise signiert, nachlesen statt wiederholen (mit
/// `idempotencyKey`: dieselbe Anfrage mit demselben Schluessel erneut senden).
final List<String> receiptErrorCodes = _mitRand(const [
  'cancellation_reference_unavailable',
  'cashregister_closed',
  'cashregister_decommissioned',
  // Seit 11.44 (Vertrag 1.53.0, Kunden an der Kasse): customerId und customerDetails zusammen, Kunde an einem
  // Nullbeleg, Kunde geloescht.
  'customer_details_conflict',
  'customer_not_allowed',
  'customer_not_found',
  // Seit Pfand & Leergut (Vertrag 1.32.0): Pfandzeilen an createReceipt.
  'deposit_not_enabled',
  'deposit_return_not_offered',
  'deposit_set_by_server',
  'deposit_type_not_found',
  'deposit_type_not_issued',
  'final_receipt_expired',
  'final_receipt_not_allowed',
  // Seit 13.3 (Vertrag 1.66.0, Fahrt ueber die Grenze): `vatCountry` und `vatExemption` an einer Position; die Codes mit `vat_`
  // stehen weiter unten. Der Kunde schuldet die Steuer im anderen Land selbst: dafuer braucht es eine Rechnung.
  'foreign_vat_customer_liable',
  // Nur `kind: 'passenger_transport'` und ein Nachlass zu einer Fahrt mit demselben Land und Satz.
  'foreign_vat_kind_not_supported',
  // Seit 11.7 (Vertrag 1.16.0): derselbe idempotencyKey mit anderem Inhalt,
  // nichts geschrieben. Seit 11.14 sendet dieses Paket den Schluessel, wenn der
  // Aufrufer ihn angibt (`idempotencyKey` an sellReceipt und
  // RegisterReceiptClient.sell).
  'idempotency_conflict',
  // Seit 11.18 (Vertrag 1.27.0, Zusatz-Kacheln): addOnOf zeigt nicht nach
  // vorne auf eine Warenposition, die selbst kein Zusatz ist.
  'invalid_add_on_reference',
  'invalid_deposit',
  'invalid_deposit_quantity',
  'invalid_item_kind',
  // Seit 13.2 (Vertrag 1.65.0, Fahrtplattform): unbekannte Plattform; `platform` mit `online`, an einem Nullbeleg oder mit
  // `invoicePayments`; `platform` zusammen mit einer der alten Zahlungsarten (`uberApp` ... `boltCard`).
  'invalid_platform',
  'module_inactive',
  'not_permitted',
  'platform_not_allowed',
  'platform_payment_method_conflict',
  'receipt_limit_exceeded',
  'receipt_not_found',
  'receipt_outcome_unknown',
  'receipt_type_invalid',
  'server_error',
  'signature_incomplete',
  'signature_missing',
  'signing_failed',
  'small_business_vat_not_allowed',
  'tip_invalid',
  'tip_not_allowed',
  'tip_recipient_unknown',
  'validation',
  'vat_country_not_registered',
  // `details['supported']` nennt die Laender, die gehen; leer heisst: Umsatzsteuer anderer Laender ist am Beleg nicht freigeschaltet.
  'vat_country_not_supported',
  'vat_exemption_not_available',
  'vat_exemption_unknown',
  'vat_rate_date_not_covered',
  'vat_rate_not_in_country',
  'voucher_balance_changed',
], _signierend);

/// Ist [value] ein Code aus [receiptErrorCodes]?
bool isReceiptErrorCode(Object? value) => value is String && receiptErrorCodes.contains(value);

/// Codes von `cancelReceipt` (Formfehler an `payments` stehen in
/// `paymentErrorCodes`).
final List<String> cancellationErrorCodes = _mitRand(const [
  'receipt_not_found', // Original fehlt oder gehoert nicht zu dieser Kasse
  'receipt_type_not_cancellable', // Original ist selbst Storno-, Null- oder Startbeleg
  'training_receipt', // Trainingsbelege werden nicht storniert
  'already_cancelled', // keine Restmenge mehr
  'invalid_line', // Index unbekannt oder doppelt
  'quantity_exceeds_remaining', // Menge nicht ganzzahlig >= 1 oder groesser als der Rest
  'unknown_reason', // reason fehlt oder nicht im Katalog
  'note_too_long', // note laenger als 200 Zeichen
  'invalid_items', // items ist keine Liste
  'cashregister_not_assigned', // Kassen-Benutzer darf diese Kasse nicht
  'not_permitted', // Kassen-Benutzer ohne Storno-Recht
  'own_receipts_only', // Recht „eigene", fremder Beleg
  'cashregister_incomplete', // api_key/token fehlen am Konto bzw. an der Kasse
  'cancellation_failed', // der Storno-Beleg selbst wurde abgelehnt (z. B. Signatur)
  'cancellation_payments_required', // Teilstorno eines Belegs mit mehreren Zahlungen ohne payments
  'cancellation_refund_exceeds_payment', // Rueckzahlungen uebersteigen den Rest einer Zahlung oder das Bezahlte (Ware ohne ihren Rabatt)
  'cancellation_refund_reference_required', // Karten-Rueckzahlung ohne refundOf einer Kartenzahlung
  'cancellation_refund_reference_unknown', // refundOf nennt keine Zahlung des Originals
  'cancellation_outcome_unknown', // Ausgang unklar: nachlesen, nie wiederholen
  'invalid_return_disposition', // returnDisposition nicht restock, defective oder disposed (Lager)
  // Trinkgeld beim Storno (refundTip/tipRefundSource, Schichten-Spec Nachtrag 5)
  'tip_refund_conflict', // Wahl passt nicht zum Storno (Trinkgeld trotz Nein, Quelle ohne Trinkgeld)
  'invalid_tip_refund_source', // tipRefundSource nicht drawer oder employee
  'tip_refund_source_requires_cash', // eine Quelle nur, wenn das Bargeld des Stornos das Trinkgeld deckt
  'tip_keep_not_possible_with_voucher', // refundTip false an einem Beleg mit Wertgutschein (das Trinkgeld geht mit)
  // Rueckgabe als Gutschein (refundAs voucher, npm 1.25.0)
  'refund_as_invalid', // refundAs ist nicht voucher
  'refund_as_conflict', // refundAs zusammen mit payments
  'refund_as_voucher_not_available', // ohne Kassen-Benutzer oder Gutscheinverkauf an der Kasse aus
  'refund_as_voucher_reason', // Grund passt nicht (nur customer_cancelled, other)
  'refund_as_voucher_with_voucher', // am Original haengt ein Gutschein mit Code
  'refund_as_voucher_no_type', // keine passende Rueckgabe-Sorte eingestellt
  'refund_as_voucher_amount', // Betrag ohne Trinkgeld ausserhalb 1,00 bis 10.000,00 Euro
  'idempotency_key_required', // refundAs oder Betrag ohne idempotencyKey, oder er ist laenger als 120 Zeichen
  // Zahlung auf Rechnung (npm 1.38.0): ein Zahlungsbeleg wird nur im Kundenbereich bei der Rechnung storniert
  'invoice_payment_not_cancellable', // Original ist ein Zahlungsbeleg (Positionen invoice_payment)
  // Teilerstattung ueber einen Betrag (items[].amountCents, npm 1.57.0)
  'invalid_refund_amount', // amountCents nicht ganzzahlig ab 1 oder zusammen mit quantity
  'amount_exceeds_remaining', // mehr, als von Position, Steuersatz oder Beleg noch offen ist (data.remainingCents)
  'amount_not_allowed', // Trinkgeld, Pfand, Rabattzeile oder Beleg mit Gutschein
  // Rechnung aus fremder Software (npm 1.63.0)
  'refund_as_voucher_invoice_payment', // refundAs an einem Zahlungsbeleg: das Geld geht zurueck, wie es kam
], _signierend);

/// Codes rund um `payments` an `createReceipt` und `cancelReceipt`.
final List<String> paymentErrorCodes = _mitRand(const [
  'payments_invalid', // payments ist keine Liste oder hat mehr als 20 Eintraege
  'payment_method_invalid', // Zahlart unbekannt oder mixed
  'payment_amount_invalid', // amountCents keine Ganzzahl, 0 oder falsches Vorzeichen
  'payment_tendered_invalid', // tenderedCents an Nicht-Bar-Zahlung, zu klein oder am Storno
  'payment_provider_invalid', // Karte ohne/mit unbekanntem provider, providerPaymentId fehlt
  'payment_provider_not_allowed', // Anbieterfelder an einer Zahlung, die weder Karte noch online ist
  'payments_sum_mismatch', // Summe != Zahlbetrag (details.expectedCents)
  'payments_due_negative', // Zahlbetrag < 0 (Wertgutschein groesser als der Beleg)
  'payments_not_allowed', // Null-/Startbeleg mit Zahlungen
  'payments_conflict', // payments zusammen mit paymentMethod oder Kartenfeldern
  'payments_required', // ohne payments
  'payment_method_not_supported', // paymentMethod/Kartenfelder am Beleg
  'tip_payment_method_invalid', // Trinkgeld-Zahlart kommt in payments nicht vor
  'tip_payment_method_required', // mehrere Zahlarten, tip.paymentMethod fehlt
  'tip_exceeds_payment', // Trinkgeld uebersteigt die Zahlungen seiner Zahlart
  'payment_refund_not_allowed', // refundOf ausserhalb eines Stornos oder kein String
  'payment_tip_invalid', // tipCents keine Ganzzahl, <= 0, > amountCents oder nicht am Verkauf
  'tip_conflict', // tip und payments[].tipCents zugleich
], const ['route_missing']);

/// Die fachlichen Codes von `sendReceiptEmail` (ohne Anmeldung und Rand).
const List<String> receiptEmailSendErrorCodes = [
  'invalid_address', // Empfaengeradresse unbrauchbar (Pruefung im Backend)
  'receipt_not_found', // Beleg gibt es nicht ODER er gehoert einer anderen Kasse
  'too_many_requests', // Schleuse: 5 Mails je Beleg (24 h), 30 je Kasse und Stunde
  'send_failed', // die Mail selbst ging nicht hinaus
  // Noch nicht freigeschaltetes Konto (Test-Umgebung), seit 12.5.0:
  'own_address_only', // nur an die eigene Adresse
  'email_confirmation_required', // eigene Adresse noch nicht bestaetigt
  'trial_quota_reached', // Tageskontingent aufgebraucht
];

/// Codes von `sendReceiptEmail`.
final List<String> receiptEmailErrorCodes = _mitRand(receiptEmailSendErrorCodes, const ['route_missing']);

/// Versandwege einer Belegmail (Katalog `MAILWEG`): Postfach des Betriebs,
/// Plattform, Plattform nach gescheitertem eigenen Postfach.
const List<String> receiptEmailVias = ['own', 'platform', 'platform_fallback'];

/// Stornostand eines Belegs in der Belegliste (Katalog `STORNO_STAND`).
const List<String> cancellationStatuses = ['none', 'partial', 'full'];

/// Arten einer Ausgabe des Belegs (Katalog `AUSGABE_ART`): `print`
/// Erstdruck, `reprint` Duplikat, `email` Belegmail, `link_shared` Link
/// geteilt, `pdf_shared` PDF geteilt, `opened` vom Kunden geoeffnet (Abrufe
/// je Stunde). Zwilling von `RECEIPT_OUTPUT_KINDS`.
const List<String> receiptOutputKinds = ['print', 'reprint', 'email', 'link_shared', 'pdf_shared', 'opened'];

/// Die Arten, die eine Kasse selbst meldet (`RECEIPT_OUTPUT_LOG_KINDS`).
/// `email` und `opened` schreibt das Backend selbst; meldet eine Kasse sie,
/// lehnt der Server genau diesen Eintrag ab (`invalid_output_kind`).
const List<String> receiptOutputLogKinds = ['print', 'reprint', 'link_shared', 'pdf_shared'];

/// Ergebnis einer Ausgabe (Katalog `AUSGABE_ERGEBNIS`); Mail und Abruf sind
/// immer `ok`. Zwilling von `RECEIPT_OUTPUT_RESULTS`.
const List<String> receiptOutputResults = ['ok', 'failed', 'unclear'];

/// Hoechstens so viele Eintraege je Aufruf von `logReceiptOutputs`.
const int receiptOutputEntriesMax = 50;

/// Codes je Eintrag in `rejected[].code` einer Antwort von
/// `logReceiptOutputs`: der Eintrag ist dauerhaft abgelehnt (aus dem Puffer
/// nehmen, nicht noch einmal senden). `validation` heisst hier: ein Druck ohne
/// oder mit unbekanntem Ergebnis.
const List<String> receiptOutputEntryErrorCodes = [
  'receipt_not_found', // Beleg gibt es nicht ODER er liegt in einer anderen Kasse
  'invalid_output_kind', // Art, die die Kasse nicht meldet (email, opened)
  'output_time_out_of_range', // unlesbare Zeit oder ohne Zone (eine falsch gehende Uhr klemmt der Server)
  'idempotency_key_required', // Schluessel fehlt oder hat nicht 8-64 Zeichen [A-Za-z0-9_-]
  'validation', // Druck ohne bzw. mit unbekanntem Ergebnis
];

/// Codes von `logReceiptOutputs`, wenn die ganze Anfrage scheitert
/// (Vokabular `errorCodes.registerHandlersByEndpoint.logReceiptOutputs`),
/// dahinter Anmeldung und Rand, zuletzt `route_missing`. Zwilling von
/// `RECEIPT_OUTPUT_ERROR_CODES`.
final List<String> receiptOutputErrorCodes = _mitRand(const [
  'idempotency_key_required',
  'invalid_output_kind',
  'output_time_out_of_range',
  'receipt_not_found',
  'server_error',
  'validation',
], const ['route_missing']);
