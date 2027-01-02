/// Die Belegaufrufe der Kasse — Verkauf, Verlauf, Storno — auf dem
/// Kassen-Benutzer-Weg. Zwilling von `client/receipts.ts` im JS-Paket, aber
/// bewusst nur mit dem, was eine Kasse am Tresen wirklich braucht.
///
/// **Der Verkauf ist der einzige Aufruf dieser Anwendung, der nicht folgenlos
/// wiederholbar ist.** Ein Beleg geht in die Signaturkette und ins DEP; ein
/// zweiter waere ein zweiter Umsatz, den nur noch ein Storno aufhebt. Deshalb
/// geht hier genau **ein** Aufruf hinaus — auch nach einem Netzhaenger, bei dem
/// es aussieht, als waere nichts angekommen (der Beleg kann laengst signiert
/// sein). Der [RegisterTransport] haelt dieselbe Zusage; hier wird sie nicht
/// aufgeweicht.
///
/// Gerufen wird `createReceipt` und die Antwort **mitsamt Firmendaten**
/// gelesen: der Belegbildschirm braucht neben dem Beleg den Belegkopf
/// (Unternehmen, Anschrift, Steuerangabe, Fusszeilen), und das Backend liefert
/// beides in derselben Antwort. Ein zweiter Aufruf dafuer waere ein zweiter Weg,
/// auf dem etwas schiefgehen kann — mitten zwischen Beleg und Gast.
library;

import '../../enums/keck_payment_method.dart';
import '../../models/kasseneck_item.dart';
import '../../models/kasseneck_receipt.dart';
import '../../models/keck_payment.dart';
import '../../models/keck_tip_person.dart';
import '../../models/manual_receipt.dart';
import '../aufrufe.dart';
import '../dep/nachschau.dart'
    show
        DepExport,
        DepExportFailedException,
        DepExportFile,
        DepExportTimeoutException,
        DepHandoverLink,
        DepHandoverRevocation,
        depAbwarten,
        depDateiAusAntwort,
        depExportAus,
        depHandoverLinkAus,
        depWiderrufAus,
        pruefeDepDateiEingabe,
        pruefeDepExportEingabe,
        pruefeDepKennung;
import '../lager/anfragen.dart' show InboundDeliveryCountInput;
import '../lager/lesen.dart'
    show
        Ort,
        codeGelernt,
        inventur,
        inventurPosition,
        inventurZaehlung,
        lieferung,
        lieferungAbgeschlossen,
        lieferungEinzeln,
        lieferungGezaehlt,
        lieferungStorniert,
        lieferungZaehlung,
        liste,
        naechsterCursor,
        zaehlungMitPosition;
import '../lager/modelle.dart'
    show
        ArticleCodeLearnResult,
        InboundDelivery,
        InboundDeliveryCloseResult,
        InboundDeliveryCountPage,
        InboundDeliveryCountResult,
        InboundDeliveryDetail,
        InboundDeliveryPage,
        InboundDeliveryVoidResult,
        Stocktake,
        StocktakeCountPage,
        StocktakeCountResult,
        StocktakeItemPage;
import '../lager/schreiben.dart'
    show
        abschlussPruefen,
        anfragefehler,
        codePruefen,
        kennung,
        lieferungStornoPruefen,
        pruefeGanzzahlen,
        pruefeSchluessel,
        seitPruefen,
        stapelPruefen,
        stornoPruefen,
        zaehlungPruefen;
import '../register/fehler.dart';
import '../register/transport.dart';
import 'artikel.dart';
import 'gutschein.dart' as gutschein show checkVoucher, reprintVoucherLabel;
import 'gutschein.dart' show ReturnIssuedVoucher, VoucherCheck;
import 'gutschein_wunsch.dart';
import 'kasseninfo.dart' show RegisterInspectionInfo;
import 'kartenleser.dart';
import 'connect_bestand.dart';
import '../../models/keck_voucher.dart';
import '../../models/registration_info.dart';
import 'beleg_ausgaben.dart';
import 'belegmail.dart';
import '../receipt/codes.dart' show receiptOutputEntryErrorCodes, receiptOutputErrorCodes;
import '../receipt/idempotenz.dart';
import '../receipt/steuergruppe.dart' show auslandszeilenFehler;
import 'kunden.dart';
import 'parken.dart';
import 'bestellungen.dart';
import 'lager.dart';
import 'pfand.dart' show ReturnCode, returnCodeNutzlast;
import 'schicht.dart';
import 'storno.dart' show assertCardRefunds, cancellationReasons, isPayoutCancellation;
import 'storno_nutzlast.dart';

/// Storno-Stand eines Belegs in der Liste (Drahtfeld `cancellationStatus`,
/// Katalog `STORNO_STAND`): `none`, `partial`, `full`. Ein unbekannter
/// kuenftiger Wert kommt als [CancellationState.unknown] an und nie als `none`: die
/// Kasse bietet dann keinen Storno an (siehe `canCancel`), der Server
/// haelt ohnehin die Restmengen.
enum CancellationState { none, partial, full, unknown }

/// Eine Position, die storniert werden soll.
typedef CancellationItem = ({int index, int quantity});

/// Bediener an einem Beleg.
class ReceiptOperator {
  const ReceiptOperator({required this.uid, required this.name});

  /// Aus dem Feld `operator` eines Belegs; ohne Kennung und ohne Namen `null`.
  static ReceiptOperator? fromJson(Object? json) {
    if (json is! Map) return null;
    final uid = json['uid'];
    final name = json['name'];
    final kennung = uid is String && uid.isNotEmpty ? uid : null;
    final anzeige = name is String ? name : '';
    return kennung == null && anzeige.isEmpty ? null : ReceiptOperator(uid: kennung, name: anzeige);
  }

  Map<String, dynamic> toJson() => {'uid': ?uid, 'name': name};

  /// Kann fehlen (Altbeleg, Geraetebenutzer).
  final String? uid;
  final String name;
}

/// Ein Beleg in der Liste — eine **Zusammenfassung**, kein vollstaendiger
/// Beleg. Fuer Nachdruck oder Storno gehoert der Beleg ueber
/// [RegisterReceiptClient.get] einzeln geholt.
class ReceiptSummary {
  const ReceiptSummary({
    required this.receiptId,
    required this.receiptType,
    required this.timeStamp,
    required this.totalCents,
    required this.paymentMethod,
    required this.signatureOk,
    required this.items,
    this.cancellationState,
    this.counter,
    this.operator,
    this.cancellationOfReceiptId,
    this.cancellationReason,
    this.zeroKind,
    this.payments,
  });

  final String receiptId;

  /// Roher Wert des Backends (`standard`, `cancellation`, `zero`, …).
  final String receiptType;

  /// Roher Belegzeitstempel (Wiener Wanduhrzeit ohne Offset).
  final String timeStamp;

  /// Belegsumme in ganzen Cent. Das Backend liefert **Euro**; hier wird
  /// einmal gerundet, damit sich der Gleitkommafehler nicht bis in die
  /// Tagessumme fortpflanzt.
  final int totalCents;

  /// Einzel-Zahlungsart des Belegs; `mixed` bei mehreren Zahlarten. Ein
  /// unbekannter kuenftiger Wert gilt als Barzahlung.
  final KeckPaymentMethod paymentMethod;

  /// Zahlungsliste, nur bei Belegen, die eine tragen. Die Liste liefert nur die
  /// oeffentlichen Felder (id, method, amountCents, provider, tenderedCents,
  /// changeCents, refundOf, tipCents) -- Anbieter-Interna bleiben im Backend.
  final List<KeckPayment>? payments;

  /// Wurde der Beleg mit funktionierender Signatureinheit ausgestellt?
  final bool signatureOk;

  /// Positionen kurz (Name, Menge) — nur zur Anzeige in der Liste.
  final List<({String name, int quantity})> items;

  /// `null`, wenn die Liste den Stand nicht nennt (der Server laesst ihn in
  /// manchen Listen weg); das wird nie zu [CancellationState.none].
  final CancellationState? cancellationState;

  /// Fortlaufender Belegzaehler der Kasse; fehlt bei Alt-Belegen.
  final int? counter;

  final ReceiptOperator? operator;

  /// Nur am Storno-Beleg: das Original.
  final String? cancellationOfReceiptId;
  final String? cancellationReason;

  /// Nur am Nullbeleg: Anlass (`monthly`, `annual`, `outage_end`, `final`, …).
  final String? zeroKind;

  bool get isCancellation => receiptType == 'cancellation' || cancellationOfReceiptId != null;
  bool get isSale => receiptType == 'standard' && cancellationOfReceiptId == null;

  factory ReceiptSummary.fromJson(Map<String, dynamic> json) {
    final bediener = json['operator'];
    final bezug = json['cancellationOf'];
    return ReceiptSummary(
      receiptId: json['receiptId'] is String ? json['receiptId'] as String : '',
      receiptType: json['receiptType'] is String ? json['receiptType'] as String : '',
      timeStamp: json['timeStamp'] is String ? json['timeStamp'] as String : '',
      totalCents: _euroInCent(json['total']),
      paymentMethod: KeckPaymentMethod.values.firstWhere(
        (z) => z.name == json['paymentMethod'],
        orElse: () => KeckPaymentMethod.cash,
      ),
      // Das Backend meldet hier `signatureSuccess != false` — also true,
      // solange nichts Gegenteiliges vermerkt ist.
      signatureOk: json['signature_ok'] != false,
      items: [
        for (final p in (json['items'] as List?) ?? const [])
          if (p is Map)
            (
              name: p['name'] is String ? p['name'] as String : '',
              quantity: p['quantity'] is num ? (p['quantity'] as num).toInt() : 0,
            ),
      ],
      cancellationState: switch (json['cancellationStatus']) {
        null => null,
        'none' => CancellationState.none,
        'partial' => CancellationState.partial,
        'full' => CancellationState.full,
        _ => CancellationState.unknown,
      },
      counter: json['counter'] is num ? (json['counter'] as num).toInt() : null,
      operator: bediener is Map
          ? ReceiptOperator(
              uid: bediener['uid'] is String ? bediener['uid'] as String : null,
              name: bediener['name'] is String ? bediener['name'] as String : '',
            )
          : null,
      cancellationOfReceiptId: bezug is Map && bezug['receiptId'] is String ? bezug['receiptId'] as String : null,
      cancellationReason: json['cancellationReason'] is String ? json['cancellationReason'] as String : null,
      zeroKind: json['zeroKind'] is String ? json['zeroKind'] as String : null,
      payments: KeckPayment.listFromJson(json['payments']),
    );
  }
}

/// Ergebnis eines Stornos: der neue, signierte Storno-Beleg, der Bezug zum
/// Original und die verbliebenen Restmengen je Position.
class CancelReceiptResult {
  const CancelReceiptResult({
    required this.receipt,
    required this.originalReceiptId,
    required this.remaining,
    this.originalFullReceiptId,
    this.originalTimeStamp,
    this.issuedVouchers = const [],
    this.replayed = false,
    this.remainingCents,
  });

  final KasseneckReceipt receipt;

  /// Nur mit `refundAs: 'voucher'`: der ausgegebene Gutschein (Klartext-Code
  /// nur beim ersten Mal); sonst leer.
  final List<ReturnIssuedVoucher> issuedVouchers;

  /// Wiederholung mit demselben `idempotencyKey`: es entstand kein neuer Beleg.
  final bool replayed;
  final String originalReceiptId;
  final String? originalFullReceiptId;

  /// Zeitstempel des Originals (`cancellationOf.timeStamp`, Wiener Wanduhr);
  /// fehlt bei Altbelegen.
  final String? originalTimeStamp;

  /// Liest die Storno-Antwort `{receipt, cancellationOf, remaining}`. Wirft
  /// [KasseneckValidationError] (Antwortfehler), wenn Bezug oder Restmengen
  /// fehlen; die Aufrufer machen daraus `response_unreadable`.
  static CancelReceiptResult fromResponse(String name, Map<String, dynamic> data, KasseneckReceipt Function() receipt) {
    final bezug = CancellationOf.fromJson(data['cancellationOf']);
    if (bezug == null) {
      throw KasseneckValidationError(name, 'Antwort enthaelt keinen Bezug (data.cancellationOf fehlt)', 'response');
    }
    final rest = data['remaining'];
    if (rest is! List || rest.any((n) => n is! int)) {
      throw KasseneckValidationError(name, 'Antwort enthaelt keine Restmengen (data.remaining fehlt)', 'response');
    }
    final offen = data['remainingCents'];
    return CancelReceiptResult(
      receipt: receipt(),
      originalReceiptId: bezug.receiptId,
      originalFullReceiptId: bezug.fullReceiptId,
      originalTimeStamp: bezug.timeStamp,
      remaining: rest.cast<int>(),
      issuedVouchers: [
        for (final g in (data['issuedVouchers'] is List ? data['issuedVouchers'] as List : const <Object?>[]))
          ?ReturnIssuedVoucher.fromJson(g),
      ],
      replayed: data['replayed'] == true,
      remainingCents: offen is List && offen.every((n) => n is int) ? offen.cast<int>() : null,
    );
  }

  /// Was von jeder Position des Originals noch offen ist — daraus weiss die
  /// Kasse, ob ein weiteres Teilstorno noch moeglich ist.
  final List<int> remaining;

  /// Was ueber Betraege je Position noch erstattet werden kann, in Cent; nur,
  /// wenn am Original schon ein Betrag erstattet wurde, sonst `null`.
  final List<int>? remainingCents;
}

const int _anmerkungHoechstlaenge = 200;

/// Eine Kasse aus `listMyCashregisters` (Draht `/v3`). Zeitpunkte bleiben
/// Text (ISO, UTC); ein fehlender ist `null`, nie ein erfundenes Datum.
class CashregisterEntry {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {'id', 'label', 'description', 'create_time', 'signature_id', 'token', 'final_receipt_id', 'decommissioned', 'licenses', 'monthly_report_journal', 'onboarding', 'stockLocationId', 'autoLogout'};

  const CashregisterEntry({
    required this.id,
    required this.onboarding,
    this.label,
    this.description,
    this.createTime,
    this.signatureId,
    this.token,
    this.finalReceiptId,
    this.decommissioned = false,
    this.licenses,
    this.monthlyReportJournal = false,
    this.stockLocationId,
    this.autoLogout,
  });

  final String id;
  final String? label;
  final String? description;
  final String? createTime;
  final String? signatureId;

  /// Kassen-Token; für Kassen-Benutzer ist er bewusst `null`.
  final String? token;
  final String? finalReceiptId;

  /// Außer Betrieb genommen (Schlussbeleg); es entstehen keine Belege mehr.
  final bool decommissioned;
  final int? licenses;
  final bool monthlyReportJournal;
  final CashregisterOnboarding onboarding;

  /// Lager-Standort der Kasse; `null` = Standard-Standort des Betriebs (der
  /// Server laesst das Feld dann weg).
  final String? stockLocationId;

  /// Eigene Abmelde-Werte der Kasse; `null`, wenn die Kasse keine eigenen hat
  /// (der Server laesst das Feld dann weg, es gelten die Werte des Betriebs).
  final CashregisterAutoLogout? autoLogout;

  factory CashregisterEntry.fromJson(Map<String, dynamic> j) {
    String? text(Object? v) => v is String && v.isNotEmpty ? v : null;
    final ob = j['onboarding'];
    final o = ob is Map ? ob : const {};
    return CashregisterEntry(
      id: text(j['id']) ?? '',
      label: text(j['label']),
      description: text(j['description']),
      createTime: text(j['create_time']),
      signatureId: text(j['signature_id']),
      token: text(j['token']),
      finalReceiptId: text(j['final_receipt_id']),
      decommissioned: j['decommissioned'] == true,
      licenses: j['licenses'] is num ? (j['licenses'] as num).toInt() : null,
      monthlyReportJournal: j['monthly_report_journal'] == true,
      stockLocationId: text(j['stockLocationId']),
      autoLogout: CashregisterAutoLogout.fromJson(j['autoLogout']),
      onboarding: CashregisterOnboarding(
        cashboxRegistered: o['cashbox_registered'] == true,
        startReceiptCreated: o['start_receipt_created'] == true,
        startReceiptTransmitted: o['start_receipt_transmitted'] == true,
        cashboxRegisteredAt: text(o['cashbox_registered_at']),
        startReceiptCreatedAt: text(o['start_receipt_created_at']),
        startReceiptTransmittedAt: text(o['start_receipt_transmitted_at']),
      ),
    );
  }
}

/// Automatisches Abmelden an der Kasse (`autoLogout` in `listMyCashregisters`).
/// Beide Werte sind einzeln optional: der Server sendet nur, was die Kasse selbst
/// gesetzt hat.
class CashregisterAutoLogout {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {'autoLogoutMinutes', 'logoutAfterSale'};

  /// Erlaubte Minutenwerte; `0` = aus.
  static const List<int> allowedMinutes = [0, 1, 5, 15, 30];

  const CashregisterAutoLogout({this.autoLogoutMinutes, this.logoutAfterSale});

  /// Abmeldung nach Leerlauf in Minuten (0, 1, 5, 15 oder 30); `null`, wenn die
  /// Kasse keinen eigenen Wert hat.
  final int? autoLogoutMinutes;

  /// Nach jedem Verkauf abmelden; `null`, wenn die Kasse keinen eigenen Wert hat.
  final bool? logoutAfterSale;

  /// `null`, wenn die Antwort nichts Lesbares enthaelt. Eine Minutenzahl ausser
  /// [allowedMinutes] wird verworfen statt durchgereicht.
  static CashregisterAutoLogout? fromJson(Object? json) {
    if (json is! Map) return null;
    final m = json['autoLogoutMinutes'];
    final minuten = m is num && allowedMinutes.contains(m.toInt()) ? m.toInt() : null;
    final b = json['logoutAfterSale'];
    final nachVerkauf = b is bool ? b : null;
    if (minuten == null && nachVerkauf == null) return null;
    return CashregisterAutoLogout(autoLogoutMinutes: minuten, logoutAfterSale: nachVerkauf);
  }
}

/// Stand der Inbetriebnahme (RKSV): bei FinanzOnline registriert, Startbeleg
/// erzeugt und übermittelt.
class CashregisterOnboarding {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {'cashbox_registered', 'start_receipt_created', 'start_receipt_transmitted', 'cashbox_registered_at', 'start_receipt_created_at', 'start_receipt_transmitted_at'};

  const CashregisterOnboarding({
    required this.cashboxRegistered,
    required this.startReceiptCreated,
    required this.startReceiptTransmitted,
    this.cashboxRegisteredAt,
    this.startReceiptCreatedAt,
    this.startReceiptTransmittedAt,
  });

  final bool cashboxRegistered;
  final bool startReceiptCreated;
  final bool startReceiptTransmitted;
  final String? cashboxRegisteredAt;
  final String? startReceiptCreatedAt;
  final String? startReceiptTransmittedAt;
}

class RegisterReceiptClient {
  /// [testEnvironment]: das Gerät hängt an einer Test-Umgebung
  /// ([PairedRegisterDevice.testEnvironment] bzw. die Benutzerliste). Dann
  /// trägt jeder Storno-Beleg TESTKASSE, auch ohne das Original.
  RegisterReceiptClient(this.transport, {Duration? signingTimeout, this.testEnvironment = false})
      : signingTimeout = signingTimeout ?? const Duration(seconds: 90);

  final RegisterTransport transport;

  /// Siehe Konstruktor.
  final bool testEnvironment;

  /// Der Abschluss darf laenger warten als eine Belegliste: die Signatureinheit
  /// braucht ihre Zeit, und ein Abbruch beendet nur das Warten der Kasse, nicht
  /// die Arbeit des Servers.
  final Duration signingTimeout;

  /// Normalbeleg (Verkauf): der signierte Beleg samt Belegkopf.
  ///
  /// [drawerId]: Lade, in deren Kassenstand der Beleg zaehlt (Schichtbetrieb,
  /// Geraete-Einstellung `drawerId`). Ohne Angabe gilt die Lade des Geraets
  /// bzw. die Hauptlade der Kasse. Leer oder nur Leerraum wirft vor dem Senden.
  ///
  /// Unter `/v3` gehen die Zahlungen **immer** als [payments] hinaus (siehe
  /// [KeckPaymentInput]: Karte mit Anbieter und Kennung, Bar mit
  /// `tenderedCents`), nie die Einzelfelder `paymentMethod`,
  /// `creditCardProvider`, `cardPaymentId`, `cardPaymentData` aus 0.x; `mixed`
  /// wird nie gesendet. Den Zahlbetrag rechnet der Server; weicht die Summe
  /// ab, kommt `payments_sum_mismatch` mit `expectedCents`
  /// ([paymentsExpectedCents]), und es wurde nichts signiert.
  ///
  /// [tipKeptByEmployee]: Bar-Trinkgeld „gleich behalten“ -- die
  /// Mitarbeiterin steckt das Trinkgeld beim Verkauf gleich ein. Der Beleg
  /// bleibt, wie er ist; im Kassenstand zaehlt der Betrag nicht ins Bar-Soll
  /// und gilt sofort als „genommen“. Nur mit Trinkgeld; dann geht
  /// `tip: {cents, keptByEmployee: true}` hinaus, sonst bleibt die Nutzlast
  /// Byte fuer Byte wie bisher. Der Server nimmt es nur bei Mitarbeiter-
  /// Trinkgeld, bar und sofort erhalten. Vorbelegung: [posTipKeptByDefault].
  ///
  /// [vouchers]: Gutscheine des Belegs (Altform oder neue Form: Mehrzweck,
  /// Einzweck, Leistung, Aktion, Auszahlung). Gepruefte Wuensche gehen roh
  /// hinaus ([KeckVoucher.toPayload]); was der Server abwiese
  /// (Serverfelder, Gutscheinzeilen in [items], Verkauf und Einloesung
  /// zusammen, Grenzen), wirft vor dem Senden. Ein Gutscheinverkauf und eine
  /// Auszahlung brauchen keine Positionen; ein Beleg nur aus Auszahlungen
  /// nimmt genau eine negative Barzahlung. Den Zahlbetrag rechnet
  /// `receiptDueCents` mit den Pruefungen aus [checkVoucher].
  ///
  /// [idempotencyKey]: wie bei `KasseneckApi.sellReceipt` – je Kasse liefert
  /// dieselbe Anfrage mit demselben Schluessel den schon signierten Beleg
  /// zurueck ([KasseneckReceipt.replayed]), ein anderer Inhalt endet mit
  /// `idempotency_conflict`. Nach einem unklaren Ausgang darf der Verkauf mit
  /// **demselben** Schluessel unveraendert erneut hinaus; dieser Aufruf selbst
  /// wiederholt nie. Eine stabile Kennung des Vorgangs nehmen (Bestellnummer,
  /// Nummer des Ersatzbelegs). Text mit 1 bis 120 Zeichen, unveraendert
  /// gesendet; leer, nur Leerraum oder laenger wirft vor dem Senden.
  ///
  /// [autoDeposits]: Pfand & Leergut -- der Server setzt die Pfandzeilen aus den
  /// Artikeln selbst und rechnet den Betrag. Die Kasse mit Pfand sendet `true`.
  /// Ohne Angabe oder mit `false` leitet der Server nichts ab; nur ausdrueckliche
  /// Pfandzeilen werden geprueft. [onPremises]: vor Ort
  /// verzehrt (`true`) oder mitgenommen (`false`); ohne Angabe gilt die Vorgabe
  /// der Kasse. Eine Zeile `deposit` mit `articleId` wirft vor dem Senden
  /// (`invalid_deposit`): Pfandzeilen setzt der Server aus dem Artikel.
  ///
  /// [customerId]: der gewaehlte Kunde ([searchMyCustomers]); der Server friert
  /// ihn am Beleg ein ([KasseneckReceipt.customer]) und druckt, was die Rechnung
  /// braucht. Nie zusammen mit [customerLines]. Gibt es ihn nicht mehr:
  /// `customer_not_found`, keine Belegnummer verbraucht. [printCustomer]: steht er
  /// auf dem Beleg? Ohne Angabe die am Kunden gemerkte Wahl.
  Future<KasseneckReceipt> sell({
    required List<KasseneckItem> items,
    required List<KeckPaymentInput> payments,
    int? tipCents,
    bool tipKeptByEmployee = false,
    List<String>? customerLines,
    List<String>? legalNotices,
    String? drawerId,
    List<KeckVoucher>? vouchers,
    ManualReceipt? manualReceipt,
    String? idempotencyKey,
    bool? autoDeposits,
    bool? onPremises,
    String? customerId,
    bool? printCustomer,
  }) async {
    const name = Aufrufe.createReceipt;
    final gutscheine = vouchers ?? const <KeckVoucher>[];
    final zeilenFehler = voucherItemError(items);
    if (zeilenFehler != null) throw KasseneckValidationError(name, zeilenFehler, 'request');
    final pfandFehler = depositItemError(items);
    if (pfandFehler != null) throw KasseneckValidationError(name, pfandFehler, 'request');
    final auslandFehler = auslandszeilenFehler(items);
    if (auslandFehler != null) throw KasseneckValidationError(name, auslandFehler, 'request');
    if (items.isEmpty && !vouchersWithoutItems(gutscheine)) {
      // Ein leerer Verkauf ist kein Verkauf, und der Fehler soll fallen,
      // bevor irgendetwas in die Signaturkette geraet.
      throw const KasseneckValidationError(name, 'Positionen fehlen', 'request');
    }
    if (items.any((p) => !p.isValid)) {
      throw const KasseneckValidationError(name, 'Ungueltige Position uebergeben', 'request');
    }
    if (tipCents != null && tipCents < 0) {
      throw const KasseneckValidationError(name, 'Trinkgeld muss >= 0 sein', 'request');
    }
    final mitTrinkgeld = tipCents != null && tipCents > 0;
    if (mitTrinkgeld && items.isEmpty) {
      throw const KasseneckValidationError(name, 'Trinkgeld: Beleg braucht mindestens eine Position', 'request');
    }
    if (gutscheine.isNotEmpty) {
      final gutscheinFehler = voucherWishError(gutscheine, items, training: false);
      if (gutscheinFehler != null) throw KasseneckValidationError(name, gutscheinFehler, 'request');
    }
    final leergut = depositPayoutCents(items, payments);
    final fehler = paymentsError(payments,
        cancellation: false,
        payout: isPayoutOnly(gutscheine, items, withTip: mitTrinkgeld) || leergut != null,
        depositReturnCents: leergut);
    if (fehler != null) throw KasseneckValidationError(name, fehler, 'request');
    if (drawerId != null) _ladeKennung(name, drawerId);
    final schluesselFehler = idempotencyKey == null ? null : belegSchluesselFehler(idempotencyKey);
    if (schluesselFehler != null) throw KasseneckValidationError(name, schluesselFehler, 'request');
    final kundenFehler = kundeAmVerkaufFehler(
        customerId: customerId, printCustomer: printCustomer, mitZeilen: customerLines != null && customerLines.isNotEmpty);
    if (kundenFehler != null) throw KasseneckValidationError(name, kundenFehler, 'request');

    // Ein Servertext, der einen Code wiederholt, wird geschwaerzt (wie bei checkVoucher).
    final geheim = voucherSecrets(gutscheine);
    final Map<String, dynamic> daten;
    try {
      daten = await _signiertRufen(
        name,
        params: {
          'receiptType': 'standard',
          'items': items.map((p) => p.toJson()).toList(),
          if (gutscheine.isNotEmpty) 'vouchers': [for (final v in gutscheine) v.toPayload()],
          'payments': [for (final z in payments) z.toJson()],
          if (tipCents != null && tipCents > 0) 'tip': tipKeptByEmployee ? {'cents': tipCents, 'keptByEmployee': true} : tipCents,
          if (customerLines != null && customerLines.isNotEmpty) 'customerDetails': customerLines.join('\n'),
          'customerId': ?customerId,
          'printCustomer': ?printCustomer,
          if (legalNotices != null && legalNotices.isNotEmpty) 'legalMessage': legalNotices.join('\n'),
          'drawerId': ?drawerId,
          'manualReceipt': ?manualReceipt?.toJson(),
          'idempotencyKey': ?idempotencyKey,
          'autoDeposits': ?autoDeposits,
          'onPremises': ?onPremises,
        },
      );
    } on KasseneckApiError catch (fehler) {
      throw redactVoucherCodes(fehler, geheim);
    }
    // Ab hier ist der Beleg signiert: wer ihn nicht lesen kann, bekommt
    // `response_unreadable` (Ausgang unklar) mit der Kennung, nie einen
    // gewoehnlichen Fehler, der zum zweiten Verkauf einluede.
    return readSignedResponse(name, () => _belegAus(daten, name), receiptId: () => _kennungAus(daten));
  }

  /// Belege dieser Kasse — Zusammenfassungen, neueste zuerst (Serverordnung).
  ///
  /// [from] und [to] sind Wiener Kalendertage (`YYYY-MM-DD`); der Server
  /// deckelt das Fenster auf 90 Tage und die Anzahl auf 200.
  Future<List<ReceiptSummary>> list({String? from, String? to, int? limit}) async {
    const name = Aufrufe.listMyReceipts;
    for (final (feld, wert) in [('von', from), ('bis', to)]) {
      if (wert != null && !RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(wert)) {
        throw KasseneckValidationError(name, '$feld muss mit YYYY-MM-DD beginnen', 'request');
      }
    }
    if (limit != null && limit < 1) {
      throw const KasseneckValidationError(name, 'hoechstens muss eine ganze Zahl ab 1 sein', 'request');
    }

    final daten = await transport.call(
      name,
      params: {
        'cashregisterId': transport.cashregisterId,
        'from': from,
        'to': to,
        'limit': limit,
      },
    );
    final liste = daten['receipts'];
    if (liste is! List) {
      // Keine Liste ist etwas anderes als eine leere Liste: „heute nichts
      // verkauft" darf nicht aussehen wie „Antwort kaputt".
      throw const KasseneckValidationError(name, 'Antwort enthaelt keine Belegliste (data.receipts fehlt)', 'response');
    }
    return [
      for (final eintrag in liste)
        if (eintrag is Map) ReceiptSummary.fromJson(Map<String, dynamic>.from(eintrag)),
    ];
  }

  /// Einen Beleg vollstaendig holen — samt Belegkopf, fuer Nachdruck und Storno.
  Future<KasseneckReceipt> get(String receiptId) async {
    const name = Aufrufe.getReceipt;
    if (receiptId.trim().isEmpty) {
      throw const KasseneckValidationError(name, 'receiptId fehlt', 'request');
    }
    return _belegAus(await transport.call(name, params: {'receiptId': receiptId}), name);
  }

  /// Storno-Beleg zu einem bestehenden Beleg — voll oder in Teilen.
  ///
  /// Ohne [items] ist es ein Vollstorno. Eine **leere** Positionsliste ist
  /// dagegen ein Fehler: sonst wuerde aus einem missglueckten Teilstorno still
  /// ein Vollstorno.
  ///
  /// Die Restmengen und die Reichweite des Rechts haelt der Server; die Kasse
  /// bietet nur an, was sie fuer moeglich haelt.
  ///
  /// [reason] ist ein Code aus `cancellationReasons` (`input_error` …, wie unter
  /// `/v3`); ein unbekannter wirft, bevor etwas hinausgeht.
  ///
  /// [payments] sind die Rueckzahlungen je Zahlung (Betraege negativ,
  /// `refundOf` = `id` der Originalzahlung). Ohne Angabe spiegelt der Server
  /// die Restbetraege jeder Originalzahlung; ein Teilstorno eines Belegs mit
  /// mehreren Zahlungen braucht sie (`cancellation_payments_required`). Eine
  /// Einzel-Zahlungsart am Storno gibt es unter `/v3` nicht mehr.
  ///
  /// **Karten-Storno:** `provider`, `providerPaymentId` und `providerData` der
  /// Zahlung beschreiben die ERSTATTUNG am Terminal. Eine Karten-Rueckbuchung
  /// ueber einen Anbieter braucht einen Bezug: ihre eigene `providerPaymentId`
  /// oder, mit [original], die Kennung der erstatteten Kartenzahlung dort
  /// (`cardRefundReference`). Fehlt beides, wirft der Aufruf vor dem Senden.
  ///
  /// [returnDisposition] sagt, wohin die Ware der stornierten Artikelzeilen
  /// geht (Lager): `restock`, `defective` oder `disposed` aus
  /// `returnDispositions`, fuer alle Positionen. [itemReturnDispositions]
  /// waehlt je Position abweichend (Schluessel = Index im Original, wie in
  /// [items]; nur fuer Positionen in [items]). Fehlt beides, bucht der Server
  /// `restock`; Zeilen ohne `articleId` bucht er nie. Ein unbekannter Wert
  /// wirft, bevor etwas hinausgeht. Ohne Wahl ist die Nutzlast dieselbe wie
  /// vor 10.2.
  ///
  /// [drawerId]: Lade, in deren Kassenstand der Storno zaehlt; wie bei [sell].
  ///
  /// [refundTip] ist die Antwort auf „Trinkgeld auch zurueckgeben?"
  /// (Schichten-Spec, Nachtrag 5): `false` ohne das Mitarbeiter-Trinkgeld
  /// (ohne [items] = alle Restmengen ausser dem Trinkgeld), `true` mit [items]
  /// nimmt das offene Trinkgeld dazu; fehlt = wie bisher. [tipRefundSource]
  /// (`drawer` | `employee`, aus `tipRefundSources`) nur bei Barrueckgabe
  /// (`asksTipRefundSource`), nie zusammen mit `refundTip: false`; `refundTip:
  /// true` ohne Quelle heisst bei Barrueckgabe: aus der Lade. Die Positionen
  /// dazu rechnet `cancellationItemsForTip`. An einem Beleg mit Wertgutschein
  /// gibt es `false` nicht (`tip_keep_not_possible_with_voucher`,
  /// `asksRefundTip`).
  ///
  /// **Teilerstattung:** [itemAmountsCents] gibt je Position (Schluessel =
  /// Index im Original) einen freien Betrag in Cent zurueck statt einer Menge;
  /// Mengen in [items] gehen daneben, nur nie an derselben Position. Braucht
  /// [idempotencyKey]. Was danach offen ist, steht in
  /// `CancelReceiptResult.remainingCents`.
  ///
  /// **Rabatt:** mit [prorateDiscount] `true` gehen die Rabattzeilen anteilig
  /// mit der stornierten Ware zurueck (3 x 10,00 mit 6,00 Rabatt: ein Stueck
  /// bringt 8,00). Wer [payments] selbst nennt, rechnet den Anteil mit
  /// `proratedDiscountCents`. Ohne das Feld gilt genau, was in [items] steht;
  /// ginge damit mehr zurueck als bezahlt, lehnt der Server ab
  /// (`cancellation_refund_exceeds_payment`).
  ///
  /// [manualReceipt]: Storno, der waehrend eines Ausfalls auf Papier
  /// geschrieben wurde. Der Zettel des Stornos mit eigener Nummer, immer
  /// einzeln (ohne `numberTo` und `count`), nicht zusammen mit [refundAs];
  /// zuerst den Verkauf nacherfassen, dann seinen Storno.
  Future<CancelReceiptResult> cancelReceipt({
    required String originalReceiptId,
    required String reason,
    List<CancellationItem>? items,
    String? returnDisposition,
    Map<int, String>? itemReturnDispositions,
    String? note,
    List<KeckPaymentInput>? payments,
    KasseneckReceipt? original,
    String? drawerId,
    bool? refundTip,
    String? tipRefundSource,
    String? refundAs,
    String? idempotencyKey,
    Map<int, int>? itemAmountsCents,
    bool? prorateDiscount,
    ManualReceipt? manualReceipt,
  }) async {
    const name = Aufrufe.cancelReceipt;
    // Rueckgabe als Gutschein (npm 1.25.0): nur `voucher`, nie mit payments, immer mit Schluessel.
    refundAsPruefen(name, refundAs: refundAs, idempotencyKey: idempotencyKey, mitZahlungen: payments != null, mitBetrag: itemAmountsCents != null);
    if (originalReceiptId.trim().isEmpty) {
      throw const KasseneckValidationError(name, 'originalReceiptId fehlt', 'request');
    }
    if (!cancellationReasons.containsKey(reason)) {
      throw const KasseneckValidationError(name, 'Storno-Grund fehlt oder ist unbekannt', 'request');
    }
    final nutzlast = cancellationPayload(
      name,
      items: items,
      returnDisposition: returnDisposition,
      itemReturnDispositions: itemReturnDispositions,
      itemAmountsCents: itemAmountsCents,
    );
    if (note != null && note.length > _anmerkungHoechstlaenge) {
      throw const KasseneckValidationError(name, 'Anmerkung ist zu lang', 'request');
    }
    if (payments != null) {
      final fehler = paymentsError(payments, cancellation: true, payoutCancellation: isPayoutCancellation(payments, original));
      if (fehler != null) throw KasseneckValidationError(name, fehler, 'request');
    }
    if (original != null && original.receiptId != originalReceiptId) {
      throw KasseneckValidationError(
          name, 'original (${original.receiptId}) ist nicht der Beleg originalReceiptId ($originalReceiptId)', 'request');
    }
    if (payments != null) assertCardRefunds(payments, original);
    if (drawerId != null) _ladeKennung(name, drawerId);
    final trinkgeld = tipChoicePayload(name, refundTip: refundTip, tipRefundSource: tipRefundSource);

    final daten = await _signiertRufen(
      name,
      params: {
        'originalReceiptId': originalReceiptId,
        'reason': reason,
        'items': ?nutzlast.items,
        'returnDisposition': ?nutzlast.returnDisposition,
        if (note != null && note.isNotEmpty) 'note': note,
        if (payments != null) 'payments': [for (final z in payments) z.toJson()],
        'drawerId': ?drawerId,
        ...trinkgeld,
        'prorateDiscount': ?prorateDiscount,
        'refundAs': ?refundAs,
        'idempotencyKey': ?idempotencyKey,
        'manualReceipt': ?manualReceipt?.toJson(),
      },
    );

    // Ab hier ist der Storno-Beleg ausgestellt und signiert. Scheitert das
    // Lesen, kommt `response_unreadable` (Ausgang unklar) mit der Kennung,
    // sofern die Antwort sie mitbrachte: ohne sie ist der gesetzlich
    // vorgeschriebene Storno-Beleg da, aber fuer die Kasse unerreichbar, und
    // ein zweiter Storno waere eine zweite Ruecknahme.
    final CancelReceiptResult ergebnis = readSignedResponse(
      name,
      () => CancelReceiptResult.fromResponse(name, daten, () => _belegAus(daten, name)),
      receiptId: () => _kennungAus(daten),
    );
    // Die Storno-Antwort trägt weder Layout noch Testkennzeichen. Damit der
    // Storno einer Testkasse nie wie ein gültiger Beleg gedruckt wird, gelten
    // die Kennzeichen des Originals, und eine Test-Umgebung steht für
    // TESTKASSE (wie `KasseneckApi.cancelReceipt` mit `kr_test_`).
    final beleg = ergebnis.receipt;
    if (original?.testCashregister == true || testEnvironment) beleg.testCashregister = true;
    if (original?.testSignature == true && !beleg.testCashregister) beleg.testSignature = true;
    return ergebnis;
  }

  /// Verschlüsselte Volltext-Belegnummer (`generateFullReceiptId`): der
  /// Bezeichner, unter dem der Beleg öffentlich abrufbar ist.
  Future<String> fullReceiptId(String receiptId) async {
    const name = Aufrufe.generateFullReceiptId;
    if (receiptId.trim().isEmpty) {
      throw const KasseneckValidationError(name, 'receiptId fehlt', 'request');
    }
    final daten = await transport.call(name, params: {'receiptId': receiptId});
    final id = daten['fullReceiptId'];
    if (id is! String || id.isEmpty) {
      throw const KasseneckValidationError(name, 'Antwort enthaelt keine fullReceiptId', 'response');
    }
    return id;
  }

  /// Die Kassen, die dem angemeldeten Benutzer offenstehen
  /// (`listMyCashregisters`); für einen Kassen-Benutzer genau die ihm
  /// zugewiesenen.
  Future<List<CashregisterEntry>> cashregisters() async =>
      _liste(Aufrufe.listMyCashregisters, 'cashregisters', CashregisterEntry.fromJson);

  /// Einen bereits ausgestellten Beleg als **Link auf die oeffentliche
  /// Belegseite** an [to] schicken (`sendReceiptEmail`).
  ///
  /// Der Beleg bleibt dabei byteidentisch: das Backend schreibt den Versand in
  /// die Unter-Sammlung `receipts/{id}/mails`, nie an den Beleg selbst (DEP,
  /// BAO §131). Welcher Beleg gemeint ist, sagt [fullReceiptId]; welche Kasse,
  /// entscheidet die **angemeldete** Sitzung — ein Beleg einer anderen Kasse
  /// kommt als `receipt_not_found` zurueck, genau wie ein Beleg, den es
  /// nicht gibt.
  ///
  /// [language] nimmt das Backend heute entgegen, ohne es auszuwerten (es gibt
  /// eine Fassung, Deutsch). Es steht im Vertrag, damit eine zweite Sprache
  /// spaeter kein neuer Aufruf wird.
  ///
  /// **Die Adresse wird hier nicht auf Form geprueft.** Es gibt genau eine
  /// Adresspruefung, und die steht im Backend; eine zweite, anders strenge
  /// wiese Adressen ab, die dort durchgehen — und mit einem Fehlertyp, an dem
  /// die Kasse nicht entscheiden kann. Abgewiesen wird hier nur die **leere**
  /// Angabe, die gar keine Adresse ist.
  ///
  /// Fachliche Ablehnungen kommen als [KasseneckApiError] mit einem Code aus
  /// [receiptEmailErrorCodes] – daran entscheiden, nie am Text.
  Future<SendReceiptEmailResult> sendReceiptEmail({
    required String fullReceiptId,
    required String to,
    String? language,
  }) async {
    const name = Aufrufe.sendReceiptEmail;
    final beleg = fullReceiptId.trim();
    final adresse = to.trim();
    if (beleg.isEmpty) {
      throw const KasseneckValidationError(name, 'fullReceiptId fehlt', 'request');
    }
    if (adresse.isEmpty) {
      throw const KasseneckValidationError(name, 'to fehlt', 'request');
    }
    final gewuenschteSprache = language?.trim() ?? '';

    // Die Kasse steht im Transport (er legt `cashregisterId` zu jeder Nutzlast)
    // — hier nicht ein zweites Mal, sonst gaebe es zwei Angaben, die sich
    // widersprechen koennten.
    final daten = await transport.call(
      name,
      params: {
        'fullReceiptId': beleg,
        'to': adresse,
        if (gewuenschteSprache.isNotEmpty) 'language': gewuenschteSprache,
      },
    );

    return SendReceiptEmailResult.fromResponse(daten, sentTo: adresse);
  }

  /// Drucke und das Teilen eines Belegs an das Protokoll „Ausgaben“ melden
  /// (`logReceiptOutputs`, nur ueber den Kassenweg). Registrierkassen-Erlass
  /// BMF-AV Nr. 2/2026, Abschnitt 4.2: die Belegerteilung ist zu
  /// dokumentieren. Der Beleg selbst bleibt unberuehrt; das Protokoll steht
  /// nie im DEP. Die Kasse steht im Transport (wie bei [sendReceiptEmail]).
  ///
  /// **Ein Eintrag scheitert nie die anderen.** Der Server nimmt jeden Eintrag
  /// einzeln an oder lehnt ihn mit Code ab ([LogReceiptOutputsResult.rejected],
  /// Codes [receiptOutputEntryErrorCodes]); nach einer Erfolgsantwort ist jeder
  /// gesendete Eintrag erledigt. Die Kasse puffert die Eintraege (offline,
  /// Neustart; [ReceiptOutputEntry.toJson]/[ReceiptOutputEntry.fromJson]) und
  /// sendet sie spaeter; der Puffer blockiert nie Druck oder Teilen.
  ///
  /// **Wiederholen ist gefahrlos:** jeder Eintrag traegt seinen Schluessel. Bei
  /// unklarem Ausgang (`isOutcomeUnknown`) dieselben Eintraege mit denselben
  /// Schluesseln noch einmal senden.
  ///
  /// Vor dem Senden abgewiesen ([KasseneckValidationError], `kind: request`):
  /// keine oder mehr als 50 Eintraege, ein fehlender Beleg, ein Schluessel
  /// ausserhalb der Regel des Servers (8-64 Zeichen `[A-Za-z0-9_-]`), eine Art
  /// oder ein Ergebnis ausserhalb des Katalogs, eine Zeit, die weder ganze
  /// Millisekunden noch ISO 8601 mit Zone ist. Fehler der ganzen Anfrage:
  /// [receiptOutputErrorCodes].
  Future<LogReceiptOutputsResult> logReceiptOutputs({required List<ReceiptOutputEntry> entries}) async {
    const name = Aufrufe.logReceiptOutputs;
    final nutzlast = ausgabenNutzlast(name, entries);
    return ausgabenGemeldet(name, await transport.call(name, params: {'entries': nutzlast}));
  }

  /// Meldet den Stand von Kasseneck Connect an diesem Kassengeraet
  /// (`reportConnectState`, nur Kassenweg; Zwilling von npm 1.24.0). Keine
  /// Antwort; die Form prueft das Paket vor dem Senden, was der Server nicht
  /// annimmt, lehnt er mit `invalid_connect_report` ab. Nach einer Frist ist
  /// der Ausgang unklar (`unknownOutcomeCalls`); eine zweite Meldung schadet nie.
  Future<void> reportConnectState(ConnectStateReport report) async {
    const name = Aufrufe.reportConnectState;
    await transport.call(name, params: connectStateNutzlast(name, report));
  }

  /// Lernt einen Leergut-Code (`learnMyLeergutCode`, nur Kassenweg, Recht
  /// `depositReturn`): [code] ordnet eine GTIN einer aktiven Pfandart zu. Die Form
  /// wird vor dem Senden geprueft; was der Server nicht annimmt, lehnt er mit
  /// `invalid_deposit` oder `deposit_type_not_found` ab. Nach einer Frist ist der
  /// Ausgang unklar (`unknownOutcomeCalls`); ein zweites Lernen schadet nie.
  /// Zwilling von `learnReturnCode` im npm-Paket.
  Future<ReturnCode> learnReturnCode(ReturnCode code) async {
    const name = Aufrufe.learnMyLeergutCode;
    final antwort = await transport.call(name, params: returnCodeNutzlast(name, code));
    return ReturnCode.fromJson(antwort) ?? code;
  }

  /// Die gelernten Leergut-Codes (`listMyLeergutCodes`, nur Kassenweg): nur
  /// aktive Pfandarten, nach GTIN sortiert; Unlesbares faellt weg. Zwilling von
  /// `listReturnCodes` im npm-Paket.
  Future<List<ReturnCode>> listReturnCodes() async {
    final daten = await transport.call(Aufrufe.listMyLeergutCodes);
    final liste = daten['codes'];
    return liste is List ? [for (final e in liste) ?ReturnCode.fromJson(e)] : const [];
  }

  /// Artikelgruppen (Kategorien der Kachel-Kasse).
  Future<List<ArticleGroup>> articleGroups() async =>
      _liste(Aufrufe.listMyArticleGroups, 'groups', ArticleGroup.fromJson);

  /// Artikel in der Form, die die Kacheln brauchen.
  Future<List<PosArticle>> articles() async => _liste(Aufrufe.listMyArticles, 'articles', PosArticle.fromJson);

  /// Personen, denen sich Trinkgeld zuweisen laesst. Dieselbe Menge, die der
  /// Verkauf akzeptiert; ohne das Recht `tipAssign` steht nur der Angemeldete
  /// darin.
  Future<List<KeckTipPerson>> tipRecipients() async =>
      _liste(Aufrufe.listMyTipRecipients, 'recipients', KeckTipPerson.fromJson);

  /// Standorte des Betriebs (`listMyStockLocations`), samt aufgeloester
  /// (`active: false`) und dem Hauptstandort. Recht `stockView`.
  ///
  /// Eine Antwort, die sich nicht lesen laesst, endet mit
  /// [KasseneckValidationError] (`kind: response`): die Kasse zeigt dann kein
  /// Lager an und verkauft weiter.
  Future<List<StockLocation>> stockLocations() async {
    const name = Aufrufe.listMyStockLocations;
    final daten = await transport.call(name);
    return lagerListe(daten, 'locations', name, (e, i) => lagerStandortLesen(name, e, i));
  }

  /// Bestand je Artikel und Standort (`listMyStock`), Mengen in Tausendstel
  /// der Basiseinheit. Recht `stockView`; [StockList.values] nur mit
  /// `stockCosts`, sonst `null`.
  ///
  /// Ein leerer Filter gilt wie keiner; [belowMinimum] geht nur als `true`
  /// hinaus (`false` filtert am Server nicht). Eine fehlende oder gebrochene
  /// Menge wird nie zu 0, sondern endet mit [KasseneckValidationError]
  /// (`kind: response`) – „Lager voruebergehend nicht verfuegbar“, der Verkauf
  /// laeuft weiter.
  Future<StockList> stock({String? locationId, String? articleId, bool? belowMinimum}) async {
    const name = Aufrufe.listMyStock;
    final daten = await transport.call(name, params: {
      if (locationId != null && locationId.isNotEmpty) 'locationId': locationId,
      if (articleId != null && articleId.isNotEmpty) 'articleId': articleId,
      if (belowMinimum == true) 'belowMinimum': true,
    });
    return lagerBestandslisteLesen(name, daten);
  }

  /// Standort der Kasse setzen (`setMyCashregisterStockLocation`) – von dort
  /// bucht der Server Verkauf und Storno ab. Recht `stockLocation`.
  ///
  /// `stockLocationId: null` setzt auf den Standard-Standort des Betriebs
  /// zurueck (am Draht der leere Text). Nur Leerraum wuerde der Server kuerzen
  /// und damit still zuruecksetzen; das ist kein Standort, sondern ein Fehler
  /// vor dem Senden. Ohne [cashregisterId] gilt die Kasse der Anmeldung.
  ///
  /// Fehler am Code: `location_not_found`, `location_inactive`,
  /// `cashregister_not_found`, `cashregister_not_assigned`, `not_permitted`,
  /// `module_inactive`. Der Aufruf setzt einen Zustand und ist darum folgenlos
  /// wiederholbar.
  Future<CashregisterStockLocation> setStockLocation({
    required String? stockLocationId,
    String? cashregisterId,
  }) async {
    const name = Aufrufe.setMyCashregisterStockLocation;
    final ziel = stockLocationId;
    if (ziel != null && ziel.isNotEmpty && ziel.trim().isEmpty) {
      throw const KasseneckValidationError(
          name, 'stockLocationId ist nur Leerraum (Kennung angeben, oder null zum Zuruecksetzen)', 'request');
    }
    if (cashregisterId != null && cashregisterId.trim().isEmpty) {
      throw const KasseneckValidationError(name, 'cashregisterId ist leer', 'request');
    }
    // Die Kasse der Anmeldung legt der Transport bei; eine ausdrueckliche
    // ersetzt sie (Parameter gehen nach der Grundnutzlast hinein).
    final daten = await transport.call(name, params: {
      'stockLocationId': ziel ?? '',
      'cashregisterId': ?cashregisterId,
    });
    return lagerKassenStandortLesen(name, daten);
  }

  // ---- Gutscheine der neuen Form (seit 11.3) ---------------------------------

  /// Gutschein am Code pruefen (`checkVoucher`, Recht `voucherRedeem`); siehe
  /// die gleichnamige Funktion. Der Code geht nur in Normalform hinaus und
  /// steht in keinem Fehlertext.
  Future<VoucherCheck> checkVoucher(String code) => gutschein.checkVoucher(transport, code);

  /// Etikett noch einmal drucken (`reprintVoucherLabel`, Recht
  /// `voucherManage`): liefert den Klartext-Code nur fuer den Druck.
  Future<String> reprintVoucherLabel(String id) => gutschein.reprintVoucherLabel(transport, id);

  // ---- Pruefung: Nullbeleg und Kasseninfo (seit 11.15) --------------------
  //
  // Bei einer Nachschau erstellt die Kasse einen Nullbeleg und zeigt bzw.
  // druckt die Kasseninfo fuer den Pruefer. Beides darf jeder Kassen-Benutzer,
  // ein Kassier reicht (der Chef ist oft nicht da); das DEP bleibt beim Chef.

  /// Nullbeleg (`createReceipt` mit `receiptType: zero`): ein signierter
  /// Beleg ohne Positionen und ohne Zahlung, etwa fuer den Pruefer bei einer
  /// Nachschau. Dieselbe Anfrage wie `KasseneckApi.zeroReceipt`, hier ueber
  /// den Kassenweg mit der Kassen-Anmeldung; der Server verlangt das Recht
  /// `sell` (oder `layout`), sonst `not_permitted`.
  ///
  /// Wie bei [sell]: der Beleg kann signiert sein, auch wenn die Antwort
  /// nicht ankommt (`isOutcomeUnknown`). Dann zuerst die Belegliste ([list])
  /// lesen und nur einen neuen Nullbeleg erstellen, wenn dort keiner steht.
  /// Eine unlesbare Erfolgsantwort kommt als `response_unreadable` mit der
  /// Kennung des Belegs.
  Future<KasseneckReceipt> zeroReceipt() async {
    const name = Aufrufe.createReceipt;
    final daten = await _signiertRufen(name, params: {'receiptType': 'zero'});
    return readSignedResponse(name, () => _belegAus(daten, name), receiptId: () => _kennungAus(daten));
  }

  /// Kasseninfo fuer die Pruefung (`getRegisterInspectionInfo`, nur
  /// Kassenweg): Produkt, Hersteller, Kassen-ID, Signatureinheit,
  /// Abschluesse und Kontakt fuer den Pruefer. Die Kasse ist die der Sitzung;
  /// liest nur, aendert nichts. Bildschirm und Ausdruck daraus mit
  /// `inspectionInfoRows` und `inspectionInfoLines`.
  Future<RegisterInspectionInfo> getRegisterInspectionInfo() async =>
      RegisterInspectionInfo.fromJson(await transport.call(Aufrufe.getRegisterInspectionInfo));

  // ---- Pruefung (DEP) bei der Kassennachschau (seit 11.13) -----------------
  //
  // Dieselben Aufrufe wie `KasseneckApi.createDepExport` und Verwandte, hier
  // ueber den Kassenweg mit der Kassen-Anmeldung; die Kasse ist die der
  // Sitzung. Exportieren darf nur der Chef: der Inhaber oder ein
  // Kassen-Benutzer mit dem Recht `layout` (beide Kassen nennen ihn
  // „Kassen-Chef“). Jeder andere bekommt bei jedem der fuenf Aufrufe
  // `manager_only` als `KasseneckApiError.code`, ohne dass etwas entsteht.
  // Pruefung vor dem Senden, Warten und Laden ueber den Lese-Link teilen sich
  // beide Wege (`src/dep/nachschau.dart`); keiner der Aufrufe steht in
  // `unknownOutcomeCalls` (createDepExport mit requestId idempotent, ein
  // zweiter Pruefer-Link kostet hoechstens `too_many_links`).

  /// Legt einen DEP-Export fuer die Kassennachschau an (`createDepExport`,
  /// § 19 Abs 2 RKSV), optional fuer [from] bis [to] (Wiener Tage
  /// `YYYY-MM-DD`, beide einschliesslich). Antwortet sofort mit
  /// `status: running`; weiter mit [waitForDepExport].
  ///
  /// Nach einem Zeitlimit mit **derselben** [requestId] (bis 64 Zeichen
  /// `A-Za-z0-9_-`) und demselben Zeitraum nachfassen: die Wiederholung
  /// liefert den schon angelegten Export statt eines zweiten. Tage und
  /// requestId prueft das Paket vor dem Senden ([KasseneckValidationError],
  /// `kind: request`). Codes: `manager_only`, `invalid_period`,
  /// `idempotency_conflict`, `export_running` (`details['exportId']` nennt den
  /// laufenden), `too_many_exports`.
  Future<DepExport> createDepExport({String? from, String? to, String? requestId}) async {
    const name = Aufrufe.createDepExport;
    pruefeDepExportEingabe(name, from: from, to: to, requestId: requestId);
    final daten = await transport.call(name, params: {'from': from, 'to': to, 'requestId': requestId});
    return depExportAus(name, daten);
  }

  /// Der Stand eines Exports dieser Kasse (`getDepExport`) mit Befund,
  /// Positionsdatei und Pruefer-Links (ohne Adresse und Code).
  Future<DepExport> getDepExport(String exportId) async {
    const name = Aufrufe.getDepExport;
    pruefeDepKennung(name, 'exportId', exportId);
    return depExportAus(name, await transport.call(name, params: {'exportId': exportId}));
  }

  /// Wartet, bis der Export fertig ist ([getDepExport]): sofort, dann nach
  /// 2 s und mit je 1,5-fachem Abstand, hoechstens alle 15 s. `failed` wirft
  /// [DepExportFailedException], nach [timeout] [DepExportTimeoutException]
  /// (der Export laeuft weiter, [getDepExport] fragt spaeter). Ein Fehler der
  /// Abfrage, auch ein Netzfehler, beendet das Warten unveraendert.
  Future<DepExport> waitForDepExport(String exportId, {Duration timeout = const Duration(minutes: 10)}) =>
      depAbwarten(exportId, timeout, getDepExport);

  /// Eine Datei eines fertigen Exports: [file] ist `dep` (JSON), `protocol`
  /// (PDF), `items` (CSV) oder `zip`.
  ///
  /// Kleine Dateien kommen direkt, grosse als Lese-Link; dem Link folgt das
  /// Paket ohne Anmelde-Kopfzeilen (ID-Token und Kassen-Sitzung gehen nie an
  /// den Speicherdienst) und prueft Groesse und SHA-256. Mit [sha256] (etwa
  /// [DepExport.sha256] fuer `dep`) prueft es auch eine direkte Datei; eine
  /// Abweichung wirft [KasseneckValidationError] (`kind: response`).
  /// [downloadTimeout] gilt je fuer den Aufruf und fuer das Laden ueber den
  /// Link, nicht die Frist des Transports.
  Future<DepExportFile> getDepExportFile(
    String exportId,
    String file, {
    Duration downloadTimeout = const Duration(minutes: 10),
    String? sha256,
  }) async {
    const name = Aufrufe.getDepExportFile;
    final bekannt = pruefeDepDateiEingabe(
      name,
      exportId: exportId,
      file: file,
      sha256: sha256,
      downloadTimeout: downloadTimeout,
    );
    final antwort = await transport.callRaw(
      name,
      params: {'exportId': exportId, 'file': file},
      timeout: downloadTimeout,
    );
    return depDateiAusAntwort(
      name,
      client: kassenHttpClient(transport),
      exportId: exportId,
      file: file,
      antwort: antwort,
      erfolgsHuelle: () => kassenErfolgsHuelle(name, antwort),
      frist: downloadTimeout,
      bekannt: bekannt,
    );
  }

  /// Ein Pruefer-Link fuer einen fertigen Export (`createDepHandoverLink`):
  /// Adresse (QR-Code) und 6-stelliger Code, 14 Tage gueltig. **Beides steht
  /// nur in dieser Antwort** und gehoert in kein Protokoll.
  Future<DepHandoverLink> createDepHandoverLink(String exportId) async {
    const name = Aufrufe.createDepHandoverLink;
    pruefeDepKennung(name, 'exportId', exportId);
    return depHandoverLinkAus(name, await transport.call(name, params: {'exportId': exportId}));
  }

  /// Widerruft einen Pruefer-Link (`revokeDepHandoverLink`); ein schon
  /// widerrufener ist kein Fehler, einer einer anderen Kasse `link_not_found`.
  Future<DepHandoverRevocation> revokeDepHandoverLink(String linkId) async {
    const name = Aufrufe.revokeDepHandoverLink;
    pruefeDepKennung(name, 'linkId', linkId);
    return depWiderrufAus(name, await transport.call(name, params: {'linkId': linkId}));
  }

  // ---- Inventur zaehlen (Lager-Kern Stufe 3, seit 10.7) ---------------------
  //
  // Offene Inventuren des Standorts, ihre Positionen und Zaehlungen lesen,
  // zaehlen und eine Zaehlung stornieren; Zwilling von `pos/inventur.ts` im
  // JS-Paket, gleiche Namen. Es gibt die fuenf Aufrufe nur ueber den Kassenweg.
  // Rechte am Server: `stocktakeCount` (zaehlen, eigene Zaehlungen stornieren,
  // lesen) bzw. `stocktakeClose` (auch fremde Zaehlungen stornieren und ab der
  // Pruefung das Soll sehen). Anlegen, Pruefen und Abschliessen gibt es an der
  // Kasse nicht.
  //
  // Gezaehlt wird nur online: die Serverzeit ist die Referenzzeit. Bei
  // unklarem Ausgang (`isOutcomeUnknown`) dieselbe Zaehlung mit **demselben**
  // `idempotencyKey` erneut senden („Erneut senden“); sie wirkt genau einmal.
  // Die Modelle sind dieselben wie in `inventory.dart`; Mengen in Tausendstel.

  /// Offene Inventuren (`listMyStocktakes`); fuer Kassen-Benutzer nur
  /// `counting` und `review` mit offenem Nachzaehlen. Ein leerer [locationId]
  /// gilt wie keiner; [status] aus `stocktakeStatuses`.
  Future<List<Stocktake>> listMyStocktakes({String? locationId, String? status}) async {
    const name = Aufrufe.listMyStocktakes;
    final daten = await transport.call(name, params: {
      if (locationId != null && locationId.isNotEmpty) 'locationId': locationId,
      'status': ?status,
    });
    return liste(name, daten, 'stocktakes', inventur);
  }

  /// Positionen einer Inventur (`listMyStocktakeItems`); [openOnly] nur
  /// ungezaehlte (in der Pruefung: die zum Nachzaehlen). Ab der Pruefung mit
  /// Soll nur mit dem Recht `stocktakeClose`.
  Future<StocktakeItemPage> listMyStocktakeItems({
    required String stocktakeId,
    bool? openOnly,
    int? limit,
    String? cursor,
  }) async {
    const name = Aufrufe.listMyStocktakeItems;
    final daten = await transport.call(name, params: {
      'stocktakeId': kennung(name, 'stocktakeId', stocktakeId),
      'openOnly': ?openOnly,
      'limit': ?limit,
      'cursor': ?cursor,
    });
    return StocktakeItemPage(items: liste(name, daten, 'items', inventurPosition), nextCursor: naechsterCursor(name, daten));
  }

  /// Zaehlungen einer Inventur (`listMyStocktakeCounts`), neueste zuerst;
  /// [ownOnly] nur die eigenen.
  Future<StocktakeCountPage> listMyStocktakeCounts({
    required String stocktakeId,
    String? articleId,
    bool? ownOnly,
    int? limit,
    String? cursor,
  }) async {
    const name = Aufrufe.listMyStocktakeCounts;
    final daten = await transport.call(name, params: {
      'stocktakeId': kennung(name, 'stocktakeId', stocktakeId),
      'articleId': ?articleId,
      'ownOnly': ?ownOnly,
      'limit': ?limit,
      'cursor': ?cursor,
    });
    return StocktakeCountPage(counts: liste(name, daten, 'counts', inventurZaehlung), nextCursor: naechsterCursor(name, daten));
  }

  /// Eine Zaehlung (`recordMyStocktakeCount`). Antwort: die Zaehlung und die
  /// Position danach (Ist-Summe, kein Soll).
  ///
  /// [quantity] in Tausendstel, aus der Eingabe mit [parseQuantityMilli]; `0`
  /// = leer gezaehlt. [condition] Vorgabe `sellable`. Einzelstueck: je Stueck
  /// genau eine Seriennummer in [serialNumbers]. Ohne [cashregisterId] gilt die
  /// Kasse der Anmeldung.
  Future<StocktakeCountResult> recordMyStocktakeCount({
    required String idempotencyKey,
    required String stocktakeId,
    required String articleId,
    required int quantity,
    String? condition,
    List<String>? serialNumbers,
    String? note,
    String? cashregisterId,
  }) async {
    const name = Aufrufe.recordMyStocktakeCount;
    final p = <String, dynamic>{
      'idempotencyKey': idempotencyKey,
      'stocktakeId': stocktakeId,
      'articleId': articleId,
      'condition': ?condition,
      'quantity': quantity,
      if (serialNumbers != null) 'serialNumbers': [...serialNumbers],
      'note': ?note,
      'cashregisterId': ?cashregisterId,
    };
    kennung(name, 'stocktakeId', stocktakeId);
    pruefeSchluessel(name, p);
    zaehlungPruefen(name, p);
    if (cashregisterId != null) kennung(name, 'cashregisterId', cashregisterId);
    // Die Kasse der Anmeldung legt der Transport bei; eine ausdrueckliche
    // ersetzt sie (Parameter gehen nach der Grundnutzlast hinein).
    return zaehlungMitPosition(name, await transport.call(name, params: p));
  }

  /// Storniert eine Zaehlung mit Grund (`voidMyStocktakeCount`; fremde nur
  /// mit dem Recht `stocktakeClose`).
  Future<StocktakeCountResult> voidMyStocktakeCount({
    required String idempotencyKey,
    required String stocktakeId,
    required String countId,
    required String reason,
  }) async {
    const name = Aufrufe.voidMyStocktakeCount;
    final p = <String, dynamic>{
      'idempotencyKey': idempotencyKey,
      'stocktakeId': stocktakeId,
      'countId': countId,
      'reason': reason,
    };
    kennung(name, 'stocktakeId', stocktakeId);
    pruefeSchluessel(name, p);
    stornoPruefen(name, p);
    return zaehlungMitPosition(name, await transport.call(name, params: p));
  }

  // ---- Kunden an der Kasse (seit 11.44) --------------------------------------
  //
  // Zwilling von `pos/kunden.ts` im JS-Paket (1.53.0), gleiche Namen; Modelle,
  // Zeilen am Beleg und Hinweis stehen in `kunden.dart`. Braucht den Schalter
  // `customers` (`posCustomersEnabled`), sonst `customers_disabled`, und ein
  // Kassen-Benutzer das Recht zum Kassieren (`not_permitted`).

  /// Kunden suchen (`searchMyCustomers`): Name, Telefon oder UID, auch
  /// Wortanfaenge, zuletzt gewaehlte zuerst; ohne [query] die zuletzt
  /// gewaehlten. Hoechstens 20 Treffer.
  Future<List<PosCustomer>> searchMyCustomers({String? query}) async {
    const name = Aufrufe.searchMyCustomers;
    return liste(name, await transport.call(name, params: {'query': ?query}), 'customers',
        (ort, e) => kundeLesen(ort.name, ort.pfad, e));
  }

  /// Kunde anlegen (ohne [customerId], Pflicht: `type` und `name`) oder nur die
  /// genannten Felder aendern. Ein Feldfehler kommt als `validation` mit Feldern
  /// wie `customer.vatId` (`posFieldErrors`).
  ///
  /// [idempotencyKey] beim Anlegen: eine Kennung je geoeffnetem Formular (1 bis
  /// 120 Zeichen), gleich bei jedem neuen Versuch. Nach einem unklaren Ausgang
  /// (`isOutcomeUnknown`) trifft sie denselben Kunden (mit der neueren Eingabe)
  /// statt einen zweiten anzulegen; ohne Schluessel erst suchen.
  Future<PosCustomer> saveMyCustomer({
    String? customerId,
    required PosCustomerInput customer,
    String? idempotencyKey,
  }) async {
    const name = Aufrufe.saveMyCustomer;
    if (customerId != null) kennung(name, 'customerId', customerId);
    kundenSchluesselPruefen(name, idempotencyKey);
    final daten = await transport.call(name, params: {
      'customerId': ?customerId,
      'customer': customer.toJson(),
      'idempotencyKey': ?idempotencyKey,
    });
    return kundeLesen(name, 'customer', daten['customer']);
  }

  /// Notizen eines Kunden (`listMyCustomerNotes`), neueste zuerst.
  Future<List<CustomerNote>> listMyCustomerNotes({required String customerId}) async {
    const name = Aufrufe.listMyCustomerNotes;
    kennung(name, 'customerId', customerId);
    return liste(name, await transport.call(name, params: {'customerId': customerId}), 'notes',
        (ort, e) => kundenNotizLesen(ort.name, ort.pfad, e));
  }

  /// Notiz schreiben (`addMyCustomerNote`), 1 bis [customerNoteMax] Zeichen; der
  /// Tag kommt vom Server. [idempotencyKey]: eine Kennung je Notiz, gleich bei
  /// jedem neuen Versuch, dann gibt es die Notiz nur einmal.
  Future<CustomerNote> addMyCustomerNote({
    required String customerId,
    required String text,
    String? idempotencyKey,
  }) async {
    const name = Aufrufe.addMyCustomerNote;
    kennung(name, 'customerId', customerId);
    kundenNotizPruefen(name, text);
    kundenSchluesselPruefen(name, idempotencyKey);
    final daten = await transport
        .call(name, params: {'customerId': customerId, 'text': text, 'idempotencyKey': ?idempotencyKey});
    return kundenNotizLesen(name, 'note', daten['note']);
  }

  /// Notiz loeschen (`deleteMyCustomerNote`, nur wenn [CustomerNote.deletable]);
  /// liefert die Notiz, die jetzt die letzte ist, oder `null`.
  Future<CustomerLastNote?> deleteMyCustomerNote({required String customerId, required String noteId}) async {
    const name = Aufrufe.deleteMyCustomerNote;
    kennung(name, 'customerId', customerId);
    kennung(name, 'noteId', noteId);
    final daten = await transport.call(name, params: {'customerId': customerId, 'noteId': noteId});
    return CustomerLastNote.fromJson(daten['lastNote']);
  }

  /// Firmenname und Anschrift zu einer UID (`lookupMyCustomerVatId`, VIES).
  /// Falsche Form: `validation`; zu oft am Tag: `vat_lookup_limit`.
  Future<CustomerVatLookup> lookupMyCustomerVatId({required String vatId}) async {
    const name = Aufrufe.lookupMyCustomerVatId;
    kennung(name, 'vatId', vatId);
    return uidFundLesen(name, vatId, await transport.call(name, params: {'vatId': vatId}));
  }

  // ---- Warenkorb parken (seit 12.5) ------------------------------------------
  //
  // Zwilling von `pos/parken.ts` im JS-Paket (1.60.0), gleiche Namen; Modelle
  // und Helfer stehen in `parken.dart`. Nach einem unklaren Ausgang
  // (`isOutcomeUnknown`) dieselbe Anfrage noch einmal senden.

  /// Die offenen Koerbe der Kasse, in fester Reihenfolge. Mit [since] (letzte
  /// `version`) antwortet der Server kurz, wenn sich nichts geaendert hat.
  Future<ParkedCartList> listParkedCarts({required String holdKey, int? since}) async {
    const name = Aufrufe.listParkedCarts;
    parkHalterPruefen(name, holdKey);
    return geparkteLesen(name, await transport.call(name, params: {'holdKey': holdKey, 'since': ?since}));
  }

  /// Parkt den Korb. Nach einem unklaren Ausgang mit demselben
  /// `idempotencyKey` noch einmal senden, dann entsteht er nur einmal.
  Future<ParkCartResult> parkCart({required String holdKey, required ParkCartInput park}) async {
    const name = Aufrufe.parkCart;
    parkHalterPruefen(name, holdKey);
    parkEingabePruefen(name, park);
    return parkErgebnisLesen(name, await transport.call(name, params: {'holdKey': holdKey, ...park.toJson()}));
  }

  /// Holt einen Korb an dieses Geraet, mit [park] im Tausch gegen den jetzigen.
  /// Ist er an einem anderen Geraet offen, kommt `parked_cart_in_use` (mit
  /// `parkedCartHolder` sagt die Kasse, bei wem); [takeOver] uebernimmt ihn, nur
  /// nach Rueckfrage. Noch einmal senden ist sicher.
  Future<FetchParkedCartResult> fetchParkedCart({
    required String holdKey,
    required String cartId,
    ParkCartInput? park,
    bool? takeOver,
  }) async {
    const name = Aufrufe.fetchParkedCart;
    parkHalterPruefen(name, holdKey);
    kennung(name, 'cartId', cartId);
    if (park != null) parkEingabePruefen(name, park);
    return geholtLesen(name, await transport.call(name, params: {
      'holdKey': holdKey,
      'cartId': cartId,
      'park': ?park?.toJson(),
      'takeOver': ?takeOver,
    }));
  }

  /// Der Beleg zu diesem Korb steht: er verschwindet aus der Liste. Mehrmals
  /// senden ist sicher. Liefert die neue `version` der Liste.
  Future<int> completeParkedCart({required String holdKey, required String cartId}) =>
      _korbErledigt(Aufrufe.completeParkedCart, holdKey, cartId);

  /// Verwirft den Korb, der an diesem Geraet offen ist; es steht danach im
  /// Kassen-Protokoll. Liefert die neue `version` der Liste.
  Future<int> discardParkedCart({required String holdKey, required String cartId}) =>
      _korbErledigt(Aufrufe.discardParkedCart, holdKey, cartId);

  Future<int> _korbErledigt(String name, String holdKey, String cartId) async {
    parkHalterPruefen(name, holdKey);
    kennung(name, 'cartId', cartId);
    return parkFassungLesen(name, await transport.call(name, params: {'holdKey': holdKey, 'cartId': cartId}));
  }

  // ---- Bestellungen der Lieferplattformen (seit 12.6) -------------------------
  //
  // Zwilling von `pos/bestellungen.ts` im JS-Paket (1.61.0), gleiche Namen;
  // Modelle und Rechnung stehen in `bestellungen.dart`. Nach einem unklaren
  // Ausgang (`isOutcomeUnknown`) mit demselben `idempotencyKey` noch einmal.

  /// Offene Bestellungen und die von heute, juengste zuerst. Mit [since] (letzte
  /// `version`) kommt nur, was sich geaendert hat.
  Future<PlatformOrderList> listPlatformOrders({int? since, String? locationId}) async {
    const name = Aufrufe.listPlatformOrders;
    final daten = await transport.call(name, params: {'since': ?since, 'locationId': ?locationId});
    return bestellungenLesen(name, daten, since: since);
  }

  /// Eine Bestellung mit dem ganzen Gast: Anschrift, Telefon, Notizen.
  Future<PlatformOrder> getPlatformOrder({required String id, String? locationId}) async {
    const name = Aufrufe.getPlatformOrder;
    bestellungPruefen(name, id);
    return bestellungLesen(name, (await transport.call(name, params: {'id': id, 'locationId': ?locationId}))['order']);
  }

  /// Annehmen ([accept] `true`) oder ablehnen. `report` der Antwort sagt, ob die
  /// Plattform es uebernommen hat (`pending`: noch unterwegs). Hat schon jemand
  /// entschieden, kommt `platform_order_already_decided`: dann
  /// [getPlatformOrder] lesen, die Bestellung am Fehler ist gesiebt.
  ///
  /// [idempotencyKey]: eine Kennung je Tippen (1 bis 100 Zeichen), gleich bei
  /// jedem neuen Versuch, dann zaehlt es nur einmal.
  Future<PlatformOrder> decidePlatformOrder({
    required String id,
    required bool accept,
    required String idempotencyKey,
    String? reason,
    PlatformOrderTimes times = const PlatformOrderTimes(),
    String? locationId,
  }) async {
    const name = Aufrufe.decidePlatformOrder;
    bestellungPruefen(name, id, vorgang: idempotencyKey, mitVorgang: true);
    final daten = await transport.call(name, params: {
      'id': id,
      'decision': accept ? 'accept' : 'reject',
      'idempotencyKey': idempotencyKey,
      'reason': ?reason,
      ...times.toJson(),
      'locationId': ?locationId,
    });
    return bestellungLesen(name, daten['order']);
  }

  /// Der naechste [step]: `ready`, `picked_up`, `in_delivery` oder `delivered`.
  /// Nur, was in `nextSteps` steht.
  Future<PlatformOrder> advancePlatformOrder({
    required String id,
    required String step,
    required String idempotencyKey,
    PlatformOrderTimes times = const PlatformOrderTimes(),
    String? locationId,
  }) async {
    const name = Aufrufe.advancePlatformOrder;
    bestellungPruefen(name, id, vorgang: idempotencyKey, mitVorgang: true);
    final daten = await transport.call(name, params: {
      'id': id,
      'step': step,
      'idempotencyKey': idempotencyKey,
      ...times.toJson(),
      'locationId': ?locationId,
    });
    return bestellungLesen(name, daten['order']);
  }

  /// Der Kuechenbon, genau einmal je Bestellung: `null`, wenn ihn ein anderes
  /// Geraet bekommen hat oder keiner faellig ist.
  ///
  /// [idempotencyKey] zufaellig je Geraet und Bon, vor dem Aufruf merken: mit
  /// demselben Schluessel kommt der Bon nach einer verlorenen Antwort noch
  /// einmal. Nie aus der Bestellung ableiten, sonst bekaemen ihn zwei Geraete.
  Future<KitchenSlip?> claimPlatformOrderSlip({
    required String id,
    required String idempotencyKey,
    bool? reprint,
    String? locationId,
  }) async {
    const name = Aufrufe.claimPlatformOrderSlip;
    bestellungPruefen(name, id, vorgang: idempotencyKey, mitVorgang: true);
    return kuechenbonLesen(
        name,
        await transport.call(name, params: {
          'id': id,
          'idempotencyKey': idempotencyKey,
          'reprint': ?reprint,
          'locationId': ?locationId,
        }));
  }

  // ---- Wareneingang (Lieferungen, seit 11.38) --------------------------------
  //
  // Gezaehlt wird gegen die erwartete Lieferung (aus einer Eingangsrechnung)
  // oder ohne Rechnung; Zwilling von `pos/lieferung.ts` im JS-Paket (1.47.0),
  // gleiche Namen. Die Modelle sind dieselben wie in `inventory.dart`; Mengen
  // in Tausendsteln, Werte in Cent und nur mit dem Recht `stockCosts` (ohne
  // fehlen sie, die Felder sind dann `null`).
  //
  // Ablauf: [getMyInboundDelivery] holt alles fuer das Zuordnen der Scans
  // (Positionen, Artikel, alle Codes samt gelernten mit Faktor);
  // [recordMyInboundDeliveryCounts] sendet einen Stapel (1 bis
  // `inboundDeliveryCountsMax`); [closeMyInboundDelivery] bucht als `partial`
  // oder `complete`. Ein zweites Geraet zieht mit `changedSince` nur die
  // Aenderungen nach.
  //
  // **Fehler je Zaehlung werfen nie**: sie stehen im Ergebnis
  // ([InboundDeliveryCountOutcome.error]), Satz `delivery.count_failed`.
  // Gezaehlt wird nur online. Bei unklarem Ausgang (`isOutcomeUnknown`)
  // denselben Stapel mit **denselben** Schluesseln erneut senden („Erneut
  // senden“, Satz `delivery.outcome_unknown`); jede Zaehlung wirkt genau
  // einmal. Ein `complete` kann als `partial` enden (Hinweis
  // `booking_failed`).

  /// Lieferungen (`listMyInboundDeliveries`), offene und teilweise gelieferte
  /// zuerst; je Lieferung Kopf, Zahl der Positionen und offene Menge. Ein
  /// leerer [locationId] gilt wie keiner; [status] meist aus
  /// `inboundDeliveryStatuses`. Die Liste kennt kein `limit`.
  Future<InboundDeliveryPage> listMyInboundDeliveries({String? locationId, String? status, String? cursor}) async {
    const name = Aufrufe.listMyInboundDeliveries;
    final daten = await transport.call(name, params: {
      if (locationId != null && locationId.isNotEmpty) 'locationId': locationId,
      'status': ?status,
      'cursor': ?cursor,
    });
    return InboundDeliveryPage(
      inboundDeliveries: liste(name, daten, 'inboundDeliveries', lieferung),
      nextCursor: naechsterCursor(name, daten),
    );
  }

  /// Eine Lieferung mit allem fuer das Zuordnen (`getMyInboundDelivery`):
  /// Kopf, Positionen, offene unbekannte Codes und `serverMs`. Mit
  /// [changedSince] (dem `serverMs` der letzten Antwort) nur, was sich seither
  /// geaendert hat.
  Future<InboundDeliveryDetail> getMyInboundDelivery({required String inboundDeliveryId, int? changedSince}) async {
    const name = Aufrufe.getMyInboundDelivery;
    kennung(name, 'inboundDeliveryId', inboundDeliveryId);
    seitPruefen(name, changedSince);
    return lieferungEinzeln(
        name,
        await transport.call(name, params: {
          'inboundDeliveryId': inboundDeliveryId,
          'changedSince': ?changedSince,
        }));
  }

  /// Zaehlungen einer Lieferung (`listMyInboundDeliveryCounts`), neueste
  /// zuerst, auch stornierte; mit [positionId] nur die der Zeile („Letzte
  /// Scans“).
  Future<InboundDeliveryCountPage> listMyInboundDeliveryCounts({
    required String inboundDeliveryId,
    String? positionId,
    String? cursor,
  }) async {
    const name = Aufrufe.listMyInboundDeliveryCounts;
    kennung(name, 'inboundDeliveryId', inboundDeliveryId);
    final daten = await transport.call(name, params: {
      'inboundDeliveryId': inboundDeliveryId,
      'positionId': ?positionId,
      'cursor': ?cursor,
    });
    return InboundDeliveryCountPage(
        counts: liste(name, daten, 'counts', lieferungZaehlung), nextCursor: naechsterCursor(name, daten));
  }

  /// Eine Lieferung ohne Rechnung starten (`startMyInboundDelivery`): jede
  /// Zaehlung landet als nicht erwartet; gebucht wird erst, wenn der Inhaber
  /// die Rechnung verknuepft (Satz `delivery.without_invoice_hint`). Ohne
  /// [locationId] der Standard-Standort.
  Future<InboundDelivery> startMyInboundDelivery({required String idempotencyKey, String? locationId, String? note}) async {
    const name = Aufrufe.startMyInboundDelivery;
    final p = <String, dynamic>{
      'idempotencyKey': idempotencyKey,
      'locationId': ?locationId,
      'note': ?note,
    };
    pruefeSchluessel(name, p);
    final daten = await transport.call(name, params: p);
    return lieferung(Ort(name, 'inboundDelivery'), daten['inboundDelivery']);
  }

  /// Ein Stapel Zaehlungen (`recordMyInboundDeliveryCounts`), je mit eigenem
  /// `idempotencyKey`; der Stapel selbst traegt keinen. Fehler je Zaehlung
  /// stehen im Ergebnis und werfen nicht. Ohne [cashregisterId] gilt die Kasse
  /// der Anmeldung.
  Future<InboundDeliveryCountResult> recordMyInboundDeliveryCounts({
    required String inboundDeliveryId,
    required List<InboundDeliveryCountInput> counts,
    String? cashregisterId,
  }) async {
    const name = Aufrufe.recordMyInboundDeliveryCounts;
    kennung(name, 'inboundDeliveryId', inboundDeliveryId);
    final zaehlungen = [for (final z in counts) z.toJson()];
    stapelPruefen(name, zaehlungen);
    if (cashregisterId != null) kennung(name, 'cashregisterId', cashregisterId);
    // Die Kasse der Anmeldung legt der Transport bei; eine ausdrueckliche
    // ersetzt sie (Parameter gehen nach der Grundnutzlast hinein).
    return lieferungGezaehlt(
        name,
        await transport.call(name, params: {
          'inboundDeliveryId': inboundDeliveryId,
          'counts': zaehlungen,
          'cashregisterId': ?cashregisterId,
        }));
  }

  /// Storniert eine ungebuchte Zaehlung mit Grund
  /// (`voidMyInboundDeliveryCount`; 1–200 Zeichen, Satz
  /// `delivery.reason_missing`).
  Future<InboundDeliveryVoidResult> voidMyInboundDeliveryCount({
    required String idempotencyKey,
    required String inboundDeliveryId,
    required String countId,
    required String reason,
  }) async {
    const name = Aufrufe.voidMyInboundDeliveryCount;
    final p = <String, dynamic>{
      'idempotencyKey': idempotencyKey,
      'inboundDeliveryId': inboundDeliveryId,
      'countId': countId,
      'reason': reason,
    };
    kennung(name, 'inboundDeliveryId', inboundDeliveryId);
    pruefeSchluessel(name, p);
    lieferungStornoPruefen(name, p);
    return lieferungStorniert(name, await transport.call(name, params: p));
  }

  /// Abschluss (`closeMyInboundDelivery`): [type] `partial` (bucht, was
  /// gezaehlt ist; weiterzaehlen geht) oder `complete` (bucht und vermerkt den
  /// Rest als fehlend; vorher bestaetigen, Satz
  /// `delivery.close_complete_confirm`). Hinweis `booking_failed`: ein Teil
  /// blieb offen.
  Future<InboundDeliveryCloseResult> closeMyInboundDelivery({
    required String idempotencyKey,
    required String inboundDeliveryId,
    required String type,
  }) async {
    const name = Aufrufe.closeMyInboundDelivery;
    final p = <String, dynamic>{
      'idempotencyKey': idempotencyKey,
      'inboundDeliveryId': inboundDeliveryId,
      'type': type,
    };
    kennung(name, 'inboundDeliveryId', inboundDeliveryId);
    pruefeSchluessel(name, p);
    abschlussPruefen(name, p);
    return lieferungAbgeschlossen(name, await transport.call(name, params: p));
  }

  /// Einen Code einem Artikel zuordnen und lernen (`learnMyArticleCode`; nie
  /// ueber einen vorhandenen: `code_taken`). [factor] in Tausendsteln der
  /// Basiseinheit je Scan (Karton zu 12 Stueck: `12000`), Vorgabe am Server
  /// 1000. Mit [inboundDeliveryId] haengt der Server die ungebuchten
  /// Zaehlungen dieses Codes dort auf den Artikel um.
  Future<ArticleCodeLearnResult> learnMyArticleCode({
    required String idempotencyKey,
    required String code,
    required String articleId,
    int? factor,
    String? inboundDeliveryId,
  }) async {
    const name = Aufrufe.learnMyArticleCode;
    final p = <String, dynamic>{
      'idempotencyKey': idempotencyKey,
      'code': code,
      'articleId': articleId,
      'factor': ?factor,
      'inboundDeliveryId': ?inboundDeliveryId,
    };
    pruefeSchluessel(name, p);
    codePruefen(name, p);
    return codeGelernt(name, await transport.call(name, params: p));
  }

  // ---- Schicht, Kassenstand und Lade-Protokoll (seit 11.1) ------------------
  //
  // Zwilling von `pos/schicht.ts` im JS-Paket (npm 1.9.0), gleiche Namen. Die
  // sieben Aufrufe gibt es nur ueber den Kassenweg. Rechte am Server: `shift`
  // (Schicht oeffnen und schliessen, Bericht), `cashMove` (Ein- und
  // Auszahlungen), `cashView` (Soll, Ist und Differenz sehen; ohne dieses
  // Recht wird blind gezaehlt), `drawer` (Lade von Hand oeffnen).
  // [getMyDrawerState] braucht kein Recht und nennt alle vier.
  //
  // **Schreiben mit Idempotenzschluessel:** [openMyShift], [recordMyCashMovement]
  // und [closeMyShift] verlangen `idempotencyKey`, jeder Eintrag von
  // [logMyDrawerOpenings] ebenso. Bei unklarem Ausgang (`isOutcomeUnknown`)
  // denselben Vorgang mit **demselben** Schluessel noch einmal senden; er wirkt
  // genau einmal. Ein neuer Schluessel ([newIdempotencyKey]) gehoert nur zu
  // einem neuen Vorgang.
  //
  // Vor dem Senden geprueft wird nur, was ohne Netz sicher falsch ist: fehlende
  // Kennungen, ein fehlender Schluessel, eine leere Liste, eine Zahl ausserhalb
  // des sicheren Ganzzahlbereichs. Alles Fachliche (Katalog, Pflichtangaben je
  // Art, Kassenstand, Anspruch) prueft der Server und meldet es mit seinem Code.
  //
  // Bon drucken: die Bon-Daten der Antwort (`receipt` von [closeMyShift],
  // [getMyShiftReport], [recordMyCashMovement]) in `shiftReceiptLayout` bzw.
  // `cashMovementLayout` geben und das `ReceiptLayout` wie jeden Beleg setzen.

  /// Stand der Lade (`getMyDrawerState`): Rechte, offene Schicht,
  /// Trinkgeld-Ansprueche und (mit `cashView`) Soll und letzte Oeffnungen.
  /// Ohne [drawerId] gilt die Hauptlade der Kasse ([cashregisterId], sonst die
  /// Kasse der Anmeldung); ein leeres [drawerId] gilt wie keines.
  Future<DrawerState> getMyDrawerState({String? drawerId, String? cashregisterId}) async {
    const name = Aufrufe.getMyDrawerState;
    final daten = await transport.call(name, params: {
      if (drawerId != null && drawerId.isNotEmpty) 'drawerId': drawerId,
      'cashregisterId': ?cashregisterId,
    });
    return ladeStand(name, daten);
  }

  /// Schicht oeffnen (`openMyShift`, Recht `shift`): gezaehltes Startgeld
  /// ([openingFloatCents], `0` erlaubt, mit [denominations] dazu) **oder** den
  /// Bestand der Vorschicht ungezaehlt uebernehmen ([takeOver]). Die Summe der
  /// Stueckelung prueft [sumDenominations].
  Future<OpenShiftResult> openMyShift({
    required String idempotencyKey,
    required String drawerId,
    int? openingFloatCents,
    Map<String, int>? denominations,
    bool? takeOver,
  }) async {
    const name = Aufrufe.openMyShift;
    final p = <String, dynamic>{
      'idempotencyKey': idempotencyKey,
      'drawerId': drawerId,
      'openingFloatCents': ?openingFloatCents,
      'denominations': ?denominations,
      'takeOver': ?takeOver,
    };
    kennung(name, 'drawerId', drawerId);
    pruefeSchluessel(name, p);
    pruefeGanzzahlen(name, p);
    return geoeffnetLesen(name, await transport.call(name, params: p));
  }

  /// Ein- oder Auszahlung buchen (`recordMyCashMovement`, Recht `cashMove`);
  /// die Antwort traegt die Bon-Daten „Kassenbewegung“. [type] aus
  /// [manualMovementTypes]; [amountCents] positiv, das Vorzeichen setzt der
  /// Server nach der Art. Pflichtangaben je Art: [note] bei `other_in` und
  /// `other_out` (hoechstens 200 Zeichen), [recipientId] bei `tip_payout`,
  /// [targetDrawerId] bei `transfer_out`. [location] bei `change_in` und
  /// `cash_drop` ist freiwillig (aus [cashLocations]).
  Future<CashMovementResult> recordMyCashMovement({
    required String idempotencyKey,
    required String drawerId,
    required String type,
    required int amountCents,
    String? location,
    String? note,
    String? recipientId,
    String? targetDrawerId,
  }) async {
    const name = Aufrufe.recordMyCashMovement;
    final p = <String, dynamic>{
      'idempotencyKey': idempotencyKey,
      'drawerId': drawerId,
      'type': type,
      'amountCents': amountCents,
      'location': ?location,
      'note': ?note,
      'recipientId': ?recipientId,
      'targetDrawerId': ?targetDrawerId,
    };
    kennung(name, 'drawerId', drawerId);
    // Nur pruefen, wenn gesetzt: Bank/Tresor fragt die Kasse nicht mehr ab.
    if (location != null && !cashLocations.contains(location)) {
      throw anfragefehler(name, 'location muss ${cashLocations.join(' oder ')} sein');
    }
    pruefeSchluessel(name, p);
    pruefeGanzzahlen(name, p);
    return gebuchtLesen(name, await transport.call(name, params: p));
  }

  /// Oeffnungen der Lade melden (`logMyDrawerOpenings`), auch nachgesendete;
  /// doppelt gemeldete zaehlen einmal. 1 bis 50 [entries], jeder mit eigenem
  /// Schluessel.
  Future<DrawerOpeningsResult> logMyDrawerOpenings({
    required String drawerId,
    required List<DrawerOpeningEntry> entries,
  }) async {
    const name = Aufrufe.logMyDrawerOpenings;
    kennung(name, 'drawerId', drawerId);
    if (entries.isEmpty) throw anfragefehler(name, 'entries muss 1-50 Eintraege haben');
    for (final (i, e) in entries.indexed) {
      if (e.idempotencyKey.trim().isEmpty) throw anfragefehler(name, 'entries[$i].idempotencyKey fehlt');
    }
    final p = <String, dynamic>{
      'drawerId': drawerId,
      'entries': [for (final e in entries) e.toJson()],
    };
    pruefeGanzzahlen(name, p);
    return gemeldetLesen(name, await transport.call(name, params: p));
  }

  /// Bericht der Schicht (`getMyShiftReport`): Schicht, Bewegungen und
  /// Bon-Daten (X-Bon, bei geschlossener Schicht der Z-Bon).
  Future<ShiftReport> getMyShiftReport({required String shiftId}) async {
    const name = Aufrufe.getMyShiftReport;
    kennung(name, 'shiftId', shiftId);
    return berichtLesen(name, await transport.call(name, params: {'shiftId': shiftId}));
  }

  /// Schicht schliessen (`closeMyShift`, Recht `shift`). [ShiftCloseResult.recount]
  /// heisst: bitte noch einmal zaehlen und erneut senden (kein Fehler); nach dem
  /// zweiten Zaehlen schliesst der Server, bei grosser Abweichung nur mit
  /// [comment] (`comment_required`). [attempt] wird angenommen, wirkt aber nicht:
  /// den Versuch zaehlt der Server (hoechstens zwei). [tipPayouts]: hoechstens
  /// der offene Anspruch ([DrawerState.tipClaims]). [afterCount]: nach dem
  /// Zaehlen Geld entnehmen (`cash_drop`) oder einlegen (`change_in`),
  /// Betrag positiv; entnehmen hoechstens den gezaehlten Betrag
  /// (`cash_movement_exceeds_balance`), ein Betrag ueber 0 braucht das Recht
  /// `cashMove` (`after_count_not_permitted`). Gebucht wird nur beim
  /// tatsaechlichen Schliessen; die Antwort traegt dann
  /// [ShiftCloseResult.afterCountReceipt] („Bon fürs Kuvert“). Die Art prueft
  /// der Server. [checkOnly]: nur pruefen, nicht schliessen – dieselbe Pruefung
  /// wie beim Schliessen, damit die Kasse vor „Geld entnehmen“ weiss, ob
  /// nachgezaehlt (`recount`) oder begruendet (`comment_required`) werden muss;
  /// [ShiftCloseResult.ready], wenn das Schliessen mit diesem Betrag ginge.
  /// Gebucht wird nichts (auch kein [afterCount]). Die Zaehlung zaehlt als einer
  /// der zwei Versuche; schliesst danach derselbe Betrag, gilt er als dieselbe
  /// Zaehlung. Nur `true` geht hinaus. [countedBeforePayout]: [countedCents]
  /// ist der Stand **vor** den Trinkgeld-Auszahlungen derselben Anfrage; der
  /// Server speichert den Rohwert ([Shift.countedBeforePayoutCents], auf dem Bon
  /// „Gezaehlt“) und rechnet Ist und Differenz mit dem Stand danach. Nur `true`
  /// geht hinaus.
  Future<ShiftCloseResult> closeMyShift({
    required String idempotencyKey,
    required String shiftId,
    required int countedCents,
    Map<String, int>? denominations,
    int? attempt,
    String? comment,
    List<TipPayout>? tipPayouts,
    AfterCount? afterCount,
    bool checkOnly = false,
    bool countedBeforePayout = false,
  }) async {
    const name = Aufrufe.closeMyShift;
    final p = <String, dynamic>{
      'idempotencyKey': idempotencyKey,
      'shiftId': shiftId,
      'countedCents': countedCents,
      'denominations': ?denominations,
      'attempt': ?attempt,
      'comment': ?comment,
      if (tipPayouts != null) 'tipPayouts': [for (final a in tipPayouts) a.toJson()],
      if (afterCount != null) 'afterCount': afterCount.toJson(),
      if (checkOnly) 'checkOnly': true,
      if (countedBeforePayout) 'countedBeforePayout': true,
    };
    kennung(name, 'shiftId', shiftId);
    pruefeSchluessel(name, p);
    pruefeGanzzahlen(name, p);
    return abschlussLesen(name, await transport.call(name, params: p));
  }

  /// Zwischenzaehlung festhalten (`recordMyShiftCount`, Recht `cashView`, ohne es
  /// `not_permitted`): der
  /// Server vergleicht die Zaehlung mit dem Soll und haelt die Differenz fest,
  /// die Schicht bleibt offen. Antwort: Soll, Zaehlung und Differenz dieser
  /// Zaehlung. Derselbe [idempotencyKey] ergibt dieselbe Antwort und keinen
  /// zweiten Eintrag. [countedCents] `0` ist erlaubt.
  Future<ShiftCountResult> recordMyShiftCount({
    required String idempotencyKey,
    required String shiftId,
    required int countedCents,
    Map<String, int>? denominations,
    String? comment,
  }) async {
    const name = Aufrufe.recordMyShiftCount;
    final p = <String, dynamic>{
      'idempotencyKey': idempotencyKey,
      'shiftId': shiftId,
      'countedCents': countedCents,
      'denominations': ?denominations,
      'comment': ?comment,
    };
    kennung(name, 'shiftId', shiftId);
    pruefeSchluessel(name, p);
    pruefeGanzzahlen(name, p);
    return gezaehltLesen(name, await transport.call(name, params: p));
  }

  /// „Mein Trinkgeld“ (`getMyTipBalance`, Spec 2026-11-11-kartentrinkgeld,
  /// § 4.6, § 5): der Trinkgeld-Stand der angemeldeten Person an dieser Lade --
  /// offen (auch negativ: zu viel ausgezahlt), heute genommen, andere Laden mit
  /// offenem Betrag. Nur fuer eine persoenliche Anmeldung (Kassen-Benutzer
  /// `kind: person`); eine gemeinsame Geraete-Anmeldung und der Inhaber
  /// bekommen `not_a_person_login`. Nie der Stand einer anderen Person. Lesen
  /// ohne Wirkung. Ohne [drawerId] gilt die Hauptlade der Kasse
  /// ([cashregisterId], sonst die Kasse der Anmeldung); ein leeres [drawerId]
  /// gilt wie keines. Zwilling von `getMyTipBalance` (npm 1.37.0).
  Future<TipBalance> getMyTipBalance({String? drawerId, String? cashregisterId}) async {
    const name = Aufrufe.getMyTipBalance;
    final daten = await transport.call(name, params: {
      if (drawerId != null && drawerId.isNotEmpty) 'drawerId': drawerId,
      'cashregisterId': ?cashregisterId,
    });
    return tipStand(name, daten);
  }

  // ---- Kartenleser SumUp Solo (npm 1.43.0, `kartenleser.dart`) ----------------
  //
  // Jeder Aufruf nennt das Geraet ([deviceId]), dessen Zuweisung gilt; was
  // nicht passt (leeres Geraet, Kennung ausserhalb von 8 bis 64 Zeichen
  // `A-Z a-z 0-9 _ -`, Betrag ausserhalb der Grenzen, unbekannte Entscheidung),
  // wirft vor dem Senden (`KasseneckValidationError`, `kind: 'request'`).

  /// Konto, Leser und Zuweisung dieses Geraets. [withStatus] fragt bei SumUp
  /// nach Netz und Akku (`online`, `battery`) und dauert laenger. Lesen ohne
  /// Wirkung.
  Future<CardReaderSetup> getCardReaderSetup({required String deviceId, bool withStatus = false}) async {
    const name = Aufrufe.getCardReaderSetup;
    final daten = await rufeMitDaten(transport, name, {
      'deviceId': kartenleserGeraet(name, deviceId),
      if (withStatus) 'withStatus': true,
    });
    return CardReaderSetup.fromJson(daten);
  }

  /// Adresse, auf der der Chef sein SumUp-Konto freigibt (verfaellt nach 15
  /// Minuten). Fehler `card_account_connect_unavailable`.
  Future<String> startCardAccountConnection({required String deviceId}) async {
    const name = Aufrufe.startCardAccountConnection;
    return kartenleserAnmeldelink(name, await transport.call(name, params: {'deviceId': kartenleserGeraet(name, deviceId)}));
  }

  /// Trennt das Konto (alle Solos werden entkoppelt). Solange ein Leser belegt
  /// ist: `card_reader_busy` ([cardReaderBusyDevice]).
  Future<void> disconnectCardAccount({required String deviceId}) async {
    const name = Aufrufe.disconnectCardAccount;
    // Die Bestaetigung (`disconnected: true`) wird nicht gelesen: ein Fehler kommt als Wurf.
    await transport.call(name, params: {'deviceId': kartenleserGeraet(name, deviceId)});
  }

  /// Koppelt einen Solo mit dem Code aus dessen Anzeige. Code und Name gehen
  /// unveraendert hinaus, der Server prueft (`card_reader_code_invalid`,
  /// `validation`).
  Future<CardReader> pairCardReader({required String deviceId, required String pairingCode, required String name}) async {
    const aufruf = Aufrufe.pairCardReader;
    final daten = await transport.call(aufruf, params: {
      'deviceId': kartenleserGeraet(aufruf, deviceId),
      'pairingCode': pairingCode,
      'name': name,
    });
    return kartenleserAntwort(aufruf, daten);
  }

  Future<CardReader> renameCardReader({required String deviceId, required String readerId, required String name}) async {
    const aufruf = Aufrufe.renameCardReader;
    final daten = await transport.call(aufruf, params: {
      'deviceId': kartenleserGeraet(aufruf, deviceId),
      'readerId': kartenleserLeser(aufruf, readerId),
      'name': name,
    });
    return kartenleserAntwort(aufruf, daten);
  }

  /// Entfernt einen Solo. Solange er belegt ist: `card_reader_busy`.
  Future<void> removeCardReader({required String deviceId, required String readerId}) async {
    const name = Aufrufe.removeCardReader;
    // Die Bestaetigung (`readerId`, `removed: true`) wird nicht gelesen.
    await transport.call(name, params: {
      'deviceId': kartenleserGeraet(name, deviceId),
      'readerId': kartenleserLeser(name, readerId),
    });
  }

  /// Weist diesem Geraet einen Leser zu: Kennung, [cardReaderBluetooth] oder
  /// `null` (automatisch). [readerId] geht immer hinaus, auch als
  /// ausdrueckliches `null`: ein fehlendes Feld waere am Server ein
  /// Eingabefehler. Antwort ist der zugewiesene Stand (`deviceReader`).
  /// Dieselbe Zuweisung noch einmal aendert nichts.
  Future<String?> setDeviceCardReader({required String deviceId, required String? readerId}) async {
    const name = Aufrufe.setDeviceCardReader;
    final daten = await rufeMitDaten(transport, name, {
      'deviceId': kartenleserGeraet(name, deviceId),
      'readerId': readerId == null ? nullAmDraht : kartenleserLeser(name, readerId),
    });
    final zugewiesen = daten['deviceReader'];
    return zugewiesen is String && zugewiesen.isNotEmpty ? zugewiesen : null;
  }

  /// Startet eine Kartenzahlung am Leser. [reference] ist die Kennung der
  /// Kasse ([newCardReaderReference], vor dem Senden festgehalten);
  /// wiederholt sie sich fuer dieselbe Zahlung, antwortet der Server mit dem
  /// Stand, bei anderem Betrag mit `card_payment_reference_conflict`. Danach
  /// mit [getCardReaderPayment] nachfragen, bis [isCardReaderFinal].
  ///
  /// Ohne [readerId] waehlt der Server; bei mehreren Lesern kommt
  /// `card_reader_choice_needed` (nichts gestartet): Einrichtung neu laden,
  /// mit [cardReaderFor] waehlen und mit der gewaehlten `readerId` erneut
  /// starten. `server_error` und ein unlesbarer Erfolg haben **Ausgang
  /// unklar**: die Karte kann belastet sein; mit DERSELBEN Kennung nachfragen,
  /// nie mit einer neuen starten.
  Future<CardReaderPayment> startCardReaderPayment({
    required String deviceId,
    required String reference,
    required int amountCents,
    String? readerId,
  }) async {
    const name = Aufrufe.startCardReaderPayment;
    final params = {
      'deviceId': kartenleserGeraet(name, deviceId),
      'reference': kartenleserKennung(name, 'reference', reference),
      'amountCents': kartenzahlungBetrag(name, amountCents),
      if (readerId != null) 'readerId': kartenleserLeser(name, readerId),
    };
    final daten = await kartenleserGeldweg(transport, name, params);
    return readSignedResponse(name, () => kartenzahlungLesen(name, daten, reference));
  }

  /// Stand der Zahlung mit [reference]. Lesen ohne Wirkung; am Server stoesst
  /// es hoechstens eine Klaerung an, die selbst idempotent ist.
  Future<CardReaderPayment> getCardReaderPayment({required String deviceId, required String reference}) async {
    const name = Aufrufe.getCardReaderPayment;
    final daten = await transport.call(name, params: {
      'deviceId': kartenleserGeraet(name, deviceId),
      'reference': kartenleserKennung(name, 'reference', reference),
    });
    return kartenzahlungLesen(name, daten, reference);
  }

  /// Bricht die Zahlung am Leser ab. Der zurueckgegebene Stand gilt, auch
  /// `successful` (die Karte war schneller).
  Future<CardReaderPayment> cancelCardReaderPayment({required String deviceId, required String reference}) async {
    const name = Aufrufe.cancelCardReaderPayment;
    final daten = await kartenleserGeldweg(transport, name, {
      'deviceId': kartenleserGeraet(name, deviceId),
      'reference': kartenleserKennung(name, 'reference', reference),
    });
    return readSignedResponse(name, () => kartenzahlungLesen(name, daten, reference));
  }

  /// Entscheidung der Kasse bei unklarer Zahlung ([decision] aus
  /// [cardReaderDecisions]): `receipt` (die Kasse behandelt sie als bezahlt)
  /// oder `discard` (verwerfen). Der Stand am Server aendert sich dadurch
  /// NICHT; die Kasse richtet sich nach dem zurueckgegebenen Stand, auch nach
  /// `discard` kann er `successful` sein (die Zahlung kam doch an).
  Future<CardReaderPayment> resolveCardReaderPayment({
    required String deviceId,
    required String reference,
    required String decision,
  }) async {
    const name = Aufrufe.resolveCardReaderPayment;
    final daten = await kartenleserGeldweg(transport, name, {
      'deviceId': kartenleserGeraet(name, deviceId),
      'reference': kartenleserKennung(name, 'reference', reference),
      'decision': kartenleserEntscheidung(name, decision),
    });
    return readSignedResponse(name, () => kartenzahlungLesen(name, daten, reference));
  }

  /// Bucht einen Teil oder die ganze Kartenzahlung [paymentReference] auf die
  /// Karte zurueck; [reference] ist die Kennung der Rueckbuchung (eine je
  /// Versuch, vor dem Senden festgehalten). [amountCents] ab 1 Cent, die
  /// Obergrenze (Rest der Zahlung) prueft der Server. `server_error` und ein
  /// unlesbarer Erfolg haben **Ausgang unklar**: mit [getCardReaderRefund] und
  /// DERSELBEN Kennung nachfragen.
  Future<CardReaderRefund> refundCardReaderPayment({
    required String deviceId,
    required String reference,
    required String paymentReference,
    required int amountCents,
  }) async {
    const name = Aufrufe.refundCardReaderPayment;
    final daten = await kartenleserGeldweg(transport, name, {
      'deviceId': kartenleserGeraet(name, deviceId),
      'reference': kartenleserKennung(name, 'reference', reference),
      'paymentReference': kartenleserKennung(name, 'paymentReference', paymentReference),
      'amountCents': rueckbuchungBetrag(name, amountCents),
    });
    return readSignedResponse(name, () => rueckbuchungLesen(name, daten, reference, zahlung: paymentReference));
  }

  /// Stand der Rueckbuchung mit [reference]. Lesen ohne Wirkung.
  Future<CardReaderRefund> getCardReaderRefund({required String deviceId, required String reference}) async {
    const name = Aufrufe.getCardReaderRefund;
    final daten = await transport.call(name, params: {
      'deviceId': kartenleserGeraet(name, deviceId),
      'reference': kartenleserKennung(name, 'reference', reference),
    });
    return rueckbuchungLesen(name, daten, reference);
  }

  /// SumUp Tap to Pay: das OAuth-Zugriffstoken fuer das Geraet selbst (nur der
  /// Kassenweg). Bucht nichts, zaehlt aber je Aufruf am Geraet mit — ist die
  /// Tagesgrenze erreicht, `card_sdk_token_limit`. Steht das Konto nicht auf
  /// OAuth, das Geraet nicht auf Tap to Pay oder ist es nicht freigeschaltet:
  /// `card_sdk_token_unavailable` ([cardSdkTokenReason]). Das Token nie ins Log.
  Future<CardSdkToken> getCardSdkToken({required String deviceId}) async {
    const name = Aufrufe.getCardSdkToken;
    final daten = await rufeMitDaten(transport, name, {
      'deviceId': kartenleserGeraet(name, deviceId),
    });
    return CardSdkToken.fromJson(name, daten);
  }

  /// Die Lade eines Belegs: ein nicht leerer Text, sonst wirft der Aufruf vor
  /// dem Senden (der Beleg zaehlte sonst in der falschen Lade).
  static String _ladeKennung(String name, String wert) {
    if (wert.trim().isEmpty) throw anfragefehler(name, 'drawerId muss eine Kennung sein (oder weglassen)');
    return wert;
  }

  Future<List<T>> _liste<T>(String name, String feld, T Function(Map<String, dynamic>) lesen) async {
    final daten = await transport.call(name);
    final roh = daten[feld];
    if (roh is! List) {
      // Keine Liste ist etwas anderes als eine leere Liste: „noch keine
      // Artikel angelegt" darf nicht aussehen wie „Antwort kaputt".
      throw KasseneckValidationError(name, 'Antwort enthaelt keine Liste (data.$feld fehlt)', 'response');
    }
    return [
      for (final e in roh)
        if (e is Map) lesen(Map<String, dynamic>.from(e)),
    ];
  }

  /// Ein signierender Aufruf (Verkauf, Storno): `data` kein Objekt nach
  /// gemeldetem Erfolg ist wie jede unlesbare Erfolgsantwort
  /// `response_unreadable` mit Ausgang unklar, derselbe Code wie am
  /// API-Schluessel-Weg. Alle anderen Fehler bleiben, wie sie sind.
  Future<Map<String, dynamic>> _signiertRufen(String name, {required Map<String, dynamic> params}) async {
    try {
      return await transport.call(name, params: params, timeout: signingTimeout);
    } on KasseneckHttpError catch (e) {
      if (e.reason != 'data-not-object') rethrow;
      return readSignedResponse(name, () => throw e);
    }
  }

  /// Beleg samt Belegkopf aus der Antworthuelle. Fehlt der Beleg, ist das ein
  /// Antwortfehler — nicht ein leerer Beleg, mit dem der Bildschirm dann
  /// hantieren muesste.
  KasseneckReceipt _belegAus(Map<String, dynamic> daten, String name) {
    if (daten['receipt'] is! Map) {
      throw KasseneckValidationError(name, 'Antwort enthaelt keinen Beleg (data.receipt fehlt)', 'response');
    }
    try {
      return KasseneckReceipt.fromJson(daten);
    } on KasseneckReceiptFormatError {
      // Traegt die Kennung bereits — durchreichen, nicht neu verpacken.
      rethrow;
    } catch (e) {
      // Der Beleg ist an dieser Stelle ausgestellt und signiert. Ohne die
      // Kennung bliebe nichts, womit er sich nachholen liesse, und der
      // naheliegende zweite Versuch waere ein zweiter Umsatz.
      throw KasseneckReceiptFormatError(
        'receipt',
        receiptId: _kennungAus(daten),
        causeType: e.runtimeType.toString(),
      );
    }
  }
}

/// Die Belegkennung aus einer Antworthuelle — defensiv, wirft nie.
String? _kennungAus(Map<String, dynamic> daten) {
  final beleg = daten['receipt'];
  final wert = beleg is Map ? beleg['receiptId'] : null;
  return wert is String && wert.isNotEmpty ? wert : null;
}

/// Euro-Betrag des Backends in ganze Cent. Einmal gerundet, damit sich der
/// Gleitkommafehler nicht fortpflanzt.
int _euroInCent(Object? wert) => wert is num ? (wert * 100).round() : 0;
