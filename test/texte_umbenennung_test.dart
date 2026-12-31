import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/src/receipt/codes.dart';

/// Textkataloge seit 1.0: Schluessel und Platzhalter englisch, Texte
/// unveraendert.
///
/// Alt ist der Stand des letzten 0.x-Pakets, eingefroren unter
/// `test/fixtures/vor-1.0/` (`kasse-texte.json` und `rechnung-texte.json` aus
/// dem Tarball von `@kreiseck/kasseneck-api@0.31.0`, byteweise). Neu sind
/// `pos-texts.json` und `invoice-texts.json` aus dem Vertrag, die Zuordnung
/// steht in `renames-1.0.json` (`texts`, `placeholders`, `structure`).
///
/// Beweis: jeder Text wird alt und neu mit denselben Probewerten gefuellt, alt
/// unter den alten, neu unter den neuen Platzhalternamen. Die Ergebnisse
/// muessen Zeichen fuer Zeichen gleich sein. Gefuellt wird wie im JS-Paket
/// (`messageText`/`labelText`: `{[a-z]+}`, `invoiceText`: `{[a-zA-Z]+}`); ein
/// Platzhalter ohne Wert wirft. Wer also noch die alten Namen uebergibt (etwa
/// `{betrag}` statt `{amount}`), bekommt einen Fehler statt eines halb
/// gefuellten Satzes.

Map<String, dynamic> _json(String pfad) => jsonDecode(File(pfad).readAsStringSync()) as Map<String, dynamic>;

final _altKasse = _json('test/fixtures/vor-1.0/kasse-texte.json');
final _altRechnung = _json('test/fixtures/vor-1.0/rechnung-texte.json');
final _neuKasse = _json('test/fixtures/vertrag/pos-texts.json');
final _neuRechnung = _json('test/fixtures/vertrag/invoice-texts.json');
final _tabelle = _json('test/fixtures/vertrag/renames-1.0.json');

final _platzhalter = (_tabelle['placeholders'] as Map).cast<String, String>();
final _texteKasse = ((_tabelle['texts'] as Map)['pos'] as Map).cast<String, dynamic>();
final _texteRechnung = ((_tabelle['texts'] as Map)['invoice'] as Map).cast<String, String>();
final _strukturKasse = ((_tabelle['structure'] as Map)['pos-texts.json'] as Map).cast<String, dynamic>();

/// Was nach 1.0 dazukam und darum keinen alten Namen hat (wie `NACH_1_0` in
/// `umbenennung-1.0.test.ts` des npm-Pakets): drei Saetze und drei
/// Beschriftungen aus 1.0.0-rc.5, die Texte des Zeichensatz-Tests aus 1.1.0
/// und 1.1.1, aus 1.3.0 die Lager-Beschriftungen und der Satz zum abgelehnten
/// Storno, aus 1.8.0 die Saetze und Beschriftungen der Inventur (`stocktake.*`), aus 1.9.0
/// die der Schicht (`shift.*`, `cash_movement.*`, `drawer.*`, `shift_receipt.*`),
/// dazu die Verfeinerungen der Fehlerregeln als eigene Dateischluessel neben
/// `errorRules` und seit 1.3.0 die Beschriftung je Rueckgabe-Wahl.
/// Rechnungstexte ohne 0.x-Vorgaenger: Pfand auf der Rechnung (npm 1.36.0, Wortlaut wie
/// `ZUSATZ_TEXTE` im Backend).
const _rechnungsTexteNach10 = {
  'pdf.totals.single_use_deposit', 'pdf.totals.head_rate', 'pdf.totals.head_net', 'pdf.totals.head_vat',
  'einvoice.exemption.single_use_deposit',
  // Kassenteil und Zahlungsbestaetigung (npm 1.38.0, Zahlung auf Rechnung)
  'pdf.title.payment_confirmation', 'pdf.title.refund_confirmation', 'pdf.cash_register.header',
  'pdf.cash_register.receipt_number', 'pdf.cash_register.date', 'pdf.confirmation.intro',
  'pdf.confirmation.not_invoice', 'pdf.confirmation.table.invoice', 'pdf.confirmation.table.amount',
  'pdf.confirmation.table.paid_so_far', 'pdf.confirmation.table.received_today', 'pdf.confirmation.table.still_open',
  'pdf.paid.cash', 'pdf.paid.card', 'pdf.cash_register.tax.incl_vat', 'pdf.cash_register.tax.zero_percent',
  'pdf.cash_register.tax.see_invoice',
};

/// Rechnungstexte, deren Wortlaut nach 1.0 bewusst gekuerzt wurde (neuer Schluessel -> Grund). Fuer sie
/// gilt statt „derselbe Satz“: der neue Text ist der Anfang des alten, und er ist kuerzer.
const _gekuerztNach10 = {
  'pdf.paid.text': 'Bezahlt-Vermerk ohne „Es ist nichts weiter zu tun.“ (npm 1.38.0)',
};

const _nach10 = (
  messages: {
    // Warenkorb parken und Belegmail aus der Test-Umgebung (npm 1.60.0)
    'receipt.mail_own_address_only', 'receipt.mail_confirm_address', 'receipt.mail_trial_quota',
    'parking.in_use', 'parking.in_use_unnamed', 'parking.discard_question', 'parking.gone', 'parking.limit',
    'parking.offline_fetch', 'parking.taken_over', 'parking.maybe_sold', 'parking.locked', 'parking.external_voucher', 'parking.shift_close',
    // Kunden an der Kasse (npm 1.53.0)
    'customer.hint_ask', 'customer.hint_address_missing', 'customer.hint_vat_id_missing', 'customer.none_found',
    'customer.no_notes', 'customer.vat_found', 'customer.vat_address_hint', 'customer.vat_invalid',
    'customer.vat_no_answer', 'customer.gone', 'customer.save_unknown', 'customer.exists', 'customer.locked',
    // Drucker am PC, Connect 1.6.0 (npm 1.51.0)
    'connect.raw_unsupported', 'connect.system_printer_offline', 'connect.system_printer_offline_mac',
    'connect.system_printer_gone',
    // Hinweiszeile bei schlechtem Netz (npm 1.48.0)
    'network.offline_retrying',
    'network.outcome_unknown', 'server.connection_disturbed', 'server.response_unreadable',
    'codetable.question', 'codetable.instruction', 'codetable.question_hint', 'codetable.instruction_none',
    'cancellation.input_rejected',
    'stocktake.none_open', 'stocktake.scan_or_search', 'stocktake.counted', 'stocktake.blind_hint',
    'stocktake.recount_hint', 'stocktake.unknown_code', 'stocktake.quantity_invalid', 'stocktake.serials_capture',
    'stocktake.serials_mismatch', 'stocktake.reason_missing', 'stocktake.outcome_unknown',
    // Schicht und Kassenstand (1.9.0)
    'shift.required', 'shift.required_other', 'shift.recount', 'shift.comment_required', 'shift.closed', 'shift.long_open',
    'shift.already_open', 'shift.already_closed', 'shift.recount_exhausted', 'shift.outcome_unknown',
    'cash_movement.exceeds_balance', 'cash_movement.note_required', 'cash_movement.booked',
    'cash_movement.type_invalid', 'cash_movement.same_drawer', 'tip_payout.exceeds_claim',
    'denominations.invalid', 'amount.invalid', 'drawer.not_found', 'drawer.inactive',
    'tip_payout.recipient_required', 'shift.pending_hint', 'shift.mode_off', 'tip.kept_setting_hint',
    // Storno mit oder ohne Trinkgeld (11.2.0)
    'cancellation.tip_refund_missing', 'cancellation.tip_source_missing', 'cancellation.tip_refunded_with_voucher',
    // Rueckgabe als Gutschein (npm 1.25.0)
    'cancellation.voucher_not_available', 'cancellation.voucher_reason', 'cancellation.voucher_with_voucher', 'cancellation.voucher_no_type',
    'cancellation.voucher_amount', 'cancellation.voucher_type_changed',
    // Kassenstand und Trinkgeld-Liste an der Kasse (11.2.0)
    'tip_payout.none_open',
    // Wechselgeld je Kassenlade und Entnehmen/Einlegen beim Abschluss (11.2.0)
    'shift.change_float_missing',
    // Abmelden mit vollem Warenkorb (11.2.0)
    'logout.cart_cleared',
    // Gutscheine an der Kasse (11.3.0, npm 1.12.0)
    'voucher_error.not_found', 'voucher_error.invalid', 'voucher_error.invalid_code', 'voucher_error.expired',
    'voucher_error.used_up', 'voucher_error.blocked', 'voucher_error.cancelled', 'voucher_error.insufficient_balance',
    'voucher_error.exceeds_total', 'voucher_error.balance_changed', 'voucher_error.rate_mismatch',
    'voucher_error.item_mismatch', 'voucher_error.already_used', 'voucher_error.partial_cancel',
    'voucher_error.settings_missing', 'voucher_error.too_many_checks', 'voucher_error.sale_off',
    // Gutscheine an der Kasse, Stufe 3 (11.4.0, npm 1.13.0)
    'voucher.reentry_needed', 'voucher.reentry_mismatch', 'voucher.not_this_voucher',
    'voucher.reentry_no_permission', 'voucher.already_covered', 'voucher.payout_reason_too_long',
    'voucher.payout_reason_missing', 'voucher.payout_check_first', 'voucher.sale_max_amount',
    'voucher.sale_not_at_terminal', 'voucher.no_redeem_with_sale', 'voucher.code_not_on_receipt',
    'cancellation.voucher_sale_cancelled', 'cancellation.promo_valid_again',
    // Gutschein-Sorten (11.8.0, npm 1.17.0)
    'voucher_error.type_required', 'voucher_error.type_not_found', 'voucher_error.amount_mismatch',
    'voucher_error.service_not_allowed', 'voucher_error.payout_not_allowed', 'voucher.type_changed',
    // Fremdgutscheine (11.21.0, npm 1.30.0)
    'voucher_error.external_not_enabled', 'voucher_error.external_type_not_enabled', 'voucher_error.external_number_invalid',
    'voucher_error.external_number_is_own_code', 'voucher_error.external_duplicate',
    // Fremdgutscheine an der Kasse (11.22.0, npm 1.31.0)
    'external_voucher.not_enabled', 'external_voucher.type_not_enabled', 'cancellation.external_voucher_check',
    'settings.external_vouchers_hint', 'external_voucher_article.invalid', 'external_voucher_article.service_voucher',
    'external_voucher_article.add_ons', 'external_voucher_article.stock_tracked', 'external_voucher_article.reference',
    'external_voucher_article.asks_quantity', 'external_voucher_article.deposit',
    'external_voucher_article.rate_required',
    'external_voucher_article.invalid_rate', 'external_voucher_article.price_required',
    'external_voucher.looks_like_own_code',
    // Trinkgeld gleich behalten in drei Stufen (11.22.0, npm 1.31.0)
    'tip.kept_hint', 'tip.open_hint',
    // Rabatt-Vorlagen und Rabatte auf dem Z-Bon (11.22.0, npm 1.31.0)
    'discount.preset_over_total', 'discount_preset.list', 'discount_preset.entry', 'discount_preset.name', 'discount_preset.duplicate',
    'discount_preset.kind', 'discount_preset.percent', 'discount_preset.amount', 'discount_preset.unknown_field',
    // Pruefung (DEP) an der Kasse (11.13.0, npm 1.21.0)
    'dep.manager_only', 'dep.offline', 'dep.creating', 'dep.running', 'dep.failed', 'dep.too_many_exports',
    'dep.period_invalid', 'dep.usb_hint', 'dep.saved', 'dep.save_failed', 'dep.zip_fallback', 'dep.code_once',
    'dep.revoked',
    // Reiter „Pruefung“: Kasseninfo fuer den Pruefer (11.15.0, npm 1.23.0)
    'inspection.how_it_works_text', 'inspection.print_question', 'inspection.load_failed', 'zero_receipt.check_first',
    // Kachel mit Betrag und Referenz (11.17.0)
    'reference.missing', 'reference.format_invalid', 'reference.format_warning',
    // Schicht-Ablauf der Kasse (11.19.0, npm 1.28.0)
    'shift.started_taken_over', 'tip.summary', 'tip.total_below_sum', 'shift.interim_saved', 'shift.finish_step_first', 'tip.revenue_hint', 'tip.unassigned_hint',
    // Pfand und Leergut (npm 1.32.0)
    'deposit.changed', 'deposit_error.not_enabled', 'deposit_error.type_not_found', 'deposit_error.set_by_server',
    'deposit_error.invalid_quantity', 'deposit_error.return_not_offered', 'deposit_error.type_not_issued',
    'deposit_error.follows_item', 'deposit_error.invalid',
    // Terminal-Suche im lokalen Netz (npm 1.33.0)
    'terminal.several_found', 'terminal.tid_not_found', 'connect.local_network_blocked',
    // Kartentrinkgeld an der Kasse (11.28.0, npm 1.37.0)
    'tip.card_kept_setting_hint', 'tip.self_payout_hint', 'tip.overpaid_hint', 'tip.terminal_hint',
    'tip_claim_scope.hint', 'my_tips.payout_not_allowed',
    // Klaeren einer unklaren Karte: Nachfrage beim Terminal (11.28.0, npm 1.37.0)
    'split.clarify_asking', 'split.clarify_charged', 'split.clarify_not_charged', 'split.clarify_open', 'split.clarify_not_asked',
    // Browser-Kasse: neue Fassung verfuegbar (npm 1.37.0)
    'version.new_available',
    'version.updated',
    // Unklare Kartenzahlung kurz mit Kennung, Klaeren ohne Nachfrage (npm 1.37.0)
    'split.clarify_manual', 'card_payment.unclear_short',
    // Grund im Klaeren-Fenster, Technik von hobex (npm 1.37.0)
    'split.clarify_reason_host_fault', 'split.clarify_reason_host_timeout', 'split.clarify_reason_internal_error',
    'split.clarify_reason_approved_with_condition', 'split.clarify_reason_terminal',
    // HPS ohne Terminal-Beleg, Terminal belegt beim Klaeren (npm 1.37.0)
    'card_payment.unknown_hps', 'card_payment.unknown_with_id_hps', 'split.card_reverse_failed_hps', 'split.card_reverse_unknown_hps',
    'split.card_already_reversed_hps', 'split.clarify_busy', 'split.clarify_no_answer',
    // Zahlung auf Rechnung (npm 1.38.0), aus fremder Software (npm 1.64.0)
    'cancellation.invoice_payment_not_cancellable', 'cancellation.external_invoice_payment_not_cancellable',
    // Teilerstattung, anteiliger Rabatt und Storno vom Papier (Vertrag 1.58.0).
    'cancellation.amount_too_high', 'cancellation.paper_number_missing', 'cancellation.paper_date_missing', 'cancellation.paper_in_future',
    'cancellation.paper_reason_missing', 'cancellation.paper_note_missing',
    // Geraete im Betrieb (npm 1.39.0)
    'printer.paper_out', 'printer.cover_open', 'printer.not_ready', 'printer.paper_near_end', 'printer.unreachable', 'printer.none', 'printer.no_status_answer', 'manager.ask', 'terminal.unreachable', 'terminal.tid_mismatch', 'terminal.tid_hint', 'lock_screen.card_payment_unclear', 'lock_screen.receipt_unclear', 'lock_screen.payout_unclear', 'lock_screen.reversal_unclear', 'lock_screen.split_open', 'print.test_ruler_hint', 'connect.browser_blocks', 'connect.updating', 'connect.other_installation', 'connect.other_installation_hint', 'connect.pair_invalid', 'connect.pair_request_throttled', 'connect.print_in_progress', 'connect.printer_timeout', 'connect.printer_refused', 'connect.bad_request', 'connect.unreadable_answer', 'connect.error_generic', 'connect.unpaired_done', 'connect.switched_over',
    // SumUp in der Kassen-App (npm 1.40.0)
    'sumup.key_missing', 'sumup.not_bound', 'sumup.not_logged_in', 'sumup.other_account', 'sumup.bind_question', 'sumup.unbind_question', 'sumup.wrong_currency',
    'sumup.login_failed', 'sumup.declined', 'sumup.amount_mismatch', 'sumup.below_minimum', 'sumup.check_in_app', 'sumup.code_optional_label',
    'sumup.refund_hint', 'sumup.ios_external', 'sumup.status_logged_in', 'sumup.status_logged_out',
    'sumup.location_question', 'sumup.location_denied', 'sumup.location_off', 'sumup.location_missing',
    'sumup.location_hint', 'sumup.location_denied_hint', 'sumup.reader_ready',
    // SumUp Solo ueber die Cloud-API (npm 1.43.0)
    'solo.not_connected', 'solo.connection_expired', 'solo.connect_unavailable', 'solo.connect_waiting', 'solo.connected_as',
    'solo.disconnect_question', 'solo.pair_hint', 'solo.code_invalid', 'solo.not_waiting', 'solo.too_many', 'solo.not_found',
    'solo.no_reader', 'solo.busy', 'solo.busy_short', 'solo.waiting', 'solo.checking', 'solo.check_hint', 'solo.offline',
    'solo.declined', 'solo.cancelled', 'solo.expired', 'solo.setup', 'solo.amount_mismatch', 'solo.module_inactive',
    'solo.below_minimum', 'solo.unavailable', 'solo.refund_running', 'solo.refund_checking', 'solo.refund_declined',
    'solo.refund_not_enabled', 'solo.refund_unknown', 'solo.refund_too_high', 'solo.refund_not_sent',
    'solo.cancelling', 'solo.clarify_charged', 'solo.unclear_short',
    'solo.waiting_for_reader', 'solo.card_reverse_running', 'solo.card_reversed', 'solo.external_reverse', 'solo.refund_cards',
    'solo.cards_not_checked', 'solo.outcome_unknown_cards', 'solo.unpair_card_charged', 'solo.unpair_open_cards',
    'solo.unpair_unclear_cards',
    // Bestellungen der Lieferplattformen (npm 1.61.0)
    'orders.none_open', 'orders.none_finished', 'orders.offline', 'orders.outcome_unknown', 'orders.sending',
    'orders.not_found', 'orders.already_decided', 'orders.expired', 'orders.step_not_allowed', 'orders.time_invalid',
    'orders.unavailable', 'orders.reject_question', 'orders.cancelled', 'orders.payment_first', 'orders.notes_deleted',
    // Wareneingang (Lieferungen, npm 1.47.0)
    'delivery.none_open', 'delivery.scan_or_search', 'delivery.counted', 'delivery.not_expected', 'delivery.unknown_code',
    'delivery.count_failed', 'delivery.outcome_unknown', 'delivery.reason_missing', 'delivery.without_invoice_hint',
    'delivery.close_complete_confirm', 'delivery.closed_partial', 'delivery.closed_complete', 'delivery.booking_failed',
    'delivery.code_learned',
    // Drucker findet sich (npm 1.54.0)
    'print.check_number_question', 'print.check_number_wrong', 'print.printer_connected', 'print.printer_inherited',
    'print.printer_new_address',
  },
  labels: {
    // Bestellungen der Lieferplattformen (npm 1.61.0)
    'orders.title', 'orders.tab_open', 'orders.tab_finished', 'orders.stage_ordered', 'orders.group_new', 'orders.group_in_progress',
    'orders.group_later', 'orders.group_waiting', 'orders.group_on_the_way', 'orders.group_done', 'orders.show_column', 'orders.hide_column',
    'orders.platform_other', 'orders.new', 'orders.time_left', 'orders.waiting_since', 'orders.late', 'orders.minutes',
    'orders.more_items', 'orders.delivery_minutes', 'orders.we_deliver', 'orders.courier', 'orders.pickup',
    'orders.dine_in', 'orders.who_delivers', 'orders.preorder', 'orders.accept', 'orders.reject', 'orders.reject_reason',
    'orders.ready', 'orders.picked_up', 'orders.in_delivery', 'orders.delivered', 'orders.rejected', 'orders.expired',
    'orders.cancelled', 'orders.do_not_cook', 'orders.undo', 'orders.close', 'orders.seen', 'orders.try_again',
    'orders.kitchen', 'orders.delivery', 'orders.ready_at', 'orders.at_guest', 'orders.less', 'orders.more',
    'orders.total', 'orders.fee', 'orders.discount', 'orders.paid_online', 'orders.collect_cash', 'orders.collect_card',
    'orders.collect', 'orders.cash', 'orders.card', 'orders.kitchen_note', 'orders.driver_note', 'orders.phone',
    'orders.floor', 'orders.door', 'orders.entrance', 'orders.slip', 'orders.slip_print', 'orders.slip_reprint',
    'orders.slip_received', 'orders.ordered_at', 'orders.new_one', 'orders.new_many', 'orders.ready_soon',
    'orders.check_amount', 'orders.slip_failed', 'orders.sound_blocked', 'settings.order_sound',
    // Warenkorb parken (npm 1.60.0)
    'parking.park', 'parking.title', 'parking.more', 'parking.less', 'parking.continue', 'parking.discard',
    'parking.held_by', 'parking.held', 'parking.not_sent', 'settings.park_carts', 'settings.park_carts_hint',
    // Kunden an der Kasse (npm 1.53.0)
    'customer.title', 'customer.company', 'customer.search', 'customer.recent', 'customer.new',
    'customer.create_named', 'customer.choose', 'customer.change', 'customer.remove', 'customer.complete',
    'customer.new_note', 'customer.print_name', 'customer.on_receipt', 'customer.address_on_receipt',
    'customer.not_on_receipt', 'customer.vat_id', 'customer.company_name', 'customer.name', 'customer.phone',
    'customer.address', 'customer.street', 'customer.house_number', 'customer.zip', 'customer.city',
    'customer.edit', 'customer.use_existing', 'customer.delete_note', 'settings.customers',
    // Drucker findet sich (npm 1.54.0)
    'devices.connect_printer', 'devices.suggestion_off', 'devices.manual_setup', 'devices.no_receipt_came', 'devices.printer_found_at',
    'settings.printer_suggestion', 'printer.check_title',
    // Drucker am PC, Connect 1.6.0 (npm 1.51.0)
    'devices.system_printer', 'devices.system_printer_mac', 'devices.system_printer_usb', 'devices.system_printer_usb_mac',
    'devices.system_printers_more', 'devices.system_printers_more_mac', 'devices.system_printers_hint',
    'devices.system_printers_none', 'devices.system_printers_none_mac', 'devices.system_printers_update',
    'devices.system_queue', 'printer.usb_via_connect',
    // Bildschirm wach halten (npm 1.48.0)
    'settings.keep_screen_on', 'settings.keep_screen_on_always', 'settings.keep_screen_on_signed_in', 'settings.keep_screen_on_never',
    'register.device_unnamed', 'login.locked_seconds', 'split.remaining_with_rounding',
    'codetable.title', 'codetable.reference', 'codetable.replacement_note', 'codetable.missing',
    'codetable.print_again', 'codetable.not_checked', 'codetable.check', 'codetable.current',
    'codetable.instruction_title', 'codetable.preview_title', 'codetable.apply', 'codetable.other_row',
    'stock.all_articles', 'stock.location', 'stock.default_location', 'stock.resolved', 'stock.where_to',
    'stock.available', 'stock.return_restock', 'stock.return_defective', 'stock.return_disposed',
    'stocktake.title', 'stocktake.quantity', 'stocktake.defective', 'stocktake.count_zero', 'stocktake.next',
    'stocktake.void', 'stocktake.reason', 'stocktake.progress', 'stocktake.serial_numbers', 'stocktake.recount',
    'stocktake.resend', 'stocktake.my_counts', 'stocktake.sent', 'stocktake.unconfirmed', 'stocktake.voided',
    // Schicht und Kassenstand (1.9.0)
    'shift.open_title', 'shift.take_over', 'shift.count', 'shift.by_denomination', 'shift.close_title',
    'shift.cash_title', 'shift.x_report', 'shift.pay_out_tips', 'drawer.reason_title',
    'drawer.reason_change', 'drawer.reason_check', 'drawer.reason_misoperation', 'drawer.reason_other',
    'cash_movement.type_change_in', 'cash_movement.type_cash_drop', 'cash_movement.type_owner_deposit',
    'cash_movement.type_owner_withdrawal', 'cash_movement.type_tip_payout', 'cash_movement.type_other_in',
    'cash_movement.type_other_out', 'cash_movement.type_transfer_out', 'cash_movement.type_transfer_in',
    'cash_movement.type_expense', 'cash_movement.type_count_difference',
    'cash_movement.type_handover_difference', 'shift_receipt.title_close', 'shift_receipt.title_interim',
    'shift_receipt.title_movement', 'shift_receipt.cashregister', 'shift_receipt.drawer',
    'shift_receipt.shift', 'shift_receipt.number', 'shift_receipt.opened', 'shift_receipt.closed',
    'shift_receipt.by', 'shift_receipt.opening_float', 'shift_receipt.opening_float_taken_over',
    'shift_receipt.cash_sales', 'shift_receipt.cash_cancellations', 'shift_receipt.movements',
    'shift_receipt.expected', 'shift_receipt.counted', 'shift_receipt.difference', 'shift_receipt.comment',
    'shift_receipt.non_cash', 'shift_receipt.receipts', 'shift_receipt.cancellations',
    'shift_receipt.openings_without_sale', 'shift_receipt.tips', 'shift_receipt.tip_earned',
    'shift_receipt.tip_retained', 'shift_receipt.tip_paid_out', 'shift_receipt.tip_open', 'shift_receipt.movement_number',
    'shift_receipt.type', 'shift_receipt.amount', 'shift_receipt.location', 'shift_receipt.location_bank',
    'shift_receipt.location_safe', 'shift_receipt.recipient', 'shift_receipt.target_drawer',
    'shift_receipt.note', 'shift_receipt.operator', 'shift_receipt.time',
    'cash_movement.pay_in', 'cash_movement.pay_out', 'cash_movement.print', 'drawer.recent_openings',
    'drawer.reason_sale', 'drawer.reason_cash_movement', 'drawer.reason_shift_open', 'drawer.reason_shift_close',
    'shift.resend', 'shift.next', 'shift.print_close', 'shift.print_again', 'shift.back_to_register',
    'shift.later', 'time.yesterday',
    // Bar-Trinkgeld „gleich behalten“ (11.2.0)
    'checkout.tip_kept', 'tip.kept_setting',
    // Storno mit oder ohne Trinkgeld (11.2.0)
    'cancellation.tip_refund_question', 'cancellation.tip_refund_yes', 'cancellation.tip_refund_no',
    'cancellation.tip_source_question', 'cancellation.tip_source_drawer', 'cancellation.tip_source_employee',
    'cancellation.tip_stays', 'shift_receipt.tip_refunded_by_employee', 'shift_receipt.tip_carried_over',
    // Rueckgabe als Gutschein (npm 1.25.0)
    'cancellation.as_voucher', 'cancellation.voucher_confirm',
    'cancellation.scope_amount', 'cancellation.amount_max', 'cancellation.discount_share', 'cancellation.paper_open', 'cancellation.paper_title',
    'cancellation.paper_remove', 'cancellation.paper_number', 'cancellation.paper_date', 'cancellation.paper_time', 'cancellation.paper_reason',
    'cancellation.paper_reason_choose', 'cancellation.paper_note', 'cancellation.already_refunded', 'manual_receipt.network_outage',
    'manual_receipt.power_outage', 'manual_receipt.device_failure', 'manual_receipt.system_outage', 'manual_receipt.outside_premises', 'manual_receipt.other',
    // Zeile unter „wie bezahlt“, Trinkgeld beim Gutschein (11.16.1)
    'cancellation.refund_cash', 'cancellation.refund_card', 'cancellation.refund_other', 'cancellation.refund_line', 'cancellation.refund_line_estimated',
    'cancellation.voucher_tip_cash',
    // Kassenstand und Trinkgeld-Liste an der Kasse (11.2.0)
    'shift.drawer_should_have', 'shift.drawer_named', 'shift.running_since', 'shift.since',
    'shift.collected_outside_drawer', 'shift.non_cash_short', 'shift.voucher_redeemed', 'shift.all_payments',
    'shift.receipt_count_one', 'shift.receipt_count_other', 'shift.openings_without_sale_count',
    'cash_movement.pay_in_short', 'cash_movement.pay_out_short', 'drawer.recent_openings_full',
    'duration.days_one', 'duration.days_other', 'duration.hours', 'duration.minutes',
    'tip_payout.open_amount', 'tip_payout.done', 'tip_payout.for_all',
    'tip_payout.nothing', 'tip_payout.all_open', 'tip_payout.title', 'tip_payout.persons_one',
    'tip_payout.persons_other', 'tip_payout.pay_amount', 'tip_payout.pay_out',
    // Druckwarnung an der Kasse (11.2.0)
    'printer.warn_unreachable', 'printer.warn_none', 'printer.check', 'printer.set_up',
    // Wechselgeld je Kassenlade und Entnehmen/Einlegen beim Abschluss (11.2.0)
    'shift_receipt.taken_out', 'shift_receipt.put_in', 'shift_receipt.left_in_drawer',
    'drawer.change_float', 'drawer.change_float_hint', 'drawer.change_float_empty_hint', 'shift.step_take_out',
    'shift.left_in_drawer', 'shift.change_float_next_shift', 'shift.take_out', 'shift.put_in',
    'shift.take_out_at_most', 'shift.put_in_hint', 'shift.after_count_tap_hint', 'shift.take_out_amount',
    'shift.put_in_amount', 'shift.continue_without_take_out', 'shift.print_envelope_receipt',
    'shift.toggle_take_out_put_in', 'shift.put_in_change_float', 'shift.taken_over_from_shift',
    'shift.counted', 'shift.back', 'shift.done', 'shift.edit_amount',
    // Ein- und Auszahlungen getrennt im Kassenstand, Betrag im Buchungsknopf (11.2.0)
    'shift.pay_ins', 'shift.pay_outs', 'cash_movement.pay_in_amount', 'cash_movement.pay_out_amount',
    // Gutscheine an der Kasse (11.3.0, npm 1.12.0)
    'voucher.button', 'voucher.redeem', 'voucher.sell', 'voucher.payout', 'voucher.code', 'voucher.scan',
    'voucher.check', 'voucher.amount', 'voucher.balance', 'voucher.remaining_quantity', 'voucher.reason',
    'voucher.multi_purpose', 'voucher.single_purpose', 'voucher.service', 'voucher.promotion',
    'voucher.payment_line', 'voucher.covers_items', 'voucher.code_shown_once', 'voucher.not_in_split',
    'voucher.payout_not_possible', 'voucher.add_article', 'voucher.payout_confirm', 'cancellation.voucher_back',
    // Gutscheine an der Kasse, Stufe 3 (11.4.0, npm 1.13.0)
    'voucher.apply', 'voucher.redeemable_until', 'voucher.remove_line', 'voucher.reenter_code',
    'voucher.refundable_until', 'voucher.code_done', 'voucher.article', 'voucher.add',
    // Kachel mit Betrag und Referenz (11.17.0)
    'tile_prompt.amount', 'tile_prompt.quantity', 'tile_prompt.apply', 'tile_prompt.apply_anyway',
    // Zusatz-Kacheln (11.18.0)
    'addons.title', 'addons.none', 'addons.done', 'addons.open',
    // Fremdgutscheine an der Kasse (11.22.0, npm 1.31.0)
    'external_voucher.number', 'external_voucher.title', 'external_voucher.kind', 'external_voucher.kind_value',
    'external_voucher.kind_service', 'external_voucher.rate', 'external_voucher.taxed_with', 'external_voucher.line_name',
    'voucher.payout_source_own', 'voucher.payout_source_external', 'settings.external_vouchers',
    'settings.external_vouchers_off', 'settings.external_vouchers_multi_purpose', 'settings.external_vouchers_all',
    'article.external_voucher', 'external_voucher.use_as_external',
    // Trinkgeld gleich behalten in drei Stufen (11.22.0, npm 1.31.0)
    'tip_kept_mode.title', 'tip_kept_mode.always', 'tip_kept_mode.never', 'tip_kept_mode.ask',
    // Rabatt-Vorlagen und Rabatte auf dem Z-Bon (11.22.0, npm 1.31.0)
    'discount_presets.title', 'discount_presets.name', 'discount_presets.percent', 'discount_presets.amount', 'discount_presets.add',
    'discount_presets.remove', 'discount_presets.limit', 'shift_receipt.discounts', 'shift_receipt.discounts_total',
    'shift_receipt.discount_line', 'shift_receipt.discount_unnamed',
    // Schicht-Ablauf der Kasse (11.19.0, npm 1.28.0)
    'shift.state_closed', 'shift.start_title', 'shift.band_closed', 'shift.band_closing', 'shift.band_interim', 'shift.band_cash', 'tip.revenue_title', 'tip.revenue_badge', 'tip.unassigned', 'shift.last_shift', 'shift.in_drawer_by_system', 'shift.take_over_amount', 'shift.top_up', 'shift.missing', 'shift.count_coins', 'shift.count_please', 'drawer.open_for_count', 'drawer.open_for_tips', 'drawer.open_for_take', 'shift.close_title_numbered', 'shift.closed_title', 'shift.running_since_drawer', 'shift.step_count', 'shift.step_tips', 'shift.step_take', 'shift.step_done', 'shift.expected', 'shift.of_which_cash_tips', 'shift.breakdown', 'shift.part_opening', 'shift.part_cash_sales', 'shift.part_cash_tips', 'shift.part_cancellations', 'shift.part_cash_in', 'shift.part_cash_out', 'shift.part_interim', 'tip.who_takes_now', 'tip.later_hint', 'tip.later', 'tip.pay_out', 'tip.pay_out_amount', 'shift.now_in_drawer', 'shift.interim_title', 'shift.interim_save', 'shift.opening_not_counted', 'shift.taken_over_unchecked_by', 'shift.taken_over_unchecked', 'tip.kind_percent', 'tip.kind_round_up', 'tip.kind_total', 'tip.round_to', 'tip.guest_pays_total', 'tip.remainder_is_tip', 'voucher.section', 'voucher.code_placeholder', 'settings.cart_width', 'settings.cart_width_narrow', 'settings.cart_width_medium', 'settings.cart_width_wide', 'shift_receipt.opening_not_counted', 'shift_receipt.interim_count', 'shift_receipt.counted_before_payout', 'shift_receipt.difference_part_interim', 'shift_receipt.difference_part_closing', 'cash_movement.type_interim_difference', 'shift_receipt.invoice_payments',
    // Nachtrag Schicht-Ablauf (11.19.0, npm 1.28.0)
    'shift.state_closing', 'shift.state_interim', 'shift.tips_paid_out', 'shift.difference_none',
    'shift.start_new', 'shift.drawer_from_to', 'shift.running_since_by', 'shift.z_receipt_printed',
    'shift.count_now', 'shift.interim_entry', 'drawer.open', 'time.today_at', 'tip.summary_percent',
    'settings.tip_kinds', 'settings.tip_start',
    // Pfand und Leergut (npm 1.32.0)
    'deposit.return', 'deposit.payout', 'deposit.offset', 'deposit.unknown_code', 'deposit.over_usual',
    'deposit.on_premises', 'deposit.takeaway', 'deposit.sum',
    // Pruefung kompakt (11.19.0, npm 1.28.0)
    'zero_receipt.done_title', 'zero_receipt.back', 'dep.export', 'dep.period_question', 'common.close',
    // Navigation, Mengengrenzen, Beleg-Fertigseite, Gutschein-Auszahlung (11.5.0, npm 1.14.0)
    'drawer.reason_voucher_payout', 'quantity.at_most', 'quantity.at_least', 'receipts.number_hint',
    'receipts.clear_number', 'receipts.open', 'receipt.creating', 'receipt_done.sale_title',
    'receipt_done.paid_by_voucher', 'receipt_done.payout_title', 'receipt_done.paid_out', 'voucher.code_mask',
    'cart.close', 'nav.register', 'nav.receipts', 'nav.vouchers', 'nav.open_drawer', 'nav.stocktake',
    'nav.settings', 'nav.settings_locked', 'nav.logout', 'nav.logging_out', 'nav.fullscreen',
    'nav.fullscreen_exit',
    // Ausgaben eines Belegs im Belegdetail (11.5.0, npm 1.14.0)
    'receipt.outputs_title', 'receipt.outputs_count', 'receipt.output_print', 'receipt.output_reprint',
    'receipt.output_email', 'receipt.output_link_shared', 'receipt.output_pdf_shared', 'receipt.output_opened',
    'receipt.output_failed',
    // Gutschein-Sorten als Kacheln im Reiter „Gutscheine“ (11.8.0, npm 1.17.0)
    'voucher.tab', 'voucher.enter_amount', 'voucher.service_tile', 'voucher.kind_multi_short', 'voucher.kind_single_short',
    // Pruefung (DEP) an der Kasse (11.13.0, npm 1.21.0)
    'nav.dep', 'dep.title', 'dep.period', 'dep.period_all', 'dep.period_year', 'dep.period_quarter',
    'dep.period_custom', 'dep.from', 'dep.to', 'dep.create', 'dep.receipts', 'dep.save_usb', 'dep.handover_link',
    'dep.code', 'dep.valid_until', 'dep.revoke', 'dep.checksum', 'dep.new_export',
    // Reiter „Pruefung“ mit Kasseninfo, Nullbeleg und DEP (11.15.0, npm 1.23.0)
    'nav.inspection', 'inspection.part_inspector', 'inspection.part_zero_receipt', 'inspection.part_dep',
    'inspection.title', 'inspection.product_cloud', 'inspection.manufacturer', 'inspection.vat_id',
    'inspection.cashregister_id', 'inspection.signature', 'inspection.unit', 'inspection.unit_a_trust',
    'inspection.unit_test_card', 'inspection.hosting', 'inspection.hosting_server', 'inspection.certificate',
    'inspection.serial_hex', 'inspection.serial_decimal', 'inspection.serial_decimal_only', 'inspection.holder',
    'inspection.issuer', 'inspection.valid', 'inspection.valid_range', 'inspection.valid_from', 'inspection.valid_to',
    'inspection.check', 'inspection.check_holder', 'inspection.status', 'inspection.status_active',
    'inspection.status_outage', 'inspection.status_outage_since', 'inspection.dep', 'inspection.dep_online',
    'inspection.closings', 'inspection.closings_monthly_first', 'inspection.closings_monthly_day',
    'inspection.closings_annual_december', 'inspection.contact', 'inspection.how_it_works', 'inspection.printed_at',
    'inspection.print', 'inspection.print_yes', 'inspection.print_no', 'zero_receipt.create', 'zero_receipt.created',
    // Kartentrinkgeld an der Kasse (11.28.0, npm 1.37.0): Zeile je Zahlart, Fertig-Seite, „Mein Trinkgeld“,
    // Storno-Zeile, Bon, Einstellungen, Anspruchs-Modus.
    'tip.line_cash_kept', 'tip.line_cash_open', 'tip.line_card_kept', 'tip.line_card_open',
    'done.tip_title', 'done.tip_open', 'done.tip_open_loading', 'done.tip_kept_card', 'done.tip_kept_cash', 'done.tip_pay_out',
    'my_tips.title', 'my_tips.open_here', 'my_tips.open_total', 'my_tips.kept_today', 'my_tips.other_drawer',
    'my_tips.nothing_open', 'my_tips.overpaid', 'my_tips.pay_out', 'my_tips.pay_out_amount',
    'cancellation.tip_deducted', 'shift_receipt.tip_card_taken', 'shift.part_card_tips_taken', 'tip_card_kept_mode.title',
    'tip.card_kept_setting', 'tip_self_payout.title',
    'tip_claim_scope.title', 'tip_claim_scope.per_drawer', 'tip_claim_scope.per_person', 'tip_payout.nothing_open',
    // „Mein Trinkgeld“ gross (11.32.0, npm 1.41.0): Unterzeile zum Betrag, „heute schon bekommen“.
    'my_tips.open_for_you', 'my_tips.open_for_you_here', 'my_tips.open_for_you_total', 'my_tips.received_today', 'my_tips.other_drawer_extra',
    // Browser-Kasse: neue Fassung verfuegbar (npm 1.37.0)
    'version.reload',
    // Klaeren-Fenster: Titel mit Betrag, Kennungszeile (npm 1.37.0)
    'split.clarify_title', 'split.clarify_reference',
    // Fenster „Technik von hobex“ (npm 1.37.0)
    'hobex_help.open', 'hobex_help.title', 'hobex_help.data', 'hobex_help.tid', 'hobex_help.reference',
    'hobex_help.reversal_reference', 'hobex_help.amount', 'hobex_help.time', 'hobex_help.reason', 'hobex_help.protocol',
    'hobex_help.address', 'hobex_help.serial', 'hobex_help.copy', 'hobex_help.copied',
    // Geraete im Betrieb (npm 1.39.0)
    'devices.title', 'devices.connect', 'devices.printer', 'devices.terminal', 'devices.computer', 'devices.pairing', 'devices.environment', 'devices.live', 'devices.test_environment', 'devices.printer_ready', 'devices.printer_missing', 'devices.checking', 'devices.test_print_sent', 'devices.terminal_ready', 'devices.terminal_found', 'devices.terminals_found', 'devices.printer_found', 'devices.printers_found', 'devices.no_printer_found', 'devices.no_terminal_found', 'devices.no_terminal_assigned', 'devices.connected', 'devices.connecting', 'devices.not_connected', 'devices.connect_missing', 'devices.settings_applied', 'devices.model_unknown', 'devices.paper_width_question', 'devices.line_wrapped', 'devices.tid_of_this_register', 'devices.tid_example', 'devices.hobex_terminal', 'devices.tid_value', 'devices.address_port', 'devices.paper_width', 'devices.cut', 'devices.code_page', 'devices.qr_code', 'devices.from_printer', 'devices.address', 'devices.test_page', 'devices.drawer', 'devices.drawer_opens_on_cash', 'devices.check_again', 'devices.not_now', 'devices.change', 'devices.advanced', 'devices.search_again', 'devices.view', 'devices.use_this', 'devices.how_it_works', 'devices.update_after_payment', 'devices.print', 'devices.save', 'printer.hint_setting', 'connect.code_prompt',
    // Titel der Geraete-Einstellungen (npm 1.39.0)
    'connect.status_title', 'connect.install_title', 'connect.name', 'connect.switch_title', 'printer.use', 'printer.bluetooth_title', 'printer.print_qr', 'printer.old_way_title', 'printer.cut_title', 'printer.bon_texts_title', 'printer.test_page_print', 'printer.drawer_title', 'printer.drawer_auto_title', 'printer.drawer_open_now', 'terminal.card_terminal', 'terminal.tid_title', 'terminal.search_title', 'terminal.ip_title', 'terminal.port_title', 'printer.section_title', 'devices.check', 'devices.none', 'devices.search', 'devices.test_print_paper', 'devices.searching', 'devices.yes', 'devices.no', 'terminal.change_in_panel', 'connect.pair', 'connect.unpair', 'connect.unpair_yes', 'version.line',
    // SumUp in der Kassen-App: Blätter für Standort und Bindung (npm 1.40.0)
    'sumup.location_title', 'sumup.location_allow', 'sumup.location_denied_title', 'sumup.open_app_settings',
    'sumup.location_off_title', 'sumup.location_turn_on', 'sumup.bind_title', 'sumup.bind', 'sumup.unbind_title', 'sumup.unbind',
    'sumup.reader_change',
    // SumUp Solo ueber die Cloud-API (npm 1.43.0)
    'solo.section_title', 'solo.connect', 'solo.disconnect', 'solo.pair', 'solo.code_label', 'solo.name_label', 'solo.rename',
    'solo.remove', 'solo.assign', 'solo.assigned', 'solo.use_bluetooth', 'solo.status_paired', 'solo.status_pairing',
    'solo.status_expired', 'solo.online', 'solo.offline_label', 'solo.battery', 'solo.choose_title', 'solo.remember',
    'solo.other_reader', 'solo.refund_to_card', 'solo.refund_cash', 'solo.real_payment',
    'solo.amount_on_reader', 'solo.payment_label', 'solo.loading', 'solo.reversed_on_card',
    // Wareneingang (Lieferungen, npm 1.47.0)
    'delivery.title', 'delivery.list_title', 'delivery.start_without_invoice', 'delivery.expected', 'delivery.counted',
    'delivery.open', 'delivery.not_expected', 'delivery.unknown_codes', 'delivery.batch', 'delivery.expires_on',
    'delivery.close_partial', 'delivery.close_complete', 'delivery.assign_code', 'delivery.void', 'delivery.resend',
    'delivery.last_scans', 'delivery.unconfirmed', 'delivery.status_open', 'delivery.status_partial',
    'delivery.status_completed', 'delivery.status_cancelled',
  },
  fileKeys: [
    'errorCodeRules', 'errorOutcomeRules', 'callsWithEffect', 'cancellationVoucherErrors', 'voucherErrors',
    // Fremdgutscheine an der Kasse (11.22.0, npm 1.31.0)
    'externalVoucherTileMessages', 'externalVoucherArticleErrors',
    'returnDispositionLabels',
    'externalVouchersLabels', 'externalVoucherKindLabels', 'tipKeptModeLabels',
    // Kartentrinkgeld an der Kasse (11.28.0, npm 1.37.0): Anspruchs-Modus -> Beschriftung
    'tipClaimScopeLabels',
    // Pfand und Leergut (npm 1.32.0)
    'depositErrors',
  ],
  placeholders: {
    // Bestellungen der Lieferplattformen (npm 1.61.0)
    'order',
    // Kunden an der Kasse (npm 1.53.0); `{name}` kennt schon die Tabelle
    'address',
    // SumUp Solo: Geraet, das den Solo belegt (npm 1.43.0); `{time}` kennt schon die Tabelle
    'device',
    // SumUp in der Kassen-App (npm 1.40.0)
    'bound', 'currency', 'current', 'digits', 'merchant',
    // Terminal-Suche im lokalen Netz (npm 1.33.0)
    'hosts', 'tid',
    'cents', 'chars', 'quantity', 'count', 'counted', 'since', 'type',
    // Kassenstand und Trinkgeld-Liste (11.2.0)
    'duration', 'days', 'hours', 'minutes',
    // Wechselgeld je Kassenlade (11.2.0)
    'title',
    // Gutscheine an der Kasse (11.3.0)
    'suffix', 'items', 'article',
    // Gutscheine an der Kasse, Stufe 3 (11.4.0)
    'date', 'line',
    // Fertigseite der Auszahlung (11.5.0)
    'method',
    // Ordner auf dem USB-Stick (11.13.0)
    'folder',
    // Gueltigkeit des Zertifikats in der Kasseninfo (11.15.0)
    'from', 'to',
    // Zeile unter „wie bezahlt“ im Storno-Blatt (11.16.1)
    'refunds',
    // Schicht-Ablauf der Kasse (11.19.0)
    'drawer', 'tip',
    // Grund im Klaeren-Fenster: was das Terminal meldete (split.clarify_reason_terminal, npm 1.37.0)
    'text',
    // Geraete im Betrieb (npm 1.39.0)
    'width', 'ip', 'port',
    // Fassung der Kasse (npm 1.39.0)
    'version',
  },
);

Set<String> _nach10In(String abschnitt) => abschnitt == 'messages' ? _nach10.messages : _nach10.labels;

final _kassenMuster = RegExp(r'\{([a-z]+)\}');
final _rechnungsMuster = RegExp(r'\{([a-zA-Z]+)\}');

/// Fuellt wie das JS-Paket; fehlt ein Wert, wirft es.
String _fuelle(String wo, String text, RegExp muster, Map<String, Object> werte) =>
    text.replaceAllMapped(muster, (m) {
      final wert = werte[m[1]];
      if (wert == null) throw ArgumentError('$wo: Platzhalter {${m[1]}} ohne Wert');
      return '$wert';
    });

/// Der Probewert haengt am NEUEN Namen: vertauschte Platzhalter fielen auf.
String _probe(String neuerName) => '<${neuerName.toUpperCase()}:${neuerName.length}>';

Map<String, Object> _werteAlt() => {for (final e in _platzhalter.entries) e.key: _probe(e.value)};
Map<String, Object> _werteNeu() => {for (final neu in _platzhalter.values) neu: _probe(neu)};

Map<String, dynamic> _abschnitt(Map<String, dynamic> datei, String name) =>
    (datei[name] as Map).cast<String, dynamic>();

String _neuerAbschnitt(String alt) => ((_strukturKasse['file'] as Map)[alt] as String);

void main() {
  test('die eingefrorenen 0.x-Dateien sind die aus 0.31.0', () {
    // Aus dem Registry-Tarball @kreiseck/kasseneck-api@0.31.0 (npm pack),
    // byteweise -- bis auf rechnung-texte.json: dort stehen seit npm 1.2.1 fuenf
    // Texte je Sprache mit Halbgeviertstrich statt Geviertstrich (Typografie),
    // wie im neuen Katalog; der Hash ist der des nachgezogenen Standes, sonst
    // liefe der Zeichenvergleich alt/neu auseinander. NICHT aus npm test/fixtures/vor-1.0/ auffrischen: dort sind
    // die Storno-Zahlungscodes schon englisch, das wurde nie ausgeliefert.
    String sha(String pfad) => sha256.convert(File(pfad).readAsBytesSync()).toString();
    expect(sha('test/fixtures/vor-1.0/kasse-texte.json'),
        '9e14e8488be5803668fad94238bb1478615cf844388c7d4ef75bca0ae23d1b93');
    expect(sha('test/fixtures/vor-1.0/rechnung-texte.json'),
        'd592073a227435078114a5b9bc20ea3fcd1b7ef211c0deb3fa0ccf4f0bba38bf');
    expect(_altKasse['version'], '0.31.0');
    expect(_altRechnung['version'], '0.31.0');
    expect(_neuKasse['version'], startsWith('1.'));
  });

  group('Kassentexte', () {
    for (final alt in ['meldungen', 'beschriftungen']) {
      final neu = _neuerAbschnitt(alt);

      test('$alt -> $neu: jeder alte Schluessel genau einmal, keiner zu viel', () {
        final altKatalog = _abschnitt(_altKasse, alt);
        final zuordnung = (_texteKasse[neu] as Map).cast<String, String>();
        expect(zuordnung.keys.toSet(), altKatalog.keys.toSet());
        expect(zuordnung.values.toSet(), hasLength(zuordnung.length), reason: 'neue Schluessel eindeutig');
        final neuKatalog = _abschnitt(_neuKasse, neu).keys.toSet();
        expect(zuordnung.values.toSet(), neuKatalog.difference(_nach10In(neu)));
        // Was nach 1.0 dazukam, steht wirklich im Katalog und traegt keinen alten Namen.
        expect(neuKatalog, containsAll(_nach10In(neu)));
        expect(zuordnung.values.toSet().intersection(_nach10In(neu)), isEmpty);
        for (final k in zuordnung.values) {
          expect(k, matches(RegExp(r'^[a-z0-9_]+(\.[a-z0-9_]+)+$')), reason: k);
        }
      });

      test('$alt -> $neu: jeder Text alt und neu gefuellt Zeichen fuer Zeichen gleich', () {
        final altKatalog = _abschnitt(_altKasse, alt);
        final neuKatalog = _abschnitt(_neuKasse, neu);
        final zuordnung = (_texteKasse[neu] as Map).cast<String, String>();
        var mitPlatzhalter = 0;
        for (final e in zuordnung.entries) {
          final a = (altKatalog[e.key] as Map).cast<String, dynamic>();
          final n = (neuKatalog[e.value] as Map).cast<String, dynamic>();
          final altPlatz = ((a['platzhalter'] as List?) ?? const []).cast<String>();
          final neuPlatz = ((n['placeholders'] as List?) ?? const []).cast<String>();
          expect(neuPlatz, [for (final p in altPlatz) _platzhalter[p]], reason: '${e.value} placeholders');
          expect(n['only'], a['nur'], reason: '${e.value} only');
          final gefuelltAlt = _fuelle(e.key, a['text'] as String, _kassenMuster, _werteAlt());
          final gefuelltNeu = _fuelle(e.value, n['text'] as String, _kassenMuster, _werteNeu());
          expect(gefuelltNeu, gefuelltAlt, reason: e.value);
          if (altPlatz.isNotEmpty) mitPlatzhalter++;
        }
        // Untergrenzen nach dem Stand 0.31.0 (Meldungen 30, Beschriftungen 15
        // mit Platzhalter): eine versehentlich leere Pruefung faellt auf.
        expect(mitPlatzhalter, greaterThanOrEqualTo(alt == 'meldungen' ? 25 : 12));
      });
    }

    test('Dateischluessel: die 0.x-Abschnitte umbenannt, die Verfeinerungen nach 1.0 eigens', () {
      final datei = (_strukturKasse['file'] as Map).cast<String, String>();
      final neu = _neuKasse.keys.toList();
      expect(neu.where((k) => !_nach10.fileKeys.contains(k)).toList(), [for (final k in _altKasse.keys) datei[k]]);
      expect(neu.where(_nach10.fileKeys.contains).toList(), _nach10.fileKeys);
    });

    test('Belegmail-Fehler: Schluessel sind die /v3-Codes, Ziel der umbenannte Text', () {
      final alt = _abschnitt(_altKasse, 'belegMailFehler');
      final neu = _abschnitt(_neuKasse, 'receiptEmailErrors');
      final codes = (_strukturKasse['receiptEmailErrors'] as Map).cast<String, String>();
      final texte = (_texteKasse['messages'] as Map).cast<String, String>();
      // Nach 1.0 dazu: das noch nicht freigeschaltete Konto (npm 1.60.0).
      const nach10 = {
        'own_address_only': 'receipt.mail_own_address_only',
        'email_confirmation_required': 'receipt.mail_confirm_address',
        'trial_quota_reached': 'receipt.mail_trial_quota',
      };
      expect({for (final e in alt.entries) codes[e.key]: texte[e.value], ...nach10}, neu);
      // Genau die Versandcodes, die dieses Paket kennt.
      expect(neu.keys.toSet(), receiptEmailSendErrorCodes.toSet());
    });

    test('Storno-Zahlungsfehler: Schluessel sind die /v3-Codes, Ziel der umbenannte Text', () {
      final alt = _abschnitt(_altKasse, 'stornoZahlungFehler');
      final neu = _abschnitt(_neuKasse, 'cancellationPaymentErrors');
      final codes = (_strukturKasse['cancellationPaymentErrors'] as Map).cast<String, String>();
      final texte = (_texteKasse['messages'] as Map).cast<String, String>();
      expect({for (final e in alt.entries) codes[e.key]: texte[e.value]}, neu);
      for (final code in neu.keys) {
        expect([...cancellationErrorCodes, ...paymentErrorCodes], contains(code), reason: code);
      }
    });

    test('Fehlerregeln: dieselben Regeln, Arten und Verhalten umbenannt', () {
      final werte = ((_tabelle['values'] as Map)['pos-texts.json'] as Map).cast<String, dynamic>();
      final arten = (werte['errorRules[].kind'] as Map).cast<String, String>();
      final verhalten = (werte['errorRules[].behavior'] as Map).cast<String, String>();
      final texte = (_texteKasse['messages'] as Map).cast<String, String>();
      final alt = (_altKasse['fehlerregeln'] as List).cast<Map<String, dynamic>>();
      expect(_neuKasse['errorRules'], [
        for (final r in alt)
          {
            'kind': arten[r['art']],
            if (r.containsKey('verhalten')) 'behavior': verhalten[r['verhalten']],
            if (r.containsKey('schluessel')) 'key': texte[r['schluessel']],
          },
      ]);
    });
  });

  group('Rechnungstexte', () {
    test('Sprachen und Einheiten unveraendert', () {
      expect(_neuRechnung['languages'], _altRechnung['sprachen']);
      expect(_neuRechnung['units'], _altRechnung['einheiten']);
    });

    test('jeder alte Schluessel genau einmal, in jeder Sprache', () {
      expect(_texteRechnung.values.toSet(), hasLength(_texteRechnung.length));
      for (final sprache in (_altRechnung['sprachen'] as List).cast<String>()) {
        final alt = ((_altRechnung['texte'] as Map)[sprache] as Map).cast<String, dynamic>();
        final neu = ((_neuRechnung['texts'] as Map)[sprache] as Map).cast<String, dynamic>();
        expect(_texteRechnung.keys.toSet(), alt.keys.toSet(), reason: sprache);
        expect(_texteRechnung.values.toSet(), neu.keys.toSet().difference(_rechnungsTexteNach10), reason: sprache);
        expect(neu.keys.toSet(), containsAll(_rechnungsTexteNach10), reason: sprache);
        expect(_texteRechnung.values.toSet().intersection(_rechnungsTexteNach10), isEmpty, reason: sprache);
      }
      // Schreibweise wie npm: jeder Teil klein mit Unterstrich, nur
      // Laendercodes gross (`country.AT`).
      for (final k in _texteRechnung.values) {
        expect(k, matches(RegExp(r'^[a-z0-9_]+(\.([a-z0-9_]+|[A-Z]{2}))+$')), reason: k);
      }
    });

    test('jeder Text alt und neu gefuellt Zeichen fuer Zeichen gleich, de und en', () {
      var mitPlatzhalter = 0;
      for (final sprache in (_altRechnung['sprachen'] as List).cast<String>()) {
        final alt = ((_altRechnung['texte'] as Map)[sprache] as Map).cast<String, dynamic>();
        final neu = ((_neuRechnung['texts'] as Map)[sprache] as Map).cast<String, dynamic>();
        for (final e in _texteRechnung.entries) {
          final a = alt[e.key] as String;
          if (_gekuerztNach10.containsKey(e.value)) {
            final jetzt = neu[e.value] as String;
            expect(a.startsWith(jetzt) && jetzt.length < a.length, isTrue, reason: '$sprache ${e.value} ist nicht der gekuerzte alte Text');
            continue;
          }
          final gefuelltAlt = _fuelle(e.key, a, _rechnungsMuster, _werteAlt());
          final gefuelltNeu = _fuelle(e.value, neu[e.value] as String, _rechnungsMuster, _werteNeu());
          expect(gefuelltNeu, gefuelltAlt, reason: '$sprache ${e.value}');
          if (_rechnungsMuster.hasMatch(a)) mitPlatzhalter++;
        }
      }
      expect(mitPlatzhalter, greaterThan(10));
    });
  });

  group('Platzhalter', () {
    test('die Tabelle nennt genau diese 30 Namen', () {
      expect(_platzhalter, {
        'an': 'recipient', 'antwort': 'response', 'beleg': 'receipt', 'betrag': 'amount', 'betrieb': 'business',
        'code': 'code', 'datum': 'date', 'gegeben': 'tendered', 'gesamt': 'total', 'grund': 'reason',
        'kaeufer': 'buyer', 'kennung': 'reference', 'link': 'link', 'meldung': 'message', 'n': 'n', 'name': 'name',
        'netto': 'net', 'nummer': 'number', 'offen': 'open', 'ort': 'place', 'prozent': 'percent',
        'rueckgeld': 'change', 'satz': 'rate', 'sekunden': 'seconds', 'status': 'status', 'uid': 'vatId',
        'verkaeufer': 'seller', 'weg': 'channel', 'zeit': 'time', 'ziel': 'target',
      });
    });

    test('jeder alte Name kommt in den 0.31.0-Texten vor', () {
      final gefunden = <String>{};
      void sammle(String text, RegExp muster) => gefunden.addAll(muster.allMatches(text).map((m) => m[1]!));
      for (final abschnitt in ['meldungen', 'beschriftungen']) {
        for (final eintrag in _abschnitt(_altKasse, abschnitt).values) {
          sammle((eintrag as Map)['text'] as String, _kassenMuster);
        }
      }
      for (final texte in (_altRechnung['texte'] as Map).values) {
        for (final t in (texte as Map).values) {
          sammle(t as String, _rechnungsMuster);
        }
      }
      expect(gefunden, _platzhalter.keys.toSet());
    });

    test('eins zu eins, kein neuer Name ist ein alter', () {
      expect(_platzhalter.values.toSet(), hasLength(_platzhalter.length));
      final umbenannt = {for (final e in _platzhalter.entries) if (e.key != e.value) e.key};
      // 30 Namen, 25 umbenannt; code, link, n, name und status bleiben.
      expect(umbenannt, hasLength(25));
      expect(_platzhalter.values.toSet().intersection(umbenannt), isEmpty);
    });

    test('jeder Platzhalter der neuen Texte steht in der Tabelle, kein alter Name mehr', () {
      final umbenannt = {for (final e in _platzhalter.entries) if (e.key != e.value) e.key};
      final gefunden = <String>{};
      void sammle(String text, RegExp muster) => gefunden.addAll(muster.allMatches(text).map((m) => m[1]!));
      for (final abschnitt in ['messages', 'labels']) {
        for (final eintrag in _abschnitt(_neuKasse, abschnitt).values) {
          sammle((eintrag as Map)['text'] as String, _kassenMuster);
        }
      }
      for (final texte in (_neuRechnung['texts'] as Map).values) {
        for (final t in (texte as Map).values) {
          sammle(t as String, _rechnungsMuster);
        }
      }
      // Neu nach 1.0 sind `{cents}` (split.remaining_with_rounding), `{chars}`
      // (codetable.missing) und seit 1.8.0 `{quantity}`, `{count}`,
      // `{counted}` (stocktake.*); sie haben keinen alten Namen.
      expect(gefunden, {..._platzhalter.values, ..._nach10.placeholders}, reason: 'jeder neue Name kommt in den 1.0-Texten vor');
      expect(_platzhalter.keys.toSet().intersection(_nach10.placeholders), isEmpty);
      for (final abschnitt in ['messages', 'labels']) {
        for (final e in _abschnitt(_neuKasse, abschnitt).entries) {
          final namen = _kassenMuster.allMatches((e.value as Map)['text'] as String).map((m) => m[1]!).toSet();
          if (namen.intersection(_nach10.placeholders).isNotEmpty) expect(_nach10In(abschnitt), contains(e.key));
        }
      }
      expect(gefunden.intersection(umbenannt), isEmpty);
    });

    test('wer die alten Namen uebergibt, bekommt einen Fehler', () {
      // Nur die alten Namen als Werte: jeder neue Text mit einem umbenannten
      // Platzhalter muss werfen, keiner darf halb gefuellt durchgehen.
      final nurAlt = {for (final e in _platzhalter.entries) if (e.key != e.value) e.key: 'x'};
      final neueNamen = {for (final e in _platzhalter.entries) if (e.key != e.value) e.value};
      var geworfen = 0;
      void pruefe(String wo, String text, RegExp muster) {
        final namen = muster.allMatches(text).map((m) => m[1]!).toSet();
        if (namen.intersection(neueNamen).isEmpty) return;
        expect(() => _fuelle(wo, text, muster, nurAlt), throwsArgumentError, reason: wo);
        geworfen++;
      }

      for (final abschnitt in ['messages', 'labels']) {
        for (final e in _abschnitt(_neuKasse, abschnitt).entries) {
          pruefe(e.key, (e.value as Map)['text'] as String, _kassenMuster);
        }
      }
      for (final e in ((_neuRechnung['texts'] as Map)['de'] as Map).entries) {
        pruefe('${e.key}', e.value as String, _rechnungsMuster);
      }
      expect(geworfen, greaterThan(20));
      expect(
        () => _fuelle('item.amount', 'Betrag {amount}', _kassenMuster, {'betrag': '1,00'}),
        throwsA(isA<ArgumentError>().having((e) => '${e.message}', 'Meldung', contains('{amount} ohne Wert'))),
      );
    });
  });
}
