## 13.3.0 (2027-01-02)

VAT of other countries on a receipt (backend spec 2026-12-31-ust-ausland-nachbarlaender, twin of npm 1.66.0). Reason: a ride across the border is taxed in each country for the distance driven there, so one receipt can carry 10 % from Austria and 10 % from Italy. Every calculation that grouped by rate alone would have mixed the two. Additive: a receipt without `vatCountry` is sent, read, calculated and printed exactly as before. The server still has this switched off and answers `vat_country_not_supported`.

- **`KasseneckItem.passengerTransport`** with `vatCountry`, `vatRate` and `vatExemption`; the fields are also on `KasseneckItem` itself. `VatRate` stays the list of Austrian rates, so a `switch` over it keeps compiling: the rate of another country is `foreignVatRate`, and `appliedVatRate` is the rate that applies. An item read from a receipt then has `vat: VatRate.vat0`, the field it is signed in.
- **`KasseneckReceipt.foreignTax`** (`ForeignTax`: `country`, `method`, `number`): an item is foreign (`isForeignTax`) only when this list names its country. A method this version does not know is read as `unknown`, so the item never turns Austrian. `KasseneckItem.fromJson` on its own reads an item as Austrian; pass it `foreignTax` from the receipt.
- **Calculations per country, rate and exemption:** `receiptDueCents`, `receiptDueBreakdown`, `distributeDiscount`, `proratedDiscountCents`, `cancellationRefund`, `refundableAmountsCents`. The owner's tip follows the ride into its country. `vatTotalCentsOfItems` counts Austrian VAT only. `voucherRedeemMaxCents`: single-purpose and service vouchers never cover a foreign item. Checked against the cases calculated with the server code (`foreign-tax-generated.json`).
- **Printed and shown without the layout of the server:** VAT table per country ("DE 19%", "AT 10%") and the notices (`foreignTaxNotices`). Tips for employees show "0%" without a country, they are no revenue anywhere. Receipts without foreign VAT are unchanged.
- **`KasseneckReceipt.notices`** (`ReceiptNotice`, `receiptNoticeCodes`), **`ReceiptDaySummary.foreignRevenue`** and `ReceiptListEntry.foreignTax` in `listReceipts`.
- **`receiptErrorCodes`:** `foreign_vat_customer_liable`, `foreign_vat_kind_not_supported`, `vat_country_not_registered`, `vat_country_not_supported`, `vat_exemption_not_available`, `vat_exemption_unknown`, `vat_rate_date_not_covered`, `vat_rate_not_in_country`.
- **`createStripeLink`** rejects foreign items before sending: the server knows no country there and would use the Austrian rate of the same height.
- **Parked carts:** `ParkedCartItem` keeps `isPassengerTransport`, `vatCountry` and `vatExemption`. `migrateStoredReceiptJson` reads the stored form of all of this.

## 13.2.0 (2027-01-01)

Rides from a platform (backend spec 2027-01-01-fahrtplattformen, twin of npm 1.65.0). Reason: the payment methods `uberCash`, `boltCard` and so on mix two things, where the ride came from and how it was paid. Cash from a platform ride was therefore missing in the drawer, and every new platform would have needed three more payment methods. Now the platform stands beside the payment. Additive: a call without `platform` sends the same body as before.

- **`sellReceipt` / `sellReceiptWithVouchers` with `platform`:** `uber`, `bolt` or `freenow` (`ridePlatforms`), paid as usual with `payments` in cash or by card. The package rejects an empty text only; which values and payment methods are allowed is decided by the server.
- **`KasseneckReceipt.platform`:** the platform of the ride, on a cancellation that of the original. Any text is read, so a platform added later does not break an older version. Not printed on the receipt and not signed.
- **The old payment methods** `uberApp`, `uberCash`, `uberCard`, `boltApp`, `boltCash`, `boltCard` stay valid, for reading and for selling. They cannot be combined with `platform`.
- **Error codes:** `invalid_platform`, `platform_not_allowed`, `platform_payment_method_conflict` in `receiptErrorCodes`; `foreign_vat_customer_liable`, `vat_exemption_not_available` in `invoiceErrorCodes`; the notices `einvoice_skipped`, `customs_single_trip_taxation` in `invoiceNoticeCodes`.

## 13.1.1 (2027-01-01)

Monthly and annual receipts name the period they close (twin of npm 1.64.1). Reason: the server closes a month shortly after midnight on the 1st, and the line under the title took month and year from that timestamp. The annual receipt for 2026 therefore said "Nullbeleg 2027", every monthly receipt the month after. Only this printed line was wrong; signature, data record and the check at FinanzOnline are not affected. A reprint of an existing receipt shows the right period.

- **Monthly receipt:** "Nullbeleg 11/2026" for a receipt of 1 December 2026. Up to the 24th the receipt belongs to the month before, from the 25th on to its own month.
- **Annual receipt:** "Nullbeleg 2026" and below it "zugleich Monatsbeleg 12/2026". Issued in January it belongs to the year before, otherwise to its own year. "Prüfung mit BMF-App" is gone: Kasseneck sends the receipt to FinanzOnline, which checks it.
- **Replacement annual receipt:** "Nullbeleg 2026 (Ersatzbeleg)".

## 13.1.0 (2026-12-31)

The register names the right place for a payment on an invoice (twin of npm 1.64.0). Reason: such a receipt is never cancelled at the register, and the sentence shown there always pointed to the customer area. An invoice from other software (`external`, since 13.0.0) does not exist there, so nobody could follow it. Additive: every existing call, result and text behaves as before.

- **`invoicePaymentCancelNotice(receipt)`** (`pos.dart`): the message key a register shows instead of the cancel button, `null` for every other receipt and for the cancellation receipt itself. An invoice from other software only when every line has an external reference, the same rule as on the server. Hide the button with it before a card is refunded: the server rejects such a cancellation only afterwards.
- **Sentence** `cancellation.external_invoice_payment_not_cancellable`. The error code and its sentence stay as they are.

## 13.0.0 (2026-12-31)

Payment on an invoice from other software (backend spec 2026-12-31-zahlung-fremde-rechnung, twin of npm 1.63.0). Reason: a workshop or hotel issues its invoices in its own program and takes the money in cash or by card at the cash register. That needs a signed receipt but is no second revenue; so far the only way was a 0 % line of your own, which the reports count as revenue.

### Breaking

- **`InvoicePaymentRef.invoiceId` and `paymentId` are now `String?`**: `null` on an invoice from other software (`external`), set on every other one as before. Code that passes them on needs a null check; nothing else changes.

### New

- **`sellReceipt(invoicePayments: ...)`** with `ExternalInvoicePayment` (`invoiceNumber`, `amountCents`, `partial`, `taxNote`) instead of `items`. The server writes the lines. Only through `https://api.kasseneck.at/v3`, not on the register route. The entries are checked by the rules of the server before anything goes out.
- **`InvoicePaymentRef.external`**. Versions before 13.0.0 read such a receipt without the reference: number and amount are printed, the line "inkl. USt" is missing in a reprint without server layout.
- **Error codes:** `refund_as_voucher_invoice_payment` in `cancellationErrorCodes`, `too_many_clarifications` in the inventory codes.

## 12.7.0 (2026-12-30)

Taxi app: management on the chef phone and sign-in as owner with the Kasseneck account (backend spec 2026-12-29-taxi-chef-verwaltung). Reason: until now the owner had to manage drivers, PINs and phones in the customer area; the taxi app now does it on the owner's own phone. These calls exist only in the Dart package; the npm package has no twin for them. Additive: every existing call, result and text behaves as before.

### Taxi app

- **`TaxiManagerClient`** (register path `/api/v3`, with the session of the signed-in driver): `drivers`, `saveDriver`, `deleteDriver`, `resetDriverPin`, `createDeviceCode`, `devices`, `removeDevice`, `requestCars`, `checkOwnerPin` (rejects only an empty or non-digit PIN before sending, like the sign-in calls; the length is the server's call). Result types `TaxiManagedDriver`, `TaxiSavedDriver`, `TaxiDeviceCode`, `TaxiDeviceList`, `TaxiManagedDevice`, `TaxiDriverName`, `TaxiCarsRequest`. `expiresAt` and `requestedAt` are `DateTime` in UTC; a `pin` of `null` means "not visible", never an empty PIN.
- **`TaxiAccountClient`**: the owner signs in with the Kasseneck account, not on `/v3` but on the customer area (`kAccountBaseUrl`, `mein.kasseneck.at/api`), with the Firebase ID token of the account as bearer (the app fetches it; the package knows no Firebase). Calls `registers`, `status`, `setOwner`, `createCode` (the phone is then paired the usual way). Result types `TaxiAccountRegister`, `TaxiAccountStatus`, `TaxiAccountOwner`.
- **Second factor:** an account with the Kasseneck app as second factor answers the four taxi calls (`registers`, `status`, `setOwner`, `createCode`) with `second_factor_required`. Then `TaxiAccountClient.startLoginApproval` and `pollLoginApproval` (with `TaxiAccountClient.newApprovalSecret`, `TaxiApprovalSecret`, `TaxiLoginApproval`, `TaxiApprovalState`, `TaxiApprovalStatus`) run the confirmation; `TaxiApprovalSecret.fromBytes` builds the secret from 32 given bytes (for tests and own random sources); the custom token that comes back is exchanged by the app, not by the package. Polling is the app's job, never done here.
- **`TaxiContext`:** new `canManage` (this phone may show the management; `false` with an older server), `driverCount` (only on the chef phone, else `null`), `bookedCars` (`0` with an older server) and `requestedCars` (`null` without an open request).
- **Error codes:** `driver_not_found`, `last_manager`, `own_device`, `owner_stays` in `taxiErrorCodes`; the new list `taxiAccountErrorCodes` holds the codes the account calls can reach: the German codes of the customer area (`taxi_aus`, `kasse_unbekannt`, `inhaber_andere_kasse`, `pin_vergeben` and others) and the English ones of `startLoginApproval` (`device_not_found`, `too_many_requests`, `validation`). Unknown codes stay readable via `KasseneckApiError.code`.
- **Unknown outcome:** `saveTaxiDriver`, `resetTaxiDriverPin`, `createTaxiDeviceCode`, `removeTaxiDevice`, `deleteTaxiDriver`, `requestTaxiCars`, `setMyTaxiOwner`, `createMyTaxiCode` and `startAppFreigabe` change something and are in `unknownOutcomeCalls`: after a network error the outcome is unknown. Where there is something to read, read first (drivers from `devices`, `status`) and never send blindly again; `createTaxiDeviceCode`, `createMyTaxiCode` and `startAppFreigabe` have nothing to read, so fetch a new code or start a new approval instead (a lost code stays valid until it expires, single use, but nobody has seen it; a started approval expires by itself). `saveTaxiDriver` without `id` may have created the driver: check `devices().drivers`, which writes nothing to the log; `drivers()` writes "PINs viewed" on every call, so use it only when the generated PIN is needed. The reading calls (`listTaxiDrivers`, `listTaxiDevices`, `checkTaxiOwnerPin`, `listMyTaxiRegisters`, `getMyTaxiStatus`, `pollAppFreigabe`) are `rejected` on a network error.
- **Security:** the server allows management only on the chef phone and answers `manager_only` elsewhere; the package checks only the form. `drivers` writes "PINs viewed" to the cash register log on the server with every call, so the package never calls it on its own, neither to preload nor to repeat. PIN, code, ID token, approval secret and custom token never appear in `toString`, in the message of an exception or in the `details` the package builds; what the server sends passes through unchanged.

## 12.6.0 (2026-12-29)

Orders from delivery platforms (backend spec 2026-12-15-lieferplattformen, twin of npm 1.62.0). Reason: a kitchen that sells on Lieferando, Wolt, Uber Eats or foodora works through one tablet per platform; the register app now takes these orders in one list. Additive: every existing call, result and text behaves as before.

- **`RegisterReceiptClient.listPlatformOrders`, `getPlatformOrder`, `decidePlatformOrder`, `advancePlatformOrder`, `claimPlatformOrderSlip`**: only on the register path `/api/v3`, only with the module (otherwise `module_inactive`). Read, accept or reject, report the next step, fetch the kitchen slip exactly once. An amount the platform does not state is `null`, never 0.
- **`platformOrderNextSteps`**: only the step that comes next, so a register shows one button instead of three.
- **`platformOrderGroups`, `platformOrderClock`, `platformOrderTimeProposal`, `platformOrderTimes`**: order, clock and times of the list, the same as in the browser register, checked against the shared cases.
- **`RegisterClient.countPlatformOrdersForDevice`**: how many orders wait, for a register nobody is signed in to. Number and time only.
- **Unknown outcome:** `server_error` counts as unknown for the three calls that change something, because it can come after saving. Send again with the same `idempotencyKey`.
- **`kitchenSlipLayout(slip)`**: the kitchen slip as line model, notes bold and never shortened, no price, no address. New optional `LayoutTextLine.large` (double size); no receipt uses it, printed receipts are unchanged.
- **Labels and sentences** `orders.*`, `settings.order_sound`.

## 12.5.0 (2026-12-24)

Park a cart: put a sale aside, serve the next customer and continue later, on any device of the same cash register (backend spec 2026-12-24-warenkorb-parken, twin of npm 1.60.0). Additive: every existing call, result and text behaves as before.

- **`RegisterReceiptClient.listParkedCarts`, `parkCart`, `fetchParkedCart`, `completeParkedCart`, `discardParkedCart`**: only on the register path `/api/v3`. A parked cart is not a receipt: it has no number and no signature. `fetchParkedCart(park:)` swaps the current cart in one step; `takeOver: true` takes a cart that is open on another device, only after asking (`parkedCartHolder(error)` says who has it).
- **Unknown outcome:** `server_error` counts as unknown for the four calls that change something, because it can come after saving. Sending the same request again is safe.
- **Setting `parkCarts`** (`posParkCartsEnabled`): off by default. Only parking a new cart needs it, so nothing gets stuck after switching it off.
- **`parkedCartTotalCents`, `parkedCartItemCount`**: the figures the server shows, checked against the shared cases.
- **`ParkedCartContent.fromStored`**: reads a cart the app stored itself (`toJson`), `null` if it cannot be read.
- **Receipt mail from the test environment:** `own_address_only`, `email_confirmation_required` and `trial_quota_reached` in `receiptEmailSendErrorCodes`, each with its sentence. Before, the register only said that sending failed.
- **`StockLossPreviewLine.taxable` without the `costs` permission is `null`:** the server no longer says whether tax applies, because that would hint at the purchase price. `toJson()` keeps `vatRateBp` in that case.

## 12.4.0 (2026-12-22)

Two parts: the taxi app sign-in (additive) and a smaller receipt QR (changes printed output).

### Taxi app

Sign out, change the PIN, sign in without confirming (backend spec 2026-12-18-taxi-anmeldung-design, addendum 2026-12-20). Additive: every existing call, result and text behaves as before.

- **`TaxiSessionClient.close()`**: signs the driver out on this device. The device stays paired and keeps its car; the next sign-in needs a PIN.
- **`TaxiSessionClient.changePin(current:, next:)`**: the signed-in driver changes their own PIN and stays signed in. A PIN that is already taken answers `pin_not_available` (new in `taxiErrorCodes`), without saying whose it is, and counts as an attempt.
- **`TaxiDuty.pinLength`** and **`taxiPinLength(error)`**: how many digits the PIN of every driver of this cash register has, so the app can sign in after the last digit. `null` when they differ, may contain letters, or the server is older; then the driver confirms as before. On `validation` from `changePin`, `taxiPinLength(error)` is the number of digits the new PIN needs.
- **`TaxiDeviceClient.openSession(withoutDriver: true)`** and **`TaxiDriver.anonymous`**: a driver who forgot the PIN can still issue receipts, even while the PIN is locked. The paired device is signed in, not a person. It cancels only receipts it issued itself without a driver (server since 2026-12-22); reports and the receipts of the drivers are not available.
- **`TaxiDuty.platesInUse`**: plates currently driven on other devices, for a hint when choosing a car. Empty with an older server.
- **`TaxiSessionClient.reportDuty(vehicleId:, vehicleName:)`**: tells two cars with the same plate apart (Austrian interchangeable plates). Stored with the receipt and shown in the monthly report; the printed receipt still carries only the plate. An older server ignores both.

### Smaller receipt QR

Owner's decision 2026-12-21; twin of npm 1.59.0. Reason: karteck has printed its receipt QR on 58 mm with 4 dots per module since October 2026 and it scans well; a larger code brings nothing on a receipt. The BMF specification sets no size, only that the code must still read under real conditions (Detailfragen RKSV, 4.2).

- **`QrModuleSize.auto`:** caps at 4 dots per module instead of 6, the same as `small`, on 58 and 80 mm. A receipt QR with 57 modules is about 33 mm wide with its quiet zone, before about 41 mm on 58 mm and 49 mm on 80 mm. Every print path that takes its width from this cap follows: native command, image, myPOS, ePOS and the sheet.
- **Back to the old size:** `QrModuleSize.medium` prints byte for byte what the default printed before; `large` stays 8.
- **Contract 1.59.0:** all goldens with a QR are drawn anew; only the module size of the QR command, the QR image and the QR width on the sheet change.

## 12.3.1 (2026-12-20)

Discount voucher on the receipt as signed; twin of npm 1.58.1 (backend spec 2026-12-20-rabattgutschein-verteilung). Reason: the server takes staff tips, deposits and invoice payments out before it applies a discount voucher (`promo`) and caps it at what is left; paper and screen calculated with the whole total. The tax table differed from the QR code, and a voucher above the value of the goods showed a wrong, sometimes negative total. What was signed was always right.

- **Paper, `KeckReceiptWidget`, `subSumCents`, `sumCents`:** a discount voucher reduces goods, services and the tip of the owner, never a staff tip, a deposit or an invoice payment, and never more than that sum. 40.00 plus 5.00 staff tip with 4.00 off: 36.00 at 20 % and 5.00 at 0 % (was 36.44 and 4.56).
- **Voucher line:** shows what the voucher really takes off. 40.00 of goods with a voucher of 45.00 shows -40.00. `totalPromoVoucherValueCents` stays the face value.
- **Remaining cent:** goes to the largest VAT rate only until that rate is zero, then to the next largest; `receiptDueBreakdown` follows the same rule, as the server does. The amount due never changes.
- **Contract 1.58.1:** four new golden receipts with a discount voucher; all others unchanged.

## 12.3.0 (2026-12-20)

Cancellations: refund of a free amount, discount in proportion, cancellations written on paper; twin of npm 1.57.0 and 1.58.0 (backend specs 2026-12-19-storno-teilbetrag, 2026-12-20-storno-rabatt and the addendum in 2026-10-30-nacherfassung-handbeleg). Reason: only whole quantities could be refunded; a partial cancellation left the whole discount on the rest, so one of three items gave back its full price; and a cancellation handwritten during an outage could not be recorded. Additive: every existing call, result, golden and text behaves as before. The new parameters are on both `cancelReceipt` methods (`KasseneckApi`, `RegisterReceiptClient`).

- **`itemAmountsCents: {index: cents}`:** refunds an amount of a line instead of a quantity. Quantities in `items` may go next to it, never on the same line. Needs `idempotencyKey`, because unlike a quantity a repeated amount would go through twice. Amounts below 1, an empty map, a line named twice and a missing key throw `KasseneckValidationError` before anything is sent.
- **`prorateDiscount: true`:** the server takes back the share of the discount lines that belongs to the cancelled goods. 3 x 10.00 with 6.00 off: one item returns 8.00. Without it exactly what `items` names goes back; the server refuses (`cancellation_refund_exceeds_payment`) when that would be more than was paid.
- **`proratedDiscountCents(receipt, items:, itemAmountsCents:)`** (`pos.dart`): the same share, per line in cents, for a register that shows the amount and refunds a card before the cancellation receipt exists. Shared cases with npm and the backend. Throws when a line was not read exactly (`lossyRead`) instead of guessing.
- **`cancellationRefund(receipt, items:, itemAmountsCents:)`** (`pos.dart`): what the cancellation pays back with `prorateDiscount: true`, per line and in total, also after refunds by amount. Vouchers are not included.
- **`refundableAmountsCents(receipt)`** (`pos.dart`): per line, the highest amount `itemAmountsCents` can still refund; the same numbers as `remainingCents`, before the first call.
- **`manualReceipt`:** the paper of the cancellation, with its own number, one at a time.
- **Result:** `CancelReceiptResult.remainingCents`, only when an amount has been refunded on the original.
- **Error codes:** `cancellationErrorCodes` adds `invalid_refund_amount`, `amount_exceeds_remaining`, `amount_not_allowed`.
- **Reading:** `KasseneckItem.partialRefundOf` names the original line on the cancellation receipt; `remainingQuantities` returns 0 for a line, and for every line of a VAT rate, whose value has been refunded completely by amounts; `migrateStoredReceiptJson` reads the stored names; `ReceiptCancelledItem.amountCents` on the webhook `receipt.cancelled`.
- **Half cents in the amount due:** `receiptDueCents` rounds each VAT rate once and away from zero, as the server does since 2026-12-20 (backend spec 2026-12-20-beleg-rundung), so a full cancellation gives back exactly what was sold. Only fractional quantities can land on half a cent; whole quantities give the same cent as before.
- **Contract 1.58.0:** the text catalog gains the words for a refund by amount, for the share of a discount and for a cancellation written on paper (`cancellation.scope_amount`, `cancellation.discount_share`, `cancellation.paper_*`, `manual_receipt.*`), code-table layout record from 1.58.0 (lines unchanged).

## 12.2.0 (2026-12-20)

Sign-in of the taxi app (backend spec 2026-12-18-taxi-anmeldung-design, stage 2). Reason: the taxi app signed in with one e-mail account per driver and device; from now on a device is paired once with a code, and drivers change with their PIN on the same cash register. Additive: every existing call, result, golden and text behaves as before.

- **`package:kasseneck_api/taxi.dart`** (new): `TaxiDeviceClient` with the device secret (`checkPin`, `openSession`, `unpair`) and `TaxiSessionClient` with the driver's session (`activate`, `context`, `reportDuty`). Results `TaxiDriver`, `TaxiSession`, `TaxiContext`, `TaxiDuty`; codes in `taxiErrorCodes`. `openSession` only prepares: the previous driver stays signed in until `activate`. None of the calls books anything, so none is in `unknownOutcomeCalls`. PIN and device secret never appear in an error or in `toString`.
- **`pairRegisterDevice(deviceKind: 'taxi')`**: `PairedRegisterDevice.deviceKind` and `.driverName` (the driver the code was issued for; `null` for a code without a driver). Without `deviceKind` the request is byte-identical to before.
- **`KasseneckApi.session(idToken:, sessionId:, cashregisterId:)`**: the same client with the session of a driver instead of API key and cashregister token. Token and session are fetched for every call. Allowed are the calls the server opens for a taxi session (sale, cancellation, zero receipt, single receipt, receipt lists, e-mail, monthly report, first receipt date); every other call throws `KasseneckValidationError` (`kind: request`) before anything is sent.
- **`KasseneckReceipt.operator`**: who issued the receipt (`ReceiptOperator`, id and name), as frozen by the server; `null` on receipts issued with the API key of the business. Not part of the signature.

## 12.0.0 (2026-12-19)

Bluetooth library pinned to `flutter_blue_plus` 1.36.8 (BSD-3-Clause, like all of its platform packages), and its types removed from the public interface. Printing does not change: same bytes, same channel choice, same packet size and pauses.

- **Dependency:** `flutter_blue_plus: 1.36.8`, pinned exactly. `test/bluetooth_fassung_test.dart` keeps it there, including the platform packages in the lock file.
- **Breaking:** an app that uses `flutter_blue_plus` 2.x itself cannot resolve together with this version. Either pin 1.36.8 as well and drop the `license:` argument of `connect()`, or stay on 11.x.
- **Breaking:** `KasseneckApi.devicePrinter`, `KeckPrinterService.devicePrinter` and `writeToBluetoothDevice` are gone. They carried types of the Bluetooth library in the public interface. Use `initBluetoothPrinter(printerAddress: ...)` with `printReceiptBluetooth` or `KeckPrinterService.printBytesBluetooth`, or `KeckPrinter.bluetooth`; all of them take the address as a string.
- Apps that only print through the package need no change.

## 11.47.0 (2026-12-17)

Brand mark on 80 mm as large as on 58 mm, twin of npm 1.56.0 (backend spec 2026-12-17-marke-80mm-nachtrag). Reason: the brand mark at the end of the receipt took 61 % of the print width (352 × 51 dots on 80 mm, 234 × 34 on 58 mm), while the text has the same dot size on both papers (font A, 12 × 24). Measured against the text, the mark on 80 mm was one and a half times as large as on 58 mm and looked too big. It now has the same 234 × 34 dots on both papers.

- **Raster:** `brandMarkRasters[KeckPaperSize.mm80]` carries the same width, height and bits as `mm58`, copied from the contract (`marke.json`), not computed here. `brandMarkImage(KeckPaperSize.mm80)` returns 234 × 34.
- **What changes:** only output on 80 mm with the brand mark (ESC/POS, the receipt sheet's `brandMark` block, and with it `KdLogo` on screen, which sizes itself from the block). 58 mm and everything without the mark stay byte-identical. The twin digest "80 mm mit Marke" is `22f6b74d…`, the same as in npm 1.56.0; the other three stay.
- **Contract 1.56.0:** pulled from the registry; besides `marke.json` only the 96 `sheet48` files (the `brandMark` block), their checksums in the manifest and the files that carry the package version change. Text catalog regenerated (only the version), code-table layout record from 1.56.0 (lines unchanged).

## 11.46.0 (2026-12-15)

Vouchers with the API key, twin of npm 1.55.0 (backend spec 2026-12-15-gutscheine-api-schluessel). Reason: a cash register of a business's own that runs with its API key could sell and redeem Kasseneck vouchers, but not read the voucher types, check a code, print a label again, get the codes of a sale or refund a cancellation as a voucher. The server opens these calls under `/v3` (keck#1200). Additive: every existing call, result, golden and text behaves as before.

- **`KasseneckApi.listVoucherTypes()`** (no cashregister token needed): the `vouchers` block of the register settings, read with the same `PosVoucherSettings.fromJson` as at the register. `types` is what can be sold now, `returnType` the type for refunds as a voucher. Nothing to sell is not an error (`typeSale` false). Unlike the settings, a missing block or one that is not an object throws `KasseneckValidationError` (`kind: response`): an empty result would wrongly say the business sells no vouchers.
- **`KasseneckApi.checkVoucher(code)`** and **`KasseneckApi.reprintVoucherLabel(id)`**: the same core as `RegisterReceiptClient.checkVoucher` and `reprintVoucherLabel` (check character before sending, the code blanked in every error), only the transport differs. They go to `api.kasseneck.at/v3`; the register path is unchanged.
- **`KasseneckApi.sellReceiptWithVouchers(...)`**: the same parameters and core as `sellReceipt`, returns `ReceiptWithVouchers` with the receipt and `issuedVouchers` (`IssuedVoucher`: the plain `code` of each sold voucher, once, for the label). `sellReceipt` keeps its return type; the codes never sit on the receipt. Like `sellReceipt`, it is a call with effect: without `idempotencyKey` it is not repeatable without consequences (a second call is a second sale), with it the same request returns the same receipt. An entry without `id` or `code` is dropped and never costs the receipt; a repeat with the same `idempotencyKey` carries no codes (then `voucherId` on the receipt and `reprintVoucherLabel`). Do not persist or log a `ReceiptWithVouchers` as a whole: it carries the codes.
- **`KasseneckApi.cancelReceipt(refundAs: 'voucher', idempotencyKey: ...)`**: refund as a voucher with the API key; `CancelReceiptResult.issuedVouchers` carries the new voucher (plain code only the first time). The same checks before sending as at the register (`refundAs` only `voucher`, never with `payments`, key of 1 to 120 characters), now in one place for both paths. `cancelReceipt` is a call with effect: without a key it is not repeatable without consequences; with `refundAs` the key is required, and the same request with the same key returns the same cancellation.
- **New public names:** `IssuedVoucher`, `ReceiptWithVouchers`, the four methods above, and `PosVoucherSettings`, `PosVoucherType`, `PosVoucherReturnType`, `VoucherCheck`, `VoucherValidity` and `ReturnIssuedVoucher` now also exported from `kasseneck_api.dart` (already in `pos.dart`).
- **Contract 1.55.0:** pulled from the registry; it also carries the stored field `tagesFehlversuche` of register devices (keck#1191). Text catalog regenerated (`dart run tool/texte_erzeugen.dart`, only the version), code-table layout record from 1.55.0 (`tool/zeichensatz_layout.sh`, lines unchanged).

## 11.45.1 (2026-12-14)

**Bluetooth printing never writes to standard services.** Reason: the bytes went to the first writable characteristic of the device. Some receipt printers expose the writable device name (`2A00`) on Android before their print channel and acknowledge every packet there, so the receipt counted as sent and no paper came out. iOS does not expose that service to apps.

- `KeckPrinterService.printReceiptBluetooth`, `printLayoutBluetooth` and `printBytesBluetooth`, the custom print calls over Bluetooth and `KeckPrinter.bluetooth` / `BluetoothTransport` skip the services `1800` (device name), `1801` (attribute management), `180A` (device information), `180F` (battery), `1812` (keyboard) and `FE59` (firmware update). Otherwise the order of the device stays, so a printer that prints today keeps its channel.
- If a device has nothing else to write to, printing now fails with the existing error instead of reporting success.
- No new or changed public names, and the bytes of every receipt are unchanged.

## 11.45.0 (2026-12-12)

Texts for "Drucker findet sich", twin of npm 1.54.0 (backend spec 2026-12-11-drucker-findet-sich-design). Reason: the POS finds a receipt printer on its own, proposes it, and only keeps it after the cashier has typed the number from a check receipt; both surfaces need the same words. Additive; both surfaces (no `only`), nothing existing changes.

- Labels `devices.connect_printer`, `devices.suggestion_off`, `devices.manual_setup`, `devices.no_receipt_came`, `devices.printer_found_at` (`{address}`), `settings.printer_suggestion` and `printer.check_title`; messages `print.check_number_question`, `print.check_number_wrong`, `print.printer_connected`, `print.printer_inherited` and `print.printer_new_address`.
- Text catalog regenerated (`dart run tool/texte_erzeugen.dart`) from the contract file of npm 1.54.0.

Check receipt for connecting a printer, twin of npm 1.54.0. Reason: the POS only keeps a found printer after the cashier has typed the number from a check receipt, and the web POS and the app have to print exactly the same bytes. Additive.

- `printerCheckSheet(...)` returns the sheet in the line model of the receipt sheet (`ReceiptSheet`), `printerCheckSheetBytes(...)` the ESC/POS bytes of the same lines. Named parameters `number` (10 to 99, anything else throws `RangeError`), `paperSize`, `codePage`, `model` (`null` or empty leaves the line out) and `checkLine`, the same names as npm's `PrinterCheckSheetInput`. Order: headline (`printer.check_title`), blank line, the number centered in bold and double width and height, blank line, the check line `Ä Ö Ü ä ö ü ß €` in the printer's code page, model, and with `checkLine` the ruler `|---|` with its hint, cut.
- **Code page:** `codePage` is a required `CodeTableId`, no default. The device setting `codePage` (`PosCodePage`, wire values `CP1252`/`CP437`) gets there through `codeTableFromSetting`: `cp1252` → `wpc1252`, `cp437` → `pc437`, the same tables npm maps `'CP1252'` and `'CP437'` to; a test pins that both give the bytes of the shared files.
- **Text on paper:** only the check line is in the printer's code page; headline, hint and model go out as ASCII with one byte per character. All three go through `printableText(text, codeTable: CodeTableId.replacement)` ("Kasseneck - Drucker verbinden", "waehlen"), the model is then folded to ASCII completely (every character above `0x7E` becomes `?`, "Café" prints as "Caf?"), and only then is anything wrapped. Reason: the en dash of the headline turned into `?` in five of the six tables, a printer whose real table differs garbled `ä`, and npm wraps encoded bytes again while the Dart generator does not; with one byte per character both send the same bytes. The screens of the register keep the catalog text.
- **Model:** control characters (`0x00` to `0x1F`, `0x7F`) become spaces before anything else; after it is made printable and ASCII, at most 64 characters are printed (64 × "ß" prints 64 × "s", not 128), so a model from the device never reaches the printer as a command (`ESC p` would open the drawer).
- `nextPrinterCheckNumber(previous, {random})` is uniform over 10 to 99 and never the previous one; a `previous` outside 10 to 99 excludes nothing. A `random` value below 0 or from 1 on is clamped to the range; one that is not finite throws `RangeError` (before, NaN threw `UnsupportedError`).
- Checked against the files of the contract 1.54.0, byte for byte the same bytes and lines as npm: `expected/printer-check-sheet.mm80.hex` (80 mm with ruler), `printer-check-sheet.mm58.hex` (58 mm without), `printer-check-sheet.mm58-umbruch.hex` (long model, wraps), `printer-check-sheet.mm58-pc437.hex` (PC437, a model as wide as the line that grows when made printable) and `printer-check-sheet.lines.json` with all four cases.
- Contract files 1.54.0 pulled from the registry (the published tarball is the one packed before, shasum `ca0c1d2d`); `tool/zwillinge.sh pruefen` is green.
- **Contract 1.54.0** also carries the `/v3` export of backend keck#1184: a register user without the right `sell` may not search, read or change customers, so `searchMyCustomers`, `saveMyCustomer`, `listMyCustomerNotes`, `addMyCustomerNote` and `lookupMyCustomerVatId` can answer `not_permitted`. `posErrorCodes` already has it; no code changes.

## 11.44.0 (2026-12-12)

Customers at the register, twin of npm 1.53.0 (backend spec 2026-12-12-kasse-kunden). Reason: hairdressers keep short notes per customer (colour, mixture, time), and a business customer needs name, address and VAT id on the receipt once it counts as an invoice over EUR 400; until now the app could do neither. Additive and only under `/api/v3` and `/v3`; every existing call, golden and text behaves as before.

- **Calls** on `RegisterReceiptClient` (`package:kasseneck_api/pos.dart`): `searchMyCustomers`, `saveMyCustomer`, `listMyCustomerNotes`, `addMyCustomerNote`, `deleteMyCustomerNote`, `lookupMyCustomerVatId`, with `PosCustomer`, `PosCustomerInput`, `CustomerLastNote`, `CustomerNote`, `CustomerVatLookup` and `CustomerAddress`. The register sees no bank data, e-mail or the owner's remark. In `PosCustomerInput` `null` means "not named" and is not sent; an empty text clears the field (`null` on the wire), because a Dart field cannot tell "not given" from "none". Saving and adding a note take an `idempotencyKey` (1 to 120 characters): after a lost answer the same key hits the same customer or note, so bad reception never creates a second one. `deleteMyCustomerNote` returns the note that is now the last one, or `null`.
- **Checked before sending** is only what is certainly wrong: missing ids, an empty or too long note (`customerNoteMax`, 200), an unusable key. Field errors come from the server (`posFieldErrors`, e.g. `customer.vatId`).
- **Receipt.** `RegisterReceiptClient.sell` and `KasseneckApi.sellReceipt` take `customerId` and `printCustomer` (not together with `customerLines`/`customerDetails`). `KasseneckReceipt.customer` (`ReceiptCustomer`) is the customer frozen at creation; fields that were not printed are `null`, it is kept by `toJson`/`fromJson`, and receipts without a customer have none. `receiptErrorCodes` gains `customer_details_conflict`, `customer_not_allowed` and `customer_not_found`.
- **Same lines, same hint in both registers.** `receiptCustomerLines` gives the lines the server prints, `receiptCustomerHint` says what an invoice still lacks (`ReceiptCustomerHint.askCustomer` and `addressMissing` above EUR 400, `vatIdMissing` for companies above EUR 10,000, § 11 UStG); `messageKey` names the sentence in the text catalog. It is a hint, never a block. Tested with the shared cases in `customer-on-receipt-cases.json`.
- **Setting.** `PosBusinessSettings.customers` (in `posBusinessOptionalFields`); `posCustomersEnabled(business)` is `false` when it is missing.
- **Codes and texts.** `posErrorCodes` gains `customer_not_found`, `customers_disabled`, `note_not_found` and `vat_lookup_limit`; the text catalog gains `customer.*` and `settings.customers`.
- **Contract 1.53.0** pulled from the registry: `calls.pos` 79 → 85; after a lost answer the outcome of saving a customer and of adding or deleting a note is unknown (`unknownOutcomeCalls`).
- The changelog entries 10.0.0-rc.1 to 11.4.0 moved to `doc/changelog-10.0-to-11.4.md`, because pub.dev accepts at most 256 KiB per changelog.

## 11.43.0 (2026-12-12)

Writing off stock with recipient, preview, list of losses and monthly report, twin of npm 1.52.0 (backend spec 2026-12-11-ware-ausbuchen-design). Reason: a withdrawal (gift, staff, private) is subject to VAT and the gift limit, and so far a connected app could only book the quantity; who got the goods, who booked them and what the month owes the tax office stayed outside. Kasseneck now computes the tax and the gift limit itself; the app books, previews and fetches the report, and never sends a value of its own. Additive; every existing call behaves as before.

- **Booking.** `RecordStockLossRequest` takes `recipient` (`StockLossRecipientInput`: `kind` from `stockLossRecipientKinds`, `registerUserId`, `customerId`, `externalSystem` together with `externalId`, `name`), `performedBy` (`StockLossPerformerInput`: `externalSystem`, `externalId`, `name`, `registerUserId`) and `allowNegativeStock`. New reason `internal_use` at the end of `stockLossReasons`. Checked before sending: a blank `recipient.kind`, `externalSystem` without `externalId` or the other way round, a blank id in `performedBy`; whether the kind fits the withdrawal, the server decides.
- **Preview.** `InventoryClient.previewStockLoss(StockLossPreviewRequest)` sends `recordStockLoss` with `dryRun: true` and returns `StockLossPreview` (`preview` as `StockLossPreviewLine`, `giftLimit` as `StockLossGiftLimit` or `null`, `warnings`). The key is optional; a timeout stays `rejected`. `dryRunCalls` gains `recordStockLoss` (the backend handler checks `dryRun === true` strictly, like the other two).
- **Too little stock.** `inventoryStockExcesses(error)` returns the quantities of `exceeds_stock` per line (`InventoryStockExcess`: `articleId`, `locationId`, `requestedQuantity`, `availableQuantity`); anything else gives an empty list. `InventoryWarning.missingQuantity` carries the shortfall of the new warning `exceeded_stock`.
- **Movements.** `StockMovement` carries `reason`, `withdrawalType`, `note`, `recipient` (`StockMovementRecipient`), `performedBy` (`StockMovementPerformer`), `exceededStock` and `missingQuantity` (`false` and `0` from a server before 1.52.0), and with the right `costs` `withdrawalValueCents` and `withdrawalValueSource` (`withdrawalValueSources`; `hasWithdrawalValue`).
- **List of losses.** `listStockLosses(from:, to:, reason:, withdrawalType:, recipientKey:, limit:, cursor:)` and `iterateStockLosses` return `StockLossPage` with `StockLoss` (the movement plus `recipientKey`, `taxable`, `reasonWithoutTax`, `vatRateBp`, `taxMonth`, `reversed`, with `costs` `taxBaseCents` and `taxCents`; `hasTaxValues`). At most `stockLossPeriodMaxDays` (366) days, checked by the server.
- **Monthly report.** `getStockLossReport(month:)` returns `StockLossReport` (`StockLossVatReturn` with `StockLossVatReturnLine`, `StockLossReportItem` with `StockLossReportRecipient` and `StockLossReportPerformer`, `StockLossGiftSummary` with `StockLossGiftRecipient` and `StockLossGiftsWithoutRecipient`, `StockLossStaffSummary` with `StockLossStaffMember`, `StockLossStockValue` with `StockLossReasonTotal` and `StockLossStocktakeBalance`, `StockLossLaterChange`, `notices` from `stockLossReportNotices`, `checksum`). `downloadStockLossReport(month:, format:)` (`stockLossReportFileFormats`: `pdf`, `csv`) returns `StockLossReportFile` (`format`, `bytes` unchanged, `fileName`, `contentType`). Both take their own `timeout`, by default `stockLossReportTimeout` (130 s), which replaces the client's timeout in both directions: the server computes the whole month at once (up to 120 s). A month outside `YYYY-MM` and a timeout that is not positive are not sent.
- **Transport.** `InventoryTransport.callFileOrData(name, params, timeout:)` with `FileOrData`, `FileOrDataFile` and `FileOrDataPayload`: a file only when `Content-Disposition` is `attachment` or `inline`, the name from that header as its last path segment without control characters. The DEP export path is unchanged.
- **Contract 1.52.0.** `inventoryEndpoints` gains `listStockLosses` and `getStockLossReport` (54); `Aufrufe.listStockLosses`, `Aufrufe.getStockLossReport`. New lists `stockLossActorKinds`, `stockLossReasonsWithoutTax`, `stockLossTaxLineKinds`; six error codes (`recipient_not_allowed`, `recipient_kind_mismatch`, `recipient_id_required`, `purchase_price_required`, `customer_not_found`, `gift_limit_entries`) before `code_not_found`, three warnings (`exceeded_stock`, `recipient_missing`, `recipient_link_conflict`) at the end of `inventoryWarningCodes`.
- Contract files 1.52.0 pulled from the locally packed npm tarball; text catalog and character-set layout follow it. After npm 1.52.0 is published, pull again from the registry (`tool/zwillinge.sh pruefen` stays red until then).

Printer finds itself, the contract part of npm 1.52.0 (backend spec 2026-12-11-drucker-findet-sich, keck#1178). Reason: every pairing created a new device that started without a printer, so a business that re-paired its tablet stopped printing; and a network printer that got a new address by DHCP had to be set up again by hand. The backend now carries the printer over when a device is paired and lets the register report a printer's new address. Additive; every existing call, receipt and text behaves as before. Not in this release: the network printer search and the texts for suggesting a printer, which follow with the register apps.

- **Pairing.** `RegisterClient.pairRegisterDevice` takes `installationId` (optional, a UUID v4 the register creates once per installation and keeps across re-pairing; not a secret, sent as given, left out when `null`). The server checks its form and silently ignores one that is not a UUID v4; pairing then works without that takeover. `PairedRegisterDevice.inherited` (`String?`, values `pairingInherited`: `printer`, `all`; only under `/api/v3`) says what the server took over from an earlier device of the same register: `printer` = the printer of a device of the same kind, `all` = the same installation came back and got its device settings again (without card terminal and card provider), `null` = nothing. A missing or unreadable value reads as `null` and never fails the pairing, because the code is already used up; an unknown text comes through. The constructor parameter is optional, so a device record built from storage needs no change.
- **`RegisterClient.reportMyPrinterAddress({ownerUid, deviceId, deviceSecret, serial, host, port})`** (`package:kasseneck_api/register.dart`, `calls.pos` now 79; register path only, device credentials like `reportMyTerminalAddress`, no session of a person): the register reports silently that its network printer answers under a new address and gets `ReportedPrinterAddress(changed, devices)`. The server writes only IP and port, never the serial, and only if a switched-on network printer with this serial (compared without spaces and case; the package sends it as given) is stored at the device; other active devices of the same register with the same printer move along. `devices` counts the reporting device too (two devices at the printer, both moved: `2`; nothing changed: `0`). The form is checked before sending (`KasseneckValidationError`, `kind: 'request'`: credentials, `serial` and `host` non-empty, `port` 1 to 65535, so the contract case with port 70000 never leaves the package; the message never carries the secret); an answer without `changed` or without a non-negative whole `devices` is a `response` error. After a timeout the outcome stays `rejected` (repeatable: the same address again answers `changed: false`). New codes in `registerErrorCodes`: `printer_serial_mismatch` and `invalid_printer_address`; `too_many_changes` (at most 20 changes per device and Vienna day), `device_not_paired` and `server_error` were there already.
- **Settings.** Device settings `printerModel` and `printerSerial` (`posDeviceOptionalTexts`: printable ASCII, 0 to 64 characters, `''` resets; `isPosPrinterIdentityText`) and `printerIdentitySource` (`PosPrinterIdentitySource`: `escpos`, `mdns`; optional like `keepScreenOn`, in `posDeviceOptionalChoices` and `posDeviceValues`; no catalog, inside and outside the same values; an unknown value stays in `unknownValues`); business setting `printerSuggestionOff` (in `posBusinessOptionalFields`; `posPrinterSuggestionOff(business)` is `false` when it is missing). All four come only when stored and are read only in their form. `merge` keeps, replaces or removes them with `null`; `PosSettingsClient.saveDevice` sends the texts only in their form (`null` is an error, `''` resets) and the source only as `escpos` or `mdns`, `saveBusiness` the switch only as `true`/`false`.
- Contract files 1.52.0 pulled again from the npm tarball packed with the printer part: `calls.pos` 78 → 79, `registerErrorCodes`, `posBusinessOptionalFields`, `posDeviceOptionalChoices` and the new lists `posDeviceOptionalTexts` and `printerIdentitySource` in `surface.json`.

## 11.42.0 (2026-12-12)

Texts for printers on the computer, twin of npm 1.51.0 (backend spec 2026-12-11-connect-usb-drucker, Kasseneck Connect 1.6.0). Reason: Connect 1.6.0 prints USB receipt printers through the print queue of Windows or macOS, and the browser POS needs the words for it. All new texts are browser only (`only: [PosSurface.web]`); the app shows none of them, and nothing existing changes.

- Messages `connect.raw_unsupported`, `connect.system_printer_offline`, `connect.system_printer_offline_mac`, `connect.system_printer_gone`; labels `devices.system_printer`, `devices.system_printer_usb`, `devices.system_printers_more`, `devices.system_printers_hint`, `devices.system_printers_none`, their Mac variants (`_mac`), `devices.system_printers_update`, `devices.system_queue` and `printer.usb_via_connect`.
- Contract files 1.51.0 pulled from the locally packed npm tarball; text catalog and character-set layout follow it. After npm 1.51.0 is published, pull again from the registry (`tool/zwillinge.sh pruefen` stays red until then).

## 11.41.0 (2026-12-11)

Department and attention line on customers, twin of npm 1.50.0 (backend spec 2026-12-11-rechnung-sprache-empfaenger). Reason: invoices to larger companies often have to name a department or a person ("z. H." / "Attn."), and until now that only fitted into the name or a free-text note. Additive and only under `/v3`; nothing existing changes.

- `CustomerInput` takes `department` and `attention` (each up to 100 characters; a leading "z. H." or "Attn." in `attention` is dropped by the server). When updating, `{'department': null}` or an empty text clears the field.
- `Customer` and `InvoiceRecipient` carry `department` and `attention` (`null` without one); the invoice keeps the values frozen at issue.
- New error code `invalid_recipient` (with `errors` per field), appended at the end of `invoiceErrorCodes`.
- Contract files 1.50.0 pulled from the npm package.

## 11.40.0 (2026-12-10)

Delivery addresses on customers and invoices, twin of npm 1.49.0 (backend keck#1164). Reason: goods often go to a building site or branch rather than to the billing address, and the invoice has to say where. Additive and only under `/v3`; nothing existing changes.

- **Invoice:** `IssueInvoiceRequest.deliveryAddress` (`DeliveryAddressInput`: `name`, `street`, `houseNumber`, `zip`, `city`, `country`). Without it the server uses the customer's default. `noDeliveryAddress: true` sends `deliveryAddress: null`, so the invoice gets none even when the customer has a default; a separate flag because `null` in a Dart field cannot tell "not given" from "none". `fromJson` keeps that difference. `Invoice.deliveryAddress` and `InvoicePreview.deliveryAddress` (`DeliveryAddress`, missing subfields as `null`, country never missing); a credit note carries the one of its invoice.
- **Customer:** `CustomerInput.deliveryAddresses` (`CustomerDeliveryAddressInput` with optional `id` and `isDefault`, at most 50, at most one default) replaces the stored list; an empty list clears it. `updateCustomer` takes a map, so `{'deliveryAddresses': null}` clears it as well. `Customer.deliveryAddresses` is always a list (`CustomerDeliveryAddress` with `id` and `isDefault`), empty for customers read without it.
- **Contract 1.49.0:** `invoiceErrorCodes` gains `invalid_delivery_address` at the end; `Invoice.fields` and `InvoicePreview.fields` gain `deliveryAddress`, with `DeliveryAddress.fields` for the nested object. Copy of the npm contract, text catalog and character-set layout follow 1.49.0.

## 11.39.2 (2026-12-10)

Fix in the hobex cloud card payment (`HobexCloudPayments`), Dart only; npm has no counterpart.

- **A plain decline is `declined`, not `unresolved`.** Until now a declined card (for example hobex code 8004) ended as `unresolved` after the whole resolve budget: the backend answered the payment with an error envelope without a code, and the status endpoint does not return a failed transaction. The backend (`hobexPayApi`) now answers a decline with the code `card_payment_declined` and hobex's `responseCode` and `responseText` in `data`, but only when hobex confirms it twice: the payment answer carries a code other than `"0"`/`"00"`, and the status lists the transaction as `FAILED`. `HobexCloudPayments.pay` reads exactly that as `declined` (`mayRetrySafely == true`) without a status poll. Such a result has no `receipt` (`HobexCloudResult.receipt == null`); until now every `declined` carried one. The code without a hobex code in `data`, or with `"0"`/`"00"`, decides nothing and is resolved like every other error envelope.
- The raw `hobexPay` is unchanged: `card_payment_declined` is not in `paymentCallRejectedCodes`, because it arises at the provider, not before it, so `isOutcomeUnknown` stays `true` for it. A decline that arrives after the client's own timeout is still `unresolved`: the status endpoint is unchanged.
- No new public symbols.

## 11.39.1 (2026-12-10)

Fix in the hobex cloud card payment (`HobexCloudPayments`), Dart only; npm has no counterpart (`hobexPay` there decides nothing about the code).

- **`"00"` is approved, not declined.** hobex asked all integration partners in December 2026 to treat exactly `"0"` and `"00"` as a successful transaction and every other code as not successful. `HobexCloudPayments` compared the code literally with `'0'`, so a `"00"` became `declined` with `mayRetrySafely == true`, which tells the till that nothing was charged and a retry is safe, for a card that was charged. The code is now compared in the spelling of `HpsCodes.normalize`, the same rule `TransactionResponse.fromJson` already applies on the HPS path (`"00"` and `"0000"` are `"0"`). Every other code behaves as before. No new public symbols.

## 11.39.0 (2026-12-09)

Twin of `@kreiseck/kasseneck-api` `1.48.0`: the register on a bad network (backend spec 2026-12-08-kasse-sitzung-netz). A register with a weak connection lost its session after 90 seconds without contact and threw the staff out, although nobody had taken the seat; there was also no record of the connection on site. Additive; every existing call, receipt and text behaves as before.

- **Resume a session:** `RegisterSessionClient.renewRegisterSession(resume: true)` sends `resume: true`. Under `/api/v3` the server continues a session that only expired, as long as nobody took it over, the seat is free and the last renewal is at most 12 hours old. Otherwise `session_expired`, `session_ended`, or `cashregister_in_use` with `deviceLabel` and `takeoverAllowed` as at login. Without the flag nothing is sent. `renewRegisterSession` still returns only the expiry; `renewRegisterSessionResult(resume:)` returns `RegisterSessionRenewal` (`expiresAt`, `resumed`), where `resumed` is `true` only if the server sent exactly `true` – a missing or odd value never fails the renewal.
- **Connection log:** `RegisterSessionClient.reportRegisterConnectionLog(ConnectionLogReport)` (register path only) returns `ConnectionLogResult` (`accepted`, `dropped`). `ConnectionLogEvent` carries the fields of the contract; `connectionLogKinds` lists the kinds. The call is not an unknown-outcome call: a retry after a lost answer shows events at most twice and books nothing.
- **`connectionErrorClass(error)`** gives the log's `errorClass`: `timeout`, `tls` (`HandshakeException`, `TlsException`, `CertificateException`), `no_connection`, `http_<status>`, `edge` (a code of the server's edge or `route_missing`), otherwise `other`. Unlike npm there is no `dns` (a failed name lookup is a `SocketException` like any other, and the message is never read) and no `token` (an exception of the token provider comes through as it is; the register classifies it).
- **Keep the screen on:** `PosKeepScreenOn` (`always`, `signedIn` → `signed_in`, `never`), `PosDeviceSettings.keepScreenOn` (optional like `cartWidth`, `null` removes it in `merge`), `posKeepScreenOn(device)` with default `signedIn`, `posDeviceOptionalChoices` and `posDeviceValues` extended.
- **Texts** `network.offline_retrying` and `settings.keep_screen_on*` in the catalogue, generated from the contract (`posTextsVersion` 1.48.0).
- **Contract copy** at npm `1.48.0` (`zwillinge.yaml`); `calls.pos` now 78.

## 11.38.0 (2026-12-08)

Twin of `@kreiseck/kasseneck-api` `1.47.0`: inbound deliveries, counting incoming goods against the expected delivery (backend spec 2026-12-07-lager-einkauf-design, keck#1149), on the inventory API and at the register. Additive; every existing call, receipt and text behaves as before. The contract copy was pulled from a local tarball of npm `1.47.0`, which is not published yet; `tool/zwillinge.sh pruefen` against the registry follows the publication.

- **Eight calls on `InventoryClient`**: `listInboundDeliveries`, `getInboundDelivery` (with `changedSince`, the `serverMs` of the last answer), `listInboundDeliveryCounts`, `startInboundDelivery`, `recordInboundDeliveryCounts`, `voidInboundDeliveryCount`, `closeInboundDelivery`, `learnArticleCode`, plus `iterateInboundDeliveries` and `iterateInboundDeliveryCounts`. Requests `StartInboundDeliveryRequest`, `RecordInboundDeliveryCountsRequest`, `VoidInboundDeliveryCountRequest`, `CloseInboundDeliveryRequest`, `LearnArticleCodeRequest` (each with `operatorName`) and `InboundDeliveryCountInput`. Reason: a shop or warehouse app counts the goods of a purchase invoice and books them through the goods receipt.
- **The same eight at the register** on `RegisterReceiptClient` (`/api/v3` only, `calls.pos` now 77): `listMyInboundDeliveries`, `getMyInboundDelivery`, `listMyInboundDeliveryCounts`, `startMyInboundDelivery`, `recordMyInboundDeliveryCounts` (without `cashregisterId` the register of the sign-in counts), `voidMyInboundDeliveryCount`, `closeMyInboundDelivery`, `learnMyArticleCode`. `pos.dart` exports the models, `InboundDeliveryCountInput` and the three constants. Reason: the register app receives goods at the counter with the same models and texts as the web register.
- **Models** `InboundDelivery`, `InboundDeliverySource`, `InboundDeliverySupplier`, `InboundDeliveryInvoice`, `InboundDeliveryLandedCost`, `InboundDeliveryClosing`, `InboundDeliveryOperationValue`, `InboundDeliveryMissing`, `InboundDeliveryWarning`, `InboundDeliveryCancellation`, `InboundDeliveryPosition`, `InboundDeliveryArticle`, `ArticleAdditionalCode`, `InboundDeliveryCount`, `InboundDeliveryCountPart`, `InboundDeliveryCountOutcome`, `InboundDeliveryCountError`, `InboundDeliveryPage`, `InboundDeliveryDetail`, `InboundDeliveryCountPage`, `InboundDeliveryCountResult`, `InboundDeliveryVoidResult`, `InboundDeliveryCloseResult`, `LearnedArticleCode`, `ArticleCodeLearnResult`; `InboundDeliveryActor` and `InboundDeliveryCountVoided` are type aliases of `StocktakeActor` and `StocktakeCountVoided` (same wire shape). Catalogue values (status, origin, type, result) stay `String`, so an unknown value is never lost. Readers are strict: a fractional or missing quantity, an empty id, a `serverMs` that is not an integer or a result `error` without its error is a `KasseneckValidationError` (`response`).
- **Errors per count never throw.** Each count of a batch has its result (`counted`, `repeated`, `not_expected`, `unknown_code`, `error` with code and message); a rejected count does not stop the others. The batch carries no `idempotencyKey`, every count its own; after an unknown outcome the same batch with the same keys counts once.
- **`complete` can end as `partial`**: warning `booking_failed` per position or operation, code of the rejection in `reason`; the quantities stay open.
- **Values only with the cost permission** (`lagerApi.kosten` / `stockCosts`): without it `goodsValueCents`, `landedCosts`, `lineValueCents`, `bookedValueCents` and `operations` are missing on the wire, here `null`, and `toJson()` leaves them out. With it `landedCosts` and `operations` are always lists, also empty; a value that is `null` with the permission cannot be told apart from a missing one (both mean "no value"). `missing` of a closing is `null` unless a `complete` finished the delivery.
- **Checked before sending**, as in npm: an empty batch, a count without its own key or with a key over 120 characters, a missing id (`inboundDeliveryId`, `countId`, `code`, `articleId`, `type`, an explicit `cashregisterId`), an empty reason (the void reason allows 1 to 200 characters, not the 500 of a stocktake), integers beyond ±(2^53 − 1), `changedSince` beyond that range. The target of a count, quantity 0, the expiry date, the check digit, the close type and the batch size (`inboundDeliveryCountsMax` = 50) are left to the server. The delivery lists take no `limit`.
- **Lists and codes**: `inventoryEndpoints` 52 (the eight at the end, contract order), `inventoryErrorCodes` +18 (`inbound_delivery_not_found`, `inbound_delivery_closed`, `inbound_delivery_closing`, `inbound_delivery_has_bookings`, `invoice_has_no_lines`, `invoice_already_linked`, `invoice_missing`, `position_not_found`, `count_already_booked`, `deviation_not_found`, `deviation_already_resolved`, `price_required`, `invalid_code`, `too_many_codes`, `serial_articles_not_supported`, `invalid_expiry`, `invoice_not_found`, `code_not_found`), `inventoryWarningCodes` + `booking_failed`, `posErrorCodes` +10 (`code_taken`, `count_already_booked`, `inbound_delivery_closed`, `inbound_delivery_closing`, `inbound_delivery_not_found`, `invalid_code`, `invoice_missing`, `position_not_found`, `serial_articles_not_supported`, `too_many_codes`), new `inboundDeliveryStatuses`, `inboundDeliveryCloseTypes`, `inboundDeliveryCountsMax`. Sixteen names in `Aufrufe`; the ten writing calls (start, record, void, close, learn, each with and without `My`) join `unknownOutcomeCalls`, the six reading ones stay `rejected`.
- **Texts** `delivery.*` (14 messages, 21 labels) in the catalogue, generated from the contract (`posTextsVersion` 1.47.0).
- **Contract copy** at npm `1.47.0` (`zwillinge.yaml`), code table layout source re-pinned (`tool/zeichensatz_layout.sh`, layout unchanged).

## 11.37.0 (2026-12-05)

Twin of `@kreiseck/kasseneck-api` `1.46.0`: trade name on the receipt header (backend spec 2026-12-04-beleg-geschaeftsname). Some businesses trade under another name than their legal one; the receipt keeps the legal name and address and shows the trade name in addition.

- **`KasseneckReceipt.tradeName`** (optional), read from `trade_name` (`/v3`, `/api/v3`) and kept in the metadata only when set (stored receipts without it stay as they are). `tradeNameForHeader` gives the name for the header, or `null` on zero receipts of every kind and when it equals the company name (case and spaces ignored).
- **Fallback paths without a server layout** (`PrintPaper.setKeckReceipt`, the fallback receipt of `KeckReceiptWidget`) print it bold above the company name, which is then in normal weight. With a server layout nothing changes here: the server draws the line.
- **Contract copy** pulled from npm 1.46.0 (four new golden receipts `trade-name*`, the `/v3` cases `sale_with_trade_name` and `get_receipt_with_trade_name`).

## 11.36.0 (2026-12-04)

Twin of `@kreiseck/kasseneck-api` `1.45.0`: the full contract refresh (vocabulary and goldens pulled from the current backend export, provenance `backendPackage@0.42.0`; the contract's identity stays its hashes, not that number). Additive; every existing call, receipt and text behaves as before except where a new code is added. Brings the three deferred additions in one go.

- **`getCardSdkToken` on `RegisterReceiptClient`** (register path only, `calls.pos` now 69): `getCardSdkToken({deviceId})` returns `CardSdkToken` (`accessToken`, `expiresAt`, `merchantCode`; the token never goes to a log or error). It is classified `repeatable` (it books nothing but ticks a daily counter on the device — `card_sdk_token_limit` once the day is full). `posErrorCodes` gains `card_sdk_token_limit` and `card_sdk_token_unavailable`; `cardSdkTokenReason(error)` reads the `method` / `device` / `disabled` reason (`cardSdkTokenReasons`) off a `card_sdk_token_unavailable`. Reason: the Tap to Pay reader (11.35.0) needs the token at runtime, and the refresh is the first version whose contract carries the call.
- **VAT of other countries, per line**: `invoiceErrorCodes` gains the seven trailing codes `vat_country_not_supported`, `vat_country_not_registered`, `vat_rate_date_not_covered`, `vat_exemption_unknown`, `foreign_vat_kind_not_supported`, `mixed_tax_scheme`, `customer_address_required` (backend VAT-abroad stage 1a).
- **`terms_acceptance_required`** joins the login gate of every authenticated endpoint (`registerErrorCodes`, `posErrorCodes`, `anmeldungUndRandCodes`, the invoice and inventory auth lists, and `paymentCallRejectedCodes`, now 30): the business has not yet accepted the current contract set, so the handler is refused before it runs. Reason: a universal authentication outcome, like the other login refusals on the money paths.

## 11.35.0 (2026-12-04)

Twin of `@kreiseck/kasseneck-api` `1.44.0`: SumUp Tap to Pay, the reader path (backend spec 2026-11-27-sumup-paket-tap-to-pay-design). Additive; every existing call, receipt and text behaves as before. The contract is not refreshed here, so the `getCardSdkToken` call and its codes come in a later version together with the full contract refresh.

- **`cardReaderTapToPay = 'tap_to_pay'`**, exported like `cardReaderBluetooth`: the `deviceReader` value for "Tap to Pay on the device itself" (`setDeviceCardReader`, `CardReaderSetup.deviceReader`). Reason: the device, not the account, carries this reader, so the register needs a stable name for it.
- **`cardReaderFor` learns `tap_to_pay`**: a device set to `tap_to_pay` chooses `TapToPayCardReader` (`kind == 'tap_to_pay'`) first, before the connection is even checked, exactly as the Bluetooth reader does, because Tap to Pay does not depend on the cloud connection. New `CardReaderChoice` variant `TapToPayCardReader`, proven by a unit test; the shared `tap_to_pay` cases in the vendored `card-reader-choice-cases.json` arrive with the npm `1.44.0` pull (`tool/zwillinge.sh ziehen`), since that copy is taken byte-for-byte from the published npm package. Reason: both sides (Dart and TypeScript) must choose the same reader; the browser register cannot use it and maps the kind to an external reader.
- **Printing of a Tap to Pay payment**: the receipt prints the card payment like a reader payment (card type, last digits). `sumupCloudLines` builds its block only for `channel == 'cloud'`, so a payment through Tap to Pay (any `channel != 'cloud'`) keeps the SDK block unchanged; the `channel` does not change it. Reason: the customer sees the same receipt whichever reader took the payment.

## 11.34.1 (2026-11-23)

- **`my_pos` 0.4 erlaubt** (`>=0.3.0 <0.5.0` statt `^0.3.0`). Grund: `my_pos` 0.4.0 bringt Storno, Rückerstattung und Terminal-Infos, die Apps wie karteck direkt nutzen; mit `^0.3.0` ließ sich das Paket nicht zusammen mit 0.4 auflösen. Zahlung und Druck sind in `my_pos` 0.4.0 unverändert, dieses Paket nutzt davon nur den Druck (`MyPos.printPaper`, `MyPosPaper`). Kein Code geändert, keine neuen öffentlichen Symbole.

## 11.34.0 (2026-11-23)

Twin of `@kreiseck/kasseneck-api` `1.43.0`: SumUp Solo, the card reader through the SumUp cloud (backend spec 2026-11-18-sumup-solo-cloud-design, keck#1010), with the thirteen register calls, the choice of the reader, sentences and printing. Additive; every existing call, receipt and text behaves as before. Contract pulled from the published npm `1.43.0`.

- **Thirteen card reader calls on `RegisterReceiptClient`** (register path `/api/v3` only, `calls.pos` now 68): `getCardReaderSetup`, `startCardAccountConnection`, `disconnectCardAccount`, `pairCardReader`, `renameCardReader`, `removeCardReader`, `setDeviceCardReader`, `startCardReaderPayment`, `getCardReaderPayment`, `cancelCardReaderPayment`, `resolveCardReaderPayment`, `refundCardReaderPayment`, `getCardReaderRefund`, each with `deviceId` (the device whose assignment counts). Models `CardReaderSetup`, `CardAccountConnection`, `CardReader`, `CardReaderTransaction`, `CardReaderPayment`, `CardReaderRefund` (each with `fields`), catalogs `cardAccountStates`, `cardAccountMethods`, `cardReaderStatuses`, `cardReaderPaymentStatuses`, `cardReaderReasons`, `cardReaderDecisions` (equal to `surface.json`), `cardReaderBluetooth`, `cardReaderMinCents`, `cardReaderMaxCents`. Reason: the register must never guess whether a payment or refund went through.
- **Classified like npm**: reading (`getCardReaderSetup`, `getCardReaderPayment`, `getCardReaderRefund`) and repeatable (`startCardAccountConnection`, `setDeviceCardReader`) stay `rejected` after a timeout; the other eight are in `unknownOutcomeCalls`. None of them is repeated automatically.
- **Outcome of start and refund**: for exactly `startCardReaderPayment` and `refundCardReaderPayment`, `server_error` and an error without a code give `ErrorOutcome.unknown` (every other code stays `rejected`; `card_reader_busy`, `card_reader_choice_needed` and the like come before the provider is called). Reason: the backend answers `server_error` for any unexpected exception, also after the card was charged or the refund went out. On an unknown outcome the register asks `getCardReaderPayment` / `getCardReaderRefund` with the SAME reference, never a new one. A success answer that cannot be read, that names another reference (or another payment, or a payment block with another `foreignTransactionId`), or whose `data` is not an object is `response_unreadable` with unknown outcome for start, cancel, resolve and refund; reading calls throw a `KasseneckValidationError` (`response`) instead.
- **Checked before sending** (`KasseneckValidationError`, `request`, nothing goes out): `deviceId` not empty, `reference`/`paymentReference` 8 to 64 characters of `A-Z a-z 0-9 _ -`, payment 100 to 1,000,000 cents, refund 1 to 1,000,000 cents (the server checks the rest of the payment), `readerId` not empty, `decision` one of `receipt`/`discard`. Pairing code and name go out unchanged; the server checks them.
- **`receiptPayment` is a complete payment entry**: a `KeckPaymentInput` (`creditCard`, the amount of the payment, provider `sumup`, `providerData` unchanged as the server sent it), only for `successful` with `channel: 'cloud'`, so it passes the payment check of the sale as it is. It can be `null` even for `successful` (no usable payment entry in the answer): the card is charged all the same, so the register never charges again and settles the receipt by hand (README example).
- **`setDeviceCardReader` sends an explicit `null`** for "no assignment (automatic choice)". The signatures of `RegisterTransport.call` and `callRaw` stay exactly as they were: the explicit `null` travels as a package-internal marker inside `params`, which the transport writes as JSON `null`, so a wrapper that implements `RegisterTransport` and passes `params` through (as the register app does) keeps working unchanged. Every other `null` value is still dropped. Reason: the server needs the field to be present.
- **An answer without `data`** of `getCardReaderSetup` or `setDeviceCardReader` is a `KasseneckValidationError` (`response`, "Antwort ist leer") like in npm, never a default setup or "automatic". An empty object stays an answer.
- **`cardReaderChoices(error)`** (`readerId`, `name` from `card_reader_choice_needed`, only a fallback list: reload the setup and choose with `cardReaderFor`), **`cardReaderBusyDevice(error)`**, **`isCardReaderFinal(status)`**.
- **`newCardReaderReference(cashregisterId, {nowMs, random})`** (`kk-<register>-<epochMs>-<random>`, at most 64 characters) and **`cardReaderFor(setup)`** with the sealed `CardReaderChoice` (`ChosenCardReader`, `CardReadersToChoose`, `BluetoothCardReader`, `NoCardReader`; `kind` as in npm). The Bluetooth reader of the device is chosen first, also when the account is not connected. The cases of `card-reader-choice-cases.json` run in `kartenleser_test.dart`. Reason: both registers must choose the same reader.
- **`cardReaderMessageKey(kind, status:, reason:)`**: the sentence `solo.*` for a payment or refund status, with the cases of `card-reader-message-cases.json`; a status this package does not know counts like `unclear`.
- **POS error codes** for the card reader in `posErrorCodes` (`card_account_*`, `card_payment_*`, `card_provider_unavailable`, `card_reader_*`, `card_refund_*`, `too_many_card_readers`) and the twelve error-code rules; **till texts `solo.*`** (messages and labels, generated from the contract into `texte_katalog.dart`, both registers).
- **Printing of cloud payments**: a SumUp payment with `providerData.channel == 'cloud'` prints (receipt without server layout and `KeckReceiptWidget`) like an SDK payment, without the line "Zahlungstyp" and without any line whose value is missing (never "n/a"); the authorization code never. A cloud payment with neither a transaction code nor card digits (manual receipt for an unresolved Solo payment, refund row on a cancellation receipt) prints no SumUp block at all and no longer counts in `cardPayments`, so the server layout of such a receipt counts as complete (`isLayoutComplete`). SDK payments print as before. Reason: the same receipt whichever reader took the payment, and nothing on paper the receipt cannot know.
- Contract pulled from the published npm `1.43.0` (`card-reader-choice-cases.json` and `card-reader-message-cases.json` now required by `tool/zwillinge.sh`; 92 golden receipts with `card-sumup-cloud`, `card-sumup-cloud-hand` and `cancellation-sumup-cloud`; the backend now vendors `0.41.1`). The till text catalog and the layout of `special-characters` are regenerated for the version (the layout itself is unchanged).

## 11.33.0 (2026-11-22)

Twin of `@kreiseck/kasseneck-api` `1.42.0`: the monthly report as a receipt (backend spec 2026-11-21-monatsbericht-bon) and printing a finished layout. Additive; every existing call behaves as before.

- **`getCashregisterReportReceipt(year:, month:, paperSize:)`**: the monthly report of a closed month as a receipt (`getCashregisterReport` with `format: 'receipt'`, backend spec 2026-11-21-monatsbericht-bon), twin of the npm function. Returns `(layout, reportNumber, recalculated)`. **`KeckPrinterService.getPaperFromLayout`**, **`printLayoutMyPos`**, **`printLayoutBluetooth`**, **`printLayoutWifi`** print a finished layout without a receipt (same sheet as a receipt with a server layout, no company logo; `brandMark: true` adds the Kasseneck mark at the end; `qrMode`/`qrModuleSize` follow the printer setting for byte printers, myPOS always draws the QR code natively). **`KeckPrinterService.printBytesBluetooth`** sends finished bytes to the connected Bluetooth printer and throws without a connection (unlike `printRawBytes`, which then silently takes the WLAN path). Reason: taxi businesses that only have the card terminal want the short summary for their accountant on paper. Not a cash register receipt.
- Contract pulled from the published npm `1.42.0`; the till text catalog and the layout of `special-characters` are regenerated from it.

## 11.32.0 (2026-11-16)

Twin of `@kreiseck/kasseneck-api` `1.41.0`: "Mein Trinkgeld" with the open amount large. Additive; every existing call, receipt and text behaves as before.

- **Till texts** (generated from the contract, `lib/src/kasse/texte_katalog.dart`): the labels `my_tips.open_for_you` („für dich offen“), `my_tips.open_for_you_here` („für dich offen an dieser Lade“, only when another drawer also holds an open amount), `my_tips.open_for_you_total` („für dich offen, alle Laden“, claim per person) under the large amount, and `my_tips.received_today` („heute schon bekommen: {amount}“), shown small and only above 0. Reason: with "always leave open" the line „Heute genommen 0,00 €“ stood there all day and read like money already taken. `my_tips.open_here`, `my_tips.open_total` and `my_tips.kept_today` stay for older apps.
- **Label `my_tips.other_drawer_extra`** („dazu {amount} an der Lade „{drawer}““) for an open amount at another drawer (claim per drawer). Reason: „Bar: 1,50 € offen“ (`my_tips.other_drawer`) read like cash when a drawer is called „Bar“. `my_tips.other_drawer` stays for older apps.
- Contract pulled from the published npm `1.41.0`. The layout of `special-characters` is regenerated for the version (unchanged).
## 11.31.0 (2026-11-15)

Twin of `@kreiseck/kasseneck-api` `1.40.0`: SumUp in the register app (backend spec 2026-11-14-sumup-kasse, stage 1, Android only). Additive; every existing call, receipt and text behaves as before. The SumUp plugin itself stays out of this package (`sumup_getrennt_test.dart`); the app binds it.

- **Card provider `PosCardProvider.sumup`**. Only the register app on Android connects it; the browser register and iOS take it like `external`.
- **`PosBusinessSettings.sumupMerchantCode`** (optional, `posBusinessOptionalIds`, `isPosSumupMerchantCode`): the SumUp merchant code the business is bound to; `null` while none is bound. Read only as a code of 4 to 20 letters or digits; `merge` and `PosSettingsClient.saveBusiness` take the code or `null` (release the binding) and reject anything else. The server rejects a different code while one is bound (`sumup_merchant_already_bound`, new in `posErrorCodes`).
- **`PosSettings.cardTerminal`** (`PosCardTerminal`, `SumupTerminalAccess.affiliateKey`): the block `cardTerminal` from `getKasseSettings` and from the settings of `listRegisterUsersForDevice`, only for a device whose card provider is `sumup`; `null` otherwise.
- **`SumupCheckoutResponse`**: new fields `foreignTransactionId` and `merchantCode` (written only when set, so existing `providerData` stays byte-identical); `fromMap` reads numbers as number or string, empty strings as `null` and never throws (a missing `success` counts as no success).
- **Till texts** `sumup.*` (generated from the contract, app only), among them `sumup.not_bound` the six location sentences `sumup.location_question`, `.location_hint`, `.location_denied`, `.location_denied_hint`, `.location_off`, `.location_missing` (the app asks for the location before the SumUp login) and the labels of the sheets for location and binding (`sumup.location_title`, `.location_allow`, `.location_denied_title`, `.open_app_settings`, `.location_off_title`, `.location_turn_on`, `.bind_title`, `.bind`, `.unbind_title`, `.unbind`, `.reader_change`) and the status line `sumup.reader_ready`; `sumup.declined` carries no raw SDK reason.
- Contract pulled from npm `1.40.0` (local tarball until the npm release). The layout of `special-characters` is regenerated for the version (unchanged).

## 11.30.0 (2026-11-14)

Twin of `@kreiseck/kasseneck-api` `1.39.0`: texts for the device operation of both registers (printer, paper, terminal, lock screen), the calls `reportMyTerminalAddress` and `reportMyRegisterClient` and the device switch `printerHint`. Additive; every existing call, receipt and text behaves as before. This package has no Kasseneck Connect client, so the new `onEndpoint` option of `createHpsConnectClient` (npm) has no counterpart here.

- **Till texts** (generated from the contract, `lib/src/kasse/texte_katalog.dart`): the printer and paper sentences `printer.paper_out`, `printer.cover_open`, `printer.not_ready`, `printer.paper_near_end`, `printer.unreachable`, `printer.none` and `printer.no_status_answer` („Drucker antwortet nicht – Deckel und Papier prüfen.“, a hint only, the receipt is printed anyway), the terminal sentences `terminal.unreachable`, `terminal.tid_mismatch`, `terminal.tid_hint`, `manager.ask`, `print.test_ruler_hint` and the five lock screen lines `lock_screen.*_unclear` / `lock_screen.split_open`, valid for both registers. The label `printer.hint_setting` („Warnen, wenn der Drucker nicht antwortet“) names the switch that hides the hint. The labels and buttons `devices.*` (status lines, field names, `{n}`, `{width}`, `{count}`, `{tid}`, `{ip}`, `{port}`) are valid for both registers as well.
- **Titles of the device settings** (labels `connect.*`, `printer.*`, `terminal.*`, both registers, e.g. `printer.section_title` „Drucker & Lade“); no explanatory sentences besides `terminal.tid_hint`. Short labels `devices.check` („prüfen“), `devices.searching` („Sucht …“), `devices.search` („Suchen“), `devices.none` („keiner“), `devices.yes` („ja“), `devices.no` („nein“), `devices.test_print_paper` („Testdruck auf Papier ({width}, {count} Zeichen)“), `terminal.change_in_panel` („Im Panel ändern“) and, browser register only, `connect.pair` („Koppeln“), `.unpair` („Entkoppeln“), `.unpair_yes` („Ja, entkoppeln“). Existing buttons are reused, not duplicated: `receipts.open` („Öffnen“), `codetable.apply` („Übernehmen“), `split.remove` („Entfernen“), `cancellation.tip_refund_yes` („Ja“), `cancellation.tip_refund_no` („Nein“).
- **Browser register only** (`only: web`, `messageAppliesTo` is false for the app): `connect.browser_blocks`, `connect.updating`, `connect.other_installation`, `connect.other_installation_hint` and the sentences that stood in the code of the browser register until now (rest of the Connect error messages, the success sentences `connect.unpaired_done` and `connect.switched_over`, the label `connect.code_prompt`; no explanatory settings hints, spec 2.1). Reason: both registers read one catalogue, and the browser register must not keep wording of its own.
- **`RegisterClient.reportMyTerminalAddress({ownerUid, deviceId, deviceSecret, tid, host, port})`** (`package:kasseneck_api/register.dart`, `calls.pos` now 54; only on the register path, device credentials like `listRegisterUsersForDevice`, no session of a person): the register reports silently that the card terminal answers under a new address. The server writes only `terminalIp`/`terminalPort`, and only when the TID matches the device's setup; every change is entered in the register log. Returns `ReportedTerminalAddress(changed)` (`false` = already stored). The form is checked before sending (`KasseneckValidationError`, `kind: 'request'`; credentials, `tid` and `host` non-empty, `port` 1 to 65535; the message never carries the secret); an answer without `changed` is a `response` error. After a timeout the outcome stays `rejected` (repeatable). New codes in `registerErrorCodes`: `terminal_id_mismatch`, `invalid_terminal_address`, `too_many_changes` and `server_error`. Because `isRegisterError` looks only at the code, never at the call, `isRegisterError(e)` without a code is now also `true` for the `server_error` of every register call (before: `false`); a branch that used it to tell sign-in errors from the rest decides at the code instead. The register shows nothing about it.
- **`RegisterClient.reportMyRegisterClient({ownerUid, deviceId, deviceSecret, app})`** (`package:kasseneck_api/register.dart`, `calls.pos` now 55; register path only, device credentials like `reportMyTerminalAddress`, no session of a person): the register reports silently which version of it runs on this device (`app` = build identifier, e.g. `kasse-app/1.0.3+34`). The server writes only when the identifier changed or the last report is at least 10 minutes old; answer `ReportedRegisterClient(written)` (`false` = nothing to write, no error). Meant for the start, after sign-in and a beat of about 15 minutes. The form is checked before sending (`KasseneckValidationError`: credentials and `app` non-empty). No new error codes. The register app builds it in with its next release.
- **Version texts** (generated from the contract): label `version.line` („Fassung {version} · {time}“, both registers) and message `version.updated` („Kasse aktualisiert auf {version}.“, browser register only).
- **Device setting `printerHint`** (`PosDeviceSettings.printerHint`, `posDeviceOptionalSwitches`, `posPrinterHint(device)`; optional switch without default, absent means on): the "printer does not answer" hint at the print buttons. Read only as a bool; `merge` keeps, replaces or removes it with `null`; `PosSettingsClient.saveDevice` sends only `true`/`false`.
- Contract pulled from npm `1.39.0` (`npm_version` in `zwillinge.yaml`; local tarball until the npm release, `tool/zwillinge.sh pruefen` against the registry follows the release). The till text catalog (`texte_katalog.dart`) and the layout of `special-characters` are regenerated for the version (the layout itself is unchanged). `texte_umbenennung_test.dart` knows the new keys and the placeholders `width`, `ip`, `port`; new test in `texte_test.dart`.

## 11.29.0 (2026-11-11)

Twin of `@kreiseck/kasseneck-api` `1.38.0`: payment on an invoice at the till. Additive; every existing receipt, golden and call behaves as before.

- **Item kind `invoice_payment`** (`KasseneckItem.isInvoicePayment`, written back by `toJson`): a payment on an invoice, only ever set by the server. The fallback print (`setKeckReceipt`) prints it without quantity, without a tax category and without "0 %", and leaves it out of the tax table; a receipt that consists only of such items has no tax table at all.
- **`KasseneckReceipt.invoicePayments`** (new `InvoicePaymentRef`: `invoiceId`, `invoiceNumber`, `paymentId`, `customerId`, `amountCents`, `partial`, `paidOn`, `taxNote`; stored as `rechnungszahlung`): one reference per invoice, in the order of the items. The tax note under a payment follows `taxNote` (twin of npm `taxNote`): `incl_vat` prints "inkl. USt", `zero_percent` prints "0 % USt", `see_invoice` prints "Steuerangaben siehe Rechnung"; a missing or unknown value prints no note ("0 %" never appears otherwise); an entry without invoice id, number, payment id or whole-cent amount is dropped when reading.
- **Notes of the fallback print:** "NACHERFASSUNG" of a payment receipt no longer prints "USt: Duplikat ..." (its VAT stands on the invoice); the line "Sicherheitseinrichtung ausgefallen" comes from one place (`signaturausfallBlock`).
- **Cancelling a payment receipt:** new error code `invoice_payment_not_cancellable` in `cancellationErrorCodes`, with the till sentence `cancellation.invoice_payment_not_cancellable` ("Diese Zahlung gehört zu einer Rechnung. Storniere sie im Kundenbereich bei der Rechnung."). `cancellationErrorMessage` now also uses code rules whose key starts with `cancellation.` (after the voucher codes, before the payment codes).
- **Shift:** `ShiftRunningTotals.invoicePaymentCents` and `ShiftSummaryReceipt.invoicePaymentCents` (information only, never part of the expected amount); the closing slip prints the line "Zahlungen auf Rechnungen" in the information part when the amount is not 0.
- **Invoice texts:** npm 1.38.0 adds the texts of the cash register part and of the payment confirmation and shortens `pdf.paid.text` ("Diese Rechnung ist beglichen."). This package does not carry that catalogue (the PDF is built on the server); `texte_umbenennung_test.dart` knows the new keys and the shortened sentence.
- Contract pulled from npm `1.38.0` in the registry (`tool/zwillinge.sh pruefen` against the published tarball). It also carries the backend change that a cash register user without `cashView` and `cashMove` gets only their own entry in `DrawerState.tips` and `tipClaims` (case `success_cashier_tip_taken` without `ru_chef`); the package reads both lists as before. The till text catalog (`texte_katalog.dart`) and the layout of `special-characters` are regenerated for the version. New tests: `rechnungszahlung_kasse_test.dart` and the invoice payment cases in `aufdruck_rueckfall_test.dart` (eight new golden receipts `invoice-payment-*`, 87 in total).

## 11.28.0 (2026-11-11)

Twin of `@kreiseck/kasseneck-api` `1.37.0`: a late status query for a card payment whose outcome stayed open (`HpsPayments.clarifyPayment`), the hobex support number and the HPS texts without a terminal receipt, and card tips at the register (backend spec 2026-11-11-kartentrinkgeld). Additive; every existing call and invoice behaves as before. The only visible change of existing output is the wording „genommen“ instead of „schon genommen“ (see below).

- **`HpsPayments.clarifyPayment(transactionId:, previous:)`** (`package:kasseneck_api/hobex_hps.dart`, twin of `clarifyPayment` in npm 1.37.0): asks the terminal later about a payment from `pay` whose outcome stayed `unresolved`, for example when the cashier clears an unclear card. It only reads (`HpsClient.transactionStatus`; never an abort, a reversal or a new transaction) and returns an `HpsResult` of the same shape as `pay`. What an answer may decide depends on `previous`, the new sealed class `HpsClarifyPrevious`: `HpsClarifyPrevious.unresolved(reason:)` (the open result of `pay`, only its `reason` counts; `HpsClarifyPrevious.fromResult(result)` takes it from the result), `HpsClarifyPrevious.beforeResolve()` (the payment was started but its clarification never began, so no reversal was sent) and `HpsClarifyPrevious.unknown()` (not known, for example an entry of an older version). Rule: before the clarification, or after an open clarification without a host fault, `'0'` is `approved`, `9011` is `declined` (`HpsCodeReason.canceled`) and any other conclusive code is `declined`. After a host fault whose every code demands a reversal (`hostFault`, `hostTimeout`; computed from `HpsCodes.all` and `HpsCode.sendReversal`, so a new code without reversal cannot loosen the rule silently) only `9011` decides, because the clarification of `pay` may have sent a reversal and a `'0'` then proves nothing. After any other host fault (`internalError`, `approvedWithCondition`) and with an unknown history nothing decides. `9027` never decides here (the two-`9027` rule needs the answer to the payment itself), and when the status itself reports a host fault only `'0'` decides afterwards. Two answers in a row without a statement end the query at once as `unresolved`; the budget is a sixth of `resolveBudget` (15 s by default). An invalid transaction id throws an `ArgumentError` before anything is sent, like `pay`. Every result of `clarifyPayment` carries the new field `HpsResult.clarified: true` (`false` by default; `pay`, `refund` and `cancel` never set it): such a result is no history for a further query, because its `reason` (for example `noStatement` from a `9027` of the first query) comes from the query, not from the payment, and would launder an unknown history. `HpsClarifyPrevious.fromResult` therefore maps a clarified result to `unknown()` (the query then says in its first step that the history was the result of an earlier query, and nothing decides) and throws an `ArgumentError` for a result that is not `unresolved`. `beforeResolve()` is only right when the observer event `resolving` provably never came (it is reported before the first abort or reversal call); in doubt, `unknown()`. The subclasses `HpsClarifyUnresolved`, `HpsClarifyBeforeResolve` and `HpsClarifyUnknown` are exported for exhaustive switches. Reason: the till has to clear a payment whose clarification was cut off (app closed, device restarted) without charging a second time, and the rule table above is what the previous clarification still proves. The npm package takes `previous` as a union of the result, `'beforeResolve'` and `null`; here it is a typed value, with the same three cases.
- **Card tips in three stages** (`package:kasseneck_api/pos.dart`): `PosBusinessSettings.tipCardKeptMode` (`PosTipKeptMode`, optional like `tipKeptMode`; npm `TIP_CARD_KEPT_MODE` is the same list, so the same enum), `tipCardKeptByDefault` (the switch's default at stage `ask`) and `tipSelfPayout` (emergency off switch, `null` = on). Readers `posTipCardKeptMode`, `posTipCardKeptByDefault`, `posTipSelfPayout`; `posBusinessOptionalFields`, `posBusinessOptionalChoices`, `posBusinessValues` and `legacyValues` know the new fields (a German value of the inner form such as `immer` never enters the model, an unknown value stays in `unknownValues`), `merge` and `PosSettingsClient.saveBusiness` check them like the cash fields. `tipKeptFor(business, [wanted, method])` takes a third positional argument `TipPaymentKind` (`cash` by default, unchanged behaviour; `card` decides by the card fields). "Kept" means for a card tip: the employee takes the amount in cash out of the drawer. The settings only take effect at accounts the backend has switched to card tips through the register. Reason: the owner chose the same three stages for card tips as for cash tips.
- **`tipStatus(method, kept)`** returns the one line at checkout and on the done page as a record `TipStatus` (`status`: `TipStatusKind.kept` | `.open`, `key`: `tip.line_cash_kept`, `tip.line_cash_open`, `tip.line_card_kept`, `tip.line_card_open`); the text comes from `labelText(key, {'amount': …})`. Reason: both registers must say the same words, and the line says what really happens, not the stage.
- **`RegisterReceiptClient.getMyTipBalance({drawerId, cashregisterId})`** (register path `/api/v3`, read without effect, `Aufrufe.getMyTipBalance`): "Mein Trinkgeld" of the logged-in person as `TipBalance` (`drawerId`, `claimScope`, `openCents` (negative when paid out too much), `keptTodayCents`, `currency`, `otherDrawers` of `TipBalanceOtherDrawer`). Without `drawerId` the main drawer of the register counts, an empty `drawerId` counts as none (like `getMyDrawerState`). An unreadable answer is a `KasseneckValidationError` (`kind: response`), never a balance of 0. Only a personal login; a shared device login or the owner gets `not_a_person_login`, appended to `posErrorCodes` in the order of the contract. `tipClaimScopes` (`per_drawer`, `per_person`, catalog `TRINKGELD_ANSPRUCH`) with the labels `tipClaimScopeLabels`. `claimScope` is a `String` here (a future value stays readable); npm types it as the union of the known values plus string. Reason: every employee sees her own stand and pays herself out.
- **Card tips taken in cash on the shift receipt:** `ShiftTipTotals.cardTipsTakenCents` (`int?`, read as sent, part of `paidOutCents`; `toJson` writes it only when it is set), `shiftTipLines` prints `shift_receipt.tip_card_taken` „davon Kartentrinkgeld“ after „genommen“ (only when not 0), `expectedPartKeys` gains `card_tips_taken` after `cash_tips`, and `ShiftSummaryReceipt.cardTipsTakenCents` carries the sum. `shiftReceiptLayout` prints `shift.part_card_tips_taken` „Kartentrinkgeld bar genommen“ with the negative sum right after „Bar aus Verkäufen“, also blind (like the movements); without the field or with 0 the receipt stays byte-identical. The new goldens `expected/shift-{interim,close}-card-tips.*` (manifest `shift-receipts-card-tips.json`, contract case plus a shallow `overlay`) and the shared cases `stored/card-tip-cases.json` are checked here too. Reason: start + cash + movements must add up to the expected cash on the receipt.
- **`RegisterCashregisterState.cardTips`** (from `listRegisterUsersForDevice`): `true` only when the account runs card tips through the register and the answer carries a real `true`; missing, `false` or anything else is `false`, and the register stays exactly as before. npm leaves the field out instead (`cardTips?: true`); a `bool` is the Dart form of the same rule.
- **hobex support:** `hobexSupport` (`package:kasseneck_api/hobex_hps.dart`, twin of `HOBEX_SUPPORT`) with `phone` `+43 662 2255-88`, `display` `0662 2255-88` and `availability` `24/7` (the owner's statement of 11.11.2026, extension 88 of the hobex head office). A record, so it cannot be changed, like the frozen object in npm. Meant only for a help window where hobex can help (fault at the hobex host, terminal not ready, wrong TID, the terminal answered and does not know the outcome), never for errors in the own network or at Kasseneck Connect; the labels `hobex_help.*` are in the text catalog. Reason: the owner wanted the number in a window of its own with the data hobex asks for.
- **HPS texts without the terminal receipt:** the hobex HPS terminal prints no receipt the cashier could check (owner, 12.11.2026). `HpsCodeReason.approvedWithCondition.hint` now says „weiß hobex“ instead of the terminal receipt (`hobex-hps-codes.json`). The text catalog gains the HPS versions `card_payment.unknown_hps`, `card_payment.unknown_with_id_hps`, `split.card_reverse_failed_hps`, `split.card_reverse_unknown_hps`, `split.card_already_reversed_hps`, the clarify window (`split.clarify_title`, `split.clarify_reference`, `split.clarify_busy`, `split.clarify_no_answer`, `split.clarify_manual`, `split.clarify_reason_*`), `card_payment.unclear_short` and the labels `hobex_help.*`; the texts without `_hps` keep their 1.0 wording for other terminals.
- **Further till texts** (generated from the contract): the card tip texts (`tip.line_*`, `done.tip_*`, `my_tips.*`, `cancellation.tip_deducted`, `tip_card_kept_mode.title`, `tip.card_kept_setting`, `tip_self_payout.title`, `tip_claim_scope.*`, `tip_payout.nothing_open` and the hints `tip.card_kept_setting_hint`, `tip.self_payout_hint`, `tip.overpaid_hint`, `tip.terminal_hint`), and `version.new_available`/`version.reload` (browser register only). `tool/texte_erzeugen.dart` knows the new file key `tipClaimScopeLabels`.
- **„genommen“ instead of „schon genommen“** (owner, 12.11.2026): `shift_receipt.tip_paid_out` now reads „genommen“ on the X/Z receipt and in the cash status, `my_tips.kept_today` „Heute genommen“, and `tip.kept_setting_hint` says „gilt als genommen“. Shorter, and the same word on the receipt, in the register, the panel and the shift PDF. Therefore the shift receipt goldens of the contract, the discount Z receipt golden `test/fixtures/kasse/rabatte-z-bon.json` (taken over from npm) and the two byte digests of the Z receipt with take-out in `test/printing/zwilling_bytestrom_test.dart` (58 mm `68c12b17…`, 80 mm `465e61f5…`, the same as npm 1.37.0) are new; nothing else in the byte stream changed.
- Contract pulled from npm `1.37.0` (`npm_version` in `zwillinge.yaml`; local tarball until the npm release, `tool/zwillinge.sh pruefen` against the registry follows the release). The till text catalog (`texte_katalog.dart`) and the layout of `special-characters` are regenerated for the version (the layout itself is unchanged). New tests: `kartentrinkgeld_test.dart` (twin of `kartentrinkgeld.test.ts`), `hobex_technik_test.dart`, the card tip goldens in `shift_sheet_test.dart`; `getMyTipBalance` runs through the contract cases in `kasse_v3_test.dart` and `kasse_schicht_test.dart`. Clarification tests stay in `hps_payments_test.dart` (group "Spaete Nachfrage (clarifyPayment)").

## 11.27.0 (2026-11-10)

Twin of `@kreiseck/kasseneck-api` `1.36.0`: deposit on invoice and credit-note positions, the EWP report (single-use deposit report) through the API key, and a cashbox token that is optional. Additive; every existing call, invoice and golden behaves as before.

- **`items[].deposit` on `issueInvoice` and `createCreditNote`:** a position that carries `deposit` is a deposit line for the position `depositFor` (index in `items`, 0 to 499). New `InvoiceItemDepositInput` (`depositTypeId`, `depositFor`, optional `gtin` of 8 to 14 digits, optional `ownFilling`) at `IssueInvoiceItemInput.deposit` and `CreditNoteItemInput.deposit`, and `InvoiceItemDeposit` (the same plus `depositKind`, `single_use` or `reusable`, set by the server) at `InvoiceItem.deposit`, read with `getInvoice` and `null` on every position without deposit. `toJson` writes `deposit` only when it is set. The five error codes `deposit_not_enabled`, `deposit_type_not_found`, `deposit_set_by_server`, `invalid_deposit_quantity` and `invalid_deposit` are appended to `invoiceErrorCodes`; the existing order is unchanged. Reason: a merchandise system that invoices beverages must be able to bill the deposit as its own lines, and the server prints and reports them. An unreadable `deposit` on a stored position (no `depositKind`, for example) is a response error, not a silently dropped field.
- **EWP report** (`/v3`, API key, only for businesses with the filler role): `KasseneckApi.getEwpReport(month:)` returns the report of a month `YYYY-MM` (`dueDate`, `provisional`, `test`, `lines` per GTIN with `domestic`, `foreign` and `sources` of the quantity, `warnings`, `extraQuantities`, `downloadedAt`); `downloadEwpReport(month:)` returns the CSV for the upload (`EwpReportFile` with `csv`, `filename`, `contentType`; it calls `getEwpReport` with `format: 'csv'`, and a closed month counts as downloaded afterwards); `setEwpExtraQuantities(month:, extraQuantities:)` replaces the extra quantities of the month (own consumption, sampling, donation ...; an empty list clears them) and returns the new report. Types `EwpReport`, `EwpLine`, `EwpLineSources`, `EwpMasterData`, `EwpWarning` (`code` is one of `ewpWarningCodes`: `gtin_not_registered`, `foreign_not_reportable`, `master_data_missing`, `negative_quantity`, `invalid_posting`), `EwpExtraQuantity` (`by` is the uid of the login or `'api'`), `EwpExtraQuantityInput`, and the list `ewpReasons` (`own_consumption`, `sampling`, `donation`, `theft`, `free_goods`, `stocktake`, `return`, `external_system`, `other`). An answer that is not a report throws a `KasseneckValidationError` (`kind: response`), an empty month throws before sending (`kind: request`). Both calls are repeatable (like `getFirstReceiptDate` or the terminal calls), not "outcome unknown". Reason: the report is due on the 5th of the following month, and a merchandise system that fills the beverages itself reports from its own data. The npm package passes the answer through as it is; here it is read into the types above, with the same checks of the shape.
- **`cashregisterToken` is optional on `KasseneckApi`** (twin of `apiKeyAuth` in npm 1.36.0): calls that belong to the business and not to a register (`listDepositTypes`, `getEwpReport`, `downloadEwpReport`, `setEwpExtraQuantities`) need only the API key. Without a token the header `cashregister-token` is not sent; an empty or blank token counts as no token (nothing throws, so an existing client built with an empty token keeps working); a call that needs a register answers `cashregister_token_missing`. `cashregisterToken` is now `String?` and `cashregisterId` throws a `FormatException` for `null` and reads an empty token as before (empty id). A token that is passed behaves as before. Reason: an integrator with only an API key and no register must be able to use the deposit and EWP calls.
- **Corrections of doc comments (no change of behavior):** `listDepositTypes` no longer says that the client demands the cashbox token.
- **Invoice texts:** npm 1.36.0 adds `pdf.totals.single_use_deposit`, `pdf.totals.head_rate`, `pdf.totals.head_net`, `pdf.totals.head_vat` and `einvoice.exemption.single_use_deposit` to its invoice text catalogue (the PDF and the e-invoice are built on the server). This package does not carry that catalogue; the contract file `invoice-texts.json` is pulled with the rest.
- Contract pulled from npm `1.36.0` (local tarball until the npm release; `tool/zwillinge.sh pruefen` against the registry follows the release). The till text catalog (`texte_katalog.dart`) and the layout of `special-characters` are regenerated for the version. New tests: `rechnung_pfand_test.dart`, `ewp_test.dart`, `kassen_token_optional_test.dart`.

## 11.26.1 (2026-11-10)

Twin of `@kreiseck/kasseneck-api` `1.35.1` (fix): fixes in the hobex HPS card payment (`package:kasseneck_api/hobex_hps.dart`). The first two were measured at the test terminal 3600335 (HPS 1.14.4, firmware 7.3.6, `tecstest.hobex.at`) on 10.11.2026; the reversal fix follows from the same lesson.

- **An accepted abort no longer means "nothing charged".** `HpsPayments.pay` and `refund` read `responseCode '0'` on `HpsClient.abort` as proof that the transaction was still abortable and returned `declined` with `HpsCodeReason.aborted`, without asking the status. Measured: an abort sent four seconds into a contactless payment of 0.01 EUR was answered with `'0'` "Authorized" after 0.18 s, and the running payment still ended **approved**; the status afterwards said approved as well. Now the answer to the abort decides nothing and only goes into `steps` (the entry starts with "Abbruch angenommen (0)"); the status query always follows: `'0'` -> `approved` with the status answer as `response`, a conclusive code (e.g. `9011` canceled) -> `declined`, `9027` -> keep asking, and only after an answer with a code to the payment the two-`9027` rule makes it `declined`. A payment without any answer, an accepted abort and a status that stays `9027` now ends as `unresolved` instead of `declined`: while a payment runs the status also answers `9027`, and how long an approval can still arrive after an accepted abort is not measured. When the till aborts a running payment itself (its own `HpsClient.abort` while `pay` still waits), the answer to the payment decides, as before. `HpsCodeReason.aborted` now only comes from a terminal code (`100002`).
- **A confirmed reversal after a host fault no longer means "nothing charged" either, and it now reverses the tip too.** After a host code that asks for a reversal (`HpsCode.sendReversal`, e.g. `9908`), `pay` used to return `declined` with `HpsCodeReason.voidedAfterHostFault` as soon as the void answered `'0'`. Now the status query always follows: `9011` -> `declined`, with `voidedAfterHostFault` if the void may have worked and `canceled` if it provably did not (the trail then no longer says "the reversal took effect"). Unless the void was provably not executed, a `'0'` in the status counts as "nothing new" like `9027`, and two of those end as `unresolved`. "Provably not executed" is an explicit positive list: not accepted (HTTP 409) or refused with a conclusive code that rejects the request itself (`HpsCode.rejectsRequest`, e.g. `9002`, the only one measured on a void, 27.08.2026), denies the cancellation (`cancelDenied`: `9023`, `9222`) or refuses the amount (`amountInvalid`). Everything else may have worked, explicitly codes that themselves mean "reversed" or "canceled" (`8009`, `100029`, `3053`-`3063`, `9032`, `9011`), abort codes (`100002`, `17`, `8004`), host declines and unknown codes. The void amount is now `amount + tip`, added in whole cents (no `0.30000000000000004`); without a tip the amount goes out exactly as before. `pay` checks before the first request that `amount` and `tip` are finite and fit into whole cents, and throws an `ArgumentError` otherwise (nothing is sent), so the void amount can never fail after the payment went out. Not measured at the device: the reversal after a host fault and a reversal amount with tip.
- **TID without leading zero.** `HpsClient` already stripped leading zeros; it now also strips surrounding ASCII white space (space, tab, LF, CR, VT, FF; the same fixed list as npm instead of `String.trim`, which also removes U+0085) and rewrites only a TID of digits with at least one digit other than `0`. Anything else (for example `0A600335`, which used to lose its zero) and a TID of zeros only stay unchanged, exactly as `normalizeHpsTid` in npm. The HPS answers `03600335` with `100108 "Invalid TID"` (measured for diagnosis and payment).
- Doc comments that called an accepted abort or a confirmed reversal a proof are corrected (`HpsPayments`, `HpsClient.abort`, `HpsClient.transactionStatus`, `CardPaymentOutcome.declined`, `HpsResult.reason`, `HobexCloudPayments`), as are `doc/kartenzahlung.md` (measurement, clarification path, reversal), `doc/befunde-fuer-hobex.md` (section 9 with the questions for hobex) and rule 2 in `AGENTS.md`. The purpose of the abort (ending a card flow that still waits) is described as an intent, not a guarantee, and "card already read" in the 10.11. measurement as an assumption.
- Contract pulled from npm `1.35.1` (local tarball until the npm release; `tool/zwillinge.sh pruefen` against the registry follows the release). The new contract file `hobex-hps-cases.json` (TID cases, receipt cases through `HobexReceipt.fromHps` + `toCardPaymentData` on the full measured payment answer and on a status answer in the v2 form of the shortened 10.11. notes, with and without `transactionId` (whether it is missing there is assumed, not measured), clarification cases including the reversal and `reversalAnswers` for every listed answer to the void) is computed by `test/hps_faelle_vertrag_test.dart`, the same cases as npm. Its card data is a test card (`541333******0021`, expiry `2912`); the real card data of the test terminal is gone from the contract (in `receipts/card-hobex-hps.json` the expiry only, goldens unchanged); real approval and receipt numbers of the test terminal in the tests and docs are replaced by invented ones or dropped.

## 11.26.0 (2026-11-10)

Twin of `@kreiseck/kasseneck-api` `1.35.0`: printer catalog for setting up a receipt printer through Kasseneck Connect with one click (`package:kasseneck_api/pos.dart`). Additive.

- `printerCatalogEntry(String? model)` returns the approved catalog entry for a model name as Connect reports it (mDNS, `GS I`), or `null` for an unknown model. `printerCatalogSettings(entry)` returns a `PrinterCatalogSettings` with `device` (`PosPaperSize`, `PosCodePage`, `PosCut`, `PosQrMode`, `drawerEnabled`; `toJson()` is a patch for `saveDevice`) and `paperSizeNeedsCheck`. Reason: the Kassen-App gets the same catalog as the browser till, offline and versioned with the package.
- **Paper width:** `paperSizes` lists the paper size settings that fit the model, `values.paperSize` is the factory setting, and `nativeCharsPerLine` the font A columns of the printer (data sheet); no size may lay out more characters than that. With more than one width `paperSizeNeedsCheck` is `true` and the till confirms the width with a test print at the first setup. `drawerEnabled` is only a proposal for the first setup; the till never overrides a choice the boss made.
- Only approved entries count; an entry that is not approved behaves like an unknown model. Approval needs a complete device test: every value field in `checked` (`PrinterCatalogValueField`, the code page with € and umlauts) and every paper width in `checkedPaperSizes`.
- Starting stock, not approved yet (so `printerCatalogEntry` answers `null` for every model in this version): Epson TM-m30III, TM-m30II, TM-T20III (80 mm by default, 58 mm with the paper guide according to the Epson data sheet), TM-m10 (58 mm only) and TM-T88VI, TM-T88VII. The TM-T88 models have 42 columns (180 dpi, 512 dots on 80 mm), so 48 characters do not fit: they get the till's 32-character layout (`mm58`) even with 80 mm paper, never propose `mm80` and need no width confirmation, until there is a 42-character setting.
- Model names are normalized exactly as in npm: `a-z` to upper case (ASCII only), any other character outside ASCII that is neither punctuation nor white space makes the name unknown, every run of other characters than `A-Z`/`0-9` becomes one `-`, and one leading manufacturer of the catalog in use is dropped, the longest first. Separators stay, because `TM-T20II-i` is a model of its own; `TM-T20IIi` without the hyphen cannot be told apart from `TM-T20III`.
- The value types are the existing enums of the device settings; their `value` is the only mapping to the contract names. `cut` is `partial` or `none`, `qrMode` `escpos` or `raster`, `charsPerLine` must match the factory paper size. A catalog that breaks a rule fails in the tests (`printer-catalog.json`, same cases as npm), never silently at run time.
- Contract pulled from npm `1.35.0` (local tarball until the npm release; `tool/zwillinge.sh pruefen` against the registry follows the release).

## 11.25.0 (2026-11-09)

Twin of `@kreiseck/kasseneck-api` `1.34.0` (gap): `KasseneckApi.listDepositTypes()` reads the deposit settings and deposit types of the business with the API key (`Future<DepositSettings?>`), next to `listReceipts`. Additive.

- `listDepositTypes` takes no parameters. `deposit: null` (deposit switched off) returns `null`; an answer without a readable `deposit` block throws a `KasseneckValidationError` (`kind: response`). Like the npm client, the Dart client still asks for the till token; the server does not check it for this call.
- `DepositSettings`, `DepositType` and `DepositAmount` are now also exported from `kasseneck_api.dart`.
- `unfixTerminal` is known by name only (`Aufrufe`); the package has no method of its own for it. `terminalErrorCodes` gains `terminal_fixed` and `terminal_device_fixed`, and a test now compares the list with `errorCodes.terminal` of the contract.
- The till text catalog is taken over from npm `1.33.0`/`1.34.0` with the generator (`tool/texte_erzeugen.dart`): `terminal.several_found`, `terminal.tid_not_found` and `connect.local_network_blocked` (web only), placeholders `hosts` and `tid`.
- Doc comment of `sell`/`autoDeposits` corrected: without `autoDeposits` (or with `false`) the server derives no deposit and only checks explicit deposit lines; it is not a server default.
- Contract and `special-characters` layout pulled from npm `1.34.0`.

## 11.24.1 (2026-11-09)

Twin of `@kreiseck/kasseneck-api` `1.32.1` (fix): `RegisterReceiptClient.sell` and `KasseneckApi.sellReceipt` no longer refuse a deposit payout before sending. A receipt with a `deposit_return` line and one negative cash payment (no `tenderedCents`, no `tipCents`, at most the sum of the return lines) goes out; the new helper `depositPayoutCents` and the `depositReturnCents` argument of `paymentsError` carry the rule. Without empties a negative payment is still refused; empties with a positive amount stay an ordinary sale.

- `checkoutTotals` with `deposit`: `reason` of a deposit preview error is now the sentence (e.g. "Pfand gibt es nur für ganze Stück."), like every other `reason`, not the catalog key; `depositCode` stays the /v3 code.

Reason: the server allows this payout (`istLeergutAuszahlung`), but the client check demanded `amountCents > 0` unless the receipt was a voucher payout.

- `checkExternalVoucherArticle`: an article marked as external voucher with a non-empty `deposits` list is refused with reason `deposit` (text "Ein fremder Gutschein hat kein Pfand."), like the backend; an empty or missing list stays allowed.

## 11.24.0 (2026-11-09)

Twin of `@kreiseck/kasseneck-api` `1.32.0` (gap): `RegisterReceiptClient.sell` and `KasseneckApi.sellReceipt` send `autoDeposits` and `onPremises` to `createReceipt`, and refuse a `deposit` line that carries an `articleId` before sending (`invalid_deposit`). Additive; without the new parameters the payload is byte-identical.

Reason: 11.23.0 could preview and book deposit in the basket, but the sale had no way to ask the server for it. Without `autoDeposits: true` the server derives no deposit lines, so a till with deposit would run into `payments_sum_mismatch` on every sale with a deposit item.

- **`autoDeposits`** (`bool?`): the server sets the deposit lines from the articles. **`onPremises`** (`bool?`): consumed on the premises (`true`) or taken away (`false`); otherwise the till default applies. Both are only sent when set.
- New test `test/beleg_pfand_felder_test.dart` covers both ways (payload with and without, deposit line with `articleId`).

## 11.23.0 (2026-11-09)

Twin of `@kreiseck/kasseneck-api` `1.32.0` (contract files pulled from the registry, copy proven real by `tool/zwillinge.sh pruefen`): deposit and returnable containers (Pfand and Leergut) at the till. Additive; baskets, receipts and settings without deposit read, send and print exactly as before (all existing goldens unchanged, the contract grew by the receipts `deposit` and `deposit-return`).

Reason: a business that sells drinks charges deposit on single-use and reusable containers and takes empties back. The till shows the deposit under its item before the sale, adds it to the amount due exactly as the server books it, and a returned empty is a line in the basket; the receipt prints both the way the server layout does.

- **Models** (`lib/pos.dart`): **`DepositType`** (`kind` `single_use` | `reusable`, `type`, `amounts` as **`DepositAmount`** with a start day, `returnRate`, `used`, `active`), **`DepositSettings`** (block `deposit` of `getKasseSettings`, `PosSettings.deposit`), **`DepositEntry`** (`PosArticle.deposits` and `ArticleGroup.deposits`: pieces of a deposit type per item, optional `gtin`, `ownFilling`; `null` = like the group, `[]` = none), **`DepositSharedReturnPoint`**, **`CashRegisterDeposit`** (`RegisterCashregisterState.deposit`, `returns`: `here` takes empties back), constants `depositReturnModes`, `depositOnPremisesDefaults`, `depositKinds`, `depositContainerTypes`. `KasseneckItem` knows the kinds `deposit` and `deposit_return` (`isDeposit`, `isDepositReturn`, `depositTypeId`, `depositFor`, `depositKind`, `perUnit`, `gtin`, `ean`, `ownFilling`, `codes`). `KasseneckReceipt.onPremises` and **`KasseneckReceipt.sharedReturnPoint`**.
- **Preview as the server computes it:** **`depositsFor`** (article before group; an external voucher never carries deposit), **`depositAmountOn`** (amount on a Vienna day), **`viennaDay`**, **`withDepositLines`** (`DepositPreviewInput` → `DepositPreviewResult`: derives deposit lines for articles, checks explicit `deposit` and `deposit_return` lines, recomputes `addOnOf` and `depositFor`; the codes are the `createReceipt` codes in `depositPreviewErrorCodes`), **`depositReturnLine`** (the line the server books for returned empties). Twin of the backend, byte for byte on the 32 cases of `deposit-cases.json`.
- **Basket** (`Cart`, `Position`, `CartLine`): **`DepositPreviewContext`** (`articles`, `groups`, `depositTypes`, `day`, `onPremises`, `smallBusiness`, `cashRegister`) and **`Cart.lines(mode, {deposit})`**: with a context, the deposit appears as a derived sub-line (`CartLine.derived`, `Position.depositOf`) directly under its item, after its add-ons; its quantity follows the item, it cannot be changed or deleted on its own, and deleting the item deletes it. **`Cart.deposits(context)`** (→ **`CartDeposits`**: lines per item, `totalCents`, or the `code` the server would answer). **`Cart.addedReturn`** puts returned empties into the basket as a negative `deposit_return` line (`CartLine.isReturn`, `Cart.hasReturns`, `goodsCents`, `returnCents`; plus and minus through `Cart.withQuantity`, same type adds up, at most 1000 pieces per line (more throws a `StateError`, the basket stays unchanged), learned `codes` stay only for their quantity). Without a context everything is as before.
- **Checkout:** **`checkoutTotals(cart, business, state, {deposit})`** counts the deposit and the empties in the amount due (the receipt discount never touches them; checked against `receiptDueCents`). New fields `CheckoutTotals.depositCents`, `returnCents`, `payoutCents`, `depositCode`: when the empties are worth more than the purchase, `dueCents` is negative, `payoutCents` is the cash payout, tips drop out, and `cashPayment` carries the negative amount. An error of the preview blocks (`ready` false, `reason` = `depositErrorMessage(code)`). `subtotalCents` is the goods without deposit and empties; `amountDue` lets a negative amount through only with empties in the basket. **`receiptItems`** leaves derived deposit out (the server books it, send `autoDeposits: true`) but sends the empties as `deposit_return` lines.
- **Amount due** (`receiptDueCents`, `receiptDueBreakdown`): deposit and empties pass through in the bucket of their rate (after discount, outside the cap of vouchers), `ReceiptDueBreakdown.payout` (`'deposit'`) marks a cash payout of empties; `distributeDiscount` skips them.
- **Return codes:** **`ReturnCode`**, **`ReturnCodeEntry`**, **`ReturnCodeMatch`** and **`matchReturnCode`** (learned code, then GTIN of a deposit entry, then article code: `ean`, `number`, `internalCode`; only active deposit types), `RegisterReceiptClient.learnReturnCode` / **`listReturnCodes`** (`learnMyLeergutCode`, `listMyLeergutCodes` in `Aufrufe`). `RegisterUserPerms.depositReturn` with **`depositReturnOf`** (missing = granted).
- **Receipt without server layout** (`PrintPaper.setKeckReceipt`, `KeckReceiptWidget`): the deposit is an indented `  + …` sub-line under its item after the add-ons, a returned empty its own line, under the tax table the line `Pfand, nicht steuerbar` when single-use deposit lies on the 0 % rate, the footer `Leergut-Rückgabe: <name>, <address>` with the shared return point, and a receipt of empties only gets the heading `Leergut-Rückgabe` and `Bar ausgezahlt` instead of the payment line. Test against the goldens `deposit` and `deposit-return` (`test/pfand_bon_test.dart`).
- **Stored receipts:** `migrateStoredReceiptJson` reads the stored form of deposit and add-ons like `/v3`: `kind` `pfand` / `pfand_rueckgabe`, `pfandartId`, `pfandZu`, `pfandArt` (`einweg` / `mehrweg`), `jeStueck`, `eigen`, `zusatzZu` on the items (also in `cancellations[]`) and `vorOrt`, `pfandStelle` (`name`, `adresse`) on the receipt; an English key wins, the input stays untouched.
- **Texts and codes:** `depositErrorMessage(code)` for the twelve deposit codes (`posErrorCodes`) and the eight new `createReceipt` codes (`receiptErrorCodes`); `tool/texte_erzeugen.dart` reads the new mapping `depositErrors` of `pos-texts.json`.
- Contract `1.32.0` pulled (surface, `deposit-cases.json`, `return-code-cases.json`, receipts and goldens `deposit`, `deposit-return`, `v3` with the deposit fields), character-set layout regenerated (version and origin only).

## 11.22.0 (2026-11-08)

Twin of `@kreiseck/kasseneck-api` `1.31.0` (contract files pulled from that version): external vouchers at the till. Additive; articles, groups and receipts without the new field read, print and send exactly as before (all existing goldens unchanged).

Reason: a business with its own voucher system sells its vouchers through a tile, so nobody types the kind every time; the article editor needs the same rules as the server to say why an article cannot be saved.

- **`PosArticle.externalVoucher`** (enum **`ArticleExternalVoucher`**: `multiPurpose`, `singlePurpose`; wire values `multi_purpose`, `single_purpose` in `articleExternalVoucherTypes`; getter `voucherType` for the wish): the article is a tile for an external voucher. The till asks for the voucher number (`checkExternalVoucherNumber`) and, without a price, the amount, and sends `KeckVoucher(source: voucherSourceExternal, action: sell, type: …, number: …, amountCents: …, vatRateBp: …)` instead of an item (`vatRateBp` only for single-purpose, from the article's rate). The reader always sets it; an unknown value becomes `null`. `toJson` writes it.
- **Article rules** `checkExternalVoucherArticle(Map)` (`/v3` form, e.g. `PosArticle.toJson()`) and `checkExternalVoucherValue`, twin of the backend's `fremdgutschein-artikel-core` (`pruefeArtikel`/`pruefeWert`): reasons `externalVoucherArticleReasons` in the server's order (`invalid_type`, `service_voucher`, `add_ons`, `stock_tracked`, `reference`, `asks_quantity`, `rate_required`, `invalid_rate`, `price_required`), the `data.grund` of `article_external_voucher_invalid` (`articleExternalVoucherInvalid`). Single-purpose needs a rate of the till (`articleExternalVoucherVatRates`, percent: 20, 13, 10, 4.9, 0, 19; 0 = sold exempt). `reference` blocks as in JavaScript (an empty text or `0` does not). Contract cases `external-voucher-article-cases.json`, byte for byte the backend's `fremdgutschein-artikel-faelle.json`. Saving articles stays with the customer area (no call in this package).
- **Tile lock** `externalVoucherTileBlock(article, externalVouchers)` → `null`, `not_enabled` (release `off` or not known yet) or `type_not_enabled` (single-purpose without `all`), the rule the server applies to the receipt (`externalVoucherTileBlocks`); sentences in `externalVoucherTileMessages`.
- **Add-on tiles:** `isSelectableAddOn` gains the reason `external_voucher` (`addOnBlockReasons`): an external voucher article is never an add-on, it would be booked as a normal line. `add-on-cases.json` re-pulled (article `fremd`).
- **Texts:** messages `external_voucher.not_enabled`, `external_voucher.type_not_enabled`, `cancellation.external_voucher_check`, `settings.external_vouchers_hint`, `external_voucher_article.*` (one per reason plus `invalid`, mapped in `externalVoucherArticleMessages`, `externalVoucherArticleErrorMessage(code, reason)`); labels `external_voucher.number`, `.title`, `.kind`, `.kind_value`, `.kind_service`, `.rate`, `.taxed_with`, `.line_name`, `voucher.payout_source_own`, `voucher.payout_source_external`, `settings.external_vouchers` with its three stages (`externalVouchersLabels`), `article.external_voucher`; kind labels in `externalVoucherKindLabels`. `tool/texte_erzeugen.dart` reads the four new mappings of `pos-texts.json`.
- **Own code shape** `ownVoucherCodeShape(text)` → `valid` | `checksum` | `length` | `none` (`ownVoucherCodeShapes`), read like `checkExternalVoucherNumber` (JavaScript trim, `.`, `_`, `/` as `-`, then the normalisation of `VoucherCode`): `valid` runs as own voucher, `checksum` (12 characters of the code alphabet, wrong check character) and `length` (pattern `4-4-x` with real hyphens and the wrong length; with `.`, `_` or `/` as separators it is `none`, so numbers like `WEIN.2026/7` open no question) make the till ask (`external_voucher.looks_like_own_code`, button `external_voucher.use_as_external`), `none` opens the external voucher sheet directly. Reason: a twelve-digit web shop number should not silently turn into a failed own code; only `valid` is refused by the server.
- **Tip kept in three stages:** `PosBusinessSettings.tipKeptMode` (enum `PosTipKeptMode`: `ask`, `always`, `never`; optional without default like `tipStart`, an unknown value stays in `unknownValues`, the old inner values `fragen|immer|nie` in `legacyValues`), `posTipKeptMode(business)` (missing or unknown → `ask`) and `tipKeptFor(business, [wanted])` → `TipKeptDecision` (`showSwitch`, `kept`): `ask` shows the switch with `wanted`, else `tipKeptByDefault`; `always`/`never` show none and keep resp. leave open, a choice does not count. `kept` goes out as `KeckTip.keptByEmployee`. `saveBusiness` takes only catalogue values. Texts `tip_kept_mode.title|always|never|ask` (mapped in `tipKeptModeLabels`), `tip.kept_hint`, `tip.open_hint`. Reason: a business wants cash tips always kept (or never) without a switch at every sale; Web and app decide with the same rule.
- **Discount presets:** `PosBusinessSettings.discountPresets` (`List<PosDiscountPreset>?`, `PosDiscountPreset` = `name`, `kind` (enum `PosDiscountPresetKind`: `percent`, `amount`), `percentBp` or `amountCents`; list `posBusinessOptionalLists`; optional without default, absent = not stored, the reader drops an entry with an unknown kind, a missing name or a non-integer value field). `posDiscountPresets(business)` is the effective list (stored ones, even empty, else `discountChips` as nameless percent presets), `discountPresetChipText(preset)` the chip text (`Mitarbeiter-Rabatt 20 %`, `Stammkunde 5,00 €`), `discountChipsFromPresets(presets)` the mirror into `discountChips` for older tills (percent presets in order, equal values once, amounts drop). `checkDiscountPresets(list)` → `DiscountPresetsCheck` (`ok`, `value`, `code` = `invalidDiscountPreset`, `errors` as `DiscountPresetError` with `index`, `field`, `reason`, `message`): at most 5, name 1 to 24 characters after trimming without control characters, unique ignoring case, kind with exactly its value field (percent 0.1 to 100 in steps of 0.1, amount 0.01 to 1,000,000 €); `saveBusiness` runs it before sending (`KasseneckValidationError`, `business.discountPresets[i].field: sentence (invalid_discount_preset)`), `posSettingsChanges` sends the list as a whole. Error code `invalid_discount_preset` in `posErrorCodes`; old inner value mapping `discountPresets[]` (`prozent|betrag`) in `legacyValues`. Cases `discount-preset-cases.json` pulled byte-equal with the backend. Texts `discount_presets.*`, `discount_preset.*` (one sentence per reason), `discount.preset_over_total`.
- **Discounts on Z and X receipt:** `ShiftRunningTotals.discounts` and `ShiftSummaryReceipt.discounts` (`List<ShiftDiscount>?`: `name`, `cents` granted (positive), `count` receipts; the server sends it from the first discount on, absent = none, display only). `shiftReceiptLayout` prints the block `Rabatte` after the non-cash lines and before `Belege` (`discountBlockLines`: per name `<Name> (n×)` with the deduction, from two entries also `Rabatte gesamt`, empty name = `Rabatt`, a fully cancelled name with 0 cents drops out); without discounts the receipt is byte-equal to before. Golden `rabatte-z-bon.json` taken from npm (`test/fixtures/kasse/`). Texts `shift_receipt.discounts`, `.discounts_total`, `.discount_line`, `.discount_unnamed`.
- **Custom discount at the till:** `PosBusinessSettings.customDiscountAllowed` (`bool?`, stored `rabattFrei`; in `posBusinessOptionalFields`, sent only when stored, `null` = allowed as before). `false` = the till offers only the discount chips, no free amount or percent field; `posCustomDiscountAllowed(business)` returns the effective value. `merge` and `saveBusiness` take it like `tipKeptByDefault` (only `true`/`false`).
- Contract `v3` re-pulled (`externalVoucher` on articles, catalog `ARTIKEL_FREMDGUTSCHEIN`, `business.customDiscountAllowed`), character-set layout regenerated (version and origin only).

## 11.21.0 (2026-11-07)

Twin of `@kreiseck/kasseneck-api` `1.30.0` (contract files pulled from that version): external vouchers and receipt webhooks (backend November 2026). Additive for requests, receipts and settings without the new fields (they read, send and print exactly as before, all existing goldens unchanged); see the note on `InventoryWebhookEvent` below.

Reason: a brewery with its own merchandise management sells and redeems its vouchers at the till. Tax has to be right on the receipt, and its system books the balance from `receipt.created`.

- **External vouchers** (`KeckVoucher.source` = `voucherSourceExternal` (`'external'`), `KeckVoucher.number`, getter `isExternal`): a voucher of another system sold, redeemed or paid out at the till. Wish `KeckVoucher(source: voucherSourceExternal, action: sell | redeem | payout, type: VoucherType.multiPurpose | .singlePurpose, number: …, amountCents: …)`; single-purpose with `vatRateBp` from `externalVoucherVatRatesBp` (the till's rates, `0` = sold exempt), optional `taxedWith` on redeem/payout (1 to 40 characters, no control or format characters), payout with `reason`. No code, no balance, no check: the business states kind, rate and amount. `toPayload` and `toJson` carry `source` and `number`, `fromJson` reads them. `externalVoucherIsValid` is the form check (also behind `KeckVoucher.isValid`); a sale needs no voucher type (`typeId`), so no `voucher_type_required`.
- **Number rule** `normalizeExternalVoucherNumber` / `checkExternalVoucherNumber` (→ `ExternalVoucherNumberCheck` with `ok`, `number`, `code`), twin of `gutschein-core.normiereFremdnummer`/`istEigenerCode`: trim the white space of JavaScript's `trim` (ASCII, U+00A0, U+1680, U+2000–U+200A, U+2028, U+2029, U+202F, U+205F, U+3000, U+FEFF; not U+0085, which Dart's `trim` would drop), no Unicode normalisation, then `^[A-Za-z0-9\-_./]{1,40}$`. A valid own voucher code is refused first (`external_voucher_number_is_own_code`), also with `.`, `_` or `/` between its groups (`7148.FGQA.935K`; only the check reads them as `-`, the number keeps its spelling); look-alikes such as the Kelvin sign U+212A are never folded and make the number invalid. Constants `voucherSources`, `externalVoucherNumberMax`, `externalVoucherTaxedWithMax`.
- **Own wishes:** `number`, `source`, `taxedWith` and `vatRateBp` make an own wish invalid (the server answers `voucher_invalid`). npm also refuses them as `null`; in Dart a `null` field never goes out (`toPayload` omits it), so there is nothing to refuse.
- **Amount due** (`receiptDueCents`, `receiptDueBreakdown`, `receiptDueBreakdownForLines`, `voucherRedeemMaxCents`, `voucherRedeemMaxCentsForLines`): external vouchers go the same tax way as own ones (multi-purpose as flow, sale in the 0 % bucket from the cut-off day, single-purpose as minus line in its rate, exempt or small business spread over the basket, payout in its bucket), without balance and check. New parameter `externalVouchers` (`PosExternalVouchers`; else `voucherSettings.externalVouchers`; without either only the server checks the release): `off` → `external_voucher_not_enabled`, single-purpose without `all` → `external_voucher_type_not_enabled`, plus `external_voucher_number_invalid`, `external_voucher_number_is_own_code`, `external_voucher_duplicate` (same normalised number twice) in the order of the server (`ReceiptDueError.voucherErrorCode`). Tested against every external case of the backend's `stored/voucher-cases.json` (amount due, counter, buckets, rejection code).
- **Receipt without server layout** (`PrintPaper.setKeckReceipt`, `KeckReceiptWidget`): `Gutschein Nr. <number>` instead of the mask; redemption of a single-purpose voucher with `  Einzweck, versteuert mit <taxedWith>` (only with `taxedWith`, without „Beleg“), multi-purpose after „Zwischensumme“, payout `Auszahlung Gutschein Nr. …` with its reason, a multi-purpose sale before the cut-off day `1  x Gutschein Nr. <number> (Mehrzweckgutschein)` with `  USt bei Einlösung`; never „Rest am Gutschein“ (only the other system knows the balance). Sale lines with a position come from the server. New goldens `voucher-external-redeem` and `voucher-external-sale`.
- **Settings:** `PosVoucherSettings.externalVouchers` (enum `PosExternalVouchers`: `off`, `multiPurpose`, `all`; wire values in `externalVouchers`): always set by the reader, missing or unknown is `off` (closes only the external voucher, never the block). `toJson` now always writes `externalVouchers`.
- **Texts:** messages `voucher_error.external_not_enabled`, `.external_type_not_enabled`, `.external_number_invalid`, `.external_number_is_own_code`, `.external_duplicate` (words of the backend), mapped by code in `voucherErrorMessages`.
- **Receipt webhooks:** `inventoryWebhookEvents` gains `receipt.created` and `receipt.cancelled` at the end (`receiptWebhookEvents`); `parseInventoryWebhookEvent` reads them into **`InventoryReceiptCreatedEvent`** (`ReceiptCreatedEventData`: `receipt`, `truncated`, `hint`) and **`InventoryReceiptCancelledEvent`** (`ReceiptCancelledEventData`: also `cancellationOf`, `cancelledItems` as `ReceiptCancelledItem` (`index`, `quantity`), `refunds` as `ReceiptRefund` (`refundOf`, `amountCents`, `method`)). `receipt` is the raw receipt object as `listReceipts` with `view: full` delivers it: `inventory.dart` runs without Flutter, `KasseneckReceipt` does not; in an app read it with `KasseneckReceipt.fromMetadata(data.receipt, const {})`. Signature check unchanged. `inventoryErrorCodes` gains `webhook_event_not_available` after `server_error` (where the contract has it): an event whose module the account lacks. **Note:** `InventoryWebhookEvent` is sealed; a `switch` without `default` over all subclasses needs a case for the two new ones (as with 10.4 and 10.5).
- **Deprecated:** the value voucher of the old form with a freely typed code, at wish level only: new factory `KeckVoucher.legacyValue` (`@Deprecated`) names that way; `VoucherType.value` stays undeprecated, receipts carry it for every multi-purpose entry. The server still accepts the wish and answers with `deprecation`, now read into `KasseneckReceipt.deprecation` (not in `toJson`, like `replayed`).
- Contract cases `stored/voucher-cases.json` (byte copy of the backend's `gutschein-faelle.json`) and goldens pulled with 1.30.0; text catalogue and character-set layout regenerated (version and origin only), probe of the backend package version on 0.38.0.

## 11.20.0 (2026-11-07)

Twin of `@kreiseck/kasseneck-api` `1.29.0` (contract files pulled from that version): card terminal access, managed centrally by Kasseneck. Additive.

Reason: three apps use the same card terminal app on the phone. Until now someone typed its login and terminal ID on every device, and moving a terminal ID to another phone meant waiting for a code by email. The backend now holds the logins, assigns a free terminal ID and fetches that code from the account's mailbox; the apps only need these calls.

- **`KasseneckApi.registerTerminalDevice({label, platform, app, requestedBy})`** → **`TerminalDeviceRegistration`** (`deviceId`, `deviceSecret`). The secret comes in this answer only: keep it in secure storage, never log it. `label` 1 to 60 characters, `platform` `android` or `ios`, `app` 1 to 40 characters (e.g. `kasse/1.0.12`), `requestedBy` 1 to 80; checked before sending (`KasseneckValidationError`, `kind: request`). Live environment only (`terminal_test_environment`).
- **`KasseneckApi.getTerminalAccess({deviceId, deviceSecret, platform, app, label})`** → sealed **`TerminalAccess`**: **`TerminalAccessGranted`** (`username`, `password`, `terminalId`, `terminalName`, `accountId`, `autoCode`, `codeFormat` (`TerminalCodeFormat`: `length`, `labels`), `setup` (`TerminalSetup`: `state`, `since`), `updatedAt`) or **`TerminalAccessUnavailable`** (`reason` `no_free_terminal`, `terminals` as `TerminalListEntry`: `terminalId`, `name`, `lastUsedBy`, `lastUsedAt`). `available` tells them apart, a `switch` without `default` covers both.
- **`KasseneckApi.claimTerminal({deviceId, deviceSecret, terminalId, label})`** → `TerminalAccessGranted`: takes over a terminal ID of the own business.
- **`KasseneckApi.requestTerminalCode({deviceId, deviceSecret, platform, requestedBy})`** → status (`searching` and the other values of `terminalCodeStatuses`). Only with `autoCode`; otherwise `terminal_code_manual`.
- **`KasseneckApi.getTerminalCode({deviceId, deviceSecret})`** → **`TerminalCodeState`** (`status`, `code`, `source` `mailbox`|`support`, `validUntil`, `setup`). On Android the server hands out the code exactly once.
- **`KasseneckApi.reportTerminalLogin({deviceId, deviceSecret, terminalId, success, newOnDevice})`** and **`KasseneckApi.reportTerminalReady({deviceId, deviceSecret})`** (`Future<void>`).
- **`parseTerminalCode(text, {length, labels})`** for the app's paste button: the code alone, or a pasted email text with „label:“ (colon required) followed by exactly `length` letters or digits; exactly one distinct code, otherwise `null`. Runs every case of the backend's contract file (`test/fixtures/terminal/genius-code-faelle.json`, a byte copy).
- **Constants** `terminalErrorCodes` (`terminal_not_enabled`, `terminal_test_environment`, `terminal_device_unknown`, `terminal_device_blocked`, `invalid_terminal_device`, `too_many_terminal_devices`, `terminal_not_in_business`, `terminal_code_manual`, `terminal_code_rate_limited`, `terminal_not_assigned`, `server_error`), `terminalPlatforms`, `terminalCodeStatuses`, `terminalSetupStates`, `terminalCodeSources`, `terminalNoFreeTerminal`, `terminalCodeLengthDefault`, `terminalCodeLabelsDefault`.
- Password, device secret and code appear in no `toString` and no error message of the package. Times are `DateTime` in UTC, an unreadable time is `null`.
- **`unknownOutcomeCalls`** gains `registerTerminalDevice` and `getTerminalCode` (as in npm 1.29.0): after a timeout or network error their outcome is unknown. A lost registration leaves a device without its secret that counts against the business's limit (`too_many_terminal_devices`); a lost `getTerminalCode` answer may have used up the code on Android (request a new one). The other five are safe to repeat with the same input and stay `rejected`.

## 11.19.0 (2026-11-06)

Twin of `@kreiseck/kasseneck-api` `1.28.0`: shift flow, interim count, tip kinds. Additive; the Z receipt gains one line (see below).

- **`RegisterReceiptClient.recordMyShiftCount`** (new call, `Aufrufe.recordMyShiftCount`, an unknown outcome on a timeout): interim count during the shift, the shift stays open. Answer `ShiftCountResult` (expected, counted, difference). Same `idempotencyKey` gives the same answer and no second entry. Reason: the register counts the drawer at the shift change without closing.
- **`closeMyShift(countedBeforePayout:)`**: the count is the stand before the tip payouts of the same request; the server stores the raw value (`Shift.countedBeforePayoutCents`) and works out actual and difference with the stand after the payout. Only `true` is sent.
- **Models:** `DrawerState.lastShift` (`LastShift`; `null` is a statement, a missing key stays missing, `lastShiftGiven` tells them apart), `Shift.openingCounted`, `expectedParts` (`ShiftExpectedPart`, keys in `expectedPartKeys`), `cashTipsInDrawerCents`, `interimCounts`, `interimDifferenceCents`, `differenceParts` (`ShiftDifferencePart`, types in `differencePartTypes`), `countedBeforePayoutCents`; the same on `ShiftSummaryReceipt` plus `countedBeforePayoutDenominations`. New movement type `interim_difference` (set by the server only, not in `manualMovementTypes`).
- **Z receipt (`shiftReceiptLayout`):** lines „Zwischenzählung“ (cash block), „Gezählt“ with denominations before the actual, „davon Zwischenzählung HH:mm“ / „davon Abschluss“ after the difference, and „Anfang übernommen, nicht gezählt“ whenever the receipt says `openingCounted: false`. Because the backend now sends that flag for every taken-over start, the contract goldens for shift receipts (`shift-close*`, `shift-interim`, duplicate) changed by exactly that one line; the byte digests „Z-Bon mit Entnahme“ are `44f5b442…d845` (58 mm) and `07e4b23d…c340` (80 mm). Receipts without the new fields print as before.
- **Settings (optional, no default, only sent when stored):** `business.tipKinds` (`List<PosTipKind>`), `business.tipStart` (`PosTipKind`), `device.cartWidth` (`PosCartWidth`); readers `posTipKinds`, `posTipStart`, `posCartWidth` (all three kinds, start percent or the first offered kind, width narrow without a value). A value this package does not know stays verbatim in `unknownValues` and is reported by `unknownPosSettingValues`; values of the 0.x form are dropped. `merge` and `saveBusiness`/`saveDevice` check the form before sending (non-empty list, no duplicates, values from `posBusinessValues`/`posDeviceValues`, `null` is an error on save). New `posBusinessOptionalChoices`, `posDeviceOptionalChoices`.
- **`roundUpSuggestions(amountCents)`**: three ascending totals above the base amount for the tip kind „Aufrunden“, integers only; contract cases `tip-round-up-cases.json`.
- **Texts:** about sixty new labels (shift start, count, tip split, cart width `settings.cart_width_*`, Z receipt lines `shift_receipt.*`) and the messages `shift.started_taken_over`, `tip.summary`, `tip.total_below_sum`, `shift.interim_saved`. Names that deviate from the first plan, as npm named them: `shift.close_title_numbered`, `shift.running_since_drawer`, `tip.remainder_is_tip`; `shift.taken_over_unchecked` is a label.
- **`ShiftRunningTotals.ownerTips`** (`ShiftOwnerTip`) and **`unassignedTipCents`** as in npm 1.28.0: taxable owner tips and tips without a recipient, display only, read as sent (`null` = none).
- **Texts, inspection page:** labels `zero_receipt.done_title`, `zero_receipt.back`, `dep.export`, `dep.period_question`, `common.close`, `shift.band_cash` the labels `tip.revenue_title`, `tip.revenue_badge`, `tip.unassigned` and the messages `shift.finish_step_first`, `tip.revenue_hint`, `tip.unassigned_hint` as in npm 1.28.0 (zero receipt shown like a sale receipt and printed right away, DEP period asked after „DEP exportieren“).
- **Texts, addendum:** 15 more labels as in npm 1.28.0 (`shift.state_closing`, `shift.state_interim`, `shift.tips_paid_out`, `shift.difference_none`, `shift.start_new`, `shift.drawer_from_to`, `shift.running_since_by`, `shift.z_receipt_printed`, `shift.count_now`, `shift.interim_entry`, `drawer.open`, `time.today_at`, `tip.summary_percent`, `settings.tip_kinds`, `settings.tip_start`).

## 11.18.0 (2026-11-05)

Twin of `@kreiseck/kasseneck-api` `1.27.0`: add-on tiles. Additive.

- **`ArticleGroup.addOns`** and **`PosArticle.addOns`** (`List<String>?`; on the article `null` = like the group, empty = none, otherwise its own list). Reason: a nail salon sells many add-ons (nail art, repair per nail, hand massage) that had to be searched as a separate group; tapping the main service now opens a sheet with its add-ons.
- **`KasseneckItem.addOnOf`**: index of the main item on the same receipt; read and written only when set. The backend rejects a reference that does not point back to a goods item that is itself no add-on (`invalid_add_on_reference`, now in `receiptErrorCodes`).
- **Helpers** `addOnsFor` (effective list for the sheet), `isSelectableAddOn` (reason why an article cannot be an add-on), `addOnReferencesValid`, `addOnsOfItem` (cancellation pre-selection), `addOnRemap`, `addOnDisplayOrder`, `isValidAddOnAt`, `orderAddOnLines`, `addOnsMax`, `addOnBlockReasons`; same contract cases as npm and the backend (`add-on-cases.json`).
- **Cart:** `Position.addOnOf` and `CartItemDraft.addOnOf` hold the line id of the main line (not an index, so removing or splitting lines never breaks a reference). `Cart.added` places an add-on behind its main line, `Cart.removed` and `withQuantity(id, 0)` remove the line together with its add-ons, `Cart.hasAddOns` is new, `lines()` keeps add-ons behind their main line. `bookTile` bundles an add-on only under the same main line and never bundles onto a main line that has add-ons. `receiptItems` orders add-ons behind their main item and sets `addOnOf`.
- **Receipt:** the grid wraps a left column with leading spaces with a hanging indent (a following „+ “ counts), as in npm. The fallbacks without server layout (`setKeckReceipt`, `KeckReceiptWidget`) print add-ons indented with „+ “ under their main item. Receipts without references are unchanged.
- **Texts** `addons.title`, `addons.none`, `addons.done`, `addons.open`.

## 11.17.0 (2026-11-04)

Twin of `@kreiseck/kasseneck-api` `1.26.0`: tile with amount and reference. Additive.

- **`PosArticle.askPrice`** (the register asks for the amount when the tile is tapped; a stored price is the suggestion) and **`PosArticle.reference`** (`PosReference`: `mode` optional/required, `label`, `hint`, `pattern`, `patternStrict`). Reason: a law office takes cash for fee notes; the receipt line „Honorarnote 2026/0123“ refers to the invoice without the client's name.
- **Helpers** `checkReference` (`ReferenceCheckResult.ok|empty|warning|error` and the cleaned value), `isValidReferencePattern`, `isDigitsOnlyPattern` (numeric keyboard), `referenceLineName`, `isBookableArticle`, `tilePrompts`, `referencePatternTemplates`; same contract cases as npm and the backend (`reference-cases.json`).
- **Texts** `reference.missing`, `reference.format_invalid`, `reference.format_warning` and the labels `tile_prompt.*`.

## 11.16.1 (2026-11-04)

Twin of `@kreiseck/kasseneck-api` `1.25.1`: register texts for the cancellation sheet, no API change.

- **Refund line under „wie bezahlt“:** `cancellation.refund_cash`, `cancellation.refund_card`, `cancellation.refund_other`, joined with „ · “ into `cancellation.refund_line` or `cancellation.refund_line_estimated`.
- **`cancellation.voucher_tip_cash`** „{amount} Trinkgeld bar zurückgeben“ below „Als Gutschein“.

## 11.16.0 (2026-11-03)

Twin of `@kreiseck/kasseneck-api` `1.25.0` (contract files pulled from that version, which includes 1.24.0). Return as voucher on cancellation and the Kasseneck Connect inventory. Additive.

- **`RegisterReceiptClient.cancelReceipt(refundAs:, idempotencyKey:)`**: `refundAs: 'voucher'` refunds as a new multi-purpose voucher of the account's return type instead of money; needs `idempotencyKey` (1 to 120 characters) and never goes with `payments` (checked before sending, `KasseneckValidationError`). Reason: a retried partial cancellation could otherwise create a second receipt and a second voucher.
- **`CancelReceiptResult.issuedVouchers`** (`List<ReturnIssuedVoucher>`, empty without `refundAs`) and **`replayed`**: the voucher with its plain code exactly once; a retry with the same key returns the same receipt, the voucher without `code` and with `reprintRequired`. New class `ReturnIssuedVoucher`.
- **`PosVoucherSettings.returnType`** (`PosVoucherReturnType { typeId, typeName }`, new): from `getKasseSettings` `vouchers.returnType`; `null` when the return as voucher is not possible. The register shows „Als Gutschein“ only with it.
- **`KeckVoucher.fromReturn`** (read only, a server field): the entry of the new voucher on the cancellation receipt.
- **Receipt (print fallback and `KeckReceiptWidget`)**: a cancellation with such an entry shows „Gesamt:“ with the amount of the goods (`displayedTotalCents`) and below it „Gutschein ····-2D9A | -24,90 EUR“ instead of the payment method, a cash tip refund as „Barzahlung | -2,00 EUR“ (`returnPaymentLines`, `isReturnVoucher`, `returnVoucherCents`). `sumCents` stays the amount paid. Same as the npm layout (goldens `voucher-return`, `voucher-return-tip`).
- **`cancellationErrorMessage(code)`** and `cancellationVoucherErrorMessages` (generated): the sentence for a refund code, then the cancellation payment codes. `cancellationErrorCodes` gains the eight `refund_as_*`/`idempotency_key_required` codes. Texts `cancellation.as_voucher`, `cancellation.voucher_confirm` and six `cancellation.voucher_*` messages.
- **`RegisterReceiptClient.reportConnectState(ConnectStateReport)`** (new, twin of npm 1.24.0): reports the Connect version at this register device; fields an older Connect does not know are left out. Classified as unknown outcome on a timeout.
- Known difference kept: the print fallback still prints a staff tip with a quantity („1  x Trinkgeld Personal“), the npm layout without.

## 11.15.0 (2026-10-31)

Twin of `@kreiseck/kasseneck-api` `1.23.0` (contract files pulled from that
version). The tab *Prüfung* at the register (*Kassennachschau*, stage 2b):
zero receipt on the register path, the register info for the inspector on
screen and as a printout, and the words of the tab. Additive.

- **`RegisterReceiptClient.zeroReceipt()`** (new): a zero receipt
  (`createReceipt` with `receiptType: zero`, plus the session's
  `cashregisterId`), the same request as `KasseneckApi.zeroReceipt`. Returns
  `KasseneckReceipt` like `sell`. Every register user with the permission
  `sell` (or `layout`) may create one, a cashier too; without it the server
  answers `not_permitted`. `createReceipt` stays in `unknownOutcomeCalls`:
  after a lost answer (`isOutcomeUnknown`) read the receipt list before
  creating another one; an unreadable success answer comes as
  `response_unreadable` with the receipt id. Reason: the register app hid its
  zero-receipt button because this call was missing on the register path.
- **`RegisterReceiptClient.getRegisterInspectionInfo()`** (new call
  `getRegisterInspectionInfo`, register path only, reads only): returns
  **`RegisterInspectionInfo`** (`cashregisterId`, `product`
  (`RegisterInspectionProduct`: `name`, `cloudBased`), `manufacturer`
  (`RegisterInspectionManufacturer`: `name`, `vatId`), `signature`
  (`RegisterInspectionSignature`: `provider`, `serialHex`, `serialDecimal` as
  text, `holder`, `issuer`, `validFrom`, `validTo`, `holderChecked`,
  `testCard`, `status`, `outageSince`), `closings`
  (`RegisterInspectionClosings`: `monthlyDay`, `monthlyTime`, `timeZone`,
  `annualIsDecember`), `contactEmail`). Every field is nullable except
  `testCard` (`false` when missing). Read by a positive list like npm: a field
  of the wrong type is `null`, an unknown `status` too (only
  `inspectionSignatureActive` and `inspectionSignatureOutage`); `toJson()`
  gives the wire form back. Reason: the inspector asks for these facts, and
  the contact address comes from the server.
- **`inspectionInfoRows(info)`** and **`inspectionInfoLines(info, width:,
  printedAt:)`** (`pos.dart`), twins of the npm functions: the rows for the
  screen (`InspectionInfoRow`: `key`, `section`, `label`, `value`) and plain
  lines for the receipt printer (no receipt header or number, headings in
  capitals, a label column of 13 characters, values wrapped word by word,
  Vienna time, never wider than `width`; `width` below 24 throws
  `KasseneckValidationError`, `kind: request`). A missing value leaves its
  row out, never „unbekannt“. Every case of the contract file
  `inspection-info-cases.json` is a test (rows and lines, widths 32, 42 and
  48). Timestamps are read in the same forms as npm (with zone, or Vienna wall
  clock with seconds); a bare day counts as unreadable on both sides.
- Text catalogue from the contract: `nav.inspection` „Prüfung“, the words of
  the register info (`inspection.*`), `inspection.print` „Kasseninfo
  drucken“, the question `inspection.print_question` with
  `inspection.print_yes`/`print_no`, `zero_receipt.create` „Nullbeleg
  erstellen“ and `zero_receipt.created` „Nullbeleg {number} erstellt,
  {time}“, and `zero_receipt.check_first` (the lock after a zero receipt with
  an unknown outcome: read the receipt list first, then a new one is
  possible; so far written into the register app by hand). `dep.manager_only`
  is now „Den Export macht der Chef.“ and
  `dep.offline` „Ohne Internet geht der Export nicht.“ (same keys).
- **Paper cut at the end of a receipt, twin of the npm option `cut` of
  `escPosLayoutBytes`:** new named parameters `bool cut = true` (already on
  `PrintPaper.setReceiptSheet`/`setReceiptLayout`) and
  `PosCutMode cutMode = PosCutMode.full` on `PrintPaper.setReceiptSheet`,
  `setReceiptLayout`, `setKeckReceipt` (the path without a server layout),
  `KeckPrinterService.getPaperFromReceipt`, `getBytesFromReceipt`,
  `KasseneckReceipt.getPrintBytes` and `KeckPrinter.printReceipt`;
  `PrintPaper.addCut` takes `mode`. Mapping: npm `true`/`'full'` = the
  default, `'partial'` = `cutMode: PosCutMode.partial` (`GS V 1`), `false` =
  `cut: false` (neither the five empty lines nor `GS V`). The default stays a
  full cut, byte for byte as before. Every case of the contract file
  `print-cut-cases.json` (bytes under `expected/print-cut.<name>.hex`) is a
  test. Reason: the register app had to strip the trailing cut itself for the
  device setting `cut: none` (printers without a knife); now it passes
  `cut: false` (and `cutMode: PosCutMode.partial` where the web register
  sends `'partial'`).
- Contract `v3` re-fetched: `getRegisterInspectionInfo` in `calls.pos` (48),
  its register-path cases and the zero receipt of a cashier, which
  `kasse_v3_test.dart` now runs through `RegisterReceiptClient`.
- `zwillinge.yaml` pins npm `1.23.0`; the origin of the special-character
  layout comes from that version (the layout is byte for byte the same).

## 11.14.0 (2026-10-31)

Twin of `@kreiseck/kasseneck-api` `1.22.0`. Idempotent sales: `createReceipt`
can carry an `idempotencyKey` (the backend evaluates it under `/v3` since
26.10.2026). Additive; without a key the request stays as before.

- **`idempotencyKey` on `KasseneckApi.sellReceipt` and
  `RegisterReceiptClient.sell`** (new optional named parameter `String?`),
  sent as `params.idempotencyKey`. Affects the call `createReceipt` only.
  Per register: the same request with the same key returns the receipt
  already signed (no second receipt, no counter step; the plain codes of newly
  sold vouchers only the first time); the same key with other content is
  rejected with `idempotency_conflict` and nothing is written. Use a stable id
  of your own transaction (order number, number of the paper replacement
  receipt), never one made up per attempt. When recording a paper receipt
  (`manualReceipt`) the server also refuses the same paper number on the same
  day with `manual_receipt_duplicate`, a second, independent lock. Reason:
  after a lost answer (`isOutcomeUnknown`) a sale could only be looked up,
  never resent; with a key the same request can go out again unchanged.
- **Checked before sending like the server** (`beleg-idempotenz-core`): 1 to
  120 characters (`String.length`), not only whitespace. Empty, whitespace or
  longer throws `KasseneckValidationError` (`kind: request`) before anything
  is sent; the key is never shortened or trimmed, because the server
  recognises the repeat by the key as it arrives. `null` sends no field.
- **`KasseneckReceipt.replayed`** (new field, `bool`, default `false`): `true`
  when the answer carried `replayed: true` (the receipt of the first attempt).
  Not part of `toJson`: it describes the answer, not the receipt, so a stored
  receipt reads back with `false`.
- `cancelReceipt` takes no key: the backend's cancellation endpoint does not
  evaluate one; after `cancellation_outcome_unknown` look the original up as
  before. `zeroReceipt` is unchanged.
- `zwillinge.yaml` pins npm `1.22.0`; the contract copy, the text catalogue
  and the origin of the special-character layout come from that version (only
  the version number changes, the layout is byte for byte the same).

## 11.13.1 (2026-10-31)

Twin of `@kreiseck/kasseneck-api` `1.21.1` (contract files pulled from that
version; the generated voucher cases gain four payout cases at the end).

- **A payout checks `cancelled` and `blocked` first.** `receiptDueCents` and
  `receiptDueBreakdown` with a `payout` wish reject a cancelled voucher with
  `voucher_cancelled` and a blocked one with `voucher_blocked`, before the
  balance and before `VoucherPayout.never`. Reason: cancelling a voucher sale
  sets its balance to 0, so the register told the cashier "already used up"
  (`voucher_used_up`) for a cancelled voucher. Used up and paid out stay
  `voucher_used_up`. Same rule as the backend (`gutschein-core.darfAuszahlen`).

## 11.13.0 (2026-10-31)

Twin of `@kreiseck/kasseneck-api` `1.21.0` (contract files pulled from that
version).

DEP export at the register (*Kassennachschau*, stage 2): the five DEP calls now
also run on the register path, for the manager only. Additive.

- **`RegisterReceiptClient.createDepExport({from, to, requestId})`,
  `getDepExport(exportId)`, `waitForDepExport(exportId, {timeout})`,
  `getDepExportFile(exportId, file, {downloadTimeout, sha256})`,
  `createDepHandoverLink(exportId)` and `revokeDepHandoverLink(linkId)`**: the
  same arguments, results and exceptions as on `KasseneckApi`, sent to
  `https://kasse.kasseneck.at/api/v3/<name>` with the register sign-in (ID
  token, `register-session`, the session's `cashregisterId`). Reason: during an
  inspection the manager exports the DEP at the register itself and saves it to
  a USB stick or shows the inspector a link with a code, instead of sending the
  owner to the customer area.
  - Only the manager exports: the owner or a register user with the permission
    `layout` (what both registers call *Kassen-Chef*). Anyone else gets
    `manager_only` on each of the five calls as `KasseneckApiError.code`
    (outcome `rejected`, nothing is created).
  - Input checks, the wait loop (2 s, times 1.5, at most 15 s, 10 minutes by
    default) and following the download link with its size and SHA-256 checks
    are now shared by both paths (`lib/src/dep/nachschau.dart`). The behaviour
    of `KasseneckApi` is unchanged; its doc comment of `waitForDepExport` now
    says that the first query goes out at once.
  - None of the five is in `unknownOutcomeCalls`; as on the device path
    `createDepExport` is idempotent with the same `requestId`, and a repeated
    `createDepHandoverLink` creates a second link, which can be revoked.
- **`RegisterTransport.callRaw(name, {params, timeout})`**: the same sign-in,
  checks before sending and header checks as `call` (HTTP 200, `v3` marker, no
  HTML page), but it returns the `http.Response`, also for an error envelope.
  Reason: `getDepExportFile` answers with the file itself or with an envelope,
  which `call` cannot tell apart. `call` now runs through it, unchanged.
- **`depFolderName(cashregisterId, {from, to})`** (`pos.dart`): the folder on
  the USB stick, `DEP_<id>_<from>_<to>`, `DEP_<id>_alles` without a period,
  `DEP_<id>_bis_<to>` or `DEP_<id>_ab_<from>` with one end only; empty or blank
  counts as missing, an empty id becomes `Kasse`, characters FAT32 or exFAT
  refuse (and control characters, whitespace) become `_`. Every case of the
  contract file `dep-folder-cases.json` is a test. Reason: web register and
  register app name the folder the same way. The npm twin takes `from` and `to`
  positionally; here they are named like the arguments of `createDepExport`.
- **`depExportErrorCodes` gains `manager_only`** and is now pinned to
  `errorCodes.depExport` of the contract, order included.
- `pos.dart` exports the DEP types (`DepExport`, `DepExportFile`,
  `DepHandoverLink`, `DepExportFailedException`, `DepExportTimeoutException`,
  ...) and `depExportErrorCodes`, the same declarations as `kasseneck_api.dart`.
- Text catalogue from the contract: the words of the screen *Prüfung (DEP)*
  (`nav.dep`, `dep.*` labels and messages), and `errorCodeRules` turn
  `manager_only`, `export_running` and `too_many_exports` into the register's
  own sentence (`dep.manager_only`, `dep.running`, `dep.too_many_exports`).
- Contract `v3` re-fetched: the five calls in `calls.pos` (47) and their
  register-path cases, which `kasse_v3_test.dart` now runs through
  `RegisterReceiptClient`.

## 11.12.0 (2026-10-31)

No twin change (Flutter widget only, contract files unchanged).

- **`KeckReceiptWidget` draws the server's line model when the receipt carries
  a complete one.** With `receipt.isLayoutComplete` the widget now shows
  `KeckReceiptSheetWidget` (the same lines as paper and PDF), otherwise the
  local fallback as before. Reason: an app that showed every receipt with
  `KeckReceiptWidget` printed only "Zahlungsart: Mehrere Zahlungsarten" for card
  plus cash tip, while the server's receipt lists each payment with its amount
  ("1. Kartenzahlung 35,00 €", "2. Barzahlung 3,00 €"). The fallback cannot
  build that block; the server's layout already has it.
  - `paperColor` becomes the sheet's paper colour, `qrColor` its text and QR
    colour; `qrCovered`/`qrCoveredText` and the receipt's logo (`logoUrl`,
    `logoScale`, `showKreiseckLogo`) are passed on.
  - The sheet keeps its fixed characters per line and is scaled down when the
    space is narrower (`FittedBox`), instead of losing characters at the edge.
  - A layout without the card block of each payment (backend before the
    breakdown, `isLayoutComplete == false`) still draws the fallback: Kasse and
    karteck call the widget exactly for that case.
  - Apps that already choose between `KeckReceiptSheetWidget` and
    `KeckReceiptWidget` themselves see no change.

## 11.11.0 (2026-10-30)

Twin of `@kreiseck/kasseneck-api` `1.20.0` (contract files pulled from that
version).

- **DEP export for the inspection by the tax authority (Kassennachschau,
  § 19 para 2 RKSV).** Five new calls, `/v3` only, api_key + cash register
  token like `listReceipts`: `createDepExport({from, to, requestId})`,
  `getDepExport(exportId)`, `waitForDepExport(exportId, {timeout})`,
  `getDepExportFile(exportId, file, {sha256, downloadTimeout})` and `createDepHandoverLink(exportId)` /
  `revokeDepHandoverLink(linkId)`. Reason: an inspector asks for the DEP of a
  period on the spot; the server builds it in the background (DEP, check
  protocol, items CSV, ZIP) and the register can hand the inspector a link with
  a 6-digit code instead of a USB stick.
  - `waitForDepExport` polls after 2 s, then at 1.5 times the interval, at most
    every 15 s, 10 minutes by default. A failed export throws
    `DepExportFailedException` (`error` carries the code: `export_failed`,
    `export_stalled`), running out of time throws `DepExportTimeoutException`;
    the export keeps running on the server, `getDepExport` asks again. A network
    error while polling ends the wait as well; the export keeps running.
  - `getDepExportFile` (`file`: `dep`, `protocol`, `items` or `zip`) returns bytes
    with `fileName` and `contentType`. Small files come directly; for a large one
    the server answers with a short-lived download link, which the package follows
    itself (no api_key or token goes to that address) and checks size and SHA-256
    against the server's figures -- a mismatch throws a
    `KasseneckValidationError` (`kind: response`) instead of returning corrupt
    bytes. With `sha256` (for example `DepExport.sha256`) a direct file is
    checked too. `downloadTimeout` (10 minutes) limits the call itself and the
    download over the link, each; `readTimeout` (30 s) does not apply to this
    call, because the server reads and checks a direct file of up to 9 MiB before
    it answers. The whole file is held in memory.
  - Inputs are checked before sending, as in the npm twin: `from`/`to` real
    calendar days `YYYY-MM-DD`, `to` not before `from`, `requestId` at most 64
    characters of `A-Z a-z 0-9 _ -`, non-empty ids, `sha256` 64 hex characters,
    positive timeouts (`KasseneckValidationError`, `kind: request`). An unknown
    `status` is a response error (it is never read as running), and so is a
    handover or download link without `expiresAt` (`DepHandoverLink.expiresAt`
    and `DepDownloadLink.expiresAt` are non-null). All times are ISO 8601 in UTC
    (`…Z`), kept as text. The same `requestId` with another period is
    `idempotency_conflict`.
  - `DepExport` carries the finding (`findings`: counter gaps, the first chain
    break, receipts without counter or signature), the items file and the
    inspector links of the export. `DepHandoverLink` shows url and code only once
    and keeps both out of `toString`.
  - Error codes: `depExportErrorCodes` (`invalid_period`, `idempotency_conflict`, `export_running`,
    `too_many_exports`, `export_not_found`, `export_not_ready`, `export_failed`,
    `invalid_file`, `file_not_available`, `too_many_links`, `link_not_found`, ...).
  - All five count as repeatable after a lost answer (`rejected` outcome, not
    `unknown`): the same `requestId` returns the export already created, a link
    can be revoked.
- Dev dependency `fake_async` for the waiting tests.

## 11.10.0 (2026-10-30)

Twin of `@kreiseck/kasseneck-api` `1.19.0` (contract files pulled from that
version).

The full view of `listReceipts` delivers what `getReceipt` delivers (backend
30.10.2026, spec `list-receipts-voll`). Additive.

- **Every receipt of the full view is built like the one of `getReceipt`:** the
  header of the receipt's own version from the new `ReceiptListPage.headers`
  (not today's `metadata`), `testCashregister` and `logoScale` of the page,
  `testSignature` and `registrationInfo` of the receipt; zero receipts carry no
  logo. Never the server layout: it is the main cost driver of a page and stays
  with `getReceipt`, for the receipt someone opens or prints. New page fields `headers`, `testCashregister`,
  `logoScale` (`null` from an older backend, which still builds from
  `metadata`). Reason: a reprinted old receipt showed today's address and
  footer.
- **Provider data follow the caller, not the channel.** The backend returns
  `payments[].providerPaymentId`/`providerData` to the business itself on both
  channels, so `cardRefundReference` works with a receipt from
  `getReceipt`/`listFullReceipts` over the API key too; a partner access never
  gets them. Messages of `cardRefundReference` and of the card-refund check
  name that rule.
- Contract re-pulled (provider data in the `/v3` cases, `listReceipts` schema).

## 11.9.0 (2026-10-30)

Twin of `@kreiseck/kasseneck-api` `1.18.0` (contract files pulled from that
version): recording handwritten receipts (Nacherfassung). Additive.

- **`ManualReceipt` (`manualReceipt`) on `sellReceipt`, on
  `RegisterReceiptClient.sell` and on `KasseneckReceipt`:** `number` (the paper
  pad's own number range), optional `numberTo`/`count` (daily summary receipt,
  only after an outage), `date` (`YYYY-MM-DD`), optional `time`, `reason`
  (`manualReceiptReasons`) and `note` (only with `other`). Only on standard
  receipts; anything else throws before sending. The server checks the rest;
  the receipt's own `timeStamp` stays the time of recording.
- **Error codes `manualReceiptErrorCodes`** (contract `errorCodes.manualReceipt`)
  with `isManualReceiptErrorCode`; `manual_receipt_duplicate` names the receipt
  that already recorded the paper receipt in `details.receiptId`.
- **`nacherfassungBlock`**, twin of the npm block „NACHERFASSUNG“; the fallback
  print path without a server layout prints it below the header. Checked
  against the 23 new golden receipts `manual-receipt-*` (and
  `zero-outage-end-period`, whose start and end of the signature outage the old
  print path already printed from `legalMessage`).

## 11.8.2 (2026-10-29)

Twin of `@kreiseck/kasseneck-api` `1.17.1` (contract files pulled from that
version). No behaviour change.

- **The contract now carries the report as a binary path:**
  `antworten/berichte.json` (backend keck#798), generated from the real
  `getCashregisterReport` handler: one closed day as PDF (HTTP 200,
  `application/pdf`, bytes from `%PDF-`) and the rejections with HTTP 200 as an
  envelope with a code (`period_not_closed` for the current month and today,
  `period_in_future`, `invalid_period`). `test/bericht_vertrag_test.dart`
  replays it through `readPdfBody` and through `getCashregisterReport` over the
  whole transport: the PDF arrives byte for byte, each rejection is a
  `KasseneckApiError` with the contract's code and outcome `rejected`; the mixed
  form of `invalid_period` is refused before sending (`ArgumentError`). Reason:
  up to 11.8.0 this package returned such an envelope as PDF bytes; with the
  case in the contract, backend, npm and Dart are pinned to the same answer.
- The other contract files change only `_quelle` (new inputs on the backend side).

## 11.8.1 (2026-10-29)

- **`getCashregisterReport`, `downloadMonthlyReport` and `downloadDailyReport`
  throw the server's rejection instead of returning it as PDF bytes.** The
  backend rejects a report with HTTP 200 and its JSON envelope (current month
  or today: `period_not_closed`, future: `period_in_future`). Up to 11.8.0 the
  device client only checked for an empty body and returned the envelope's
  192 bytes as the "PDF", so a PDF viewer opened the error message as the
  report. Now a `KasseneckApiError` with the server's code, message and
  outcome `rejected` arrives, as on every JSON call. A success envelope without
  a file is a `KasseneckValidationError` (`kind: response`); an empty, non-JSON
  or status-less body is the same `KasseneckHttpError` (`empty-body`,
  `not-json`, `missing-status`) as on the JSON path. The first bytes decide
  (`%PDF`), not the content type, which a proxy can drop or get wrong. Found
  live on 29.10.2026 against the demo register. Apps that catch this
  themselves (checking for `%PDF-`) can switch to the package error.
- The three report calls, `InvoiceTransport.callBinary` (`getInvoicePdf`) and
  the file branch of `InventoryTransport.callPdfOrData` now share one check,
  so a binary path can no longer drift from the others. `getInvoicePdf` and
  `getStocktakePdf` already behaved correctly and are unchanged. Reason: the
  report path was the only one written by hand, and the transport test matrix
  did not list it.
- No public symbol changed. The npm twin `@kreiseck/kasseneck-api` checked the
  first bytes from the start (`createBinaryTransport`) and is unaffected.

## 11.8.0 (2026-10-29)

Twin of `@kreiseck/kasseneck-api` `1.17.0` (contract files pulled from that
version): vouchers at the register, stage 4b, voucher types
(Gutschein-Sorten). A business names any number of voucher types; the
register shows one tile per type in the tab "Gutscheine" and sells a value
voucher only through a type. Additive for reading, with behaviour changes
for selling (named below). Notes for callers:

- **Voucher types in the register settings: `PosVoucherSettings.typeSale`,
  `types`, `serviceArticles`, `labelDefault`.** New optional constructor
  parameters (off, empty, `null`), so existing calls still compile.
  `typeSale` shows the tab (server switch and at least one sellable type or
  service article), `types` are the sellable types in tile order
  (`PosVoucherType`), `serviceArticles` adds the fixed tile
  "Leistungsgutschein", `labelDefault` is the business's standard label
  template. Fail-closed as before: a malformed `typeSale`, `serviceArticles`
  or `types` closes the whole block (`PosVoucherSettings.off`), a malformed
  type is dropped on its own (unknown kind, rate not matching the kind, fixed
  amount outside 1.00-10,000.00 €, years outside 1-30, payout `never` with a
  limited validity, inactive, reserved id; the first of two equal ids
  counts), and `typeSale` is off when no type and no service article is
  left. An unusable label template becomes `null` and never closes anything.
  The old field `label` (registers before 11.8) is not read. `toJson` now
  always writes the four fields and `==` compares them (types and templates
  deeply), so a stored block reads back equal. Reason: from stage 4b the
  server sells value vouchers only through a type and keeps `sale` always
  `false`.
- **New public types (`package:kasseneck_api/pos.dart`):** `PosVoucherType`
  (`id`, `name`, `kind`, `vatRateBp`, `amount`, `validity`, `payout`,
  `label`, `order`, `active`, `soldCount`, `fromJson`, `toJson`),
  `VoucherTypeAmount` (`.free()`, `.fixed(cents)`), `VoucherAmountMode`,
  `VoucherTypeValidity` (`.unlimited()`, `.years(n)`),
  `VoucherTypeValidityPattern`, `VoucherPayout`, `VoucherLabelTemplate` (a
  copy of the template with `size`, `layout`, `rotation`, `fields`,
  `freeText` and `toJson`; the package draws no labels), and the lists
  `voucherTypeKinds`, `voucherAmountModes`, `voucherTypeValidityPatterns`,
  `voucherPayouts` (equal to `surface.json` and the `/v3` catalogues). From
  `package:kasseneck_api/kasseneck_api.dart`: `VoucherDueType` (`id`,
  `kind`, `vatRateBp`, `amount`); every `PosVoucherType` is one, so
  `settings.vouchers.types` goes straight into `voucherTypes`. Reason: web
  register and app read the same model.
- **A value voucher is sold only with `typeId`.** `KeckVoucher.typeId`
  (constructor, `fromJson`, `toJson`, `toPayload`); for a `PosVoucherType t`
  the recommended wish is `KeckVoucher(action: VoucherAction.sell, type:
  t.kind, typeId: t.id, amountCents: …)`, with a fixed amount exactly
  `t.amount.cents`. On
  the wire `type` may be missing (the kind then comes from the type): such a
  wish read with `fromJson` goes out again without `type`. Behaviour change:
  `isValid` is `false` for a multi- or single-purpose sale without `typeId`,
  and `sellReceipt` and the register's `sell` reject it before sending
  (message starts with `voucher_type_required`); `typeId` on any other
  action or kind is rejected as `voucher_invalid`, and so are `typeName` and
  `payout` on a wish (both are now in `serverFields`). Reason: the server
  answers a value sale without type `voucher_type_required`; nothing is sent
  that it would refuse.
- **`KeckVoucher.hasType`; `KeckVoucher.type` throws without a type.**
  Behaviour change: `fromJson` no longer turns an explicit sale
  (`action: sell`) with a missing or unknown `type` into `promo`. Such a
  voucher has no type (`hasType` is `false`), reading `type` throws
  `StateError`, and an unknown value is written back unchanged; it is never
  sendable, except the sale through a type without kind above. Every other
  action keeps the fallback to `promo`, and every receipt entry of the server
  carries a type. The package's own readers (receipt sums, Bon, receipt
  widget, cancellation helpers, due amount) treat a voucher without type as
  neither value nor promo voucher. Reason: a sale must never count as a
  discount, and a kind must not be guessed.
- **Due amount with voucher types: `voucherTypes` on `receiptDueCents`,
  `receiptDueBreakdown`, `receiptDueBreakdownForLines`,
  `voucherRedeemMaxCents` and `voucherRedeemMaxCentsForLines`.** A sale
  through a type takes kind and rate from the type (multi-purpose as value
  flow, from the zero-rate date in the 0 % bucket; single-purpose as an item
  at the rate of the type, 0 % for a small business). A type that is not
  passed or that the server would not sell (rate not matching the kind,
  fixed amount out of range, reserved id) throws `voucher_type_not_found`, a
  different fixed amount `voucher_amount_mismatch`, and so does a `type`
  other than the kind of the type (the owner switched the kind after the
  register loaded its types; the register reloads them on this code).
  Behaviour change: a value sale without
  `typeId` still computes with a `voucherSettings` that names a kind exactly
  as in 11.7, but without `voucherSettings` or with one naming no kind
  (`valueVoucherType: null`, as every stage-4b server sends) it now throws
  `voucher_type_required` instead of `voucher_settings_missing`. Reason: the
  register computes the amount to charge before the card terminal, with the
  same rules and codes as the server's `gutschein-beleg.plane`.
- **Payout locked per voucher: `VoucherCheck.payout` (`VoucherPayout`, frozen
  at sale) and `VoucherCheck.typeName` from `checkVoucher`.** A payout of a
  `never` voucher throws `voucher_payout_not_allowed` in the due amount (also
  when expired). An unknown payout value reads as `never` without throwing;
  a `typeName` that is not a non-empty text is a read error. Reason: a
  business may exclude payouts for unlimited voucher types; redeeming must
  not fail on a new value.
- **Validity in years: `VoucherValidity.redeemableYears`** (constructor
  parameter, part of `==`) from `checkVoucher`, a whole number from 1
  (anything else is a read error, like the other fields of the answer). The
  patterns stay `unlimited`, `1+3`, `custom` (`voucherValidityPatterns`); the
  type's own pattern `years` never appears on a voucher. A voucher of a type
  with N years comes as `1+3` for every N, with the explicit dates
  (`redeemableUntil` = sale + N years, `refundableUntil` = sale + N + 3
  years) and `redeemableYears` = N; read N from `redeemableYears`, never from
  the pattern. Reason: registers before 11.8 keep redeeming such vouchers and
  print "einlösbar bis <date>" from `redeemableUntil` on a reprint (with
  `custom` and no `validUntil` they printed no validity line at all).
- **Service vouchers only for approved articles: `PosArticle.serviceVoucher`**
  (read from `serviceVoucher`, only `true` counts; in `toJson` and
  `PosArticle.fields`) and `VoucherDueArticle.serviceVoucher`: `false` throws
  `voucher_service_not_allowed`, absent computes as before. Reason: the tile
  "Leistungsgutschein" offers only approved articles; the server sells no
  other.
- **Receipt entries of a sale through a type** read and write back `typeId`,
  `typeName` and `payout` (`KeckVoucher.typeName`, `KeckVoucher.payout`, as
  text: an unknown value stays). Reason: the receipt and the label show the
  type name, and a cached receipt must write back unchanged.
- **Catalogue: 5 labels and 5 sentences.** `voucher.tab` (Gutscheine),
  `voucher.enter_amount` (Betrag eingeben), `voucher.service_tile`
  (Leistungsgutschein), `voucher.kind_multi_short` (Mehrzweck),
  `voucher.kind_single_short` (Einzweck {rate} %); `voucherErrorMessage` maps
  `voucher_type_required`, `voucher_type_not_found`,
  `voucher_amount_mismatch`, `voucher_service_not_allowed` and
  `voucher_payout_not_allowed` to `voucher_error.*`. The codes of the
  customer area (`invalid_voucher_type`, `voucher_type_in_use`,
  `too_many_voucher_types`) are not register codes and get no sentence.
  Reason: web register and app say the same words.
- **One sentence of the register itself: `voucher.type_changed`** ("Diese
  Gutschein-Sorte hat sich geändert. Bitte die Zeile entfernen und die Kachel
  neu antippen."). The register shows it on a voucher sale line in the cart
  that no longer matches the reloaded types (type changed, deactivated or
  deleted); the sentences after a server rejection stay
  `voucher_error.type_not_found` and `voucher_error.amount_mismatch`. Reason:
  those say "Die Kasse lädt die Sorten neu", which is over once the types are
  reloaded; the line blocks payment until it is removed and the tile tapped
  again.
- Contract re-fetched (stage 4b): the generated due cases
  (`receipt-due-voucher-generated.json`) now sell through types, with and
  without `type`, free and fixed, and cover the rejections above; the server
  names the item of a single-purpose sale with the type name.

## 11.7.0 (2026-10-28)

`getReceipts` reads through `listReceipts`, and the full view of
`listReceipts` carries the header data of the business. Reason: the server
now refuses `getReportV2` for more than 62 calendar days
(`range_too_long`) and lists belong to the bounded, paged `listReceipts`;
the registers only need to raise the package to move over. Additive; the
return of `getReceipts` is unchanged.

- **`getReceipts(start, end)`** now calls `listAllFullReceipts` (`view:
  full`, `order: asc`, pages of 500 over `nextCursor`) instead of
  `getReportV2`. It still returns `List<KasseneckReceipt>`, oldest first,
  each with company, address, tax number, footers and logo URL, and still
  loads the logo (`init()`). `start` and `end` are formatted exactly as
  before (`toIso8601String().split('.').first`, the fields of the `DateTime`
  as Vienna wall clock, no zone), `end` stays exclusive. A range over 31 days
  is split into consecutive windows of at most 31 calendar days (counted
  without time zone, also across the clock changes); each window's `to` is
  the next one's `from`, so no receipt falls into a gap or into two windows.
  An error on any page or window throws; the receipts fetched before are
  dropped, never returned as if the range were complete. A receipt that
  cannot be read is still skipped. `start` equal to `end` returns an empty
  list without a call (`listReceipts` refuses an empty window).
- **`ReceiptListPage.metadata`** (`view: full` only): the business data for
  the receipt header, the same fields as `metadata` of `getReportV2` (read
  only). `listFullReceipts` and `listAllFullReceipts` build every receipt with
  it through `KasseneckReceipt.fromMetadata`, the same path `getReceipts`
  took. A backend without `metadata` (before 28.10.2026) gives receipts
  without header, as in 11.6; a `metadata` that is not an object is a
  response error (`KasseneckValidationError`, `kind: response`), like npm
  1.16.0. Reason: an empty header would look like a business without a name
  (§ 132a Abs. 3 Z 1 BAO).
- Behaviour change for a broken answer: `getReceipts` without `metadata` no
  longer throws „keine Metadaten“; the receipts come without header instead,
  because that is how an older backend answers `listReceipts`.
- **Contract pinned to npm `1.16.0`** (fetched from the locally packed
  tarball, not yet on the registry). From the backend it brings
  `idempotency_conflict` in `receiptErrorCodes` (readable only; this package
  sends no `idempotencyKey` on receipts), `invoice_number_taken` at the end of
  `invoiceErrorCodes`, and the old settings field `vouchers.label`, which the
  package does not read (registers before voucher stage 4b), as npm. The text
  catalogue and the code table layout source were regenerated; the layout
  itself is unchanged (same sha256).

## 11.6.0 (2026-10-28)

List the receipts of the cash register page by page over the new backend
endpoint `listReceipts` (only `/v3`, api_key and `cashregister-token` like
`getReportV2`). Reason: `getReportV2` returns every receipt of any period in
one answer, without limit or paging; `listReceipts` is bounded (at most 500
receipts per page, at most 31 days per window) and has a slim line view.
Additive; `getReceipts` is unchanged in this release.

- **`listReceipts({date, from, to, limit, order, cursor})`** returns
  `ReceiptListPage<ReceiptListEntry>` (`view: summary`): per receipt
  `receiptId`, `counter`, `receiptType`, `zeroKind`, `timeStamp`,
  `totalCents`, `grossByRateCents` (`ReceiptGrossByRate`: `standard`,
  `reduced1`, `reduced2`, `zero`, `special`), `paymentMethod` (`null` when
  missing or unknown, never guessed as cash), `payments`, `tipCents`,
  `operator` (name only), `cancellationOf`, `cancellationReason`,
  `cancellationStatus`, `signatureOk`, `customProjectId`, `fullReceiptId`.
  All amounts are whole cents; an amount that is not an integer ends the call
  with a `KasseneckValidationError` (`kind: response`) instead of a guessed 0.
- **`listFullReceipts(...)`** returns `ReceiptListPage<KasseneckReceipt>`
  (`view: full`, the stored receipts in the shape of `getReportV2`, read the
  same way as `getReceipts`). The answer carries no header data of the
  business, so `companyName`, address, footer and logo stay empty; print a
  single receipt via `getReceipt`. Like `getReceipts`, a receipt that cannot
  be read is skipped, not the whole page.
- Why two methods and one generic page: the view decides the type of the
  lines, so it is fixed by the method, not by a parameter that could be read
  the wrong way round. Paging, cursor and `daySummary` are the same in both.
- **`ReceiptListPage`**: `receipts`, `hasMore`, `nextCursor` (the next page
  needs the same window and `order`; only `limit` may change) and
  `daySummary` (`ReceiptDaySummary`: `date`, `receiptCount`, `revenueCents`,
  `revenueByRate` as records `(rateBp, grossCents)`), only with `date` and only
  on the first page, `null` without daily statistics. `revenueCents` is not
  the sum of `totalCents` of the list. `hasMore` and `nextCursor` must agree,
  otherwise the answer is rejected (paging would stop silently).
- **`listAllReceipts(...)` and `listAllFullReceipts(...)`** stream every
  receipt of the window, page by page, with page size 500 unless `limit` is
  given. They stop with an error after 100 pages (`receiptListPagesMax`) or
  when the server repeats a cursor; an error on a later page ends the stream
  after the receipts already delivered.
- **Input is checked before sending** and throws `KasseneckValidationError`
  (`kind: request`), the same rules as the server: exactly one of `date` or
  `from` + `to`; `YYYY-MM-DD` or `YYYY-MM-DDTHH:mm:ss` (Vienna local time as
  text, no zone, impossible dates such as `2026-02-30` rejected); `to` after
  `from` and at most 31 calendar days later (also across the clock changes);
  `limit` 1–500; `order` `desc` or `asc`; no empty `cursor`.
- New exports from `package:kasseneck_api/kasseneck_api.dart`:
  `ReceiptListEntry`, `ReceiptListPage`, `ReceiptDaySummary`,
  `ReceiptGrossByRate`, `receiptListErrorCodes` (`invalid_date`,
  `invalid_range`, `range_too_long`, `invalid_limit`, `invalid_order`,
  `invalid_view`, `invalid_cursor`, `server_error`), `receiptListOrders`,
  `receiptListLimitMax`, `receiptListDaysMax`, `receiptListPagesMax`, and
  `CancellationState` and `ReceiptOperator` (already public through
  `pos.dart`, same types). The line type is not called `ReceiptSummary`: that
  name is the line of `listMyReceipts` on the register path (`pos.dart`).
- `Aufrufe.listReceipts` is a reading call (outcome `rejected` on every
  error). The endpoint is not yet in the contract of npm `1.14.0`; the
  contract pin stays at `1.14.0`.

## 11.5.0 (2026-10-23)

Twin of `@kreiseck/kasseneck-api` `1.14.0` (contract files pulled from that
version): vouchers follow the final Bon and payment rules. Notes for callers:

- **A voucher never covers the tip.** `receiptDueCents` throws
  `ReceiptDueError` (`voucher_exceeds_total`) when the amount due after
  vouchers is below the sum of the tip lines (staff or owner tip); the
  pre-fill `voucherRedeemMaxCentsForLines` stops at goods (goods plus payout
  minus tip) and never turns negative. Not applied to a cancellation.
  Reason: the tip is paid in cash or by card, never from a voucher balance.
  The server's contract cases (staff and owner tip, `payments[].tipCents`,
  promotion plus voucher, single-purpose, the boundary 20.00 accepted and
  20.01 rejected, each with the largest redemption the server accepts) now
  check `receiptDueCents` and `voucherRedeemMaxCentsForLines`; an unknown
  contract case fails the tests.
- **Bon text.** The voucher code is always the short mask `····-XXXX` on the
  Bon (the long form `····-····-XXXX` is gone; the `code` field on the
  receipt itself is unchanged). The rest of a single-purpose or service
  voucher carries the currency (`19,50 EUR`) like a multi-purpose one. The
  promotion voucher is called "Aktionsgutschein" (old receipts that still say
  "Promotionsgutschein" print that name alone). A receipt that a voucher
  covers completely prints no "Zahlungsart" line; with several payments,
  payments of 0 cent are left out. `PrintPaper` and `KeckReceiptWidget`
  follow the same rule.
- **Cancelling a voucher payout.** `cancelReceipt` accepts the one positive
  cash payment that refunds a payout; with the original at hand, a
  cancellation without a payout in it is still rejected before sending.
  `paymentsError(..., payoutCancellation: true)` is additive.
- **Catalogue.** 24 new labels (`nav.*`, `receipt_done.*`, `quantity.at_most`,
  `quantity.at_least`, `receipts.*`, `cart.close`, `voucher.code_mask`,
  `drawer.reason_voucher_payout`); new placeholder `{method}`.
- **Drawer reason `voucher_payout`** is appended to `openingReasons` (the
  register reports it itself at a payout); it is not in `manualOpeningReasons`.
- **Shortcut actions `shiftStatus`, `openDrawer`, `voucherPayout`** join
  `posShortcutActions`, without a default key (empty list in
  `posShortcutDefaults`; the server leaves them out of its default map, so a
  missing key reads as "no key", never as a guessed one). A card that is sent
  must still carry every action.
- **`createReceipt` hides voucher codes in error texts**, on both ways
  (`KasseneckApi` and the register's `sell`): the code as typed (trimmed, from
  8 characters, also an invalid one), its normal form and its formatted form
  become `****`; the error code and details stay. Four-character endings are
  never touched.
- **`RegisterDeviceUsers.settings`**: the reply of `listRegisterUsersForDevice`
  has no `vouchers` block. `settings.vouchers` stays the fail-closed default
  (`PosVoucherSettings.off`) and is not part of `settings.toJson()`; only
  `getKasseSettings` delivers the real block. No type change was needed
  (unlike npm, where the type was narrowed).
- **Mark a reprint as a duplicate (Nachdruck als Duplikat kennzeichnen):
  `markAsDuplicate(layout, printedAt: ...)`** (top-level function in
  `package:kasseneck_api/models/receipt_layout.dart`, also exported from
  `package:kasseneck_api/kasseneck_api.dart`). It returns a new
  `ReceiptLayout` with one plain (not bold) two-column line `Duplikat am:`
  and the time of the reprint, placed right after the line `Beleg-ID:`
  (column widths 5/7, the time at the right edge like `Datum:`): on 32
  characters `Duplikat am: 24.10.2026 14:10:05`, on 48 characters
  `Duplikat am:` and the time 17 spaces apart. `printedAt` (required) is an
  instant, UTC or local; the line shows it in Europe/Vienna time (EU summer
  time rule, `DD.MM.YYYY HH:MM:SS`, fractions cut), never in the time zone of
  the device. A layout without a `Beleg-ID:` columns line (shift receipts)
  gets the line on top. Applying it again replaces the time (one line, the
  latest reprint counts); the input is never changed (lines and column lists
  are new). Registers must call it on **every reprint and on "print copy"**
  with the print time, never on the first print and never for mail, link or
  PDF (the customer gets the receipt itself there), and pass the result to
  the same print path (`PrintPaper.setReceiptSheet`, `receiptSheet`,
  `KeckReceiptSheetWidget`). Reason: Erlass BMF-AV Nr. 2/2026, section 4.5.6,
  requires a receipt duplicate to be labelled as such (a reprint of the
  stored receipt is already not signed again, not in the DEP and does not
  move the counter). On the printer the reprint is the first print plus
  exactly this line, byte for byte. The cases (around the summer time changes
  in March and October, 58 and 80 mm, zero receipt, cancellation, voucher
  redemption, with logo, without `Beleg-ID:`, applied twice) and the printed
  bytes come from the contract file `duplicate-cases.json` (version 2) of
  npm 1.14.0; the result matches npm layout for layout and byte for byte.
- **Receipt outputs (Ausgaben eines Belegs): `logReceiptOutputs`** on
  `RegisterReceiptClient` and on `KasseneckApi` (register path `/api/v3`
  only; `KasseneckApi` sends this one call to `kPosBaseUrl` with its api_key
  and `cashregister-token`). The register reports its prints and shares of a
  receipt: `entries` (1-50, `receiptOutputEntriesMax`) of
  `ReceiptOutputEntry(key, receiptId, kind, at, result)`, `kind` from
  `receiptOutputLogKinds` (`print` first print, `reprint` duplicate,
  `link_shared`, `pdf_shared`), `at` as milliseconds (`int`), `DateTime`
  (sent as milliseconds, like the drawer openings) or ISO 8601 text with a
  zone, `result` from `receiptOutputResults` (`ok`, `failed`, `unclear`;
  required for prints). `toJson`/`fromJson` keep a buffered entry; `fromJson`
  throws on an unknown field or a wrong type. The answer
  `LogReceiptOutputsResult(accepted, rejected)` names each rejected entry
  (`RejectedReceiptOutput(key, code)`) with a code from
  `receiptOutputEntryErrorCodes`; one entry never fails the others. A call
  with effect (`unknownOutcomeCalls`): after an unclear outcome send the same
  entries with the same keys again. Rejected before sending: no or more than
  50 entries, a missing receipt, a key outside the server's rule (8-64
  characters `[A-Za-z0-9_-]`), a kind or result outside the catalogue, a time
  that is neither whole milliseconds from 0 nor ISO 8601 text with a zone;
  `email` and `opened` go out and come back as `invalid_output_kind`. A broken
  success answer is a response error, never "0 accepted". Errors of the whole
  request: `receiptOutputErrorCodes` with `isReceiptOutputError`,
  `receiptOutputErrorCode`, `isReceiptOutputErrorCode`,
  `receiptOutputFieldErrors`. Reason: Erlass BMF-AV Nr. 2/2026, section 4.2,
  requires the way a receipt was handed over to be documented; the server
  keeps the log next to the receipt (never on it, never in the DEP).
- **`KasseneckReceipt.outputs`** (`List<ReceiptOutput>?`) from `getReceipt`
  (both ways): the latest 20 outputs, newest first, each
  `ReceiptOutput(kind, at, result, by, count)` (`by` a `ReceiptOutputActor`
  or `null`, `count` only on `opened`). `null` when the answer has no list
  (sale); not part of `toJson` (the log grows next to the receipt, a stored
  copy would be stale). Read leniently, the same rule as npm: an entry
  without kind, time or result is dropped, an actor without id reads as
  `null`, an unknown kind or result stays readable; a broken log never fails
  reading or reprinting the receipt.
- **Shared contract file `receipt-outputs-cases.json`** (npm 1.14.0,
  `fixtures:ausgaben`, pulled and verified by `tool/zwillinge.sh`): the read
  cases of `outputs` (with `receiptOutputLabel` of each entry) and the request
  cases of `logReceiptOutputs` (body sent or rejection with its reason). The
  tests run every case on both ways, so npm and Dart cannot drift apart.
  `ReceiptOutputEntry.fromJson` reads a missing `key`, `receiptId`, `kind` or
  `at` as empty, so sending rejects it with the same reason as npm; an
  explicit `"result": null` throws (outside the catalogue, as in npm), only a
  missing `result` means none.
- **9 labels for the receipt detail** (`receipt.outputs_title`,
  `receipt.outputs_count`, `receipt.output_<kind>` for the six kinds,
  `receipt.output_failed`) and **`receiptOutputLabel(output)`** in
  `package:kasseneck_api/pos.dart`: the label of the kind, never throws;
  `null` for a kind this package does not know, `opened` without a valid count
  (whole number from 1) counts as one open; the register adds
  `receipt.output_failed` itself when `result` is `failed`. Catalogues
  `receiptOutputKinds` and `receiptOutputResults` equal the contract
  (`surface.json`, `pos.receiptOutputKinds`/`receiptOutputResults`).
- No model for `issuedVouchers` exists in this package, so the optional
  `articleName` (service voucher) has no place here; the Bon layout of the
  server already carries it.
- Test data: placeholder VAT id `ATU12345675` in doc comments and tests (valid
  check digit).

## 11.4.0 and older

The entries for 10.0.0-rc.1 to 11.4.0 are in [doc/changelog-10.0-to-11.4.md](doc/changelog-10.0-to-11.4.md), those for 9.1.0 and all earlier versions in [doc/changelog-9-and-older.md](doc/changelog-9-and-older.md).
