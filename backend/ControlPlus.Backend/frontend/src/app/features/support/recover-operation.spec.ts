import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { HttpErrorResponse } from '@angular/common/http';
import { SessionService } from '../../core/session.service';
import { SupportApi } from './support-api';
import { RecoverOperation } from './recover-operation';

describe('Recuperación de la tienda', () => {
  const api = { authorizeRecovery: vi.fn(), reviewRecovery: vi.fn(), applyRecovery: vi.fn() };
  beforeEach(() => {
    vi.resetAllMocks();
    TestBed.configureTestingModule({ providers: [provideRouter([]),
      { provide: SessionService, useValue: { user: () => ({ userName: 'admin' }) } },
      { provide: SupportApi, useValue: api }] });
  });

  it('borra una contraseña incorrecta y bloquea el paso de revisión', async () => {
    const c = TestBed.createComponent(RecoverOperation).componentInstance;
    api.authorizeRecovery.mockRejectedValue(new HttpErrorResponse({ status: 401, error: { code: 'authentication.invalid_credentials' } }));
    c.password = 'prueba';
    await c.verify();
    expect(c.password).toBe('');
    expect(c.error()).toContain('incorrecta');
    expect(c.authorized()).toBe(false);
    expect(api.reviewRecovery).not.toHaveBeenCalled();
  });

  it('excluye copias ausentes y exige aceptación y texto exacto para aplicar el resumen revisado', async () => {
    const c = TestBed.createComponent(RecoverOperation).componentInstance;
    api.authorizeRecovery.mockResolvedValue({ ticket: 'a', copies: [
      { copyId: '1', available: false, verified: true }, { copyId: '2', available: true, verified: true }] });
    api.reviewRecovery.mockResolvedValue({ receipt: 'b', summary: { business: 'Prueba' } });
    c.password = 'prueba';
    await c.verify();
    expect(c.password).toBe('');
    await c.prepare();
    expect(api.reviewRecovery).toHaveBeenCalledWith('a', '2');
    c.confirmation = 'RESTAURAR';
    await c.apply();
    expect(api.applyRecovery).not.toHaveBeenCalled();
    c.accepted = true;
    api.applyRecovery.mockRejectedValue(new HttpErrorResponse({ status: 409 }));
    await c.apply();
    expect(api.applyRecovery).toHaveBeenCalledWith('b', 'RESTAURAR', true);
    expect(c.authorized()).toBe(false);
  });
});
