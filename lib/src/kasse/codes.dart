/// Fehler der Kassen-Aufrufe um den Verkauf herum (Einstellungen, Logo,
/// Artikel, Drucker, Trinkgeld-Empfänger, Kunden, Lager, Inventur zaehlen,
/// Kartenleser) auswerten:
/// am `code`, nie am Text.
/// Zwilling von `pos/errors.ts` im JS-Paket. Belege, Storno und Belegmail
/// haben eigene Listen (`receiptErrorCodes` …), die Anmeldung
/// [registerErrorCodes].
library;

import '../register/codes.dart';
import '../register/fehler.dart';

export '../register/codes.dart' show FieldError;

/// Gleich `pos.posErrorCodes` im Vertrag (`surface.json`): Fehlerfälle der
/// Endpunkte (seit 10.7 auch die fuenf der Inventur, seit 11.1 die sechs der Schicht) und ihre
/// Handler-Codes,
/// dazu Anmelde- und Randcodes (ohne den Partner-Zugang) und der Paketcode
/// `route_missing`. `validation` trägt
/// `details.errors[]` mit dem äußeren Feldpfad ([posFieldErrors]).
const List<String> posErrorCodes = [
  'account_not_found',
  'action_confirmation_required',
  'admin_required',
  'after_count_not_permitted',
  'api_not_approved',
  'app_check_invalid',
  'app_check_missing',
  'article_not_found',
  'article_not_in_scope',
  'article_not_tracked',
  // Kartenleser SumUp Solo (npm 1.43.0).
  'card_account_connect_unavailable',
  'card_account_expired',
  'card_account_not_connected',
  'card_payment_amount_invalid',
  'card_payment_not_found',
  'card_payment_reference_conflict',
  'card_provider_unavailable',
  'card_reader_busy',
  'card_reader_choice_needed',
  'card_reader_code_invalid',
  'card_reader_not_found',
  'card_reader_not_waiting',
  'card_refund_amount_invalid',
  'card_refund_not_enabled',
  'card_refund_not_possible',
  'card_sdk_token_limit',
  'card_sdk_token_unavailable',
  'cash_movement_exceeds_balance',
  'cashregister_not_assigned',
  'cashregister_not_found',
  'cashregister_token_invalid',
  'cashregister_token_missing',
  'code_taken',
  'comment_required',
  'count_already_booked',
  'count_already_voided',
  'count_not_found',
  'customer_not_found',
  'customers_disabled',
  'deposit_follows_item',
  'deposit_not_enabled',
  'deposit_return_not_offered',
  'deposit_set_by_server',
  'deposit_type_in_use',
  'deposit_type_not_found',
  'deposit_type_not_issued',
  'device_not_found',
  'dialect_mismatch',
  'drawer_inactive',
  'drawer_not_found',
  'filler_role_required',
  'idempotency_conflict',
  'idempotency_key_required',
  'inbound_delivery_closed',
  'inbound_delivery_closing',
  'inbound_delivery_not_found',
  'internal_translation_error',
  'invalid_amount',
  'invalid_code',
  'invalid_cursor',
  'invalid_denominations',
  'invalid_deposit',
  'invalid_deposit_quantity',
  'invalid_discount_preset',
  'invalid_item_kind',
  'invalid_movement_type',
  'invalid_quantity',
  'invalid_serial',
  'invoice_missing',
  'live_not_enabled',
  'location_inactive',
  'location_not_found',
  'logo_invalid',
  'logo_invalid_type',
  'logo_too_large',
  'method_not_allowed',
  'mfa_required',
  'module_inactive',
  // „Mein Trinkgeld“ nur fuer eine persoenliche Anmeldung (getMyTipBalance, 1.37.0).
  'not_a_person_login',
  'not_found',
  'not_permitted',
  'note_not_found',
  'note_required',
  'parked_cart_done',
  'parked_cart_in_use',
  'parked_cart_not_found',
  'parked_carts_disabled',
  'parked_carts_limit',
  'password_change_required',
  'platform_order_already_decided',
  'platform_order_expired',
  'platform_order_not_found',
  'platform_step_not_allowed',
  'platform_time_invalid',
  'platform_unavailable',
  'position_not_found',
  'print_job_not_found',
  'print_layout_failed',
  'printer_not_found',
  'recount_exhausted',
  'register_user_no_business',
  'register_user_not_allowed',
  'register_user_not_found',
  'response_translation_failed',
  'second_factor_required',
  'serial_already_counted',
  'serial_articles_not_supported',
  'serial_not_allowed',
  'serial_required',
  'server_error',
  'session_expired',
  'session_other_cashregister',
  'shift_already_open',
  'shift_closed',
  'shift_mode_off',
  'shift_not_open',
  'stocktake_closed',
  'stocktake_closing',
  'stocktake_not_found',
  'stocktake_not_open',
  'sumup_merchant_already_bound',
  'terms_acceptance_required',
  'tip_payout_exceeds_claim',
  'too_many_card_readers',
  'too_many_codes',
  'too_many_counts',
  'too_many_deposit_types',
  'transfer_same_drawer',
  'unauthorized',
  'user_disabled',
  'user_verification_failed',
  'validation',
  'vat_lookup_limit',
  'route_missing',
];

bool isPosErrorCode(Object? value) => value is String && posErrorCodes.contains(value);

/// Der Code eines geworfenen Fehlers, wenn er in [posErrorCodes] steht; sonst `null`.
String? posErrorCode(Object? error) =>
    error is KasseneckApiError && isPosErrorCode(error.code) ? error.code : null;

/// Kurzform für `catch (e) { if (isPosError(e, 'logo_too_large')) … }`.
bool isPosError(Object? error, [String? code]) {
  final gefunden = posErrorCode(error);
  return gefunden != null && (code == null || gefunden == code);
}

/// Die Feldfehler einer `validation`-Antwort (`business.vatRates`,
/// `device.shortcuts.cash`); leer, wenn es keine sind.
List<FieldError> posFieldErrors(Object? error) => fieldErrors(error);
