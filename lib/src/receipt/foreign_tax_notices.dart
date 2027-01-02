import '../../models/kasseneck_receipt.dart';

/// Hinweise zur Umsatzsteuer anderer Laender auf dem Bon (Fahrt ueber die Grenze): Leistungsort, Weg der Erklaerung mit der
/// Nummer des Landes, Befreiung. Wortgleich mit `src/receipt/foreign-tax-notices.ts` im npm-Paket und damit mit dem
/// Rechnungsblatt; test/foreign_tax_test.dart vergleicht jede Zeile mit dem npm-Paket. Fundstellen sind am Gesetzestext geprueft, darum hier nie einen Satz
/// aendern, ohne ihn dort zu aendern.
class _LandTexte {
  const _LandTexte(this.name, this.registriert, {this.oss, this.kleinunternehmer, this.befreit});

  final String name;
  final String registriert;
  final String? oss;

  /// Kleinunternehmer im Land; `{nummer}` ist seine Identifikationsnummer.
  final String? kleinunternehmer;

  /// Befreiung `international_transport`.
  final String? befreit;
}

const Map<String, _LandTexte> _laender = {
  'DE': _LandTexte(
    'Deutschland',
    'Die deutsche Umsatzsteuer schuldet der leistende Unternehmer (§ 13a Abs. 1 Nr. 1, § 13b Abs. 6 Nr. 2 UStG Deutschland).',
    oss: 'Die deutsche Umsatzsteuer wird über den One-Stop-Shop (OSS) erklärt.',
    kleinunternehmer: 'In Deutschland gilt die Steuerbefreiung für Kleinunternehmer (§ 19 Abs. 1 und 4 UStG Deutschland). Kleinunternehmer-Identifikationsnummer: {nummer}.',
  ),
  'IT': _LandTexte(
    'Italien',
    'Die italienische Umsatzsteuer schuldet der leistende Unternehmer.',
    oss: 'Die italienische Umsatzsteuer wird über den One-Stop-Shop (OSS) erklärt.',
    befreit: 'In Italien steuerfrei: grenzüberschreitende Personenbeförderung (Art. 49 Abs. 1 lit. a TU IVA).',
  ),
  'CH': _LandTexte(
    'Schweiz',
    'Die Schweizer Mehrwertsteuer schuldet der leistende Unternehmer.',
    befreit: 'In der Schweiz steuerbefreit: internationaler Busverkehr (Art. 43 Abs. 1 MWSTV).',
  ),
  'LI': _LandTexte(
    'Liechtenstein',
    'Die liechtensteinische Mehrwertsteuer schuldet der leistende Unternehmer.',
    befreit: 'In Liechtenstein steuerbefreit: internationaler Busverkehr (Art. 43 Abs. 1 MWSTV, LGBl. 2009 Nr. 340).',
  ),
  'SI': _LandTexte(
    'Slowenien',
    'Die slowenische Umsatzsteuer schuldet der leistende Unternehmer.',
    oss: 'Die slowenische Umsatzsteuer wird über den One-Stop-Shop (OSS) erklärt.',
  ),
  'HU': _LandTexte(
    'Ungarn',
    'Die ungarische Umsatzsteuer schuldet der leistende Unternehmer.',
    oss: 'Die ungarische Umsatzsteuer wird über den One-Stop-Shop (OSS) erklärt.',
    befreit: 'In Ungarn steuerfrei: internationale Personenbeförderung (§ 105 Áfa tv.).',
  ),
  'CZ': _LandTexte(
    'Tschechien',
    'Die tschechische Umsatzsteuer schuldet der leistende Unternehmer.',
    oss: 'Die tschechische Umsatzsteuer wird über den One-Stop-Shop (OSS) erklärt.',
    befreit: 'In Tschechien steuerfrei: Personenbeförderung über die Grenze (§ 70 ZDPH).',
  ),
  'SK': _LandTexte(
    'Slowakei',
    'Die slowakische Umsatzsteuer schuldet der leistende Unternehmer.',
    oss: 'Die slowakische Umsatzsteuer wird über den One-Stop-Shop (OSS) erklärt.',
    befreit: 'In der Slowakei steuerfrei: Personenbeförderung über die Grenze (§ 46 Abs. 2 Zákon 222/2004).',
  ),
};

/// Hinweise des Belegs, ein Text je Zeile; ohne Auslandszeile leer. Der Weg steht nur, wenn eine Position des Landes
/// steuerpflichtig ist, die Nummer bei einer Registrierung immer. Kennt das Paket ein Land noch nicht, stehen sein
/// Kennzeichen, der Leistungsort und die Nummer da. Zwilling von `foreignTaxNotices` im npm-Paket.
///
/// Das Zeilenmodell des Servers traegt diese Zeilen schon; gebraucht werden sie nur, wo ein Bon ohne es entsteht.
List<String> foreignTaxNotices(KasseneckReceipt receipt) {
  final zeilen = receipt.items.where((p) => p.isForeignTax).toList();
  final laender = {for (final p in zeilen) p.vatCountry!};
  if (laender.isEmpty) return const [];
  String name(String land) => _laender[land]?.name ?? land;
  final raus = ['Streckenanteil ${laender.map(name).join(', ')}: in Österreich nicht steuerbar (§ 3a Abs. 10 UStG 1994).'];
  for (final land in laender) {
    final t = _laender[land];
    final eintrag = receipt.foreignTax?.where((f) => f.country == land).firstOrNull;
    final nummer = eintrag?.number ?? '';
    final weg = eintrag?.method;
    final desLandes = zeilen.where((p) => p.vatCountry == land);
    if (desLandes.any((p) => p.vatExemption == null)) {
      if (weg == 'registered' && t != null) raus.add(t.registriert);
      if (weg == 'oss') raus.addAll([?t?.oss]);
      if (weg == 'small_business') raus.addAll([?t?.kleinunternehmer?.replaceAll('{nummer}', nummer)]);
    }
    if (weg == 'registered' && nummer.isNotEmpty) raus.add('Steuernummer ${name(land)}: $nummer');
    if (desLandes.any((p) => p.vatExemption == 'international_transport')) raus.addAll([?t?.befreit]);
  }
  return raus;
}
