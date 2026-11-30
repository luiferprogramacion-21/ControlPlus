import { DOCUMENT } from '@angular/common';
import { Component, inject, Injectable, signal } from '@angular/core';

/**
 * Aviso de versión nueva (decisión del usuario del 28/11/2026, opción B). Una pantalla que ya estaba abierta sigue
 * con la versión que cargó aunque se instale otra. Cada versión compilada trae su script principal con una huella en
 * el nombre (main-C75KZ5QW.js): si el servidor ya entrega otro, se avisa con un botón «Actualizar». Nunca se recarga
 * sola, para no interrumpir una venta.
 */
export const UPDATE_CHECK_MS = 60_000;

const HASHED_MAIN = /(?:^|\/)(main-[A-Za-z0-9]{8}\.js)$/;

/** El script principal que anuncia una página, por ejemplo «main-C75KZ5QW.js»; null si no lleva huella. */
export function mainScriptOf(html: string): string | null {
  for (const match of html.matchAll(/<script\b[^>]*\bsrc="([^"]+)"/g)) {
    const hashed = HASHED_MAIN.exec(match[1]);
    if (hashed) return hashed[1];
  }
  return null;
}

/** El script principal con el que arrancó esta pantalla; null en desarrollo (ng serve no pone huella). */
export function loadedMainScript(doc: Document): string | null {
  for (const script of Array.from(doc.scripts)) {
    const hashed = HASHED_MAIN.exec(script.getAttribute('src') ?? '');
    if (hashed) return hashed[1];
  }
  return null;
}

@Injectable({ providedIn: 'root' })
export class UpdateNotice {
  readonly available = signal(false);
  private readonly doc = inject(DOCUMENT);
  private readonly loaded = loadedMainScript(this.doc);
  private timer: ReturnType<typeof setInterval> | undefined;

  /**
   * Empieza a revisar cada minuto, cuando la ventana vuelve a verse y cuando se hace clic en ella (prueba del 30/11/2026:
   * con la ventana a la vista junto a PowerShell no cambia su visibilidad, solo el foco). Sin versión compilada no hace nada.
   */
  start(): void {
    if (!this.loaded || this.timer !== undefined) return;
    this.timer = setInterval(() => void this.check(), UPDATE_CHECK_MS);
    this.doc.addEventListener('visibilitychange', () => { if (this.doc.visibilityState === 'visible') void this.check(); });
    this.doc.defaultView?.addEventListener('focus', () => void this.check());
  }

  /** Pregunta al servidor qué versión entrega ahora. Si no responde (por ejemplo, mientras se instala), lo intenta después. */
  async check(): Promise<void> {
    if (!this.loaded || this.available()) return;
    try {
      const response = await fetch('/index.html', { cache: 'no-store', credentials: 'same-origin' });
      if (!response.ok) return;
      const latest = mainScriptOf(await response.text());
      if (latest && latest !== this.loaded) this.available.set(true);
    } catch { /* Servicio detenido o reiniciándose: se revisa en el siguiente intento. */ }
  }

  reload(): void { this.doc.defaultView?.location.reload(); }
}

@Component({
  selector: 'cp-update-notice',
  template: `@if (notice.available()) {
    <div class="update-notice" role="status" aria-live="polite">
      <span><strong>Hay una versión nueva de ControlPlus.</strong> Termina lo que estás haciendo y pulsa Actualizar.</span>
      <button class="button button--primary" type="button" (click)="notice.reload()">Actualizar</button>
    </div>
  }`,
  styles: `
    .update-notice { position: fixed; z-index: 60; left: 50%; bottom: 18px; transform: translateX(-50%); display: flex; flex-wrap: wrap; align-items: center; gap: 10px 14px; width: max-content; max-width: calc(100% - 32px); padding: 10px 12px 10px 16px; border: 2px solid var(--cp-warning); border-radius: 12px; background: var(--cp-warning-soft); color: var(--cp-text); box-shadow: var(--cp-shadow); font-size: 14px; }
    .update-notice strong { color: var(--cp-warning); }
    .update-notice .button { flex: 0 0 auto; min-height: 40px; }
  `,
})
export class UpdateNoticeHost {
  readonly notice = inject(UpdateNotice);
  constructor() { this.notice.start(); }
}
