\set ON_ERROR_STOP on
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SELECT CASE WHEN array_agg("MigrationId"::text ORDER BY "MigrationId") = ARRAY[
    '20260912010000_OfficialPhase4Baseline',
    '20260912011000_SeedApprovedSecurityCatalog',
    '20260912012000_HybridPermissionsV1',
    '20260913010000_SeedMeasurementUnitsV1',
    '20260913020000_CashRegisterModuleV1',
    '20260930010000_SeedInventoryAdjustmentReasonsV1',
    '20261005010000_CustomerSearchIndexesV1',
    '20261014010000_InventoryMovementRegistrationOrderV1',
    '20261020010000_LayawayDeliveryWithoutSaleV1',
    '20261021010000_LayawayCancellationOptionalReasonV1',
    '20261026010000_InitialProductInventoryMovementV1',
    '20261028010000_SaleReceiptDataSnapshotV1',
    '20261029010000_PermanentProductReferencesV1',
    '20261102010000_GrantProductCodeAccessV1',
    '20261102020000_CategoryProductReferencesV1',
    '20261104010000_AdminSelfSaleCancellationV1',
    '20261104020000_AdminSelfCashDifferenceV1',
    '20261105010000_SupervisorLayawayRefundDecisionV1',
    '20261106010000_ProductPhysicalDeletionPrivilegesV1',
    '20261110010000_BusinessVatSettingV1',
    '20261110020000_BusinessVatWholePesoSalesV1',
    '20261111010000_BusinessVatWholePesoLayawaysChangesV1',
    '20261112010000_LayawayMinimumInitialPaymentV1',
    '20261115010000_OptionalSalePaymentReferenceV1',
    '20261115020000_ConfigurableWholesaleMinimumV1',
    '20261116010000_CreditRiskControlsV1',
    '20261116020000_CreditInstallmentsV1',
    '20261119010000_CashDrawerV1',
    '20261119013000_HeldSalesV1',
    '20261119020000_OptionalEstablishmentIdentificationV1',
    '20261120010000_SaleCorrectionsV1',
    '20261120020000_LayawayCorrectionsV1',
    '20261120030000_CashInventoryCorrectionsV1',
    '20261120040000_PurchaseReceiptCorrectionsV1',
    '20261120050000_AdditionalSaleLinkV1',
    '20261121010000_OptionalCreditLayawayPaymentReferenceV1',
    '20261121020000_CreditDefaultMonthsV1',
    '20261124010000_AuditDecisionsV1',
    '20261124020000_ClosedShiftPaymentCorrectionV1',
    '20261216010000_OwnerModulesV1'
] THEN 'history|40|20261216010000_OwnerModulesV1' ELSE 'history|INVALID' END FROM public."__EFMigrationsHistory";
SELECT CASE WHEN NOT EXISTS (SELECT FROM configuracion.instalacion WHERE creditos_pausados OR apartados_pausados)
  AND EXISTS (SELECT FROM pg_trigger WHERE tgrelid='ventas.credito'::regclass AND tgname='validar_alta_credito' AND tgenabled='O')
  AND EXISTS (SELECT FROM pg_trigger WHERE tgrelid='ventas.apartado'::regclass AND tgname='validar_alta_apartado' AND tgenabled='O')
  THEN 'schema|OK' ELSE 'schema|INVALID' END;
SELECT 'credits|' || count(*) || '|' || md5(coalesce(string_agg(to_jsonb(c)::text, '|' ORDER BY id), '')) FROM ventas.credito c;
SELECT 'layaways|' || count(*) || '|' || md5(coalesce(string_agg(to_jsonb(a)::text, '|' ORDER BY id), '')) FROM ventas.apartado a;
SELECT 'installations|' || count(*) || '|' || md5(coalesce(string_agg((to_jsonb(i) - 'creditos_pausados' - 'apartados_pausados')::text, '|' ORDER BY id), '')) FROM configuracion.instalacion i;
SELECT 'OWNER_MODULES_POSTFLIGHT_OK';
ROLLBACK;
