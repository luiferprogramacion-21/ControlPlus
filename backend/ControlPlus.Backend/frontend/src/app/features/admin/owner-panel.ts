import { Component, inject, OnInit, signal } from '@angular/core';
import { CurrencyPipe, DatePipe } from '@angular/common';
import { HttpClient, HttpErrorResponse } from '@angular/common/http';
import { FormsModule } from '@angular/forms';
import { MatButtonModule } from '@angular/material/button';
import { firstValueFrom } from 'rxjs';
import { authorizationContext, errorText } from '../../core/api';

type Code = 'credits' | 'layaways';
interface Module { code: Code; paused: boolean; pending: { count: number; balance: number }; }
interface Overview {
  version: number;
  page: number;
  hasNext: boolean;
  modules: Module[];
  history: { id: string; module: Code; date: string; user: string; reason: string; paused: boolean }[];
}

@Component({
  selector: 'cp-owner-panel',
  imports: [CurrencyPipe, DatePipe, FormsModule, MatButtonModule],
  styleUrls: ['../directory.scss'],
  styles: [':host { display: grid; gap: 12px; } form { display: flex; flex-wrap: wrap; align-items: end; gap: 12px; } label { display: grid; gap: 4px; } .module-panel > button { justify-self: start; }'],
  template: `
    @if (message()) { <p role="status">{{ message() }}</p> }
    @if (data(); as overview) {
      @for (module of overview.modules; track module.code) {
        <section class="panel module-panel">
          <h3>{{ names[module.code] }}</h3>
          <p>Nuevas operaciones {{ module.paused ? 'pausadas' : 'activas' }}</p>
          <p>{{ module.pending.count }} pendientes · Saldo por cobrar {{ module.pending.balance | currency:'COP':'symbol-narrow':'1.0-0' }}</p>
          @if (selected() === module.code) {
            <p>{{ module.code === 'credits' ? 'Los abonos, saldos, comprobantes y ventas de contado siguen disponibles.' : 'Los abonos, entregas y cancelaciones de apartados existentes siguen disponibles.' }}</p>
            <form (ngSubmit)="save(module)">
              <label>Motivo <input class="text-field" name="reason" required maxlength="300" [(ngModel)]="reason"></label>
              <label>Tu contraseña <input class="text-field" name="password" type="password" autocomplete="current-password" required [(ngModel)]="password"></label>
              <button mat-flat-button type="submit" [disabled]="busy() || !password || !reason.trim()">Confirmar {{ module.paused ? 'reactivación' : 'pausa' }}</button>
              <button mat-button type="button" [disabled]="busy()" (click)="select(null)">Cancelar</button>
            </form>
          } @else {
            <button mat-button [disabled]="busy()" (click)="select(module.code)">{{ module.paused ? 'Reactivar' : 'Pausar nuevas operaciones' }}</button>
          }
        </section>
      }
      <section class="panel module-panel"><h3>Historial de cambios</h3>
        @for (entry of overview.history; track entry.id) {
          <p>{{ entry.date | date:'short' }} · {{ entry.user }} · {{ names[entry.module] }} ·
            {{ entry.paused ? 'Activo → Pausado' : 'Pausado → Activo' }} · {{ entry.reason }}</p>
        } @empty { <p>Aún no hay cambios.</p> }
        @if (overview.page > 1 || overview.hasNext) {
          <nav aria-label="Páginas del historial"><button mat-button [disabled]="busy() || overview.page === 1" (click)="load(overview.page - 1)">Anterior</button>
          <button mat-button [disabled]="busy() || !overview.hasNext" (click)="load(overview.page + 1)">Siguiente</button></nav>
        }
      </section>
    } @else { <button mat-button (click)="load()">Actualizar</button> }`
})
export class OwnerPanel implements OnInit {
  private readonly http = inject(HttpClient);
  readonly names = { credits: 'Créditos', layaways: 'Apartados' };
  readonly data = signal<Overview | null>(null);
  readonly selected = signal<Code | null>(null);
  readonly message = signal('');
  readonly busy = signal(false);
  reason = '';
  password = '';

  ngOnInit(): void { void this.load(); }
  select(code: Code | null): void { this.reason = ''; this.password = ''; this.selected.set(code); }
  async load(page = 1): Promise<void> {
    try { this.data.set(await firstValueFrom(this.http.get<Overview>('/api/owner/modules', { params: { page } }))); }
    catch (error) { this.data.set(null); this.message.set(errorText(error)); }
  }
  async save(module: Module): Promise<void> {
    const overview = this.data();
    if (!overview || this.busy() || !this.reason.trim() || !this.password) return;
    this.busy.set(true);
    try {
      await firstValueFrom(this.http.put('/api/owner/modules/' + module.code, {
        paused: !module.paused, expectedVersion: overview.version, password: this.password, reason: this.reason.trim()
      }, { context: authorizationContext() }));
      this.select(null);
      this.message.set('Cambio registrado.');
    } catch (error) {
      this.message.set(error instanceof HttpErrorResponse && error.status === 401 ? 'Verifica tu contraseña.' : errorText(error));
      if (error instanceof HttpErrorResponse && error.status === 409) this.select(null);
    } finally {
      this.password = '';
      await this.load();
      this.busy.set(false);
    }
  }
}
