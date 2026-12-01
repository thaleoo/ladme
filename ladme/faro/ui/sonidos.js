// Faro · avisos sonoros de la isla (Faro 0.9). Se generan aquí, sin archivos de audio: el timbre
// «Campana» elegido en la propuesta (una campana FM corta). Cada aviso dura menos de dos segundos.
import { ahora } from './comun.js';

const AVISOS = {
  llegada: [[0, 659.25], [0.13, 987.77]],
  termina: [[0, 880], [0.2, 659.25]],
  anuncio: [[0, 523.25], [0.12, 659.25], [0.24, 783.99]],
  bloqueo: [[0, 783.99], [0.16, 587.33], [0.75, 783.99], [0.91, 587.33]],
};

let contexto = null;
function audio() {
  if (!contexto) contexto = new (window.AudioContext || window.webkitAudioContext)();
  if (contexto.state === 'suspended') contexto.resume();
  return contexto;
}

function campana(ctx, salida, f, t) {
  const amp = ctx.createGain();
  const c = ctx.createOscillator();
  const m = ctx.createOscillator();
  const gm = ctx.createGain();
  c.type = 'sine'; c.frequency.value = f;
  m.type = 'sine'; m.frequency.value = f * 3.5;
  gm.gain.setValueAtTime(f * 1.6, t); gm.gain.exponentialRampToValueAtTime(1, t + 1.0);
  m.connect(gm).connect(c.frequency);
  c.connect(amp).connect(salida);
  amp.gain.setValueAtTime(0.0001, t); amp.gain.exponentialRampToValueAtTime(0.55, t + 0.004);
  amp.gain.exponentialRampToValueAtTime(0.0001, t + 1.4);
  for (const o of [c, m]) { o.start(t); o.stop(t + 1.45); }
}

/** Suena un aviso. `volumen` de 1 a 100 (la curva es cuadrática, más cercana a lo que se oye). */
export function sonar(aviso, volumen) {
  const notas = AVISOS[aviso];
  if (!notas || !(volumen > 0)) return;
  try {
    const ctx = audio();
    const salida = ctx.createGain();
    salida.gain.value = Math.pow(Math.min(volumen, 100) / 100, 2) * 0.6;
    salida.connect(ctx.destination);
    const t0 = ctx.currentTime + 0.03;
    for (const [dt, f] of notas) campana(ctx, salida, f, t0 + dt);
  } catch {
    // Sin audio en este equipo: el aviso visual de la isla sigue.
  }
}

// ------------------------------------------------------------------ cuándo suena cada aviso
const CINCO_MIN = 5 * 60_000;
const UN_MIN = 60_000;
const ya = new Set();         // avisos de tiempo que ya sonaron (o que ya habían pasado al abrir Faro)
let antes = null;             // vista anterior
let primera = true;

const leerAnuncio = () => { try { return Number(localStorage.getItem('faro-anuncio-sonado')) || null; } catch { return null; } };
const guardarAnuncio = (id) => { try { localStorage.setItem('faro-anuncio-sonado', String(id)); } catch { /* sin almacenamiento */ } };

/**
 * Revisa la vista (al recibir un paquete y cada segundo) y devuelve el aviso que toca, o nada.
 * Los de tiempo (5 minutos para el fin, 1 minuto para el bloqueo) suenan una vez por momento; si
 * Faro se abre cuando ya pasaron, no suenan.
 */
export function avisoPendiente(v) {
  if (!v) return null;
  const t = ahora();
  const reserva = v.estado === 'reservado' || v.estado === 'por_terminar';
  const pendientes = [];

  if (antes && antes.llegada_pendiente && !v.llegada_pendiente && reserva && antes.desde === v.desde) pendientes.push('llegada');
  if (v.anuncio_id && v.anuncio_id !== leerAnuncio()) {
    guardarAnuncio(v.anuncio_id);
    if (!primera || !antes) pendientes.push('anuncio');
  }
  if (reserva && v.cuenta_hasta) {
    const clave = `termina:${v.cuenta_hasta}`;
    const falta = new Date(v.cuenta_hasta).getTime() - t;
    if (falta <= CINCO_MIN && !ya.has(clave)) {
      ya.add(clave);
      if (!primera && falta > 0) pendientes.push('termina');
    }
  }
  if (v.bloqueo_en) {
    const clave = `bloqueo:${v.bloqueo_en}`;
    const falta = new Date(v.bloqueo_en).getTime() - t;
    if (falta <= UN_MIN && !ya.has(clave)) {
      ya.add(clave);
      if (!primera && falta > 0) pendientes.push('bloqueo');
    }
  }
  antes = v;
  primera = false;
  // Si coinciden, el más importante.
  return ['bloqueo', 'anuncio', 'termina', 'llegada'].find((a) => pendientes.includes(a)) ?? null;
}
