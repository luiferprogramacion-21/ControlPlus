# QR-REL-001 · Integridad financiera

Las pruebas citadas están en ControlPlus.Api.Tests. La matriz indica qué operación se somete a fallo y qué estado se comprueba.

| Operación | Prueba | Evidencia |
|---|---|---|
| Venta y anulación | SalesApiFlowTests.DeferredCommitFailure_RollsBackEntireSaleAndPreservesStockSequenceAndSession y SaleCancellationApiFlowTests | Fallo al confirmar; stock, caja, sesión, numeración y venta se conservan. |
| Cambios y devoluciones | SaleChangeConfirmationApiTests y SaleCorrectionApiTests | Reversión de cambios con deuda, reintegro y medios mixtos. |
| Corregir medio de pago | SalePaymentCorrectionApiTests | Fallo al cambiar efectivo por Nequi; pago y versión originales, un solo reverso tras reintentar. |
| Venta a crédito y abono | CreditSalesApiTests y CreditPaymentsApiTests | Fallo diferido; deuda, abonos, caja y numeración consistentes. |
| Anular abono de crédito | CreditPaymentsApiTests.AdministratorCancelsCombinedPaymentFromClosedShift_InOneTransactionAndReplayIsStable | Fallo al anular abono mixto de otro turno y reintento con la misma clave. |
| Apartado, abonos, entrega y cancelación | LayawayCreateApiFlowTests, LayawayPaymentApiFlowTests, LayawayDeliveryApiFlowTests y LayawayCancellationApiFlowTests | Fallos diferidos; se verifican reserva, saldo, pagos, numeración y versión según el caso. |
| Anular pago y corregir productos de apartado | LayawayCorrectionApiTests | Fallo diferido y reintento de ambas operaciones; se verifican saldo, reserva e historial. |
| Abrir turno, movimientos, arqueo y cierre | CashApiFlowTests.IndividualShift_EnforcesConcurrencyHybridPermissionsReconciliationAndAuthorizedDifference y CashCorrectionApiTests | Rechazo por permisos o versión, conciliación, cierre de sesión y aborto de serialización. |
| Corrección de movimientos y revisión del cierre | CashApiFlowTests.CorrectionJourneys y CorrectionEdgeCases | Fallo al sustituir ingreso; salida excesiva rechazada, revisión única y conservación del movimiento original. |
| Compra, recepción, anulación y corrección | PurchasesApiFlowTests y PurchaseCorrectionApiTests | Fallo al confirmar, anular o revertir la recepción; existencias, numeración y cantidades pendientes. |
| Editar pedido | PurchaseOrderUpdateApiTests | Rechazo de edición obsoleta y de cambios a un pedido enviado. |
| Ajuste y corrección de inventario | InventoryApiFlowTests y InventoryCorrectionApiTests | Fallo diferido; conservación de stock, movimiento y vínculo de corrección. |

En siete recorridos de corrección FinancialCommitFailure instala un disparador diferido en la base descartable. Una secuencia acredita que se alcanzó el commit. Se comparan las filas de los esquemas de negocio antes y después del fallo. El caso original reintenta la operación.

## Interrupción de la API

Ejecutar `py -3 scripts/performance/measure-isolated.py --restart-test` en Windows. Una señal observable de PostgreSQL acredita que la venta llegó al commit antes de terminar el proceso de la API. PostgreSQL continúa activo. El cliente pierde la respuesta y reenvía la misma clave tras el reinicio y de nuevo tras otro reinicio.

| Momento | Ventas | Pagos | Movimientos de caja | Movimientos de inventario | Existencias |
|---|---:|---:|---:|---:|---:|
| Antes | 0 | 0 | 1 | 1 | 10 |
| Tras perder la respuesta | 1 | 1 | 2 | 2 | 9 |
| Después de reintentar | 1 | 1 | 2 | 2 | 9 |

El 30 de noviembre se obtuvo RESTART_INTEGRITY_OK en PostgreSQL 18 temporal. La venta fue de 5.000 pesos y el efectivo final de 15.000, incluida la apertura de 10.000. Ambos reintentos devolvieron el mismo identificador.
