/// Bestellungen der Lieferplattformen (Backend-Spec
/// 2026-12-15-lieferplattformen, seit 12.6.0): lesen, annehmen oder ablehnen,
/// weitermelden und den Kuechenbon holen. Die fuenf Aufrufe stehen an
/// `RegisterReceiptClient`, die Zahl fuer die abgemeldete Kasse an
/// `RegisterClient`. Zwilling von `pos/bestellungen.ts` im JS-Paket (1.61.0).
///
/// Alle Aufrufe gibt es nur ueber den Kassenweg `/api/v3`, nur mit dem Modul
/// `lieferplattformen` (sonst `module_inactive`) und dem Recht zu verkaufen.
///
/// Dazu die reine Rechnung fuer das Kaestchen (Gruppen, Zaehler, zu spaet,
/// Zeitvorschlag), damit Web-Kasse und Kassen-App dasselbe zeigen: gemeinsame
/// Prueffaelle in `platform-order-cases.json`. Die Uhrzeit ist immer ein
/// Parameter.
library;

import '../lager/lesen.dart' show Ort, antwortfehler, ganzzahlVon, liste, objekt;
import '../lager/schreiben.dart' show anfragefehler;

const List<String> platformOrderStatuses = [
  'pending', 'accepted', 'rejected', 'ready', 'picked_up', 'in_delivery', 'delivered', 'cancelled', 'expired', 'unknown',
];

const List<String> platformOrderSteps = ['accept', 'reject', 'ready', 'picked_up', 'in_delivery', 'delivered'];

/// Namen der Plattformen, wie sie an der Kasse stehen. Eine unbekannte heisst
/// `labelText('orders.platform_other')`.
const Map<String, String> platformOrderNames = {
  'lieferando': 'Lieferando', 'wolt': 'Wolt', 'uber_eats': 'Uber Eats', 'foodora': 'foodora',
};

/// Ueber so vielen Portionen schlaegt die Kasse keine Kuechenzeit vor, sondern fragt.
const int platformOrderMaxPortions = 15;
const List<int> platformOrderKitchenChoices = [20, 30, 45, 60];

class PlatformOrderItem {
  const PlatformOrderItem({
    this.id,
    required this.name,
    required this.quantity,
    this.unitPriceCents,
    this.totalCents,
    this.depositCents,
    this.extras = const [],
  });

  final String? id;
  final String name;
  final num quantity;

  /// `null`: von der Plattform nicht lesbar mitgeteilt, nie 0.
  final int? unitPriceCents;
  final int? totalCents;
  final int? depositCents;
  final List<PlatformOrderItem> extras;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'quantity': quantity,
        'unitPriceCents': unitPriceCents,
        'totalCents': totalCents,
        'depositCents': depositCents,
        'extras': [for (final e in extras) e.toJson()],
      };
}

class PlatformOrderAddress {
  const PlatformOrderAddress({this.street, this.number, this.entrance, this.floor, this.door, this.zip, this.city});

  final String? street;
  final String? number;
  final String? entrance;
  final String? floor;
  final String? door;
  final String? zip;
  final String? city;

  Map<String, dynamic> toJson() =>
      {'street': street, 'number': number, 'entrance': entrance, 'floor': floor, 'door': door, 'zip': zip, 'city': city};
}

class PlatformOrderItemNote {
  const PlatformOrderItemNote({this.itemId, required this.text});

  final String? itemId;
  final String text;

  Map<String, dynamic> toJson() => {'itemId': itemId, 'text': text};
}

/// Der Gast. Notizen koennen Allergien enthalten: nur anzeigen und drucken, nie
/// ablegen oder protokollieren.
class PlatformOrderGuest {
  const PlatformOrderGuest({
    this.name,
    this.phone,
    this.company,
    this.address,
    this.kitchenNote,
    this.driverNote,
    this.itemNotes = const [],
  });

  final String? name;
  final String? phone;
  final String? company;
  final PlatformOrderAddress? address;
  final String? kitchenNote;
  final String? driverNote;
  final List<PlatformOrderItemNote> itemNotes;

  Map<String, dynamic> toJson() => {
        'name': name,
        'phone': phone,
        'company': company,
        'address': address?.toJson(),
        'kitchenNote': kitchenNote,
        'driverNote': driverNote,
        'itemNotes': [for (final n in itemNotes) n.toJson()],
      };
}

class PlatformOrderNextStep {
  const PlatformOrderNextStep({required this.step, this.timeChangeAllowed = false});

  /// Meist aus [platformOrderSteps].
  final String step;
  final bool timeChangeAllowed;

  Map<String, dynamic> toJson() => {'step': step, 'timeChangeAllowed': timeChangeAllowed};
}

/// Gebuehr oder Rabatt der Plattform.
class PlatformOrderCharge {
  const PlatformOrderCharge({this.name, this.cents, this.tip = false});

  final String? name;
  final int? cents;

  /// Trinkgeld; nur bei Gebuehren.
  final bool tip;

  Map<String, dynamic> toJson() => {'name': name, 'cents': cents, 'tip': tip};
}

class PlatformOrderPayment {
  const PlatformOrderPayment({required this.method, this.payOnDelivery = false, this.cents});

  final String method;
  final bool payOnDelivery;
  final int? cents;

  Map<String, dynamic> toJson() => {'method': method, 'payOnDelivery': payOnDelivery, 'cents': cents};
}

class PlatformOrder {
  const PlatformOrder({
    required this.id,
    required this.status,
    this.number,
    this.platform = 'other',
    this.locationId,
    this.nextSteps = const [],
    this.fulfillment = 'unknown',
    this.createdAt,
    this.acceptBy,
    this.scheduledFor,
    this.readyAt,
    this.deliverAt,
    this.readyBy,
    this.items = const [],
    this.fees = const [],
    this.discounts = const [],
    this.totalCents,
    this.payments = const [],
    this.toCollectCents,
    this.report = 'none',
    this.reportText,
    this.version = 0,
    this.receiptId,
    this.kitchenSlip = 'none',
    this.kitchenSlipRegisterId,
    this.guest,
  });

  final String id;
  final String? number;
  final String platform;
  final String? locationId;

  /// Meist aus [platformOrderStatuses].
  final String status;

  /// Nur diese Schritte bietet die Plattform jetzt an. Knoepfe richten sich
  /// danach, nie nach einer festen Liste.
  final List<PlatformOrderNextStep> nextSteps;

  /// `delivery_by_merchant`, `delivery_by_courier`, `pickup`, `dine_in` oder `unknown`.
  final String fulfillment;
  final String? createdAt;

  /// Ende der Annahmefrist; `null`, wenn die Plattform keine nennt (foodora)
  /// oder schon entschieden ist.
  final String? acceptBy;
  final String? scheduledFor;
  final String? readyAt;
  final String? deliverAt;

  /// Bis wann die Kueche fertig sein soll; `null`, wenn die Fahrzeit unbekannt ist.
  final String? readyBy;
  final List<PlatformOrderItem> items;
  final List<PlatformOrderCharge> fees;
  final List<PlatformOrderCharge> discounts;
  final int? totalCents;
  final List<PlatformOrderPayment> payments;

  /// Was das Lokal noch kassiert; `null` = unbekannt, nie als 0 zeigen.
  final int? toCollectCents;

  /// `none`, `pending`, `confirmed`, `not_applied` oder `expired`.
  final String report;
  final String? reportText;
  final int version;
  final String? receiptId;

  /// `none`, `due` oder `printed`.
  final String kitchenSlip;

  /// An dieser Kasse wird der Kuechenbon gedruckt.
  final String? kitchenSlipRegisterId;

  /// In der Liste nur bei offenen Bestellungen und nur mit Namen; ganz in
  /// `getPlatformOrder`.
  final PlatformOrderGuest? guest;

  /// Bietet die Plattform diesen Schritt jetzt an?
  bool allows(String step) => nextSteps.any((s) => s.step == step);

  /// Dieselbe Bestellung mit einem anderen Gast (die Liste kennt nur den Namen).
  PlatformOrder withGuest(PlatformOrderGuest? guest) => PlatformOrder(
        id: id, status: status, number: number, platform: platform, locationId: locationId, nextSteps: nextSteps,
        fulfillment: fulfillment, createdAt: createdAt, acceptBy: acceptBy, scheduledFor: scheduledFor, readyAt: readyAt,
        deliverAt: deliverAt, readyBy: readyBy, items: items, fees: fees, discounts: discounts, totalCents: totalCents,
        payments: payments, toCollectCents: toCollectCents, report: report, reportText: reportText, version: version,
        receiptId: receiptId, kitchenSlip: kitchenSlip, kitchenSlipRegisterId: kitchenSlipRegisterId, guest: guest,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'number': number,
        'platform': platform,
        'locationId': locationId,
        'status': status,
        'nextSteps': [for (final s in nextSteps) s.toJson()],
        'fulfillment': fulfillment,
        'createdAt': createdAt,
        'acceptBy': acceptBy,
        'scheduledFor': scheduledFor,
        'readyAt': readyAt,
        'deliverAt': deliverAt,
        'readyBy': readyBy,
        'items': [for (final p in items) p.toJson()],
        'fees': [for (final g in fees) g.toJson()],
        'discounts': [for (final r in discounts) {'name': r.name, 'cents': r.cents}],
        'totalCents': totalCents,
        'payments': [for (final z in payments) z.toJson()],
        'toCollectCents': toCollectCents,
        'report': report,
        'reportText': reportText,
        'version': version,
        'receiptId': receiptId,
        'kitchenSlip': kitchenSlip,
        'kitchenSlipRegisterId': kitchenSlipRegisterId,
        'guest': guest?.toJson(),
      };
}

class PlatformOrderLocation {
  const PlatformOrderLocation({
    this.locationId,
    this.name,
    this.automaticAcceptance = false,
    this.kitchenMinutes,
    this.deliveryMinutes,
  });

  final String? locationId;
  final String? name;
  final bool automaticAcceptance;
  final int? kitchenMinutes;
  final int? deliveryMinutes;

  Map<String, dynamic> toJson() => {
        'locationId': locationId,
        'name': name,
        'automaticAcceptance': automaticAcceptance,
        'kitchenMinutes': kitchenMinutes,
        'deliveryMinutes': deliveryMinutes,
      };
}

/// Antwort von `listPlatformOrders`.
class PlatformOrderList {
  const PlatformOrderList({
    required this.connected,
    required this.version,
    required this.unchanged,
    required this.locations,
    required this.orders,
  });

  /// `false`: diese Kasse gehoert zu keinem verbundenen Lokal.
  final bool connected;
  final int version;

  /// `true`: seit `since` ist nichts passiert, [orders] ist leer und die
  /// gezeigte Liste gilt weiter. [locations] gelten immer.
  final bool unchanged;
  final List<PlatformOrderLocation> locations;
  final List<PlatformOrder> orders;
}

class KitchenSlipItem {
  const KitchenSlipItem({required this.name, required this.quantity, this.notes, this.extras = const []});

  final String name;
  final num quantity;

  /// `null`, wenn der Server sie nach der Loeschfrist nicht mehr hat.
  final List<String>? notes;
  final List<KitchenSlipItem> extras;

  Map<String, dynamic> toJson() =>
      {'name': name, 'quantity': quantity, 'notes': notes, 'extras': [for (final e in extras) e.toJson()]};
}

/// Inhalt des Kuechenbons; gezeichnet wird er mit `kitchenSlipLayout`.
class KitchenSlip {
  const KitchenSlip({
    this.platform = 'other',
    this.number,
    this.fulfillment = 'unknown',
    this.createdAt,
    this.scheduledFor,
    this.readyBy,
    required this.items,
    this.kitchenNote,
    this.otherNotes,
    this.reprint = false,
  });

  final String platform;
  final String? number;
  final String fulfillment;
  final String? createdAt;
  final String? scheduledFor;
  final String? readyBy;
  final List<KitchenSlipItem> items;
  final String? kitchenNote;

  /// `null`, wenn der Server sie nach der Loeschfrist nicht mehr hat.
  final List<String>? otherNotes;
  final bool reprint;

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'number': number,
        'fulfillment': fulfillment,
        'createdAt': createdAt,
        'scheduledFor': scheduledFor,
        'readyBy': readyBy,
        'items': [for (final p in items) p.toJson()],
        'kitchenNote': kitchenNote,
        'otherNotes': otherNotes,
        'reprint': reprint,
      };
}

/// Die Zeit, die beim Annehmen oder Weitermelden hinausgeht (ISO, UTC).
class PlatformOrderTimes {
  const PlatformOrderTimes({this.readyAt, this.deliverAt});

  final String? readyAt;
  final String? deliverAt;

  Map<String, dynamic> toJson() => {'readyAt': ?readyAt, 'deliverAt': ?deliverAt};
}

/// Antwort von `RegisterClient.countPlatformOrdersForDevice`: nur Zahl und
/// Zeitpunkt, keine Kennung, kein Name, keine Gerichte.
class PlatformOrderCount {
  const PlatformOrderCount({required this.connected, required this.pending, this.lastCreatedAt});

  /// `false`: die Kasse dieses Geraets gehoert zu keinem verbundenen Lokal.
  final bool connected;

  /// Bestellungen, die auf Annehmen oder Ablehnen warten und deren Frist noch laeuft.
  final int pending;

  /// Zeitpunkt der juengsten davon; aendert er sich, ist eine neue dazugekommen.
  final String? lastCreatedAt;

  Map<String, dynamic> toJson() => {'connected': connected, 'pending': pending, 'lastCreatedAt': lastCreatedAt};
}

// ---- Pruefen und Lesen (paketintern) ------------------------------------------

const int _vorgangMax = 100;

void bestellungPruefen(String name, String id, {String? vorgang, bool mitVorgang = false}) {
  if (id.isEmpty) throw anfragefehler(name, 'id fehlt');
  if (!mitVorgang) return;
  if (vorgang == null || vorgang.trim().isEmpty) throw anfragefehler(name, 'idempotencyKey fehlt');
  if (vorgang.length > _vorgangMax) throw anfragefehler(name, 'idempotencyKey hat mehr als $_vorgangMax Zeichen');
}

String? _text(Object? w) => w is String && w.isNotEmpty ? w : null;

List<Map<String, dynamic>> _objekte(Object? w) => w is List ? [for (final e in w) ?objekt(e)] : const [];

List<String> _texte(Object? w) => w is List ? [for (final t in w) ?_text(t)] : const [];

num _menge(String name, Object? w) {
  if (w is! num || !w.isFinite) throw antwortfehler(name, 'Eine Position hat keine Menge');
  // JSON kennt keinen Unterschied zwischen 2 und 2.0; am Bon stuende sonst „2.0 x“.
  return ganzzahlVon(w) ?? w;
}

PlatformOrderItem _position(String name, Map<String, dynamic> p) => PlatformOrderItem(
      id: _text(p['id']),
      name: _text(p['name']) ?? '',
      quantity: _menge(name, p['quantity']),
      unitPriceCents: ganzzahlVon(p['unitPriceCents']),
      totalCents: ganzzahlVon(p['totalCents']),
      depositCents: ganzzahlVon(p['depositCents']),
      extras: [for (final e in _objekte(p['extras'])) _position(name, e)],
    );

PlatformOrderGuest? _gast(Object? w) {
  final g = objekt(w);
  if (g == null) return null;
  final a = objekt(g['address']);
  return PlatformOrderGuest(
    name: _text(g['name']),
    phone: _text(g['phone']),
    company: _text(g['company']),
    address: a == null
        ? null
        : PlatformOrderAddress(
            street: _text(a['street']),
            number: _text(a['number']),
            entrance: _text(a['entrance']),
            floor: _text(a['floor']),
            door: _text(a['door']),
            zip: _text(a['zip']),
            city: _text(a['city']),
          ),
    kitchenNote: _text(g['kitchenNote']),
    driverNote: _text(g['driverNote']),
    itemNotes: [
      for (final n in _objekte(g['itemNotes']))
        if (_text(n['text']) case final t?) PlatformOrderItemNote(itemId: _text(n['itemId']), text: t),
    ],
  );
}

PlatformOrder bestellungLesen(String name, Object? w) {
  final o = objekt(w);
  final id = _text(o?['id']);
  final status = _text(o?['status']);
  if (o == null || id == null || status == null) {
    throw antwortfehler(name, 'Antwort enthaelt keine Bestellung (id oder status fehlt)');
  }
  return PlatformOrder(
    id: id,
    status: status,
    number: _text(o['number']),
    platform: _text(o['platform']) ?? 'other',
    locationId: _text(o['locationId']),
    nextSteps: [
      for (final s in _objekte(o['nextSteps']))
        if (_text(s['step']) case final step?)
          PlatformOrderNextStep(step: step, timeChangeAllowed: s['timeChangeAllowed'] == true),
    ],
    fulfillment: _text(o['fulfillment']) ?? 'unknown',
    createdAt: _text(o['createdAt']),
    acceptBy: _text(o['acceptBy']),
    scheduledFor: _text(o['scheduledFor']),
    readyAt: _text(o['readyAt']),
    deliverAt: _text(o['deliverAt']),
    readyBy: _text(o['readyBy']),
    items: [for (final p in _objekte(o['items'])) _position(name, p)],
    fees: [
      for (final g in _objekte(o['fees']))
        PlatformOrderCharge(name: _text(g['name']), cents: ganzzahlVon(g['cents']), tip: g['tip'] == true),
    ],
    discounts: [
      for (final r in _objekte(o['discounts'])) PlatformOrderCharge(name: _text(r['name']), cents: ganzzahlVon(r['cents'])),
    ],
    totalCents: ganzzahlVon(o['totalCents']),
    payments: [
      for (final z in _objekte(o['payments']))
        PlatformOrderPayment(
            method: _text(z['method']) ?? 'other', payOnDelivery: z['payOnDelivery'] == true, cents: ganzzahlVon(z['cents'])),
    ],
    toCollectCents: ganzzahlVon(o['toCollectCents']),
    report: _text(o['report']) ?? 'none',
    reportText: _text(o['reportText']),
    version: ganzzahlVon(o['version']) ?? 0,
    receiptId: _text(o['receiptId']),
    kitchenSlip: _text(o['kitchenSlip']) ?? 'none',
    kitchenSlipRegisterId: _text(o['kitchenSlipRegisterId']),
    guest: _gast(o['guest']),
  );
}

PlatformOrderList bestellungenLesen(String name, Map<String, dynamic> daten, {int? since}) {
  final verbunden = daten['connected'];
  if (verbunden is! bool) throw antwortfehler(name, 'Antwort enthaelt kein connected');
  final version = ganzzahlVon(daten['version']);
  if (version == null) throw antwortfehler(name, 'data.version ist keine ganze Zahl');
  return PlatformOrderList(
    connected: verbunden,
    version: version,
    unchanged: verbunden && since == version,
    locations: [
      for (final l in _objekte(daten['locations']))
        PlatformOrderLocation(
          locationId: _text(l['locationId']),
          name: _text(l['name']),
          automaticAcceptance: l['automaticAcceptance'] == true,
          kitchenMinutes: ganzzahlVon(l['kitchenMinutes']),
          deliveryMinutes: ganzzahlVon(l['deliveryMinutes']),
        ),
    ],
    orders: liste(name, daten, 'orders', (Ort ort, o) => bestellungLesen(ort.name, o)),
  );
}

KitchenSlipItem _bonZeile(String name, Map<String, dynamic> w) => KitchenSlipItem(
      name: _text(w['name']) ?? '',
      quantity: _menge(name, w['quantity']),
      notes: w['notes'] is List ? _texte(w['notes']) : null,
      extras: [for (final e in _objekte(w['extras'])) _bonZeile(name, e)],
    );

KitchenSlip? kuechenbonLesen(String name, Map<String, dynamic> daten) {
  final vergeben = daten['granted'];
  if (vergeben is! bool) throw antwortfehler(name, 'Antwort enthaelt kein granted');
  if (!vergeben) return null;
  final s = objekt(daten['slip']);
  if (s == null || s['items'] is! List) throw antwortfehler(name, 'Antwort enthaelt keinen Kuechenbon');
  return KitchenSlip(
    platform: _text(s['platform']) ?? 'other',
    number: _text(s['number']),
    fulfillment: _text(s['fulfillment']) ?? 'unknown',
    createdAt: _text(s['createdAt']),
    scheduledFor: _text(s['scheduledFor']),
    readyBy: _text(s['readyBy']),
    items: [for (final p in _objekte(s['items'])) _bonZeile(name, p)],
    kitchenNote: _text(s['kitchenNote']),
    otherNotes: s['otherNotes'] is List ? _texte(s['otherNotes']) : null,
    reprint: s['reprint'] == true,
  );
}

PlatformOrderCount bestellzahlLesen(String name, Map<String, dynamic> daten) {
  final verbunden = daten['connected'];
  if (verbunden is! bool) throw antwortfehler(name, 'Antwort enthaelt kein connected');
  final wartend = ganzzahlVon(daten['pending']);
  if (wartend == null || wartend < 0) throw antwortfehler(name, 'Antwort enthaelt kein gueltiges pending');
  return PlatformOrderCount(connected: verbunden, pending: wartend, lastCreatedAt: _text(daten['lastCreatedAt']));
}

// ---- Rechnung fuer das Kaestchen ------------------------------------------------

const int _minute = 60000;

/// Der Server nimmt Zeiten bis drei Stunden voraus; zwei Minuten Luft fuer eine
/// falsch gehende Uhr am Geraet.
const int _spaetestens = 178;
const int _fruehestens = 2;

int? _ms(String? iso) => iso == null ? null : DateTime.tryParse(iso)?.millisecondsSinceEpoch;

String _iso(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

/// Wo die Plattform die Zeit beim Gast erwartet (wie der Server); sonst die
/// Zeit, zu der das Essen fertig ist.
bool _zeitBeimGast(PlatformOrder o) => o.fulfillment == 'delivery_by_merchant' || o.fulfillment == 'unknown';

/// Bis wann die Kueche fertig sein soll; ohne bekannte Fahrzeit die Zeit der
/// Bestellung selbst.
int? _fertigBis(PlatformOrder o) => _ms(o.readyBy) ?? _ms(o.readyAt) ?? _ms(o.deliverAt) ?? _ms(o.scheduledFor);

/// Wartet auf Annehmen oder Ablehnen.
bool platformOrderIsNew(PlatformOrder order) => order.status == 'pending' && order.report == 'none';

/// Minuten ueber der Zeit, sonst `null`. Wir liefern: zu spaet, bis „Unterwegs“
/// gemeldet ist; sonst bis „Fertig“.
int? platformOrderLateMinutes(PlatformOrder order, DateTime now) {
  final offen = order.status == 'accepted' || (order.status == 'ready' && order.fulfillment == 'delivery_by_merchant');
  final bis = offen ? _fertigBis(order) : null;
  final jetzt = now.millisecondsSinceEpoch;
  if (bis == null || jetzt < bis + _minute) return null;
  return (jetzt - bis) ~/ _minute;
}

enum PlatformOrderClockKind { countdown, waiting, late, time, none }

/// Was oben rechts am Kaestchen steht: Rest der Annahmefrist ([seconds]),
/// Wartezeit ohne Frist ([seconds]), „drueber“ ([minutes]) oder die Uhrzeit ([at]).
class PlatformOrderClock {
  const PlatformOrderClock(this.kind, {this.seconds, this.minutes, this.at});

  final PlatformOrderClockKind kind;
  final int? seconds;
  final int? minutes;
  final String? at;

  Map<String, dynamic> toJson() => {'kind': kind.name, 'seconds': ?seconds, 'minutes': ?minutes, 'at': ?at};
}

PlatformOrderClock platformOrderClock(PlatformOrder order, DateTime now) {
  final jetzt = now.millisecondsSinceEpoch;
  int nichtNegativ(int n) => n < 0 ? 0 : n;
  if (order.status == 'pending') {
    final bis = _ms(order.acceptBy);
    if (bis != null) {
      return PlatformOrderClock(PlatformOrderClockKind.countdown, seconds: nichtNegativ(((bis - jetzt) / 1000).ceil()));
    }
    final seit = _ms(order.createdAt);
    return seit == null
        ? const PlatformOrderClock(PlatformOrderClockKind.none)
        : PlatformOrderClock(PlatformOrderClockKind.waiting, seconds: nichtNegativ(((jetzt - seit) / 1000).floor()));
  }
  final spaet = platformOrderLateMinutes(order, now);
  if (spaet != null) return PlatformOrderClock(PlatformOrderClockKind.late, minutes: spaet);
  final um = _fertigBis(order);
  return um == null
      ? const PlatformOrderClock(PlatformOrderClockKind.none)
      : PlatformOrderClock(PlatformOrderClockKind.time, at: _iso(um));
}

class PlatformOrderGroups {
  const PlatformOrderGroups({
    required this.fresh,
    required this.inProgress,
    required this.later,
    required this.waiting,
    required this.inDelivery,
    required this.done,
  });

  /// Reiter „Offen“.
  final List<PlatformOrder> fresh;
  final List<PlatformOrder> inProgress;

  /// Angenommene Vorbestellungen, deren Kueche noch nicht beginnen muss.
  final List<PlatformOrder> later;

  /// Fertig gekocht, wartet auf Kurier, Gast oder Fahrer.
  final List<PlatformOrder> waiting;

  /// Unterwegs zum Gast: noch offen, bis „Zugestellt“ gemeldet ist.
  final List<PlatformOrder> inDelivery;

  /// Reiter „Erledigt“.
  final List<PlatformOrder> done;
}

/// `List.sort` ist in Dart nicht stabil: gleich gereihte Bestellungen sprängen
/// sonst bei jedem Zeichnen.
List<PlatformOrder> _sortiert(List<PlatformOrder> l, List<int> Function(PlatformOrder) rang) {
  final z = [for (final (i, o) in l.indexed) (o, [...rang(o), i])];
  z.sort((a, b) {
    for (var i = 0; i < a.$2.length; i++) {
      final c = a.$2[i].compareTo(b.$2[i]);
      if (c != 0) return c;
    }
    return 0;
  });
  return [for (final (o, _) in z) o];
}

/// Teilt die Bestellungen auf die beiden Reiter auf. Zu spaete stehen in ihrer
/// Gruppe oben, neue nach ihrer Frist, der Rest nach Zeit, erledigte juengste
/// zuerst. [keepCancelled]: Stornos, die noch niemand weggetippt hat, bleiben in
/// Arbeit stehen.
PlatformOrderGroups platformOrderGroups(
  Iterable<PlatformOrder> orders,
  Iterable<PlatformOrderLocation> locations,
  DateTime now, {
  Set<String> keepCancelled = const {},
}) {
  final neu = <PlatformOrder>[], arbeit = <PlatformOrder>[], spaeter = <PlatformOrder>[];
  final wartet = <PlatformOrder>[], unterwegs = <PlatformOrder>[], erledigt = <PlatformOrder>[];
  final jetzt = now.millisecondsSinceEpoch;
  for (final o in orders) {
    switch (o.status) {
      case 'pending':
        neu.add(o);
      case 'accepted' || 'unknown':
        final bis = _fertigBis(o);
        final kueche = locations.where((l) => l.locationId == o.locationId).firstOrNull?.kitchenMinutes ??
            platformOrderKitchenChoices.first;
        (o.scheduledFor != null && bis != null && jetzt < bis - kueche * _minute ? spaeter : arbeit).add(o);
      case 'ready':
        wartet.add(o);
      case 'in_delivery':
        unterwegs.add(o);
      case 'cancelled' when keepCancelled.contains(o.id):
        arbeit.add(o);
      default:
        erledigt.add(o);
    }
  }
  const nie = 9007199254740991;
  int erstellt(PlatformOrder o) => _ms(o.createdAt) ?? 0;
  List<int> nachZeit(PlatformOrder o) => [-(platformOrderLateMinutes(o, now) ?? -1), _fertigBis(o) ?? nie, erstellt(o)];
  return PlatformOrderGroups(
    fresh: _sortiert(neu, (o) => [_ms(o.acceptBy) ?? nie, erstellt(o)]),
    inProgress: _sortiert(arbeit, nachZeit),
    later: _sortiert(spaeter, nachZeit),
    waiting: _sortiert(wartet, nachZeit),
    inDelivery: _sortiert(unterwegs, nachZeit),
    done: _sortiert(erledigt, (o) => [-erstellt(o)]),
  );
}

const Map<String, int> _stufeStand = {'accepted': 0, 'ready': 1, 'in_delivery': 2};
const Map<String, int> _stufeSchritt = {'ready': 1, 'picked_up': 2, 'in_delivery': 2, 'delivered': 3};

/// Was als Naechstes dran ist: von den Schritten, die der Server anbietet, nur
/// der erste nach dem jetzigen Stand. Zwei nur, wenn niemand weiss, wer liefert
/// („Abgeholt“ oder „Losgefahren“).
List<PlatformOrderNextStep> platformOrderNextSteps(PlatformOrder order) {
  final stand = _stufeStand[order.status];
  if (stand == null) return const [];
  final weiter = [for (final s in order.nextSteps) if ((_stufeSchritt[s.step] ?? 0) > stand) s];
  if (weiter.isEmpty) return const [];
  final naechste = weiter.map((s) => _stufeSchritt[s.step]!).reduce((a, b) => a < b ? a : b);
  return [for (final s in weiter) if (_stufeSchritt[s.step] == naechste) s];
}

class PlatformOrderTimeProposal {
  const PlatformOrderTimeProposal({required this.fixed, this.kitchenMinutes, this.choices = const [], this.deliveryMinutes});

  /// `true`: die Zeit steht fest (Vorbestellung oder von der Plattform nicht
  /// aenderbar) und wird nur gezeigt.
  final bool fixed;

  /// `null`: die Kasse fragt mit [choices].
  final int? kitchenMinutes;
  final List<int> choices;

  /// Nur wenn wir liefern.
  final int? deliveryMinutes;
}

/// Vorschlag beim Annehmen.
PlatformOrderTimeProposal platformOrderTimeProposal(PlatformOrder order, PlatformOrderLocation? location) {
  final fest = order.scheduledFor != null || !order.nextSteps.any((s) => s.step == 'accept' && s.timeChangeAllowed);
  if (fest) return const PlatformOrderTimeProposal(fixed: true);
  final portionen = order.items.fold<num>(0, (s, p) => s + p.quantity);
  return PlatformOrderTimeProposal(
    fixed: false,
    choices: platformOrderKitchenChoices,
    kitchenMinutes: portionen > platformOrderMaxPortions ? null : location?.kitchenMinutes,
    deliveryMinutes: _zeitBeimGast(order) ? location?.deliveryMinutes : null,
  );
}

/// Kueche und Fahrt zur Zeit, die beim Annehmen hinausgeht; leer, wenn die Zeit
/// feststeht oder die Kueche fehlt.
PlatformOrderTimes platformOrderTimes(
  PlatformOrder order, {
  required int? kitchenMinutes,
  required int? deliveryMinutes,
  required DateTime now,
}) {
  if (kitchenMinutes == null || platformOrderTimeProposal(order, null).fixed) return const PlatformOrderTimes();
  final beimGast = _zeitBeimGast(order);
  // Ohne Fahrzeit waere „beim Gast“ geraten: dann bleibt die Zeit der Plattform.
  if (beimGast && deliveryMinutes == null) return const PlatformOrderTimes();
  final minuten = (kitchenMinutes + (beimGast ? deliveryMinutes! : 0)).clamp(_fruehestens, _spaetestens);
  final um = _iso(now.millisecondsSinceEpoch + minuten * _minute);
  return beimGast ? PlatformOrderTimes(deliverAt: um) : PlatformOrderTimes(readyAt: um);
}
