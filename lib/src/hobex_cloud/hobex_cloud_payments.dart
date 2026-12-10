import 'dart:async';

import '../../kasseneck_api.dart';
import '../hobex_hps/response_codes.dart' show HpsCodes;

/// Ergebnis einer Cloud-Kartenzahlung. Traegt IMMER die Kennung, damit der
/// Ausgang spaeter noch geklaert werden kann.
class HobexCloudResult {
  const HobexCloudResult({
    required this.outcome,
    required this.transactionId,
    this.receipt,
    this.steps = const <String>[],
  });

  final CardPaymentOutcome outcome;
  final String transactionId;

  /// Der letzte gelesene Beleg, sofern einer vorlag.
  final HobexReceipt? receipt;

  /// Verlauf der Klaerung, in Reihenfolge -- fuer Anzeige und Protokoll.
  final List<String> steps;

  bool get isApproved => outcome == CardPaymentOutcome.approved;

  /// Nur bei [CardPaymentOutcome.declined] steht fest, dass nichts belastet
  /// wurde.
  bool get mayRetrySafely => outcome == CardPaymentOutcome.declined;

  bool get isUnresolved => outcome == CardPaymentOutcome.unresolved;

  @override
  String toString() =>
      'HobexCloudResult(${outcome.name}, tx=$transactionId, steps=${steps.length})';
}

/// Kartenzahlung ueber die Hobex-Cloud mit geklaertem Ausgang.
///
/// Aufbau und Semantik folgen `HpsPayments` (im lokalen HPS-Zahlweg, siehe
/// dort): eine Zahlung, deren Ausgang geklaert statt geraten wird, mit
/// derselben eisernen Regel -- [CardPaymentOutcome.declined] entsteht nur aus
/// einer positiven Aussage, hier also ausschliesslich aus einem vorhandenen
/// Ergebniscode von hobex ungleich `'0'` (im Beleg oder in der bestaetigten
/// Ablehnung des Backends, siehe unten). Ein Transportfehler, ein Zeitablauf
/// oder eine Antwort ohne Ergebniscode fuehren NIE zu declined, sondern zu
/// [CardPaymentOutcome.unresolved]. Genau diese Vermischung von Nichtwissen
/// und Aussage hat am 24.08.2026 eine durchgelaufene Zahlung als Fehlschlag
/// gemeldet und den Kunden ein zweites Mal belastet.
///
/// Anders als `HpsPayments` kennt der Cloud-Weg kein `abort()`: es gibt kein
/// lokales Terminal, das einen laufenden Vorgang abbrechen koennte. Eine
/// positive Quelle fuer [CardPaymentOutcome.declined] fehlt dadurch nicht:
/// auch auf dem HPS-Weg entscheidet die Quittung eines Abbruchs seit dem
/// 10.11.2026 nichts mehr (eine Zahlung endete danach genehmigt). Bleibt die
/// erste Antwort aus, bleibt nur Klaeren -- wiederholtes Abfragen des Standes
/// ueber [KasseneckApi.hobexGetStatus] -- oder, wenn das Budget aufgebraucht
/// ist, Offenlassen.
///
/// Ebenfalls HPS-eigen und hier ohne Entsprechung:
/// `TransactionResponse.noStatementCode` (`9027`). Der Cloud-Dienst
/// signalisiert "kenne ich nicht" nicht ueber einen Ergebniscode, sondern
/// ueber `null` aus [KasseneckApi.hobexGetStatus] -- siehe unten. Ein
/// Ergebniscode der Cloud ungleich `'0'` ist also unverkuerzt eine Ablehnung.
///
/// Die zweite positive Quelle fuer [CardPaymentOutcome.declined] ist die
/// Fehlerhuelle `card_payment_declined` aus `hobexPayApi`: das Backend vergibt
/// sie nur, wenn hobex die Ablehnung auch im Status bestaetigt (siehe
/// [_confirmedDecline]). Jede andere Fehlerhuelle loest die Klaerung aus.
///
/// [KasseneckApi.hobexGetStatus] unterscheidet zwei Ausgaenge, die hier
/// unterschiedlich behandelt werden (siehe deren Doc-Kommentar): `null`
/// heisst, der Dienst hat geantwortet und kennt zur Kennung nichts -- eine
/// Aussage, die den Transportfehler-Zaehler NICHT erhoeht. Eine geworfene
/// Ausnahme heisst, wir konnten gar nicht erst fragen -- ein Transportfehler,
/// der den Zaehler erhoeht und nach [maxTransportFailures] in Folge die
/// Klaerung vorzeitig mit [CardPaymentOutcome.unresolved] beendet, damit ein
/// toter Dienst den Mitarbeiter nicht das volle Budget lang warten laesst.
///
/// Die Kennung ist in JEDEM zurueckgegebenen Ergebnis gesetzt, auch bei
/// [CardPaymentOutcome.unresolved] -- ohne sie ist der Vorgang unauffindbar.
///
/// [HpsObserver]: derselbe Typ wie beim HPS-Zwilling -- er ist zahlwegneutral
/// und meldet hier dieselben Ereignisse (`resolving`/`resolved` sowie
/// unerwartete Fehler). Die Begruendung des Beobachters gilt fuer den
/// Cloud-Weg genauso: ohne Protokoll gibt es beim naechsten Vorfall wieder
/// keine Daten. Ein werfender Beobachter darf den Zahlweg NIEMALS mitreissen
/// -- siehe [_emit].
@Deprecated(
  'Der Cloud-Weg wird nicht mehr weiterentwickelt. Neue Einbindungen nutzen '
  'HpsPayments (lokales hobex-HPS-Terminal). Bestehende Belege mit '
  'CreditCardProvider.hobexCloudApi bleiben les- und druckbar; nur der '
  'aktive Zahlweg ist abgekuendigt. Siehe CHANGELOG 5.1.1.',
)
class HobexCloudPayments {
  HobexCloudPayments(
    this._api, {
    this.resolveBudget = const Duration(seconds: 90),
    this.maxBackoff = const Duration(seconds: 10),
    this.maxTransportFailures = 3,
    Future<void> Function(Duration)? sleep,
    Stopwatch Function()? clock,
    this._observer,
  })  : _sleep = sleep ?? ((d) => Future<void>.delayed(d)),
        _clock = clock ?? Stopwatch.new;

  final KasseneckApi _api;

  /// Wie lange insgesamt geklaert wird, bevor der Ausgang offen bleibt.
  final Duration resolveBudget;

  /// Obergrenze fuer den Abstand zwischen zwei Statusabfragen.
  final Duration maxBackoff;

  /// Nach so vielen Statusabfragen in Folge, die am Transport scheitern
  /// (also nicht abgefragt werden konnten), wird abgebrochen -- ein
  /// offensichtlich unerreichbarer Dienst soll den Mitarbeiter nicht das
  /// ganze Budget lang warten lassen. Das Ergebnis ist dann
  /// [CardPaymentOutcome.unresolved], niemals [CardPaymentOutcome.declined].
  /// Eine Antwort mit `null` (Dienst kennt die Kennung noch nicht) zaehlt
  /// NICHT dazu, siehe [KasseneckApi.hobexGetStatus].
  final int maxTransportFailures;

  final Future<void> Function(Duration) _sleep;

  /// Quelle der Uhr fuer das Budget. Wie [_sleep] eine Naht fuer Tests: eine
  /// Uhr, die nur durch die Pausen vorrueckt, macht das Ablaufen des Budgets
  /// nachpruefbar, statt es der Wanduhr zu ueberlassen.
  final Stopwatch Function() _clock;

  final HpsObserver? _observer;

  /// Kartenzahlung mit geklaertem Ausgang.
  ///
  /// [amount] und [tip] sind in Hauptwaehrungseinheiten (25 = 25,00 Euro).
  /// Ein Bruchteils-Cent, ein Betrag unter einem Cent oder ein negatives
  /// Trinkgeld wirft [ArgumentError], bevor ein Request hinausgeht.
  Future<HobexCloudResult> pay({
    required String transactionId,
    required num amount,
    num tip = 0,
    String? reference,
  }) async {
    if (transactionId.isEmpty) {
      // Ohne Kennung ist die Zusage "Kennung in JEDEM Ergebnis gesetzt"
      // wertlos -- geprueft, BEVOR ein Request hinausgeht.
      throw ArgumentError.value(
        transactionId,
        'transactionId',
        'darf nicht leer sein',
      );
    }

    // In ganze Cent, bevor ein Request hinausgeht: ein Betrag unter einem
    // Cent oder ein Bruchteils-Cent wuerde sonst erst in hobexPay scheitern,
    // und die Klaerung fragte dann nach einer Zahlung, die es nie gab.
    final amountCents = _inCent(amount, 'amount', mindestens: 1);
    final tipCents = _inCent(tip, 'tip', mindestens: 0);

    final steps = <String>[];

    // Das try liegt bewusst ENG um den Netzweg: was danach kommt, ist unser
    // eigenes Auswerten und soll nicht stillschweigend als "Dienst hat nicht
    // geantwortet" durchgehen.
    HobexReceipt? receipt;
    try {
      receipt = await _api.hobexPay(
        transactionId: transactionId,
        amountCents: amountCents,
        tipCents: tipCents,
        reference: reference,
      );
    } catch (e) {
      final declined = _confirmedDecline(e, transactionId, steps);
      if (declined != null) return declined;
      // Bewusst JEDE Ausnahme, nicht nur einen bestimmten Typ: ein
      // Server-Fehler, ein Netzabbruch oder ein unlesbarer Rumpf duerfen die
      // Klaerung nur ausloesen, niemals an pay() vorbei als Fehlschlag nach
      // draussen dringen -- genau der Mechanismus des Vorfalls vom
      // 24.08.2026.
      steps.add('Zahlung abgebrochen: $e');
      _noteUnexpected(e, transactionId);
    }

    if (receipt != null) {
      final settled = _fromReceipt(receipt, transactionId, steps);
      if (settled != null) return settled;
      steps.add('Antwort ohne Ergebniscode -- Ausgang wird geklaert');
    }

    return _resolve(transactionId, steps);
  }

  /// Ordnet einen gelesenen Beleg ein. `null`, wenn er nichts entscheidet.
  ///
  /// Die eiserne Regel fuer einen Beleg: nur ein vorhandener, nicht-leerer
  /// `responseCode` ungleich `'0'` fuehrt zu [CardPaymentOutcome.declined].
  /// Ein fehlender Code heisst "laeuft noch", nicht "abgelehnt". Die einzige
  /// andere Quelle fuer declined ist [_confirmedDecline].
  ///
  /// Verglichen wird in der Schreibweise von [HpsCodes.normalize], wie im
  /// HPS-Weg: hobex nennt "0" und "00" als Erfolg (Rundschreiben Dezember
  /// 2026), und ein wortwoertlicher Vergleich machte aus "00" eine Ablehnung
  /// -- also "nichts belastet" fuer eine belastete Karte.
  HobexCloudResult? _fromReceipt(
    HobexReceipt? receipt,
    String id,
    List<String> steps,
  ) {
    if (receipt == null) return null;
    final code = receipt.responseCode;
    if (code.isEmpty) return null;
    final approved = HpsCodes.normalize(code) == '0';
    steps.add(approved ? 'Hobex: genehmigt' : 'Hobex: abgelehnt ($code)');
    _emit(HpsEventKind.resolved, steps.last, id);
    return HobexCloudResult(
      outcome:
          approved ? CardPaymentOutcome.approved : CardPaymentOutcome.declined,
      transactionId: id,
      receipt: receipt,
      steps: List<String>.unmodifiable(steps),
    );
  }

  /// Die Ablehnung, die das Backend bestaetigt hat, oder `null`.
  ///
  /// Das Backend antwortet mit dem Code [_declinedCode] nur, wenn hobex die
  /// Zahlung mit einem Ergebniscode ungleich "0"/"00" beantwortet UND die
  /// Statusabfrage sie als gescheitert fuehrt (`state` "FAILED"). Erst beides
  /// zusammen heisst "nichts belastet"; bis dahin endete eine schlichte
  /// Ablehnung (etwa 8004) erst nach dem ganzen Budget als
  /// [CardPaymentOutcome.unresolved], weil der Status-Endpunkt eine Ablehnung
  /// nicht ausliefert.
  ///
  /// Ein [_declinedCode] ohne hobex-Code in den Details, oder mit "0"/"00",
  /// entscheidet nichts: dann wird wie bei jeder anderen Fehlerhuelle
  /// geklaert. Die rohe `hobexPay` liest denselben Code weiter als Ausgang
  /// unklar (`isOutcomeUnknown`), denn er entsteht nicht vor dem Anbieter.
  HobexCloudResult? _confirmedDecline(
    Object error,
    String id,
    List<String> steps,
  ) {
    if (error is! KasseneckApiError || error.code != _declinedCode) return null;
    final code = error.details['responseCode'];
    if (code is! String || code.isEmpty || HpsCodes.normalize(code) == '0') {
      return null;
    }
    steps.add('Hobex: abgelehnt ($code)');
    _emit(HpsEventKind.resolved, steps.last, id);
    return HobexCloudResult(
      outcome: CardPaymentOutcome.declined,
      transactionId: id,
      steps: List<String>.unmodifiable(steps),
    );
  }

  /// Klaert einen offenen Ausgang: abfragen, warten, wieder abfragen -- bis
  /// der Dienst etwas sagt oder das Budget aufgebraucht ist. Kein Abbruch:
  /// den kennt der Cloud-Weg nicht.
  Future<HobexCloudResult> _resolve(String id, List<String> steps) async {
    _emit(HpsEventKind.resolving, 'Ausgang offen, Klaerung laeuft', id);

    final clock = _clock()..start();
    var wait = Duration.zero;
    var transportFailures = 0;

    while (clock.elapsed < resolveBudget) {
      if (wait > Duration.zero) {
        // Auch die Pause zaehlt gegen das Budget: ungedeckelt haette eine
        // Pause von maxBackoff die Zusage um bis zu zehn Sekunden ueberzogen.
        final left = resolveBudget - clock.elapsed;
        await _sleep(wait < left ? wait : left);
        if (clock.elapsed >= resolveBudget) break;
      }

      HobexReceipt? receipt;
      try {
        // Ueber [_withinBudget]: sonst waere die Klaerung nicht durch
        // [resolveBudget] begrenzt, sondern durch den vollen readTimeout je
        // einzelner Abfrage -- eine kurz vor Budgetende gestartete Abfrage
        // haette die Zusage um bis zu readTimeout ueberziehen koennen.
        receipt = await _withinBudget(
          clock,
          () => _api.hobexGetStatus(transactionId: id),
        );
        // Nur eine BEANTWORTETE Abfrage setzt den Zaehler zurueck -- egal, ob
        // sie einen Beleg lieferte oder `null` (Dienst kennt die Kennung
        // noch nicht). Beides ist eine Aussage des Dienstes, kein
        // Transportfehler.
        transportFailures = 0;
      } catch (e) {
        // Wir konnten gar nicht erst fragen: Server-Fehler, Netz oder ein
        // unerwartetes Antwortformat. Das ist NIE eine Aussage ueber den
        // Vorgang und darf niemals als "nicht belastet" gelesen werden.
        transportFailures++;
        steps.add('Statusabfrage gescheitert ($transportFailures): $e');
        _noteUnexpected(e, id);
        if (transportFailures >= maxTransportFailures) {
          steps.add('Dienst antwortet nicht -- Ausgang bleibt offen');
          break;
        }
        wait = _nextWait(wait);
        continue;
      }

      final settled = _fromReceipt(receipt, id, steps);
      if (settled != null) return settled;

      steps.add('Status: laeuft noch');
      wait = _nextWait(wait);
    }

    steps.add('Ausgang bleibt offen');
    _emit(HpsEventKind.resolved, steps.last, id);
    return HobexCloudResult(
      outcome: CardPaymentOutcome.unresolved,
      transactionId: id,
      steps: List<String>.unmodifiable(steps),
    );
  }

  Duration _nextWait(Duration current) {
    if (current == Duration.zero) return const Duration(seconds: 1);
    final doubled = current * 2;
    return doubled > maxBackoff ? maxBackoff : doubled;
  }

  /// Meldet einen Fehler, der beim Netzweg oder beim eigenen Auswerten
  /// auftrat. Anders als beim HPS-Zwilling gibt es hier keine typisierte
  /// Ausnahme, die einen erwarteten Terminal-Fehler von einem eigenen Bug
  /// unterscheidet -- jede Ausnahme, die hier ankommt, ist deshalb meldenswert.
  void _noteUnexpected(Object error, String id) {
    final observer = _observer;
    if (observer == null) return;
    try {
      observer(HpsEvent(
        HpsEventKind.requestFailed,
        'Unerwarteter Fehler im Cloud-Zahlweg',
        transactionId: id,
        error: error,
      ));
    } catch (_) {
      // bewusst still -- das Protokoll darf den Zahlweg nie mitreissen
    }
  }

  void _emit(HpsEventKind kind, String message, String id) {
    final observer = _observer;
    if (observer == null) return;
    try {
      observer(HpsEvent(kind, message, transactionId: id));
    } catch (_) {
      // bewusst still -- das Protokoll darf den Zahlweg nie mitreissen
    }
  }

  /// Fuehrt [call] aus, aber hoechstens so lange, wie vom [resolveBudget]
  /// uebrig ist -- sonst waere die Klaerung nicht durch das Budget begrenzt,
  /// sondern durch den readTimeout je einzelnem Request.
  Future<T> _withinBudget<T>(Stopwatch clock, Future<T> Function() call) {
    final left = resolveBudget - clock.elapsed;
    if (left <= Duration.zero) {
      throw TimeoutException('Klaerungsbudget aufgebraucht', resolveBudget);
    }
    return call().timeout(left);
  }
}

/// Code des Backends fuer eine Ablehnung, die hobex doppelt bestaetigt hat
/// (Zahlungsantwort und Status), siehe `HobexCloudPayments._confirmedDecline`.
const String _declinedCode = 'card_payment_declined';

/// Euro-Betrag in ganze Cent; ein Bruchteils-Cent oder ein Wert unter
/// [mindestens] Cent ist ein Aufruffehler.
int _inCent(num euro, String feld, {required int mindestens}) {
  final cent = (euro * 100).round();
  if (!euro.isFinite || (euro * 100 - cent).abs() > 1e-6 || cent < mindestens) {
    throw ArgumentError.value(euro, feld, 'muss ein Betrag in ganzen Cent ab $mindestens Cent sein');
  }
  return cent;
}
