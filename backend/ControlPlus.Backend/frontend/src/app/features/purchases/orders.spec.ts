import { TestBed } from '@angular/core/testing';
import { Purchases } from './purchases';
import { PurchasesApi } from './purchases-api';
import { OrdersApi } from './orders-api';
import { SuppliersApi } from '../suppliers/suppliers-api';
import { CatalogApi } from '../catalog/catalog-api';
import { SessionService } from '../../core/session.service';
import { PurchaseOrderDocumentPrinter } from './purchase-order-document';
describe('Purchase orders', () => {
  let component: Purchases; let create: ReturnType<typeof vi.fn>; let list: ReturnType<typeof vi.fn>; let send: ReturnType<typeof vi.fn>; let print: ReturnType<typeof vi.fn>; let documentPdf: ReturnType<typeof vi.fn>;
  const permissions = new Set(['PURCHASE_ORDERS.MANAGE', 'SUPPLIERS.READ', 'PRODUCTS.READ', 'INVENTORY.READ']);
  const catalog = { categories: vi.fn(), units: vi.fn(), createProduct: vi.fn() };
  const supervisor = { id: 'operator-1', userName: 'supervisor', roles: ['SUPERVISOR'] };
  const session = {
    has: (permission: string) => permissions.has(permission),
    hasRole: (...codes: string[]) => supervisor.roles.some(role => codes.includes(role.trim().toUpperCase())),
    user: () => supervisor,
  };
  beforeEach(() => { create = vi.fn(); send = vi.fn(); documentPdf = vi.fn(); print = vi.fn().mockResolvedValue(undefined); list = vi.fn().mockResolvedValue({ items: [], page: 1, pageSize: 20, totalCount: 0, totalPages: 0 }); permissions.clear(); ['PURCHASE_ORDERS.MANAGE', 'SUPPLIERS.READ', 'PRODUCTS.READ', 'INVENTORY.READ'].forEach(x => permissions.add(x)); TestBed.configureTestingModule({ providers: [
    { provide: PurchasesApi, useValue: {} }, { provide: OrdersApi, useValue: { create, send, list, documentPdf } },
    { provide: SuppliersApi, useValue: {} }, { provide: CatalogApi, useValue: catalog },
    { provide: PurchaseOrderDocumentPrinter, useValue: { print } },
    { provide: SessionService, useValue: session },
  ] }); component = TestBed.runInInjectionContext(() => new Purchases()); component.suppliers.set([{ id: 'supplier', name: 'Proveedor', isActive: true } as any]); component.orderSupplierId = 'supplier'; component.orderLines = [{ productId: 'product', productCode: 'P1', productName: 'Producto', available: 4, selected: true, quantity: 2 }]; });
  it('pide un producto que aún no está en el sistema: lo crea con este proveedor y sin precio si no se sabe (punto 17)', async () => {
    permissions.add('PRODUCTS.CREATE');
    catalog.categories.mockResolvedValue({ items: [{ id: 'cat', name: 'Juguetes', isActive: true }, { id: 'old', name: 'Vieja', isActive: false }], page: 1, pageSize: 100, totalCount: 2, totalPages: 1 });
    catalog.units.mockResolvedValue([{ id: 'u-paq', code: 'PAQUETE' }, { id: 'u-und', code: 'UNIDAD' }]);
    catalog.createProduct.mockResolvedValue({ id: 'new', name: 'Carro nuevo', internalCode: 'JUG-000099', retailPrice: 0, availableStock: 0 });
    expect(component.canCreateOrderProduct).toBe(true);
    await component.startOrderProduct();
    expect(component.orderCategories().map(c => c.id)).toEqual(['cat']);
    const draft = component.newOrderProduct()!;
    await component.addOrderProduct();
    expect(component.error()).toContain('nombre');
    draft.name = 'Carro nuevo'; draft.categoryId = 'cat'; draft.quantity = 6;
    await component.addOrderProduct();
    expect(catalog.createProduct).toHaveBeenCalledWith(expect.objectContaining({ name: 'Carro nuevo', categoryId: 'cat', measurementUnitId: 'u-und',
      supplierId: 'supplier', retailPrice: 0, initialQuantity: 0, initialUnitCost: null, forPurchaseOrder: true }), true, draft.key);
    expect(component.orderLines.at(-1)).toEqual({ productId: 'new', productName: 'Carro nuevo', productCode: 'JUG-000099', available: 0, selected: true, quantity: 6 });
    expect(component.newOrderProduct()).toBeNull();
    expect(component.notice()).toContain('Todavía no tiene precio de venta');
    permissions.delete('PRODUCTS.CREATE');
    expect(component.canCreateOrderProduct).toBe(false);
  });

  it('exige al menos $100 al escribir el precio de un producto nuevo del pedido y conserva el borrador', async () => {
    permissions.add('PRODUCTS.CREATE');
    const draft = { name: 'Carro nuevo', categoryId: 'cat', retailPrice: 99, quantity: 2, key: 'pedido-nuevo' };
    component.newOrderProduct.set(draft);
    catalog.createProduct.mockClear();
    for (const price of [0, 1, 99]) {
      draft.retailPrice = price;
      await component.addOrderProduct();
      expect(component.error()).toContain('$100');
      expect(component.newOrderProduct()).toBe(draft);
    }
    expect(catalog.createProduct).not.toHaveBeenCalled();
    draft.retailPrice = 100;
    catalog.createProduct.mockResolvedValue({ id: 'precio-100', name: draft.name, internalCode: 'JUG-000100', retailPrice: 100, availableStock: 0 });
    await component.addOrderProduct();
    expect(catalog.createProduct).toHaveBeenCalledWith(expect.objectContaining({ retailPrice: 100, forPurchaseOrder: true }), true, draft.key);
  });

  it('rechaza cantidades fraccionarias y productos sin seleccionar', async () => { component.orderLines[0].quantity = 1.5; expect(component.orderValidation()).toContain('enteras'); await component.saveOrder(); expect(create).not.toHaveBeenCalled(); component.orderLines[0].selected = false; expect(component.orderValidation()).toContain('Incluye'); });
  it('rechaza creación sin permiso efectivo', async () => { permissions.delete('PURCHASE_ORDERS.MANAGE'); await component.saveOrder(); expect(create).not.toHaveBeenCalled(); expect(component.saving()).toBe(false); });
  it('impide doble envío mientras espera al servidor', async () => {
    let resolve!: (value: { id: string; version: number; status: string }) => void;
    create.mockReturnValue(new Promise(r => { resolve = r; }));
    const first = component.saveOrder();
    expect(component.saving()).toBe(true);
    await component.saveOrder();
    expect(create).toHaveBeenCalledTimes(1);
    resolve({ id: 'order-1', version: 1, status: 'BORRADOR' });
    await first;
    expect(component.saving()).toBe(false);
  });
  it('descarga el PDF del pedido al enviarlo; imprimir queda en el detalle (auditoría S.19)', async () => {
    const draft = { id: 'order-1', supplierId: 'supplier', status: 'BORRADOR', visibleNumber: 'PED-1', createdAt: '2026-11-15T12:00:00Z', version: 1, sentAt: null, closedAt: null, lines: [{ id: 'line', productId: 'product', productCode: 'P1', productName: 'Producto', requestedQuantity: 2, receivedQuantity: 0, pendingQuantity: 2, excessQuantity: 0, suggestedQuantity: 2, estimatedUnitCost: null, observation: null }] } as any;
    const sentOrder = { ...draft, status: 'ENVIADO', version: 2, sentAt: '2026-11-15T12:01:00Z' };
    component.selectedOrder.set(draft); send.mockResolvedValue(sentOrder);
    const file = { blob: new Blob(['%PDF-']), fileName: 'pedido-PED-1.pdf' }; documentPdf.mockResolvedValue(file);
    const saved = vi.spyOn(component, 'saveDownloaded').mockImplementation(() => undefined);
    await component.sendOrder();
    expect(send).toHaveBeenCalledWith(draft);
    expect(documentPdf).toHaveBeenCalledWith(sentOrder);
    expect(saved).toHaveBeenCalledWith(file);
    expect(print).not.toHaveBeenCalled();
    expect(component.notice()).toContain('Se descargó el PDF');
    await component.printOrder(sentOrder);
    expect(print).toHaveBeenCalledWith(sentOrder, expect.objectContaining({ id: 'supplier' }), '');
  });
});
