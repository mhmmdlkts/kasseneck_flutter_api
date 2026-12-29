import 'dart:async';

import 'package:http/http.dart' as http;

import '../aufrufe.dart';
import '../kasse/bestellungen.dart' show PlatformOrderCount, bestellzahlLesen;
import '../kasse/einstellungen.dart';
import '../kasse/pfand.dart' show CashRegisterDeposit;
import '../v3.dart';
import 'fehler.dart';
import 'transport.dart';
import 'verbindung.dart';

export '../kasse/bestellungen.dart' show PlatformOrderCount;
export 'codes.dart';
export 'fehler.dart';
export 'transport.dart' show RegisterTransport, kRegisterBaseUrl;
export 'verbindung.dart';

/// Kopplung und Anmeldung eines Kassengeräts — der Zwilling von
/// `register/pairing.ts` im JS-Paket `@kreiseck/kasseneck-api`.
///
/// Diese Aufrufe laufen **ohne jede Identität**: vor ihnen gibt es weder
/// ID-Token noch Sitzung noch `api_key`. Der Kopplungs-Code bzw. das
/// Gerätegeheimnis ist der Nachweis. Deshalb stehen sie bewusst neben
/// `KasseneckApi` (die braucht einen `api_key`) und nicht darin — es soll im
/// Paket keinen Weg geben, einen anmeldungsfreien Client für *alle* Aufrufe zu
/// bekommen.
///
/// Der Ablauf einer Kasse:
///
/// 1. Im Panel wird ein Gerät angelegt → achtstelliger Code (15 Minuten gültig,
///    einmal verwendbar).
/// 2. [RegisterClient.pairRegisterDevice] tauscht ihn gegen den dauerhaften
///    Ausweis des Geräts (`ownerUid`, `deviceId`, `deviceSecret`). Das
///    Geheimnis liefert das Backend genau **einmal** aus — es gehört in den
///    sicheren Speicher des Systems (Keychain/Keystore), nicht in einfache
///    Einstellungen.
/// 3. [RegisterClient.listRegisterUsersForDevice] liefert die Benutzer, die
///    PIN-Regel und den Anmeldemodus für den Anmeldebildschirm.
/// 4. [RegisterClient.registerUserLogin] bzw. [RegisterClient.registerPinLogin]
///    eröffnet die Sitzung: Custom Token (→ Firebase → ID-Token) plus
///    `sessionId`.

/// Was das Gerät über sich sagt — fürs Panel („welches Gerät ist das?").
class RegisterClientInfo {
  const RegisterClientInfo({this.userAgent, this.platform, this.language, this.tz, this.screen, this.app});

  final String? userAgent;
  final String? platform;
  final String? language;

  /// IANA-Zeitzone, z. B. `Europe/Vienna`.
  final String? tz;
  final ({int w, int h})? screen;

  /// Welcher Build der Anwendung gerade läuft, in derselben Form wie die
  /// Client-Kennung der Transporte (`clientHeader`, `kasse-app/1.0.3+34`). Bei einer Störungsmeldung die
  /// entscheidende Angabe: ohne sie lässt sich ein alter Build weder belegen
  /// noch ausschließen. Das Backend kürzt auf 80 Zeichen und zählt die
  /// Kopplung und Anmeldung über diesen Wert (`register_devices/{id}.client`).
  final String? app;

  Map<String, dynamic> toJson() => {
        if (userAgent != null) 'userAgent': userAgent,
        if (platform != null) 'platform': platform,
        if (language != null) 'language': language,
        if (tz != null) 'tz': tz,
        if (screen != null) 'screen': {'w': screen!.w, 'h': screen!.h},
        if (app != null) 'app': app,
      };
}

/// Standort (freiwillig); Grundlage der Standortsperre.
class RegisterGeo {
  const RegisterGeo({required this.lat, required this.lng, this.acc});

  final double lat;
  final double lng;

  /// Genauigkeit in Metern.
  final double? acc;

  Map<String, dynamic> toJson() => {'lat': lat, 'lng': lng, if (acc != null) 'acc': acc};
}

/// Ergebnis der Kopplung — der vollständige Ausweis dieses Geräts.
///
/// **Das Speicherformat der App bleibt, wie es ist** (Nachtrag §9, B2): wer
/// den Ausweis ablegt, bildet [companyName]/[cashregisterLabel]/
/// [testEnvironment] auf seine bisherigen Felder ab. Die Aufrufe dieses
/// Pakets brauchen aus einem abgelegten Satz nur `ownerUid`, `deviceId`,
/// `deviceSecret` (und `cashregisterId` beim Login); ein Gerät, das mit 9.x
/// gekoppelt wurde, meldet sich darum ohne neue Kopplung an.
class PairedRegisterDevice {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {
    'deviceId', 'deviceSecret', 'ownerUid', 'cashregisterId', 'companyName', 'cashregisterLabel', 'testEnvironment',
    'inherited',
  };

  /// Zusaetzliche Felder, wenn die Taxi-App koppelt (`deviceKind: 'taxi'`).
  static const Set<String> taxiFields = {'deviceKind', 'driverName'};

  const PairedRegisterDevice({
    required this.ownerUid,
    required this.deviceId,
    required this.deviceSecret,
    required this.cashregisterId,
    required this.companyName,
    required this.cashregisterLabel,
    this.testEnvironment = false,
    this.inherited,
    this.deviceKind,
    this.driverName,
  });

  /// Kunde, unter dem das Gerät hängt.
  final String ownerUid;
  final String deviceId;

  /// Geheimnis dieses Geräts; das Backend liefert es genau einmal aus.
  final String deviceSecret;

  /// Kasse, an die die Kopplung dieses Gerät gebunden hat.
  final String cashregisterId;

  /// Das Gerät hängt an einer Test-Umgebung (`kr_test_`-Konto). Die Kasse
  /// muss es zeigen: ein Beleg von dort ist kein gültiger Beleg, und wer das
  /// nicht sieht, hält ihn für einen.
  final bool testEnvironment;

  /// Firmenname des Betriebs — Anzeige, kann leer sein.
  final String companyName;

  /// Bezeichnung der Kasse — Anzeige, kann leer sein.
  final String cashregisterLabel;

  /// Was der Server bei dieser Kopplung von einem Vorgaenger derselben Kasse
  /// uebernommen hat ([pairingInherited]); `null` = nichts. Die Kasse kann es
  /// kurz anzeigen („Drucker uebernommen“). Nur unter `/api/v3`; eine
  /// fehlende oder unlesbare Angabe ist `null`, nie ein Fehler: der
  /// Kopplungs-Code ist dann schon verbraucht. Ein kuenftiger Wert des Servers
  /// kommt als Text durch. Kein Teil des Ausweises: ein aus dem Speicher
  /// gebautes Geraet laesst es weg.
  final String? inherited;

  /// Art des Geraets, wie der Server sie gekoppelt hat; nur bei der Taxi-App
  /// (`taxi`), sonst `null`.
  final String? deviceKind;

  /// Taxi-App: Name des Fahrers, fuer den der Code galt; `null` bei einem Code
  /// ohne Fahrer. Reine Anzeige.
  final String? driverName;
}

/// Was eine Kopplung von einem Vorgaenger derselben Kasse uebernehmen kann
/// ([PairedRegisterDevice.inherited], Zwilling von `PAIRING_INHERITED`):
/// `printer` = nur den Drucker eines Geraets derselben Art (Kassen-App oder
/// Browser), bevorzugt des Geraets, das zuletzt damit gedruckt hat; `all` =
/// dieselbe Installation (`installationId`) kam wieder und erhaelt ihre
/// Geraete-Einstellungen ohne Kartenterminal und Kartenanbieter zurueck.
const List<String> pairingInherited = ['printer', 'all'];

/// Art eines Kassen-Benutzers. Ein künftiger, hier unbekannter Wert gilt als
/// [person] — beim Lesen ist dieses Paket tolerant.
enum RegisterUserKind { person, device }

/// Ein Kassen-Benutzer, wie ihn der Anmeldebildschirm zeigt.
class RegisterUserSummary {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {'id', 'name', 'kind', 'pinPolicyOutdated'};

  const RegisterUserSummary({
    required this.id,
    required this.name,
    required this.kind,
    required this.pinPolicyOutdated,
  });

  final String id;

  /// Anzeigename; kann leer sein.
  final String name;
  final RegisterUserKind kind;

  /// Die PIN wurde noch nicht unter der aktuellen Regel gesetzt: die Kasse
  /// zeigt das Freifeld statt der Kästchen.
  final bool pinPolicyOutdated;
}

/// PIN-Regel des Betriebs — daraus baut die Kasse Kästchen und Tastatur.
class RegisterPinPolicy {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {'length', 'charset'};

  const RegisterPinPolicy({required this.length, required this.charset});

  /// Feste Stellenzahl (Backend: 3 bis 6).
  final int length;

  /// `digits` (nur 0 bis 9) oder `alphanumeric` (0 bis 9 plus
  /// Kopplungs-Alphabet); ein künftiger Wert kommt unverändert durch.
  final String charset;
}

/// Anmeldemodus des Geräts (Draht `select_user` bzw. `pin`); ein unbekannter
/// künftiger Wert gilt als [selectUser]: das Backend weist eine Anmeldung
/// ohne Auswahl ohnehin mit `login_mode_select_user` ab.
enum RegisterLoginMode { selectUser, pin }

/// Darf die gebundene Kasse Belege erstellen? `ready: false` mit dem Grund
/// (Menschentext) etwa bei fehlender Signaturkarte oder fehlendem Startbeleg.
class RegisterCashregisterState {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {'ready', 'reason', 'stockLocationId', 'deposit', 'cardTips'};

  const RegisterCashregisterState({
    required this.ready,
    this.reason,
    this.stockLocationId,
    this.deposit,
    this.cardTips = false,
  });

  final bool ready;
  final String? reason;

  /// Lager-Standort der Kasse; `null` = Standard-Standort des Betriebs (der
  /// Server laesst das Feld dann weg).
  final String? stockLocationId;

  /// Pfand & Leergut der Kasse (Ruecknahme, Vorgaben); `null`, solange der
  /// Betrieb kein Pfand eingeschaltet hat (der Server laesst den Block dann weg).
  final CashRegisterDeposit? deposit;

  /// Kartentrinkgeld laeuft an diesem Konto ueber die Kasse (Spec
  /// 2026-11-11-kartentrinkgeld, § 7): die Kasse zeigt die Karten-Stufe, die
  /// Trinkgeld-Zeile nach dem Kassieren und „Mein Trinkgeld“. Nur ein echtes
  /// `true` am Draht schaltet um; fehlt es (oder steht etwas anderes da),
  /// bleibt es `false` und die Kasse genau wie bisher.
  final bool cardTips;
}

/// Antwort von [RegisterClient.listRegisterUsersForDevice].
class RegisterDeviceUsers {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {'users', 'policy', 'loginMode', 'locationLock', 'testEnvironment', 'settings', 'receiptHeader', 'cashregister'};

  const RegisterDeviceUsers({
    required this.users,
    required this.policy,
    required this.loginMode,
    required this.locationLock,
    this.testEnvironment = false,
    required this.settings,
    required this.receiptHeader,
    this.cashregister,
  });

  /// Im Modus [RegisterLoginMode.pin] bewusst leer — Namen haben am nur-PIN-Gerät nichts verloren.
  final List<RegisterUserSummary> users;

  /// `null`, wenn das Backend (noch) keine brauchbare Regel nennt — dann zeigt
  /// die Kasse das Freifeld statt Kästchen mit erratener Stellenzahl.
  final RegisterPinPolicy? policy;
  final RegisterLoginMode loginMode;

  /// Der Betrieb verlangt die Ortung beim Login.
  final bool locationLock;

  /// Das Gerät hängt an einer Test-Umgebung, siehe [PairedRegisterDevice].
  final bool testEnvironment;

  /// Kassen-Einstellungen (betriebsweit + Gerät), mit den Standardwerten
  /// gemischt – die Kasse bekommt nie ein halbes Bild. Der Block `vouchers`
  /// steht in dieser Antwort nicht: `settings.vouchers` bleibt der Standard
  /// (Verkaufen aus) und geht nie in `settings.toJson()`; den echten Stand
  /// liefert nur `getKasseSettings`.
  final PosSettings settings;

  /// Belegkopf des Betriebs als Rohdaten (`company`, Anschrift, `vatId`,
  /// Fußzeilen).
  final Map<String, dynamic>? receiptHeader;

  /// Stand der gebundenen Kasse; `null`, wenn das Backend keinen nennt.
  final RegisterCashregisterState? cashregister;
}

/// Reichweite eines Rechts.
enum RegisterScope { none, own, all }

/// Rechte eines Kassen-Benutzers.
///
/// **Ein fehlendes Recht gilt als nicht erteilt** — die Oberfläche soll im
/// Zweifel weniger anbieten; die tatsächliche Grenze zieht ohnehin das Backend.
/// Einzige Ausnahme ist [stockView] (fehlt = erteilt, wie im Backend); sie
/// liest man ueber [stockViewOf].
/// [cancelScope] und [receiptsScope] sind **keine** Schalter: wer sie als
/// Ja/Nein liest, nimmt jedem Kassier die eigenen Belege und dem Chef das
/// Stornieren.
class RegisterUserPerms {
  const RegisterUserPerms({
    this.sell = false,
    this.cancel = false,
    this.articles = false,
    this.layout = false,
    this.reports = false,
    this.takeover = false,
    this.drawer = false,
    this.discount = false,
    this.tipAssign = false,
    this.stockView,
    this.stockCosts = false,
    this.stockMove = false,
    this.stockLoss = false,
    this.stocktakeCount = false,
    this.stocktakeClose = false,
    this.stockLocation = false,
    this.voucherSell,
    this.voucherRedeem,
    this.voucherManage,
    this.depositReturn,
    this.cancelScope = RegisterScope.none,
    this.receiptsScope = RegisterScope.all,
    this.other = const {},
  });

  /// Rechte aus der Antwort des Backends lesen. Derselbe Weg, den auch die
  /// Anmeldung nimmt — offen gelegt, damit die Zwillingsprüfung ihn benutzen
  /// kann, ohne einen zweiten Parser zu bauen.
  factory RegisterUserPerms.fromJson(Map<String, dynamic> raw) => _rechte(raw);

  /// Belege ausstellen.
  final bool sell;

  /// Stornieren (Schalter; die Reichweite steht in [cancelScope]).
  final bool cancel;

  /// Artikelstamm bearbeiten.
  final bool articles;

  /// Beleglayout/Kassen-Einstellungen bearbeiten (Chef).
  final bool layout;

  /// Berichte ansehen.
  final bool reports;

  /// Eine belegte Kasse übernehmen (nur Kassen-Chef).
  final bool takeover;

  /// Kassenlade ohne Verkauf öffnen.
  final bool drawer;

  /// Rabatt geben.
  final bool discount;

  /// Trinkgeld anderen zuweisen.
  final bool tipAssign;

  /// Lager: Standorte und Mengen sehen. `null`, wenn der Schluessel fehlt –
  /// das gilt hier, anders als bei allen anderen Rechten, als **erteilt**
  /// (wie im Backend). Darum kein `bool`: die Entscheidung trifft
  /// [stockViewOf], nicht dieses Feld.
  final bool? stockView;

  /// Lager: Einkaufswerte sehen (`values` in `listMyStock`); gibt nur der
  /// Inhaber frei.
  final bool stockCosts;

  /// Lager: Wareneingang, Umbuchen.
  final bool stockMove;

  /// Lager: Abgang, Zustand, Gegenbuchung.
  final bool stockLoss;

  /// Inventur: zaehlen.
  final bool stocktakeCount;

  /// Inventur: abschliessen.
  final bool stocktakeClose;

  /// Standort der Kasse waehlen (`setMyCashregisterStockLocation`).
  final bool stockLocation;

  /// Gutschein verkaufen. `null`, wenn der Schluessel fehlt (alter Server);
  /// entschieden wird ueber [voucherPermsOf], nicht an diesem Feld.
  final bool? voucherSell;

  /// Gutschein einloesen (`checkVoucher`, Einloesung beim Kassieren).
  /// `null`, wenn der Schluessel fehlt; siehe [voucherPermsOf].
  final bool? voucherRedeem;

  /// Gutscheine verwalten, etwa das Etikett nachdrucken
  /// (`reprintVoucherLabel`). `null`, wenn der Schluessel fehlt; siehe
  /// [voucherPermsOf].
  final bool? voucherManage;

  /// Leergut annehmen (Pfand & Leergut). `null`, wenn der Schluessel fehlt;
  /// dann gilt das Recht als erteilt, siehe [depositReturnOf].
  final bool? depositReturn;

  /// Storno-Reichweite; fehlt sie (Altbestand), entscheidet [cancel].
  final RegisterScope cancelScope;

  /// Beleg-Reichweite; fehlt sie (Altbestand), gilt `all`.
  final RegisterScope receiptsScope;

  /// Weitere Schalter, die der Inhaber gesetzt hat und die dieses Paket noch
  /// nicht kennt.
  final Map<String, bool> other;

  /// Ein Recht nachschlagen, auch ein hier noch unbekanntes.
  bool operator [](String name) {
    switch (name) {
      case 'sell':
        return sell;
      case 'cancel':
        return cancel;
      case 'articles':
        return articles;
      case 'layout':
        return layout;
      case 'reports':
        return reports;
      case 'takeover':
        return takeover;
      case 'drawer':
        return drawer;
      case 'discount':
        return discount;
      case 'tipAssign':
        return tipAssign;
      // Der Rohwert wie bis 10.1 aus dem Auffangbecken: fehlt = false. Ob die
      // Kasse Lager zeigt, sagt [stockViewOf].
      case 'stockView':
        return stockView ?? false;
      case 'stockCosts':
        return stockCosts;
      case 'stockMove':
        return stockMove;
      case 'stockLoss':
        return stockLoss;
      case 'stocktakeCount':
        return stocktakeCount;
      case 'stocktakeClose':
        return stocktakeClose;
      case 'stockLocation':
        return stockLocation;
      // Der Rohwert wie bei stockView; die Vorgabe fuer einen fehlenden
      // Schluessel kennt [voucherPermsOf].
      case 'voucherSell':
        return voucherSell ?? false;
      case 'voucherRedeem':
        return voucherRedeem ?? false;
      case 'voucherManage':
        return voucherManage ?? false;
      case 'depositReturn':
        return depositReturn ?? false;
      default:
        return other[name] ?? false;
    }
  }
}

/// Darf der Benutzer Standorte und Mengen sehen? Wie im Backend (lager-core):
/// ohne Schluessel gilt `stockView` als erteilt, nur ein ausdrueckliches
/// `false` sperrt; alle anderen Lager-Rechte gelten ohne Schluessel als
/// verweigert. Ohne Rechte ([perms] `null`) nichts.
bool stockViewOf(RegisterUserPerms? perms) => perms != null && (perms.stockView ?? true);

/// Darf der Benutzer Leergut annehmen? Ohne Schluessel gilt das Recht als
/// erteilt (Rollenvorgabe: Kassier und Chef; ein alter Server kennt es nicht);
/// nur ein ausdrueckliches `false` sperrt. Ohne Rechte ([perms] `null`): nein.
/// Zwilling von `depositReturnOf` im npm-Paket.
bool depositReturnOf(RegisterUserPerms? perms) => perms != null && (perms.depositReturn ?? true);

/// Die drei Gutschein-Rechte, aufgeloest (kein Schluessel fehlt mehr).
class VoucherPerms {
  const VoucherPerms({required this.voucherSell, required this.voucherRedeem, required this.voucherManage});

  final bool voucherSell;
  final bool voucherRedeem;
  final bool voucherManage;

  @override
  bool operator ==(Object other) =>
      other is VoucherPerms &&
      other.voucherSell == voucherSell &&
      other.voucherRedeem == voucherRedeem &&
      other.voucherManage == voucherManage;

  @override
  int get hashCode => Object.hash(voucherSell, voucherRedeem, voucherManage);

  @override
  String toString() => 'VoucherPerms(sell: $voucherSell, redeem: $voucherRedeem, manage: $voucherManage)';
}

/// Gutschein-Rechte lesen. Das Backend loest sie bei der Anmeldung auf; ein
/// alter Server kennt sie nicht. Dann gilt je fehlendem Schluessel die
/// Vorgabe des Kassiers: verkaufen und einloesen ja, verwalten nein. Ein
/// ausdrueckliches `false` sperrt (beim Lesen wird jeder Wert ausser `true`
/// zu `false`). Zwilling von `voucherPermsOf` im npm-Paket; ohne Rechte
/// ([perms] `null`) gilt wie dort die Vorgabe.
VoucherPerms voucherPermsOf(RegisterUserPerms? perms) => VoucherPerms(
      voucherSell: perms?.voucherSell ?? true,
      voucherRedeem: perms?.voucherRedeem ?? true,
      voucherManage: perms?.voucherManage ?? false,
    );

/// Der angemeldete Kassen-Benutzer.
class RegisterUser {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {'id', 'name', 'perms'};

  const RegisterUser({required this.id, required this.name, required this.perms});

  final String id;
  final String name;
  final RegisterUserPerms perms;
}

/// Ergebnis der Anmeldung.
/// Eine laufende Sitzung an einer Kasse — Zwilling von `RegisterSession`
/// (npm). Für den Anmeldebildschirm, wenn alle Lizenzplätze belegt sind: der
/// Kassier sieht, WELCHE Sitzung weichen soll, und gibt ihre [id] als
/// `takeoverSessionId` mit.
class RegisterSession {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {'id', 'deviceId', 'deviceLabel', 'startedAt', 'expiresAt', 'own', 'userName'};

  const RegisterSession({
    required this.id,
    required this.deviceId,
    required this.deviceLabel,
    required this.startedAt,
    required this.expiresAt,
    required this.own,
    this.userName,
  });

  final String id;
  final String? deviceId;
  /// Etikett des Geräts; `null`, wenn das Backend keines kennt (die
  /// Oberfläche nennt dann ein Ersatzwort).
  final String? deviceLabel;
  /// Millisekunden seit 1970 (`Date.now()` des Backends), null bei Altbestand.
  final int? startedAt;
  final int? expiresAt;
  /// Läuft diese Sitzung auf dem fragenden Gerät selbst?
  final bool own;
  /// Nur im Gerätemodus `select_user` und nur, wenn das Backend einen Namen kennt.
  final String? userName;
}

/// Antwort von [RegisterClient.reportMyTerminalAddress]: ob der Server die
/// Adresse geändert hat (`false` = war schon so gespeichert).
class ReportedTerminalAddress {
  const ReportedTerminalAddress({required this.changed});
  final bool changed;

  @override
  bool operator ==(Object other) => other is ReportedTerminalAddress && other.changed == changed;

  @override
  int get hashCode => changed.hashCode;

  @override
  String toString() => 'ReportedTerminalAddress(changed: $changed)';
}

/// Antwort von [RegisterClient.reportMyPrinterAddress]: ob der Server eine
/// Adresse geaendert hat (`false` = war schon so) und an wie vielen Geraeten.
/// [devices] zaehlt das meldende Geraet mit: dieselbe Kasse mit zwei Geraeten am
/// selben Drucker liefert `2`, wenn beide umgestellt wurden; ohne Aenderung `0`.
class ReportedPrinterAddress {
  const ReportedPrinterAddress({required this.changed, required this.devices});
  final bool changed;
  final int devices;

  @override
  bool operator ==(Object other) =>
      other is ReportedPrinterAddress && other.changed == changed && other.devices == devices;

  @override
  int get hashCode => Object.hash(changed, devices);

  @override
  String toString() => 'ReportedPrinterAddress(changed: $changed, devices: $devices)';
}

/// Antwort von [RegisterClient.reportMyRegisterClient]: ob der Server die
/// Kennung geschrieben hat (`false` = unverändert und jung genug).
class ReportedRegisterClient {
  const ReportedRegisterClient({required this.written});
  final bool written;

  @override
  bool operator ==(Object other) => other is ReportedRegisterClient && other.written == written;

  @override
  int get hashCode => written.hashCode;

  @override
  String toString() => 'ReportedRegisterClient(written: $written)';
}

/// Antwort von [RegisterClient.listRegisterSessionsForDevice].
class RegisterSessionOverview {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {'licenses', 'sessions'};

  const RegisterSessionOverview({required this.licenses, required this.sessions});

  /// Lizenzplätze der Kasse — mindestens 1.
  final int licenses;
  /// Laufende Sitzungen, älteste zuerst.
  final List<RegisterSession> sessions;
}

class RegisterUserSession {
  /// Die Felder der Antwort `/v3`, die dieses Modell liest (Feldmengen-Waechter
  /// in test/kasse_v3_test.dart gegen `v3/antworten/kasse.json`).
  static const Set<String> fields = {'customToken', 'sessionId', 'expiresAt', 'user'};

  const RegisterUserSession({
    required this.customToken,
    required this.sessionId,
    required this.expiresAt,
    required this.user,
  });

  /// Firebase-Custom-Token: damit meldet sich die App bei Firebase an und
  /// bekommt das ID-Token für alle weiteren Aufrufe. Dieses Paket kennt
  /// Firebase nicht.
  final String customToken;

  /// Laufende Sitzung — Kopfzeile `register-session` jedes weiteren Aufrufs.
  final String sessionId;

  /// Ablauf in Millisekunden seit 1970. Die Sitzung lebt 90 Sekunden und will
  /// alle 30 Sekunden erneuert werden.
  final int expiresAt;

  final RegisterUser user;
}

/// Die anmeldungsfreien Aufrufe rund um Kopplung und Anmeldung.
class RegisterClient {
  /// [baseUrl] muss auf `/v3` enden (die Web-Kasse: `/api/v3`), sonst wirft
  /// schon das Anlegen. [clientHeader] und [omitKasseneckHeaders] wie bei
  /// [RegisterTransport]; beide gelten auch fuer [session].
  ///
  /// [httpClient] darf kein `RetryClient` (oder anderer wiederholender
  /// Client) sein: ein zweites stilles Senden waere ein zweiter Beleg.
  RegisterClient({
    String? baseUrl,
    http.Client? httpClient,
    Duration? timeout,
    String? clientHeader,
    bool omitKasseneckHeaders = false,
  })  : _baseUrl = v3BaseUrl('RegisterClient', baseUrl, kRegisterBaseUrl),
        _kopf = V3Headers('RegisterClient', clientHeader: clientHeader, omit: omitKasseneckHeaders),
        _clientHeader = clientHeader,
        _omit = omitKasseneckHeaders,
        _http = httpClient ?? http.Client(),
        _timeout = timeout ?? const Duration(seconds: 30);

  final String _baseUrl;
  final V3Headers _kopf;
  final String? _clientHeader;
  final bool _omit;
  final http.Client _http;
  final Duration _timeout;

  /// Gerät koppeln: der Code wird gegen den dauerhaften Ausweis getauscht.
  ///
  /// Der Code wird dabei verbraucht, auch wenn der Aufrufer das Ergebnis
  /// verliert — eine unvollständige Antwort ist deshalb ein Fehler und kein
  /// halbes Gerät. Groß-/Kleinschreibung und Leerzeichen sind gleichgültig:
  /// das Backend beschneidet selbst; dieses Paket prüft das Format **nicht**
  /// (es kennt das Alphabet nicht und würde eine Erweiterung ausschließen).
  /// [takeover] gilt nur für dauerhafte Kopplungs-Codes: die tragen immer nur
  /// **ein** Gerät. Ist schon eines gekoppelt, antwortet das Backend
  /// abweisend; erst mit `takeover: true` wird das andere Gerät entkoppelt.
  ///
  /// [installationId] ist die Kennung dieser Installation (UUID v4), die die
  /// Kasse einmal erzeugt und ueber eine Neukopplung hinweg behaelt; kein
  /// Geheimnis. Kommt dieselbe Installation an dieselbe Kasse zurueck, uebernimmt
  /// der Server ihre Einstellungen ([PairedRegisterDevice.inherited]). [deviceKind] nennt eine besondere Art von
  /// Geraet: die Taxi-App koppelt mit `taxi` und braucht dafuer einen Code aus „Taxi-App“ im Admin; ohne Angabe
  /// koppelt die normale Kasse, und das Feld geht nicht hinaus. Passt die Art nicht zum Code, antwortet der Server
  /// `pairing_code_unknown` und verbraucht ihn nicht. Die Form von [installationId]
  /// prueft der Server: eine Kennung, die keine UUID v4 ist, uebergeht er still,
  /// die Kopplung gelingt dann ohne diese Uebernahme. Ohne Angabe geht das Feld
  /// nicht hinaus.
  Future<PairedRegisterDevice> pairRegisterDevice({
    required String code,
    String? label,
    RegisterClientInfo? client,
    RegisterGeo? geo,
    bool takeover = false,
    String? installationId,
    String? deviceKind,
  }) async {
    const name = Aufrufe.pairRegisterDevice;
    _pflicht(name, 'code', code);
    final daten = await _rufen(name, {
      'code': code,
      if (takeover) 'takeover': true,
      'label': ?label,
      if (client != null) 'client': client.toJson(),
      if (geo != null) 'geo': geo.toJson(),
      'installationId': ?installationId,
      'deviceKind': ?deviceKind,
    });
    // Unlesbares ist null und nie ein Fehler: der Code ist hier schon verbraucht.
    final geerbt = daten['inherited'];
    final art = daten['deviceKind'];
    final fahrer = daten['driverName'];
    return PairedRegisterDevice(
      deviceId: _pflichtfeld(name, daten, 'deviceId'),
      deviceSecret: _pflichtfeld(name, daten, 'deviceSecret'),
      ownerUid: _pflichtfeld(name, daten, 'ownerUid'),
      cashregisterId: _pflichtfeld(name, daten, 'cashregisterId'),
      companyName: _text(daten['companyName']),
      cashregisterLabel: _text(daten['cashregisterLabel']),
      testEnvironment: daten['testEnvironment'] == true,
      inherited: geerbt is String && geerbt.isNotEmpty ? geerbt : null,
      deviceKind: art is String && art.isNotEmpty ? art : null,
      driverName: fahrer is String && fahrer.isNotEmpty ? fahrer : null,
    );
  }

  /// Wie viele Bestellungen der Lieferplattformen warten, fuer eine Kasse, an
  /// der niemand angemeldet ist (nur Kassenweg `/api/v3`, Ausweis des Geraets).
  /// Die Kasse ergibt sich aus dem Geraet. Dieser Aufruf zaehlt nicht als
  /// Anwesenheit: automatisch angenommen wird nur, solange eine angemeldete
  /// Kasse fragt.
  ///
  /// Fehlercodes: `module_inactive` (das Modul ist nicht gebucht),
  /// `device_not_paired`.
  Future<PlatformOrderCount> countPlatformOrdersForDevice({
    required String ownerUid,
    required String deviceId,
    required String deviceSecret,
  }) async {
    const name = Aufrufe.countPlatformOrdersForDevice;
    _ausweisPflicht(name, ownerUid, deviceId, deviceSecret);
    return bestellzahlLesen(name, await _rufen(name, {'ownerUid': ownerUid, 'deviceId': deviceId, 'deviceSecret': deviceSecret}));
  }

  /// Kassen-Benutzer dieses Betriebs auflisten — die Auswahl des
  /// Anmeldebildschirms. Die Antwort trägt nur Kennung, Name und Art: keine
  /// Rechte, keine Hashes; gesperrte Benutzer fehlen bereits.
  Future<RegisterDeviceUsers> listRegisterUsersForDevice({
    required String ownerUid,
    required String deviceId,
    required String deviceSecret,
  }) async {
    const name = Aufrufe.listRegisterUsersForDevice;
    _ausweisPflicht(name, ownerUid, deviceId, deviceSecret);
    final daten = await _rufen(name, {
      'ownerUid': ownerUid,
      'deviceId': deviceId,
      'deviceSecret': deviceSecret,
    });

    final liste = daten['users'];
    if (liste is! List) {
      throw const KasseneckValidationError(
          Aufrufe.listRegisterUsersForDevice, 'Antwort enthaelt keine Benutzerliste (data.users fehlt)', 'response');
    }
    final users = liste.map((eintrag) {
      final roh = eintrag is Map ? Map<String, dynamic>.from(eintrag) : <String, dynamic>{};
      return RegisterUserSummary(
        // Ein Eintrag ohne Kennung ist nicht anmeldbar — ihn anzuzeigen hieße,
        // dem Kassier eine Schaltfläche zu geben, die nichts tun kann.
        id: _pflichtfeld(name, roh, 'id'),
        name: _text(roh['name']),
        kind: roh['kind'] == 'device' ? RegisterUserKind.device : RegisterUserKind.person,
        pinPolicyOutdated: roh['pinPolicyOutdated'] == true,
      );
    }).toList();

    final settings = daten['settings'];
    final kopf = daten['receiptHeader'];
    final kasse = daten['cashregister'];
    return RegisterDeviceUsers(
      users: users,
      policy: _regel(daten['policy']),
      loginMode: daten['loginMode'] == 'pin' ? RegisterLoginMode.pin : RegisterLoginMode.selectUser,
      locationLock: daten['locationLock'] == true,
      testEnvironment: daten['testEnvironment'] == true,
      settings: PosSettings.fromJson({
        'business': settings is Map ? settings['business'] : null,
        'device': settings is Map ? settings['device'] : null,
        'cardTerminal': settings is Map ? settings['cardTerminal'] : null,
      }),
      receiptHeader: kopf is Map ? Map<String, dynamic>.from(kopf) : null,
      cashregister: kasse is Map && kasse['ready'] is bool
          ? RegisterCashregisterState(
              ready: kasse['ready'] as bool,
              reason: kasse['reason'] is String ? kasse['reason'] as String : null,
              // Fehlt oder leer = Standard-Standort (wie npm: nur ein Text mit Inhalt).
              stockLocationId: kasse['stockLocationId'] is String && (kasse['stockLocationId'] as String).isNotEmpty
                  ? kasse['stockLocationId'] as String
                  : null,
              deposit: CashRegisterDeposit.fromJson(kasse['deposit']),
              // Nur ein echtes `true` schaltet die Oberflaeche um; alles andere (fehlt, false, Muell) laesst sie wie bisher.
              cardTips: kasse['cardTips'] == true,
            )
          : null,
    );
  }

  /// „Gerät entkoppeln" an der Kasse selbst: das Gerät sperrt sich im Backend,
  /// damit das Panel den Widerruf sieht und keine Sitzung nachläuft.
  /// Idempotent — danach das Gerät lokal vergessen.
  Future<void> unpairRegisterDevice({
    required String ownerUid,
    required String deviceId,
    required String deviceSecret,
  }) async {
    const name = Aufrufe.unpairRegisterDevice;
    _ausweisPflicht(name, ownerUid, deviceId, deviceSecret);
    await _rufen(name, {'ownerUid': ownerUid, 'deviceId': deviceId, 'deviceSecret': deviceSecret});
  }

  /// Meldet still, dass das Kartenterminal der Kasse unter einer neuen Adresse
  /// antwortet (nur Kassenweg `/api/v3`; Ausweis des Geräts wie bei
  /// [listRegisterUsersForDevice], keine Sitzung einer Person nötig; Zwilling
  /// von npm 1.39.0).
  ///
  /// Der Server schreibt genau zwei Felder (IP und Port des Terminals) und nur,
  /// wenn die TID zur Einrichtung dieses Geräts passt; jede Änderung steht im
  /// Kassen-Protokoll. Antwort: `changed` ist `true`, wenn er die Adresse
  /// geändert hat, `false`, wenn sie schon so gespeichert war. Wiederholen ist
  /// gefahrlos. Die Kasse zeigt dazu nichts an.
  ///
  /// Fehlercodes: `terminal_id_mismatch`, `invalid_terminal_address`,
  /// `too_many_changes` (heute zu oft geändert), dazu `device_not_paired`.
  /// Geprüft wird hier nur die Form; die Adresse beurteilt der Server.
  Future<ReportedTerminalAddress> reportMyTerminalAddress({
    required String ownerUid,
    required String deviceId,
    required String deviceSecret,
    required String tid,
    required String host,
    required int port,
  }) async {
    const name = Aufrufe.reportMyTerminalAddress;
    _ausweisPflicht(name, ownerUid, deviceId, deviceSecret);
    _pflicht(name, 'tid', tid);
    _pflicht(name, 'host', host);
    if (port < 1 || port > 65535) {
      throw const KasseneckValidationError(name, 'port muss eine ganze Zahl von 1 bis 65535 sein', 'request');
    }
    final daten = await _rufen(name, {
      'ownerUid': ownerUid,
      'deviceId': deviceId,
      'deviceSecret': deviceSecret,
      'tid': tid,
      'host': host,
      'port': port,
    });
    final geaendert = daten['changed'];
    if (geaendert is! bool) {
      throw const KasseneckValidationError(name, 'Antwort enthaelt kein changed', 'response');
    }
    return ReportedTerminalAddress(changed: geaendert);
  }

  /// Meldet still, dass der Netzwerk-Drucker dieses Geraets unter einer neuen
  /// Adresse antwortet (nur Kassenweg `/api/v3`; Ausweis des Geraets wie bei
  /// [reportMyTerminalAddress], keine Sitzung einer Person noetig; Zwilling von
  /// npm 1.52.0). [serial] ist die Seriennummer, die der Drucker ueber sich
  /// verraet (ESC/POS-Abfrage oder mDNS); sie geht wie uebergeben hinaus, der
  /// Server vergleicht sie mit der gespeicherten `printerSerial` ohne
  /// Gross-/Kleinschreibung und Leerzeichen.
  ///
  /// Der Server schreibt nur IP und Port des Druckers, nie die Seriennummer,
  /// und nur, wenn an diesem Geraet ein eingeschalteter Netzwerk-Drucker mit
  /// dieser Seriennummer gespeichert ist. Andere aktive Geraete derselben Kasse
  /// mit demselben Drucker stellt er gleich mit um; jede Aenderung steht im
  /// Kassen-Protokoll. Antwort: [ReportedPrinterAddress.devices] zaehlt das
  /// meldende Geraet mit. Wiederholen ist gefahrlos: dieselbe Adresse noch
  /// einmal meldet `changed: false`. Die Kasse zeigt dazu nichts an.
  ///
  /// Fehlercodes: `printer_serial_mismatch` (kein solcher Drucker an diesem
  /// Geraet), `invalid_printer_address` (keine Adresse im eigenen Netz),
  /// `too_many_changes` (hoechstens 20 Aenderungen je Geraet und Wiener Tag),
  /// dazu `device_not_paired`. Geprueft wird hier nur die Form; die Adresse
  /// beurteilt der Server.
  Future<ReportedPrinterAddress> reportMyPrinterAddress({
    required String ownerUid,
    required String deviceId,
    required String deviceSecret,
    required String serial,
    required String host,
    required int port,
  }) async {
    const name = Aufrufe.reportMyPrinterAddress;
    _ausweisPflicht(name, ownerUid, deviceId, deviceSecret);
    _pflicht(name, 'serial', serial);
    _pflicht(name, 'host', host);
    if (port < 1 || port > 65535) {
      throw const KasseneckValidationError(name, 'port muss eine ganze Zahl von 1 bis 65535 sein', 'request');
    }
    final daten = await _rufen(name, {
      'ownerUid': ownerUid,
      'deviceId': deviceId,
      'deviceSecret': deviceSecret,
      'serial': serial,
      'host': host,
      'port': port,
    });
    final geaendert = daten['changed'];
    if (geaendert is! bool) {
      throw const KasseneckValidationError(name, 'Antwort enthaelt kein changed', 'response');
    }
    // Ganzzahl im sicheren JavaScript-Bereich wie npm (`Number.isSafeInteger`), nicht negativ.
    final geraete = daten['devices'];
    if (geraete is! num || geraete != geraete.truncateToDouble() || geraete < 0 || geraete > 9007199254740991) {
      throw const KasseneckValidationError(name, 'Antwort enthaelt kein gueltiges devices', 'response');
    }
    return ReportedPrinterAddress(changed: geaendert, devices: geraete.toInt());
  }

  /// Meldet still, welche Fassung der Kasse auf diesem Gerät läuft (nur
  /// Kassenweg `/api/v3`; Ausweis des Geräts wie bei
  /// [listRegisterUsersForDevice], keine Sitzung einer Person nötig; Zwilling
  /// von npm 1.39.0). [app] ist die Bau-Kennung, z. B. `kasse-app/1.0.3+34`.
  /// Gedacht für den Start, nach der Anmeldung und einen Takt von etwa
  /// 15 Minuten.
  ///
  /// Der Server schreibt nur, wenn sich die Kennung geändert hat oder die
  /// letzte Meldung mindestens 10 Minuten alt ist; sonst `written: false`.
  /// Wiederholen ist gefahrlos. Die Kasse zeigt dazu nichts an.
  ///
  /// Fehlercodes: `device_not_paired`, `server_error`. Geprüft wird hier nur
  /// die Form.
  Future<ReportedRegisterClient> reportMyRegisterClient({
    required String ownerUid,
    required String deviceId,
    required String deviceSecret,
    required String app,
  }) async {
    const name = Aufrufe.reportMyRegisterClient;
    _ausweisPflicht(name, ownerUid, deviceId, deviceSecret);
    _pflicht(name, 'app', app);
    final daten = await _rufen(name, {
      'ownerUid': ownerUid,
      'deviceId': deviceId,
      'deviceSecret': deviceSecret,
      'app': app,
    });
    final geschrieben = daten['written'];
    if (geschrieben is! bool) {
      throw const KasseneckValidationError(name, 'Antwort enthaelt kein written', 'response');
    }
    return ReportedRegisterClient(written: geschrieben);
  }

  /// Kassen-Benutzer per PIN anmelden.
  ///
  /// Das Backend prüft in dieser Reihenfolge: Gerät, Benutzer, Sperre, PIN,
  /// Kassenzuweisung, Kopplungsbindung, Lizenzplatz. Fehlversuche zählen und
  /// sperren gestaffelt. Das PIN-Format prüft dieses Paket **nicht** — eine zu
  /// strenge Prüfung im Client sperrte Benutzer aus, deren PIN das Panel anders
  /// gesetzt hat.
  Future<RegisterUserSession> registerUserLogin({
    required String ownerUid,
    required String deviceId,
    required String deviceSecret,
    required String userId,
    required String pin,
    required String cashregisterId,
    bool takeover = false,
    /// Welche Sitzung weichen soll — Kennung aus [listRegisterSessionsForDevice].
    /// Ohne Angabe verdrängt das Backend die älteste. Eine Kennung, die nicht
    /// mehr läuft, wird abgewiesen, nie still durch eine andere ersetzt.
    String? takeoverSessionId,
    RegisterClientInfo? client,
    RegisterGeo? geo,
  }) async {
    const name = Aufrufe.registerUserLogin;
    _ausweisPflicht(name, ownerUid, deviceId, deviceSecret);
    _pflicht(name, 'userId', userId);
    _pflicht(name, 'pin', pin);
    _pflicht(name, 'cashregisterId', cashregisterId);
    final daten = await _rufen(name, {
      'ownerUid': ownerUid,
      'deviceId': deviceId,
      'deviceSecret': deviceSecret,
      'userId': userId,
      'pin': pin,
      'cashregisterId': cashregisterId,
      // Nur die ausdrückliche Übernahme geht mit: das Backend prüft auf `true`,
      // ein mitgesendetes `false` wäre nur Rauschen.
      if (takeover) 'takeover': true,
      if (takeoverSessionId != null && takeoverSessionId.isNotEmpty) 'takeoverSessionId': takeoverSessionId,
      if (client != null) 'client': client.toJson(),
      if (geo != null) 'geo': geo.toJson(),
    });
    return _sitzung(name, daten);
  }

  /// Welche Sitzungen hält diese Kasse gerade? Für den Anmeldebildschirm,
  /// wenn alle Lizenzplätze belegt sind: statt dass das Backend still die
  /// älteste verdrängt, sieht der Kassier, welche — und gibt ihre Kennung als
  /// `takeoverSessionId` bei [registerUserLogin] mit. Ausgewiesen wird sich
  /// über das Gerätegeheimnis wie bei [listRegisterUsersForDevice]; die Kasse
  /// bestimmt das Backend aus dem Gerät.
  Future<RegisterSessionOverview> listRegisterSessionsForDevice({
    required String ownerUid,
    required String deviceId,
    required String deviceSecret,
  }) async {
    const name = Aufrufe.listRegisterSessionsForDevice;
    _ausweisPflicht(name, ownerUid, deviceId, deviceSecret);
    final daten = await _rufen(name, {
      'ownerUid': ownerUid,
      'deviceId': deviceId,
      'deviceSecret': deviceSecret,
    });

    final liste = daten['sessions'];
    if (liste is! List) {
      throw const KasseneckValidationError(name, 'Antwort enthaelt keine Sitzungsliste (data.sessions fehlt)', 'response');
    }
    final sessions = liste.map((eintrag) {
      final roh = eintrag is Map ? Map<String, dynamic>.from(eintrag) : <String, dynamic>{};
      final id = roh['id'];
      // Ohne Kennung wäre die Zeile nicht wählbar — eine Schaltfläche, die
      // nichts tun kann, ist schlimmer als keine.
      if (id is! String || id.isEmpty) {
        throw const KasseneckValidationError(name, 'Sitzung ohne Kennung in der Antwort (id fehlt)', 'response');
      }
      final label = roh['deviceLabel'];
      final userName = roh['userName'];
      final geraet = roh['deviceId'];
      return RegisterSession(
        id: id,
        deviceId: geraet is String && geraet.isNotEmpty ? geraet : null,
        deviceLabel: label is String && label.isNotEmpty ? label : null,
        startedAt: roh['startedAt'] is num ? (roh['startedAt'] as num).toInt() : null,
        expiresAt: roh['expiresAt'] is num ? (roh['expiresAt'] as num).toInt() : null,
        own: roh['own'] == true,
        // Nur übernehmen, wenn wirklich einer kam: ein leerer String stünde in
        // der Oberfläche als namenlose Zeile, statt die Spalte wegzulassen.
        userName: userName is String && userName.isNotEmpty ? userName : null,
      );
    }).toList(growable: false);
    final lizenzen = daten['licenses'];
    final licenses = lizenzen is num && lizenzen > 0 ? lizenzen.toInt() : 1;
    return RegisterSessionOverview(licenses: licenses, sessions: sessions);
  }

  /// Anmeldung allein mit der PIN (Geräte-Modus `pin`): das Backend ermittelt
  /// den Benutzer über die betriebsweit eindeutige PIN. Fehlversuche sperren
  /// dort am **Gerät**, nicht an einem Benutzer.
  Future<RegisterUserSession> registerPinLogin({
    required String ownerUid,
    required String deviceId,
    required String deviceSecret,
    required String pin,
    required String cashregisterId,
    bool takeover = false,
    RegisterClientInfo? client,
    RegisterGeo? geo,
  }) async {
    const name = Aufrufe.registerPinLogin;
    _ausweisPflicht(name, ownerUid, deviceId, deviceSecret);
    _pflicht(name, 'pin', pin);
    _pflicht(name, 'cashregisterId', cashregisterId);
    final daten = await _rufen(name, {
      'ownerUid': ownerUid,
      'deviceId': deviceId,
      'deviceSecret': deviceSecret,
      'pin': pin,
      'cashregisterId': cashregisterId,
      if (takeover) 'takeover': true,
      if (client != null) 'client': client.toJson(),
      if (geo != null) 'geo': geo.toJson(),
    });
    return _sitzung(name, daten);
  }

  /// Der Client für die **laufende** Sitzung — mit derselben Adresse, demselben
  /// HTTP-Client und demselben Zeitlimit wie dieser. So hängt die Kasse an
  /// einer Verbindung statt an zweien, und wer für Tests einen anderen
  /// HTTP-Client einsetzt, erwischt beide Wege.
  RegisterSessionClient session({
    required Future<String?> Function() idToken,
    required Future<String?> Function() sessionId,
    required String cashregisterId,
  }) {
    return RegisterSessionClient(
      idToken: idToken,
      sessionId: sessionId,
      cashregisterId: cashregisterId,
      baseUrl: _baseUrl,
      httpClient: _http,
      timeout: _timeout,
      clientHeader: _clientHeader,
      omitKasseneckHeaders: _omit,
    );
  }

  /// Ein Aufruf ohne jede Anmeldung: nur `{params: …}` im Rumpf.
  Future<Map<String, dynamic>> _rufen(String name, Map<String, dynamic> params) =>
      rufeOhneAnmeldung(_http, basis: _baseUrl, kopf: _kopf, timeout: _timeout, name: name, params: params);

  /// Die Sitzungsantwort beider Anmeldewege — ein Vertrag, eine Lesart.
  RegisterUserSession _sitzung(String name, Map<String, dynamic> daten) {
    final roherBenutzer = daten['user'];
    if (roherBenutzer is! Map) {
      throw KasseneckValidationError(name, 'Antwort enthaelt keinen Benutzer (data.user fehlt)', 'response');
    }
    final benutzer = Map<String, dynamic>.from(roherBenutzer);
    final expiresAt = daten['expiresAt'];
    if (expiresAt is! int) {
      throw KasseneckValidationError(name, 'Antwort enthaelt keinen Ablaufzeitpunkt (data.expiresAt fehlt)', 'response');
    }
    return RegisterUserSession(
      customToken: _pflichtfeld(name, daten, 'customToken'),
      sessionId: _pflichtfeld(name, daten, 'sessionId'),
      expiresAt: expiresAt,
      user: RegisterUser(
        id: _pflichtfeld(name, benutzer, 'id'),
        name: _text(benutzer['name']),
        perms: _rechte(benutzer['perms']),
      ),
    );
  }
}

/// Rechte lesen: Schalter werden zu Wahrheitswerten, Reichweiten bleiben
/// Reichweiten, alles Fehlende gilt als nicht erteilt.
RegisterUserPerms _rechte(Object? wert) {
  final roh = wert is Map ? Map<String, dynamic>.from(wert) : <String, dynamic>{};
  final bekannt = {
    'sell', 'cancel', 'articles', 'layout', 'reports', 'takeover',
    'drawer', 'discount', 'tipAssign', 'cancelScope', 'receiptsScope',
    'stockView', 'stockCosts', 'stockMove', 'stockLoss', 'stocktakeCount', 'stocktakeClose', 'stockLocation',
    'voucherSell', 'voucherRedeem', 'voucherManage', 'depositReturn',
  };
  final weitere = <String, bool>{};
  for (final eintrag in roh.entries) {
    if (!bekannt.contains(eintrag.key)) weitere[eintrag.key] = eintrag.value == true;
  }
  final cancel = roh['cancel'] == true;
  return RegisterUserPerms(
    sell: roh['sell'] == true,
    cancel: cancel,
    articles: roh['articles'] == true,
    layout: roh['layout'] == true,
    reports: roh['reports'] == true,
    takeover: roh['takeover'] == true,
    drawer: roh['drawer'] == true,
    discount: roh['discount'] == true,
    tipAssign: roh['tipAssign'] == true,
    // Wie im JS-Zwilling: ein vorhandener Schluessel zaehlt nur als `true`,
    // ein fehlender bleibt offen (null) – die Regel steht in stockViewOf.
    stockView: roh.containsKey('stockView') ? roh['stockView'] == true : null,
    stockCosts: roh['stockCosts'] == true,
    stockMove: roh['stockMove'] == true,
    stockLoss: roh['stockLoss'] == true,
    stocktakeCount: roh['stocktakeCount'] == true,
    stocktakeClose: roh['stocktakeClose'] == true,
    stockLocation: roh['stockLocation'] == true,
    // Wie stockView: vorhanden zaehlt nur `true`, fehlend bleibt offen (null);
    // die Vorgabe des Kassiers steht in voucherPermsOf.
    voucherSell: roh.containsKey('voucherSell') ? roh['voucherSell'] == true : null,
    voucherRedeem: roh.containsKey('voucherRedeem') ? roh['voucherRedeem'] == true : null,
    voucherManage: roh.containsKey('voucherManage') ? roh['voucherManage'] == true : null,
    // Wie stockView: fehlend bleibt offen (null), die Regel steht in depositReturnOf.
    depositReturn: roh.containsKey('depositReturn') ? roh['depositReturn'] == true : null,
    // Altbestand ohne Reichweite: der Schalter entscheidet (so migriert es auch
    // das Backend, register-auth.js).
    cancelScope: roh.containsKey('cancelScope') ? _scope(roh['cancelScope']) : (cancel ? RegisterScope.all : RegisterScope.none),
    receiptsScope: roh.containsKey('receiptsScope') ? _scope(roh['receiptsScope']) : RegisterScope.all,
    other: weitere,
  );
}

/// Bekannte Reichweite oder `none` — ein unbekannter Wert wird nicht erhoben.
RegisterScope _scope(Object? wert) {
  switch (wert) {
    case 'own':
      return RegisterScope.own;
    case 'all':
      return RegisterScope.all;
    default:
      return RegisterScope.none;
  }
}

/// Die PIN-Regel aus der Antwort — oder `null`, wenn keine brauchbare kommt.
RegisterPinPolicy? _regel(Object? wert) {
  if (wert is! Map) return null;
  final length = wert['length'];
  final charset = wert['charset'];
  if (length is! int || length < 1) return null;
  if (charset is! String || charset.isEmpty) return null;
  return RegisterPinPolicy(length: length, charset: charset);
}

/// Pflichtangabe des Aufrufers. Die Meldung nennt das **Feld**, nie den Wert.
void _pflicht(String functionName, String feld, String? wert) {
  if (wert == null || wert.trim().isEmpty) {
    throw KasseneckValidationError(functionName, '$feld fehlt', 'request');
  }
}

void _ausweisPflicht(String functionName, String ownerUid, String deviceId, String deviceSecret) {
  _pflicht(functionName, 'ownerUid', ownerUid);
  _pflicht(functionName, 'deviceId', deviceId);
  _pflicht(functionName, 'deviceSecret', deviceSecret);
}

/// Pflichtfeld der Antwort. Auch hier wandert nichts aus der Antwort in die
/// Meldung; genannt wird nur, welches Feld fehlt.
String _pflichtfeld(String functionName, Map<String, dynamic> daten, String feld) {
  final wert = daten[feld];
  if (wert is! String || wert.isEmpty) {
    throw KasseneckValidationError(functionName, 'Antwort enthaelt kein Feld "$feld"', 'response');
  }
  return wert;
}

/// Leere Zeichenkette statt `null` — Anzeigefelder dürfen leer sein.
String _text(Object? wert) => wert is String ? wert : '';

/// Die beiden Aufrufe der **laufenden** Sitzung.
///
/// Sie führen keine eigenen Parameter — welche Sitzung gemeint ist, steht im
/// Ausweis, den der [RegisterTransport] anlegt.
/// Ergebnis von [RegisterSessionClient.renewRegisterSessionResult].
class RegisterSessionRenewal {
  const RegisterSessionRenewal({required this.expiresAt, required this.resumed});

  /// Felder der Antwort, die dieses Modell liest.
  static const Set<String> fields = {'expiresAt', 'resumed'};

  /// Neuer Ablaufzeitpunkt (Millisekunden seit 1970).
  final int expiresAt;

  /// `true`, wenn das Backend eine schon abgelaufene Sitzung fortgesetzt hat (nur mit `resume`).
  final bool resumed;

  @override
  bool operator ==(Object other) => other is RegisterSessionRenewal && other.expiresAt == expiresAt && other.resumed == resumed;

  @override
  int get hashCode => Object.hash(expiresAt, resumed);

  @override
  String toString() => 'RegisterSessionRenewal(expiresAt: $expiresAt, resumed: $resumed)';
}

class RegisterSessionClient {
  RegisterSessionClient({
    required Future<String?> Function() idToken,
    required Future<String?> Function() sessionId,
    required String cashregisterId,
    String? baseUrl,
    http.Client? httpClient,
    Duration? timeout,
    String? clientHeader,
    bool omitKasseneckHeaders = false,
  }) : transport = RegisterTransport(
          idToken: idToken,
          sessionId: sessionId,
          cashregisterId: cashregisterId,
          baseUrl: baseUrl,
          httpClient: httpClient,
          timeout: timeout,
          clientHeader: clientHeader,
          omitKasseneckHeaders: omitKasseneckHeaders,
        );

  /// Aus einem bestehenden Transport — so teilen Sitzung, Belege und
  /// Einstellungen einen Ausweis statt drei.
  RegisterSessionClient.fromTransport(this.transport);

  final RegisterTransport transport;

  String get cashregisterId => transport.cashregisterId;

  /// Sitzung verlängern; liefert den neuen Ablauf (Millisekunden seit 1970).
  ///
  /// Die Sitzung lebt 90 Sekunden; erneuert wird alle 30. Ist sie beendet oder
  /// übernommen, antwortet das Backend fachlich („Sitzung beendet — bitte neu
  /// anmelden.") — dann hilft nur eine neue Anmeldung.
  ///
  /// [resume] (seit 11.39.0, nur unter `/api/v3`): ist die Sitzung nur
  /// abgelaufen, weil das Netz weg war, setzt das Backend sie fort, solange
  /// niemand sie übernommen hat, der Platz frei ist und die letzte Verlängerung
  /// höchstens 12 Stunden her ist. Sonst kommt `session_expired`,
  /// `session_ended` oder `cashregister_in_use` (mit `deviceLabel` und
  /// `takeoverAllowed` wie bei der Anmeldung). Wer wissen will, ob
  /// fortgesetzt wurde, nimmt [renewRegisterSessionResult].
  Future<int> renewRegisterSession({bool resume = false}) async =>
      (await renewRegisterSessionResult(resume: resume)).expiresAt;

  /// Wie [renewRegisterSession], liefert aber auch, ob das Backend die Sitzung
  /// fortgesetzt hat (`resumed`, seit 11.39.0). Fehlt das Feld oder ist es
  /// nicht `true`, gilt die Verlängerung als gewöhnlich — nie als Fehler: die
  /// Verlängerung ist der Aufruf, der auch an einer harmlosen
  /// Vertragsänderung nicht scheitern darf.
  Future<RegisterSessionRenewal> renewRegisterSessionResult({bool resume = false}) async {
    const name = Aufrufe.renewRegisterSession;
    final daten = await transport.call(name, params: {if (resume) 'resume': true});
    final bis = daten['expiresAt'];
    if (bis is! int) {
      // Ohne brauchbaren Ablaufzeitpunkt weiß die Kasse nicht, wann sie das
      // nächste Mal erneuern muss — das ist ein Antwortfehler, kein Erfolg.
      throw const KasseneckValidationError(name, 'Antwort enthaelt keinen Ablaufzeitpunkt (data.expiresAt fehlt)', 'response');
    }
    return RegisterSessionRenewal(expiresAt: bis, resumed: daten['resumed'] == true);
  }

  /// Sitzung beenden (Abmelden am Tresen).
  Future<void> endRegisterSession() => transport.call(Aufrufe.endRegisterSession);

  /// Verbindungsprotokoll senden (seit 11.39.0, nur unter `/api/v3`). Ohne
  /// Sitzung am Gerät antwortet der Server `session_ended`, ein
  /// Inhaber-Zugang bekommt `register_user_only`. Eine Wiederholung nach
  /// verlorener Antwort zeigt die Ereignisse höchstens doppelt; gebucht wird
  /// nichts.
  Future<ConnectionLogResult> reportRegisterConnectionLog(ConnectionLogReport report) async {
    const name = Aufrufe.reportRegisterConnectionLog;
    final daten = await transport.call(name, params: report.toJson());
    final angenommen = daten['accepted'];
    final verworfen = daten['dropped'];
    if (angenommen is! int || verworfen is! int) {
      throw const KasseneckValidationError(name, 'Antwort enthaelt keine Zahlen (data.accepted/data.dropped)', 'response');
    }
    return ConnectionLogResult(accepted: angenommen, dropped: verworfen);
  }
}
