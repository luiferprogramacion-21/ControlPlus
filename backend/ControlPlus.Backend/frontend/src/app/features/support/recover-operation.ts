import { Component, DestroyRef, inject, signal } from '@angular/core';
import { DatePipe } from '@angular/common';
import { FormsModule } from '@angular/forms';
import { ActivatedRoute, RouterLink } from '@angular/router';
import { HttpErrorResponse } from '@angular/common/http';
import { errorText } from '../../core/api';
import { SessionService } from '../../core/session.service';
import { RecoveryReview, RestorableCopy, SupportApi } from './support-api';

@Component({
  selector: 'cp-recover-operation',
  imports: [FormsModule, RouterLink, DatePipe],
  templateUrl: './recover-operation.html',
  styleUrl: './support.scss',
})
export class RecoverOperation {
  readonly session = inject(SessionService);
  private readonly api = inject(SupportApi);
  private readonly route = inject(ActivatedRoute);
  readonly copies = signal<RestorableCopy[]>([]);
  readonly authorized = signal(false);
  readonly pending = signal(false);
  readonly error = signal('');
  password = '';
  copyId = '';
  confirmation = '';
  protected ticket = '';
  readonly review = signal<RecoveryReview | null>(null);
  readonly outcome = signal('');
  private readonly lifetime = inject(DestroyRef);
  accepted = false;

  async prepare(): Promise<void> {
    if (this.pending() || !this.copies().some(c => c.copyId === this.copyId)) return;
    this.pending.set(true);
    this.error.set('');
    try {
      this.review.set(await this.api.reviewRecovery(this.ticket, this.copyId));
    } catch (e) {
      this.error.set(errorText(e));
      this.authorized.set(false);
    } finally { this.pending.set(false); }
  }

  async apply(): Promise<void> {
    const review = this.review();
    if (!review || this.pending() || this.outcome() || !this.accepted || this.confirmation !== 'RESTAURAR') return;
    this.pending.set(true);
    this.error.set('');
    try {
      await this.api.applyRecovery(review.receipt, this.confirmation, this.accepted);
    } catch (e) {
      if (!(e instanceof HttpErrorResponse && e.status === 0)) {
        this.error.set(errorText(e));
        this.pending.set(false);
        this.review.set(null);
        this.authorized.set(false);
        this.confirmation = '';
        this.accepted = false;
        return;
      }
    }
    this.outcome.set('Recuperación en curso. ControlPlus se reiniciará. Mantén esta pantalla abierta.');
    this.session.logout();
    const deadline = Date.now() + 30 * 60_000;
    while (Date.now() < deadline && !this.lifetime.destroyed) {
      await new Promise(resolve => setTimeout(resolve, 3000));
      try {
        const { state } = await this.api.recoveryResult(review.receipt);
        if (state === 'pending') continue;
        if (state === 'completed') this.outcome.set('Recuperación completada. Inicia sesión y revisa las últimas ventas, la caja y el inventario.');
        else if (state === 'rollback') this.outcome.set('La recuperación falló. Se volvió a la base anterior.');
        else this.outcome.set('No se pudo confirmar la recuperación. Solicita una revisión antes de continuar.');
        this.pending.set(false);
        return;
      } catch { /* El servicio deja de responder durante el reinicio. */ }
    }
    this.outcome.set('No se pudo consultar el resultado. Solicita una revisión antes de continuar.');
    this.pending.set(false);
  }

  async verify(): Promise<void> {
    if (!this.password || this.pending()) return;
    this.pending.set(true);
    this.error.set('');
    try {
      const result = await this.api.authorizeRecovery(this.password);
      this.ticket = result.ticket;
      this.copies.set(result.copies.filter(c => c.available && c.verified));
      const preferred = this.route.snapshot.queryParamMap.get('copia');
      this.copyId = this.copies().find(c => c.copyId === preferred)?.copyId ?? this.copies()[0]?.copyId ?? '';
      this.authorized.set(true);
    } catch (e) {
      this.error.set(e instanceof HttpErrorResponse && e.error?.code === 'authentication.invalid_credentials'
        ? 'La contraseña del Administrador es incorrecta.' : errorText(e));
    } finally {
      this.password = '';
      this.pending.set(false);
    }
  }

  copyLabel(copy: RestorableCopy): string {
    const when = new Intl.DateTimeFormat('es-CO', { dateStyle: 'medium', timeStyle: 'short' }).format(new Date(copy.backupAt));
    const place = copy.destinationType === 'EXTERNO_CIFRADO' ? 'Copia externa cifrada' : 'Disco o USB';
    return `${when} · ${place}`;
  }
}
