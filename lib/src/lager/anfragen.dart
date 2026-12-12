/// Die Anfragen der schreibenden Lager-API (Backend Stufe 5b): Artikel
/// anlegen, aendern und stilllegen, Bestand buchen und Ware reservieren;
/// Variantengruppen (Stufe 5c, seit 10.5); Inventur (Lager-Kern Stufe 3, seit 10.7);
/// Abgang mit Empfaenger und Vorschau (Ware ausbuchen, seit 11.43) –
/// Zwilling der Anfragetypen in `src/inventory/typen.ts` im JS-Paket.
///
/// **Jede schreibende Anfrage traegt `idempotencyKey`** (1–120 Zeichen,
/// Pflicht): dieselbe Anfrage mit demselben Schluessel wirkt genau einmal, eine
/// Wiederholung liefert die gespeicherte Antwort von damals. Derselbe
/// Schluessel mit anderem Inhalt ergibt `idempotency_conflict`. Nach einem
/// Zeitlimit also mit **demselben** Schluessel wiederholen, nie mit einem
/// neuen: ein neuer buchte ein zweites Mal. Den Schluessel darum vor dem
/// ersten Senden festlegen und mit dem Auftrag speichern (etwa die Nummer der
/// Bestellung samt Schritt, `shop-res-1001`).
///
/// Mengen in Tausendstel der Basiseinheit, Geld in Cent, Einkaufspreise in
/// Mikro-Euro; alles Ganzzahlen. Katalogwerte (Grund, Zustand, Art) bleiben
/// Text und gehen unveraendert hinaus: einen unbekannten Wert weist der Server
/// mit seinem Code ab (`invalid_reason`, `invalid_condition`, `validation`).
///
/// `toJson()` ist die Drahtform; ein Feld, das `null` ist, geht nicht hinaus.
/// Leeren (am Draht `null`) laesst sich ein Feld nur ueber
/// [UpdateArticleRequest.clear], [VariantGroupDefaultsInput.clear] und
/// [UpdateVariantGroupRequest.clearDefaults].
///
/// Schreiben braucht den Konto-Schalter „Lager-API schreiben“ (sonst
/// `inventory_api_not_enabled`); in der Test-Umgebung (`kr_test_…`) ist er
/// immer an.
library;

import 'modelle.dart' show VariantAttribute;

// ---- Artikel ------------------------------------------------------------------

/// Die Felder eines Artikels beim Anlegen.
class ArticleInput {
  const ArticleInput({
    required this.name,
    this.description,
    this.unitPriceCents,
    this.vatRate,
    this.unit,
    this.number,
    this.ean,
    this.groupId,
    this.revenueGroupId,
    this.stockTracked,
    this.stockLocationIds,
    this.minStock,
    this.minStockByLocation,
    this.stockKind,
    this.purchasePriceMicros,
    this.externalIds,
    this.metadata,
  });

  /// 1–200 Zeichen, getrimmt gespeichert.
  final String name;

  /// Bis 2000 Zeichen.
  final String? description;
  final int? unitPriceCents;

  /// USt-Satz in Prozent (`20`, `13`, `10`, `4.9`, `0`, `19`).
  final num? vatRate;

  /// 1–20 Zeichen; ohne Angabe die Vorgabe des Kontos.
  final String? unit;

  /// Artikelnummer, 1–64 Zeichen.
  final String? number;

  /// GTIN/EAN mit gueltiger Pruefziffer: der Artikel wird ein Fremdartikel mit
  /// diesem Code. Ohne `ean` vergibt der Server einen eigenen Code nach den
  /// Einstellungen des Kontos (`internalCode`). Ein Code, der schon einem
  /// anderen Artikel gehoert, ergibt `code_taken` (mit `field` und `articleId`).
  final String? ean;

  /// Artikelgruppe; unbekannt = `group_not_found`.
  final String? groupId;

  /// Erloesgruppe; unbekannt = `revenue_group_not_found`.
  final String? revenueGroupId;
  final bool? stockTracked;

  /// Hoechstens 50 Standorte; unbekannt = `location_not_found`.
  final List<String>? stockLocationIds;

  /// **Altfeld** ohne Wirkung auf Meldungen; Tausendstel in ganzen Einheiten
  /// (Vielfaches von 1000).
  final int? minStock;

  /// Mindestbestand je Standort in Tausendstel, hoechstens 50 Standorte.
  final Map<String, int>? minStockByLocation;

  /// Ein Wert aus `stockKinds`; nach der ersten Bewegung fest.
  final String? stockKind;

  /// Standard-Einkaufspreis je Basiseinheit in Mikro-Euro. Nur mit dem
  /// Konto-Recht `costs`, sonst `inventory_api_not_enabled` mit dem Feldfehler
  /// `purchasePriceMicros`.
  final int? purchasePriceMicros;

  /// Eigene Kennungen je System (`{'shop': '1001'}`): hoechstens 10 Systeme
  /// `^[a-z0-9_]{1,32}$`, Werte 1–128 Zeichen, je System und Wert eindeutig im
  /// Konto (`external_id_taken`). Damit findet `lookupArticleByCode` den Artikel.
  final Map<String, String>? externalIds;

  /// Freie Merkmale, nie ausgewertet: hoechstens 20 Schluessel
  /// `^[a-zA-Z0-9_]{1,40}$`, Werte bis 500 Zeichen, zusammen 4 KB.
  final Map<String, String>? metadata;

  Map<String, dynamic> toJson() => {
    'name': name,
    'description': ?description,
    'unitPriceCents': ?unitPriceCents,
    'vatRate': ?vatRate,
    'unit': ?unit,
    'number': ?number,
    'ean': ?ean,
    'groupId': ?groupId,
    'revenueGroupId': ?revenueGroupId,
    'stockTracked': ?stockTracked,
    if (stockLocationIds != null) 'stockLocationIds': [...stockLocationIds!],
    'minStock': ?minStock,
    if (minStockByLocation != null) 'minStockByLocation': {...minStockByLocation!},
    'stockKind': ?stockKind,
    'purchasePriceMicros': ?purchasePriceMicros,
    if (externalIds != null) 'externalIds': {...externalIds!},
    if (metadata != null) 'metadata': {...metadata!},
  };
}

/// Legt einen Artikel an (`createArticle`).
class CreateArticleRequest extends ArticleInput {
  const CreateArticleRequest({
    required this.idempotencyKey,
    required super.name,
    super.description,
    super.unitPriceCents,
    super.vatRate,
    super.unit,
    super.number,
    super.ean,
    super.groupId,
    super.revenueGroupId,
    super.stockTracked,
    super.stockLocationIds,
    super.minStock,
    super.minStockByLocation,
    super.stockKind,
    super.purchasePriceMicros,
    super.externalIds,
    super.metadata,
  });

  final String idempotencyKey;

  @override
  Map<String, dynamic> toJson() => {'idempotencyKey': idempotencyKey, ...super.toJson()};
}

/// Eine Aenderung (`updateArticle`): nur die genannten Felder, mindestens eines.
///
/// `externalIds` und `metadata` werden ganz ersetzt, `minStockByLocation` je
/// Standort zusammengefuehrt (`{'haupt': null}` nimmt nur diesen Standort weg).
/// Die EAN laesst sich nur bei Fremdartikeln wechseln; `stockKind` nach der
/// ersten Bewegung nicht mehr (`stock_kind_locked`). Ein stillgelegter Artikel
/// ergibt `article_inactive`.
class UpdateArticleRequest {
  const UpdateArticleRequest({
    required this.idempotencyKey,
    required this.articleId,
    this.name,
    this.description,
    this.unitPriceCents,
    this.vatRate,
    this.unit,
    this.number,
    this.ean,
    this.groupId,
    this.revenueGroupId,
    this.stockTracked,
    this.stockLocationIds,
    this.minStock,
    this.minStockByLocation,
    this.stockKind,
    this.purchasePriceMicros,
    this.externalIds,
    this.metadata,
    this.clear = const {},
  });

  final String idempotencyKey;
  final String articleId;
  final String? name;
  final String? description;
  final int? unitPriceCents;
  final num? vatRate;
  final String? unit;
  final String? number;
  final String? ean;
  final String? groupId;
  final String? revenueGroupId;
  final bool? stockTracked;
  final List<String>? stockLocationIds;
  final int? minStock;

  /// Je Standort zusammengefuehrt; ein `null`-Wert nimmt den Mindestbestand
  /// dieses Standorts weg, die uebrigen bleiben.
  final Map<String, int?>? minStockByLocation;
  final String? stockKind;
  final int? purchasePriceMicros;
  final Map<String, String>? externalIds;
  final Map<String, String>? metadata;

  /// Felder, die geleert werden (am Draht `null`): `description`,
  /// `unitPriceCents`, `vatRate`, `number`, `groupId`, `revenueGroupId`,
  /// `minStock`, `stockLocationIds`, `externalIds`, `metadata`,
  /// `minStockByLocation`, `purchasePriceMicros`. `name`, `unit`, `ean`,
  /// `stockTracked` und `stockKind` lassen sich nicht leeren. Ein Feld zugleich
  /// setzen und leeren, ein anderes Feld oder ein Tippfehler gehen nicht hinaus
  /// (`KasseneckValidationError`).
  final Set<String> clear;

  /// Ein Feld, das zugleich gesetzt und in [clear] steht, behaelt hier seinen
  /// Wert; `updateArticle` weist die Anfrage dann ab, statt eine Seite still
  /// gewinnen zu lassen.
  Map<String, dynamic> toJson() {
    final werte = <String, dynamic>{
      'idempotencyKey': idempotencyKey,
      'articleId': articleId,
      'name': ?name,
      'description': ?description,
      'unitPriceCents': ?unitPriceCents,
      'vatRate': ?vatRate,
      'unit': ?unit,
      'number': ?number,
      'ean': ?ean,
      'groupId': ?groupId,
      'revenueGroupId': ?revenueGroupId,
      'stockTracked': ?stockTracked,
      if (stockLocationIds != null) 'stockLocationIds': [...stockLocationIds!],
      'minStock': ?minStock,
      if (minStockByLocation != null) 'minStockByLocation': {...minStockByLocation!},
      'stockKind': ?stockKind,
      'purchasePriceMicros': ?purchasePriceMicros,
      if (externalIds != null) 'externalIds': {...externalIds!},
      if (metadata != null) 'metadata': {...metadata!},
    };
    return {
      ...werte,
      for (final feld in clear)
        if (!werte.containsKey(feld)) feld: null,
    };
  }
}

/// Stilllegen (`deactivateArticle`): `active: false`; Code und eigene
/// Kennungen werden frei. Schon stillgelegt = dieselbe Antwort, nichts
/// geschrieben. Den Bestand behaelt der Artikel, gebucht werden darf weiter.
class DeactivateArticleRequest {
  const DeactivateArticleRequest({required this.idempotencyKey, required this.articleId});

  final String idempotencyKey;
  final String articleId;

  Map<String, dynamic> toJson() => {'idempotencyKey': idempotencyKey, 'articleId': articleId};
}

// ---- Wareneingang ------------------------------------------------------------

/// Eine Position eines Wareneingangs.
class GoodsReceiptItem {
  const GoodsReceiptItem({
    required this.articleId,
    required this.quantity,
    this.totalCents,
    this.unitPriceMicros,
    this.landedCostCents,
    this.expiresOn,
    this.batch,
    this.serialNumbers,
  });

  final String articleId;

  /// Tausendstel, groesser als 0.
  final int quantity;

  /// Gesamtpreis der Position in Cent. Entweder dieser oder [unitPriceMicros];
  /// ohne beide der Einkaufspreis des Artikels.
  final int? totalCents;

  /// Einzelpreis je Basiseinheit in Mikro-Euro.
  final int? unitPriceMicros;

  /// Nebenkosten dieser Position in Cent; gilt nur bei `allocation: 'manual'`.
  final int? landedCostCents;

  /// Ablaufdatum `YYYY-MM-DD`.
  final String? expiresOn;

  /// Charge, 1–64 Zeichen.
  final String? batch;

  /// Seriennummern (Einzelstuecke), hoechstens 80, je 1–128 Zeichen.
  final List<String>? serialNumbers;

  Map<String, dynamic> toJson() => {
    'articleId': articleId,
    'quantity': quantity,
    'totalCents': ?totalCents,
    'unitPriceMicros': ?unitPriceMicros,
    'landedCostCents': ?landedCostCents,
    'expiresOn': ?expiresOn,
    'batch': ?batch,
    if (serialNumbers != null) 'serialNumbers': [...serialNumbers!],
  };
}

/// Nebenkosten eines Wareneingangs.
class LandedCost {
  const LandedCost({required this.type, required this.amountCents});

  /// Ein Wert aus `landedCostTypes`.
  final String type;

  /// Betrag in Cent; `discount` und `cash_discount` mindern den Wert.
  final int amountCents;

  Map<String, dynamic> toJson() => {'type': type, 'amountCents': amountCents};
}

/// Lieferant eines Wareneingangs.
class GoodsReceiptSupplier {
  const GoodsReceiptSupplier({required this.name, this.address});

  final String name;
  final String? address;

  Map<String, dynamic> toJson() => {'name': name, 'address': ?address};
}

/// Bucht einen Wareneingang (`receiveGoods`). Preise und Nebenkosten darf
/// jeder Schreibende senden (so bekommt der Bestand seinen Wert); zurueck
/// kommen Werte nur mit dem Recht `costs` und nur in der Vorschau
/// ([GoodsReceiptPreviewRequest]).
class ReceiveGoodsRequest {
  const ReceiveGoodsRequest({
    required this.idempotencyKey,
    required this.items,
    this.locationId,
    this.landedCosts,
    this.allocation,
    this.supplier,
    this.reference,
    this.note,
  });

  final String idempotencyKey;

  /// Hoechstens 80 Positionen (`too_many_positions`).
  final List<GoodsReceiptItem> items;

  /// Ohne Angabe der Standard-Standort des Kontos.
  final String? locationId;

  /// Hoechstens 20.
  final List<LandedCost>? landedCosts;

  /// Ein Wert aus `landedCostAllocations`; Vorgabe des Servers `value`.
  final String? allocation;
  final GoodsReceiptSupplier? supplier;

  /// Lieferschein o. Ae., 1–80 Zeichen.
  final String? reference;

  /// 1–500 Zeichen.
  final String? note;

  Map<String, dynamic> toJson() => {
    'idempotencyKey': idempotencyKey,
    ..._wareneingang(items, locationId, landedCosts, allocation, supplier, reference, note),
  };
}

/// Vorschau eines Wareneingangs (`previewGoodsReceipt`, am Draht
/// `receiveGoods` mit `dryRun: true`): dieselben Felder wie
/// [ReceiveGoodsRequest], der Schluessel ist freigestellt. Ein mitgesendeter
/// Schluessel wird nur auf seine Form geprueft und nicht verbraucht; dieselbe
/// Anfrage laesst sich danach mit ihm buchen. Das Schreibrecht braucht die
/// Vorschau trotzdem; den Standort prueft erst die Buchung.
class GoodsReceiptPreviewRequest {
  const GoodsReceiptPreviewRequest({
    this.idempotencyKey,
    required this.items,
    this.locationId,
    this.landedCosts,
    this.allocation,
    this.supplier,
    this.reference,
    this.note,
  });

  final String? idempotencyKey;
  final List<GoodsReceiptItem> items;
  final String? locationId;
  final List<LandedCost>? landedCosts;
  final String? allocation;
  final GoodsReceiptSupplier? supplier;
  final String? reference;
  final String? note;

  /// Ohne `dryRun`; das setzt `previewGoodsReceipt` selbst.
  Map<String, dynamic> toJson() => {
    'idempotencyKey': ?idempotencyKey,
    ..._wareneingang(items, locationId, landedCosts, allocation, supplier, reference, note),
  };
}

Map<String, dynamic> _wareneingang(
  List<GoodsReceiptItem> items,
  String? locationId,
  List<LandedCost>? landedCosts,
  String? allocation,
  GoodsReceiptSupplier? supplier,
  String? reference,
  String? note,
) => {
  'items': [for (final p in items) p.toJson()],
  'locationId': ?locationId,
  if (landedCosts != null) 'landedCosts': [for (final n in landedCosts) n.toJson()],
  'allocation': ?allocation,
  'supplier': ?supplier?.toJson(),
  'reference': ?reference,
  'note': ?note,
};

// ---- Umbuchung, Abgang, Zustand, Gegenbuchung -------------------------------------

/// Eine Position von Umbuchung, Abgang oder Zustandswechsel.
class StockItem {
  const StockItem({required this.articleId, required this.quantity, this.serialNumber});

  final String articleId;

  /// Tausendstel, groesser als 0.
  final int quantity;

  /// Bei Einzelstuecken das Stueck.
  final String? serialNumber;

  Map<String, dynamic> toJson() => {'articleId': articleId, 'quantity': quantity, 'serialNumber': ?serialNumber};
}

/// Umbuchung zwischen zwei Standorten (`transferStock`). Ueberzieht nie
/// (`exceeds_stock`).
class TransferStockRequest {
  const TransferStockRequest({
    required this.idempotencyKey,
    required this.fromLocationId,
    required this.toLocationId,
    required this.items,
    this.note,
  });

  final String idempotencyKey;
  final String fromLocationId;
  final String toLocationId;
  final List<StockItem> items;
  final String? note;

  Map<String, dynamic> toJson() => {
    'idempotencyKey': idempotencyKey,
    'fromLocationId': fromLocationId,
    'toLocationId': toLocationId,
    'items': [for (final p in items) p.toJson()],
    'note': ?note,
  };
}

/// Abgang (`recordStockLoss`: Bruch, Schwund, Betriebsverbrauch, Entnahme …).
/// Ueberzieht nicht (`exceeds_stock`, Mengen je Position ueber
/// `inventoryStockExcesses`), ausser mit [allowNegativeStock].
/// `reason: 'other'` braucht [note] (`note_required`), `reason: 'withdrawal'`
/// braucht [withdrawalType] (`withdrawal_type_required`).
///
/// Seit 11.43 traegt eine Entnahme ihren Empfaenger ([recipient]) und wer
/// gebucht hat ([performedBy]); der Server rechnet daraus die Umsatzsteuer und
/// die Geschenkgrenze. Vor dem Senden geprueft wird nur die Form
/// (`recipient.kind` nicht leer, `externalSystem` und `externalId` nur
/// zusammen, `performedBy` mit beiden Kennungen); welche Art zu welcher
/// Entnahme passt und ob eine Kennung dem Konto gehoert, entscheidet der Server
/// (`recipient_not_allowed`, `recipient_kind_mismatch`,
/// `recipient_id_required`, `customer_not_found`, `register_user_not_found`).
/// Fuer die Vorschau: [StockLossPreviewRequest].
class RecordStockLossRequest {
  const RecordStockLossRequest({
    required this.idempotencyKey,
    required this.reason,
    required this.items,
    this.withdrawalType,
    this.condition,
    this.locationId,
    this.note,
    this.recipient,
    this.performedBy,
    this.allowNegativeStock,
  });

  final String idempotencyKey;

  /// Ein Wert aus `stockLossReasons`.
  final String reason;

  /// Ein Wert aus `withdrawalTypes`.
  final String? withdrawalType;

  /// Aus welchem Zustand (`stockConditions`); Vorgabe `sellable`.
  final String? condition;
  final String? locationId;
  final List<StockItem> items;
  final String? note;

  /// Wem die Ware gegeben wurde; nur bei einer Entnahme
  /// (`recipient_not_allowed`). Bei `staff` und `gift` erwartet: fehlt er, wird
  /// trotzdem gebucht (Hinweis `recipient_missing`), ein Geschenk ist dann
  /// immer steuerpflichtig. Seit 11.43.
  final StockLossRecipientInput? recipient;

  /// Wer bucht (Person im eigenen System); steht an der Bewegung und im
  /// Monatsbericht. Seit 11.43.
  final StockLossPerformerInput? performedBy;

  /// `true`: mehr ausbuchen, als im System ist (nur im Zustand `sellable`);
  /// der Rest wird als Fehlmenge vermerkt (Hinweis `exceeded_stock`). Ohne
  /// Angabe weist der Server das mit `exceeds_stock` ab. Seit 11.43.
  final bool? allowNegativeStock;

  Map<String, dynamic> toJson() => {
    'idempotencyKey': idempotencyKey,
    ..._abgang(reason, withdrawalType, condition, locationId, items, note, recipient, performedBy, allowNegativeStock),
  };
}

/// Vorschau eines Abgangs (`previewStockLoss`, am Draht `recordStockLoss` mit
/// `dryRun: true`, seit 11.43): dieselben Felder wie [RecordStockLossRequest],
/// der Schluessel ist freigestellt. Ein mitgesendeter Schluessel wird nur auf
/// seine Form geprueft und nicht verbraucht; das Schreibrecht braucht die
/// Vorschau trotzdem.
class StockLossPreviewRequest {
  const StockLossPreviewRequest({
    this.idempotencyKey,
    required this.reason,
    required this.items,
    this.withdrawalType,
    this.condition,
    this.locationId,
    this.note,
    this.recipient,
    this.performedBy,
    this.allowNegativeStock,
  });

  final String? idempotencyKey;
  final String reason;
  final String? withdrawalType;
  final String? condition;
  final String? locationId;
  final List<StockItem> items;
  final String? note;
  final StockLossRecipientInput? recipient;
  final StockLossPerformerInput? performedBy;
  final bool? allowNegativeStock;

  /// Ohne `dryRun`; das setzt `previewStockLoss` selbst.
  Map<String, dynamic> toJson() => {
    'idempotencyKey': ?idempotencyKey,
    ..._abgang(reason, withdrawalType, condition, locationId, items, note, recipient, performedBy, allowNegativeStock),
  };
}

Map<String, dynamic> _abgang(
  String reason,
  String? withdrawalType,
  String? condition,
  String? locationId,
  List<StockItem> items,
  String? note,
  StockLossRecipientInput? recipient,
  StockLossPerformerInput? performedBy,
  bool? allowNegativeStock,
) => {
  'reason': reason,
  'withdrawalType': ?withdrawalType,
  'condition': ?condition,
  'locationId': ?locationId,
  'items': [for (final p in items) p.toJson()],
  'note': ?note,
  'recipient': ?recipient?.toJson(),
  'performedBy': ?performedBy?.toJson(),
  'allowNegativeStock': ?allowNegativeStock,
};

/// Empfaenger einer Entnahme (seit 11.43). Gleiche Kennung = gleiche Person:
/// die Geschenkgrenze und die Personal-Liste zaehlen je Kennung.
/// [externalSystem] und [externalId] nur gemeinsam.
class StockLossRecipientInput {
  const StockLossRecipientInput({
    required this.kind,
    this.registerUserId,
    this.customerId,
    this.externalSystem,
    this.externalId,
    this.name,
  });

  /// Ein Wert aus `stockLossRecipientKinds`.
  final String kind;

  /// Kassenbenutzer des Kontos (`register_user_not_found`); bei `staff`.
  final String? registerUserId;

  /// Kunde des Kontos (`customer_not_found`); bei `customer` und `other`, nicht
  /// zusammen mit der externen Kennung.
  final String? customerId;

  /// Eigenes System, 1–40 Zeichen `[a-z0-9_-]`.
  final String? externalSystem;

  /// Kennung im eigenen System, 1–128 Zeichen.
  final String? externalId;

  /// Name, 1–120 Zeichen; erscheint im Monatsbericht.
  final String? name;

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'registerUserId': ?registerUserId,
    'customerId': ?customerId,
    'externalSystem': ?externalSystem,
    'externalId': ?externalId,
    'name': ?name,
  };
}

/// Wer bucht (seit 11.43): die Kennung im eigenen System, beide Teile Pflicht.
class StockLossPerformerInput {
  const StockLossPerformerInput({required this.externalSystem, required this.externalId, this.name, this.registerUserId});

  /// 1–40 Zeichen `[a-z0-9_-]`.
  final String externalSystem;

  /// 1–128 Zeichen.
  final String externalId;

  /// 1–120 Zeichen.
  final String? name;

  /// Kassenbenutzer des Kontos, falls die Person einer ist.
  final String? registerUserId;

  Map<String, dynamic> toJson() => {
    'externalSystem': externalSystem,
    'externalId': externalId,
    'name': ?name,
    'registerUserId': ?registerUserId,
  };
}

/// Ware zwischen verkaufbar und defekt umbuchen (`changeStockCondition`).
/// Ueberzieht nie (`exceeds_stock`).
class ChangeStockConditionRequest {
  const ChangeStockConditionRequest({
    required this.idempotencyKey,
    required this.from,
    required this.to,
    required this.items,
    this.locationId,
    this.note,
  });

  final String idempotencyKey;

  /// Werte aus `stockConditions`.
  final String from;
  final String to;
  final String? locationId;
  final List<StockItem> items;
  final String? note;

  Map<String, dynamic> toJson() => {
    'idempotencyKey': idempotencyKey,
    'from': from,
    'to': to,
    'locationId': ?locationId,
    'items': [for (final p in items) p.toJson()],
    'note': ?note,
  };
}

/// Gegenbuchung (`reverseStockMovement`): nimmt einen ganzen Vorgang zurueck.
/// Verkaeufe und Reservierungen gehen so nicht (`reversal_not_supported`), ein
/// zweites Mal auch nicht (`already_reversed`).
class ReverseStockMovementRequest {
  const ReverseStockMovementRequest({required this.idempotencyKey, required this.operationId, required this.reason});

  final String idempotencyKey;

  /// `StockOperation.operationId` des Vorgangs.
  final String operationId;

  /// Pflicht, bis 500 Zeichen; leer = `reason_required`.
  final String reason;

  Map<String, dynamic> toJson() => {'idempotencyKey': idempotencyKey, 'operationId': operationId, 'reason': reason};
}

// ---- Reservierung ---------------------------------------------------------------

/// Eine Position einer neuen Reservierung.
class ReservationItemInput {
  const ReservationItemInput({required this.articleId, required this.quantity, this.locationId});

  final String articleId;

  /// Tausendstel, groesser als 0.
  final int quantity;

  /// Ohne Angabe der Standard-Standort des Kontos.
  final String? locationId;

  Map<String, dynamic> toJson() => {'articleId': articleId, 'quantity': quantity, 'locationId': ?locationId};
}

/// Reservieren (`createReservation`, Checkout im Shop): ganz oder gar nicht.
/// Fehlt verfuegbarer Bestand an einer Position, entsteht nichts und der
/// Fehler `insufficient_available` nennt die fehlenden Positionen
/// (`inventoryShortfalls`). Nur bestandsgefuehrte Artikel; gleiche Artikel am
/// gleichen Standort werden zusammengezaehlt.
class CreateReservationRequest {
  const CreateReservationRequest({
    required this.idempotencyKey,
    required this.items,
    this.reference,
    this.expiresInMinutes,
  });

  final String idempotencyKey;

  /// 1–50 Positionen.
  final List<ReservationItemInput> items;

  /// 1–128 Zeichen; `listReservations(reference: …)` findet sie damit.
  final String? reference;

  /// 5 … 43 200 Minuten; ohne Angabe die Vorgabe des Kontos (7 Tage).
  final int? expiresInMinutes;

  Map<String, dynamic> toJson() => {
    'idempotencyKey': idempotencyKey,
    'items': [for (final p in items) p.toJson()],
    'reference': ?reference,
    'expiresInMinutes': ?expiresInMinutes,
  };
}

/// Verlaengern (`extendReservation`): neuer Ablauf = jetzt + Minuten. Nur
/// eine aktive, noch nicht faellige Reservierung (`reservation_not_active`).
class ExtendReservationRequest {
  const ExtendReservationRequest({
    required this.idempotencyKey,
    required this.reservationId,
    required this.expiresInMinutes,
  });

  final String idempotencyKey;
  final String reservationId;

  /// 5 … 43 200 Minuten.
  final int expiresInMinutes;

  Map<String, dynamic> toJson() => {
    'idempotencyKey': idempotencyKey,
    'reservationId': reservationId,
    'expiresInMinutes': expiresInMinutes,
  };
}

/// Eine Position einer Freigabe.
class ReleaseReservationItem {
  const ReleaseReservationItem({required this.articleId, this.locationId, this.quantity});

  final String articleId;
  final String? locationId;

  /// Ohne Angabe der ganze offene Rest der Position.
  final int? quantity;

  Map<String, dynamic> toJson() => {'articleId': articleId, 'locationId': ?locationId, 'quantity': ?quantity};
}

/// Freigeben (`releaseReservation`): ohne [items] alles, sonst je Position
/// (ganz oder teilweise). Der Status wird erst `released`, wenn nichts mehr
/// offen ist.
class ReleaseReservationRequest {
  const ReleaseReservationRequest({required this.idempotencyKey, required this.reservationId, this.items});

  final String idempotencyKey;
  final String reservationId;

  /// Nicht leer; ganz weglassen, um alles freizugeben.
  final List<ReleaseReservationItem>? items;

  Map<String, dynamic> toJson() => {
    'idempotencyKey': idempotencyKey,
    'reservationId': reservationId,
    if (items != null) 'items': [for (final p in items!) p.toJson()],
  };
}

// ---- Varianten (Stufe 5c, seit 10.5) ---------------------------------------------

/// Vorgaben einer Gruppe in einer Anfrage. Bei der Anlage fehlt ein Feld ohne
/// Wert; bei einer Aenderung (`updateVariantGroup`) ist es ein Teil-Update: nur
/// die genannten Felder, [clear] leert einzelne (am Draht `null`).
class VariantGroupDefaultsInput {
  const VariantGroupDefaultsInput({
    this.unitPriceCents,
    this.vatRate,
    this.unit,
    this.groupId,
    this.stockTracked,
    this.clear = const {},
  });

  final int? unitPriceCents;

  /// USt-Satz in Prozent.
  final num? vatRate;
  final String? unit;

  /// Artikelgruppe; unbekannt = `group_not_found` (bei einer Variante mit
  /// `field: 'defaults.groupId'`).
  final String? groupId;
  final bool? stockTracked;

  /// Felder, die eine Aenderung leert (am Draht `null`): jedes der fuenf
  /// (`unitPriceCents`, `vatRate`, `unit`, `groupId`, `stockTracked`). Ein
  /// Feld zugleich setzen und leeren oder ein fremder Name gehen nicht hinaus
  /// (`KasseneckValidationError`). Bei der Anlage heisst `null` am Draht
  /// „nicht angegeben“.
  final Set<String> clear;

  /// Wie bei [UpdateArticleRequest] behaelt ein Feld, das zugleich gesetzt und
  /// in [clear] steht, hier seinen Wert; der Aufruf weist die Anfrage ab.
  Map<String, dynamic> toJson() {
    final werte = <String, dynamic>{
      'unitPriceCents': ?unitPriceCents,
      'vatRate': ?vatRate,
      'unit': ?unit,
      'groupId': ?groupId,
      'stockTracked': ?stockTracked,
    };
    return {
      ...werte,
      for (final feld in clear)
        if (!werte.containsKey(feld)) feld: null,
    };
  }
}

/// Eine neue Variante: ihre Merkmalswerte und die Felder eines Artikels wie
/// bei [CreateArticleRequest]. Was fehlt, fuellen die Vorgaben der Gruppe; ohne
/// [name] heisst sie „`<Gruppe> <Wert1> <Wert2>`“ in Merkmalsreihenfolge. Mit
/// [ean] wird sie ein Fremdartikel, sonst vergibt der Server den naechsten
/// eigenen Code.
class VariantInput {
  const VariantInput({
    required this.variantAttributes,
    this.name,
    this.description,
    this.unitPriceCents,
    this.vatRate,
    this.unit,
    this.number,
    this.ean,
    this.groupId,
    this.revenueGroupId,
    this.stockTracked,
    this.stockLocationIds,
    this.minStock,
    this.minStockByLocation,
    this.stockKind,
    this.purchasePriceMicros,
    this.externalIds,
    this.metadata,
  });

  /// Jedes Merkmal der Gruppe genau einmal, Wert exakt aus der Werteliste
  /// (Gross/Klein und Leerraum werden nicht angeglichen), sonst
  /// `invalid_variant_attributes` mit `field`.
  final Map<String, String> variantAttributes;

  /// 1–200 Zeichen; ohne Angabe der Standardname.
  final String? name;
  final String? description;
  final int? unitPriceCents;
  final num? vatRate;
  final String? unit;
  final String? number;

  /// GTIN/EAN mit gueltiger Pruefziffer, frei im Konto (`code_taken`).
  final String? ean;
  final String? groupId;
  final String? revenueGroupId;
  final bool? stockTracked;
  final List<String>? stockLocationIds;
  final int? minStock;
  final Map<String, int>? minStockByLocation;
  final String? stockKind;
  final int? purchasePriceMicros;
  final Map<String, String>? externalIds;
  final Map<String, String>? metadata;

  Map<String, dynamic> toJson() => {
    'variantAttributes': {...variantAttributes},
    'name': ?name,
    'description': ?description,
    'unitPriceCents': ?unitPriceCents,
    'vatRate': ?vatRate,
    'unit': ?unit,
    'number': ?number,
    'ean': ?ean,
    'groupId': ?groupId,
    'revenueGroupId': ?revenueGroupId,
    'stockTracked': ?stockTracked,
    if (stockLocationIds != null) 'stockLocationIds': [...stockLocationIds!],
    'minStock': ?minStock,
    if (minStockByLocation != null) 'minStockByLocation': {...minStockByLocation!},
    'stockKind': ?stockKind,
    'purchasePriceMicros': ?purchasePriceMicros,
    if (externalIds != null) 'externalIds': {...externalIds!},
    if (metadata != null) 'metadata': {...metadata!},
  };
}

/// Legt eine Variantengruppe an (`createVariantGroup`): mit
/// `createMatrix: true` samt allen Kombinationen (hoechstens 100) oder mit den
/// genannten [variants] (hoechstens 100), nie beides. Ohne beides entsteht die
/// Gruppe ohne Variante. Die Antwort traegt die Gruppe mit `variants`
/// (Kennungen und Merkmale), nicht die Artikel.
class CreateVariantGroupRequest {
  const CreateVariantGroupRequest({
    required this.idempotencyKey,
    required this.name,
    required this.attributes,
    this.defaults,
    this.createMatrix,
    this.variants,
  });

  final String idempotencyKey;

  /// 1–100 Zeichen.
  final String name;

  /// 1–3 Merkmale; ihre Reihenfolge bestimmt Standardnamen und Matrix (das
  /// erste laeuft aussen).
  final List<VariantAttribute> attributes;
  final VariantGroupDefaultsInput? defaults;

  /// `true`: alle Kombinationen der Werte als Varianten. Schliesst [variants] aus.
  final bool? createMatrix;
  final List<VariantInput>? variants;

  Map<String, dynamic> toJson() => {
    'idempotencyKey': idempotencyKey,
    'name': name,
    'attributes': [for (final m in attributes) m.toJson()],
    'defaults': ?defaults?.toJson(),
    'createMatrix': ?createMatrix,
    if (variants != null) 'variants': [for (final v in variants!) v.toJson()],
  };
}

/// Aendert eine aktive Gruppe (`updateVariantGroup`): nur die genannten Felder,
/// mindestens eines. [defaults] ist ein Teil-Update
/// ([VariantGroupDefaultsInput.clear] leert einzelne Felder, [clearDefaults]
/// alle). [addAttributeValues] haengt Werte an bestehende Merkmale an und
/// uebergeht still, was es schon gibt (auch in anderer Gross-/Kleinschreibung):
/// der Shop darf immer alle seine Werte senden. Werte entfernen und Merkmale
/// ergaenzen gibt es nicht.
///
/// `active: false` legt die Gruppe und alle ihre Varianten still, steht allein
/// und ist endgueltig (`true` gibt es nicht). Eine stillgelegte Gruppe ergibt
/// bei jeder anderen Aenderung `variant_group_inactive`.
class UpdateVariantGroupRequest {
  const UpdateVariantGroupRequest({
    required this.idempotencyKey,
    required this.variantGroupId,
    this.name,
    this.defaults,
    this.clearDefaults = false,
    this.addAttributeValues,
    this.active,
  });

  final String idempotencyKey;
  final String variantGroupId;
  final String? name;
  final VariantGroupDefaultsInput? defaults;

  /// Leert alle Vorgaben (am Draht `defaults: null`); schliesst [defaults] aus.
  final bool clearDefaults;

  /// `{'groesse': ['XL']}`: hoechstens 30 Werte je Merkmal danach.
  final Map<String, List<String>>? addAttributeValues;

  /// Nur `false` (stilllegen); `true` geht nicht hinaus.
  final bool? active;

  /// [defaults] zugleich mit [clearDefaults] behaelt hier die Vorgaben;
  /// `updateVariantGroup` weist die Anfrage dann ab.
  Map<String, dynamic> toJson() => {
    'idempotencyKey': idempotencyKey,
    'variantGroupId': variantGroupId,
    'name': ?name,
    if (defaults != null) 'defaults': defaults!.toJson() else if (clearDefaults) 'defaults': null,
    if (addAttributeValues != null)
      'addAttributeValues': {for (final e in addAttributeValues!.entries) e.key: [...e.value]},
    'active': ?active,
  };
}

/// Legt eine Variante in einer aktiven Gruppe an (`addVariant`). Antwort: der
/// Artikel wie `createArticle`.
class AddVariantRequest extends VariantInput {
  const AddVariantRequest({
    required this.idempotencyKey,
    required this.variantGroupId,
    required super.variantAttributes,
    super.name,
    super.description,
    super.unitPriceCents,
    super.vatRate,
    super.unit,
    super.number,
    super.ean,
    super.groupId,
    super.revenueGroupId,
    super.stockTracked,
    super.stockLocationIds,
    super.minStock,
    super.minStockByLocation,
    super.stockKind,
    super.purchasePriceMicros,
    super.externalIds,
    super.metadata,
  });

  final String idempotencyKey;
  final String variantGroupId;

  @override
  Map<String, dynamic> toJson() => {'idempotencyKey': idempotencyKey, 'variantGroupId': variantGroupId, ...super.toJson()};
}

// ---- Inventur (Lager-Kern Stufe 3, seit 10.7) --------------------------------
//
// Jede schreibende Anfrage der Inventur traegt einen `idempotencyKey`, auch
// das Zaehlen: nach Ausgang unklar dieselbe Zaehlung mit **demselben**
// Schluessel erneut senden, sie wirkt genau einmal. Ein neuer Schluessel
// zaehlte die Ware ein zweites Mal.

/// Umfang einer neuen Inventur.
class StocktakeScopeInput {
  const StocktakeScopeInput({required this.type, this.groupIds, this.articleIds});

  /// Ein Wert aus `stocktakeScopeTypes`: `all`, `groups` oder `articles`.
  final String type;

  /// Bei `groups`: 1–50 Gruppen.
  final List<String>? groupIds;

  /// Bei `articles`: 1–5000 bestandsgefuehrte Artikel.
  final List<String>? articleIds;

  Map<String, dynamic> toJson() => {
        'type': type,
        if (groupIds != null) 'groupIds': [...groupIds!],
        if (articleIds != null) 'articleIds': [...articleIds!],
      };
}

/// Legt eine Inventur an (`createStocktake`). Je Standort hoechstens eine
/// offene (`stocktake_location_busy`, `inventoryBusyStocktakeId` nennt sie);
/// hoechstens `stocktakeItemsMax` Positionen.
class CreateStocktakeRequest {
  const CreateStocktakeRequest({
    required this.idempotencyKey,
    required this.locationId,
    required this.scope,
    required this.type,
    this.keyDate,
    this.blind,
    this.name,
  });

  final String idempotencyKey;
  final String locationId;
  final StocktakeScopeInput scope;

  /// Ein Wert aus `stocktakeTypes`: `key_date` oder `perpetual`.
  final String type;

  /// Pflicht bei `key_date` (`YYYY-MM-DD`), sonst weglassen.
  final String? keyDate;

  /// Vorgabe `true`: niemand sieht vor der Pruefung ein Soll.
  final bool? blind;

  /// 1–100 Zeichen; ohne Angabe „`Inventur <Standort> <Tag>`“.
  final String? name;

  Map<String, dynamic> toJson() => {
        'idempotencyKey': idempotencyKey,
        'name': ?name,
        'locationId': locationId,
        'scope': scope.toJson(),
        'type': type,
        'keyDate': ?keyDate,
        'blind': ?blind,
      };
}

/// Eine Zaehlung (`recordStocktakeCount`). Menge in Tausendstel (`0` = leer
/// gezaehlt; Stueckartikel und Einzelstuecke nur ganze Stueck), Einzelstueck
/// mit je Stueck genau einer Seriennummer. Mehrere Zaehlungen derselben
/// Position werden addiert.
class RecordStocktakeCountRequest {
  const RecordStocktakeCountRequest({
    required this.idempotencyKey,
    required this.stocktakeId,
    required this.articleId,
    required this.quantity,
    this.condition,
    this.serialNumbers,
    this.note,
  });

  final String idempotencyKey;
  final String stocktakeId;
  final String articleId;

  /// Tausendstel; eine eingetippte Menge liest `parseQuantityMilli` (pos.dart).
  final int quantity;

  /// Vorgabe `sellable`; sonst ein Wert aus `stockConditions`.
  final String? condition;

  /// Einzelstueck: je Stueck genau eine Seriennummer.
  final List<String>? serialNumbers;

  /// Hoechstens 200 Zeichen.
  final String? note;

  Map<String, dynamic> toJson() => {
        'idempotencyKey': idempotencyKey,
        'stocktakeId': stocktakeId,
        'articleId': articleId,
        'condition': ?condition,
        'quantity': quantity,
        if (serialNumbers != null) 'serialNumbers': [...serialNumbers!],
        'note': ?note,
      };
}

/// Storniert eine Zaehlung (`voidStocktakeCount`); die Position wird aus den
/// uebrigen Zaehlungen neu summiert.
class VoidStocktakeCountRequest {
  const VoidStocktakeCountRequest({
    required this.idempotencyKey,
    required this.stocktakeId,
    required this.countId,
    required this.reason,
  });

  final String idempotencyKey;
  final String stocktakeId;
  final String countId;

  /// 1–500 Zeichen.
  final String reason;

  Map<String, dynamic> toJson() =>
      {'idempotencyKey': idempotencyKey, 'stocktakeId': stocktakeId, 'countId': countId, 'reason': reason};
}

/// Pruefen (`reviewStocktake`): `counting` → `review`, in `review` neu rechnen
/// (etwa nach dem Nachzaehlen).
class ReviewStocktakeRequest {
  const ReviewStocktakeRequest({required this.idempotencyKey, required this.stocktakeId});

  final String idempotencyKey;
  final String stocktakeId;

  Map<String, dynamic> toJson() => {'idempotencyKey': idempotencyKey, 'stocktakeId': stocktakeId};
}

/// Eine Position zum Nachzaehlen.
class StocktakeRecountItem {
  const StocktakeRecountItem({required this.articleId, this.condition});

  final String articleId;

  /// Vorgabe `sellable`.
  final String? condition;

  Map<String, dynamic> toJson() => {'articleId': articleId, 'condition': ?condition};
}

/// Nachzaehlen (`recountStocktake`, nur in `review`): je Position eine neue
/// Runde; danach zaehlen und erneut pruefen.
class RecountStocktakeRequest {
  const RecountStocktakeRequest({
    required this.idempotencyKey,
    required this.stocktakeId,
    required this.items,
    required this.reason,
  });

  final String idempotencyKey;
  final String stocktakeId;

  /// 1–200 Positionen (`stocktakeRecountItemsMax`).
  final List<StocktakeRecountItem> items;

  /// 1–500 Zeichen.
  final String reason;

  Map<String, dynamic> toJson() => {
        'idempotencyKey': idempotencyKey,
        'stocktakeId': stocktakeId,
        'items': [for (final p in items) p.toJson()],
        'reason': reason,
      };
}

/// Abschliessen (`closeStocktake`, nur aus `review`).
class CloseStocktakeRequest {
  const CloseStocktakeRequest({required this.idempotencyKey, required this.stocktakeId, this.uncountedAsZero});

  final String idempotencyKey;
  final String stocktakeId;

  /// Vorgabe `false`: Ungezaehltes wird nicht gebucht.
  final bool? uncountedAsZero;

  Map<String, dynamic> toJson() =>
      {'idempotencyKey': idempotencyKey, 'stocktakeId': stocktakeId, 'uncountedAsZero': ?uncountedAsZero};
}

/// Abbrechen (`cancelStocktake`, aus `counting` oder `review`); der Standort
/// ist danach wieder frei.
class CancelStocktakeRequest {
  const CancelStocktakeRequest({required this.idempotencyKey, required this.stocktakeId, required this.reason});

  final String idempotencyKey;
  final String stocktakeId;

  /// 1–500 Zeichen.
  final String reason;

  Map<String, dynamic> toJson() => {'idempotencyKey': idempotencyKey, 'stocktakeId': stocktakeId, 'reason': reason};
}

// ---- Lieferungen (Wareneingang gegen erwartete Lieferung, seit 11.38) ----------
//
// `operatorName` (1–60 Zeichen) nennt an jedem schreibenden Aufruf der
// Lager-API den Bediener; der Server vermerkt ihn als „angegeben“. Am
// Kassenweg gibt es ihn nicht: dort zaehlt die angemeldete Person.

/// Eine Zaehlung im Stapel: genau eines von [positionId], [articleId] oder
/// [code] (welches, prueft der Server). [quantity] in Tausendsteln der
/// **gezaehlten Einheit**: bei [code] die des Codes (ein Karton-Scan mit
/// `quantity: 1000` zaehlt dessen Faktor), sonst die Basiseinheit.
///
/// Auch am Kassenweg (`recordMyInboundDeliveryCounts`) die Eingabe einer
/// Zaehlung.
class InboundDeliveryCountInput {
  const InboundDeliveryCountInput({
    required this.idempotencyKey,
    this.positionId,
    this.articleId,
    this.code,
    required this.quantity,
    this.batch,
    this.expiresOn,
  });

  /// Je Zaehlung ein eigener Schluessel (z. B. `newIdempotencyKey()`); bei
  /// unklarem Ausgang denselben Stapel mit **denselben** Schluesseln erneut
  /// senden.
  final String idempotencyKey;
  final String? positionId;
  final String? articleId;
  final String? code;
  final int quantity;

  /// Charge, hoechstens 40 Zeichen.
  final String? batch;

  /// Ablaufdatum `YYYY-MM-DD`.
  final String? expiresOn;

  Map<String, dynamic> toJson() => {
        'idempotencyKey': idempotencyKey,
        'positionId': ?positionId,
        'articleId': ?articleId,
        'code': ?code,
        'quantity': quantity,
        'batch': ?batch,
        'expiresOn': ?expiresOn,
      };
}

/// Eine Lieferung ohne Rechnung starten (die Ware kommt, die Rechnung spaeter).
class StartInboundDeliveryRequest {
  const StartInboundDeliveryRequest({required this.idempotencyKey, this.locationId, this.note, this.operatorName});

  final String idempotencyKey;

  /// Ohne Angabe der Standard-Standort.
  final String? locationId;

  /// Hoechstens 500 Zeichen.
  final String? note;
  final String? operatorName;

  Map<String, dynamic> toJson() => {
        'idempotencyKey': idempotencyKey,
        'locationId': ?locationId,
        'note': ?note,
        'operatorName': ?operatorName,
      };
}

/// Ein Stapel Zaehlungen (1 bis `inboundDeliveryCountsMax`). Der Stapel
/// selbst traegt keinen Schluessel, jede Zaehlung ihren eigenen.
class RecordInboundDeliveryCountsRequest {
  const RecordInboundDeliveryCountsRequest({required this.inboundDeliveryId, required this.counts, this.operatorName});

  final String inboundDeliveryId;
  final List<InboundDeliveryCountInput> counts;
  final String? operatorName;

  Map<String, dynamic> toJson() => {
        'inboundDeliveryId': inboundDeliveryId,
        'counts': [for (final z in counts) z.toJson()],
        'operatorName': ?operatorName,
      };
}

/// Eine ungebuchte Zaehlung stornieren.
class VoidInboundDeliveryCountRequest {
  const VoidInboundDeliveryCountRequest({
    required this.idempotencyKey,
    required this.inboundDeliveryId,
    required this.countId,
    required this.reason,
    this.operatorName,
  });

  final String idempotencyKey;
  final String inboundDeliveryId;
  final String countId;

  /// 1–200 Zeichen.
  final String reason;
  final String? operatorName;

  Map<String, dynamic> toJson() => {
        'idempotencyKey': idempotencyKey,
        'inboundDeliveryId': inboundDeliveryId,
        'countId': countId,
        'reason': reason,
        'operatorName': ?operatorName,
      };
}

/// Eine Lieferung abschliessen: `partial` oder `complete` (aus
/// `inboundDeliveryCloseTypes`).
class CloseInboundDeliveryRequest {
  const CloseInboundDeliveryRequest({
    required this.idempotencyKey,
    required this.inboundDeliveryId,
    required this.type,
    this.operatorName,
  });

  final String idempotencyKey;
  final String inboundDeliveryId;
  final String type;
  final String? operatorName;

  Map<String, dynamic> toJson() => {
        'idempotencyKey': idempotencyKey,
        'inboundDeliveryId': inboundDeliveryId,
        'type': type,
        'operatorName': ?operatorName,
      };
}

/// Einen Code einem Artikel zuordnen und lernen.
class LearnArticleCodeRequest {
  const LearnArticleCodeRequest({
    required this.idempotencyKey,
    required this.code,
    required this.articleId,
    this.factor,
    this.inboundDeliveryId,
    this.operatorName,
  });

  final String idempotencyKey;

  /// 4–40 druckbare Zeichen; eine GTIN (8, 12, 13 oder 14 Ziffern) mit
  /// richtiger Pruefziffer. Das prueft der Server (`invalid_code`).
  final String code;
  final String articleId;

  /// Tausendstel der Basiseinheit je Scan; Vorgabe am Server 1000.
  final int? factor;

  /// Mit Lieferung haengt der Server deren ungebuchte Zaehlungen dieses Codes
  /// auf den Artikel um.
  final String? inboundDeliveryId;
  final String? operatorName;

  Map<String, dynamic> toJson() => {
        'idempotencyKey': idempotencyKey,
        'code': code,
        'articleId': articleId,
        'factor': ?factor,
        'inboundDeliveryId': ?inboundDeliveryId,
        'operatorName': ?operatorName,
      };
}
