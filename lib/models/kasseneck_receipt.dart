import 'dart:typed_data';

import 'package:kasseneck_api/models/receipt_sheet.dart' show SheetLogoSize;
import 'package:kasseneck_api/models/receipt_layout.dart';
import 'package:kasseneck_api/enums/keck_paper_size.dart';
import 'package:kasseneck_api/enums/vat_rate.dart';
import 'package:kasseneck_api/kasseneck_api.dart' show KasseneckApi, KasseneckReceiptFormatError;
import 'package:kasseneck_api/models/keck_voucher.dart';
import 'package:kasseneck_api/models/invoice_payment_ref.dart';
import 'package:kasseneck_api/models/manual_receipt.dart';
import 'package:kasseneck_api/services/logo_service.dart';
import 'package:kasseneck_api/services/printer_service.dart';
import 'package:kasseneck_api/services/rksv_service.dart';
import 'package:kasseneck_api/services/vienna_time.dart';

import '../enums/credit_card_provider.dart';
import '../enums/keck_payment_method.dart';
import '../enums/qr_print_mode.dart';
import '../src/printing/code_tables.dart' show CodeTableId;
import '../src/printing/escpos/enums.dart' show PosCutMode;
import '../src/printing/qr_groesse.dart';
import '../src/kasse/beleg_ausgaben.dart' show ReceiptOutput, ausgabenLesen;
import '../src/kasse/gutschein_wunsch.dart' show artOderNull;
import '../src/kasse/rueckgabe.dart';
import '../enums/receipt_type.dart';
import '../enums/voucher_action.dart';
import '../enums/voucher_type.dart';
import '../src/kasse/belege.dart' show ReceiptOperator;
import '../src/kasse/pfand.dart' show DepositSharedReturnPoint;
import '../src/receipt/rabattgutschein.dart' show rabattwirkung;
import '../src/receipt/sumup_cloud.dart' show isSumupCloudWithoutBlock;
import 'kasseneck_item.dart';
import '../src/receipt/ausland_lesen.dart' show auslandLesen, hinweiseLesen;
import 'foreign_tax.dart';
import 'receipt_customer.dart';
import 'registration_info.dart';
import 'keck_payment.dart';
import 'package:my_pos/enums/my_pos_print_response.dart';

class KasseneckReceipt implements Comparable<KasseneckReceipt> {
  final String receiptId;
  final ReceiptType receiptType;
  final KeckPaymentMethod paymentMethod;
  final List<KasseneckItem> items;

  List<KeckVoucher>? vouchers;
  String companyName;

  /// Geschaeftsname (Fantasiename), unter dem der Betrieb auftritt (`trade_name`,
  /// nur unter `/v3`). Steht im Kopf fett ueber [companyName]; siehe
  /// [tradeNameForHeader].
  String? tradeName;
  String phone;
  bool isSmallBusiness;

  /// UID-Nummer (`vatId`, frueher `uid`).
  String? vatId;

  /// Steuernummer (`taxNumber`, frueher `taxnr`).
  String taxNumber;
  String street;
  String zip;
  String city;
  String footer1;
  String footer2;
  String? footer3;
  String? footer4;
  List<String> legalMessage;
  List<String> thanksMessage;

  String cashregisterId;
  DateTime timeStamp;
  List<String> customerDetails;
  String turnoverCounterAES256ICM;
  String signaturePreviousReceipt;
  String certificateSerialNumber;
  String sig;
  String qr;
  /// Oesterreichische Saetze der Positionen. Eine Auslandszeile zaehlt zu [VatRate.vat0], dort liegt sie signiert.
  List<VatRate> get vatCategories {
    Set<VatRate> categories = {};
    for (KasseneckItem item in items) {
      categories.add(item.vat);
    }
    if (vouchers?.isNotEmpty??false) {
      for (KeckVoucher voucher in vouchers!) {
        if (voucher.isValid && voucher.action == VoucherAction.sell) {
          categories.add(VatRate.vat0);
        }
      }
    }
    return categories.toSet().toList();
  }
  String fullReceiptId;
  CreditCardProvider? creditCardProvider;
  String? cardPaymentId;
  Map<String, dynamic>? cardPaymentData; // you can store the card payment data here

  /// Zahlungsliste (mehrere Zahlungen je Beleg), nur vorhanden, wenn der
  /// Beleg sie traegt. Altbelege haben keine; dort gelten [paymentMethod] und
  /// die Kartenfelder. Siehe [KeckPayment].
  List<KeckPayment>? payments;
  String? logoUrl;
  bool? signatureSuccess;
  String? customProjectId;

  /// Kreiseck-Branding am Belegende ("powered by kreiseck.com") — gesteuert
  /// ueber das Firestore-Flag users/{uid}.branding.kreiseck_logo, das das
  /// Backend als Metadatum `kreiseck_logo` mitliefert.
  bool showKreiseckLogo;

  /// Groesse des Firmenlogos am Beleg (Kasse-Einstellung `logoScale` des
  /// Betriebs, vom Backend als Metadatum `logo_scale` mitgeliefert). Bon und
  /// Bildschirm setzen das Logo in dieser Stufe; fehlt sie, gilt M.
  SheetLogoSize logoScale;

  /// Zeilenmodell des Backends (Kopf/Fuß wie beim Ausstellen, Belegart-
  /// Aufdruck, Regelwerk des Belegs); null bei altem Backend.
  ReceiptLayout? layout;

  /// Zeigt das gelieferte Zeilenmodell alles, was dieser Beleg hergibt?
  ///
  /// Der Beleg wird an EINER Stelle gebaut -- im Backend, über
  /// `@kreiseck/kasseneck-api`; Druck, Bildschirm und PDF rendern nur noch.
  /// Solange aber Geräte gegen ein älteres Backend sprechen können, kann ein
  /// Layout ankommen, das weniger zeigt, als der Beleg weiß.
  ///
  /// Bekannter Fall: Kartenzahlungsblöcke. Bis Paket 0.8.0 trug das
  /// Zeilenmodell nur den Hobex-Block; GP Tom, SumUp, myPOS und Stripe
  /// fehlten. Ein Bon aus so einem Layout sähe die Zahlung nicht mehr, obwohl
  /// der Beleg die Daten mitbringt. Wer `false` bekommt, nimmt den alten
  /// Bauer.
  ///
  /// Bewusst KEIN Versionsvergleich: eine Zahl im Layout wäre eine zweite
  /// Zusage, die selbst wieder driften kann. Gefragt wird die Sache selbst.
  ///
  /// **Weg damit**, sobald kein Backend unter Paket 0.9.0 mehr im Feld ist:
  /// dann können dieser Getter, `PrintPaper.setKeckReceipt` und
  /// `KeckReceiptWidget` verschwinden, und es gibt wirklich nur einen Bauer.
  ///
  /// Mit Zahlungsliste zaehlt jeder Kartenblock aus [cardPayments]: steht
  /// derselbe Anbieter zweimal auf dem Beleg, muss sein Kopf auch zweimal im
  /// Layout stehen -- ein Paket vor der Aufschluesselung zeigte nur den Block
  /// der alten Einzelfelder, und der zweite Kartenbeleg fiele stumm weg.
  bool get isLayoutComplete {
    final ReceiptLayout? l = layout;
    if (l == null) return false;
    final Map<String, int> noetig = {};
    for (final k in cardPayments) {
      final String? ueberschrift = cardBlockHeadings[k.provider];
      if (ueberschrift != null) noetig[ueberschrift] = (noetig[ueberschrift] ?? 0) + 1;
    }
    for (final MapEntry(key: ueberschrift, value: anzahl) in noetig.entries) {
      final int vorhanden = l.lines.where((z) => z is LayoutTextLine && z.text.contains(ueberschrift)).length;
      if (vorhanden < anzahl) return false;
    }
    return true;
  }

  /// Die Kartenzahlungsbloecke dieses Belegs, in Druckreihenfolge -- Zwilling
  /// von `kartenblock` in `receipt/layout.ts` des npm-Pakets.
  ///
  /// Mit Zahlungsliste je Zahlung mit bekanntem Anbieter und Terminaldaten
  /// ein Block; zwei Karten desselben Anbieters ergeben zwei. Die alten
  /// Einzelfelder zaehlen dann nicht -- ausser bei hoechstens einer Zahlung
  /// ohne Terminaldaten neben gesetzten Altfeldern: dort traegt der alte
  /// Block, wie ohne Liste. `custom` bleibt drin (der Bauer entscheidet, dass
  /// er nichts zeigt), ein unbekannter Anbieter nicht.
  ///
  /// Eine SumUp-Zahlung ueber die Cloud-API ohne Transaktionscode und ohne
  /// Endziffern (Handbeleg einer ungeklaerten Solo-Zahlung, Rueckbuchung am
  /// Storno) hat keinen Block (`sumupCloudLines`, wie `if (block.length === 0)`
  /// im npm-Paket): sie faellt hier weg. Sonst verlangte
  /// [isLayoutComplete] eine Ueberschrift, die das Layout des Servers zu Recht
  /// nicht traegt, und der Beleg kaeme aus dem Rueckfall statt aus dem Layout.
  List<({CreditCardProvider provider, Map<String, dynamic> data, String? paymentId})> get cardPayments {
    final List<KeckPayment>? zahlungen = payments;
    final bool altfelderTragen = zahlungen != null &&
        zahlungen.length <= 1 &&
        zahlungen.every((z) => z.providerData == null) &&
        creditCardProvider != null &&
        cardPaymentData != null;
    if (zahlungen != null && zahlungen.isNotEmpty && !altfelderTragen) {
      return [
        for (final z in zahlungen)
          if (z.provider != null && z.providerData != null && !_ohneKartenblock(z.provider!, z.providerData!))
            (provider: z.provider!, data: z.providerData!, paymentId: z.providerPaymentId),
      ];
    }
    final CreditCardProvider? anbieter = creditCardProvider;
    final Map<String, dynamic>? daten = cardPaymentData;
    if (anbieter == null || daten == null || _ohneKartenblock(anbieter, daten)) return const [];
    return [(provider: anbieter, data: daten, paymentId: cardPaymentId)];
  }
  /// Beleg einer Testumgebung (Aufdruck TESTKASSE), Drahtfeld `testCashregister`.
  bool testCashregister;
  /// Produktionskonto mit Test-Signatureinheit (Aufdruck TESTSIGNATUR),
  /// Drahtfeld `testSignature`.
  bool testSignature;
  /// Kennung der eingefrorenen Kopf/Fuß-Version (`headerVersionId`).
  String? headerVersionId;

  /// Regelwerk, nach dem der Beleg ausgestellt wurde (`receipt.layoutRuleset`);
  /// fehlt bei Altbelegen.
  int? layoutRuleset;

  /// Registrierdaten fuer den Block „Prüfangaben“ (nur Nullbelege).
  RegistrationInfo? registrationInfo;

  /// Nur am Storno-Beleg: das Original (Kennung, Volltext-Kennung, Zeitpunkt).
  CancellationOf? cancellationOf;

  /// Nur am Nullbeleg: die Art (`monthly`, `annual`, `annual_replacement`,
  /// `final`, `outage_end`); bestimmt den Aufdruck (MONATSBELEG …).
  String? zeroKind;

  /// Nur an nacherfassten Belegen: der Handbeleg (siehe [ManualReceipt]).
  ManualReceipt? manualReceipt;

  /// Pfand: wurde vor Ort getrunken (Einweg entfaellt)? `null`, wenn der Beleg
  /// es nicht nennt (Antwortfeld `onPremises`).
  bool? onPremises;

  /// Pfand: die gemeinsame Ruecknahmestelle fuer Leergut, die der Server nur
  /// stempelt, wenn der Betrieb sie fuehrt (`sharedReturnPoint`); sonst `null`.
  DepositSharedReturnPoint? sharedReturnPoint;

  /// Nur am Zahlungsbeleg (Zahlung auf Rechnung, Positionen `kind: 'invoice_payment'`): je Rechnung ein
  /// Bezug, in der Reihenfolge der Positionen (gespeichert `rechnungszahlung`); sonst `null`.
  List<InvoicePaymentRef>? invoicePayments;

  /// Fahrt ueber eine Plattform (Server 2027-01): `uber`, `bolt`, `freenow` ([ridePlatforms]), spaeter auch andere
  /// Werte. `null` an direkten Fahrten und an Belegen mit den alten Zahlungsarten `uberApp` bis `boltCard`. Der
  /// Storno traegt die Plattform des Originals. Steht nicht am gedruckten Beleg und ist nicht signiert.
  String? platform;

  /// Nur an Belegen mit Umsatzsteuer anderer Laender (Fahrt ueber die Grenze): je Land, wie der Betrieb sie dort erklaert,
  /// und die Nummer, nach Land sortiert; sonst `null`. Der Server friert es beim Ausstellen ein, der Storno uebernimmt es.
  /// Nur was hier steht, macht eine Position zur Auslandszeile ([KasseneckItem.isForeignTax]).
  List<ForeignTax>? foreignTax;

  /// Der gewaehlte Kunde, wie ihn der Server beim Erstellen eingefroren hat; ein Storno traegt den
  /// des Originals. `null` an Belegen ohne Kunden.
  ReceiptCustomer? customer;

  /// Wer den Beleg ausgestellt hat (Kassen-Benutzer), vom Server eingefroren;
  /// ein Storno traegt, wer storniert hat. `null` an Belegen, die mit dem
  /// API-Schluessel des Betriebs entstanden sind. Steht nicht in der Signatur.
  ReceiptOperator? operator;

  /// Nur am Storno-Beleg: der Grund, Code aus `cancellationReasons` (englisch, wie
  /// unter `/v3`; ein unbekannter kuenftiger Code bleibt roh stehen).
  String? cancellationReason;

  /// Was von diesem Beleg schon storniert (oder gerade reserviert) ist — roh,
  /// wie das Backend es führt. Gedeutet wird es in `remainingQuantities`; hier steht es
  /// nur, damit der Storno-Dialog Reste zeigen kann, bevor er den Server fragt.
  List<Map<String, dynamic>> cancellations;

  /// Ausgaben des Belegs (`data.outputs`, nur `getReceipt` unter `/v3`): die
  /// neuesten 20, neueste zuerst; Erstdruck, Duplikat, Mail, Link oder PDF
  /// geteilt, Abrufe des Kunden. `null`, wenn die Antwort keine Liste traegt
  /// (Verkauf, gespeicherter Beleg). Nachsichtig gelesen: ein kaputter Eintrag
  /// faellt weg, der Beleg bleibt lesbar. Steht nicht in [toJson]: das
  /// Protokoll waechst neben dem Beleg weiter, eine gespeicherte Kopie waere
  /// bald veraltet.
  List<ReceiptOutput>? outputs;

  /// Nur nach einem Verkauf mit `idempotencyKey`: `true`, wenn der Server den
  /// schon signierten Beleg zu diesem Schluessel zurueckgab (Antwortfeld
  /// `replayed`; Wiederholung, kein neuer Beleg). Sonst `false`, auch beim
  /// ersten Verkauf mit Schluessel. Steht nicht in [toJson]: es beschreibt die
  /// Antwort, nicht den Beleg.
  bool replayed = false;

  /// Nur nach einem Verkauf auf einem veralteten Weg (Server 2026-11:
  /// Wertgutschein der Altform mit frei getipptem Code, `type: value`): der
  /// Hinweis des Servers (englisch, Antwortfeld `deprecation`). Der Beleg
  /// gilt; kuenftig den Gutschein als Fremdgutschein
  /// ([KeckVoucher.source] `external`) bzw. als eigenen ueber eine Sorte
  /// senden. Sonst `null`. Steht nicht in [toJson], wie [replayed].
  String? deprecation;

  /// Nur nach einem Verkauf und nur in der ersten Antwort: Hinweise zum ausgestellten Beleg (Codes in
  /// [receiptNoticeCodes]), etwa dass ein Firmenkunde eine Rechnung braucht. Der Beleg gilt. Sonst leer. Steht nicht in
  /// [toJson], wie [replayed].
  List<ReceiptNotice> notices = const [];

  KasseneckReceipt({
    required this.receiptId,
    required this.cashregisterId,
    required this.timeStamp,
    required this.items,
    required this.paymentMethod,
    required this.turnoverCounterAES256ICM,
    required this.signaturePreviousReceipt,
    required this.certificateSerialNumber,
    required this.receiptType,
    required this.sig,
    required this.qr,
    required this.companyName,
    required this.phone,
    required this.isSmallBusiness,
    required this.vatId,
    required this.taxNumber,
    required this.street,
    required this.zip,
    required this.city,
    required this.fullReceiptId,
    required this.footer1,
    required this.footer2,
    this.vouchers,
    this.tradeName,
    this.logoUrl,
    this.footer3,
    this.footer4,
    this.customerDetails = const [],
    this.legalMessage = const [],
    this.thanksMessage = const [],
    this.creditCardProvider,
    this.cardPaymentId,
    this.cardPaymentData,
    this.payments,
    this.signatureSuccess,
    this.customProjectId,
    this.showKreiseckLogo = false,
    this.logoScale = SheetLogoSize.m,
    this.layout,
    this.testCashregister = false,
    this.testSignature = false,
    this.headerVersionId,
    this.layoutRuleset,
    this.registrationInfo,
    this.cancellationOf,
    this.zeroKind,
    this.cancellationReason,
    this.cancellations = const [],
    this.manualReceipt,
    this.onPremises,
    this.sharedReturnPoint,
    this.invoicePayments,
    this.platform,
    this.foreignTax,
    this.customer,
    this.operator,
  });

  /// Geschaeftsname fuer den Belegkopf (Zwilling von `kopfGeschaeftsname` im
  /// npm-Paket): `null` auf Nullbelegen (alle Arten) und wenn er, Gross/Klein
  /// und Leerzeichen egal, dem Firmennamen gleicht – sonst stuende derselbe
  /// Name zweimal.
  String? get tradeNameForHeader {
    final name = tradeName?.trim() ?? '';
    if (name.isEmpty || receiptType.isZero) return null;
    String norm(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    return norm(name) == norm(companyName) ? null : name;
  }

  factory KasseneckReceipt.create({
    required Map<String, dynamic> receipt,
    required String? vatId,
    required String taxNumber,
    required bool isSmallBusiness,
    required String phone,
    required String companyName,
    String? tradeName,
    required String street,
    required String zip,
    required String city,
    required String footer1,
    required String footer2,
    String? logoUrl,
    String? footer3,
    String? footer4,
    required List<String> thanksMessage,
    bool showKreiseckLogo = false,
    SheetLogoSize logoScale = SheetLogoSize.m,
    ReceiptLayout? layout,
    bool testCashregister = false,
    bool testSignature = false,
    String? headerVersionId,
    RegistrationInfo? registrationInfo,
  }) {
    // Zuerst die Kennung: geht danach etwas schief, ist sie das Einzige,
    // womit sich der bereits signierte Beleg nachholen laesst.
    final String? kennung = _kennung(receipt);
    final foreignTax = auslandLesen(receipt['foreignTax']);

    return KasseneckReceipt(
      qr: _pflichttext(receipt, 'qr', kennung),
      sig: _pflichttext(receipt, 'sig', kennung),
      certificateSerialNumber: _pflichttext(receipt, 'certificateSerialNumber', kennung),
      signaturePreviousReceipt: _pflichttext(receipt, 'signaturePreviousReceipt', kennung),
      turnoverCounterAES256ICM: _pflichttext(receipt, 'turnoverCounterAES256ICM', kennung),
      paymentMethod: KeckPaymentMethod.values.firstWhere((element) => element.name == receipt['paymentMethod'], orElse: () => KeckPaymentMethod.cash),
      // Nullbelege haben keine Positionen → items kann fehlen/null sein.
      items: [
        for (final e in (receipt['items'] is List ? receipt['items'] as List : const []))
          KasseneckItem.fromJson(e, foreignTax: foreignTax),
      ],
      vouchers: receipt['vouchers'] is List
          ? [for (final e in receipt['vouchers'] as List) KeckVoucher.fromJson(e)]
          : null,
      // Server liefert Wiener Wanduhrzeit ohne Offset → in echten Zeitpunkt
      // umrechnen, sonst verrutscht der Beleg bei fremder Geräte-Zeitzone.
      timeStamp: _zeitpunkt(receipt, kennung),
      cashregisterId: _pflichttext(receipt, 'cashregisterId', kennung),
      receiptType: ReceiptType.values.firstWhere((element) => element.name == receipt['receiptType'], orElse: () => ReceiptType.standard),
      receiptId: kennung ?? (throw KasseneckReceiptFormatError('receiptId')),
      fullReceiptId: _text(receipt['fullReceiptId']),
      creditCardProvider: receipt['creditCardProvider'] != null ? CreditCardProvider.values.firstWhere((element) => element.name == receipt['creditCardProvider'], orElse: () => CreditCardProvider.custom) : null,
      cardPaymentId: receipt['cardPaymentId'] is String ? receipt['cardPaymentId'] as String : null,
      cardPaymentData: receipt['cardPaymentData'] is Map
          ? Map<String, dynamic>.from(receipt['cardPaymentData'] as Map)
          : null,
      payments: KeckPayment.listFromJson(receipt['payments']),
      customerDetails: List<String>.from(receipt['customerDetails']?.toString().split('\n')??[]),
      legalMessage: List<String>.from(receipt['legalMessage']?.toString().split('\n')??[]),
      signatureSuccess: receipt['signatureSuccess'] is bool ? receipt['signatureSuccess'] as bool : null,
      thanksMessage: thanksMessage,
      companyName: companyName,
      tradeName: tradeName,
      phone: phone,
      isSmallBusiness: isSmallBusiness,
      vatId: vatId,
      taxNumber: taxNumber,
      street: street,
      zip: zip,
      city: city,
      logoUrl: logoUrl,
      footer1: footer1,
      footer2: footer2,
      footer3: footer3,
      footer4: footer4,
      customProjectId: receipt['customProjectId'] is String ? receipt['customProjectId'] as String : null,
      cancellations: [
        for (final e in (receipt['cancellations'] as List?) ?? const [])
          if (e is Map) _stornoEintrag(e),
      ],
      showKreiseckLogo: showKreiseckLogo,
      logoScale: logoScale,
      layout: layout,
      testCashregister: testCashregister,
      testSignature: testSignature,
      headerVersionId: headerVersionId ?? _nichtLeer(receipt['headerVersionId']),
      layoutRuleset: receipt['layoutRuleset'] is num ? (receipt['layoutRuleset'] as num).toInt() : null,
      registrationInfo: registrationInfo ?? RegistrationInfo.fromJson(receipt['registrationInfo']),
      cancellationOf: CancellationOf.fromJson(receipt['cancellationOf']),
      zeroKind: _nichtLeer(receipt['zeroKind']),
      cancellationReason: _nichtLeer(receipt['cancellationReason']),
      manualReceipt: ManualReceipt.fromJson(receipt['manualReceipt']),
      onPremises: receipt['onPremises'] is bool ? receipt['onPremises'] as bool : null,
      sharedReturnPoint: DepositSharedReturnPoint.fromJson(receipt['sharedReturnPoint']),
      invoicePayments: InvoicePaymentRef.fromJsonList(receipt['invoicePayments']),
      platform: _nichtLeer(receipt['platform']),
      foreignTax: foreignTax,
      customer: ReceiptCustomer.fromJson(receipt['customer']),
      operator: ReceiptOperator.fromJson(receipt['operator']),
    );
  }


  /// Liest `data` von `createReceipt`/`getReceipt` unter `/v3` (bzw. die
  /// Form aus [toJson]): Beleg unter `receipt`, daneben Kopf und Fuss
  /// (`company`, `vatId`, `taxNumber`, …), `testCashregister`,
  /// `testSignature`, `headerVersionId`, `registrationInfo`, `logo_scale` und
  /// das Server-Layout. Die deutschen Namen aus 0.x (`uid`, `taxnr`,
  /// `testCashregister`, `logo_skala` …) liest diese Stelle nicht mehr; eine in 9.x
  /// gespeicherte Form geht vorher durch [migrateStoredReceiptJson].
  factory KasseneckReceipt.fromJson(Map<String, dynamic> json) {
    final roh = json['receipt'];
    if (roh is! Map) {
      // Ohne Belegteil gibt es auch keine Kennung — der Beleg ist von hier aus
      // nicht mehr auffindbar. Das gehoert benannt, nicht als TypeError.
      throw const KasseneckReceiptFormatError('receipt');
    }
    return KasseneckReceipt.create(
      receipt: Map<String, dynamic>.from(roh),
      isSmallBusiness: json['is_small_business'] == true,
      vatId: json['vatId'] is String ? json['vatId'] as String : null,
      taxNumber: _text(json['taxNumber']),
      phone: _text(json['phone']),
      companyName: _text(json['company']),
      tradeName: _nichtLeer(json['trade_name']),
      street: _text(json['street']),
      zip: _text(json['zip']),
      city: _text(json['city']),
      footer1: _text(json['footer1']),
      footer2: _text(json['footer2']),
      footer3: json['footer3'] is String ? json['footer3'] as String : null,
      footer4: json['footer4'] is String ? json['footer4'] as String : null,
      logoUrl: json['logo_url'] is String ? json['logo_url'] as String : null,
      thanksMessage: List<String>.from(json['thanks_message']?.toString().split(r'\n')??[]),
      showKreiseckLogo: json['kreiseck_logo'] == true,
      logoScale: SheetLogoSize.fromCode(json['logo_scale'] is String ? json['logo_scale'] as String : null),
      layout: ReceiptLayout.fromJson(json['layout']),
      testCashregister: json['testCashregister'] == true,
      testSignature: json['testSignature'] == true,
      headerVersionId: _nichtLeer(json['headerVersionId']),
      registrationInfo: RegistrationInfo.fromJson(json['registrationInfo']),
    )
      ..outputs = ausgabenLesen(json['outputs'])
      // Nur genau true: ein anderer Wert ist keine Aussage des Servers.
      ..replayed = json['replayed'] == true
      // Nur ein nicht leerer Text: ohne Hinweis bleibt das Ergebnis wie bisher.
      ..deprecation = json['deprecation'] is String && (json['deprecation'] as String).isNotEmpty ? json['deprecation'] as String : null
      ..notices = hinweiseLesen(json['notices']);
  }

  // Nur die Beleg-Daten (ohne Firma/Metadaten)
  Map<String, dynamic> toReceiptJson() {
    return {
      'qr': qr,
      'sig': sig,
      'certificateSerialNumber': certificateSerialNumber,
      'signaturePreviousReceipt': signaturePreviousReceipt,
      'turnoverCounterAES256ICM': turnoverCounterAES256ICM,
      'paymentMethod': paymentMethod.name,
      'items': items.map((e) => e.toJson()).toList(),
      'vouchers': vouchers?.map((e) => e.toJson()).toList(),
      'timeStamp': timeStamp.toUtc().toIso8601String(),
      'cashregisterId': cashregisterId,
      'receiptType': receiptType.name,
      'receiptId': receiptId,
      'fullReceiptId': fullReceiptId,
      'creditCardProvider': creditCardProvider?.name,
      'cardPaymentId': cardPaymentId,
      'cardPaymentData': cardPaymentData,
      if (payments != null) 'payments': [for (final p in payments!) p.toJson()],
      'customerDetails': customerDetails.join('\n'),
      'legalMessage': legalMessage.join('\n'),
      'signatureSuccess': signatureSuccess,
      'customProjectId': customProjectId,
      'headerVersionId': ?headerVersionId,
      'layoutRuleset': ?layoutRuleset,
      'registrationInfo': ?registrationInfo?.toJson(),
      'cancellationOf': ?cancellationOf?.toJson(),
      'zeroKind': ?zeroKind,
      'cancellationReason': ?cancellationReason,
      if (cancellations.isNotEmpty) 'cancellations': cancellations,
      'manualReceipt': ?manualReceipt?.toJson(),
      'onPremises': ?onPremises,
      'sharedReturnPoint': ?sharedReturnPoint?.toJson(),
      if (invoicePayments != null) 'invoicePayments': [for (final b in invoicePayments!) b.toJson()],
      'platform': ?platform,
      if (foreignTax != null && foreignTax!.isNotEmpty) 'foreignTax': [for (final f in foreignTax!) f.toJson()],
      'customer': ?customer?.toJson(),
      'operator': ?operator?.toJson(),
    };
  }

// Nur die Metadaten (Firma, Adresse, etc.)
  Map<String, dynamic> toMetadataJson() {
    return {
      'is_small_business': isSmallBusiness,
      'vatId': vatId,
      'taxNumber': taxNumber,
      'phone': phone,
      'company': companyName,
      'trade_name': ?tradeName,
      'street': street,
      'zip': zip,
      'city': city,
      'footer1': footer1,
      'footer2': footer2,
      'footer3': footer3,
      'footer4': footer4,
      'logo_url': logoUrl,
      'thanks_message': thanksMessage.join(r'\n'),
      'kreiseck_logo': showKreiseckLogo,
      'logo_scale': logoScale.code,
      'testCashregister': testCashregister,
      'testSignature': testSignature,
      'headerVersionId': ?headerVersionId,
      'registrationInfo': ?registrationInfo?.toJson(),
    };
  }

// Kombiniert – für lokale Speicherung (Isar), in der Form von `/v3`;
// [KasseneckReceipt.fromJson] liest sie zurueck.
  Map<String, dynamic> toJson() {
    return {
      'receipt': toReceiptJson(),
      ...toMetadataJson(),
      'layout': ?layout?.toJson(),
    };
  }

  factory KasseneckReceipt.fromMetadata(Object? receipt, Map<String, dynamic> metadata) {
    if (receipt is! Map) {
      throw const KasseneckReceiptFormatError('receipt');
    }
    return KasseneckReceipt.create(
      receipt: Map<String, dynamic>.from(receipt),
      vatId: metadata['vatId'] is String ? metadata['vatId'] as String : null,
      taxNumber: _text(metadata['taxNumber']),
      isSmallBusiness: metadata['is_small_business'] == true,
      phone: _text(metadata['phone']),
      companyName: _text(metadata['company']),
      tradeName: _nichtLeer(metadata['trade_name']),
      street: _text(metadata['street']),
      zip: _text(metadata['zip']),
      city: _text(metadata['city']),
      footer1: _text(metadata['footer1']),
      footer2: _text(metadata['footer2']),
      footer3: metadata['footer3'] is String ? metadata['footer3'] as String : null,
      footer4: metadata['footer4'] is String ? metadata['footer4'] as String : null,
      logoUrl: metadata['logo_url'] is String ? metadata['logo_url'] as String : null,
      thanksMessage: List<String>.from(metadata['thanks_message']?.toString().split(r'\n')??[]),
      showKreiseckLogo: metadata['kreiseck_logo'] == true,
      logoScale: SheetLogoSize.fromCode(metadata['logo_scale'] is String ? metadata['logo_scale'] as String : null),
    );
  }

  /// Pflichtangaben nach § 132a Abs. 3 BAO, die auf diesem Beleg **fehlen** —
  /// leer, solange er vollstaendig ist. Feldnamen wie in der Antwort
  /// (`'company'`), nie deren Werte.
  ///
  /// Warum ein abgeleitetes Merkmal und kein Wurf: der Beleg ist an dieser
  /// Stelle bereits signiert und in der Kette. Ihn wegen einer fehlenden
  /// Kopfzeile zu verwerfen kostet genau den Beleg, den die
  /// Belegerteilungspflicht verlangt — dieselbe Abwaegung, die weiter unten
  /// die Grenze zwischen Signatur und Zierde zieht. Er darf aber auch nicht
  /// stumm bleiben: bis hierher entstand aus einem fehlenden `company` ein
  /// Pflichtbeleg mit **leerer erster Zeile**, ohne jedes Signal.
  ///
  /// Als Ableitung statt als gespeichertes Feld, damit die Aussage auf jedem
  /// Bauweg gilt — [KasseneckReceipt.create], [fromJson], [fromMetadata], der
  /// Konstruktor selbst und ein aus Isar zurueckgelesener Beleg — und damit
  /// sie nicht veraltet, wenn der Kopf nachgetragen wird.
  ///
  /// **Nur die Bezeichnung des leistenden Unternehmers** steht hier: `taxNumber`,
  /// Anschrift und Fusszeilen sind auf einem Beleg keine Pflichtangaben (erst
  /// auf einer Rechnung nach § 11 UStG). Die Signatur- und Identitaetsfelder
  /// laufen weiter ueber `_pflichttext` und werfen.
  List<String> get missingMandatoryFields => [
        // § 132a Abs. 3 Z 1 BAO: eindeutige Bezeichnung des liefernden oder
        // leistenden Unternehmers.
        if (companyName.trim().isEmpty) 'company',
      ];

  /// `false`, wenn dem Beleg eine Pflichtangabe fehlt — siehe
  /// [missingMandatoryFields].
  bool get hasMandatoryFields => missingMandatoryFields.isEmpty;

  String get downloadUrl => '${KasseneckApi.downloadBaseUrl}/$fullReceiptId';

  /// Beleg-Zeit in Wiener Zeit (RKSV-Zeitzone), unabhängig von der Geräte-Zeitzone.
  String get readableTime {
    final t = ViennaTime.toWallClock(timeStamp);
    return '${t.day.toString().padLeft(2, '0')}.${t.month.toString().padLeft(2, '0')}.${t.year} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
  }

  /// Vorzeichen der Wertgutscheine an diesem Beleg: am Storno-Beleg -1, sonst 1.
  ///
  /// Das Backend spiegelt Wertgutscheine beim Vollstorno mit UNVERAENDERTER
  /// `action` und positivem Wert (storno-core.stornoVouchers); der Fluss dreht
  /// sich am Storno um (zahlungen-core.wertgutscheinFlussCents, hier
  /// `receiptDueCents`): ein verkaufter Gutschein wird zurueckgezahlt, ein
  /// eingeloester mindert die Rueckzahlung.
  int get valueVoucherSign => receiptType == ReceiptType.cancellation ? -1 : 1;

  /// Zwischensumme in **Cent** (exakte Integer-Arithmetik, keine Gleitkommafehler).
  /// Am Storno-Beleg zaehlen Wertgutscheine mit umgekehrtem Vorzeichen
  /// ([valueVoucherSign]), und ein gespiegelter Promo-Gutschein mindert
  /// nichts: den Rabatt nimmt der Server dort ueber Ausgleichspositionen
  /// (`kind: 'discount'`) zurueck, und belegToepfe verteilt einen Promo-Eintrag
  /// nur auf eine positive Topfsumme, die ein Storno nie hat.
  ///
  /// Ein eingeloester Promo-Gutschein mindert hoechstens das Entgelt des Betriebs, nie das Trinkgeld fuer Mitarbeiter
  /// oder Pfand -- genau wie am signierten Beleg.
  ///
  /// Gutscheine der neuen Form (Spec 2026-10-14): ihr Betrag steht als Position
  /// (`kind: 'voucher'` bei Einzweck/Leistung, `'voucher_float'` im 0-%-Topf)
  /// und zaehlt hier schon mit den Positionen. Ein Eintrag mit
  /// [KeckVoucher.zeroRateBucket] (Server `imNullTopf`) zaehlt darum nicht noch
  /// einmal -- sonst stuende der Betrag doppelt am Bon (Vorfall 16.10.2026:
  /// Verkauf ueber 30 € mit „Gesamt 60,00“). Einzweck/Leistung tragen keinen
  /// Fluss. Zwilling von `receiptSubSumCents` (npm 1.12.0).
  int get subSumCents {
    int cents = 0;
    for (KasseneckItem item in items) {
      cents += item.totalCents;
    }
    for (KeckVoucher voucher in vouchers??[]) {
      if (voucher.zeroRateBucket == true) continue;
      if (voucher.action == VoucherAction.sell && artOderNull(voucher) == VoucherType.value) {
        cents += valueVoucherSign * (voucher.valueCents ?? 0);
      }
    }
    return cents - rabattwirkung(items, vouchers, storno: valueVoucherSign == -1).gesamtCents;
  }

  /// Gesamtsumme in **Cent** (exakte Integer-Arithmetik); eingeloeste
  /// Wertgutscheine mindern sie, am Storno-Beleg erhoehen sie sie. Zwilling
  /// von zahlungen-core.wertgutscheinFlussCents: eine Auszahlung eines
  /// Wertgutscheins ohne [KeckVoucher.zeroRateBucket] mindert wie eine
  /// Einloesung; mit `zeroRateBucket` steht sie als Position und zaehlt nur dort.
  int get sumCents {
    int cents = subSumCents;
    for (KeckVoucher voucher in vouchers??[]) {
      if (voucher.zeroRateBucket == true || artOderNull(voucher) != VoucherType.value) continue;
      if (voucher.action == VoucherAction.redeem || voucher.action == VoucherAction.payout) {
        cents -= valueVoucherSign * (voucher.valueCents ?? 0);
      }
    }
    return cents;
  }

  /// Zwischensumme in Euro (Anzeige — fuer Arithmetik [subSumCents] nutzen).
  double get subSum => subSumCents / 100;

  /// Gesamtsumme in Euro (Anzeige — fuer Arithmetik [sumCents] nutzen).
  double get sum => sumCents / 100;

  @override
  int compareTo(KasseneckReceipt other) {
    return other.timeStamp.compareTo(timeStamp);
  }

  @override
  int get hashCode => receiptId.hashCode;

  Uint8List? get logo => LogoService.getLogoBytes(logoUrl);

  @override
  bool operator ==(Object other) {
    if (other is KasseneckReceipt) {
      return receiptId == other.receiptId;
    }
    return false;
  }

  Future init() => LogoService.loadLogo(logoUrl);

  Future<PrintResponse> printReceiptMyPos() => KeckPrinterService.printReceiptMypos(this);
  Future printReceiptWifi() => KeckPrinterService.printReceiptWifi(this);
  Future printReceiptBluetooth(
          {QrPrintMode qrMode = QrPrintMode.imageRaster,
          QrModuleSize qrModuleSize = QrModuleSize.auto}) =>
      KeckPrinterService.printReceiptBluetooth(this, qrMode: qrMode, qrModuleSize: qrModuleSize);

  Future<List<Uint8List>> getPrintBytes(
          {required KeckPaperSize paperSize,
          QrPrintMode qrMode = QrPrintMode.imageRaster,
          QrModuleSize qrModuleSize = QrModuleSize.auto,
          CodeTableId? codeTable,
          bool cut = true,
          PosCutMode cutMode = PosCutMode.full}) =>
      KeckPrinterService.getBytesFromReceipt(this, paperSize,
          qrMode: qrMode, qrModuleSize: qrModuleSize, codeTable: codeTable, cut: cut, cutMode: cutMode);

  bool get isSigFailed => !RKSVService.isSigSuccess(sig);

  String get taxInfo => (vatId?.isNotEmpty ?? false) ? vatId! : taxNumber;

  /// Summe der eingeloesten Promo-Gutscheine in **Cent** (exakt), zum Nennwert. Was sie am Beleg wirklich mindern,
  /// kann kleiner sein: nie mehr als das Entgelt, siehe [subSumCents].
  int get totalPromoVoucherValueCents {
    int cents = 0;
    for (KeckVoucher voucher in vouchers??[]) {
      if (voucher.action == VoucherAction.redeem && artOderNull(voucher) == VoucherType.promo) {
        cents += voucher.valueCents ?? 0;
      }
    }
    return cents;
  }

  /// Summe der eingeloesten Promo-Gutscheine in Euro (Anzeige).
  double get totalPromoVoucherValue => totalPromoVoucherValueCents / 100;

  /// Trinkgeld-Positionen dieses Belegs.
  ///
  /// Die Positionen sind die Wahrheit — das Backend fuehrt am Belegdokument
  /// zwar ein abgeleitetes `tipCents`, gerechnet wird hier aber aus dem, was
  /// auch signiert wurde.
  List<KasseneckItem> get tipItems => items.where((item) => item.isTip).toList(growable: false);

  /// Trinkgeld gesamt in **Cent**. Auf einem Storno negativ.
  int get tipCents {
    int cents = 0;
    for (final item in tipItems) {
      cents += item.totalCents;
    }
    return cents;
  }

  /// Trinkgeld an Mitarbeiter in **Cent** — durchlaufender Posten, kein Umsatz
  /// des Betriebs. Bei Kartenzahlung ist das der Betrag, der weitergegeben
  /// werden muss.
  int get staffTipCents {
    int cents = 0;
    for (final item in tipItems) {
      if (!item.isOwnerTip) cents += item.totalCents;
    }
    return cents;
  }

  /// Trinkgeld an den Inhaber in **Cent** — Entgelt, in [sumCents] und in der
  /// USt-Bemessung enthalten.
  int get ownerTipCents {
    int cents = 0;
    for (final item in tipItems) {
      if (item.isOwnerTip) cents += item.totalCents;
    }
    return cents;
  }

  /// Trinkgeld gesamt in Euro (Anzeige — fuer Arithmetik [tipCents] nutzen).
  double get tip => tipCents / 100;
}

// ── Antwort lesen ───────────────────────────────────────────────────────────
//
// Jede Antwort von aussen ist fremd. Bis 5.0.0 wurden die `dynamic`-Werte hier
// ungeprueft an nicht nullbare Felder zugewiesen: ein einziges fehlendes Feld
// erzeugte einen `TypeError` NACH der Signatur, und mit der verworfenen
// Antwort ging die Kennung verloren — es blieb nichts zum Nachholen.
//
// Die Grenze verlaeuft zwischen zwei Arten von Feldern:
//
// * **Signatur und Identitaet** (`receiptId`, `cashregisterId`, `timeStamp`,
//   `qr`, `sig`, `certificateSerialNumber`, `signaturePreviousReceipt`,
//   `turnoverCounterAES256ICM`) — hier wird nichts erfunden. Ein Ersatzwert
//   waere keine Toleranz, sondern eine Behauptung ueber RKSV-Daten. Fehlt
//   eines, wirft [KasseneckReceiptFormatError] **mit der Kennung**, sofern sie
//   in der Antwort stand.
// * **Kopf- und Fusszeilen** (Firma, Anschrift, Steuerangabe, Fusszeilen) —
//   rein darstellend. `null` und `''` drucken gleich. Hier zu werfen hiesse,
//   einen signierten Beleg wegen einer fehlenden Fusszeile zu verlieren; das
//   ist die teurere Verwechslung.

/// Zeigt der Kartenblock dieser Zahlung nichts? Siehe
/// [KasseneckReceipt.cardPayments].
bool _ohneKartenblock(CreditCardProvider anbieter, Map<String, dynamic> daten) =>
    anbieter == CreditCardProvider.sumup && isSumupCloudWithoutBlock(daten);

/// Die Belegkennung aus einer rohen Belegantwort. Wirft nie.
String? _kennung(Map<String, dynamic> receipt) {
  final wert = receipt['receiptId'];
  return wert is String && wert.isNotEmpty ? wert : null;
}

/// Ein Pflichtfeld des Belegs. Leer ist erlaubt, fehlend oder falsch getippt
/// nicht — genau diese beiden Faelle gaben bisher den rohen `TypeError`.
String _pflichttext(Map<String, dynamic> receipt, String feld, String? kennung) {
  final wert = receipt[feld];
  if (wert is String) return wert;
  throw KasseneckReceiptFormatError(feld, receiptId: kennung);
}

DateTime _zeitpunkt(Map<String, dynamic> receipt, String? kennung) {
  final roh = _pflichttext(receipt, 'timeStamp', kennung);
  try {
    return ViennaTime.parseServerTimeStamp(roh);
  } on FormatException {
    throw KasseneckReceiptFormatError('timeStamp', receiptId: kennung);
  }
}

/// Ein rein darstellendes Textfeld — siehe die Grenze oben.
String _text(Object? wert) => wert is String ? wert : '';

/// Ein Text, der nur zaehlt, wenn er nicht leer ist.
String? _nichtLeer(Object? wert) => wert is String && wert.isNotEmpty ? wert : null;

/// Ein Eintrag aus `cancellations[]`, roh wie vom Backend – nur die
/// Rueckgabe-Wahl je Position wird gelesen wie im JS-Zwilling (`leseStorno`):
/// ein Wert ausserhalb von `returnDispositions` faellt weg.
Map<String, dynamic> _stornoEintrag(Map eintrag) {
  final raus = Map<String, dynamic>.from(eintrag);
  final positionen = raus['items'];
  if (positionen is List) {
    raus['items'] = [
      for (final p in positionen)
        if (p is Map && p.containsKey('returnDisposition') && !isReturnDisposition(p['returnDisposition']))
          Map<String, dynamic>.from(p)..remove('returnDisposition')
        else
          p,
    ];
  }
  return raus;
}

/// Rueckgabe-Wahl innen (gespeichert, deutsch) -> aussen; Zwilling von
/// `_RUECKGABE_NACH_AUSSEN` in `stored/draht.ts` (Katalog `RUECKGABE`).
const Map<Object?, String> _rueckgabeNachAussen = {'lager': 'restock', 'defekt': 'defective', 'entsorgt': 'disposed'};

/// Interne Belegfelder, die keine Antwort traegt: der Lager-Standort der
/// Kasse, den das Backend fuer die Lagerbuchung an den Beleg kopiert
/// (Zwilling von `INTERNE_BELEG_FELDER` in `stored/draht.ts`).
const List<String> _interneBelegFelder = ['lagerStandortId'];

/// Positionen mit `rueckgabe` -> `returnDisposition` an derselben Stelle
/// (Zwilling von `rueckgabeUmbenennen`): ein Wert ausserhalb des Katalogs
/// faellt weg, ein schon englischer Schluessel gewinnt. Kopiert, veraendert
/// die Eingabe nie.
Object? _zeilenMitRueckgabe(Object? positionen) {
  if (positionen is! List) return positionen;
  return [
    for (final p in positionen)
      if (p is Map && p.containsKey('rueckgabe'))
        {
          for (final MapEntry(:key, :value) in p.entries)
            if (key != 'rueckgabe')
              '$key': value
            else if (!p.containsKey('returnDisposition') && _rueckgabeNachAussen[value] != null)
              'returnDisposition': _rueckgabeNachAussen[value],
        }
      else
        p,
  ];
}

/// Pfand und Zusatz in der gespeicherten Form -> `/v3` an den Positionen
/// (Zwilling von `stored/vokabular.ts`): `kind` `pfand`/`pfand_rueckgabe` ->
/// `deposit`/`deposit_return`, `pfandartId` -> `depositTypeId`, `pfandZu` ->
/// `depositFor`, `pfandArt` `einweg`/`mehrweg` -> `depositKind`
/// `single_use`/`reusable`, `jeStueck` -> `perUnit`, `eigen` -> `ownFilling`,
/// `zusatzZu` -> `addOnOf`, dazu die Betraege eines Stornos (Teilerstattung,
/// schon Erstattetes, Rabattanteil) und Land und Befreiung einer Fahrt ueber die
/// Grenze. Ein schon englischer Schluessel gewinnt; kopiert,
/// veraendert die Eingabe nie.
const Map<String, String> _positionNamen = {
  'zusatzZu': 'addOnOf',
  'pfandartId': 'depositTypeId',
  'pfandZu': 'depositFor',
  'pfandArt': 'depositKind',
  'jeStueck': 'perUnit',
  'eigen': 'ownFilling',
  'teilbetragZu': 'partialRefundOf',
  'betragCents': 'amountCents',
  'ausgleichCents': 'alreadyRefundedCents',
  'rabattCents': 'discountCents',
  'steuerLand': 'vatCountry',
  'befreiung': 'vatExemption',
};
const Map<Object?, String> _pfandArtNachAussen = {'einweg': 'single_use', 'mehrweg': 'reusable'};
/// Wege in `steuerAusland`, innen -> aussen (Zwilling von `_WEGE_NACH_AUSSEN` in `stored/draht.ts`).
const Map<Object?, String> _wegNachAussen = {
  'registriert': 'registered', 'oss': 'oss', 'kleinunternehmer': 'small_business', 'befreit': 'exempt', 'unbekannt': 'unknown',
};
const Map<Object?, String> _pfandKindNachAussen = {'pfand': 'deposit', 'pfand_rueckgabe': 'deposit_return'};

Object? _zeilenMitPfand(Object? positionen) {
  if (positionen is! List) return positionen;
  return [
    for (final p in positionen)
      if (p is Map && (p.keys.any(_positionNamen.containsKey) || _pfandKindNachAussen.containsKey(p['kind'])))
        _positionMitPfand(p)
      else
        p,
  ];
}

Map<String, dynamic> _positionMitPfand(Map p) {
  final raus = <String, dynamic>{};
  for (final MapEntry(:key, :value) in p.entries) {
    final neu = _positionNamen['$key'];
    // Ein englischer Schluessel an derselben Position gewinnt.
    if (neu != null && p.containsKey(neu)) continue;
    var wert = value;
    if (key == 'kind') wert = _pfandKindNachAussen[value] ?? value;
    if (key == 'pfandArt') wert = _pfandArtNachAussen[value] ?? value;
    raus[neu ?? '$key'] = wert;
  }
  return raus;
}

/// Bringt einen Beleg in der gespeicherten Form von 9.x (`toJson` mit 0.x-
/// Namen: `uid`, `taxnr`, `logo_skala`, `testCashregister`, `testSignatur`, `kopfId`,
/// Layout mit `regelwerk`/`ton`; an Storno-Zeilen und in `cancellations[]`
/// `rueckgabe` statt `returnDisposition`, dazu `lagerStandortId`, das wegfaellt)
/// in die Form von `/v3`, die
/// [KasseneckReceipt.fromJson] liest. Fuer lokale Ablagen, die das Update
/// ueberleben muessen: gelesen wird migriert, verworfen wird nichts. Schon
/// englische Schluessel bleiben, wie sie sind; ein englischer Schluessel
/// gewinnt immer gegen seinen deutschen Vorgaenger. [stored] bleibt unberuehrt.
///
/// Das Layout geht durch [storedLayoutJson]: ist es nicht ganz lesbar, fehlt
/// es im Ergebnis, und die Kasse baut den Beleg selbst.
Map<String, dynamic> migrateStoredReceiptJson(Map<String, dynamic> stored) {
  final neu = Map<String, dynamic>.from(stored);
  const namen = {
    'uid': 'vatId',
    'taxnr': 'taxNumber',
    'logo_skala': 'logo_scale',
    'testKasse': 'testCashregister',
    'testSignatur': 'testSignature',
    'kopfId': 'headerVersionId',
  };
  for (final MapEntry(key: vorher, value: nachher) in namen.entries) {
    if (!neu.containsKey(vorher)) continue;
    final wert = neu.remove(vorher);
    neu.putIfAbsent(nachher, () => wert);
  }
  // Lager (wie `./stored` im JS-Paket ab 1.2.0): der Standort der Kasse ist
  // ein internes Feld, `rueckgabe` heisst aussen `returnDisposition` – an den
  // Positionen und in `cancellations[]`.
  for (final feld in _interneBelegFelder) {
    neu.remove(feld);
  }
  if (neu['items'] is List) neu['items'] = _zeilenMitPfand(_zeilenMitRueckgabe(neu['items']));
  if (neu['cancellations'] is List) {
    neu['cancellations'] = [
      for (final c in neu['cancellations'] as List)
        if (c is Map && c['items'] is List) {...c, 'items': _zeilenMitPfand(_zeilenMitRueckgabe(c['items']))} else c,
    ];
  }
  // Pfand am Beleg: `vorOrt` -> `onPremises`, `pfandStelle {name, adresse}` ->
  // `sharedReturnPoint {name, address}`.
  if (neu.containsKey('vorOrt')) {
    final wert = neu.remove('vorOrt');
    neu.putIfAbsent('onPremises', () => wert);
  }
  if (neu.containsKey('pfandStelle')) {
    final stelle = neu.remove('pfandStelle');
    if (!neu.containsKey('sharedReturnPoint')) {
      neu['sharedReturnPoint'] = stelle is Map ? _umbenannt(stelle, const {'adresse': 'address'}) : stelle;
    }
  }
  // Umsatzsteuer anderer Laender: `steuerAusland {DE: {weg, nummer}}` -> die Liste `foreignTax`. Ein Land mit unbekanntem
  // Weg bleibt stehen, sonst zaehlte seine Position als oesterreichisch.
  final ausland = neu.remove('steuerAusland');
  if (ausland is Map && ausland.isNotEmpty && !neu.containsKey('foreignTax')) {
    neu['foreignTax'] = [
      for (final land in ausland.keys.map((k) => '$k').toList()..sort())
        {
          'country': land,
          'method': _wegNachAussen[ausland[land] is Map ? (ausland[land] as Map)['weg'] : null] ?? 'unknown',
          if (ausland[land] is Map && _nichtLeer((ausland[land] as Map)['nummer']) != null) 'number': (ausland[land] as Map)['nummer'],
        },
    ];
  }
  final pruef = neu.remove('pruefangaben');
  if (pruef is Map && !neu.containsKey('registrationInfo')) {
    neu['registrationInfo'] = {
      'cardRegisteredAt': pruef['karteRegistriertAm'],
      'cashregisterRegisteredAt': pruef['kasseRegistriertAm'],
    };
  }
  if (neu.containsKey('layout')) {
    final layout = storedLayoutJson(neu['layout']);
    // Ein halb lesbares Zeilenmodell faellt weg: ohne Layout baut die Kasse
    // den Beleg aus seinen Angaben neu (receiptLayoutFromResult), samt
    // TESTKASSE und Warnzeilen. Ein halbes gewaenne sonst immer.
    if (layout == null) {
      neu.remove('layout');
    } else {
      neu['layout'] = layout;
    }
  }
  return neu;
}

/// Ein gespeichertes Zeilenmodell (`layout`) in der Form von `/v3`, wie
/// [ReceiptLayout.fromJson] es liest. Zwilling von `fromStoredLayout` im
/// npm-Paket: nimmt die Form von 0.x bzw. 9.x (`regelwerk`, Bannerzeilen mit
/// `ton` `belegart`/`warnung`) und die Form 1.0 (`ruleset`, `tone`
/// `receipt_type`/`warning`); ein unbekannter Ton geht woertlich durch. Die
/// Schluessel werden an ihrer Stelle umbenannt, die Reihenfolge bleibt; traegt
/// ein Objekt beide Namen, gewinnt der englische.
///
/// `null`, wenn es kein ganzes Zeilenmodell ist: kein Objekt, keine oder leere
/// `lines`, eine Zeile, die kein Objekt ist, oder kein `paperSize`. Dann baut
/// der Aufrufer neu (aus Beleg und `testCashregister`/`testSignature`), und
/// TESTKASSE und die Warnzeilen stehen wieder da. [stored] bleibt unberuehrt.
///
/// Die Gegenrichtung (`toStoredLayout` im npm-Paket) gibt es hier nicht: dieses
/// Paket schreibt das Zeilenmodell nur noch in der Form 1.0
/// ([ReceiptLayout.toJson], auch an `createPrintJob` unter `/v3`), nie in der
/// inneren Form von 0.x.
Map<String, dynamic>? storedLayoutJson(Object? stored) {
  if (stored is! Map) return null;
  final zeilen = stored['lines'];
  if (zeilen is! List || zeilen.isEmpty || zeilen.any((z) => z is! Map)) return null;
  final papier = stored['paperSize'];
  if (papier is! String || papier.isEmpty) return null;
  final raus = _umbenannt(stored, const {'regelwerk': 'ruleset'});
  raus['lines'] = [
    for (final z in zeilen.cast<Map>())
      _umbenannt(z, const {'ton': 'tone'}, werte: {'ton': (w) => _tonNach10[w] ?? w}),
  ];
  return raus;
}

const Map<Object?, String> _tonNach10 = {'belegart': 'receipt_type', 'warnung': 'warning'};

/// [objekt] mit umbenannten Schluesseln an derselben Stelle; [werte] ersetzt
/// den Wert eines (alten) Schluessels.
Map<String, dynamic> _umbenannt(Map objekt, Map<String, String> namen, {Map<String, Object? Function(Object?)> werte = const {}}) {
  final raus = <String, dynamic>{};
  for (final MapEntry(:key, :value) in objekt.entries) {
    final alt = '$key';
    final neu = namen[alt] ?? alt;
    if (neu != alt && objekt.containsKey(neu)) continue;
    raus[neu] = werte[alt]?.call(value) ?? value;
  }
  return raus;
}
