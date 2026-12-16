import { inject } from '@angular/core';
import { CanActivateFn, Router } from '@angular/router';
import { PASSWORD_CHANGE_ROUTE, SessionService } from './session.service';

export const sessionGuard: CanActivateFn = async () => {
  const session = inject(SessionService);
  const router = inject(Router);
  if (!await session.validate()) return router.parseUrl('/ingresar');
  // Contraseña de 4 números: con una contraseña anterior solo se puede ir a cambiarla.
  return session.passwordChangeRequired() ? router.parseUrl(PASSWORD_CHANGE_ROUTE) : true;
};

export const catalogGuard: CanActivateFn = () => {
  const session = inject(SessionService);
  return session.has('PRODUCTS.READ') || session.has('CATEGORIES.READ') || session.has('PRODUCTS.LABELS_MANAGE');
};
export const productLabelsGuard: CanActivateFn = () => inject(SessionService).has('PRODUCTS.LABELS_MANAGE');
export const cashGuard: CanActivateFn = () => inject(SessionService).has('CASH.OWN_READ');
export const salesGuard: CanActivateFn = () => inject(SessionService).has('SALES.CREATE');
export const salesHistoryGuard: CanActivateFn = () => { const session = inject(SessionService); return session.has('SALES.OWN_READ') || session.has('SALES.ALL_READ'); };

export const inventoryGuard: CanActivateFn = () => inject(SessionService).has('INVENTORY.READ');
export const customersGuard: CanActivateFn = () => { const session = inject(SessionService); return session.has('CUSTOMERS.BASIC_MANAGE') || session.has('CUSTOMERS.MANAGE'); };
export const creditsGuard: CanActivateFn = () => inject(SessionService).has('CREDIT.MANAGE');

export const adminGuard: CanActivateFn = () => { const session = inject(SessionService); return session.has('USERS.READ') || session.has('ROLES.READ') || session.has('AUDIT.READ') || !!session.user()?.isInstallationOwner; };
/** Soporte y continuidad (respaldos): the server also requires the Administrator role. */
export const supportGuard: CanActivateFn = () => inject(SessionService).has('BACKUPS.MANAGE');
export const layawaysGuard: CanActivateFn = () => inject(SessionService).has('LAYAWAY.MANAGE');
export const suppliersGuard: CanActivateFn = () => inject(SessionService).has('SUPPLIERS.READ');
/** Sales reports also need PRODUCTS.COSTS_READ; the screen offers only the reports the effective permissions allow. */
export const reportsGuard: CanActivateFn = () => inject(SessionService).has('REPORTS.FINANCIAL_READ');
export const dashboardGuard: CanActivateFn = () => inject(SessionService).has('REPORTS.FINANCIAL_READ');
export const purchasesGuard: CanActivateFn = () => { const session = inject(SessionService); return session.has('PURCHASES.RECEIVE') || session.has('PURCHASE_ORDERS.MANAGE'); };
export const purchaseReceiptsGuard: CanActivateFn = () => { const session = inject(SessionService); return session.has('PURCHASES.RECEIVE') && session.has('PURCHASE_ORDERS.MANAGE'); };

export const configGuard: CanActivateFn = () => { const session = inject(SessionService); return session.has('CONFIGURATION.MANAGE') || session.has('CASH.SHIFT_MODE_MANAGE'); };

/** La pantalla de cambio obligatorio solo tiene sentido con una sesión que lo exige. */
export const passwordChangeGuard: CanActivateFn = async () => {
  const session = inject(SessionService);
  const router = inject(Router);
  if (!await session.validate()) return router.parseUrl('/ingresar');
  return session.passwordChangeRequired() ? true : router.parseUrl('/operacion/inicio');
};
