/// Kunden an der Kasse (Backend-Spec 2026-12-12-kasse-kunden, seit 11.44.0):
/// suchen, anlegen und aendern, kurze Notizen, Firma ueber die UID, dazu die
/// Zeilen am Beleg und der Hinweis ueber 400 Euro. Die sechs Aufrufe stehen an
/// `RegisterReceiptClient`. Zwilling von `pos/kunden.ts` im JS-Paket (1.53.0).
///
/// Es ist derselbe Kunde wie im Kundenbereich; die Kasse sieht nur, was hier
/// steht (keine Bankdaten, keine E-Mail, keine Bemerkung des Inhabers). Alles
/// laeuft nur, wenn der Betrieb `customers` eingeschaltet hat
/// ([posCustomersEnabled]), sonst antwortet der Server `customers_disabled`.
library;

import '../lager/lesen.dart' show antwortfehler, objekt;
import '../lager/schreiben.dart' show anfragefehler, kennung;
import 'einstellungen.dart' show PosBusinessSettings;

/// Arten eines Kunden, `private` (Privatperson) und `company` (Firma).
const List<String> customerTypes = ['private', 'company'];

/// Staende der UID-Suche ([CustomerVatLookup.status]).
const List<String> customerVatLookupStatuses = ['valid', 'invalid', 'no_answer'];

/// Laengste Notiz in Zeichen.
const int customerNoteMax = 200;

const int _schluesselMax = 120;

String? _text(Object? w) => w is String && w.isNotEmpty ? w : null;

/// Die juengste Notiz, wie sie am Kunden steht.
class CustomerLastNote {
  const CustomerLastNote({required this.text, this.date});

  final String text;

  /// Wiener Tag `YYYY-MM-DD`.
  final String? date;

  static CustomerLastNote? fromJson(Object? raw) {
    final o = objekt(raw);
    final t = o?['text'];
    return t is String ? CustomerLastNote(text: t, date: _text(o!['date'])) : null;
  }

  Map<String, dynamic> toJson() => {'text': text, 'date': date};
}

/// Ein Kunde, wie ihn die Kasse sieht.
class PosCustomer {
  const PosCustomer({
    required this.id,
    required this.type,
    required this.name,
    this.phone,
    this.street,
    this.houseNumber,
    this.zip,
    this.city,
    this.country = 'AT',
    this.vatId,
    this.printOnReceipt = false,
    this.lastNote,
  });

  /// Nachsichtig gelesen: eine unbekannte Art bleibt stehen, ohne Art ist es
  /// wie im Kundenbereich eine Firma.
  factory PosCustomer.fromJson(Map<String, dynamic> json) => PosCustomer(
        id: _text(json['id']) ?? '',
        type: _text(json['type']) ?? 'company',
        name: _text(json['name']) ?? '',
        phone: _text(json['phone']),
        street: _text(json['street']),
        houseNumber: _text(json['houseNumber']),
        zip: _text(json['zip']),
        city: _text(json['city']),
        country: _text(json['country']) ?? 'AT',
        vatId: _text(json['vatId']),
        printOnReceipt: json['printOnReceipt'] == true,
        lastNote: CustomerLastNote.fromJson(json['lastNote']),
      );

  final String id;

  /// `private` oder `company` ([customerTypes]).
  final String type;
  final String name;
  final String? phone;
  final String? street;
  final String? houseNumber;
  final String? zip;
  final String? city;

  /// ISO 3166-1, zwei Buchstaben.
  final String country;
  final String? vatId;

  /// Vorbelegung „Auf den Beleg“: die gemerkte Wahl, sonst Firma ja und
  /// Privatperson nein.
  final bool printOnReceipt;
  final CustomerLastNote? lastNote;

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'name': name,
        'phone': phone,
        'street': street,
        'houseNumber': houseNumber,
        'zip': zip,
        'city': city,
        'country': country,
        'vatId': vatId,
        'printOnReceipt': printOnReceipt,
        'lastNote': lastNote?.toJson(),
      };
}

/// Eingabe beim Speichern. `null` heisst nicht genannt und geht nicht hinaus;
/// der leere Text leert das Feld (`null` am Draht).
class PosCustomerInput {
  const PosCustomerInput({
    this.type,
    this.name,
    this.phone,
    this.street,
    this.houseNumber,
    this.zip,
    this.city,
    this.country,
    this.vatId,
    this.printOnReceipt,
  });

  /// Beim Anlegen Pflicht ([customerTypes]).
  final String? type;

  /// Beim Anlegen Pflicht.
  final String? name;
  final String? phone;
  final String? street;
  final String? houseNumber;
  final String? zip;
  final String? city;
  final String? country;
  final String? vatId;
  final bool? printOnReceipt;

  Map<String, dynamic> toJson() => {
        'type': ?type,
        for (final (feld, wert) in [
          ('name', name),
          ('phone', phone),
          ('street', street),
          ('houseNumber', houseNumber),
          ('zip', zip),
          ('city', city),
          ('country', country),
          ('vatId', vatId),
        ])
          if (wert != null) feld: wert.isEmpty ? null : wert,
        'printOnReceipt': ?printOnReceipt,
      };
}

/// Eine Notiz am Kunden.
class CustomerNote {
  const CustomerNote({required this.id, required this.text, this.date, this.author, this.deletable = false});

  final String id;
  final String text;

  /// Wiener Tag `YYYY-MM-DD`.
  final String? date;

  /// Wer sie geschrieben hat; `null` beim Inhaber.
  final String? author;

  /// Darf die angemeldete Person sie loeschen (selbst geschrieben oder Chef)?
  final bool deletable;

  Map<String, dynamic> toJson() => {'id': id, 'text': text, 'date': date, 'author': author, 'deletable': deletable};
}

/// Die zerlegte Anschrift einer UID-Suche; immer vollstaendig.
class CustomerAddress {
  const CustomerAddress({required this.street, required this.houseNumber, required this.zip, required this.city});

  final String street;
  final String houseNumber;
  final String zip;
  final String city;

  Map<String, dynamic> toJson() => {'street': street, 'houseNumber': houseNumber, 'zip': zip, 'city': city};
}

/// Firma zur UID. `no_answer` ist kein Fehler: dann tippt man selbst.
/// [address] gibt es nur, wenn die Anschrift eindeutig zerlegbar war; sonst
/// steht sie als ganzer Text in [addressText].
class CustomerVatLookup {
  const CustomerVatLookup({
    required this.status,
    required this.vatId,
    this.name,
    this.country = 'AT',
    this.address,
    this.addressText,
  });

  /// Meist aus [customerVatLookupStatuses].
  final String status;
  final String vatId;
  final String? name;
  final String country;
  final CustomerAddress? address;
  final String? addressText;

  Map<String, dynamic> toJson() => {
        'status': status,
        'vatId': vatId,
        'name': name,
        'country': country,
        'address': address?.toJson(),
        'addressText': addressText,
      };
}

// --- Am Beleg (rein, Zwilling von kasse-kunden-core.empfaengerAmBeleg) --------

/// Bis zu diesem Betrag braucht die Rechnung keinen Empfaenger (§ 11 Abs 6 UStG).
const int _ohneEmpfaengerBisCents = 40000;

/// Darueber braucht die Rechnung an einen Unternehmer auch dessen UID
/// (§ 11 Abs 1 Z 3 lit b UStG).
const int _ohneUidBisCents = 1000000;

/// Leerraum und Steuerzeichen (`\p{Cc}`); ein Umbruch im Namen macht nie eine zweite Zeile.
final RegExp _leerraum = RegExp(r'[\s\p{Cc}]+', unicode: true);

String? _zeile(String? w) {
  final t = w?.replaceAll(_leerraum, ' ').trim() ?? '';
  return t.isEmpty ? null : t;
}

/// Die Zeilen des Kunden am Beleg, wie der Server sie druckt; leer, wenn
/// nichts gedruckt wird.
///
/// [print] ist die Wahl „Auf den Beleg“ (`printCustomer`). [amountCents] ist
/// der Rechnungsbetrag: Summe der Positionen nach Rabatt, ohne Trinkgeld fuer
/// Mitarbeiter; ein eingeloester Wertgutschein mindert ihn nicht (er ist
/// Zahlung). [countryName] schreibt das Land aus („Ungarn“), wie der Server es
/// druckt; ohne Angabe steht der Code.
List<String> receiptCustomerLines(
  PosCustomer customer, {
  required bool print,
  required int amountCents,
  String Function(String code)? countryName,
}) {
  final name = _zeile(customer.name);
  if (!print || name == null) return const [];
  final privat = customer.type == 'private';
  final zeilen = [name];
  if (!privat || amountCents > _ohneEmpfaengerBisCents) {
    final strasse = [?_zeile(customer.street), ?_zeile(customer.houseNumber)].join(' ');
    final ort = [?_zeile(customer.zip), ?_zeile(customer.city)].join(' ');
    if (strasse.isNotEmpty) zeilen.add(strasse);
    if (ort.isNotEmpty) zeilen.add(ort);
    final land = (_zeile(customer.country) ?? 'AT').toUpperCase();
    if ((strasse.isNotEmpty || ort.isNotEmpty) && land != 'AT') zeilen.add(countryName?.call(land) ?? land);
  }
  final uid = privat ? null : _zeile(customer.vatId);
  if (uid != null) zeilen.add('UID: $uid');
  return zeilen;
}

/// Was fuer eine vollstaendige Rechnung noch fehlt. Immer nur ein Hinweis, nie
/// eine Sperre. [code] ist der Wert des Vertrags, [messageKey] der Satz im
/// Textkatalog (`messageText`).
enum ReceiptCustomerHint {
  askCustomer('ask_customer', 'customer.hint_ask'),
  addressMissing('address_missing', 'customer.hint_address_missing'),
  vatIdMissing('vat_id_missing', 'customer.hint_vat_id_missing');

  const ReceiptCustomerHint(this.code, this.messageKey);

  final String code;
  final String messageKey;
}

/// Der Hinweis ueber 400 €: kein Kunde am Beleg, Anschrift unvollstaendig oder
/// (Firma, ueber 10.000 €) UID fehlt. `null`, wenn nichts zu sagen ist.
/// [print] und [amountCents] wie bei [receiptCustomerLines].
ReceiptCustomerHint? receiptCustomerHint({
  required PosCustomer? customer,
  required bool print,
  required int amountCents,
}) {
  if (amountCents <= _ohneEmpfaengerBisCents) return null;
  if (customer == null || !print) return ReceiptCustomerHint.askCustomer;
  if (_zeile(customer.street) == null || _zeile(customer.zip) == null || _zeile(customer.city) == null) {
    return ReceiptCustomerHint.addressMissing;
  }
  if (customer.type != 'private' && amountCents > _ohneUidBisCents && _zeile(customer.vatId) == null) {
    return ReceiptCustomerHint.vatIdMissing;
  }
  return null;
}

/// Ist „Kunden an der Kasse“ eingeschaltet? Fehlt die Einstellung, gilt nein
/// (Zwilling von `posCustomersEnabled`).
bool posCustomersEnabled(PosBusinessSettings? business) => business?.customers == true;

// --- Pruefen und Lesen (paketintern, gehoeren zu RegisterReceiptClient) --------

/// Schluessel beim Anlegen und Notieren: 1 bis 120 Zeichen oder weglassen.
void kundenSchluesselPruefen(String name, String? wert) {
  if (wert != null && (wert.isEmpty || wert.length > _schluesselMax)) {
    throw anfragefehler(name, 'idempotencyKey muss ein Text mit 1 bis $_schluesselMax Zeichen sein (oder weglassen)');
  }
}

void kundenNotizPruefen(String name, String text) {
  kennung(name, 'text', text);
  if (text.trim().length > customerNoteMax) {
    throw anfragefehler(name, 'text darf hoechstens $customerNoteMax Zeichen haben');
  }
}

/// Ein Objekt der Antwort mit Kennung; ohne sie ist der Eintrag nicht zu gebrauchen.
Map<String, dynamic> _mitKennung(String name, String pfad, Object? w) {
  final o = objekt(w);
  if (o == null || _text(o['id']) == null) {
    throw antwortfehler(name, 'Antwort enthaelt keine Kennung (data.$pfad.id fehlt)');
  }
  return o;
}

PosCustomer kundeLesen(String name, String pfad, Object? w) => PosCustomer.fromJson(_mitKennung(name, pfad, w));

CustomerNote kundenNotizLesen(String name, String pfad, Object? w) {
  final o = _mitKennung(name, pfad, w);
  return CustomerNote(
    id: o['id'] as String,
    text: _text(o['text']) ?? '',
    date: _text(o['date']),
    author: _text(o['author']),
    deletable: o['deletable'] == true,
  );
}

CustomerVatLookup uidFundLesen(String name, String gefragt, Map<String, dynamic> daten) {
  final status = _text(daten['status']);
  if (status == null) throw antwortfehler(name, 'Antwort enthaelt keinen Stand (data.status fehlt)');
  final a = objekt(daten['address']);
  final strasse = _text(a?['street']), nummer = _text(a?['houseNumber']), plz = _text(a?['zip']), ort = _text(a?['city']);
  return CustomerVatLookup(
    status: status,
    vatId: _text(daten['vatId']) ?? gefragt,
    name: _text(daten['name']),
    country: _text(daten['country']) ?? 'AT',
    // Nur ganz oder gar nicht: eine halbe Anschrift waere keine Hilfe.
    address: strasse != null && nummer != null && plz != null && ort != null
        ? CustomerAddress(street: strasse, houseNumber: nummer, zip: plz, city: ort)
        : null,
    addressText: _text(daten['addressText']),
  );
}

/// Kunde am Verkauf: was der Server sicher abweist, geht nicht hinaus.
/// `null`, wenn alles passt.
String? kundeAmVerkaufFehler({required String? customerId, required bool? printCustomer, required bool mitZeilen}) {
  if (customerId == null) return printCustomer == null ? null : 'printCustomer gehoert nur zu customerId.';
  if (customerId.trim().isEmpty) return 'customerId muss eine Kennung sein (oder weglassen).';
  return mitZeilen ? 'customerId und customerDetails schliessen einander aus.' : null;
}
