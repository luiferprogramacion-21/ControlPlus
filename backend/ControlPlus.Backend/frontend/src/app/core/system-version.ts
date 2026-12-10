import { version } from '../../../package.json';

/** Número de la entrega que cargó esta pantalla, también usado por la API y el instalador. */
export const SYSTEM_VERSION = version.split('.').map(part => part.padStart(2, '0')).join('.');
