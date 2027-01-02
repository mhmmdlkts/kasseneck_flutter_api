/// Warenkorb parken (Backend-Spec 2026-12-24-warenkorb-parken, seit 12.5.0):
/// einen Verkauf weglegen und an jedem Geraet derselben Kasse weiterfuehren.
/// Die fuenf Aufrufe stehen an `RegisterReceiptClient`. Zwilling von
/// `pos/parken.ts` im JS-Paket (1.60.0).
///
/// Ein geparkter Korb ist kein Beleg: er hat keine Nummer und keine Signatur.
/// Nach dem Beleg meldet die Kasse `completeParkedCart`. Den Schalter
/// `parkCarts` ([posParkCartsEnabled]) verlangt nur das Parken eines neuen Korbs
/// (sonst `parked_carts_disabled`), damit nach dem Ausschalten nichts haengen
/// bleibt.
///
/// `holdKey` waehlt das Geraet einmal zufaellig und behaelt ihn: er sagt dem
/// Server, an welchem Geraet ein Korb gerade offen ist.
library;

import '../lager/lesen.dart' show Ort, antwortfehler, ganzzahlVon, liste, objekt;
import '../lager/schreiben.dart' show anfragefehler, kennung;
import '../register/fehler.dart' show KasseneckApiError;
import 'codes.dart' show isPosError;
import 'einstellungen.dart' show PosBusinessSettings;
import 'kunden.dart' show PosCustomer, kundeLesen;

/// Wo geparkt wurde ([ParkedCart.source]).
const List<String> parkedCartSources = ['register', 'phone'];

/// Staende eines offenen Korbs ([ParkedCart.status]).
const List<String> parkedCartStatuses = ['waiting', 'in_progress'];

final RegExp _halteSchluessel = RegExp(r'^[A-Za-z0-9_-]{16,64}$');
const int _vorgangMax = 120;

String? _text(Object? w) => w is String && w.isNotEmpty ? w : null;

/// Gutschein-Verkauf an einer Position.
class ParkedVoucherSale {
  /// Wertgutschein, [type] `multi_purpose` oder `single_purpose`.
  const ParkedVoucherSale.value({required this.type, required String this.typeId, required int this.amountCents})
      : articleId = null,
        quantity = null;

  /// Leistungsgutschein ([type] `service`).
  const ParkedVoucherSale.service({required String this.articleId, required int this.quantity})
      : type = 'service',
        typeId = null,
        amountCents = null;

  const ParkedVoucherSale._({required this.type, this.typeId, this.amountCents, this.articleId, this.quantity});

  final String type;
  final String? typeId;
  final int? amountCents;
  final String? articleId;
  final int? quantity;

  Map<String, dynamic> toJson() => {
        'type': type,
        'typeId': ?typeId,
        'amountCents': ?amountCents,
        'articleId': ?articleId,
        'quantity': ?quantity,
      };
}

/// Eine Position des Korbs. Preise wie an der Kasse: brutto, in Cent.
class ParkedCartItem {
  const ParkedCartItem({
    required this.name,
    required this.quantity,
    required this.unitPriceCents,
    required this.vatRate,
    this.articleId,
    this.maxQuantity,
    this.addOnOf,
    this.isDepositReturn = false,
    this.isPassengerTransport = false,
    this.vatCountry,
    this.vatExemption,
    this.depositTypeId,
    this.depositKind,
    this.ean,
    this.codes,
    this.voucherSale,
  });

  final String name;
  final int quantity;

  /// Leergut ([isDepositReturn]) hat einen Preis bis 0, alles andere ab 0.
  final int unitPriceCents;
  final num vatRate;
  final String? articleId;
  final int? maxQuantity;

  /// Zusatz: Stelle der Hauptposition in [ParkedCartContent.items], die immer davor steht.
  final int? addOnOf;

  /// Zurueckgenommenes Leergut (`kind: 'deposit_return'` am Draht).
  final bool isDepositReturn;

  /// Personenbefoerderung (`kind: 'passenger_transport'` am Draht).
  final bool isPassengerTransport;

  /// Umsatzsteuer eines anderen Landes, nur an einer Fahrt (wie `KasseneckItem.vatCountry`); [vatRate] ist dann der Satz
  /// dieses Landes. Ohne das Land kaeme sie oesterreichisch zurueck.
  final String? vatCountry;

  /// Befreiung in diesem Land, nur neben [vatCountry].
  final String? vatExemption;
  final String? depositTypeId;

  /// `single_use` oder `reusable`.
  final String? depositKind;
  final String? ean;

  /// Gescannte Gebinde: Code -> Menge, zusammen [quantity].
  final Map<String, int>? codes;
  final ParkedVoucherSale? voucherSale;

  Map<String, dynamic> toJson() => {
        'name': name,
        'quantity': quantity,
        'unitPriceCents': unitPriceCents,
        'vatRate': vatRate,
        'articleId': ?articleId,
        'maxQuantity': ?maxQuantity,
        'addOnOf': ?addOnOf,
        if (isDepositReturn) 'kind': 'deposit_return',
        if (isPassengerTransport) 'kind': 'passenger_transport',
        'vatCountry': ?vatCountry,
        'vatExemption': ?vatExemption,
        'depositTypeId': ?depositTypeId,
        'depositKind': ?depositKind,
        'ean': ?ean,
        'codes': ?codes,
        'voucherSale': ?voucherSale?.toJson(),
      };
}

/// Der Kunde am geparkten Korb: Nummer und die Wahl „Auf den Beleg“.
class ParkedCartCustomer {
  const ParkedCartCustomer({required this.id, required this.print});

  final String id;
  final bool print;

  Map<String, dynamic> toJson() => {'id': id, 'print': print};
}

/// Was geparkt wird. Rabatt, Trinkgeld und eingeloeste Gutscheine gehoeren nicht dazu.
class ParkedCartContent {
  const ParkedCartContent({required this.items, this.customer, this.depositCents});

  final List<ParkedCartItem> items;
  final ParkedCartCustomer? customer;

  /// Pfand, das die Kasse aus den Artikeln ableitet; nur fuer die angezeigte Summe.
  final int? depositCents;

  /// Ein selbst abgelegter Korb ([toJson]); `null`, wenn er nicht lesbar ist.
  static ParkedCartContent? fromStored(Object? json) {
    try {
      return _inhalt('parkCart', json);
    } on Object {
      return null;
    }
  }

  Map<String, dynamic> toJson() => {
        'items': [for (final p in items) p.toJson()],
        'customer': ?customer?.toJson(),
        'depositCents': ?depositCents,
      };
}

/// Bei wem ein Korb offen ist.
class ParkedCartHolder {
  const ParkedCartHolder({this.name, this.since});

  /// `null`: der Inhaber oder ein Benutzer ohne Namen.
  final String? name;

  /// ISO-Zeitpunkt.
  final String? since;

  Map<String, dynamic> toJson() => {'name': name, 'since': since};
}

/// Ein geparkter Korb in der Liste.
class ParkedCart {
  const ParkedCart({
    required this.id,
    required this.status,
    required this.title,
    required this.positionCount,
    required this.itemCount,
    required this.totalCents,
    this.customerName,
    this.source = 'register',
    this.parkedAt,
    this.parkedBy,
    this.heldBy,
    this.mine = false,
  });

  final String id;

  /// Meist aus [parkedCartStatuses].
  final String status;

  /// Name der ersten Position.
  final String title;
  final int positionCount;
  final int itemCount;
  final int totalCents;
  final String? customerName;

  /// Meist aus [parkedCartSources].
  final String source;

  /// ISO-Zeitpunkt.
  final String? parkedAt;
  final String? parkedBy;

  /// Nur bei `in_progress`.
  final ParkedCartHolder? heldBy;

  /// Liegt der Korb an diesem Geraet (gleicher `holdKey`)?
  final bool mine;

  Map<String, dynamic> toJson() => {
        'id': id,
        'status': status,
        'title': title,
        'positionCount': positionCount,
        'itemCount': itemCount,
        'totalCents': totalCents,
        'customerName': customerName,
        'source': source,
        'parkedAt': parkedAt,
        'parkedBy': parkedBy,
        'heldBy': heldBy?.toJson(),
        'mine': mine,
      };
}

/// Antwort von `listParkedCarts`.
class ParkedCartList {
  const ParkedCartList({required this.version, required this.unchanged, required this.carts});

  final int version;

  /// `true`: seit `since` hat sich nichts geaendert, [carts] ist leer und die
  /// gezeigte Liste gilt weiter.
  final bool unchanged;
  final List<ParkedCart> carts;

  Map<String, dynamic> toJson() =>
      {'version': version, 'unchanged': unchanged, 'carts': [for (final c in carts) c.toJson()]};
}

/// Was beim Parken hinausgeht, allein oder im Tausch.
class ParkCartInput {
  const ParkCartInput({required this.cart, required this.idempotencyKey, this.source, this.cartId});

  final ParkedCartContent cart;

  /// Eine Kennung je Parken (1 bis 120 Zeichen), gleich bei jedem neuen
  /// Versuch: dann entsteht der Korb nur einmal.
  final String idempotencyKey;

  /// Einer aus [parkedCartSources].
  final String? source;

  /// Der Korb war schon geparkt und geht an seinen Platz zurueck.
  final String? cartId;

  Map<String, dynamic> toJson() =>
      {'cart': cart.toJson(), 'idempotencyKey': idempotencyKey, 'source': ?source, 'cartId': ?cartId};
}

/// Antwort von `parkCart`.
class ParkCartResult {
  const ParkCartResult({required this.version, this.parked});

  final int version;

  /// `null`: der Verkauf dieses Vorgangs ist inzwischen erledigt.
  final ParkedCart? parked;

  Map<String, dynamic> toJson() => {'version': version, 'parked': parked?.toJson()};
}

/// Antwort von `fetchParkedCart`.
class FetchParkedCartResult {
  const FetchParkedCartResult({required this.version, required this.id, required this.cart, this.customer, this.parked});

  final int version;
  final String id;
  final ParkedCartContent cart;

  /// Der Kunde von jetzt; `null` ohne Kunde, geloescht oder bei ausgeschalteten Kunden.
  final PosCustomer? customer;

  /// Der im Tausch geparkte Korb.
  final ParkedCart? parked;

  Map<String, dynamic> toJson() =>
      {'version': version, 'id': id, 'cart': cart.toJson(), 'customer': customer?.toJson(), 'parked': parked?.toJson()};
}

/// Bei wem der Korb offen ist: aus einem Fehler `parked_cart_in_use`, sonst `null`.
ParkedCartHolder? parkedCartHolder(Object? error) => error is KasseneckApiError && isPosError(error, 'parked_cart_in_use')
    ? _halter(error.details['heldBy'])
    : null;

/// Summe eines Korbs in Cent, wie der Server sie am Kaertchen zeigt (Leergut mindert).
int parkedCartTotalCents(ParkedCartContent cart) =>
    cart.items.fold(cart.depositCents ?? 0, (s, p) => s + p.quantity * p.unitPriceCents);

/// Stueck Ware im Korb; Leergut zaehlt nicht.
int parkedCartItemCount(ParkedCartContent cart) =>
    cart.items.fold(0, (s, p) => s + (p.isDepositReturn ? 0 : p.quantity));

/// Ist „Warenkorb parken“ eingeschaltet? Fehlt die Einstellung, gilt nein.
bool posParkCartsEnabled(PosBusinessSettings? business) => business?.parkCarts == true;

// --- Pruefen und Lesen (paketintern, gehoeren zu RegisterReceiptClient) --------

void parkHalterPruefen(String name, String holdKey) {
  if (!_halteSchluessel.hasMatch(holdKey)) {
    throw anfragefehler(name, 'holdKey muss 16 bis 64 Zeichen haben (A-Z, a-z, 0-9, _ und -)');
  }
}

void parkEingabePruefen(String name, ParkCartInput p) {
  if (p.idempotencyKey.isEmpty || p.idempotencyKey.length > _vorgangMax) {
    throw anfragefehler(name, 'idempotencyKey muss ein Text mit 1 bis $_vorgangMax Zeichen sein');
  }
  if (p.cart.items.isEmpty) throw anfragefehler(name, 'cart.items ist leer');
  if (p.cartId != null) kennung(name, 'cartId', p.cartId);
}

/// Eine Zahl der Antwort: ein Ersatzwert waere eine falsche Summe am Tresen.
int _ganz(String name, String pfad, Object? w) =>
    ganzzahlVon(w) ?? (throw antwortfehler(name, 'data.$pfad ist keine ganze Zahl'));

int? _ganzOderNull(String name, String pfad, Object? w) => w == null ? null : _ganz(name, pfad, w);

ParkedCartHolder? _halter(Object? w) {
  final o = objekt(w);
  return o == null ? null : ParkedCartHolder(name: _text(o['name']), since: _text(o['since']));
}

int parkFassungLesen(String name, Map<String, dynamic> daten) => _ganz(name, 'version', daten['version']);

ParkedCart _kaertchen(String name, String pfad, Object? w) {
  final o = objekt(w);
  final id = _text(o?['id']);
  final status = _text(o?['status']);
  if (o == null || id == null || status == null) {
    throw antwortfehler(name, 'Antwort enthaelt keinen geparkten Korb (data.$pfad.id oder status fehlt)');
  }
  return ParkedCart(
    id: id,
    status: status,
    title: _text(o['title']) ?? '',
    positionCount: _ganz(name, '$pfad.positionCount', o['positionCount']),
    itemCount: _ganz(name, '$pfad.itemCount', o['itemCount']),
    totalCents: _ganz(name, '$pfad.totalCents', o['totalCents']),
    customerName: _text(o['customerName']),
    source: _text(o['source']) ?? 'register',
    parkedAt: _text(o['parkedAt']),
    parkedBy: _text(o['parkedBy']),
    heldBy: _halter(o['heldBy']),
    mine: o['mine'] == true,
  );
}

ParkedCart? _geparkt(String name, Object? w) => w == null ? null : _kaertchen(name, 'parked', w);

ParkedCartList geparkteLesen(String name, Map<String, dynamic> daten) => ParkedCartList(
      version: parkFassungLesen(name, daten),
      unchanged: daten['unchanged'] == true,
      carts: liste(name, daten, 'carts', (Ort ort, e) => _kaertchen(ort.name, ort.pfad, e)),
    );

ParkCartResult parkErgebnisLesen(String name, Map<String, dynamic> daten) =>
    ParkCartResult(version: parkFassungLesen(name, daten), parked: _geparkt(name, daten['parked']));

FetchParkedCartResult geholtLesen(String name, Map<String, dynamic> daten) {
  final id = _text(daten['id']);
  if (id == null) throw antwortfehler(name, 'Antwort enthaelt keine Kennung (data.id fehlt)');
  return FetchParkedCartResult(
    version: parkFassungLesen(name, daten),
    id: id,
    cart: _inhalt(name, daten['cart']),
    customer: daten['customer'] == null ? null : kundeLesen(name, 'customer', daten['customer']),
    parked: _geparkt(name, daten['parked']),
  );
}

/// Der Korb, wie er geparkt wurde. Fehlt Name, Menge, Preis oder Satz, wirft
/// es: nie still eine Position weglassen.
ParkedCartContent _inhalt(String name, Object? w) {
  final o = objekt(w);
  final items = o?['items'];
  if (o == null || items is! List || items.isEmpty) {
    throw antwortfehler(name, 'Antwort enthaelt keinen Warenkorb (data.cart.items fehlt)');
  }
  final k = objekt(o['customer']);
  final kundeId = _text(k?['id']);
  return ParkedCartContent(
    items: [for (final (i, e) in items.indexed) _position(name, 'cart.items[$i]', e)],
    customer: kundeId == null ? null : ParkedCartCustomer(id: kundeId, print: k!['print'] == true),
    depositCents: _ganzOderNull(name, 'cart.depositCents', o['depositCents']),
  );
}

ParkedCartItem _position(String name, String pfad, Object? w) {
  final p = objekt(w);
  final bezeichnung = _text(p?['name']);
  final satz = p?['vatRate'];
  if (p == null || bezeichnung == null || satz is! num) throw antwortfehler(name, 'data.$pfad ist keine Position');
  final codes = objekt(p['codes']);
  final gutschein = objekt(p['voucherSale']);
  return ParkedCartItem(
    name: bezeichnung,
    quantity: _ganz(name, '$pfad.quantity', p['quantity']),
    unitPriceCents: _ganz(name, '$pfad.unitPriceCents', p['unitPriceCents']),
    vatRate: satz,
    articleId: _text(p['articleId']),
    maxQuantity: _ganzOderNull(name, '$pfad.maxQuantity', p['maxQuantity']),
    addOnOf: _ganzOderNull(name, '$pfad.addOnOf', p['addOnOf']),
    isDepositReturn: p['kind'] == 'deposit_return',
    isPassengerTransport: p['kind'] == 'passenger_transport',
    vatCountry: _text(p['vatCountry']),
    vatExemption: _text(p['vatExemption']),
    depositTypeId: _text(p['depositTypeId']),
    depositKind: _text(p['depositKind']),
    ean: _text(p['ean']),
    codes: codes == null ? null : {for (final e in codes.entries) e.key: _ganz(name, '$pfad.codes', e.value)},
    voucherSale: gutschein == null
        ? null
        : ParkedVoucherSale._(
            type: _text(gutschein['type']) ?? (throw antwortfehler(name, 'data.$pfad.voucherSale.type fehlt')),
            typeId: _text(gutschein['typeId']),
            amountCents: _ganzOderNull(name, '$pfad.voucherSale.amountCents', gutschein['amountCents']),
            articleId: _text(gutschein['articleId']),
            quantity: _ganzOderNull(name, '$pfad.voucherSale.quantity', gutschein['quantity']),
          ),
  );
}
