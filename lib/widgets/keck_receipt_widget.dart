import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:kreiseck_design/kreiseck_design.dart';
import 'package:kasseneck_api/src/vat_math.dart';
import 'package:kasseneck_api/enums/credit_card_provider.dart';
import 'package:kasseneck_api/enums/vat_rate.dart';
import 'package:kasseneck_api/enums/voucher_action.dart';
import 'package:kasseneck_api/models/kasseneck_item.dart';
import 'package:kasseneck_api/models/sumup_checkout_response.dart';
import 'package:kasseneck_api/models/kasseneck_receipt.dart';
import 'package:kasseneck_api/models/receipt_layout.dart';
import 'package:kasseneck_api/widgets/keck_receipt_sheet_widget.dart';
import 'package:kasseneck_api/services/rksv_service.dart';
import 'package:kasseneck_api/src/receipt/einzug.dart';
import 'package:kasseneck_api/src/receipt/gutschein_bon.dart';
import 'package:kasseneck_api/src/receipt/sumup_cloud.dart' show sumupCloudLines;
import 'package:qr_flutter/qr_flutter.dart';

import '../enums/voucher_type.dart';
import '../models/keck_voucher.dart';
import '../models/print_paper.dart';
import '../src/kasse/gutschein_wunsch.dart' show artOderNull;
import '../src/kasse/zusaetze.dart' show isValidAddOnAt;
import '../src/receipt/pfand_bon.dart';


/// Ein Beleg am Bildschirm. Traegt er ein vollstaendiges Zeilenmodell des
/// Servers ([KasseneckReceipt.isLayoutComplete]), zeichnet das Widget das Blatt
/// ([KeckReceiptSheetWidget]) -- dieselben Zeilen wie Bon und PDF, bei Bedarf
/// verkleinert. Sonst zeichnet es den lokalen Rueckfall aus den Belegangaben
/// (Backends vor npm 0.9.0, Layout ohne Kartenblock je Zahlung).
/// [paperColor] wird die Papierfarbe des Blatts, [qrColor] seine Schrift- und
/// QR-Farbe. Wer Zeichenzahl, Schriftgroesse oder QR-Mass selbst waehlen will,
/// nimmt [KeckReceiptSheetWidget] direkt (Druck: [PrintPaper.setReceiptSheet]).
class KeckReceiptWidget extends StatefulWidget {
  final Color paperColor;
  final Color qrColor;
  final KasseneckReceipt receipt;

  /// QR zunächst verdeckt (weichgezeichnet, nicht scannbar) zeigen; ein Tipp
  /// macht ihn lesbar. Für Bildschirme, auf denen der Beleg nur zur Kontrolle
  /// steht — der Signatur-QR gehört dem Kunden und wird erst auf Verlangen
  /// freigegeben. Vorgabe: false (wie bisher).
  final bool qrCovered;

  /// Text auf dem verdeckten QR.
  final String qrCoveredText;

  const KeckReceiptWidget({
    required this.receipt,
    this.paperColor = Colors.white10,
    this.qrColor = Colors.black,
    this.qrCovered = false,
    this.qrCoveredText = 'Antippen zum Anzeigen',
    super.key,
  });

  @override
  State<KeckReceiptWidget> createState() => _KeckReceiptWidgetState();
}

class _KeckReceiptWidgetState extends State<KeckReceiptWidget> {

  List<List<dynamic>> temp = [];

  /// Verdeckter QR aufgedeckt? (nur relevant bei [KeckReceiptWidget.qrCovered])
  bool _qrRevealed = false;

  Widget _qr() {
    final qr = QrImageView(
      data: widget.receipt.qr,
      size: 200,
      eyeStyle: QrEyeStyle(eyeShape: QrEyeShape.square, color: widget.qrColor),
      dataModuleStyle: QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: widget.qrColor),
      backgroundColor: Colors.transparent,
    );
    if (!widget.qrCovered) return qr;
    final revealed = _qrRevealed;
    return Semantics(
      button: true,
      label: revealed ? 'QR-Code verdecken' : 'QR-Code anzeigen',
      child: GestureDetector(
        key: const Key('keck-receipt-qr-toggle'),
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _qrRevealed = !_qrRevealed),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (revealed) qr else ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 6, sigmaY: 6), child: qr),
            if (!revealed)
              Text(widget.qrCoveredText, style: TextStyle(color: widget.qrColor, fontWeight: FontWeight.bold, fontSize: 12), textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Mit vollstaendigem Zeilenmodell des Servers das Blatt: nur dort stehen
    // dieselben Zeilen wie auf Bon und PDF (etwa die Zahlungen einzeln mit
    // Betrag statt „Mehrere Zahlungsarten“). Ein Layout ohne den Kartenblock
    // je Zahlung (Backend vor der Aufschluesselung) zeichnet weiter der lokale
    // Weg -- Kasse und karteck rufen das Widget genau dafuer als Rueckfall auf.
    if (widget.receipt.isLayoutComplete) return _blatt(widget.receipt.layout!);
    return receiptWidget();
  }

  // Das Blatt hat eine feste Zeichenzahl je Zeile; ist der Platz schmaler,
  // wird es kleiner gezeichnet statt Zeichen am Rand zu verlieren.
  Widget _blatt(ReceiptLayout layout) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.topCenter,
        child: KeckReceiptSheetWidget(
          layout: layout,
          logoUrl: widget.receipt.logoUrl,
          logoSize: widget.receipt.logoScale,
          brandMark: widget.receipt.showKreiseckLogo,
          paperColor: widget.paperColor,
          textColor: widget.qrColor,
          qrCovered: widget.qrCovered,
          qrCoveredText: widget.qrCoveredText,
        ),
      );

  void setTemp() {
    temp = [
      [CrossAxisAlignment.start, 'MwSt%'],
      [CrossAxisAlignment.start, 'MwSt'],
      [CrossAxisAlignment.end, 'Netto'],
      [CrossAxisAlignment.end, 'Brutto'],
    ];

    final Map<VatRate, int> bruttoByVatCents = {
      for (final VatRate key in widget.receipt.vatCategories) key: 0,
    };

    for (final KasseneckItem element in widget.receipt.items) {
      if (bruttoByVatCents.containsKey(element.vat)) {
        bruttoByVatCents[element.vat] =
            (bruttoByVatCents[element.vat] ?? 0) + element.totalCents;
      }
    }

    if (bruttoByVatCents.containsKey(VatRate.vat0)) {
      for (final KeckVoucher voucher in widget.receipt.vouchers ?? []) {
        // Ein Eintrag im 0-%-Topf steht schon als Position (oben gezaehlt).
        if (voucherStandsAsItem(voucher)) continue;
        if (voucher.action == VoucherAction.sell && artOderNull(voucher) == VoucherType.value) {
          bruttoByVatCents[VatRate.vat0] =
              (bruttoByVatCents[VatRate.vat0] ?? 0) + widget.receipt.valueVoucherSign * (voucher.valueCents ?? 0);
        }
      }
    }

    final int totalPromoVoucherValueCents = widget.receipt.totalPromoVoucherValueCents;
    final int totalAmountCents = bruttoByVatCents.values.fold(0, (sum, value) => sum + value);
    final int totalRedeemPromoVoucherUsableValueCents =
        totalPromoVoucherValueCents > totalAmountCents ? totalAmountCents : totalPromoVoucherValueCents;

    final Map<VatRate, int> promoByVatCents = {
      for (final VatRate key in widget.receipt.vatCategories) key: 0,
    };

    if (totalRedeemPromoVoucherUsableValueCents > 0 && totalAmountCents > 0) {
      int usedPromoCents = 0;

      for (final VatRate key in widget.receipt.vatCategories) {
        final int bruttoCents = bruttoByVatCents[key] ?? 0;
        final int proportionalCents =
            (totalRedeemPromoVoucherUsableValueCents * bruttoCents) ~/ totalAmountCents;
        promoByVatCents[key] = proportionalCents;
        usedPromoCents += proportionalCents;
      }

      final int remainingPromoCents = totalRedeemPromoVoucherUsableValueCents - usedPromoCents;
      if (remainingPromoCents > 0) {
        final List<VatRate> sortedKeys = [...widget.receipt.vatCategories]
          ..sort((a, b) => (bruttoByVatCents[b] ?? 0).compareTo(bruttoByVatCents[a] ?? 0));

        if (sortedKeys.isNotEmpty && (bruttoByVatCents[sortedKeys.first] ?? 0) > 0) {
          promoByVatCents[sortedKeys.first] =
              (promoByVatCents[sortedKeys.first] ?? 0) + remainingPromoCents;
        }
      }
    }

    for (VatRate key in widget.receipt.vatCategories) {
      final int bruttoCentsBeforePromo = bruttoByVatCents[key] ?? 0;
      final int promoCents = promoByVatCents[key] ?? 0;
      final int bruttoCents = bruttoCentsBeforePromo - promoCents;
      // Ganzzahlig zerlegen und die MwSt als Differenz nehmen -- getrennt aus
      // Gleitkommazahlen gerundet ging die Zeile nicht auf (39 Cent zu 20 %
      // zeigten 0,33 + 0,07 zu 0,39). Dieselbe Regel wie im JS-Zwilling.
      final int nettoCents = netCentsFromGross(bruttoCents, key.rate);
      final int mwstCents = bruttoCents - nettoCents;
      temp[0].add('${key.category} ${key.rate.toString().replaceAll('.', ',')}%');
      temp[1].add(formatCents(mwstCents));
      temp[2].add(formatCents(nettoCents));
      temp[3].add(formatCents(bruttoCents));
    }
  }

  int euroToCent(double euro) {
    return (euro * 100).round();
  }

  double centToEuro(int cent) {
    return cent / 100;
  }

  TextStyle textStyle = TextStyle(
      fontFamily: 'Courier'
  );

  Widget receiptWidget() {
    setTemp();
    final gutscheinZuordnung = voucherItemMatches(widget.receipt.items, widget.receipt.vouchers ?? const []);
    final anzeige = receiptDisplayOrder(widget.receipt.items);
    final einwegCents = singleUseDepositCents(widget.receipt.items);
    final auszahlung = returnOnlyPayoutLines(widget.receipt, formatCents: formatCents);
    final ruecknahme = returnPointLine(widget.receipt);
    return SizedBox(
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: Theme.of(context).dividerColor),
          borderRadius: BorderRadius.circular(16),
          color: widget.paperColor,
        ),
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            if (widget.receipt.logo != null)
              ...[
                Image.memory(widget.receipt.logo!),
                const SizedBox(height: 16),
              ],
            if (widget.receipt.tradeNameForHeader != null)
              Text(widget.receipt.tradeNameForHeader!, style: textStyle.copyWith(fontWeight: FontWeight.bold)),
            Text(widget.receipt.companyName, style: textStyle),
            Text(widget.receipt.street, style: textStyle),
            Text('${widget.receipt.zip} ${widget.receipt.city}', style: textStyle),
            Text(widget.receipt.taxInfo, style: textStyle),
            Text(widget.receipt.phone, style: textStyle),
            const SizedBox(height: 32),

            // Reiner Leergutbeleg: Ueberschrift unter dem Kopf.
            if (isReturnOnlyReceipt(widget.receipt))
              ...[
                Text(returnHeading, style: textStyle.copyWith(fontWeight: FontWeight.bold), textAlign: TextAlign.center),
                const SizedBox(height: 32),
              ],

            if (widget.receipt.customerDetails.isNotEmpty)
              Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Kunde:', style: textStyle),
                      Text(widget.receipt.customerDetails.first, style: textStyle),
                    ],
                  ),
                  for (int i = 1; i < widget.receipt.customerDetails.length; i++)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(),
                        Text(widget.receipt.customerDetails[i], style: textStyle),
                      ],
                    ),
                  const SizedBox(height: 32),
                ],
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Datum:', style: textStyle),
                Text(widget.receipt.readableTime, style: textStyle)
              ],
            ),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Kassen-ID:', style: textStyle),
                Text(widget.receipt.cashregisterId, style: textStyle)
              ],
            ),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Beleg-ID:', style: textStyle),
                Text(widget.receipt.receiptId, style: textStyle)
              ],
            ),
            const SizedBox(height: 32),

            // Zusatz-Kacheln: Zusaetze direkt unter ihrer Hauptposition, eingerueckt.
            // Pfand: die Pfandzeile steht als Unterzeile unter ihrer Position, nach deren Zusaetzen.
            for (final i in anzeige.order)
              ..._positionsZeilen(widget.receipt.items[i], gutscheinZuordnung[i], zusatz: isValidAddOnAt(widget.receipt.items, i) || anzeige.boundDeposit.contains(i)),
            // Betrag steht als Position (Einzweck, Leistung, 0-%-Topf): keine Zeile aus dem Eintrag.
            for (KeckVoucher voucher in (widget.receipt.vouchers??[]).where((v) => !voucherStandsAsItem(v)))
              if (voucher.action == VoucherAction.sell && artOderNull(voucher) == VoucherType.value)
                ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        // Mehrzweck mit Code (vor dem Stichtag nur als Eintrag): wie die Position im 0-%-Topf.
                        child: Text(
                            '1 x ${voucherSaleText(voucher)}',
                            style: textStyle),
                      ),
                      Text('${formatCents(widget.receipt.valueVoucherSign * (voucher.valueCents??0))} ${VatRate.vat0.category}', style: textStyle),
                    ],
                  ),
                  if (isMultiPurposeWithCode(voucher)) _einzugText(multiPurposeVatNote),
                ]
              else if (voucher.action == VoucherAction.redeem && artOderNull(voucher) == VoucherType.promo)
                ...[
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(voucher.receiptText, style: textStyle),
                      ),
                      // Am Storno-Beleg nur als Bezug, ohne Betrag (siehe subSumCents).
                      if (widget.receipt.valueVoucherSign == 1)
                        Text('-${formatCents(voucher.valueCents??0)} EUR', style: textStyle),
                    ],
                  ),
                ],

            const SizedBox(height: 32),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: temp.map((e) => Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: e[0],
                children: e.where((element) => element.runtimeType==String).map((e) => Text(e, style: textStyle)).toList(),
              )).toList(),
            ),
            // Einwegpfand liegt auf dem 0-%-Satz, ist aber kein Entgelt.
            if (einwegCents != null) _paarZeile(depositNotTaxableLabel, formatCents(einwegCents)),
            Divider(color: widget.qrColor),
            if (displayedTotalCents(widget.receipt) != widget.receipt.subSumCents)
              ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Zwischensumme', style: textStyle),
                    Text('${formatCents(widget.receipt.subSumCents)} EUR', style: textStyle)
                  ],
                ),
                // Am Storno-Beleg geht der Wert auf den Gutschein zurueck: ohne Minus.
                for (KeckVoucher voucher in widget.receipt.vouchers??[])
                  for (final z in voucherPaymentLines(voucher,
                          sign: widget.receipt.valueVoucherSign, currency: 'EUR', formatCents: formatCents) ??
                      const <VoucherBonPairLine>[])
                    _paarZeile(z.left, z.right),
                Divider(color: widget.qrColor),
              ],
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Gesamt:', style: textStyle),
                Text('${formatCents(displayedTotalCents(widget.receipt))} EUR', style: textStyle)
              ],
            ),
            // Reiner Leergutbeleg: das Pfand geht bar zurueck an den Kunden.
            if (auszahlung != null)
              for (final z in auszahlung) _paarZeile(z.left, z.right),
            // Rueckgabe als Gutschein: Zahlwege mit Betrag wie der Druck (returnPaymentLines).
            if (auszahlung == null)
              for (final z in returnPaymentLines(widget.receipt, currency: 'EUR', formatCents: formatCents) ??
                  const <VoucherBonPairLine>[])
                _paarZeile(z.left, z.right),
            // Voll vom Gutschein gedeckt: keine Zahlungsart (paymentMethodText), wie der Druck.
            if (auszahlung == null && returnPaymentLines(widget.receipt, currency: 'EUR', formatCents: formatCents) == null)
              if (paymentMethodText(widget.receipt) case final zahlungsart?)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Zahlungsart:', style: textStyle),
                  Text(zahlungsart, style: textStyle)
                ],
              ),
            const SizedBox(height: 32),
            if (widget.receipt.legalMessage.isNotEmpty)
              ...[
                for (String line in widget.receipt.legalMessage)
                  Text(line, style: textStyle, textAlign: TextAlign.center),
                const SizedBox(height: 16),
              ],
            if (widget.receipt.isSigFailed)
              ...[
                Text(RKSVService.signatureDeviceDamagedKey, style: textStyle, textAlign: TextAlign.center),
                const SizedBox(height: 16),
              ],
            _qr(),
            // Ein Block je Kartenzahlung, in Zahlungsreihenfolge -- siehe
            // KasseneckReceipt.kartenzahlungen.
            for (final karte in widget.receipt.cardPayments)
              if (karte.provider != CreditCardProvider.custom && karte.data.isNotEmpty)
                ...[
                  const SizedBox(height: 32),
                  _creditCardPart(karte.provider, karte.data, karte.paymentId),
                ],
            if (widget.receipt.thanksMessage.isNotEmpty)
              ...[
                const SizedBox(height: 16),
                for (String line in widget.receipt.thanksMessage)
                  Text(line, style: textStyle, textAlign: TextAlign.center),
              ],
            const SizedBox(height: 32),
            Text(widget.receipt.footer1, style: textStyle),
            Text(widget.receipt.footer2, style: textStyle),
            if (widget.receipt.footer3 != null)
              Text(widget.receipt.footer3!, style: textStyle),
            if (widget.receipt.footer4 != null)
              Text(widget.receipt.footer4!, style: textStyle),
            // Gemeinsame Ruecknahmestelle fuer Leergut (nur, wenn der Server sie gestempelt hat).
            if (ruecknahme != null) Text(ruecknahme, style: textStyle, textAlign: TextAlign.center),
            if (widget.receipt.showKreiseckLogo)
              ...[
                const SizedBox(height: 24),
                // Dasselbe Kasseneck-Logo wie das Blatt (KeckBelegBlattWidget)
                // und der Bon -- das alte Kreiseck-Logo mit "powered by"
                // darunter entfaellt hier ebenso wie am Drucker.
                const KdLogo(height: 20, ink: Colors.black, accent: Colors.black),
              ],
          ],
        ),
      ),
    );
  }

  /// Zeilen einer Position; eine Gutscheinposition der neuen Form wie im
  /// Server-Layout (Code, Vermerk, Rest, Grund; siehe gutschein_bon.dart).
  List<Widget> _positionsZeilen(KasseneckItem item, VoucherItemMatch? gutschein, {bool zusatz = false}) {
    final String betrag = '${formatCents(item.totalCents)} ${item.vat.category}';
    if (gutschein == null) return [_positionsZeile(item, item.name, betrag, zusatz: zusatz)];
    return [
      for (final z in voucherItemLines(item, gutschein, amount: betrag, formatCents: formatCents, currency: 'EUR'))
        switch (z) {
          VoucherBonItemLine() => _positionsZeile(item, z.name, betrag),
          VoucherBonPairLine() => _paarZeile(z.left, z.right),
          VoucherBonTextLine() => _einzugText(z.text),
        },
    ];
  }

  Widget _positionsZeile(KasseneckItem item, String name, String betrag, {bool zusatz = false}) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text('${zusatz ? '  + ' : ''}${item.quantity} x $name${item.quantity > 1 ? ' je ${formatAmount(item.singlePrice)}' : ''}', style: textStyle),
          ),
          Text(betrag, style: textStyle),
        ],
      );

  Widget _paarZeile(String links, String rechts) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(links, style: textStyle)),
          Text(rechts, style: textStyle),
        ],
      );

  /// Haengender Einzug wie im Zeichenraster: die fuehrenden Leerzeichen
  /// werden zum Abstand links, damit auch die Folgezeilen eingerueckt stehen.
  Widget _einzugText(String text) {
    final einzug = leadingIndent(text);
    if (einzug == 0) return Align(alignment: Alignment.centerLeft, child: Text(text, style: textStyle));
    final breite = (TextPainter(text: TextSpan(text: ' ' * einzug, style: textStyle), textDirection: TextDirection.ltr)..layout()).width;
    return Padding(
      padding: EdgeInsets.only(left: breite),
      child: Align(alignment: Alignment.centerLeft, child: Text(text.substring(einzug), style: textStyle)),
    );
  }

  Widget _creditCardPart(CreditCardProvider anbieter, Map<String, dynamic> daten, String? kennung) {
    try {
      switch (anbieter) {
        case CreditCardProvider.gpTomAndroid:
        case CreditCardProvider.gpTomIos:
          return _gpTomPart(daten);
        case CreditCardProvider.sumup:
          // Cloud-Zahlung (SumUp Solo): dieselben Zeilen wie der Bon, ohne Code und Endziffern kein Block.
          final cloud = sumupCloudLines(daten);
          return cloud == null ? _sumupPart(SumupCheckoutResponse.fromMap(daten)) : _sumupCloudPart(cloud);
        case CreditCardProvider.myposPro:
          return _myPosProPart(daten);
        case CreditCardProvider.hobexCloudApi:
          return _hobexApiPart(daten);
        case CreditCardProvider.hobexHps:
          return _hobexHpsPart(daten);
        case CreditCardProvider.stripe:
          return _stripePart(daten, kennung);
        case CreditCardProvider.custom:
          return Container();
      }
    } catch (_) {
      // Unerwartete/fehlende cardPaymentData darf die Beleg-Anzeige nicht crashen
      return const SizedBox.shrink();
    }
  }

  Widget _sumupCloudPart(List<({String label, String value})> zeilen) {
    if (zeilen.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('SumUp Beleg', style: textStyle.copyWith(fontWeight: FontWeight.bold)),
          ],
        ),
        for (final z in zeilen)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(z.label, style: textStyle),
              Text(z.value, style: textStyle),
            ],
          ),
      ],
    );
  }

  Widget _sumupPart(SumupCheckoutResponse sumup) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // add prowider name
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('SumUp Beleg', style: textStyle.copyWith(fontWeight: FontWeight.bold)),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Kartentyp:', style: textStyle),
            Text(sumup.cardType ?? 'Unbekannt', style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Kartennummer:', style: textStyle),
            Text('**** ${sumup.cardLastDigits ?? ''}', style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Zahlungstyp:', style: textStyle),
            Text(sumup.paymentType ?? 'n/a', style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Gesamtbetrag:'),
            Text('${sumup.amount != null ? formatAmount(sumup.amount!) : '-'} ${sumup.currency ?? ''}'),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Transaktionscode:', style: textStyle),
            Text(sumup.transactionCode ?? '-', style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Modus:', style: textStyle),
            Text(sumup.entryMode?.toUpperCase() ?? '-', style: textStyle),
          ],
        ),
      ],
    );
  }

  Widget _myPosProPart(Map<String, dynamic> data) {

    String dateTime = data['date_time'];
    String day = dateTime.substring(4, 6);
    String month = dateTime.substring(2, 4);
    String year = '20${dateTime.substring(0, 2)}';
    String hour = dateTime.substring(6, 8);
    String minute = dateTime.substring(8, 10);
    String second = dateTime.substring(10, 12);
    String formattedDate = '$day.$month.$year $hour:$minute:$second';

    bool isSignatureRequired = data['signature_required'] == true;

    return Column(
      children: [

        Text('MyPos Beleg', style: textStyle.copyWith(fontWeight: FontWeight.bold)),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('TERMINAL ID:', style: textStyle),
            Text(data['TID'] ?? '-', style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('DATUM:', style: textStyle),
            Text(formattedDate, style: textStyle),
          ],
        ),
        Text(data['application_name'], style: textStyle.copyWith(fontWeight: FontWeight.bold)),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('KARTE:', style: textStyle),
            Text(data['pan'] ?? '-', style: textStyle),
          ],
        ),
        if (isSignatureRequired)
          ...[
            const SizedBox(height: 32),
            Text('------------------', style: textStyle),
            Text('Unterschrift', style: textStyle),
          ],
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('STAN:', style: textStyle),
            Text(data['STAN']?.toString().padLeft(6, '0') ?? '-', style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('AUTH. CODE:', style: textStyle),
            Text(data['authorization_code'] ?? '-', style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('RRN:', style: textStyle),
            Text(data['reference_number'] ?? '-', style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('AID:', style: textStyle),
            Text(data['AID'] ?? '-', style: textStyle),
          ],
        ),
      ],
    );
  }

  Widget _gpTomPart(Map<String, dynamic> inquire) {
    final String transactionType = gpTomTransactionType(inquire);
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('GP Tom Beleg', style: textStyle.copyWith(fontWeight: FontWeight.bold)),
          ],
        ),
        Text('Batch: ${inquire['batchNumber']}', style: textStyle),
        Text('Receipt: ${inquire['externalTransactionID']}', style: textStyle),
        Text('TID: ${inquire['terminalID']}', style: textStyle),
        Text('${inquire['emvAid']}', style: textStyle),
        if (inquire['emvAppLable'] != null || inquire['cardDataEntry'] != null)
          Text('${inquire['emvAppLable']??''} ${inquire['cardDataEntry']??''}', style: textStyle),
        if (inquire['cardNumber'] != null)
          Text('Card Number: ${inquire['cardNumber']}', style: textStyle),
        Text('${transactionType!=''?'$transactionType ':''}Amount ${inquire['currencyCode']} ${formatGpTomAmount(inquire['amount'])}', style: textStyle.copyWith(fontWeight: FontWeight.bold)),
        Text(inquire['pinOk'] == true ? 'PIN OK' : 'PIN NOT OK', style: textStyle),
        Text('Authorization Code ${inquire['approvedCode']}', style: textStyle),
        Text('Sequence Number: ${inquire['sequenceNumber']}', style: textStyle),
      ],
    );
  }

  Widget _hobexHpsPart(Map<String, dynamic> data) {
    String v(String k) => (data[k] ?? '').toString();
    final List<List<String>> rows = [
      ['Datum:', v('date')],
      ['TID:', v('tid')],
      ['Nr.:', v('no')],
      ['Art:', v('type')],
      ['Karte:', v('cardBrand')],
      ['PAN:', v('cardNumber')],
      if (v('cardExpiry').isNotEmpty) ['Gueltig:', v('cardExpiry')],
      if (v('approvalCode').isNotEmpty) ['Genehmigung:', v('approvalCode')],
      ['RC:', v('responseCode')],
    ];
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('Hobex Beleg', style: textStyle.copyWith(fontWeight: FontWeight.bold)),
          ],
        ),
        for (final r in rows)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(r[0], style: textStyle),
              Text(r[1], style: textStyle),
            ],
          ),
      ],
    );
  }

  Widget _hobexApiPart(Map<String, dynamic> data) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('Hobex Beleg', style: textStyle.copyWith(fontWeight: FontWeight.bold)),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Datum:', style: textStyle),
            Text(data['date'], style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('TID:', style: textStyle),
            Text(data['tid'], style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Nr.:', style: textStyle),
            Text(data['no'], style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Art:', style: textStyle),
            Text(data['type'], style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Karte:', style: textStyle),
            Text(data['cardBrand'], style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('PAN:', style: textStyle),
            Text(data['cardNumber'], style: textStyle),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('RC:', style: textStyle),
            Text(data['responseCode'], style: textStyle),
          ],
        ),
        if (data['cvm'] == '1')
          ...[
            const SizedBox(height: 32),
            Text('------------------', style: textStyle),
            Text('Unterschrift', style: textStyle),
          ],
      ],
    );
  }

  Widget _stripePart(Map<String, dynamic> data, String? cardPaymentId) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('Online-Zahlung (Stripe)', style: textStyle.copyWith(fontWeight: FontWeight.bold)),
          ],
        ),
        for (final String line in stripeReceiptLines(data, cardPaymentId))
          Text(line, style: textStyle),
      ],
    );
  }
}
