import { TestBed } from '@angular/core/testing';
import { vi } from 'vitest';
import { SessionService } from '../../core/session.service';
import { CashApi, Reconciliation } from './cash-api';
import { Cash } from './cash';
import { AuthorizationDialog, AuthorizationPrompt } from '../../shared/authorization-dialog';
import { EstablishmentService } from '../../core/establishment';
import { ConfirmationDialog } from '../../shared/confirmation-dialog';
import { OperatorCard, OperatorContext } from '../../shared/operator-card';

const individual: OperatorContext = { shared: false, role: null, sessionId: null };

describe('Cierre de caja', () => {
  const reconciliation: Reconciliation = {
    shiftId: 'shift-1', shiftVersion: 4, totalExpected: 100, totalCounted: null,
    totalDifference: null, cashDifference: null,
    paymentMethods: [{ paymentMethodId: 'cash-1', code: 'EFECTIVO', name: 'Efectivo', affectsCash: true,
      expectedAmount: 100, countedAmount: null, difference: null }],
  };
  const closed = { isConfigured: true, hasOpenShift: false, defaultShiftMode: 'INDIVIDUAL', requiresPreviousShiftClosure: false,
    requiresOperatorSession: false, guidance: null, currentShift: null, ownOperatorSession: null };
  let api: { closureDifferenceReasons: ReturnType<typeof vi.fn>; close: ReturnType<typeof vi.fn>; state: ReturnType<typeof vi.fn> };
  let screen: Cash;
  const dialog = { open: vi.fn(async (prompt: AuthorizationPrompt) => { try { await prompt.run({ userName: 'supervisor', password: 'clave' }); } catch { /* La ventana conserva el error. */ } return true; }) };

  beforeEach(() => {
    api = {
      closureDifferenceReasons: vi.fn(),
      close: vi.fn().mockResolvedValue(reconciliation),
      state: vi.fn().mockResolvedValue(closed),
    };
    TestBed.configureTestingModule({ providers: [
      { provide: CashApi, useValue: api },
      { provide: SessionService, useValue: { has: (permission: string) => permission === 'CASH.SHIFT_MANAGE', hasRole: () => false, user: () => ({ userName: 'operador' }) } },
      { provide: AuthorizationDialog, useValue: dialog },
      { provide: OperatorCard, useValue: { ensure: vi.fn(async () => individual) } },
      { provide: EstablishmentService, useValue: { name: () => 'Tienda', load: () => Promise.resolve() } },
    ] });
    screen = TestBed.runInInjectionContext(() => new Cash());
    screen.reconciliation.set(reconciliation);
    screen.counted = { 'cash-1': 100 };
  });

  it('muestra la modalidad configurada y no presenta un valor provisional como definitivo', () => {
    expect(screen.configuredModeLabel('COMPARTIDO')).toBe('Cargando…');
    screen.stateLoading.set(false);
    expect(screen.configuredModeLabel('COMPARTIDO')).toBe('Compartido');
    expect(screen.configuredModeLabel(null)).toBe('No disponible');
    screen.stateReadError.set(true);
    expect(screen.configuredModeLabel('INDIVIDUAL')).toBe('No disponible');
  });

  it('cierra sin diferencia, sin consultar motivos ni enviar autorización', async () => {
    await screen.close();
    expect(api.closureDifferenceReasons).not.toHaveBeenCalled();
    expect(api.close).toHaveBeenCalledWith('shift-1', {
      version: 4, paymentMethods: [{ paymentMethodId: 'cash-1', countedAmount: 100 }],
      differenceReasonId: null, differenceObservation: null, authorization: null,
    });
  });

  it('calcula la diferencia con el total escrito, incluidos los pesos que vienen de monedas', () => {
    screen.reconciliation.set({ ...reconciliation, paymentMethods: [
      { ...reconciliation.paymentMethods[0], expectedAmount: 145_550 },
    ] });
    screen.counted['cash-1'] = 145_650;
    expect(screen.hasValidCounts).toBe(true);
    expect(screen.difference).toBe(100);
    expect(screen.methodDifference('cash-1', 145_550)).toBe(100);
    screen.counted['cash-1'] = 145_500;
    expect(screen.difference).toBe(-50);
  });

  it('un total vacío, negativo, decimal o fuera del rango seguro impide avanzar y cerrar', async () => {
    for (const invalid of [null, -1, 100.5, Number.NaN, Number.POSITIVE_INFINITY, Number.MAX_SAFE_INTEGER + 1]) {
      screen.counted['cash-1'] = invalid;
      screen.closeStep.set(1);
      screen.goToCloseStep(2);
      await screen.close();
      expect(screen.hasValidCounts).toBe(false);
      expect(screen.closeStep()).toBe(1);
    }
    expect(api.close).not.toHaveBeenCalled();
    screen.counted['cash-1'] = 0;
    expect(screen.hasValidCounts).toBe(true);
  });

  it('permite escribir el total directamente y conserva los tres pasos y el contrato de cierre', async () => {
    const fixture = TestBed.createComponent(Cash);
    const component = fixture.componentInstance;
    vi.spyOn(component, 'refresh').mockResolvedValue(undefined);
    component.state.set({ ...closed, hasOpenShift: true,
      currentShift: { id: 'shift-1', mode: 'INDIVIDUAL', state: 'ABIERTA', operatingDate: '2026-12-09',
        openedAtUtc: '2026-12-09T12:00:00Z', initialAmount: 100, version: 4, responsibleUserId: null } });
    component.stateLoading.set(false);
    component.reconciliation.set(reconciliation);
    component.counted = { 'cash-1': null };
    component.closingMode.set(true);
    fixture.detectChanges(); await fixture.whenStable(); fixture.detectChanges();
    const root = fixture.nativeElement as HTMLElement;
    const input = root.querySelector<HTMLInputElement>('input[aria-label="Efectivo contado"]')!;
    expect(input).toBeTruthy();
    expect(input.getAttribute('inputmode')).toBe('decimal');
    expect(input.getAttribute('min')).toBe('0');
    expect(input.getAttribute('step')).toBe('1');
    expect(document.activeElement).toBe(input);
    expect(root.textContent).toContain('Incluye los billetes y las monedas.');
    expect(root.querySelector('.bill-count')).toBeNull();
    const next = root.querySelector<HTMLButtonElement>('.closing-actions .button--primary')!;
    expect(next.disabled).toBe(true);
    input.value = '100'; input.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText' }));
    fixture.detectChanges(); await fixture.whenStable(); fixture.detectChanges();
    expect(component.counted['cash-1']).toBe(100);
    expect(component.difference).toBe(0);
    expect(next.disabled).toBe(false);
    next.click(); fixture.detectChanges();
    expect(component.closeStep()).toBe(2);
    component.goToCloseStep(3); fixture.detectChanges();
    expect(root.textContent).toContain('Paso 3 de 3');
    expect(root.textContent).toContain('Efectivo contado');
    await component.close();
    expect(api.close).toHaveBeenCalledWith('shift-1', {
      version: 4, paymentMethods: [{ paymentMethodId: 'cash-1', countedAmount: 100 }],
      differenceReasonId: null, differenceObservation: null, authorization: null,
    });
  });

  it('envía el motivo seleccionado y las credenciales en un cierre con diferencia', async () => {
    api.closureDifferenceReasons.mockResolvedValue([{ id: 'reason-1', code: 'FALTANTE', name: 'Faltante', isActive: true }]);
    screen.counted['cash-1'] = 90;
    await screen.loadReasons();
    screen.reasonId = 'reason-1';
    screen.differenceObservation = 'Conteo verificado';
    await screen.close();
    expect(api.close).toHaveBeenCalledWith('shift-1', {
      version: 4, paymentMethods: [{ paymentMethodId: 'cash-1', countedAmount: 90 }],
      differenceReasonId: 'reason-1', differenceObservation: 'Conteo verificado',
      authorization: { userName: 'supervisor', password: 'clave' },
    });
  });

  it('una lista vacía bloquea solo el cierre con diferencia', async () => {
    api.closureDifferenceReasons.mockResolvedValue([]);
    screen.counted['cash-1'] = 90;
    await screen.loadReasons();
    expect(screen.reasons()).toEqual([]);
    await screen.close();
    expect(api.close).not.toHaveBeenCalled();
    screen.counted['cash-1'] = 100;
    await screen.close();
    expect(api.close).toHaveBeenCalledOnce();
  });

  it('distingue un error de consulta y permite reintentar sin perder el arqueo', async () => {
    api.closureDifferenceReasons.mockRejectedValueOnce(new Error('sin respuesta'))
      .mockResolvedValueOnce([{ id: 'reason-1', code: 'FALTANTE', name: 'Faltante', isActive: true }]);
    screen.counted['cash-1'] = 90;
    await screen.loadReasons();
    expect(screen.reasons()).toBeNull();
    expect(screen.reasonsError()).toBeTruthy();
    expect(screen.counted['cash-1']).toBe(90);
    await screen.loadReasons();
    expect(screen.reasonsError()).toBe('');
    expect(screen.reasons()).toHaveLength(1);
    expect(screen.counted['cash-1']).toBe(90);
  });

  it('muestra carga mientras se consulta y conserva el conteo si falla el cierre', async () => {
    let release!: (value: { id: string; code: string; name: string; isActive: boolean }[]) => void;
    api.closureDifferenceReasons.mockReturnValue(new Promise(resolve => { release = resolve; }));
    screen.counted['cash-1'] = 90;
    const reading = screen.loadReasons();
    expect(screen.reasonsLoading()).toBe(true);
    expect(screen.reasons()).toBeNull();
    release([{ id: 'reason-1', code: 'FALTANTE', name: 'Faltante', isActive: true }]);
    await reading;
    expect(screen.reasonsLoading()).toBe(false);
    screen.reasonId = 'reason-1';
    api.close.mockRejectedValueOnce(new Error('conflicto'));
    await screen.close();
    expect(screen.counted['cash-1']).toBe(90);
    expect(screen.reasonId).toBe('reason-1');
    expect(screen.reconciliation()?.shiftVersion).toBe(4);
  });

  it('solo se cuenta el efectivo: Nequi y transferencias se muestran del sistema y no se envían ni generan diferencia', async () => {
    const withElectronic: Reconciliation = { ...reconciliation, totalExpected: 330, paymentMethods: [
      ...reconciliation.paymentMethods,
      { paymentMethodId: 'nequi-1', code: 'NEQUI', name: 'Nequi', affectsCash: false, expectedAmount: 180, countedAmount: null, difference: null },
      { paymentMethodId: 'transfer-1', code: 'TRANSFERENCIA', name: 'Transferencia', affectsCash: false, expectedAmount: 50, countedAmount: null, difference: null },
    ] };
    screen.reconciliation.set(withElectronic);
    screen.counted = { 'cash-1': 100 };
    expect(screen.cashMethods().map(m => m.code)).toEqual(['EFECTIVO']);
    expect(screen.electronicMethods().map(m => m.code)).toEqual(['NEQUI', 'TRANSFERENCIA']);
    expect(screen.electronicTotal).toBe(230);
    expect(screen.cashExpected).toBe(100);
    expect(screen.hasValidCounts).toBe(true);
    expect(screen.difference).toBe(0);
    await screen.close();
    expect(api.closureDifferenceReasons).not.toHaveBeenCalled();
    expect(api.close).toHaveBeenCalledWith('shift-1', {
      version: 4, paymentMethods: [{ paymentMethodId: 'cash-1', countedAmount: 100 }],
      differenceReasonId: null, differenceObservation: null, authorization: null,
    });
  });

  it('un Cajero abre la caja pidiendo la autorización de un Supervisor o Administrador', async () => {
    (TestBed.inject(SessionService) as unknown as { has: (p: string) => boolean }).has = () => false;
    const open = vi.fn().mockResolvedValue({});
    (api as unknown as { open: typeof open }).open = open;
    dialog.open.mockClear(); screen.initialAmount = 50000;
    await screen.open();
    expect(dialog.open).toHaveBeenCalledOnce();
    const prompt = dialog.open.mock.calls[0][0] as AuthorizationPrompt;
    expect(prompt.title).toBe('Autorizar apertura de caja');
    expect(prompt.allowCredential).toBe(true);
    expect(open).toHaveBeenCalledWith(50000, null, { userName: 'supervisor', password: 'clave' }, 'INDIVIDUAL');
  });

  it('un Supervisor o Administrador abre la caja sin ventana de autorización', async () => {
    const open = vi.fn().mockResolvedValue({});
    (api as unknown as { open: typeof open }).open = open;
    dialog.open.mockClear(); screen.initialAmount = 20000;
    await screen.open();
    expect(dialog.open).not.toHaveBeenCalled();
    expect(open).toHaveBeenCalledWith(20000, null, undefined, 'INDIVIDUAL');
  });

  it('quien abre elige la modalidad del turno; por defecto es individual', async () => {
    const open = vi.fn().mockResolvedValue({});
    (api as unknown as { open: typeof open }).open = open;
    expect(screen.openModeFor(null)).toBe('INDIVIDUAL');
    screen.openMode = 'COMPARTIDO'; screen.initialAmount = 10000;
    await screen.open();
    expect(open).toHaveBeenCalledWith(10000, null, undefined, 'COMPARTIDO');
    expect(screen.openMode).toBeNull();
  });
});

describe('Cajón de dinero en Caja', () => {
  const shift = { id: 'shift-1', mode: 'INDIVIDUAL', state: 'ABIERTA', operatingDate: '2026-11-19', openedAtUtc: '2026-11-19T13:00:00Z',
    initialAmount: 0, version: 1, responsibleUserId: null };
  const openState = { isConfigured: true, hasOpenShift: true, defaultShiftMode: 'INDIVIDUAL', requiresPreviousShiftClosure: false,
    requiresOperatorSession: false, guidance: null, currentShift: shift, ownOperatorSession: null };
  const confirm = vi.fn();
  let api: Record<'openDrawer' | 'movement' | 'state' | 'movements' | 'drawerStatus' | 'reconciliation', ReturnType<typeof vi.fn>>;
  let screen: Cash;
  let roles: string[];
  const authorize = vi.fn(async (prompt: AuthorizationPrompt) => { await prompt.run({ userName: 'admin', password: 'clave' }); return true; });
  let operator: OperatorContext | null;
  const ensure = vi.fn(async () => operator);

  beforeEach(() => {
    confirm.mockReset().mockResolvedValue(true); authorize.mockClear(); ensure.mockClear(); roles = ['ADMINISTRADOR']; operator = individual;
    api = {
      openDrawer: vi.fn().mockResolvedValue({ status: 'ENVIADO' }),
      movement: vi.fn().mockResolvedValue({ id: 'm1', type: 'INGRESO', category: 'MANUAL', amount: 5000, concept: 'Base', occurredAtUtc: '', drawerStatus: 'ENVIADO' }),
      state: vi.fn().mockResolvedValue(openState),
      movements: vi.fn().mockResolvedValue({ items: [] }),
      drawerStatus: vi.fn().mockResolvedValue({ enabled: true, profileName: 'Recibos caja', canOpen: true }),
      reconciliation: vi.fn().mockResolvedValue({ shiftId: 'shift-1', shiftVersion: 1, totalExpected: 0, totalCounted: null, totalDifference: null, cashDifference: null, paymentMethods: [] }),
    };
    TestBed.configureTestingModule({ providers: [
      { provide: CashApi, useValue: api },
      { provide: SessionService, useValue: { has: (permission: string) => ['CASH.SHIFT_MANAGE', 'CASH.MOVEMENTS_MANAGE'].includes(permission),
        hasRole: (...codes: string[]) => codes.some(code => roles.includes(code)), user: () => ({ userName: 'supervisor' }) } },
      { provide: AuthorizationDialog, useValue: { open: authorize } },
      { provide: OperatorCard, useValue: { ensure } },
      { provide: ConfirmationDialog, useValue: { confirm } },
      { provide: EstablishmentService, useValue: { name: () => 'Tienda', load: () => Promise.resolve() } },
    ] });
    screen = TestBed.runInInjectionContext(() => new Cash());
    screen.state.set(openState);
    screen.drawer.set({ enabled: true, profileName: 'Recibos caja', canOpen: true });
  });

  it('pide confirmación y envía el motivo con una clave nueva', async () => {
    screen.drawerReason = '  Entregar cambio  ';
    await screen.openDrawer();
    expect(confirm).toHaveBeenCalledOnce();
    expect(api.openDrawer).toHaveBeenCalledWith('Entregar cambio', expect.stringMatching(/^[0-9a-f-]{36}$/));
    expect(screen.drawerReason).toBe('');
    expect(screen.notice()).toContain('Comprueba si el cajón se abrió');
  });

  it('sin motivo, sin confirmar o sin cajón habilitado no envía la orden', async () => {
    await screen.openDrawer();
    screen.drawerReason = 'Revisar efectivo'; confirm.mockResolvedValue(false);
    await screen.openDrawer();
    confirm.mockResolvedValue(true); screen.drawer.set({ enabled: false, profileName: null, canOpen: false });
    await screen.openDrawer();
    expect(api.openDrawer).not.toHaveBeenCalled();
  });

  it('un resultado incierto bloquea otra orden hasta preparar una nueva solicitud', async () => {
    api.openDrawer.mockResolvedValue({ status: 'INCIERTO', message: 'No se pudo confirmar el envío.' });
    screen.drawerReason = 'Revisar efectivo';
    await screen.openDrawer();
    expect(screen.drawerUncertain()).toBe(true);
    expect(screen.error()).toBe('No se pudo confirmar el envío.');
    await screen.openDrawer();
    expect(api.openDrawer).toHaveBeenCalledOnce();
    screen.prepareNewDrawerOpen();
    expect(screen.drawerUncertain()).toBe(false);
    expect(screen.drawerReason).toBe('');
  });

  it('después de un movimiento de efectivo avisa el resultado del cajón', async () => {
    api.movement.mockResolvedValue({ id: 'm1', type: 'INGRESO', category: 'MANUAL', amount: 5000, concept: 'Base', occurredAtUtc: '', drawerStatus: 'FALLIDO' });
    screen.kind = 'incomes'; screen.amount = 5000; screen.concept = 'Base';
    await screen.move();
    expect(api.movement).toHaveBeenCalledWith('incomes', 5000, 'Base', null, null);
    expect(authorize).not.toHaveBeenCalled();
    expect(screen.notice()).toBe('Movimiento registrado.');
    expect(screen.drawerNotice()).toContain('no se pudo abrir');
  });

  it('el Supervisor registra un movimiento con la autorización del Administrador (punto 13)', async () => {
    roles = ['SUPERVISOR'];
    screen.kind = 'cash-drops'; screen.amount = 20000; screen.concept = 'Retiro para el banco';
    await screen.move();
    expect(authorize).toHaveBeenCalledWith(expect.objectContaining({ title: 'Autorizar movimiento de caja',
      description: expect.stringContaining('los autoriza el Administrador'), detail: 'Retiro de efectivo de 20.000 COP · Retiro para el banco',
      requireDifferentUser: true, allowCredential: true }));
    expect(api.movement).toHaveBeenCalledWith('cash-drops', 20000, 'Retiro para el banco', null, { userName: 'admin', password: 'clave' });
    expect(screen.notice()).toBe('Movimiento registrado.');
  });

  it('en turno compartido decide el rol de quien pasó su carné, aunque la sesión sea del Administrador', async () => {
    operator = { shared: true, role: 'CAJERO', sessionId: 'session-1' };
    api.state.mockResolvedValue({ ...openState, requiresOperatorSession: true, activeOperatorRole: 'CAJERO', ownOperatorSession: { id: 'session-1', state: 'ACTIVA' } });
    screen.kind = 'incomes'; screen.amount = 1000; screen.concept = 'Base';
    await screen.move();
    expect(ensure).toHaveBeenCalledWith('Ingreso de 1.000 COP · Base');
    expect(authorize).toHaveBeenCalledWith(expect.objectContaining({ requireDifferentUser: false, description: expect.stringContaining('los autoriza el Administrador') }));
    expect(api.movement).toHaveBeenCalledWith('incomes', 1000, 'Base', 'session-1', { userName: 'admin', password: 'clave' });
    expect(screen.state()?.ownOperatorSession?.id).toBe('session-1');
  });

  it('en turno compartido el carné del Administrador registra el movimiento sin pedir autorización', async () => {
    roles = ['SUPERVISOR'];
    operator = { shared: true, role: 'ADMINISTRADOR', sessionId: 'session-2' };
    screen.kind = 'expenses'; screen.amount = 3000; screen.concept = 'Bolsas';
    await screen.move();
    expect(authorize).not.toHaveBeenCalled();
    expect(api.movement).toHaveBeenCalledWith('expenses', 3000, 'Bolsas', 'session-2', null);
  });

  it('si se cancela el carné, no registra nada (pruebas del usuario del 25/11/2026)', async () => {
    operator = null;
    screen.kind = 'incomes'; screen.amount = 1000; screen.concept = 'Base';
    await screen.move();
    expect(authorize).not.toHaveBeenCalled();
    expect(api.movement).not.toHaveBeenCalled();
  });
});

describe('Cierre de caja del Cajero (pruebas del usuario del 24/11/2026, punto 4)', () => {
  it('el Cajero dueño de su turno individual ve los pasos para contar y cerrar la caja', async () => {
    const shift = { id: 'shift-9', mode: 'INDIVIDUAL', state: 'ABIERTA', operatingDate: '2026-11-24', openedAtUtc: '2026-11-24T13:00:00Z',
      initialAmount: 50000, version: 2, responsibleUserId: 'cajero-1' };
    const state = { isConfigured: true, hasOpenShift: true, defaultShiftMode: 'INDIVIDUAL', requiresPreviousShiftClosure: false,
      requiresOperatorSession: false, guidance: null, currentShift: shift, ownOperatorSession: null };
    const api = {
      state: vi.fn().mockResolvedValue(state),
      movements: vi.fn().mockResolvedValue({ items: [] }),
      reconciliation: vi.fn().mockResolvedValue({ shiftId: 'shift-9', shiftVersion: 2, totalExpected: 50000, totalCounted: null, totalDifference: null, cashDifference: null,
        paymentMethods: [{ paymentMethodId: 'cash-1', code: 'EFECTIVO', name: 'Efectivo', affectsCash: true, expectedAmount: 50000, countedAmount: null, difference: null }] }),
    };
    TestBed.configureTestingModule({ providers: [
      { provide: CashApi, useValue: api },
      { provide: SessionService, useValue: { has: (permission: string) => permission === 'CASH.OWN_READ', hasRole: () => false, user: () => ({ id: 'cajero-1', userName: 'cajero', displayName: 'Cajero' }) } },
      { provide: AuthorizationDialog, useValue: { open: vi.fn() } },
      { provide: OperatorCard, useValue: { ensure: vi.fn(async () => individual) } },
      { provide: ConfirmationDialog, useValue: { confirm: vi.fn() } },
      { provide: EstablishmentService, useValue: { name: () => 'Tienda', load: () => Promise.resolve() } },
    ] });
    const fixture = TestBed.createComponent(Cash);
    await fixture.componentInstance.refresh();
    fixture.componentInstance.closingMode.set(true);
    fixture.detectChanges(); await fixture.whenStable(); fixture.detectChanges();
    const text = (fixture.nativeElement as HTMLElement).textContent ?? '';
    expect(api.reconciliation).toHaveBeenCalled();
    expect(text).toContain('Paso 1 de 3');
    expect(text).toContain('EFECTIVO ESPERADO');
  });
});

describe('La caja la cierra quien la abrió o un cargo superior (30/11/2026)', () => {
  it('un Cajero no ve «Cerrar caja» ni cuenta la caja que abrió otra persona', async () => {
    const foreign = { isConfigured: true, hasOpenShift: true, defaultShiftMode: null, requiresPreviousShiftClosure: false,
      requiresOperatorSession: false, guidance: null, currentShift: null, ownOperatorSession: null, openShiftResponsibleName: 'Administrador' };
    const api = { state: vi.fn().mockResolvedValue(foreign), movements: vi.fn().mockResolvedValue({ items: [] }), reconciliation: vi.fn() };
    TestBed.configureTestingModule({ providers: [
      { provide: CashApi, useValue: api },
      { provide: SessionService, useValue: { has: (permission: string) => permission === 'CASH.OWN_READ', hasRole: () => false, user: () => ({ id: 'u-cajero', userName: 'cajero', displayName: 'Cajera' }) } },
      { provide: AuthorizationDialog, useValue: { open: vi.fn() } },
      { provide: OperatorCard, useValue: { ensure: vi.fn(async () => individual) } },
      { provide: EstablishmentService, useValue: { name: () => 'Tienda', load: () => Promise.resolve() } },
      { provide: ConfirmationDialog, useValue: { confirm: vi.fn(async () => true) } },
    ] });
    const screen = TestBed.runInInjectionContext(() => new Cash());
    await screen.refresh();
    expect(screen.canClose).toBe(false);
    expect(api.reconciliation).not.toHaveBeenCalled();
  });
});
