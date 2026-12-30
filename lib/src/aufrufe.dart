/// Die Namen der Backend-Functions, die dieses Paket aufruft — an einer Stelle
/// statt als Zeichenketten über die Aufrufstellen verstreut.
///
/// Der Zwilling `@kreiseck/kasseneck-api` führt dieselbe Liste und gibt sie im
/// Vertrag (`fixtures/surface.json`, `calls`) aus; `test/zwillinge_test.dart`
/// vergleicht beide. So fällt auf, wenn das JS-Paket einen Aufruf kennt, den
/// dieses hier nicht hat — ein reiner Wertevergleich würde das nie finden.
///
/// Deshalb steht hier **nur**, was dieses Paket wirklich absetzt. Ein Name
/// ohne Aufrufstelle täuschte dem Vergleich eine Deckung vor, die es nicht
/// gibt — und verdeckte genau die Lücke, die er finden soll.
library;

abstract final class Aufrufe {
  static const cancelInvoice = 'cancelInvoice';
  static const cancelReceipt = 'cancelReceipt';
  static const createCreditNote = 'createCreditNote';
  static const createCustomer = 'createCustomer';
  static const createDepExport = 'createDepExport';
  static const createDepHandoverLink = 'createDepHandoverLink';
  static const createPaymentLinkStripe = 'createPaymentLinkStripe';
  static const createReceipt = 'createReceipt';
  static const downloadDailyReport = 'downloadDailyReport';
  static const downloadReport = 'downloadReport';
  static const endRegisterSession = 'endRegisterSession';
  static const financeWebService = 'financeWebService';
  static const getCashregisterReport = 'getCashregisterReport';
  static const getCustomer = 'getCustomer';
  static const getDepExport = 'getDepExport';
  static const getDepExportFile = 'getDepExportFile';
  static const getEwpReport = 'getEwpReport';
  static const getFirstReceiptDate = 'getFirstReceiptDate';
  static const getInvoice = 'getInvoice';
  static const getInvoicePdf = 'getInvoicePdf';
  static const getInvoiceSetupStatus = 'getInvoiceSetupStatus';
  static const getInvoiceXml = 'getInvoiceXml';
  static const getKasseSettings = 'getKasseSettings';
  static const getReceipt = 'getReceipt';
  static const getReportV2 = 'getReportV2';
  static const hobexGetStatus = 'hobexGetStatus';
  static const hobexPayApi = 'hobexPayApi';
  static const hobexRefundApi = 'hobexRefundApi';
  static const issueInvoice = 'issueInvoice';
  static const listBrands = 'listBrands';
  static const recordInvoicePayment = 'recordInvoicePayment';
  static const listDepositTypes = 'listDepositTypes';
  static const listVoucherTypes = 'listVoucherTypes';
  static const listInvoices = 'listInvoices';
  static const listMyArticleGroups = 'listMyArticleGroups';
  static const listMyArticles = 'listMyArticles';
  static const listMyReceipts = 'listMyReceipts';
  static const listMyStock = 'listMyStock';
  static const listMyStockLocations = 'listMyStockLocations';
  static const listMyTipRecipients = 'listMyTipRecipients';
  static const listReceipts = 'listReceipts';
  static const listRegisterSessionsForDevice = 'listRegisterSessionsForDevice';
  static const listRegisterUsersForDevice = 'listRegisterUsersForDevice';
  static const pairRegisterDevice = 'pairRegisterDevice';
  static const registerPinLogin = 'registerPinLogin';
  static const unfixTerminal = 'unfixTerminal';
  static const setEwpExtraQuantities = 'setEwpExtraQuantities';
  static const registerUserLogin = 'registerUserLogin';
  static const renewRegisterSession = 'renewRegisterSession';
  static const revokeDepHandoverLink = 'revokeDepHandoverLink';
  static const searchCustomers = 'searchCustomers';
  static const sendReceiptEmail = 'sendReceiptEmail';
  static const setMyKasseSettings = 'setMyKasseSettings';
  static const setMyRegisterDeviceSettings = 'setMyRegisterDeviceSettings';
  static const stripeCaptureIntent = 'stripeCaptureIntent';
  static const unpairRegisterDevice = 'unpairRegisterDevice';
  static const createPrintJob = 'createPrintJob';
  static const generateFullReceiptId = 'generateFullReceiptId';
  static const getPrintJob = 'getPrintJob';
  static const listMyCashregisters = 'listMyCashregisters';
  static const listMyPrinters = 'listMyPrinters';
  static const setMyKasseLogo = 'setMyKasseLogo';
  static const setMyCashregisterStockLocation = 'setMyCashregisterStockLocation';
  static const updateCustomer = 'updateCustomer';
  // Lager-API (InventoryClient, package:kasseneck_api/inventory.dart).
  static const getArticle = 'getArticle';
  static const listArticles = 'listArticles';
  static const lookupArticleByCode = 'lookupArticleByCode';
  static const listLocations = 'listLocations';
  static const getStock = 'getStock';
  static const listStock = 'listStock';
  static const listStockMovements = 'listStockMovements';
  static const createWebhook = 'createWebhook';
  static const updateWebhook = 'updateWebhook';
  static const deleteWebhook = 'deleteWebhook';
  static const listWebhooks = 'listWebhooks';
  static const sendWebhookTest = 'sendWebhookTest';
  static const rotateWebhookSecret = 'rotateWebhookSecret';
  static const listWebhookDeliveries = 'listWebhookDeliveries';
  // Lager-API schreiben und reservieren (Stufe 5b, InventoryClient).
  static const createArticle = 'createArticle';
  static const updateArticle = 'updateArticle';
  static const deactivateArticle = 'deactivateArticle';
  static const receiveGoods = 'receiveGoods';
  static const transferStock = 'transferStock';
  static const recordStockLoss = 'recordStockLoss';
  static const changeStockCondition = 'changeStockCondition';
  static const reverseStockMovement = 'reverseStockMovement';
  static const createReservation = 'createReservation';
  static const extendReservation = 'extendReservation';
  static const releaseReservation = 'releaseReservation';
  static const getReservation = 'getReservation';
  static const listReservations = 'listReservations';
  // Lager-API Varianten (Stufe 5c, InventoryClient).
  static const createVariantGroup = 'createVariantGroup';
  static const updateVariantGroup = 'updateVariantGroup';
  static const getVariantGroup = 'getVariantGroup';
  static const listVariantGroups = 'listVariantGroups';
  static const addVariant = 'addVariant';
  // Lager-API Inventur (Lager-Kern Stufe 3, InventoryClient).
  static const createStocktake = 'createStocktake';
  static const listStocktakes = 'listStocktakes';
  static const getStocktake = 'getStocktake';
  static const listStocktakeItems = 'listStocktakeItems';
  static const recordStocktakeCount = 'recordStocktakeCount';
  static const voidStocktakeCount = 'voidStocktakeCount';
  static const listStocktakeCounts = 'listStocktakeCounts';
  static const reviewStocktake = 'reviewStocktake';
  static const recountStocktake = 'recountStocktake';
  static const closeStocktake = 'closeStocktake';
  static const cancelStocktake = 'cancelStocktake';
  static const getStocktakePdf = 'getStocktakePdf';
  // Inventur zaehlen an der Kasse (Lager-Kern Stufe 3, pos.dart).
  static const listMyStocktakes = 'listMyStocktakes';
  static const listMyStocktakeItems = 'listMyStocktakeItems';
  static const listMyStocktakeCounts = 'listMyStocktakeCounts';
  static const recordMyStocktakeCount = 'recordMyStocktakeCount';
  static const voidMyStocktakeCount = 'voidMyStocktakeCount';
  // Lager-API Lieferungen (Wareneingang gegen erwartete Lieferung, npm 1.47.0, InventoryClient).
  static const listInboundDeliveries = 'listInboundDeliveries';
  static const getInboundDelivery = 'getInboundDelivery';
  static const listInboundDeliveryCounts = 'listInboundDeliveryCounts';
  static const startInboundDelivery = 'startInboundDelivery';
  static const recordInboundDeliveryCounts = 'recordInboundDeliveryCounts';
  static const voidInboundDeliveryCount = 'voidInboundDeliveryCount';
  static const closeInboundDelivery = 'closeInboundDelivery';
  static const learnArticleCode = 'learnArticleCode';
  // Lager-API Abgaenge (Ware ausbuchen, npm 1.52.0, InventoryClient): Liste und Monatsbericht.
  static const listStockLosses = 'listStockLosses';
  static const getStockLossReport = 'getStockLossReport';
  // Wareneingang an der Kasse (Lieferungen, npm 1.47.0, pos.dart).
  static const listMyInboundDeliveries = 'listMyInboundDeliveries';
  static const getMyInboundDelivery = 'getMyInboundDelivery';
  static const listMyInboundDeliveryCounts = 'listMyInboundDeliveryCounts';
  static const startMyInboundDelivery = 'startMyInboundDelivery';
  static const recordMyInboundDeliveryCounts = 'recordMyInboundDeliveryCounts';
  static const voidMyInboundDeliveryCount = 'voidMyInboundDeliveryCount';
  static const closeMyInboundDelivery = 'closeMyInboundDelivery';
  static const learnMyArticleCode = 'learnMyArticleCode';
  // Schicht, Kassenstand und Lade-Protokoll an der Kasse (pos.dart).
  static const getMyDrawerState = 'getMyDrawerState';
  static const openMyShift = 'openMyShift';
  static const recordMyCashMovement = 'recordMyCashMovement';
  static const logMyDrawerOpenings = 'logMyDrawerOpenings';
  static const getMyShiftReport = 'getMyShiftReport';
  static const closeMyShift = 'closeMyShift';
  static const recordMyShiftCount = 'recordMyShiftCount';
  // Gutschein pruefen und Etikett nachdrucken an der Kasse (pos.dart).
  static const checkVoucher = 'checkVoucher';
  static const reprintVoucherLabel = 'reprintVoucherLabel';
  // Ausgaben eines Belegs (Drucke, Teilen) melden: nur ueber den Kassenweg.
  static const logReceiptOutputs = 'logReceiptOutputs';
  // Kasseninfo fuer die Pruefung (Kassennachschau, Stufe 2b): nur ueber den Kassenweg.
  static const getRegisterInspectionInfo = 'getRegisterInspectionInfo';
  // Bestand von Kasseneck Connect melden (npm 1.24.0): nur ueber den Kassenweg.
  static const reportConnectState = 'reportConnectState';
  // Leergut-Codes lernen und lesen (Pfand & Leergut, npm 1.32.0): nur ueber den Kassenweg.
  static const learnMyLeergutCode = 'learnMyLeergutCode';
  static const listMyLeergutCodes = 'listMyLeergutCodes';
  // „Mein Trinkgeld“ (Kartentrinkgeld, npm 1.37.0): Stand der angemeldeten Person; nur ueber den Kassenweg.
  static const getMyTipBalance = 'getMyTipBalance';
  // Neue Adresse des Kartenterminals still melden (npm 1.39.0, Ausweis des Geraets): nur ueber den Kassenweg.
  static const reportMyTerminalAddress = 'reportMyTerminalAddress';
  // Laufende Fassung der Kasse still melden (npm 1.39.0, Ausweis des Geraets): nur ueber den Kassenweg.
  static const reportMyRegisterClient = 'reportMyRegisterClient';
  // Verbindungsprotokoll der Kasse (npm 1.48.0, Kassen-Sitzung): nur ueber den Kassenweg.
  static const reportRegisterConnectionLog = 'reportRegisterConnectionLog';
  // Neue Adresse des Netzwerk-Druckers still melden (npm 1.52.0, Ausweis des Geraets): nur ueber den Kassenweg.
  static const reportMyPrinterAddress = 'reportMyPrinterAddress';
  // Kunden an der Kasse (npm 1.53.0): suchen, speichern, Notizen, UID nachschlagen; nur ueber den Kassenweg.
  static const searchMyCustomers = 'searchMyCustomers';
  static const saveMyCustomer = 'saveMyCustomer';
  static const listMyCustomerNotes = 'listMyCustomerNotes';
  static const addMyCustomerNote = 'addMyCustomerNote';
  static const deleteMyCustomerNote = 'deleteMyCustomerNote';
  static const lookupMyCustomerVatId = 'lookupMyCustomerVatId';
  // Warenkorb parken (npm 1.60.0): nur ueber den Kassenweg.
  static const listParkedCarts = 'listParkedCarts';
  static const parkCart = 'parkCart';
  static const fetchParkedCart = 'fetchParkedCart';
  static const completeParkedCart = 'completeParkedCart';
  static const discardParkedCart = 'discardParkedCart';
  // Bestellungen der Lieferplattformen (npm 1.61.0): nur ueber den Kassenweg;
  // die Zahl mit dem Ausweis des Geraets, ohne Sitzung.
  static const listPlatformOrders = 'listPlatformOrders';
  static const getPlatformOrder = 'getPlatformOrder';
  static const decidePlatformOrder = 'decidePlatformOrder';
  static const advancePlatformOrder = 'advancePlatformOrder';
  static const claimPlatformOrderSlip = 'claimPlatformOrderSlip';
  static const countPlatformOrdersForDevice = 'countPlatformOrdersForDevice';
  // Anmeldung der Taxi-App (taxi.dart): nur ueber den Kassenweg; das npm-Paket kennt sie nicht.
  static const checkTaxiPin = 'checkTaxiPin';
  static const openTaxiSession = 'openTaxiSession';
  static const activateTaxiSession = 'activateTaxiSession';
  static const getTaxiContext = 'getTaxiContext';
  static const unpairTaxiDevice = 'unpairTaxiDevice';
  static const reportTaxiDuty = 'reportTaxiDuty';
  static const closeTaxiSession = 'closeTaxiSession';
  static const changeTaxiPin = 'changeTaxiPin';
  // Verwaltung am Chef-Handy (taxi_manager.dart): ebenfalls nur Kassenweg.
  static const listTaxiDrivers = 'listTaxiDrivers';
  static const saveTaxiDriver = 'saveTaxiDriver';
  static const deleteTaxiDriver = 'deleteTaxiDriver';
  static const resetTaxiDriverPin = 'resetTaxiDriverPin';
  static const createTaxiDeviceCode = 'createTaxiDeviceCode';
  static const listTaxiDevices = 'listTaxiDevices';
  static const removeTaxiDevice = 'removeTaxiDevice';
  static const requestTaxiCars = 'requestTaxiCars';
  static const checkTaxiOwnerPin = 'checkTaxiOwnerPin';
  // Anmeldung als Inhaber mit dem Kasseneck-Konto (taxi_account.dart): Aufrufe des Kundenbereichs unter
  // mein.kasseneck.at/api, nicht /v3; nur in diesem Paket.
  static const listMyTaxiRegisters = 'listMyTaxiRegisters';
  static const getMyTaxiStatus = 'getMyTaxiStatus';
  static const setMyTaxiOwner = 'setMyTaxiOwner';
  static const createMyTaxiCode = 'createMyTaxiCode';
  static const startAppFreigabe = 'startAppFreigabe';
  static const pollAppFreigabe = 'pollAppFreigabe';
  // Kartenterminal-Zugang zentral (KasseneckApi, nur /v3 mit api_key).
  static const registerTerminalDevice = 'registerTerminalDevice';
  static const getTerminalAccess = 'getTerminalAccess';
  static const claimTerminal = 'claimTerminal';
  static const requestTerminalCode = 'requestTerminalCode';
  static const getTerminalCode = 'getTerminalCode';
  static const reportTerminalLogin = 'reportTerminalLogin';
  static const reportTerminalReady = 'reportTerminalReady';
  // Kartenleser SumUp Solo ueber die Cloud (npm 1.43.0): nur ueber den Kassenweg, in der Reihenfolge von `endpoints.register`.
  static const getCardReaderSetup = 'getCardReaderSetup';
  static const startCardAccountConnection = 'startCardAccountConnection';
  static const disconnectCardAccount = 'disconnectCardAccount';
  static const pairCardReader = 'pairCardReader';
  static const renameCardReader = 'renameCardReader';
  static const removeCardReader = 'removeCardReader';
  static const setDeviceCardReader = 'setDeviceCardReader';
  static const startCardReaderPayment = 'startCardReaderPayment';
  static const getCardReaderPayment = 'getCardReaderPayment';
  static const cancelCardReaderPayment = 'cancelCardReaderPayment';
  static const resolveCardReaderPayment = 'resolveCardReaderPayment';
  static const refundCardReaderPayment = 'refundCardReaderPayment';
  static const getCardReaderRefund = 'getCardReaderRefund';
  // SumUp Tap to Pay (npm 1.45.0): OAuth-Zugriffstoken fuer das Geraet, nur ueber den Kassenweg.
  static const getCardSdkToken = 'getCardSdkToken';

  /// Alle Namen, die dieses Paket kennt.
  static const Set<String> alle = {
    cancelInvoice,
    cancelReceipt,
    createCreditNote,
    createCustomer,
    createDepExport,
    createDepHandoverLink,
    createPaymentLinkStripe,
    createReceipt,
    downloadDailyReport,
    downloadReport,
    endRegisterSession,
    financeWebService,
    getCashregisterReport,
    getCustomer,
    getDepExport,
    getDepExportFile,
    getEwpReport,
    getFirstReceiptDate,
    getInvoice,
    getInvoicePdf,
    getInvoiceSetupStatus,
    getInvoiceXml,
    getKasseSettings,
    getReceipt,
    getReportV2,
    hobexGetStatus,
    hobexPayApi,
    hobexRefundApi,
    issueInvoice,
    listBrands,
    recordInvoicePayment,
    listDepositTypes,
    listVoucherTypes,
    listInvoices,
    listMyArticleGroups,
    listMyArticles,
    listMyReceipts,
    listMyStock,
    listMyStockLocations,
    listMyTipRecipients,
    listReceipts,
    listRegisterSessionsForDevice,
    listRegisterUsersForDevice,
    pairRegisterDevice,
    registerPinLogin,
    unfixTerminal,
    setEwpExtraQuantities,
    registerUserLogin,
    renewRegisterSession,
    revokeDepHandoverLink,
    searchCustomers,
    sendReceiptEmail,
    setMyKasseSettings,
    setMyRegisterDeviceSettings,
    stripeCaptureIntent,
    unpairRegisterDevice,
    createPrintJob,
    generateFullReceiptId,
    getPrintJob,
    listMyCashregisters,
    listMyPrinters,
    setMyKasseLogo,
    setMyCashregisterStockLocation,
    updateCustomer,
    getArticle,
    listArticles,
    lookupArticleByCode,
    listLocations,
    getStock,
    listStock,
    listStockMovements,
    createWebhook,
    updateWebhook,
    deleteWebhook,
    listWebhooks,
    sendWebhookTest,
    rotateWebhookSecret,
    listWebhookDeliveries,
    createArticle,
    updateArticle,
    deactivateArticle,
    receiveGoods,
    transferStock,
    recordStockLoss,
    changeStockCondition,
    reverseStockMovement,
    createReservation,
    extendReservation,
    releaseReservation,
    getReservation,
    listReservations,
    createVariantGroup,
    updateVariantGroup,
    getVariantGroup,
    listVariantGroups,
    addVariant,
    createStocktake,
    listStocktakes,
    getStocktake,
    listStocktakeItems,
    recordStocktakeCount,
    voidStocktakeCount,
    listStocktakeCounts,
    reviewStocktake,
    recountStocktake,
    closeStocktake,
    cancelStocktake,
    getStocktakePdf,
    listMyStocktakes,
    listMyStocktakeItems,
    listMyStocktakeCounts,
    recordMyStocktakeCount,
    voidMyStocktakeCount,
    listInboundDeliveries,
    getInboundDelivery,
    listInboundDeliveryCounts,
    startInboundDelivery,
    recordInboundDeliveryCounts,
    voidInboundDeliveryCount,
    closeInboundDelivery,
    learnArticleCode,
    listStockLosses,
    getStockLossReport,
    listMyInboundDeliveries,
    getMyInboundDelivery,
    listMyInboundDeliveryCounts,
    startMyInboundDelivery,
    recordMyInboundDeliveryCounts,
    voidMyInboundDeliveryCount,
    closeMyInboundDelivery,
    learnMyArticleCode,
    getMyDrawerState,
    openMyShift,
    recordMyCashMovement,
    logMyDrawerOpenings,
    getMyShiftReport,
    closeMyShift,
    recordMyShiftCount,
    checkVoucher,
    reprintVoucherLabel,
    logReceiptOutputs,
    getRegisterInspectionInfo,
    reportConnectState,
    learnMyLeergutCode,
    listMyLeergutCodes,
    getMyTipBalance,
    reportMyTerminalAddress,
    reportMyRegisterClient,
    reportRegisterConnectionLog,
    reportMyPrinterAddress,
    searchMyCustomers,
    saveMyCustomer,
    listMyCustomerNotes,
    addMyCustomerNote,
    deleteMyCustomerNote,
    lookupMyCustomerVatId,
    listParkedCarts,
    parkCart,
    fetchParkedCart,
    completeParkedCart,
    discardParkedCart,
    listPlatformOrders,
    getPlatformOrder,
    decidePlatformOrder,
    advancePlatformOrder,
    claimPlatformOrderSlip,
    countPlatformOrdersForDevice,
    checkTaxiPin,
    openTaxiSession,
    activateTaxiSession,
    getTaxiContext,
    unpairTaxiDevice,
    reportTaxiDuty,
    closeTaxiSession,
    changeTaxiPin,
    listTaxiDrivers,
    saveTaxiDriver,
    deleteTaxiDriver,
    resetTaxiDriverPin,
    createTaxiDeviceCode,
    listTaxiDevices,
    removeTaxiDevice,
    requestTaxiCars,
    checkTaxiOwnerPin,
    listMyTaxiRegisters,
    getMyTaxiStatus,
    setMyTaxiOwner,
    createMyTaxiCode,
    startAppFreigabe,
    pollAppFreigabe,
    registerTerminalDevice,
    getTerminalAccess,
    claimTerminal,
    requestTerminalCode,
    getTerminalCode,
    reportTerminalLogin,
    reportTerminalReady,
    getCardReaderSetup,
    startCardAccountConnection,
    disconnectCardAccount,
    pairCardReader,
    renameCardReader,
    removeCardReader,
    setDeviceCardReader,
    startCardReaderPayment,
    getCardReaderPayment,
    cancelCardReaderPayment,
    resolveCardReaderPayment,
    refundCardReaderPayment,
    getCardReaderRefund,
    getCardSdkToken,
  };
}
