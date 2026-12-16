import { provideHttpClient } from '@angular/common/http';
import { HttpTestingController, provideHttpClientTesting } from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { OwnerPanel } from './owner-panel';

describe('Panel del propietario', () => {
  it('confirma el módulo seleccionado, limpia la contraseña y actualiza los datos', async () => {
    TestBed.configureTestingModule({ providers: [provideHttpClient(), provideHttpClientTesting()] });
    const panel = TestBed.runInInjectionContext(() => new OwnerPanel());
    const http = TestBed.inject(HttpTestingController);
    const credits = { code: 'credits' as const, paused: false, pending: { count: 2, balance: 35000 } };
    const overview = { version: 1, page: 1, hasNext: false, modules: [credits], history: [] };
    panel.data.set(overview);
    panel.select('credits');
    panel.reason = '  Cerrar nuevas solicitudes  ';
    panel.password = 'demo';
    const save = panel.save(credits);
    const change = http.expectOne('/api/owner/modules/credits');
    expect(change.request.method).toBe('PUT');
    expect(change.request.body).toEqual({ paused: true, expectedVersion: 1, reason: 'Cerrar nuevas solicitudes', password: 'demo' });
    change.flush(null);
    await Promise.resolve();
    http.expectOne('/api/owner/modules?page=1').flush({ ...overview, version: 2, modules: [{ ...credits, paused: true }] });
    await save;
    expect(panel.password).toBe('');
    expect(panel.selected()).toBeNull();
    expect(panel.data()?.modules[0].paused).toBe(true);
    http.verify();
  });
});
