import { homeTasks } from './home';
import { CashState } from '../cash/cash-api';

const cash = (overrides: Partial<CashState> = {}): CashState => ({ isConfigured: true, hasOpenShift: false, defaultShiftMode: 'INDIVIDUAL', requiresPreviousShiftClosure: false, requiresOperatorSession: false, guidance: null, currentShift: null, ownOperatorSession: null, ...overrides });
const ids = (permissions: string[], state: CashState | null) => homeTasks(p => permissions.includes(p), state).map(task => task.id);

describe('Inicio: tareas frecuentes', () => {
  it('con la caja cerrada, «Abrir caja» va primero y «Vender» pide abrirla', () => {
    const tasks = homeTasks(p => ['SALES.CREATE', 'CASH.SHIFT_MANAGE'].includes(p), cash());
    expect(tasks[0].id).toBe('abrir-caja');
    expect(tasks.find(t => t.id === 'vender')?.description).toBe('Primero abre la caja.');
    expect(tasks.some(t => t.id === 'cerrar-caja')).toBe(false);
  });

  it('el Cajero ve «Abrir caja» y, con la caja abierta por él o por otra persona, «Cerrar caja» (23 y 28/11/2026)', () => {
    const cashier = ['SALES.CREATE', 'CASH.OWN_READ'];
    expect(homeTasks(p => cashier.includes(p), cash()).map(task => task.id)).toContain('abrir-caja');
    const shift = { id: 's1', mode: 'INDIVIDUAL', state: 'ABIERTA', operatingDate: '2026-11-23', openedAtUtc: '', initialAmount: 0, version: 1, responsibleUserId: 'u-cajero' };
    const open = cash({ hasOpenShift: true, currentShift: shift });
    expect(homeTasks(p => cashier.includes(p), open).map(task => task.id)).toContain('cerrar-caja');
    // La caja que abrió otra persona también se cierra, con la autorización de un Supervisor o del Administrador.
    const foreign = cash({ hasOpenShift: true, currentShift: null, openShiftResponsibleName: 'Administrador' });
    expect(homeTasks(p => cashier.includes(p), foreign).map(task => task.id)).toContain('cerrar-caja');
    expect(homeTasks(p => ['SALES.CREATE'].includes(p), foreign).map(task => task.id)).not.toContain('cerrar-caja');
  });

  it('con la caja abierta, «Vender» es la tarea principal y aparece «Cerrar caja»', () => {
    const tasks = homeTasks(p => ['SALES.CREATE', 'CASH.SHIFT_MANAGE'].includes(p), cash({ hasOpenShift: true }));
    expect(tasks.find(t => t.id === 'vender')?.primary).toBe(true);
    expect(tasks.some(t => t.id === 'abrir-caja')).toBe(false);
    expect(tasks.some(t => t.id === 'cerrar-caja')).toBe(true);
  });

  it('solo muestra lo que el rol puede hacer', () => {
    expect(ids(['PRODUCTS.READ'], null)).toEqual(['producto']);
    expect(ids(['CREDIT.MANAGE', 'LAYAWAY.MANAGE'], null)).toEqual(['abono', 'apartado']);
    expect(ids([], null)).toEqual([]);
  });

  it('un turno de otro día sin cerrar se ofrece primero', () => {
    expect(ids(['CASH.SHIFT_MANAGE', 'SALES.CREATE'], cash({ hasOpenShift: true, requiresPreviousShiftClosure: true }))[0]).toBe('cerrar-anterior');
  });
});
