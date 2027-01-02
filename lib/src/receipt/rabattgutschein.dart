/// Was ein eingeloester Rabattgutschein (`VoucherType.promo`) an einem Beleg wirklich mindert -- dieselbe Rechnung, die
/// der Server signiert (gemeinsam/beleg-toepfe.js, rabatt-verteilung.js). Zwischensumme, Gesamt und Steuertabelle am
/// Bon kommen alle aus dieser einen Stelle, sonst zeigt der Bon andere Zahlen als der QR-Code. Zwilling von
/// `src/models/rabattgutschein.ts` im npm-Paket.
library;

import 'dart:math' show max, min;

import '../../enums/vat_rate.dart';
import '../../enums/voucher_action.dart';
import '../../enums/voucher_type.dart';
import '../../models/kasseneck_item.dart';
import '../../models/keck_voucher.dart';
import '../kasse/gutschein_wunsch.dart' show artOderNull;
import 'steuergruppe.dart';

/// Zaehlt die Position zum Entgelt, das ein Rabattgutschein mindert? Nicht: Trinkgeld fuer Mitarbeiter (durchlaufender
/// Posten; das des Inhabers ist Umsatz), Pfand und Leergut, Zahlungen auf Rechnungen.
bool istRabattfaehig(KasseneckItem item) {
  if (item.isTip) return item.isOwnerTip;
  return !item.isDeposit && !item.isDepositReturn && !item.isInvoicePayment;
}

/// `rabatt-verteilung.verteileRabatt` (Server): [rabattCents] anteilig auf [betraege], je Satz abgerundet. Den Rest
/// traegt der groesste Satz, aber nur, bis er null ist; was darueber hinausgeht, der naechstgroesste. So geht kein Satz
/// durch den Rest unter null. [betraege] in der Reihenfolge der Steuertoepfe: sie entscheidet bei Gleichstand.
List<int> verteileRabatt(List<int> betraege, int rabattCents) {
  final gesamt = betraege.fold<int>(0, (s, c) => s + c);
  final anteile = List<int>.filled(betraege.length, 0);
  if (gesamt <= 0 || rabattCents <= 0) return anteile;
  var rest = rabattCents;
  for (var i = 0; i < betraege.length; i++) {
    anteile[i] = _abgerundet(rabattCents * betraege[i], gesamt);
    rest -= anteile[i];
  }
  // `List.sort` ist in Dart nicht stabil: den Gleichstand entscheidet darum die Stelle.
  final folge = [for (var i = 0; i < betraege.length; i++) i]
    ..sort((a, b) => betraege[a] == betraege[b] ? a.compareTo(b) : betraege[b].compareTo(betraege[a]));
  for (final i in folge) {
    final dazu = min(rest, max(0, betraege[i] - anteile[i]));
    anteile[i] += dazu;
    rest -= dazu;
  }
  return anteile;
}

/// Ganzzahlig nach unten wie `Math.floor`; `~/` kuerzt bei einem negativen Satz zur Null hin. [durch] ist positiv.
int _abgerundet(int zahl, int durch) => (zahl - zahl % durch) ~/ durch;

/// Reihenfolge der Steuertoepfe am Server.
const _topfFolge = [VatRate.vat20, VatRate.vat10, VatRate.vat13, VatRate.vat0, VatRate.vat19, VatRate.vat4_9];

/// Anteil je Steuergruppe in zwei Stufen, wie am Server: zuerst auf die signierten Felder (die Auslandsgruppen zaehlen
/// zusammen mit der Ware zu 0 %), dann der Anteil des Feldes „Null“ auf seine Gruppen. Ein Feld „Null“ unter null
/// (Rabattzeile groesser als die Ware) spiegelt dieselbe Rechnung.
Map<SteuerGruppe, int> _verteileAufGruppen(Map<SteuerGruppe, int> basis, int rabattCents) {
  final nullGruppen = basis.keys.where(imFeldNull).toList()..sort(vergleicheGruppen);
  final nullCents = nullGruppen.fold<int>(0, (s, g) => s + basis[g]!);
  final feldNull = inland(VatRate.vat0);
  final felder = [
    for (final g in _topfFolge.map(inland))
      if (g == feldNull ? nullGruppen.isNotEmpty : basis.containsKey(g)) g,
  ];
  final anteile = verteileRabatt([for (final g in felder) g == feldNull ? nullCents : basis[g]!], rabattCents);
  final raus = {for (final (i, g) in felder.indexed) if (g != feldNull) g: anteile[i]};
  if (nullGruppen.isEmpty) return raus;
  final anteilNull = anteile[felder.indexOf(feldNull)];
  final vz = anteilNull < 0 ? -1 : 1;
  final imNull = verteileRabatt([for (final g in nullGruppen) vz * basis[g]!], vz * anteilNull);
  for (final (i, g) in nullGruppen.indexed) {
    raus[g] = vz * imNull[i];
  }
  return raus;
}

class Rabattwirkung {
  const Rabattwirkung._(this.gesamtCents, this.jeSatz, this._jeGutschein);

  /// Geminderter Betrag, hoechstens die rabattfaehige Summe.
  final int gesamtCents;

  /// Davon je Steuergruppe.
  final Map<SteuerGruppe, int> jeSatz;

  final Map<KeckVoucher, int> _jeGutschein;

  /// Davon dieser Gutschein, in Reihenfolge der Eintraege: der letzte zaehlt nur noch mit dem, was uebrig ist.
  int fuer(KeckVoucher gutschein) => _jeGutschein[gutschein] ?? 0;
}

/// [storno]: dort steht der Gutschein nur als Bezug, den Rabatt nimmt die Position „Gutschein-Ausgleich“ zurueck.
Rabattwirkung rabattwirkung(List<KasseneckItem> items, List<KeckVoucher>? vouchers, {required bool storno}) {
  final eingeloest = [
    if (!storno)
      for (final v in vouchers ?? const <KeckVoucher>[])
        if (v.zeroRateBucket != true && v.action == VoucherAction.redeem && artOderNull(v) == VoucherType.promo) v,
  ];
  if (eingeloest.isEmpty) return const Rabattwirkung._(0, {}, {});
  final basis = <SteuerGruppe, int>{};
  for (final item in items.where(istRabattfaehig)) {
    final gruppe = steuerGruppe(item);
    basis[gruppe] = (basis[gruppe] ?? 0) + item.totalCents;
  }
  var frei = max(0, basis.values.fold<int>(0, (s, c) => s + c));
  var gesamt = 0;
  // Nach Identitaet: zwei gleiche Eintraege sind zwei Gutscheine.
  final jeGutschein = Map<KeckVoucher, int>.identity();
  for (final v in eingeloest) {
    final cents = min(frei, max(0, v.valueCents ?? 0));
    jeGutschein[v] = cents;
    frei -= cents;
    gesamt += cents;
  }
  return Rabattwirkung._(gesamt, _verteileAufGruppen(basis, gesamt), jeGutschein);
}
