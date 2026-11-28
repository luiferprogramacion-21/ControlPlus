import { Component } from '@angular/core';
import { RouterOutlet } from '@angular/router';
import { ToastHost } from './core/toast';
import { UpdateNoticeHost } from './core/update-notice';

@Component({
  imports: [RouterOutlet, ToastHost, UpdateNoticeHost],
  selector: 'app-root',
  styleUrl: './app.scss',
  templateUrl: './app.html',
})
export class App {}
