/// Die Steuergruppe einer Position: im Inland der Satz, bei Umsatzsteuer eines anderen Landes Land, Satz und Befreiung.
/// Jede Gruppe rundet fuer sich. Signiert liegen alle Auslandsgruppen im Feld „Null“, zusammen mit der oesterreichischen
/// Ware zu 0 %. Zwilling von `steuerSchluessel` in `src/models/rabattgutschein.ts` (npm); nur paketintern.
library;

import '../../enums/vat_rate.dart';
import '../../models/kasseneck_item.dart';
import 'ausland_lesen.dart' show istAusland;

/// [land] ist `null` fuer Oesterreich (auch bei `vatCountry: 'AT'`); der Satz steht in Basispunkten, damit 8,1 % und
/// 4,9 % als Schluessel gleich bleiben. Zwei gleiche Gruppen sind als Record gleich.
typedef SteuerGruppe = ({String? land, int satzBp, String? befreiung});

int basispunkte(num satz) => (satz * 100).round();

/// Gruppe aus den rohen Angaben einer Zeile.
SteuerGruppe gruppeAus(num satz, String? land, String? befreiung) => istAusland(land)
    ? (land: land, satzBp: basispunkte(satz), befreiung: befreiung == null || befreiung.isEmpty ? null : befreiung)
    : (land: null, satzBp: basispunkte(satz), befreiung: null);

SteuerGruppe steuerGruppe(KasseneckItem item) => gruppeAus(item.appliedVatRate, item.vatCountry, item.vatExemption);

/// Die oesterreichische Gruppe eines Satzes.
SteuerGruppe inland(VatRate satz) => gruppeAus(satz.rate, null, null);

/// Liegt die Gruppe im signierten Feld „Null“?
bool imFeldNull(SteuerGruppe g) => g.land != null || g.satzBp == 0;

/// Feste Reihenfolge im Feld „Null“: oesterreichische Ware zu 0 %, dann Land, Satz absteigend, steuerpflichtig vor befreit.
int vergleicheGruppen(SteuerGruppe a, SteuerGruppe b) {
  final land = (a.land ?? '').compareTo(b.land ?? '');
  if (land != 0) return land;
  final satz = b.satzBp.compareTo(a.satzBp);
  return satz != 0 ? satz : (a.befreiung ?? '').compareTo(b.befreiung ?? '');
}

/// `null`, wenn die Steuerangaben der Positionen zusammenpassen, sonst der Grund; geprueft vor dem Senden. Ein Satz aus
/// [KasseneckItem.foreignVatRate] ohne Land ginge sonst still als der oesterreichische Satz [KasseneckItem.vat] hinaus.
/// Ob es Land, Satz und Befreiung gibt, entscheidet der Server.
String? auslandszeilenFehler(Iterable<KasseneckItem> items) {
  for (final item in items) {
    final satz = item.foreignVatRate;
    if (satz == null) continue;
    if (!item.isForeignTax) return 'Position "${item.name}": foreignVatRate gilt nur mit dem Land in vatCountry.';
    if (!satz.isFinite || satz < 0) return 'Position "${item.name}": foreignVatRate ist kein Steuersatz.';
  }
  return null;
}

/// `20` -> `"20"`, `4.9` -> `"4,9"`.
String satzZahl(num satz) => satz.toString().replaceAll('.', ',');

/// Satz an der Position und in der Steuertabelle eines Bons, den das Paket selbst baut (ohne Zeilenmodell des Servers).
///
/// Ohne Auslandszeile wie immer der Kategoriebuchstabe. Mit einer steht an jedem Satz das Land, auch am
/// oesterreichischen: der Buchstabe gehoert zu den oesterreichischen Saetzen (E ist der Sondersatz, nicht die 19 % in
/// Deutschland). Trinkgeld des Personals ist in keinem Land Umsatz, dort steht nur „0%“.
class SatzBeschriftung {
  SatzBeschriftung(List<KasseneckItem> items) : mitLand = items.any((p) => p.isForeignTax);

  final bool mitLand;
  final Set<SteuerGruppe> _ohneLand = {};
  final Set<SteuerGruppe> _umsatz = {};

  /// Text hinter dem Betrag der Position; merkt sich dabei, was in ihrer Gruppe liegt (fuer [inTabelle]).
  String anPosition(KasseneckItem item) {
    final gruppe = steuerGruppe(item);
    if (item.isTip && !item.isOwnerTip) {
      _ohneLand.add(gruppe);
      if (mitLand) return '${satzZahl(item.appliedVatRate)}%';
    } else {
      _umsatz.add(gruppe);
    }
    return mitLand ? _landSatz(gruppe) : item.vat.category;
  }

  /// Ein verkaufter Wertgutschein liegt im oesterreichischen Satz 0 %.
  String gutscheinVerkauf() {
    _umsatz.add(inland(VatRate.vat0));
    return mitLand ? _landSatz(inland(VatRate.vat0)) : VatRate.vat0.category;
  }

  /// Erste Spalte der Steuertabelle.
  String inTabelle(SteuerGruppe g) {
    if (!mitLand) {
      final satz = VatRate.values.firstWhere((v) => basispunkte(v.rate) == g.satzBp);
      return '${satz.category} ${satzZahl(satz.rate)}%';
    }
    return _ohneLand.contains(g) && !_umsatz.contains(g) ? '${_prozent(g)}%' : _landSatz(g);
  }

  static String _landSatz(SteuerGruppe g) => '${g.land ?? 'AT'} ${_prozent(g)}%';
  static String _prozent(SteuerGruppe g) => satzZahl(g.satzBp % 100 == 0 ? g.satzBp ~/ 100 : g.satzBp / 100);
}
