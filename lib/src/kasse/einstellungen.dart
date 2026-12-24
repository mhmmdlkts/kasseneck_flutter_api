/// Kassen-Einstellungen in der Form des Drahts `/api/v3` (Nachtrag Stufe 4,
/// §11.7.2): Schluessel und Werte englisch. Zwilling von `pos/settings.ts` im
/// JS-Paket und von `functions-kasse/kasse-settings-core.js` im Backend (dort
/// mit Validator und in der inneren, deutschen Form).
///
/// Betriebsweit (`business`, am Konto) und je Gerät (`device`). Die
/// Standardwerte stehen an allen drei Stellen; die Golden-Datei
/// `fixtures/pos-settings-defaults.json` des JS-Pakets hält sie deckungsgleich.
/// Weichen sie ab, steht am Tresen ein Schalter anders als im Panel.
///
/// **Unbekannte Werte des Servers bleiben erhalten.** Kommt ein Wert, den
/// dieses Paket nicht kennt (`theme: 'sepia'`, ein neuer Wert einer neueren
/// Backend-Version), arbeitet die Kasse mit dem Standard, hält den Wert aber
/// wörtlich fest: [PosBusinessSettings.unknownValues] bzw.
/// [PosDeviceSettings.unknownValues], `toJson` gibt ihn unverändert aus, und
/// [unknownPosSettingValues] nennt die Felder. Geschrieben wird nur, was sich
/// geändert hat ([posSettingsChanges]); so bleibt der Wert am Server stehen.
///
/// **Werte der inneren Form 0.x** (`theme: 'nacht'`, `layout: 'rechts'`) fallen
/// auf den Standard zurück, nie in das englische Modell. Ein zwischengespeicherter
/// Stand der Version 9.x (`{betrieb, geraet}`, deutsche Schlüssel und Werte)
/// wird beim Lesen übersetzt ([PosSettings.fromJson]): nach dem Update geht keine
/// Einstellung verloren.
library;

import 'gutschein.dart' show PosVoucherSettings;
import 'pfand.dart' show DepositSettings;

// ------------------------------------------------------------------ Enums

/// Gemeinsame Sicht auf die Aufzählungen der Einstellungen: [value] ist der
/// Wert am Draht.
abstract interface class PosSettingValue {
  Object get value;
}

enum PosTheme implements PosSettingValue {
  clear,
  warm,
  night,
  contrast;

  @override
  String get value => name;
}

enum PosFontSize implements PosSettingValue {
  s('S'),
  m('M'),
  l('L'),
  xl('XL');

  const PosFontSize(this.value);
  @override
  final String value;
}

enum PosSettingsFontSize implements PosSettingValue {
  s('S'),
  m('M'),
  l('L');

  const PosSettingsFontSize(this.value);
  @override
  final String value;
}

/// Größe des Kürzel-Logos in der Kopfzeile der Kasse (`logoSize`).
enum PosLogoSize implements PosSettingValue {
  s('S'),
  m('M'),
  l('L');

  const PosLogoSize(this.value);
  @override
  final String value;
}

/// Größe des Bild-Logos am Beleg (`logoScale`).
enum PosLogoScale implements PosSettingValue {
  s('S'),
  m('M'),
  l('L'),
  xl('XL');

  const PosLogoScale(this.value);
  @override
  final String value;
}

/// Größe des Wasserzeichens (`watermarkScale`), getrennt vom Beleg-Logo.
enum PosWatermarkScale implements PosSettingValue {
  s('S'),
  m('M'),
  l('L'),
  xl('XL');

  const PosWatermarkScale(this.value);
  @override
  final String value;
}

enum PosWatermark implements PosSettingValue {
  off,
  login,
  everywhere;

  @override
  String get value => name;
}

/// Seite des Wasserzeichens; alt, abgelöst von `watermarkX`, bleibt fürs
/// Mischen alter Stände.
enum PosWatermarkSide implements PosSettingValue {
  left,
  center,
  right;

  @override
  String get value => name;
}

enum PosTileStyle implements PosSettingValue {
  stripe,
  full;

  @override
  String get value => name;
}

enum PosQuantity implements PosSettingValue {
  off,
  x,
  kg;

  @override
  String get value => name;
}

enum PosDiscount implements PosSettingValue {
  off,
  on;

  @override
  String get value => name;
}

/// Karte gibt es erst mit eingerichtetem Anbieter.
///
/// - `external`: ein Terminal, das die Kasse nicht anspricht. Der Kassier
///   tippt den Betrag dort selbst ein und bestätigt in der Kasse; das ist ein
///   gültiger Weg, kein Notbehelf.
/// - `gptom`: GP Tom, angesprochen über die Terminal-App auf demselben Gerät.
/// - `hobex`: Hobex HPS über die Terminal-Adresse im Kassennetz
///   ([PosDeviceSettings.terminalIp] / `terminalPort`).
/// - `sumup`: SumUp-Leser über das SumUp-SDK, nur in der Kassen-App auf
///   Android (Spec 2026-11-14-sumup-kasse). Den Affiliate Key liefert der
///   Server im Block [PosSettings.cardTerminal]. Browser-Kasse und iOS
///   kassieren damit wie `external`.
enum PosCardProvider implements PosSettingValue {
  none,
  external,
  gptom,
  hobex,
  mypos,
  stripe,
  sumup;

  @override
  String get value => name;
}

enum PosTipMode implements PosSettingValue {
  amount,
  total,
  both;

  @override
  String get value => name;
}

/// Trinkgeld-Arten, die die Kasse anbietet (`business.tipKinds`): Prozent,
/// Aufrunden (der Gast zahlt auf einen runden Betrag) und Gesamt (der Gast
/// nennt den Betrag, den er insgesamt zahlt). Dieselben Werte hat
/// `business.tipStart`, die zuerst offene Art.
enum PosTipKind implements PosSettingValue {
  percent('percent'),
  roundUp('round_up'),
  total('total');

  const PosTipKind(this.value);
  @override
  final String value;
}

/// Bar-Trinkgeld gleich behalten (`business.tipKeptMode`, 11.22.0): [ask] =
/// Schalter an der Kasse, vorbelegt mit `tipKeptByDefault`; [always]/[never] =
/// kein Schalter, die Kasse setzt die Wahl selbst. Entscheidung ueber [tipKeptFor].
///
/// Dieselben drei Stufen gelten fuer Kartentrinkgeld (`business.tipCardKeptMode`,
/// 11.28.0; npm `TIP_CARD_KEPT_MODE = TIP_KEPT_MODE`).
enum PosTipKeptMode implements PosSettingValue {
  ask,
  always,
  never;

  @override
  String get value => name;
}

/// Art einer Rabatt-Vorlage (`business.discountPresets[].kind`): Prozent oder
/// fester Betrag (gespeichert `art`: `prozent | betrag`).
enum PosDiscountPresetKind implements PosSettingValue {
  percent,
  amount;

  @override
  String get value => name;
}

/// Benannte Rabatt-Chips der Kasse: [PosDiscountPresetKind.percent] traegt
/// [percentBp] (Basispunkte, 10 % = 1000), [PosDiscountPresetKind.amount] traegt
/// [amountCents] (Cent). Der Name steht auf dem Chip und als Text der Rabattzeile
/// am Beleg; ohne Namen (`''`) bleibt die Zeile „Rabatt“. Pruefen vor dem
/// Schreiben: `checkDiscountPresets`. Zwilling von `PosDiscountPreset`.
class PosDiscountPreset {
  const PosDiscountPreset({required this.name, required this.kind, this.percentBp, this.amountCents});

  final String name;
  final PosDiscountPresetKind kind;
  final int? percentBp;
  final int? amountCents;

  Map<String, dynamic> toJson() => {
        'name': name,
        'kind': kind.value,
        if (kind == PosDiscountPresetKind.percent) 'percentBp': percentBp else 'amountCents': amountCents,
      };

  @override
  bool operator ==(Object other) =>
      other is PosDiscountPreset && other.name == name && other.kind == kind && other.percentBp == percentBp && other.amountCents == amountCents;

  @override
  int get hashCode => Object.hash(name, kind, percentBp, amountCents);

  @override
  String toString() => 'PosDiscountPreset(${toJson()})';
}

/// Breite der rechten Spalte (Korb) an diesem Geraet (`device.cartWidth`); in
/// der schmalen Ansicht ohne Wirkung.
enum PosCartWidth implements PosSettingValue {
  narrow,
  medium,
  wide;

  @override
  String get value => name;
}

/// Bildschirm wach halten an diesem Geraet (`device.keepScreenOn`):
/// [always] solange die Kasse im Vordergrund ist (auch auf dem
/// Anmeldebildschirm), [signedIn] solange jemand angemeldet ist, [never] = das
/// Geraet entscheidet.
enum PosKeepScreenOn implements PosSettingValue {
  always('always'),
  signedIn('signed_in'),
  never('never');

  const PosKeepScreenOn(this.value);

  @override
  final String value;
}

/// Woher die Kennung des Druckers an diesem Geraet stammt
/// (`device.printerIdentitySource`): [escpos] = Statusabfrage am Drucker,
/// [mdns] = Ankuendigung im Netz. Ohne Katalog: innen und aussen dieselben
/// Werte (Zwilling von `PRINTER_IDENTITY_SOURCE`).
enum PosPrinterIdentitySource implements PosSettingValue {
  escpos,
  mdns;

  @override
  String get value => name;
}

enum PosCheckoutMode implements PosSettingValue {
  page,
  panel;

  @override
  String get value => name;
}

enum PosReceiptOutput implements PosSettingValue {
  qr,
  print,
  email,
  sms,
  ask;

  @override
  String get value => name;
}

enum PosLayout implements PosSettingValue {
  right,
  left,
  fullscreen;

  @override
  String get value => name;
}

enum PosCategoryPosition implements PosSettingValue {
  top,
  left;

  @override
  String get value => name;
}

enum PosTileHeight implements PosSettingValue {
  s('S'),
  m('M'),
  l('L');

  const PosTileHeight(this.value);
  @override
  final String value;
}

/// `sdp` = Netzwerk über Epson Server Direct Print (der Drucker holt die Jobs
/// vom Backend), `network` = direkt per IP (ePOS), `bluetooth`, `usb` = Kabel,
/// `connect` = Kasseneck Connect (lokaler Agent auf dem Kassen-Rechner).
enum PosPrinterType implements PosSettingValue {
  sdp,
  network,
  bluetooth,
  usb,
  connect;

  @override
  String get value => name;
}

/// Terminal-Ansprache: direkt per IP oder über Kasseneck Connect.
enum PosTerminalVia implements PosSettingValue {
  direct,
  connect;

  @override
  String get value => name;
}

/// Art des Kartenterminals an dieser Kasse: keines oder Hobex HPS.
enum PosTerminalType implements PosSettingValue {
  none,
  hps;

  @override
  String get value => name;
}

enum PosPaperSize implements PosSettingValue {
  mm58,
  mm80;

  @override
  String get value => name;
}

enum PosCodePage implements PosSettingValue {
  cp1252('CP1252'),
  cp437('CP437');

  const PosCodePage(this.value);
  @override
  final String value;
}

enum PosCut implements PosSettingValue {
  partial,
  full,
  none;

  @override
  String get value => name;
}

/// Mit welchem Befehl der Signatur-QR auf den Bon kommt.
///
/// - [auto]: **unbestimmt**: an diesem Gerät hat noch niemand am Papier
///   entschieden. Die Vorgabe; jede Kasse bleibt dann bei ihrer bisherigen
///   Praxis (die App beim Rasterbild, die Browser-Kasse beim ESC/POS-Befehl).
///   Eine harte Vorgabe hätte den ganzen Altbestand still umgestellt: jedes
///   Gerät, das nie durch den Drucker-Wizard läuft, druckte plötzlich anders,
///   und über BLE kostet ein Rasterbild mehrere Sekunden je Bon.
/// - [raster]: der QR wird als Bild gerastert (`GS v 0`), geht durch jeden
///   Drucker, der Bilder kann.
/// - [escpos]: der native QR-Befehl (`GS ( k`), schärfer und schneller, aber
///   ältere Geräte drucken dann gar keinen QR oder Zeichensalat.
///
/// **Am Gerät und nicht am Betrieb:** welchen Befehl ein Thermodrucker
/// versteht, entscheidet das Modell an dieser einen Kasse. Und die Wahl ist
/// nicht kosmetisch: nach § 132a BAO ist der QR Teil des Belegs; im falschen
/// Modus kommt ein Bon ohne lesbare Signatur heraus, und das fällt am Tresen
/// niemandem auf.
enum PosQrMode implements PosSettingValue {
  auto,
  raster,
  escpos;

  @override
  String get value => name;
}

enum PosDrawerAutoOpen implements PosSettingValue {
  cash,
  always,
  never;

  @override
  String get value => name;
}

/// Automatisches Abmelden nach Minuten Ruhe; 0 = nie.
const List<int> posAutoLogoutMinutes = [0, 1, 5, 15, 30];

/// Wie lange die Fertig-Seite stehen bleibt, in Sekunden; 0 = bis zum Tippen.
const List<int> posDoneScreenSeconds = [0, 3, 5, 10, 15, 30, 60];

/// Deckkraft des Wasserzeichens in Prozent, bewusst Stufen.
const List<int> posWatermarkStrengths = [3, 6, 10, 16];

/// Aktionen der Kasse, die eine Taste bekommen können (Schlüssel von
/// `device.shortcuts`), Zwilling von `POS_SHORTCUT_ACTIONS`.
const List<String> posShortcutActions = [
  'checkout', 'complete', 'cancel', 'customAmount', 'cash', 'card', 'exactAmount', 'receipts', 'undoLast',
  'settings', 'logout', 'tip', 'fullscreen', 'clearTendered', 'clearCart', 'splitPayment',
  'shiftStatus', 'openDrawer', 'voucherPayout',
];

/// Tastenbelegung: Aktion -> Tasten (`Mod+F`, `Enter`, `Escape`, `F5` ...;
/// `Mod` = Cmd auf dem Mac, Strg sonst). Zwilling von `POS_SHORTCUT_DEFAULTS`.
const Map<String, List<String>> posShortcutDefaults = {
  'checkout': ['Enter'],
  'complete': ['Enter'],
  'cancel': ['Escape'],
  // Mod+F gehört dem Vollbild; Betrag frei liegt auf D.
  'customAmount': ['Mod+D'],
  'cash': ['Mod+B'],
  'card': ['Mod+K'],
  'exactAmount': ['Mod+P'],
  // Nicht Mod+E: das fängt Chrome auf dem Mac selbst ab.
  'receipts': ['Mod+J'],
  'undoLast': ['Mod+Backspace'],
  'settings': ['Mod+S'],
  'logout': ['Mod+L'],
  // Nicht Mod+T: im Browser reserviert (neuer Tab).
  'tip': ['Mod+G'],
  'fullscreen': ['Mod+F'],
  // Bewusst dieselbe Taste: die beiden leben in verschiedenen Momenten.
  'clearTendered': ['Mod+C'],
  'clearCart': ['Mod+C'],
  // Bewusst ohne Vorgabe: der Chef vergibt sie, wenn er sie braucht.
  'splitPayment': [],
  'shiftStatus': [],
  'openDrawer': [],
  'voucherPayout': [],
};

/// Aktionen, die sich eine Taste teilen dürfen (Backend `TASTEN_PAARE`),
/// Zwilling von `POS_SHORTCUT_SHARED_PAIRS`. Jede andere Doppelbelegung weist
/// der Server ab, und dieses Paket schon vor dem Senden.
const List<(String, String)> posShortcutSharedPairs = [
  ('checkout', 'complete'),
  ('clearTendered', 'clearCart'),
];

bool _darfTeilen(String a, String b) =>
    posShortcutSharedPairs.any((p) => (p.$1 == a && p.$2 == b) || (p.$1 == b && p.$2 == a));

/// Die erste Doppelbelegung einer Tastenkarte oder `null`. Geprüft wird die
/// ganze Karte, so wie der Server sie nach dem Speichern hält. Zwilling von
/// `posShortcutConflict`.
({String action, String key, String heldBy})? posShortcutConflict(Map<String, Object?> shortcuts) {
  final belegt = <String, String>{};
  for (final aktion in shortcuts.keys) {
    final tasten = shortcuts[aktion];
    if (tasten is! List) continue;
    for (final t in tasten) {
      if (t is! String) continue;
      final vorher = belegt[t];
      if (vorher != null && vorher != aktion && !_darfTeilen(vorher, aktion)) {
        return (action: aktion, key: t, heldBy: vorher);
      }
      belegt[t] = aktion;
    }
  }
  return null;
}

/// Steuersätze in der Reihenfolge, in der die Kasse sie zeigt.
const List<double> posVatRateOrder = [20, 19, 13, 10, 4.9, 0];

const Map<String, bool> _saetzeStandard = {'20': true, '19': false, '13': true, '10': true, '4.9': true, '0': true};
const Map<String, bool> _tgStufenStandard = {'5': true, '10': true, '15': false, '20': false};

// ------------------------------------------------------------- Betriebsteil

/// Was für den ganzen Betrieb gilt (im Panel eingestellt).
class PosBusinessSettings {
  const PosBusinessSettings({
    this.logoText = 'K',
    this.logoEnabled = true,
    this.logoSize = PosLogoSize.m,
    this.watermark = PosWatermark.login,
    // Die Farbe der Marke Kasseneck (Rolle `brand` des Design-Systems), wie
    // im Vertrag ab npm 0.14.0.
    this.color = '#136B6B',
    this.theme = PosTheme.clear,
    this.fontSize = PosFontSize.m,
    this.settingsFontSize = PosSettingsFontSize.s,
    this.tileStyle = PosTileStyle.stripe,
    this.clock = true,
    this.lockScreen = true,
    this.staffPhotos = true,
    this.autoLogoutMinutes = 0,
    this.logoutAfterSale = false,
    this.fastLogin = true,
    this.showPrices = true,
    this.showVat = false,
    this.emoji = true,
    this.categoryColors = true,
    this.customAmountAllowed = true,
    this.vatRates = _saetzeStandard,
    this.quantity = PosQuantity.x,
    this.note = false,
    this.search = false,
    this.discount = PosDiscount.off,
    this.payCash = true,
    this.payCard = false,
    this.paySplit = false,
    this.cardProvider = PosCardProvider.none,
    this.tip = false,
    this.tipMode = PosTipMode.both,
    this.tipSteps = _tgStufenStandard,
    this.tipSplit = true,
    this.change = true,
    this.tipChips = const [5, 10],
    this.exactCash = false,
    this.checkoutMode = PosCheckoutMode.panel,
    // Die Fertig-Seite fragt: QR oder Bon. Ein Betrieb ohne eigene
    // Einstellung soll am Tresen nicht ungefragt auf den QR festgelegt sein.
    this.receiptOutput = PosReceiptOutput.ask,
    this.doneScreenSeconds = 0,
    this.logoImage = '',
    this.watermarkSide = PosWatermarkSide.center,
    this.watermarkX = 50,
    this.watermarkY = 50,
    this.watermarkStrength = 6,
    this.logoScale = PosLogoScale.m,
    this.watermarkScale = PosWatermarkScale.m,
    this.glass = true,
    this.hints = true,
    this.discountChips = const [5, 10, 15, 20],
    this.tipKeptByDefault,
    this.tipKinds,
    this.tipStart,
    this.tipKeptMode,
    this.discountPresets,
    this.customDiscountAllowed,
    this.tipCardKeptByDefault,
    this.tipCardKeptMode,
    this.tipSelfPayout,
    this.printerSuggestionOff,
    this.customers,
    this.parkCarts,
    this.sumupMerchantCode,
    this.unknownValues = const {},
  });

  final String logoText;
  final bool logoEnabled;
  final PosLogoSize logoSize;
  final PosWatermark watermark;
  final String color;
  final PosTheme theme;
  final PosFontSize fontSize;

  /// Schriftgröße im Einstellungsbereich (dort darf es kleiner sein).
  final PosSettingsFontSize settingsFontSize;
  final PosTileStyle tileStyle;
  final bool clock;
  final bool lockScreen;

  /// Fotos der Mitarbeiter am Anmeldebildschirm.
  final bool staffPhotos;

  /// Nach so vielen Minuten ohne Bedienung abmelden; 0 = nie
  /// ([posAutoLogoutMinutes]).
  final int autoLogoutMinutes;
  final bool logoutAfterSale;

  /// Schnelles Entsperren mit gemerkter PIN; aus = jeder Login wartet auf den Server.
  final bool fastLogin;
  final bool showPrices;
  final bool showVat;
  final bool emoji;
  final bool categoryColors;
  final bool customAmountAllowed;

  /// Eingeschaltete Steuersätze (Schlüssel = Satz als Text). Beim Schreiben
  /// immer die ganze Karte senden (Nachtrag §11.7.2).
  final Map<String, bool> vatRates;
  final PosQuantity quantity;
  final bool note;
  final bool search;
  final PosDiscount discount;
  final bool payCash;
  final bool payCard;

  /// Getrennt zahlen: dritter Knopf neben Bar und Karte, ein Beleg mit
  /// mehreren Zahlungen.
  final bool paySplit;
  final PosCardProvider cardProvider;
  final bool tip;
  final PosTipMode tipMode;
  final Map<String, bool> tipSteps;
  final bool tipSplit;

  /// Rückgeld-Rechner.
  final bool change;

  /// Trinkgeld-Chips in Prozent (eine Nachkommastelle, höchstens 5).
  final List<double> tipChips;

  /// „Bar passend": schließt den Betrag ohne Eintippen bar ab.
  final bool exactCash;
  final PosCheckoutMode checkoutMode;
  final PosReceiptOutput receiptOutput;

  /// Wie lange der Fertig-Bildschirm stehen bleibt; 0 = bis zum Tippen
  /// ([posDoneScreenSeconds]).
  final int doneScreenSeconds;

  /// Bild-Logo (Adresse aus `setMyKasseLogo`); '' = Kürzel verwenden.
  final String logoImage;
  final PosWatermarkSide watermarkSide;

  /// Lage der Wasserzeichen-Mitte in Prozent (-25 bis 125).
  final int watermarkX;
  final int watermarkY;

  /// Deckkraft in Prozent ([posWatermarkStrengths]).
  final int watermarkStrength;

  /// Größe des Bild-Logos am Beleg.
  final PosLogoScale logoScale;
  final PosWatermarkScale watermarkScale;

  /// Glas-Optik: Kacheln und Korb leicht durchscheinend.
  final bool glass;

  /// Hilfetexte in den Chef-Einstellungen.
  final bool hints;

  /// Rabatt-Chips in Prozent, dieselben Regeln wie [tipChips].
  final List<double> discountChips;

  /// Bar-Trinkgeld behaelt der Mitarbeiter gleich: Vorbelegung des Schalters
  /// „gleich behalten“ beim Kassieren (je Verkauf aenderbar). Optional wie
  /// `device.drawerId`: der Server sendet das Feld nur, wenn es gespeichert
  /// ist; `null` heisst aus. Lesen ueber [posTipKeptByDefault].
  final bool? tipKeptByDefault;

  /// Angebotene Trinkgeld-Arten (nichtleere Teilmenge ohne Dubletten,
  /// Reihenfolge wie gespeichert). Optional und ohne Standardwert: der Server
  /// sendet das Feld nur, wenn es gespeichert ist; `null` heisst alle drei.
  /// Eine Liste mit einer Art, die dieses Paket nicht kennt, bleibt woertlich
  /// in [unknownValues]. Lesen ueber [posTipKinds]. `tipMode` folgt den Arten
  /// (der Server leitet ihn ab).
  final List<PosTipKind>? tipKinds;

  /// Zuerst offene Trinkgeld-Art; optional, `null` = Prozent (sonst die erste
  /// angebotene Art). Lesen ueber [posTipStart].
  final PosTipKind? tipStart;

  /// Ob die Kasse beim Bar-Trinkgeld fragt ([PosTipKeptMode.ask]) oder es
  /// immer ([PosTipKeptMode.always]) bzw. nie ([PosTipKeptMode.never]) gleich
  /// behalten wird. Optional und ohne Standardwert: `null` heisst `ask`, ein
  /// unbekannter Wert bleibt woertlich in [unknownValues]. Lesen ueber
  /// [posTipKeptMode], entscheiden ueber [tipKeptFor].
  final PosTipKeptMode? tipKeptMode;

  /// Benannte Rabatt-Chips (Prozent oder Betrag, hoechstens 5). Optional: der
  /// Server sendet das Feld nur, wenn es gespeichert ist; dann sind die
  /// Vorlagen die Quelle der Chips und [discountChips] spiegelt ihre
  /// Prozentwerte fuer aeltere Kassen. `null` = nicht gespeichert, es gelten
  /// [discountChips]. Eine Vorlage mit unbekannter Art verwirft der Leser.
  /// Lesen ueber `posDiscountPresets`, pruefen mit `checkDiscountPresets`.
  final List<PosDiscountPreset>? discountPresets;

  /// Eigener Rabatt an der Kasse: `true` = neben den Rabatt-Chips das freie
  /// Feld (Betrag oder Prozent), `false` = nur die Chips. Optional wie
  /// [tipKeptByDefault]: der Server sendet das Feld nur, wenn es gespeichert
  /// ist; `null` heisst erlaubt (wie bisher). Lesen ueber
  /// [posCustomDiscountAllowed].
  final bool? customDiscountAllowed;

  /// Kartentrinkgeld „gleich behalten“ (Spec 2026-11-11-kartentrinkgeld,
  /// § 4.1): die Mitarbeiterin nimmt den Betrag beim Verkauf bar aus der Lade.
  /// Vorbelegung des Schalters bei Stufe [PosTipKeptMode.ask]. Optional wie
  /// [tipKeptByDefault]; `null` heisst aus. Wirkt nur an Konten mit
  /// Kartentrinkgeld ueber die Kasse (`RegisterCashregisterState.cardTips`).
  /// Lesen ueber [posTipCardKeptByDefault].
  final bool? tipCardKeptByDefault;

  /// Stufe fuer Kartentrinkgeld wie [tipKeptMode]; `null` heisst `ask`, ein
  /// unbekannter Wert bleibt woertlich in [unknownValues]. Lesen ueber
  /// [posTipCardKeptMode], entscheiden ueber [tipKeptFor] mit
  /// [TipPaymentKind.card].
  final PosTipKeptMode? tipCardKeptMode;

  /// Not-Aus „Mitarbeiter zahlen sich ihr Trinkgeld selbst aus“ (Spec
  /// 2026-11-11-kartentrinkgeld, § 4.6): `null` heisst an; `false` = eigenes
  /// Trinkgeld nur mit dem Recht `shift` auszahlbar (R49). Lesen ueber
  /// [posTipSelfPayout].
  final bool? tipSelfPayout;

  /// Gefundene Drucker nicht vorschlagen: `true` = die Kasse schlaegt nie einen
  /// Drucker vor. Optional wie [tipKeptByDefault]; `null` heisst, sie schlaegt
  /// vor. Lesen ueber [posPrinterSuggestionOff].
  final bool? printerSuggestionOff;

  /// Kunden an der Kasse: Kunden waehlen, Notizen, Empfaenger am Beleg. Optional
  /// wie [tipKeptByDefault]; `null` heisst aus. Lesen ueber `posCustomersEnabled`.
  final bool? customers;

  /// Warenkorb parken: Verkaeufe weglegen und spaeter weiterfuehren. Optional
  /// wie [tipKeptByDefault]; `null` heisst aus. Lesen ueber `posParkCartsEnabled`.
  final bool? parkCarts;

  /// SumUp-Händlernummer, an die der Betrieb gebunden ist (Spec
  /// 2026-11-14-sumup-kasse); `null`, solange keine gebunden ist. Der Server
  /// nimmt eine andere Nummer erst nach dem Lösen (`null`) an
  /// (`sumup_merchant_already_bound`). Siehe [posBusinessOptionalIds].
  final String? sumupMerchantCode;

  /// Werte des Servers, die dieses Paket nicht kennt, wörtlich (Feld ->
  /// Wert). Die Kasse arbeitet für diese Felder mit dem Standard; `toJson`
  /// gibt den Wert unverändert aus.
  final Map<String, Object> unknownValues;

  /// Kartenzahlung ist möglich: eingeschaltet **und** ein Anbieter eingerichtet.
  bool get cardPaymentEnabled => payCard && cardProvider != PosCardProvider.none;

  /// Die eingeschalteten Steuersätze in der Reihenfolge des Bildschirms.
  List<double> get activeVatRates =>
      posVatRateOrder.where((s) => vatRates[_satzSchluessel(s)] == true).toList();

  /// Diesen Stand mit einer Änderung (englische Schlüssel) mischen. Karten
  /// (`vatRates`, `tipSteps`) werden je Eintrag gemischt.
  ///
  /// Gebraucht, wo eine Einstellung **sofort** gelten soll, während der Server
  /// noch antwortet: der Bildschirm zeigt, was der Chef gewählt hat, und
  /// nimmt es zurück, falls der Server ablehnt.
  ///
  /// **Wirft [ArgumentError]** bei einem Schlüssel, den es nicht gibt (auch
  /// einem deutschen aus 9.x wie `stil`), und bei einem Wert der inneren Form
  /// 0.x (`'nacht'`): eine Änderung, die still nichts bewirkt, fiele am Tresen
  /// niemandem auf.
  PosBusinessSettings merge(Map<String, dynamic> patch) {
    _pruefeAenderung(
        'business', patch,
        {..._betriebSchluessel, ...posBusinessOptionalFields, ...posBusinessOptionalChoices, ...posBusinessOptionalLists, ...posBusinessOptionalIds},
        legacyBusinessKeys);
    // Die optionalen Schalter haben keinen Standardwert, den `_mische` fortschreiben
    // koennte: sie werden getrennt gefuehrt und nur als Wahrheitswert genommen.
    final aktuell = toJson();
    final schalter = <String, Object?>{
      for (final k in posBusinessOptionalFields) k: patch.containsKey(k) ? patch[k] : aktuell[k],
    };
    for (final e in schalter.entries) {
      if (e.value != null && e.value is! bool) {
        throw ArgumentError('business.${e.key}: true oder false erwartet');
      }
    }
    // Ebenso die Wahlfelder: `null` entfernt sie, sonst zaehlt nur die Form.
    final wahl = <String, Object?>{
      for (final k in posBusinessOptionalChoices) k: patch.containsKey(k) ? patch[k] : aktuell[k],
    };
    _pruefeWahlfeld('business', 'tipKinds', wahl['tipKinds']);
    _pruefeWahlfeld('business', 'tipStart', wahl['tipStart']);
    _pruefeWahlfeld('business', 'tipKeptMode', wahl['tipKeptMode']);
    _pruefeWahlfeld('business', 'tipCardKeptMode', wahl['tipCardKeptMode']);
    // Die Vorlagen-Liste ebenso: `null` entfernt sie, sonst muss es eine Liste sein.
    final vorlagen = patch.containsKey('discountPresets') ? patch['discountPresets'] : aktuell['discountPresets'];
    if (vorlagen != null && vorlagen is! List) {
      throw ArgumentError('business.discountPresets: eine Liste erwartet');
    }
    // Optionale Kennungen (sumupMerchantCode): `null` löst, sonst nur eine gültige Nummer.
    final kennungen = <String, Object?>{
      for (final k in posBusinessOptionalIds) k: patch.containsKey(k) ? patch[k] : aktuell[k],
    };
    for (final e in kennungen.entries) {
      if (e.value != null && !isPosSumupMerchantCode(e.value)) {
        throw ArgumentError('business.${e.key}: Nummer (4 bis 20 Buchstaben oder Ziffern) oder null erwartet');
      }
    }
    final weg = {...posBusinessOptionalFields, ...posBusinessOptionalChoices, ...posBusinessOptionalLists, ...posBusinessOptionalIds};
    final json = _mische(toJson()..removeWhere((k, _) => weg.contains(k)), {...patch}..removeWhere((k, _) => weg.contains(k)));
    return PosBusinessSettings.fromJson({
      ...json,
      for (final e in schalter.entries) e.key: ?e.value,
      for (final e in wahl.entries) e.key: ?e.value,
      for (final e in kennungen.entries) e.key: ?e.value,
      'discountPresets': ?vorlagen,
    });
  }

  /// Aus der Drahtform (schon mit den Standardwerten gemischt oder nicht).
  factory PosBusinessSettings.fromJson(Map<String, dynamic> raw) {
    const s = PosBusinessSettings();
    final g = _mische(s.toJson(), raw);
    final fremd = <String, Object>{};
    return PosBusinessSettings(
      logoText: _text(g['logoText'], s.logoText),
      logoEnabled: _bool(g['logoEnabled'], s.logoEnabled),
      logoSize: _wahl(g, 'logoSize', PosLogoSize.values, s.logoSize, fremd),
      watermark: _wahl(g, 'watermark', PosWatermark.values, s.watermark, fremd),
      color: _text(g['color'], s.color),
      theme: _wahl(g, 'theme', PosTheme.values, s.theme, fremd),
      fontSize: _wahl(g, 'fontSize', PosFontSize.values, s.fontSize, fremd),
      settingsFontSize: _wahl(g, 'settingsFontSize', PosSettingsFontSize.values, s.settingsFontSize, fremd),
      tileStyle: _wahl(g, 'tileStyle', PosTileStyle.values, s.tileStyle, fremd),
      clock: _bool(g['clock'], s.clock),
      lockScreen: _bool(g['lockScreen'], s.lockScreen),
      staffPhotos: _bool(g['staffPhotos'], s.staffPhotos),
      autoLogoutMinutes: _ausListe(g, 'autoLogoutMinutes', posAutoLogoutMinutes, s.autoLogoutMinutes, fremd),
      logoutAfterSale: _bool(g['logoutAfterSale'], s.logoutAfterSale),
      fastLogin: _bool(g['fastLogin'], s.fastLogin),
      showPrices: _bool(g['showPrices'], s.showPrices),
      showVat: _bool(g['showVat'], s.showVat),
      emoji: _bool(g['emoji'], s.emoji),
      categoryColors: _bool(g['categoryColors'], s.categoryColors),
      customAmountAllowed: _bool(g['customAmountAllowed'], s.customAmountAllowed),
      vatRates: _karte(g['vatRates'], s.vatRates),
      quantity: _wahl(g, 'quantity', PosQuantity.values, s.quantity, fremd),
      note: _bool(g['note'], s.note),
      search: _bool(g['search'], s.search),
      discount: _wahl(g, 'discount', PosDiscount.values, s.discount, fremd),
      payCash: _bool(g['payCash'], s.payCash),
      payCard: _bool(g['payCard'], s.payCard),
      paySplit: _bool(g['paySplit'], s.paySplit),
      cardProvider: _wahl(g, 'cardProvider', PosCardProvider.values, s.cardProvider, fremd),
      tip: _bool(g['tip'], s.tip),
      tipMode: _wahl(g, 'tipMode', PosTipMode.values, s.tipMode, fremd),
      tipSteps: _karte(g['tipSteps'], s.tipSteps),
      tipSplit: _bool(g['tipSplit'], s.tipSplit),
      change: _bool(g['change'], s.change),
      tipChips: _zahlenliste(g, 'tipChips', s.tipChips, fremd),
      exactCash: _bool(g['exactCash'], s.exactCash),
      checkoutMode: _wahl(g, 'checkoutMode', PosCheckoutMode.values, s.checkoutMode, fremd),
      receiptOutput: _wahl(g, 'receiptOutput', PosReceiptOutput.values, s.receiptOutput, fremd),
      doneScreenSeconds: _ausListe(g, 'doneScreenSeconds', posDoneScreenSeconds, s.doneScreenSeconds, fremd),
      logoImage: _text(g['logoImage'], s.logoImage),
      watermarkSide: _wahl(g, 'watermarkSide', PosWatermarkSide.values, s.watermarkSide, fremd),
      watermarkX: _ganz(g, 'watermarkX', -25, 125, s.watermarkX, fremd),
      watermarkY: _ganz(g, 'watermarkY', -25, 125, s.watermarkY, fremd),
      watermarkStrength: _ausListe(g, 'watermarkStrength', posWatermarkStrengths, s.watermarkStrength, fremd),
      logoScale: _wahl(g, 'logoScale', PosLogoScale.values, s.logoScale, fremd),
      watermarkScale: _wahl(g, 'watermarkScale', PosWatermarkScale.values, s.watermarkScale, fremd),
      glass: _bool(g['glass'], s.glass),
      hints: _bool(g['hints'], s.hints),
      discountChips: _zahlenliste(g, 'discountChips', s.discountChips, fremd),
      // Ohne Standardwert, darum nicht in `g`: nur ein Wahrheitswert zaehlt.
      tipKeptByDefault: raw['tipKeptByDefault'] is bool ? raw['tipKeptByDefault'] as bool : null,
      tipKinds: _wahlliste(raw, 'tipKinds', PosTipKind.values, fremd),
      tipStart: _wahlOptional(raw, 'tipStart', PosTipKind.values, fremd),
      tipKeptMode: _wahlOptional(raw, 'tipKeptMode', PosTipKeptMode.values, fremd),
      discountPresets: _vorlagenLesen(raw['discountPresets']),
      customDiscountAllowed: raw['customDiscountAllowed'] is bool ? raw['customDiscountAllowed'] as bool : null,
      tipCardKeptByDefault: raw['tipCardKeptByDefault'] is bool ? raw['tipCardKeptByDefault'] as bool : null,
      tipCardKeptMode: _wahlOptional(raw, 'tipCardKeptMode', PosTipKeptMode.values, fremd),
      tipSelfPayout: raw['tipSelfPayout'] is bool ? raw['tipSelfPayout'] as bool : null,
      printerSuggestionOff: raw['printerSuggestionOff'] is bool ? raw['printerSuggestionOff'] as bool : null,
      customers: raw['customers'] is bool ? raw['customers'] as bool : null,
      parkCarts: raw['parkCarts'] is bool ? raw['parkCarts'] as bool : null,
      sumupMerchantCode: isPosSumupMerchantCode(raw['sumupMerchantCode']) ? raw['sumupMerchantCode'] as String : null,
      unknownValues: Map.unmodifiable(fremd),
    );
  }

  Map<String, dynamic> toJson() => {
        'logoText': logoText,
        'logoEnabled': logoEnabled,
        'logoSize': logoSize.value,
        'watermark': watermark.value,
        'color': color,
        'theme': theme.value,
        'fontSize': fontSize.value,
        'settingsFontSize': settingsFontSize.value,
        'tileStyle': tileStyle.value,
        'clock': clock,
        'lockScreen': lockScreen,
        'staffPhotos': staffPhotos,
        'autoLogoutMinutes': autoLogoutMinutes,
        'logoutAfterSale': logoutAfterSale,
        'fastLogin': fastLogin,
        'showPrices': showPrices,
        'showVat': showVat,
        'emoji': emoji,
        'categoryColors': categoryColors,
        'customAmountAllowed': customAmountAllowed,
        'vatRates': {...vatRates},
        'quantity': quantity.value,
        'note': note,
        'search': search,
        'discount': discount.value,
        'payCash': payCash,
        'payCard': payCard,
        'paySplit': paySplit,
        'cardProvider': cardProvider.value,
        'tip': tip,
        'tipMode': tipMode.value,
        'tipSteps': {...tipSteps},
        'tipSplit': tipSplit,
        'change': change,
        'tipChips': [...tipChips],
        'exactCash': exactCash,
        'checkoutMode': checkoutMode.value,
        'receiptOutput': receiptOutput.value,
        'doneScreenSeconds': doneScreenSeconds,
        'logoImage': logoImage,
        'watermarkSide': watermarkSide.value,
        'watermarkX': watermarkX,
        'watermarkY': watermarkY,
        'watermarkStrength': watermarkStrength,
        'logoScale': logoScale.value,
        'watermarkScale': watermarkScale.value,
        'glass': glass,
        'hints': hints,
        'discountChips': [...discountChips],
        'tipKeptByDefault': ?tipKeptByDefault,
        'tipKinds': ?(tipKinds == null ? null : [for (final k in tipKinds!) k.value]),
        'tipStart': ?tipStart?.value,
        'tipKeptMode': ?tipKeptMode?.value,
        'discountPresets': ?(discountPresets == null ? null : [for (final v in discountPresets!) v.toJson()]),
        'customDiscountAllowed': ?customDiscountAllowed,
        'tipCardKeptByDefault': ?tipCardKeptByDefault,
        'tipCardKeptMode': ?tipCardKeptMode?.value,
        'tipSelfPayout': ?tipSelfPayout,
        'printerSuggestionOff': ?printerSuggestionOff,
        'customers': ?customers,
        'parkCarts': ?parkCarts,
        'sumupMerchantCode': ?sumupMerchantCode,
        ...unknownValues,
      };
}

// --------------------------------------------------------------- Geraeteteil

/// Was nur für dieses Gerät gilt (in der Kasse selbst eingestellt).
class PosDeviceSettings {
  const PosDeviceSettings({
    this.layout = PosLayout.right,
    this.categoryPosition = PosCategoryPosition.top,
    this.extraColumns = 0,
    this.tileHeight = PosTileHeight.m,
    this.touch = false,
    this.shortcuts = posShortcutDefaults,
    this.printerEnabled = false,
    this.printerType = PosPrinterType.sdp,
    this.printerIp = '',
    this.printerPort = 9100,
    this.printerBluetoothId = '',
    this.printerName = '',
    this.printerId = '',
    this.printerDeviceId = 'local_printer',
    this.connectPrinterId = '',
    this.paperSize = PosPaperSize.mm80,
    this.codePage = PosCodePage.cp1252,
    this.cut = PosCut.partial,
    this.qrMode = PosQrMode.auto,
    this.drawerEnabled = false,
    this.drawerAutoOpen = PosDrawerAutoOpen.cash,
    this.drawerId,
    this.cartWidth,
    this.keepScreenOn,
    this.printerHint,
    this.printerModel,
    this.printerSerial,
    this.printerIdentitySource,
    this.terminalIp = '',
    this.terminalPort = 8080,
    this.terminalTid = '',
    this.terminalVia = PosTerminalVia.direct,
    this.terminalType = PosTerminalType.none,
    this.shortcutHints = true,
    this.unknownValues = const {},
  });

  final PosLayout layout;
  final PosCategoryPosition categoryPosition;

  /// Zusätzliche Kachelspalten gegenüber der berechneten Breite (-2 bis 4).
  final int extraColumns;
  final PosTileHeight tileHeight;
  final bool touch;

  /// Tastenbelegung dieses Geräts. Aktionen, die dieses Paket nicht kennt
  /// (eine künftige des Servers), bleiben stehen.
  final Map<String, List<String>> shortcuts;
  final bool printerEnabled;
  final PosPrinterType printerType;
  final String printerIp;
  final int printerPort;
  final String printerBluetoothId;

  /// Wie sich der gemerkte Drucker nennt; ohne ihn stünde in den
  /// Einstellungen eine nackte Bluetooth-Adresse.
  final String printerName;

  /// Kennung des Netzwerk-Druckers (Server Direct Print, `listMyPrinters`);
  /// '' = keiner gewählt.
  final String printerId;

  /// ePOS Device-ID bei [PosPrinterType.network] (Epson direkt per IP).
  final String printerDeviceId;

  /// Kennung des Druckers im lokalen Kasseneck-Connect-Agenten, bei
  /// [PosPrinterType.connect].
  final String connectPrinterId;
  final PosPaperSize paperSize;
  final PosCodePage codePage;
  final PosCut cut;

  /// Welcher Druckbefehl den Signatur-QR erzeugt; [PosQrMode.auto] heißt
  /// unbestimmt.
  final PosQrMode qrMode;
  final bool drawerEnabled;
  final PosDrawerAutoOpen drawerAutoOpen;

  /// Lade dieses Geraets (Schichtbetrieb). Optional und ohne Standardwert: der
  /// Server sendet das Feld nur, wenn eine Lade zugeordnet ist; `null` = keine,
  /// dann gilt die Hauptlade der Kasse. Gelesen wird nur eine gueltige Kennung
  /// ([posDeviceOptionalFields]); beim Schreiben entfernt `null` die Zuordnung.
  final String? drawerId;

  /// Breite der rechten Spalte. Optional und ohne Standardwert: der Server
  /// sendet das Feld nur, wenn es gespeichert ist; `null` heisst schmal. Ein
  /// unbekannter Wert bleibt woertlich in [unknownValues]. Lesen ueber
  /// [posCartWidth].
  final PosCartWidth? cartWidth;

  /// Bildschirm wach halten. Optional und ohne Standardwert wie [cartWidth];
  /// `null` heisst [PosKeepScreenOn.signedIn]. Lesen ueber [posKeepScreenOn].
  final PosKeepScreenOn? keepScreenOn;

  /// Hinweis an den Druckknoepfen, wenn der Drucker auf die Statusabfrage nicht
  /// antwortet. Optional und ohne Standardwert: der Server sendet das Feld nur,
  /// wenn es gespeichert ist; `null` heisst an. Lesen ueber [posPrinterHint],
  /// Schreiben `true`/`false` ([posDeviceOptionalSwitches]).
  final bool? printerHint;

  /// Modell, das der Drucker ueber sich verraet (druckbarer ASCII-Text,
  /// hoechstens 64 Zeichen, '' = keines). Optional und ohne Standardwert: der
  /// Server sendet das Feld nur, wenn es gespeichert ist. Gehoert zur Adresse
  /// des Druckers und kommt immer vom selben Geraet wie sie
  /// ([posDeviceOptionalTexts]).
  final String? printerModel;

  /// Seriennummer, die der Drucker ueber sich verraet (Form wie
  /// [printerModel]). Daran erkennt der Server den Drucker wieder, wenn die
  /// Kasse eine neue Adresse meldet (`RegisterClient.reportMyPrinterAddress`).
  final String? printerSerial;

  /// Woher Modell und Seriennummer stammen; optional wie [cartWidth], ein
  /// unbekannter Wert bleibt woertlich in [unknownValues].
  final PosPrinterIdentitySource? printerIdentitySource;
  final String terminalIp;
  final int terminalPort;

  /// Terminal-ID aus dem Hobex-Vertrag (ohne führende Null).
  final String terminalTid;
  final PosTerminalVia terminalVia;

  /// Art des Terminals ([PosTerminalType.none] = keine Anbindung).
  final PosTerminalType terminalType;

  /// Tastenmarken (die kleinen Kürzel an den Knöpfen) anzeigen.
  final bool shortcutHints;

  /// Siehe [PosBusinessSettings.unknownValues].
  final Map<String, Object> unknownValues;

  /// Siehe [PosBusinessSettings.merge]; `shortcuts` wird je Aktion gemischt.
  PosDeviceSettings merge(Map<String, dynamic> patch) {
    _pruefeAenderung(
        'device',
        patch,
        {..._geraetSchluessel, ...posDeviceOptionalFields, ...posDeviceOptionalSwitches, ...posDeviceOptionalChoices, ...posDeviceOptionalTexts},
        legacyDeviceKeys);
    // Die optionale Lade hat keinen Standardwert, den `_mische` fortschreiben
    // koennte: sie wird getrennt gefuehrt, `null` entfernt die Zuordnung.
    final lade = patch.containsKey('drawerId') ? patch['drawerId'] : drawerId;
    if (lade != null && !isPosOptionalId(lade)) {
      throw ArgumentError('device.drawerId: keine Kennung (1-64 Zeichen aus A-Z a-z 0-9 _ -)');
    }
    // Ebenso die Spaltenbreite: `null` entfernt sie.
    final breite = patch.containsKey('cartWidth') ? patch['cartWidth'] : toJson()['cartWidth'];
    _pruefeWahlfeld('device', 'cartWidth', breite);
    // Ebenso „Bildschirm wach“: `null` entfernt die Einstellung.
    final wach = patch.containsKey('keepScreenOn') ? patch['keepScreenOn'] : toJson()['keepScreenOn'];
    _pruefeWahlfeld('device', 'keepScreenOn', wach);
    // Ebenso die Quelle der Drucker-Kennung.
    final quelle = patch.containsKey('printerIdentitySource') ? patch['printerIdentitySource'] : toJson()['printerIdentitySource'];
    _pruefeWahlfeld('device', 'printerIdentitySource', quelle);
    // Die optionalen Schalter ebenso: nur Wahrheitswert, `null` entfernt sie.
    final aktuell = toJson();
    final schalter = <String, Object?>{
      for (final k in posDeviceOptionalSwitches) k: patch.containsKey(k) ? patch[k] : aktuell[k],
    };
    for (final e in schalter.entries) {
      if (e.value != null && e.value is! bool) {
        throw ArgumentError('device.${e.key}: true oder false erwartet');
      }
    }
    // Die Drucker-Kennung: `null` entfernt sie, '' bleibt als gueltiger Text stehen.
    final texte = <String, Object?>{
      for (final k in posDeviceOptionalTexts) k: patch.containsKey(k) ? patch[k] : aktuell[k],
    };
    for (final e in texte.entries) {
      if (e.value != null && !isPosPrinterIdentityText(e.value)) {
        throw ArgumentError('device.${e.key}: druckbarer ASCII-Text, hoechstens 64 Zeichen, erwartet');
      }
    }
    final weg = {'drawerId', ...posDeviceOptionalSwitches, ...posDeviceOptionalChoices, ...posDeviceOptionalTexts};
    final json = _mische(toJson()..removeWhere((k, _) => weg.contains(k)), {...patch}..removeWhere((k, _) => weg.contains(k)));
    return PosDeviceSettings.fromJson({
      ...json,
      'drawerId': lade,
      'cartWidth': ?breite,
      'keepScreenOn': ?wach,
      'printerIdentitySource': ?quelle,
      for (final e in schalter.entries) e.key: ?e.value,
      for (final e in texte.entries) e.key: ?e.value,
    });
  }

  /// Aus der Drahtform (schon mit den Standardwerten gemischt oder nicht).
  factory PosDeviceSettings.fromJson(Map<String, dynamic> raw) {
    const s = PosDeviceSettings();
    final g = _mische(s.toJson(), raw);
    final fremd = <String, Object>{};
    return PosDeviceSettings(
      layout: _wahl(g, 'layout', PosLayout.values, s.layout, fremd),
      categoryPosition: _wahl(g, 'categoryPosition', PosCategoryPosition.values, s.categoryPosition, fremd),
      extraColumns: _ganz(g, 'extraColumns', -2, 4, s.extraColumns, fremd),
      tileHeight: _wahl(g, 'tileHeight', PosTileHeight.values, s.tileHeight, fremd),
      touch: _bool(g['touch'], s.touch),
      shortcuts: _tastenkarte(g['shortcuts'], s.shortcuts),
      printerEnabled: _bool(g['printerEnabled'], s.printerEnabled),
      printerType: _wahl(g, 'printerType', PosPrinterType.values, s.printerType, fremd),
      printerIp: _text(g['printerIp'], s.printerIp),
      printerPort: _ganz(g, 'printerPort', 1, 65535, s.printerPort, fremd),
      printerBluetoothId: _text(g['printerBluetoothId'], s.printerBluetoothId),
      printerName: _text(g['printerName'], s.printerName),
      printerId: _text(g['printerId'], s.printerId),
      printerDeviceId: _text(g['printerDeviceId'], s.printerDeviceId),
      connectPrinterId: _text(g['connectPrinterId'], s.connectPrinterId),
      paperSize: _wahl(g, 'paperSize', PosPaperSize.values, s.paperSize, fremd),
      codePage: _wahl(g, 'codePage', PosCodePage.values, s.codePage, fremd),
      cut: _wahl(g, 'cut', PosCut.values, s.cut, fremd),
      qrMode: _wahl(g, 'qrMode', PosQrMode.values, s.qrMode, fremd),
      drawerEnabled: _bool(g['drawerEnabled'], s.drawerEnabled),
      drawerAutoOpen: _wahl(g, 'drawerAutoOpen', PosDrawerAutoOpen.values, s.drawerAutoOpen, fremd),
      // Ohne Standardwert, darum nicht in `g`: nur eine gueltige Kennung zaehlt,
      // alles andere fehlt still (der Server sendet es so nie).
      drawerId: isPosOptionalId(raw['drawerId']) ? raw['drawerId'] as String : null,
      cartWidth: _wahlOptional(raw, 'cartWidth', PosCartWidth.values, fremd),
      keepScreenOn: _wahlOptional(raw, 'keepScreenOn', PosKeepScreenOn.values, fremd),
      printerHint: raw['printerHint'] is bool ? raw['printerHint'] as bool : null,
      printerModel: isPosPrinterIdentityText(raw['printerModel']) ? raw['printerModel'] as String : null,
      printerSerial: isPosPrinterIdentityText(raw['printerSerial']) ? raw['printerSerial'] as String : null,
      printerIdentitySource: _wahlOptional(raw, 'printerIdentitySource', PosPrinterIdentitySource.values, fremd),
      terminalIp: _text(g['terminalIp'], s.terminalIp),
      terminalPort: _ganz(g, 'terminalPort', 1, 65535, s.terminalPort, fremd),
      terminalTid: _text(g['terminalTid'], s.terminalTid),
      terminalVia: _wahl(g, 'terminalVia', PosTerminalVia.values, s.terminalVia, fremd),
      terminalType: _wahl(g, 'terminalType', PosTerminalType.values, s.terminalType, fremd),
      shortcutHints: _bool(g['shortcutHints'], s.shortcutHints),
      unknownValues: Map.unmodifiable(fremd),
    );
  }

  Map<String, dynamic> toJson() => {
        'layout': layout.value,
        'categoryPosition': categoryPosition.value,
        'extraColumns': extraColumns,
        'tileHeight': tileHeight.value,
        'touch': touch,
        'shortcuts': {for (final e in shortcuts.entries) e.key: [...e.value]},
        'printerEnabled': printerEnabled,
        'printerType': printerType.value,
        'printerIp': printerIp,
        'printerPort': printerPort,
        'printerBluetoothId': printerBluetoothId,
        'printerName': printerName,
        'printerId': printerId,
        'printerDeviceId': printerDeviceId,
        'connectPrinterId': connectPrinterId,
        'paperSize': paperSize.value,
        'codePage': codePage.value,
        'cut': cut.value,
        'qrMode': qrMode.value,
        'drawerEnabled': drawerEnabled,
        'drawerAutoOpen': drawerAutoOpen.value,
        'drawerId': ?drawerId,
        'cartWidth': ?cartWidth?.value,
        'keepScreenOn': ?keepScreenOn?.value,
        'printerHint': ?printerHint,
        'printerModel': ?printerModel,
        'printerSerial': ?printerSerial,
        'printerIdentitySource': ?printerIdentitySource?.value,
        'terminalIp': terminalIp,
        'terminalPort': terminalPort,
        'terminalTid': terminalTid,
        'terminalVia': terminalVia.value,
        'terminalType': terminalType.value,
        'shortcutHints': shortcutHints,
        ...unknownValues,
      };
}

// ------------------------------------------------------------------ Ganzes

class PosSettings {
  const PosSettings({required this.business, required this.device, this.vouchers = PosVoucherSettings.off, this.deposit, this.cardTerminal});

  /// Die Standardwerte, deckungsgleich mit Backend und Browser-Kasse.
  const PosSettings.standard()
      : business = const PosBusinessSettings(),
        device = const PosDeviceSettings(),
        vouchers = PosVoucherSettings.off,
        deposit = null,
        cardTerminal = null;

  final PosBusinessSettings business;
  final PosDeviceSettings device;

  /// Gutschein-Verkauf der Kasse (Block `vouchers` aus `getKasseSettings`).
  /// Ohne Block oder bei einem unstimmigen Block ist Verkaufen aus
  /// ([PosVoucherSettings.fromJson], geschlossen im Zweifel). Er gehoert nicht
  /// zu den Standardwerten (`pos-settings-defaults.json`): der Server setzt
  /// ihn allein, die Kasse schreibt ihn nie.
  final PosVoucherSettings vouchers;

  /// Pfand & Leergut (Block `deposit` aus `getKasseSettings`); `null`, solange
  /// der Betrieb kein Pfand eingeschaltet hat (der Server laesst den Block dann
  /// weg). Wie [vouchers] gehoert er nicht zu den Standardwerten: der Server
  /// setzt ihn allein, die Kasse schreibt ihn nie.
  final DepositSettings? deposit;

  /// Zugang zu einem angebundenen Kartenterminal (Block `cardTerminal`); `null`,
  /// solange an diesem Gerät kein angebundenes Terminal gilt. Der Server liefert
  /// den SumUp-Affiliate-Key nur an ein Gerät mit Anbieter `sumup`; die Kasse
  /// schreibt den Block nie.
  final PosCardTerminal? cardTerminal;

  /// Standard + Gespeichertes in der Drahtform `{business, device}`. Was
  /// fehlt, bleibt beim Standard; ein Schlüssel, den der Standard nicht
  /// führt, bleibt draußen; ein Wert der inneren Form 0.x fällt auf den
  /// Standard; ein unbekannter englischer Wert bleibt wörtlich erhalten
  /// ([PosBusinessSettings.unknownValues]).
  ///
  /// **Zwischenspeicher der Version 9.x:** trägt die Map statt `business` und
  /// `device` die alten Teile `betrieb`/`geraet` (deutsche Schlüssel und
  /// Werte, so schrieb `toJson` bis 9.x), wird sie Feld für Feld übersetzt
  /// (Tabelle `renames-1.0.json`). Ein alter Stand geht so beim Update nicht
  /// verloren. Die Tastenkarte wird dabei wie am Server entwirrt
  /// ([untangleShortcuts]), damit die alten Vorgaben (`frei: Mod+F`) keine
  /// Doppelbelegung mit den neuen (`fullscreen: Mod+F`) ergeben. Übrige
  /// 9.x-Standardwerte im Stand (`terminalPort` 20008, `kassierenModus`
  /// `seite`) gelten als gesetzt, bis die erste Serverantwort
  /// (`getKasseSettings`, Benutzerliste) den Stand ersetzt.
  factory PosSettings.fromJson(Map<String, dynamic>? stored) {
    final roh = stored ?? const <String, dynamic>{};
    final alt = !roh.containsKey('business') &&
        !roh.containsKey('device') &&
        (roh.containsKey('betrieb') || roh.containsKey('geraet'));
    Map<String, dynamic> teil(String neu, String altName, Map<String, String> schluessel) {
      final w = roh[alt ? altName : neu];
      if (w is! Map) return const {};
      final m = Map<String, dynamic>.from(w);
      if (!alt) return m;
      final uebersetzt = _ausAltform(m, schluessel);
      final tasten = uebersetzt['shortcuts'];
      // Der 9.x-Stand trägt die gemischte Tastenkarte samt der alten
      // Vorgaben (frei: Mod+F, belege: Mod+E). Wie der Server
      // (`untangleShortcuts`): die gespeicherte Wahl gewinnt, eine beanspruchte
      // Vorgabe-Taste fällt bei der Aktion, die nicht gespeichert war (Mod+F
      // verliert das Vollbild, statt doppelt belegt zu sein).
      if (tasten is Map) {
        final gespeichert = <String, Object?>{
          for (final e in tasten.entries)
            if (!legacyShortcutActions.containsKey(e.key)) e.key.toString(): e.value,
        };
        uebersetzt['shortcuts'] = untangleShortcuts({...posShortcutDefaults, ...gespeichert}, gespeichert);
      }
      return uebersetzt;
    }

    return PosSettings(
      business: PosBusinessSettings.fromJson(teil('business', 'betrieb', legacyBusinessKeys)),
      device: PosDeviceSettings.fromJson(teil('device', 'geraet', legacyDeviceKeys)),
      vouchers: PosVoucherSettings.fromJson(roh['vouchers']),
      deposit: DepositSettings.fromJson(roh['deposit']),
      cardTerminal: PosCardTerminal.fromJson(roh['cardTerminal']),
    );
  }

  /// `{business, device}`, dazu `vouchers` nur, wenn der Block vom Standard
  /// (Verkaufen aus) abweicht: ein Stand ohne Gutschein-Einstellung bleibt
  /// so Byte fuer Byte, wie er bis 11.2 gespeichert wurde.
  Map<String, dynamic> toJson() => {
        'business': business.toJson(),
        'device': device.toJson(),
        if (vouchers != PosVoucherSettings.off) 'vouchers': vouchers.toJson(),
        if (deposit != null) 'deposit': deposit!.toJson(),
        if (cardTerminal != null) 'cardTerminal': cardTerminal!.toJson(),
      };
}

/// Zugang zu einem angebundenen Kartenterminal (Spec 2026-11-14-sumup-kasse).
class PosCardTerminal {
  const PosCardTerminal({this.sumup});

  /// SumUp: der Affiliate Key der App (an ihre App-ID gebunden).
  final SumupTerminalAccess? sumup;

  /// Den Block lesen; unbrauchbar oder ohne Inhalt → `null`.
  static PosCardTerminal? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final s = raw['sumup'];
    final key = s is Map ? s['affiliateKey'] : null;
    if (key is! String || key.isEmpty) return null;
    return PosCardTerminal(sumup: SumupTerminalAccess(affiliateKey: key));
  }

  Map<String, dynamic> toJson() => {
        if (sumup != null) 'sumup': {'affiliateKey': sumup!.affiliateKey},
      };
}

/// SumUp-Zugang eines Geräts.
class SumupTerminalAccess {
  const SumupTerminalAccess({required this.affiliateKey});

  final String affiliateKey;
}

// ------------------------------------------- Wertemengen, Aenderungen, Pruefung

/// Die Wertemenge je Betriebsfeld, soweit das Feld eine hat (Zwilling von
/// `POS_BUSINESS_VALUES`); dagegen prüft der Schreibweg vor dem Senden.
final Map<String, List<Object>> posBusinessValues = Map.unmodifiable({
  'logoSize': _werte(PosLogoSize.values),
  'watermark': _werte(PosWatermark.values),
  'theme': _werte(PosTheme.values),
  'fontSize': _werte(PosFontSize.values),
  'settingsFontSize': _werte(PosSettingsFontSize.values),
  'tileStyle': _werte(PosTileStyle.values),
  'autoLogoutMinutes': posAutoLogoutMinutes,
  'quantity': _werte(PosQuantity.values),
  'discount': _werte(PosDiscount.values),
  'cardProvider': _werte(PosCardProvider.values),
  'tipMode': _werte(PosTipMode.values),
  'checkoutMode': _werte(PosCheckoutMode.values),
  'receiptOutput': _werte(PosReceiptOutput.values),
  'doneScreenSeconds': posDoneScreenSeconds,
  'watermarkSide': _werte(PosWatermarkSide.values),
  'watermarkStrength': posWatermarkStrengths,
  'logoScale': _werte(PosLogoScale.values),
  'watermarkScale': _werte(PosWatermarkScale.values),
  'tipKinds': _werte(PosTipKind.values),
  'tipStart': _werte(PosTipKind.values),
  'tipKeptMode': _werte(PosTipKeptMode.values),
  'tipCardKeptMode': _werte(PosTipKeptMode.values),
});

/// Wie [posBusinessValues] für die Geräte-Einstellungen (`POS_DEVICE_VALUES`).
final Map<String, List<Object>> posDeviceValues = Map.unmodifiable({
  'layout': _werte(PosLayout.values),
  'categoryPosition': _werte(PosCategoryPosition.values),
  'tileHeight': _werte(PosTileHeight.values),
  'printerType': _werte(PosPrinterType.values),
  'paperSize': _werte(PosPaperSize.values),
  'codePage': _werte(PosCodePage.values),
  'cut': _werte(PosCut.values),
  'qrMode': _werte(PosQrMode.values),
  'drawerAutoOpen': _werte(PosDrawerAutoOpen.values),
  'terminalVia': _werte(PosTerminalVia.values),
  'terminalType': _werte(PosTerminalType.values),
  'cartWidth': _werte(PosCartWidth.values),
  'keepScreenOn': _werte(PosKeepScreenOn.values),
  'printerIdentitySource': _werte(PosPrinterIdentitySource.values),
});

List<Object> _werte(List<PosSettingValue> werte) => List.unmodifiable([for (final w in werte) w.value]);

/// Die Felder, deren Wert dieses Paket nicht kennt, als Pfade
/// (`business.theme`, `device.shortcuts.<aktion>`). Die Oberfläche zeigt sie
/// als „vom Server, hier nicht einstellbar"; sie bleiben erhalten, solange nur
/// geänderte Felder geschrieben werden ([posSettingsChanges]). Zwilling von
/// `unknownPosSettingValues`.
List<String> unknownPosSettingValues(PosSettings settings) {
  final raus = <String>[
    for (final k in settings.business.unknownValues.keys) 'business.$k',
    for (final k in settings.device.unknownValues.keys) 'device.$k',
  ];
  for (final aktion in settings.device.shortcuts.keys) {
    if (!posShortcutActions.contains(aktion)) raus.add('device.shortcuts.$aktion');
  }
  return raus;
}

/// Was sich zwischen zwei Ständen eines Teils (`toJson` von Betrieb oder
/// Gerät) geändert hat, als Nutzlast für `saveBusiness` bzw.
/// `saveDevice`: **nur geänderte Felder** (der Server mischt; ein nicht
/// geänderter, hier unbekannter Wert geht so nie verloren). `vatRates` geht
/// bei einer Änderung als ganze Karte (Nachtrag §11.7.2), `shortcuts` ebenfalls
/// ganz, aber nur mit den Aktionen, die dieses Paket kennt: so sieht die
/// Doppelbelegungsprüfung die ganze Belegung, und eine unbekannte Aktion
/// bleibt am Server stehen. `tipSteps` geht nur mit den geänderten Einträgen.
/// Zwilling von `posSettingsChanges`.
Map<String, dynamic> posSettingsChanges(Map<String, dynamic> before, Map<String, dynamic> after) {
  final raus = <String, dynamic>{};
  for (final k in after.keys) {
    final neu = after[k];
    final alt = before[k];
    if (_gleich(alt, neu)) continue;
    if (k == 'shortcuts' && neu is Map) {
      raus[k] = <String, dynamic>{
        for (final e in neu.entries)
          if (posShortcutActions.contains(e.key)) e.key.toString(): e.value,
      };
      continue;
    }
    if (k != 'vatRates' && neu is Map && alt is Map) {
      final teil = <String, dynamic>{
        for (final e in neu.entries)
          if (!_gleich(alt[e.key], e.value)) e.key.toString(): e.value,
      };
      if (teil.isNotEmpty) raus[k] = teil;
      continue;
    }
    raus[k] = neu;
  }
  return raus;
}

bool _gleich(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !_gleich(a[k], b[k])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_gleich(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

// ------------------------------------------------------------ Altform 0.x/9.x

/// Schlüssel der inneren Form (0.x, Zwischenspeicher bis Dart 9.x) -> Draht,
/// Betriebsteil. Ein Test hält die Tabelle deckungsgleich mit
/// `renames-1.0.json` (`structure.pos-settings-defaults.json.business`).
const Map<String, String> legacyBusinessKeys = {
  'logoText': 'logoText', 'logoAn': 'logoEnabled', 'logoGroesse': 'logoSize', 'wasserzeichen': 'watermark',
  'farbe': 'color', 'stil': 'theme', 'schrift': 'fontSize', 'schriftEinst': 'settingsFontSize',
  'kachelstil': 'tileStyle', 'uhr': 'clock', 'sperrbild': 'lockScreen', 'foto': 'staffPhotos',
  'autoAbMin': 'autoLogoutMinutes', 'abNachVerkauf': 'logoutAfterSale', 'schnellLogin': 'fastLogin',
  'preisAnzeigen': 'showPrices', 'ustAnzeigen': 'showVat', 'emoji': 'emoji', 'katFarben': 'categoryColors',
  'freiErlaubt': 'customAmountAllowed', 'saetze': 'vatRates', 'menge': 'quantity', 'notiz': 'note',
  'suche': 'search', 'rabatt': 'discount', 'zahlBar': 'payCash', 'zahlKarte': 'payCard',
  'zahlGetrennt': 'paySplit', 'kartenanbieter': 'cardProvider', 'trinkgeld': 'tip', 'tgModus': 'tipMode',
  'tgStufen': 'tipSteps', 'tgSplit': 'tipSplit', 'rueckgeld': 'change', 'tgChips': 'tipChips',
  'schnellbar': 'exactCash', 'kassierenModus': 'checkoutMode', 'belegAusgabe': 'receiptOutput',
  'fertigSekunden': 'doneScreenSeconds', 'logoBild': 'logoImage', 'wzSeite': 'watermarkSide',
  'wzPos': 'watermarkX', 'wzPosV': 'watermarkY', 'wzStaerke': 'watermarkStrength', 'logoSkala': 'logoScale',
  'wzSkala': 'watermarkScale', 'glas': 'glass', 'hinweise': 'hints', 'rabattChips': 'discountChips',
};

/// Wie [legacyBusinessKeys] für den Geräteteil.
const Map<String, String> legacyDeviceKeys = {
  'layout': 'layout', 'katpos': 'categoryPosition', 'spaltenExtra': 'extraColumns', 'hoehe': 'tileHeight',
  'touch': 'touch', 'tasten': 'shortcuts', 'druckerAn': 'printerEnabled', 'druckerArt': 'printerType',
  'druckerIp': 'printerIp', 'druckerPort': 'printerPort', 'druckerBt': 'printerBluetoothId',
  'druckerName': 'printerName', 'druckerId': 'printerId', 'druckerDevid': 'printerDeviceId',
  'connectDruckerId': 'connectPrinterId', 'papier': 'paperSize', 'zeichensatz': 'codePage', 'schnitt': 'cut',
  'qrModus': 'qrMode', 'ladeAn': 'drawerEnabled', 'ladeAuto': 'drawerAutoOpen', 'terminalIp': 'terminalIp',
  'terminalPort': 'terminalPort', 'terminalTid': 'terminalTid', 'terminalVia': 'terminalVia',
  'terminalArt': 'terminalType', 'tastenMarken': 'shortcutHints',
};

/// Tasten-Aktionen der inneren Form -> Draht.
const Map<String, String> legacyShortcutActions = {
  'kassieren': 'checkout', 'abschliessen': 'complete', 'abbrechen': 'cancel', 'frei': 'customAmount',
  'bar': 'cash', 'karte': 'card', 'passend': 'exactAmount', 'belege': 'receipts', 'letzteZurueck': 'undoLast',
  'einstellungen': 'settings', 'abmelden': 'logout', 'trinkgeld': 'tip', 'vollbild': 'fullscreen',
  'gegebenLeeren': 'clearTendered', 'korbLeeren': 'clearCart', 'getrennt': 'splitPayment',
};

/// Werte der inneren Form -> Draht, je Drahtfeld; gleichlautende Werte
/// (`gptom`, `S`) stehen nicht darin. Ein Test hält die Tabelle deckungsgleich
/// mit `renames-1.0.json` (`values.pos-settings-defaults.json`).
const Map<String, Map<String, String>> legacyValues = {
  'cardProvider': {'keiner': 'none', 'extern': 'external'},
  'checkoutMode': {'seite': 'page'},
  'discount': {'aus': 'off', 'an': 'on'},
  'discountPresets[]': {'prozent': 'percent', 'betrag': 'amount'},
  'quantity': {'aus': 'off'},
  'receiptOutput': {'druck': 'print', 'mail': 'email', 'fragen': 'ask'},
  'theme': {'klar': 'clear', 'nacht': 'night', 'kontrast': 'contrast'},
  'tileStyle': {'streifen': 'stripe', 'voll': 'full'},
  'tipKinds[]': {'prozent': 'percent', 'aufrunden': 'round_up', 'gesamt': 'total'},
  'tipMode': {'betrag': 'amount', 'gesamt': 'total', 'beides': 'both'},
  'tipStart': {'prozent': 'percent', 'aufrunden': 'round_up', 'gesamt': 'total'},
  'tipKeptMode': {'fragen': 'ask', 'immer': 'always', 'nie': 'never'},
  'tipCardKeptMode': {'fragen': 'ask', 'immer': 'always', 'nie': 'never'},
  'watermark': {'aus': 'off', 'anmeldung': 'login', 'ueberall': 'everywhere'},
  'watermarkSide': {'links': 'left', 'mitte': 'center', 'rechts': 'right'},
  'cartWidth': {'schmal': 'narrow', 'mittel': 'medium', 'breit': 'wide'},
  'keepScreenOn': {'immer': 'always', 'angemeldet': 'signed_in', 'nie': 'never'},
  'categoryPosition': {'oben': 'top', 'links': 'left'},
  'drawerAutoOpen': {'bar': 'cash', 'immer': 'always', 'nie': 'never'},
  'layout': {'rechts': 'right', 'links': 'left', 'vollbild': 'fullscreen'},
  'printerType': {'netz': 'network', 'bt': 'bluetooth'},
  'terminalType': {'keins': 'none'},
  'terminalVia': {'direkt': 'direct'},
};

/// Ein Teil der inneren Form in die Drahtform übersetzen (lesend migrieren).
Map<String, dynamic> _ausAltform(Map<String, dynamic> alt, Map<String, String> schluessel) {
  final raus = <String, dynamic>{};
  for (final e in alt.entries) {
    final neu = schluessel[e.key];
    if (neu == null) continue;
    var wert = e.value;
    if (neu == 'shortcuts' && wert is Map) {
      wert = <String, dynamic>{
        for (final t in wert.entries) (legacyShortcutActions[t.key.toString()] ?? t.key.toString()): t.value,
      };
    } else if (wert is String) {
      wert = legacyValues[neu]?[wert] ?? wert;
    }
    raus[neu] = wert;
  }
  return raus;
}

/// Zwilling von `untangleShortcuts` (Backend, npm `stored`): Aktionen aus
/// [stored] behalten ihre Tasten; jede andere Aktion verliert eine Taste,
/// die eine gespeicherte Aktion beansprucht, außer die beiden dürfen sie
/// teilen ([posShortcutSharedPairs]).
Map<String, Object?> untangleShortcuts(Map<String, Object?> mixed, Map<String, Object?> stored) {
  final beansprucht = <Object?, String>{};
  for (final e in stored.entries) {
    final tasten = e.value;
    if (tasten is! List) continue;
    for (final t in tasten) {
      beansprucht[t] = e.key;
    }
  }
  return {
    for (final e in mixed.entries)
      e.key: e.value is! List || stored.containsKey(e.key)
          ? e.value
          : [
              for (final t in e.value as List)
                if (beansprucht[t] == null || beansprucht[t] == e.key || _darfTeilen(beansprucht[t]!, e.key)) t,
            ],
  };
}

final Set<String> _betriebSchluessel = const PosBusinessSettings().toJson().keys.toSet();
final Set<String> _geraetSchluessel = const PosDeviceSettings().toJson().keys.toSet();

/// Optionale Geraete-Einstellungen: ohne Standardwert, der Server sendet sie
/// nur, wenn sie gesetzt sind (Zwilling von `POS_DEVICE_OPTIONAL_FIELDS`).
/// Sie fehlen darum in den Standardwerten; gelesen werden sie nur als gueltige
/// Kennung, der Schreibweg nimmt Kennung oder `null` (Zuordnung entfernen).
const List<String> posDeviceOptionalFields = ['drawerId'];

/// Optionale Geraete-Schalter: ohne Standardwert, der Server sendet sie nur,
/// wenn sie gespeichert sind (Zwilling von `POS_DEVICE_OPTIONAL_SWITCHES`).
/// Gelesen werden sie nur als Wahrheitswert, der Schreibweg nimmt `true`,
/// `false` oder `null` (entfernen); fehlt `printerHint`, gilt an.
const List<String> posDeviceOptionalSwitches = ['printerHint'];

/// Optionale Geraete-Texte: was der Drucker ueber sich verraet (Zwilling von
/// `POS_DEVICE_OPTIONAL_TEXTS`, Backend `GERAET_OPTIONAL.druckerModell` und
/// `.druckerSerie`). Ohne Standardwert, der Server sendet sie nur, wenn sie
/// gespeichert sind, auch als ''. Gelesen nur in der Form
/// [isPosPrinterIdentityText]; der Schreibweg nimmt nur diese Form (kein
/// `null`: '' setzt die Kennung zurueck).
const List<String> posDeviceOptionalTexts = ['printerModel', 'printerSerial'];

/// Druckbares ASCII (Leerzeichen bis Tilde), 0 bis 64 Zeichen (Backend `kennungstext`).
final RegExp _druckerKennungstext = RegExp(r'^[\x20-\x7E]{0,64}$');

/// Hat [value] die Form einer Drucker-Kennung (Modell, Seriennummer)?
bool isPosPrinterIdentityText(Object? value) => value is String && _druckerKennungstext.hasMatch(value);

/// Optionale Betriebs-Schalter: ohne Standardwert, der Server sendet sie nur,
/// wenn sie gespeichert sind (Zwilling von `POS_BUSINESS_OPTIONAL_FIELDS`).
/// Gelesen nur als Wahrheitswert; fehlt einer, gilt sein wirksamer Standard
/// ([posTipKeptByDefault]: aus, [posCustomDiscountAllowed]: an,
/// [posTipCardKeptByDefault]: aus, [posTipSelfPayout]: an,
/// [posPrinterSuggestionOff]: aus, `posCustomersEnabled`: aus,
/// `posParkCartsEnabled`: aus).
const List<String> posBusinessOptionalFields = [
  'tipKeptByDefault', 'customDiscountAllowed', 'tipCardKeptByDefault', 'tipSelfPayout', 'printerSuggestionOff',
  'customers', 'parkCarts',
];

/// Optionale Betriebs-Kennungen (Zwilling von `POS_BUSINESS_OPTIONAL_IDS`):
/// ohne Standardwert, der Server sendet sie nur, wenn sie gesetzt sind.
/// Gelesen nur als gültige Nummer ([isPosSumupMerchantCode]); der Schreibweg
/// nimmt die Nummer oder `null` (Bindung lösen).
const List<String> posBusinessOptionalIds = ['sumupMerchantCode'];

final RegExp _sumupHaendler = RegExp(r'^[A-Za-z0-9]{4,20}$');

/// Ist [value] eine SumUp-Händlernummer (Backend `sumup-kasse-core.HAENDLER_MUSTER`)?
bool isPosSumupMerchantCode(Object? value) => value is String && _sumupHaendler.hasMatch(value);

/// Optionale Betriebs-Einstellungen mit Wertemenge (Zwilling von
/// `POS_BUSINESS_OPTIONAL_CHOICES`): ohne Standardwert, der Server sendet sie
/// nur, wenn sie gespeichert sind. `tipKinds` ist eine Liste, `tipStart`,
/// `tipKeptMode` und `tipCardKeptMode` je ein Wert.
const List<String> posBusinessOptionalChoices = ['tipKinds', 'tipStart', 'tipKeptMode', 'tipCardKeptMode'];

/// Optionale Betriebs-Listen aus Objekten (Zwilling von
/// `POS_BUSINESS_OPTIONAL_LISTS`): ohne Standardwert, der Server sendet sie nur,
/// wenn sie gespeichert sind (auch als leere Liste). Der Leser uebernimmt die
/// Eintraege mit der Form einer Vorlage; eine mit unbekannter Art faellt weg.
const List<String> posBusinessOptionalLists = ['discountPresets'];

/// Die lesbaren Vorlagen einer Liste vom Draht; keine Liste -> `null` (Feld
/// fehlt). Zwilling von `_vorlagenLesen`: Name als Text, bekannte Art, ganzzahliges
/// Wertfeld der Art; alles andere faellt weg.
List<PosDiscountPreset>? _vorlagenLesen(Object? wert) {
  if (wert is! List) return null;
  final raus = <PosDiscountPreset>[];
  for (final e in wert) {
    if (e is! Map || e['name'] is! String) continue;
    final name = e['name'] as String;
    if (e['kind'] == 'percent' && _sicherGanz(e['percentBp'])) {
      raus.add(PosDiscountPreset(name: name, kind: PosDiscountPresetKind.percent, percentBp: (e['percentBp'] as num).toInt()));
    } else if (e['kind'] == 'amount' && _sicherGanz(e['amountCents'])) {
      raus.add(PosDiscountPreset(name: name, kind: PosDiscountPresetKind.amount, amountCents: (e['amountCents'] as num).toInt()));
    }
  }
  return List.unmodifiable(raus);
}

/// Ganzzahl im sicheren JavaScript-Bereich (`Number.isSafeInteger`).
bool _sicherGanz(Object? w) => w is num && w == w.truncateToDouble() && w.abs() <= 9007199254740991;

/// Optionale Geraete-Einstellungen mit Wertemenge (`POS_DEVICE_OPTIONAL_CHOICES`);
/// `printerIdentitySource` ohne Katalog, Werte [PosPrinterIdentitySource].
const List<String> posDeviceOptionalChoices = ['cartWidth', 'keepScreenOn', 'printerIdentitySource'];

/// Wirksame Trinkgeld-Arten: die gespeicherten, sonst alle drei
/// (Zwilling von `posTipKinds`).
List<PosTipKind> posTipKinds(PosBusinessSettings? business) {
  final k = business?.tipKinds;
  return k != null && k.isNotEmpty ? List.of(k) : List.of(PosTipKind.values);
}

/// Wirksame Start-Art: die gespeicherte, wenn sie angeboten wird, sonst
/// Prozent (oder die erste angebotene Art); Zwilling von `posTipStart`.
PosTipKind posTipStart(PosBusinessSettings? business) {
  final arten = posTipKinds(business);
  final start = business?.tipStart;
  if (start != null && arten.contains(start)) return start;
  return arten.contains(PosTipKind.percent) ? PosTipKind.percent : arten.first;
}

/// Wirksame Breite der rechten Spalte; ohne Angabe schmal (`posCartWidth`).
PosCartWidth posCartWidth(PosDeviceSettings? device) => device?.cartWidth ?? PosCartWidth.narrow;

/// Wirksame Einstellung „Bildschirm wach“; ohne Angabe
/// [PosKeepScreenOn.signedIn] (Zwilling von `posKeepScreenOn`).
PosKeepScreenOn posKeepScreenOn(PosDeviceSettings? device) => device?.keepScreenOn ?? PosKeepScreenOn.signedIn;

/// Schlaegt die Kasse gefundene Drucker nie vor? Fehlt die Einstellung, gilt
/// nein: sie schlaegt vor (Zwilling von `posPrinterSuggestionOff`).
bool posPrinterSuggestionOff(PosBusinessSettings? business) => business?.printerSuggestionOff == true;

/// Hinweis „Drucker antwortet nicht“ an den Druckknoepfen an? Fehlt die
/// Einstellung, gilt ja (Zwilling von `posPrinterHint`).
bool posPrinterHint(PosDeviceSettings? device) => device?.printerHint != false;

/// Bar-Trinkgeld „gleich behalten“ vorbelegt? Fehlt die Einstellung, gilt aus
/// (Zwilling von `posTipKeptByDefault`).
bool posTipKeptByDefault(PosBusinessSettings? business) => business?.tipKeptByDefault == true;

/// Darf an der Kasse ein eigener Rabatt (Betrag oder Prozent) eingetippt
/// werden? Fehlt die Einstellung, gilt ja (Zwilling von `posCustomDiscountAllowed`).
bool posCustomDiscountAllowed(PosBusinessSettings? business) => business?.customDiscountAllowed != false;

/// Wirksame Stufe „Trinkgeld gleich behalten“: die gespeicherte, sonst
/// [PosTipKeptMode.ask] (fehlt, unbekannt, Altwert); Zwilling von `posTipKeptMode`.
PosTipKeptMode posTipKeptMode(PosBusinessSettings? business) => business?.tipKeptMode ?? PosTipKeptMode.ask;

/// Kartentrinkgeld „gleich behalten“ (bar aus der Lade) vorbelegt? Fehlt die
/// Einstellung, gilt aus (Zwilling von `posTipCardKeptByDefault`).
bool posTipCardKeptByDefault(PosBusinessSettings? business) => business?.tipCardKeptByDefault == true;

/// Wirksame Stufe fuer Kartentrinkgeld: die gespeicherte, sonst
/// [PosTipKeptMode.ask] (fehlt, unbekannt, Altwert); Zwilling von `posTipCardKeptMode`.
PosTipKeptMode posTipCardKeptMode(PosBusinessSettings? business) => business?.tipCardKeptMode ?? PosTipKeptMode.ask;

/// Zahlen sich Mitarbeiter ihr Trinkgeld selbst aus (Not-Aus)? Fehlt die
/// Einstellung, gilt ja (Zwilling von `posTipSelfPayout`).
bool posTipSelfPayout(PosBusinessSettings? business) => business?.tipSelfPayout != false;

/// Zahlart des Trinkgelds, nach der die Stufe gilt: bar (`tipKeptMode`) oder
/// Karte (`tipCardKeptMode`). Zwilling von `TipPaymentKind` (`'cash' | 'card'`).
enum TipPaymentKind {
  cash,
  card;

  /// Der Wert am Draht und im npm-Zwilling.
  String get value => name;
}

/// Ergebnis von [tipKeptFor]: zeigt die Kasse den Schalter, und wird das
/// Trinkgeld gleich behalten?
typedef TipKeptDecision = ({bool showSwitch, bool kept});

/// Die eine Regel fuer Web-Kasse und Kassen-App beim Trinkgeld:
/// [PosTipKeptMode.ask] zeigt den Schalter, gewaehlt ist [wanted] (die Wahl am
/// Schalter), sonst die Vorbelegung (`tipKeptByDefault` bzw. bei Karte
/// `tipCardKeptByDefault`); `always` bzw. `never` zeigen keinen Schalter und
/// behalten gleich bzw. lassen offen, eine Schalterwahl zaehlt dann nicht.
/// `kept` geht als `KeckTip.keptByEmployee` an den Beleg (der Server erzwingt
/// die Stufe dort nicht). [method] waehlt die Stufe der Zahlart: ohne Angabe
/// bar wie bisher, [TipPaymentKind.card] die Karten-Stufe (Spec
/// 2026-11-11-kartentrinkgeld, § 4.1) -- „gleich behalten“ heisst bei Karte:
/// bar aus der Lade nehmen. Zwilling von `tipKeptFor`.
TipKeptDecision tipKeptFor(PosBusinessSettings? business, [bool? wanted, TipPaymentKind method = TipPaymentKind.cash]) {
  final karte = method == TipPaymentKind.card;
  final stufe = karte ? posTipCardKeptMode(business) : posTipKeptMode(business);
  return switch (stufe) {
    PosTipKeptMode.always => (showSwitch: false, kept: true),
    PosTipKeptMode.never => (showSwitch: false, kept: false),
    PosTipKeptMode.ask => (
        showSwitch: true,
        kept: wanted ?? (karte ? posTipCardKeptByDefault(business) : posTipKeptByDefault(business)),
      ),
  };
}

/// Was mit dem Trinkgeld dieses Verkaufs geschieht ([tipStatus]): gleich
/// behalten oder offen. Zwilling von `TipStatusKind`.
enum TipStatusKind {
  kept,
  open;

  /// Der Wert im npm-Zwilling.
  String get value => name;
}

/// Ergebnis von [tipStatus]: [TipStatusKind.kept] = gleich behalten,
/// [TipStatusKind.open] = offen; `key` die Zeile aus dem Katalog mit
/// `{amount}`. Zwilling von `TipStatus`.
typedef TipStatus = ({TipStatusKind status, String key});

/// Die eine Zeile beim Kassieren und auf der Fertig-Seite (Spec
/// 2026-11-11-kartentrinkgeld, § 4.4): sie sagt, was mit dem
/// Mitarbeiter-Trinkgeld wirklich geschieht -- nicht die Stufe, sondern das
/// Ergebnis von [tipKeptFor] (und bei Karte der Deckung durch das Soll, F1).
/// Bar: „{amount} gleich einstecken“ / „{amount} in der Lade lassen“, Karte:
/// „{amount} aus der Lade nehmen“ / „{amount} später auszahlen“. Den Text
/// liefert `labelText(key, {'amount': …})`. Zwilling von `tipStatus`.
TipStatus tipStatus(TipPaymentKind method, bool kept) => switch ((method, kept)) {
      (TipPaymentKind.card, true) => (status: TipStatusKind.kept, key: 'tip.line_card_kept'),
      (TipPaymentKind.card, false) => (status: TipStatusKind.open, key: 'tip.line_card_open'),
      (TipPaymentKind.cash, true) => (status: TipStatusKind.kept, key: 'tip.line_cash_kept'),
      (TipPaymentKind.cash, false) => (status: TipStatusKind.open, key: 'tip.line_cash_open'),
    };

final RegExp _optionaleKennung = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// Ist [value] eine gueltige optionale Kennung (Backend `ladeKennung`)?
bool isPosOptionalId(Object? value) => value is String && _optionaleKennung.hasMatch(value);

/// Form eines optionalen Wahlfeldes beim Mischen: `null` entfernt es,
/// `tipKinds` ist sonst eine nichtleere Liste von Texten, die anderen ein
/// nichtleerer Text. Den Wert selbst prueft der Server.
void _pruefeWahlfeld(String teil, String feld, Object? wert) {
  if (wert == null) return;
  if (feld == 'tipKinds') {
    if (wert is! List || wert.isEmpty || !wert.every((e) => e is String && e.isNotEmpty)) {
      throw ArgumentError('$teil.$feld: eine nichtleere Liste von Texten erwartet');
    }
    return;
  }
  if (wert is! String || wert.isEmpty) throw ArgumentError('$teil.$feld: ein Text erwartet');
}

void _pruefeAenderung(String teil, Map<String, dynamic> aenderung, Set<String> bekannt, Map<String, String> altform) {
  for (final e in aenderung.entries) {
    if (!bekannt.contains(e.key)) {
      final neu = altform[e.key];
      throw ArgumentError('$teil.${e.key}: unbekanntes Feld'
          '${neu != null && neu != e.key ? ' (Schluessel aus 9.x, heute $neu)' : ''}');
    }
    if (isLegacyValue0x(e.key, e.value)) {
      throw ArgumentError('$teil.${e.key}: Wert der inneren Form 0.x (${e.value}), '
          'heute ${legacyValues[e.key]![e.value]}');
    }
    final wert = e.value;
    if (wert is List) {
      final alt = legacyValues['${e.key}[]'];
      for (final eintrag in wert) {
        if (alt != null && alt.containsKey(eintrag)) {
          throw ArgumentError('$teil.${e.key}: Wert der inneren Form 0.x ($eintrag), heute ${alt[eintrag]}');
        }
      }
    }
    if (e.key == 'shortcuts' && wert is Map) {
      for (final aktion in wert.keys) {
        final neu = legacyShortcutActions[aktion];
        if (neu != null) throw ArgumentError('$teil.shortcuts.$aktion: Tasten-Aktion aus 9.x, heute $neu');
      }
    }
  }
}

/// Ist [value] ein Wert der inneren Form 0.x für dieses Drahtfeld?
bool isLegacyValue0x(String field, Object? value) => legacyValues[field]?.containsKey(value) ?? false;

// ------------------------------------------------------------------ Helfer

/// Standard + Gespeichertes, Zwilling von `mergePosSettings`: nur Schlüssel,
/// die der Standard führt; Karten (`vatRates`, `tipSteps`, `shortcuts`) je
/// Eintrag; ein Wert der inneren Form 0.x und eine deutsche Tasten-Aktion
/// bleiben draußen; `null` zählt als nicht gesetzt.
Map<String, dynamic> _mische(Map<String, dynamic> standard, Map<String, dynamic> gespeichert) {
  final out = <String, dynamic>{...standard};
  for (final e in gespeichert.entries) {
    final key = e.key;
    if (!standard.containsKey(key)) continue;
    final wert = e.value;
    final alt = out[key];
    if (alt is Map && wert is Map) {
      out[key] = <String, dynamic>{
        ...Map<String, dynamic>.from(alt),
        for (final k in wert.entries)
          if (!(key == 'shortcuts' && legacyShortcutActions.containsKey(k.key))) k.key.toString(): k.value,
      };
    } else if (wert != null) {
      if (isLegacyValue0x(key, wert)) continue;
      out[key] = wert;
    }
  }
  return out;
}

/// Steuersatz als Schlüssel, wie ihn das Backend schreibt: ganze Sätze ohne
/// Nachkomma („20"), gebrochene mit („4.9").
String _satzSchluessel(double satz) =>
    satz == satz.roundToDouble() ? satz.toInt().toString() : satz.toString();

bool _bool(Object? wert, bool standard) => wert is bool ? wert : standard;

String _text(Object? wert, String standard) => wert is String ? wert : standard;

/// Ganze Zahl im Bereich; ein Wert außerhalb (etwa ein weiterer Bereich eines
/// neueren Servers) wird wie ein unbekannter Aufzählungswert in [fremd]
/// festgehalten, nie still ersetzt.
int _ganz(Map<String, dynamic> g, String feld, int min, int max, int standard, Map<String, Object> fremd) {
  final wert = g[feld];
  if (wert is num && wert == wert.roundToDouble() && wert >= min && wert <= max) return wert.toInt();
  if (wert is String || wert is num) fremd[feld] = wert as Object;
  return standard;
}

/// Wert aus einer Wertemenge; ein unbekannter Wert (Text oder Zahl) wird
/// wörtlich in [fremd] festgehalten, das Feld bekommt den Standard.
T _wahl<T extends PosSettingValue>(Map<String, dynamic> g, String feld, List<T> werte, T standard, Map<String, Object> fremd) {
  final wert = g[feld];
  for (final e in werte) {
    if (e.value == wert) return e;
  }
  if (wert is String || wert is num) fremd[feld] = wert as Object;
  return standard;
}

/// Optionaler Wert ohne Standardwert (`tipStart`, `cartWidth`): bekannt ->
/// Wert; ein Wert der inneren Form 0.x oder eine falsche Form fehlt still; ein
/// anderer Text bleibt woertlich in [fremd] (kuenftiger Wert des Servers).
T? _wahlOptional<T extends PosSettingValue>(Map<String, dynamic> raw, String feld, List<T> werte, Map<String, Object> fremd) {
  final wert = raw[feld];
  if (wert is! String || wert.isEmpty) return null;
  for (final e in werte) {
    if (e.value == wert) return e;
  }
  if (legacyValues[feld]?.containsKey(wert) ?? false) return null;
  fremd[feld] = wert;
  return null;
}

/// Optionale Liste von Werten (`tipKinds`): nichtleer, nur Texte der Menge,
/// ohne Dubletten. Eine Liste von Texten, die davon abweicht (neue Art,
/// Doppel), bleibt woertlich in [fremd], die Kasse arbeitet mit den bekannten
/// Arten davon (keine bekannte: wie fehlend); leer, mit Altwerten oder in
/// falscher Form fehlt sie still.
List<T>? _wahlliste<T extends PosSettingValue>(Map<String, dynamic> raw, String feld, List<T> werte, Map<String, Object> fremd) {
  final wert = raw[feld];
  if (wert is! List || wert.isEmpty || !wert.every((e) => e is String && e.isNotEmpty)) return null;
  final alt = legacyValues['$feld[]'];
  if (alt != null && wert.any((e) => alt.containsKey(e))) return null;
  // Wie npm bietet die Kasse nur die bekannten Arten an, in der Reihenfolge des
  // Servers und ohne Dubletten; die rohe Liste bleibt in [fremd] (Rueckweg).
  final out = <T>[];
  var abweichend = false;
  for (final e in wert) {
    final treffer = werte.where((w) => w.value == e);
    if (treffer.isEmpty || out.contains(treffer.first)) {
      abweichend = true;
      continue;
    }
    out.add(treffer.first);
  }
  if (abweichend) fremd[feld] = List<Object?>.unmodifiable(wert);
  if (out.isEmpty) return null;
  return List.unmodifiable(out);
}

int _ausListe(Map<String, dynamic> g, String feld, List<int> erlaubt, int standard, Map<String, Object> fremd) {
  final wert = g[feld];
  if (wert is num && wert == wert.roundToDouble() && erlaubt.contains(wert.toInt())) return wert.toInt();
  if (wert is String || wert is num) fremd[feld] = wert as Object;
  return standard;
}

/// Landkarte je Schlüssel mischen: neue Sätze/Stufen kommen beim Altbestand
/// an; Einträge, die der Standard nicht kennt, bleiben stehen (ein neuer Satz
/// des Servers).
Map<String, bool> _karte(Object? wert, Map<String, bool> standard) {
  if (wert is! Map) return standard;
  final out = <String, bool>{...standard};
  for (final e in wert.entries) {
    if (e.value is bool) out[e.key.toString()] = e.value as bool;
  }
  return out;
}

/// Tastenbelegung je Aktion mischen; eine Aktion, die dieses Paket nicht
/// kennt, bleibt stehen (siehe [unknownPosSettingValues]).
Map<String, List<String>> _tastenkarte(Object? wert, Map<String, List<String>> standard) {
  final out = <String, List<String>>{for (final e in standard.entries) e.key: [...e.value]};
  if (wert is! Map) return out;
  for (final e in wert.entries) {
    final tasten = e.value;
    if (tasten is List) out[e.key.toString()] = tasten.whereType<String>().toList();
  }
  return out;
}

/// Zahlenliste (Chips): höchstens fünf, eindeutig, in der Reihenfolge des
/// Chefs. Eine Liste, die davon abweicht (mehr Einträge, Doppel, keine Zahl),
/// bleibt wörtlich in [fremd], die Kasse arbeitet mit dem bereinigten Teil.
List<double> _zahlenliste(Map<String, dynamic> g, String feld, List<double> standard, Map<String, Object> fremd) {
  final wert = g[feld];
  if (wert is! List) {
    if (wert is String || wert is num) fremd[feld] = wert as Object;
    return standard;
  }
  final out = <double>[];
  for (final e in wert) {
    final zahl = e is num ? e.toDouble() : null;
    if (zahl == null || out.contains(zahl)) continue;
    out.add(zahl);
    if (out.length == 5) break;
  }
  if (out.length != wert.length) fremd[feld] = List<Object?>.unmodifiable(wert);
  return out;
}
