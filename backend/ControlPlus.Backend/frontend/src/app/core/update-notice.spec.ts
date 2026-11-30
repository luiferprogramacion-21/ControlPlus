import { TestBed } from '@angular/core/testing';
import { DOCUMENT } from '@angular/common';
import { loadedMainScript, mainScriptOf, UpdateNotice, UpdateNoticeHost } from './update-notice';

const page = (main: string) => `<!doctype html><html><head><link rel="stylesheet" href="styles-XWEBB6XU.css"></head>` +
  `<body><app-root></app-root><script src="${main}" type="module"></script></body></html>`;

describe('Aviso de versión nueva (opción B del 28/11/2026)', () => {
  let added: HTMLScriptElement | null = null;
  afterEach(() => { added?.remove(); added = null; vi.restoreAllMocks(); });

  /** Simula una pantalla compilada que arrancó con este script principal. */
  function loadedWith(main: string): void {
    added = document.createElement('script');
    added.setAttribute('src', main);
    document.body.appendChild(added);
  }
  function respond(body: string, ok = true): void {
    vi.spyOn(globalThis, 'fetch').mockResolvedValue({ ok, text: () => Promise.resolve(body) } as Response);
  }

  it('lee el script principal con huella de la página y de la pantalla abierta', () => {
    expect(mainScriptOf(page('main-C75KZ5QW.js'))).toBe('main-C75KZ5QW.js');
    expect(mainScriptOf(page('main.js'))).toBeNull();
    expect(mainScriptOf('<script src="polyfills-AB12CD34.js"></script><script src="/main-ZZ99YY88.js"></script>')).toBe('main-ZZ99YY88.js');
    loadedWith('main-C75KZ5QW.js');
    expect(loadedMainScript(document)).toBe('main-C75KZ5QW.js');
  });

  it('avisa cuando el servidor ya entrega otra versión, y no antes', async () => {
    loadedWith('main-C75KZ5QW.js');
    const notice = TestBed.inject(UpdateNotice);
    respond(page('main-C75KZ5QW.js'));
    await notice.check();
    expect(notice.available()).toBe(false);
    respond(page('main-NEW00001.js'));
    await notice.check();
    expect(notice.available()).toBe(true);
    expect(fetch).toHaveBeenCalledWith('/index.html', expect.objectContaining({ cache: 'no-store' }));
  });

  it('si el servicio no responde (se está instalando) no avisa y lo vuelve a intentar después', async () => {
    loadedWith('main-C75KZ5QW.js');
    const notice = TestBed.inject(UpdateNotice);
    vi.spyOn(globalThis, 'fetch').mockRejectedValue(new TypeError('Failed to fetch'));
    await notice.check();
    expect(notice.available()).toBe(false);
    respond('Servicio no disponible', false);
    await notice.check();
    expect(notice.available()).toBe(false);
    respond(page('main-NEW00001.js'));
    await notice.check();
    expect(notice.available()).toBe(true);
  });

  it('revisa al volver a la ventana con un clic, aunque nunca haya dejado de verse (30/11/2026)', async () => {
    loadedWith('main-C75KZ5QW.js');
    vi.useFakeTimers();
    try {
      const notice = TestBed.inject(UpdateNotice);
      respond(page('main-NEW00001.js'));
      notice.start();
      window.dispatchEvent(new Event('focus'));
      await vi.waitFor(() => expect(notice.available()).toBe(true));
    } finally { vi.useRealTimers(); }
  });

  it('en desarrollo, sin huella, no pregunta nada', async () => {
    const notice = TestBed.inject(UpdateNotice);
    const fetchSpy = vi.spyOn(globalThis, 'fetch');
    notice.start();
    await notice.check();
    expect(fetchSpy).not.toHaveBeenCalled();
    expect(notice.available()).toBe(false);
  });

  it('muestra el aviso con «Actualizar», que recarga la pantalla solo al pulsarlo', async () => {
    loadedWith('main-C75KZ5QW.js');
    const reload = vi.fn();
    const doc = TestBed.inject(DOCUMENT);
    const notice = TestBed.inject(UpdateNotice);
    vi.spyOn(notice, 'start').mockImplementation(() => undefined);
    vi.spyOn(notice, 'reload').mockImplementation(reload);
    const fixture = TestBed.createComponent(UpdateNoticeHost);
    fixture.detectChanges();
    expect(doc.querySelector('.update-notice')).toBeNull();
    respond(page('main-NEW00001.js'));
    await notice.check();
    fixture.detectChanges();
    const box = fixture.nativeElement.querySelector('.update-notice') as HTMLElement;
    expect(box.textContent).toContain('Hay una versión nueva de ControlPlus');
    expect(reload).not.toHaveBeenCalled();
    (box.querySelector('button') as HTMLButtonElement).click();
    expect(reload).toHaveBeenCalledTimes(1);
  });
});
