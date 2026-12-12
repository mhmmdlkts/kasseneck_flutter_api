/// Einstellungen lesen und schreiben, Zwilling von `pos/client.ts` im JS-Paket.
/// Am Draht `/api/v3` heißen Parameter und Antwort `business`/`device`,
/// Schlüssel und Werte englisch (Nachtrag §11.7.2).
///
/// **Geschrieben wird nur, was geändert wurde** ([posSettingsChanges]), nie
/// der ganze Stand. Zwei Kassen desselben Betriebs haben ihre Einstellungen
/// gleichzeitig offen; wer den vollen Stand zurückschickt, überschreibt die
/// Änderung der Nebenkasse. Und ein Wert, den dieses Paket nicht kennt
/// (`theme: 'sepia'`), bleibt nur so am Server stehen.
///
/// **Vor dem Senden** prüft dieser Weg nur die gesendeten Felder (ein Feld mit
/// `null` geht nicht hinaus und wird nicht geprüft), und nur, was der Server
/// sicher abweist: einen Schlüssel, den es nicht gibt (auch einen deutschen
/// aus 0.x wie `stil`), einen Wert außerhalb der Wertemenge (`'nacht'`), eine
/// Steuersatz-Karte ohne einen Satz an, eine unbekannte Tasten-Aktion und
/// eine doppelt belegte Taste. Der Fehler nennt den äußeren Pfad wie das
/// Backend (`business.theme`). Alles Weitere (Bereiche, Chips, Farbformat)
/// entscheidet der Server und meldet es als `validation` mit
/// `details.errors[].field` ([posFieldErrors]).
///
/// Zurück kommt jeweils der **gemischte** Stand: Standardwerte plus
/// Gespeichertes. Die Kasse bekommt nie ein halbes Bild.
library;

import '../aufrufe.dart';
import '../register/fehler.dart';
import '../register/transport.dart';
import 'einstellungen.dart';
import 'rabatt_vorlagen.dart';

class PosSettingsClient {
  const PosSettingsClient(this.transport, {required this.deviceId});

  final RegisterTransport transport;

  /// Dieses Gerät, für die gerätebezogenen Einstellungen.
  final String deviceId;

  /// Betriebsweite und gerätebezogene Einstellungen, mit den Standardwerten
  /// gemischt (`getKasseSettings`).
  Future<PosSettings> load() async {
    final daten = await transport.call(
      Aufrufe.getKasseSettings,
      params: {if (deviceId.trim().isNotEmpty) 'deviceId': deviceId},
    );
    return PosSettings.fromJson({'business': daten['business'], 'device': daten['device'], 'vouchers': daten['vouchers'], 'deposit': daten['deposit'], 'cardTerminal': daten['cardTerminal']});
  }

  /// Betriebsweite Einstellungen schreiben (Recht `layout`). [patch] mit
  /// englischen Schlüsseln, am besten aus [posSettingsChanges]; `vatRates`
  /// immer als ganze Karte.
  Future<PosBusinessSettings> saveBusiness(Map<String, dynamic> patch) async {
    const name = Aufrufe.setMyKasseSettings;
    // Die optionalen Schalter getrennt: sie stehen nicht in den Standardwerten,
    // gegen die `_pruefeTeil` die Schluessel prueft.
    final schalter = <String, Object?>{
      for (final k in posBusinessOptionalFields)
        if (patch.containsKey(k)) k: patch[k],
    };
    for (final e in schalter.entries) {
      if (e.value is! bool) {
        throw KasseneckValidationError(name, 'business.${e.key}: true oder false erwartet', 'request');
      }
    }
    // Optionale Kennungen (sumupMerchantCode): Nummer oder null (Bindung lösen).
    final kennungen = <String, Object?>{
      for (final k in posBusinessOptionalIds)
        if (patch.containsKey(k)) k: patch[k],
    };
    for (final e in kennungen.entries) {
      if (e.value != null && !isPosSumupMerchantCode(e.value)) {
        throw KasseneckValidationError(name, 'business.${e.key}: Nummer (4 bis 20 Buchstaben oder Ziffern) oder null erwartet', 'request');
      }
    }
    schalter.addAll(kennungen);
    final rest = {...patch}..removeWhere((k, _) => schalter.containsKey(k));
    final gesendet = schalter.isNotEmpty && rest.isEmpty
        ? <String, dynamic>{}
        : _pruefeTeil(name, 'business', rest, const PosBusinessSettings().toJson(), posBusinessValues,
            wahlfelder: posBusinessOptionalChoices, listen: posBusinessOptionalLists);
    gesendet.addAll(schalter);
    if (gesendet.containsKey('vatRates')) {
      final karte = gesendet['vatRates'];
      // Unter /v3 prüft der Server die übergebene Karte für sich: ein
      // einzelner Schalter wie {20: false} wäre dort „kein Satz an".
      if (karte is! Map || !karte.values.any((an) => an == true)) {
        throw const KasseneckValidationError(
            name, 'business.vatRates: mindestens ein Steuersatz muss an sein (immer die ganze Karte senden)', 'request');
      }
    }
    final daten = await transport.call(name, params: {'business': gesendet});
    return PosBusinessSettings.fromJson(_stand(name, daten, 'business'));
  }

  /// Einstellungen dieses Geräts schreiben (Recht `layout`). `shortcuts` nur
  /// als ganze Karte aller bekannten Aktionen ([posSettingsChanges] liefert
  /// sie bei jeder Tastenänderung); sie wird vorab auf Doppelbelegung geprüft.
  Future<PosDeviceSettings> saveDevice(Map<String, dynamic> patch) async {
    const name = Aufrufe.setMyRegisterDeviceSettings;
    if (deviceId.trim().isEmpty) {
      throw const KasseneckValidationError(name, 'deviceId fehlt', 'request');
    }
    // Die optionale Lade getrennt: `null` heisst hier „Zuordnung entfernen“ und
    // geht hinaus, waehrend `_pruefeTeil` Nullwerte als „nicht geaendert“ faellt.
    final mitLade = patch.containsKey('drawerId');
    final lade = patch['drawerId'];
    if (mitLade && lade != null && !isPosOptionalId(lade)) {
      throw const KasseneckValidationError(
          name, 'device.drawerId: keine Kennung (1-64 Zeichen aus A-Z a-z 0-9 _ -, oder null zum Entfernen)', 'request');
    }
    // Die optionalen Schalter (`printerHint`): nur Wahrheitswert, `null` ist hier ein Fehler (wie im npm-Paket).
    final schalter = <String, Object?>{
      for (final k in posDeviceOptionalSwitches)
        if (patch.containsKey(k)) k: patch[k],
    };
    for (final e in schalter.entries) {
      if (e.value is! bool) {
        throw KasseneckValidationError(name, 'device.${e.key}: true oder false erwartet', 'request');
      }
    }
    // Die Drucker-Kennung (`printerModel`, `printerSerial`): nur druckbares ASCII bis 64 Zeichen, '' setzt zurueck,
    // `null` ist hier ein Fehler (wie im npm-Paket).
    final texte = <String, Object?>{
      for (final k in posDeviceOptionalTexts)
        if (patch.containsKey(k)) k: patch[k],
    };
    for (final e in texte.entries) {
      if (!isPosPrinterIdentityText(e.value)) {
        throw KasseneckValidationError(name, 'device.${e.key}: druckbarer ASCII-Text, hoechstens 64 Zeichen, erwartet', 'request');
      }
    }
    // Schalter und Texte stehen nicht in den Standardwerten, gegen die `_pruefeTeil` die Schluessel prueft.
    final getrennt = {...schalter, ...texte};
    final rest = {...patch}..removeWhere((k, _) => k == 'drawerId' || getrennt.containsKey(k));
    final gesendet = rest.isEmpty && (mitLade || getrennt.isNotEmpty)
        ? <String, dynamic>{}
        : _pruefeTeil(name, 'device', rest, const PosDeviceSettings().toJson(), posDeviceValues,
            wahlfelder: posDeviceOptionalChoices);
    gesendet.addAll(getrennt);
    if (mitLade) gesendet['drawerId'] = lade;
    if (gesendet.containsKey('shortcuts')) {
      final karte = gesendet['shortcuts'];
      if (karte is! Map) {
        throw const KasseneckValidationError(name, 'device.shortcuts: keine Tastenkarte', 'request');
      }
      final tasten = <String, Object?>{};
      for (final e in karte.entries) {
        if (e.value == null) continue;
        final aktion = e.key.toString();
        if (!posShortcutActions.contains(aktion)) {
          throw KasseneckValidationError(name, 'device.shortcuts.$aktion: unbekannte Aktion', 'request');
        }
        tasten[aktion] = e.value;
      }
      // Nur die ganze Karte: der Server prüft Doppelbelegungen nur in der
      // gesendeten Karte, eine halbe (`{cash: ['Mod+K']}`) ließe eine
      // Doppelbelegung mit einer gespeicherten Taste durch.
      final fehlt = posShortcutActions.where((a) => !tasten.containsKey(a)).toList();
      if (fehlt.isNotEmpty) {
        throw KasseneckValidationError(
            name,
            'device.shortcuts: ganze Karte senden (posSettingsChanges), es fehlen ${fehlt.join(', ')}',
            'request');
      }
      // Doppelbelegung in der ganzen Karte, also in der ganzen Belegung.
      final konflikt = posShortcutConflict(tasten);
      if (konflikt != null) {
        throw KasseneckValidationError(
            name,
            'device.shortcuts.${konflikt.action}: Taste ${konflikt.key} schon belegt (${konflikt.heldBy})',
            'request');
      }
      gesendet['shortcuts'] = tasten;
    }
    final daten = await transport.call(name, params: {'deviceId': deviceId, 'device': gesendet});
    return PosDeviceSettings.fromJson(_stand(name, daten, 'device'));
  }

  /// Bild-Logo der Kasse hochladen (Recht `layout`, `setMyKasseLogo`).
  /// [image] ist eine Data-URL (PNG, JPEG, SVG). Liefert die neue Adresse für
  /// `logoImage`. Formatfehler meldet der Server als `logo_invalid_type`,
  /// `logo_too_large` oder `logo_invalid`.
  Future<String> setLogo(String image) async {
    const name = Aufrufe.setMyKasseLogo;
    if (image.isEmpty) {
      throw const KasseneckValidationError(name, 'image fehlt (oder logoEntfernen)', 'request');
    }
    return _logo(name, await transport.call(name, params: {'image': image}));
  }

  /// Bild-Logo entfernen; liefert `''`.
  Future<String> removeLogo() async {
    const name = Aufrufe.setMyKasseLogo;
    return _logo(name, await transport.call(name, params: {'remove': true}));
  }

  String _logo(String name, Map<String, dynamic> daten) {
    final bild = daten['logoImage'];
    if (bild is! String) {
      throw KasseneckValidationError(name, 'Antwort enthaelt kein Feld "logoImage"', 'response');
    }
    return bild;
  }

  /// Der neue Stand aus der Antwort eines Schreibaufrufs.
  ///
  /// Fehlt er, ist das ein **Antwortfehler** und kein leerer Stand: ein
  /// Standardsatz als angeblich neuer Stand ließe den Bediener erneut
  /// speichern, diesmal gegen den Standard statt gegen den echten Stand.
  Map<String, dynamic> _stand(String name, Map<String, dynamic> daten, String feld) {
    final wert = daten[feld];
    if (wert is! Map) {
      throw KasseneckValidationError(name, 'Antwort enthaelt keinen neuen Stand (data.$feld fehlt)', 'response');
    }
    return Map<String, dynamic>.from(wert);
  }

  /// Prüft die gesendeten Felder eines Teils und liefert sie ohne `null`.
  Map<String, dynamic> _pruefeTeil(
    String name,
    String teil,
    Map<String, dynamic> block,
    Map<String, dynamic> standard,
    Map<String, List<Object>> werte, {
    List<String> wahlfelder = const [],
    List<String> listen = const [],
  }) {
    // Ein Wahlfeld mit `null` ginge nicht hinaus und wuerde nicht geprueft: hier
    // ist `null` kein Entfernen, sondern ein Fehler (wie im npm-Paket).
    for (final k in wahlfelder) {
      if (block.containsKey(k) && block[k] == null) {
        throw KasseneckValidationError(name, '$teil.$k: ungueltiger Wert (null)', 'request');
      }
    }
    final gesendet = <String, dynamic>{
      for (final e in block.entries)
        if (e.value != null) e.key: e.value,
    };
    if (gesendet.isEmpty) {
      // Ein leerer Aufruf wäre kein Speichern, und der Bildschirm meldete
      // danach fälschlich „gespeichert".
      throw KasseneckValidationError(name, '$teil: keine Einstellungen uebergeben', 'request');
    }
    for (final e in gesendet.entries) {
      if (!standard.containsKey(e.key) && !wahlfelder.contains(e.key) && !listen.contains(e.key)) {
        throw KasseneckValidationError(name, '$teil.${e.key}: unbekanntes Feld', 'request');
      }
      // Rabatt-Vorlagen: dieselbe Pruefung wie am Server, der erste Fehler mit
      // Vorlage, Feld und Satz.
      if (listen.contains(e.key)) {
        final geprueft = checkDiscountPresets(e.value);
        if (!geprueft.ok) {
          final f = geprueft.errors.first;
          final ort = '$teil.${e.key}${f.index == null ? '' : '[${f.index}]'}${f.field == null ? '' : '.${f.field}'}';
          throw KasseneckValidationError(name, '$ort: ${f.message} ($invalidDiscountPreset)', 'request');
        }
        continue;
      }
      final erlaubt = werte[e.key];
      final wert = e.value;
      if (e.key == 'tipKinds' && wert is! List) {
        throw KasseneckValidationError(name, '$teil.${e.key}: eine Liste von Trinkgeld-Arten erwartet', 'request');
      }
      // Eine Liste (tipKinds): nichtleer, jeder Eintrag aus der Wertemenge, ohne Dubletten.
      if (erlaubt != null && wert is List) {
        if (wert.isEmpty || wert.toSet().length != wert.length || !wert.every(erlaubt.contains)) {
          throw KasseneckValidationError(
              name, '$teil.${e.key}: ungueltiger Wert (erlaubt: ${erlaubt.join(', ')}, jede Art hoechstens einmal)', 'request');
        }
        continue;
      }
      if (erlaubt != null && !erlaubt.contains(e.value)) {
        // Kein Altwert: dann ein Wert, den der Server kennt und dieses Paket
        // nicht. Wer den ganzen Block zurückschickt, braucht den Hinweis.
        final hinweis = isLegacyValue0x(e.key, e.value)
            ? 'ungueltiger Wert (innere Form 0.x)'
            : 'ungueltiger Wert (vom Server unbekannt? nur geaenderte Felder senden: posSettingsChanges)';
        throw KasseneckValidationError(name, '$teil.${e.key}: $hinweis', 'request');
      }
    }
    return gesendet;
  }
}
