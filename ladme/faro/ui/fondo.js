// Faro · fondo de escritorio con el número del puesto (Faro 0.9). Se dibuja aquí, a la resolución de la
// pantalla, con los mismos estilos de la propuesta; Faro lo guarda y lo pone de fondo (fondo.rs).
import { invocar } from './comun.js';

// Todo se dibuja en un espacio de 768 de alto (el ancho sigue la proporción de la pantalla) y se escala.
const ALTO = 768;
const BARRA = 48; // barra de tareas: nada importante debajo de esta línea
const FUENTE = 'Onest, "Segoe UI", system-ui, sans-serif';

function partes(codigo) {
  const limpio = String(codigo || '').trim().toUpperCase();
  const m = limpio.match(/^(.*?)[-\s]?(\d+)$/);
  return m ? { prefijo: m[1] || limpio, numero: m[2], completo: limpio } : { prefijo: '', numero: limpio, completo: limpio };
}

function texto(ctx, t, x, y, fuente, color, alinear = 'right', espacio = 0) {
  ctx.font = fuente;
  ctx.fillStyle = color;
  ctx.textAlign = alinear;
  ctx.textBaseline = 'alphabetic';
  if ('letterSpacing' in ctx) ctx.letterSpacing = `${espacio}px`;
  ctx.fillText(t, x, y);
  if ('letterSpacing' in ctx) ctx.letterSpacing = '0px';
}

function redondeado(ctx, x, y, w, h, r) {
  ctx.beginPath();
  ctx.moveTo(x + r, y);
  ctx.arcTo(x + w, y, x + w, y + h, r);
  ctx.arcTo(x + w, y + h, x, y + h, r);
  ctx.arcTo(x, y + h, x, y, r);
  ctx.arcTo(x, y, x + w, y, r);
  ctx.closePath();
}

function mancha(ctx, W, x, y, r, color, alfa) {
  const g = ctx.createRadialGradient(x, y, 0, x, y, r);
  g.addColorStop(0, color);
  g.addColorStop(1, 'rgba(0,0,0,0)');
  ctx.globalAlpha = alfa;
  ctx.fillStyle = g;
  ctx.fillRect(0, 0, W, ALTO);
  ctx.globalAlpha = 1;
}

// Pie: identidad y para qué sirve el QR, a la derecha (los íconos del escritorio van a la izquierda).
function pie(ctx, W, p, qr, claro) {
  const derecha = W - 64;
  const base = ALTO - BARRA - 34;
  let x = derecha;
  if (qr) {
    const lado = 92;
    ctx.fillStyle = '#ffffff';
    redondeado(ctx, derecha - lado - 10, base - lado - 4, lado + 20, lado + 20, 12);
    ctx.fill();
    ctx.imageSmoothingEnabled = false;
    ctx.drawImage(qr, derecha - lado, base - lado + 6, lado, lado);
    ctx.imageSmoothingEnabled = true;
    x = derecha - lado - 34;
  }
  texto(ctx, 'LADME · Laboratorio de Datos y Modelamiento Estadístico', x, base - 26, `500 15px ${FUENTE}`, claro ? '#1b1a24' : '#eeedf3');
  texto(ctx, qr ? 'Escanee para reservar este equipo o reportar una falla' : 'Reserve en ladme.pages.dev', x, base - 4,
    `400 14px ${FUENTE}`, claro ? '#6b6880' : '#8d8a9e');
}

const ESTILOS = {
  matriz(ctx, W, p, qr, escala) {
    ctx.fillStyle = '#09090d';
    ctx.fillRect(0, 0, W, ALTO);
    // Máscara del número en otro lienzo, a la misma escala; donde hay número, el punto crece y toma color.
    const m = document.createElement('canvas');
    m.width = ctx.canvas.width; m.height = ctx.canvas.height;
    const mc = m.getContext('2d', { willReadFrequently: true });
    mc.setTransform(escala, 0, 0, escala, 0, 0);
    mc.fillStyle = '#fff';
    mc.textAlign = 'right';
    mc.textBaseline = 'alphabetic';
    mc.font = `800 ${p.numero.length > 2 ? 330 : 440}px ${FUENTE}`;
    if ('letterSpacing' in mc) mc.letterSpacing = '-10px';
    mc.fillText(p.numero, W - 70, 520);
    const datos = mc.getImageData(0, 0, m.width, m.height).data;
    const paso = 13;
    for (let y = paso; y < ALTO - BARRA; y += paso) {
      for (let x = paso; x < W; x += paso) {
        const px = Math.min(m.width - 1, Math.round(x * escala));
        const py = Math.min(m.height - 1, Math.round(y * escala));
        if (datos[(py * m.width + px) * 4 + 3] > 120) {
          const t = (x - (W - 666)) / 640;
          ctx.fillStyle = `rgb(${Math.round(124 - 28 * t)}, ${Math.round(108 + 57 * t)}, ${Math.round(240 + 10 * t)})`;
          ctx.beginPath(); ctx.arc(x, y, 3.6, 0, Math.PI * 2); ctx.fill();
        } else {
          ctx.fillStyle = 'rgba(255,255,255,0.07)';
          ctx.beginPath(); ctx.arc(x, y, 1.5, 0, Math.PI * 2); ctx.fill();
        }
      }
    }
    texto(ctx, p.completo, W - 72, 150, `600 20px ${FUENTE}`, '#b3a6ff', 'right', 4);
    pie(ctx, W, p, qr, false);
  },
  anillo(ctx, W, p, qr) {
    ctx.fillStyle = '#07060c';
    ctx.fillRect(0, 0, W, ALTO);
    mancha(ctx, W, -80, -120, 760, '#6d28d9', 0.55);
    mancha(ctx, W, W - 386, 900, 720, '#1d4ed8', 0.38);
    mancha(ctx, W, W + 34, 120, 420, '#34d399', 0.08);
    const cx = W - 406, cy = 300, r = 190;
    ctx.lineCap = 'round';
    ctx.lineWidth = 14;
    ctx.strokeStyle = 'rgba(255,255,255,0.08)';
    ctx.beginPath(); ctx.arc(cx, cy, r, 0, Math.PI * 2); ctx.stroke();
    const g = ctx.createLinearGradient(cx - r, cy - r, cx + r, cy + r);
    g.addColorStop(0, '#b3a6ff'); g.addColorStop(1, '#60a5fa');
    ctx.strokeStyle = g;
    ctx.beginPath(); ctx.arc(cx, cy, r, -Math.PI / 2, Math.PI * 1.15); ctx.stroke();
    texto(ctx, p.prefijo, cx, cy - 78, `600 20px ${FUENTE}`, '#b3a6ff', 'center', 5);
    texto(ctx, p.numero, cx, cy + 70, `700 ${p.numero.length > 2 ? 150 : 190}px ${FUENTE}`, '#ffffff', 'center', -6);
    pie(ctx, W, p, qr, false);
  },
  cifra(ctx, W, p, qr) {
    ctx.fillStyle = '#0b0b0f';
    ctx.fillRect(0, 0, W, ALTO);
    mancha(ctx, W, W - 116, 260, 700, '#7c6cf0', 0.16);
    texto(ctx, 'PUESTO', W - 72, 150, `600 22px ${FUENTE}`, '#b3a6ff', 'right', 8);
    const g = ctx.createLinearGradient(0, 160, 0, 520);
    g.addColorStop(0, '#ffffff'); g.addColorStop(1, '#bdb6e6');
    texto(ctx, p.numero, W - 56, 500, `800 ${p.numero.length > 2 ? 300 : 400}px ${FUENTE}`, g, 'right', -18);
    texto(ctx, p.completo, W - 72, 548, `500 20px ${FUENTE}`, '#8d8a9e', 'right', 2);
    pie(ctx, W, p, qr, false);
  },
  claro(ctx, W, p, qr) {
    ctx.fillStyle = '#f2f1f7';
    ctx.fillRect(0, 0, W, ALTO);
    mancha(ctx, W, W - 166, 120, 620, '#b3a6ff', 0.35);
    texto(ctx, 'PUESTO', W - 72, 150, `600 22px ${FUENTE}`, '#5b4fd0', 'right', 8);
    texto(ctx, p.numero, W - 56, 500, `800 ${p.numero.length > 2 ? 300 : 400}px ${FUENTE}`, '#7c6cf0', 'right', -18);
    texto(ctx, p.completo, W - 72, 548, `500 20px ${FUENTE}`, '#6b6880', 'right', 2);
    pie(ctx, W, p, qr, true);
  },
};

/** El QR de la ficha del equipo (lo arma Faro con la dirección de la app) como imagen. */
async function imagenQr(codigo) {
  const svg = await invocar('qr', { ruta: `/equipo/${encodeURIComponent(codigo)}` });
  if (!svg) return null;
  const url = URL.createObjectURL(new Blob([svg], { type: 'image/svg+xml' }));
  try {
    const img = new Image();
    img.src = url;
    await img.decode();
    return img;
  } finally {
    URL.revokeObjectURL(url);
  }
}

/** Dibuja el fondo a la resolución de la pantalla principal y devuelve el PNG en base64. */
export async function dibujarFondo(fondo, codigo, ancho = screen.width * devicePixelRatio, alto = screen.height * devicePixelRatio) {
  const estilo = ESTILOS[fondo.estilo] ?? ESTILOS.matriz;
  await Promise.all(['800 100px Onest', '700 100px Onest', '600 20px Onest', '500 15px Onest'].map((f) => document.fonts.load(f).catch(() => null)));
  const qr = fondo.qr ? await imagenQr(codigo).catch(() => null) : null;
  const lienzo = document.createElement('canvas');
  lienzo.width = Math.round(ancho);
  lienzo.height = Math.round(alto);
  const escala = lienzo.height / ALTO;
  const ctx = lienzo.getContext('2d');
  ctx.setTransform(escala, 0, 0, escala, 0, 0);
  estilo(ctx, lienzo.width / escala, partes(codigo), qr, escala);
  return lienzo.toDataURL('image/png');
}

let puesto = '';

/**
 * Pone el fondo si esta cuenta es una de las elegidas y aún no se puso en esta sesión (o cambió el estilo,
 * el equipo o la pantalla). Al abrir la sesión, la isla arranca de nuevo y lo vuelve a poner.
 */
export async function revisarFondo(v) {
  const f = v?.fondo;
  if (!f || !v.equipo) return;
  // Al arrancar, la ventana aún oculta puede no saber el tamaño de la pantalla: se espera a la próxima revisión.
  if (screen.width < 320 || screen.height < 240) return;
  const clave = JSON.stringify([f.estilo, f.qr, v.equipo, screen.width, screen.height, devicePixelRatio]);
  if (clave === puesto) return;
  puesto = clave; // un intento por sesión y por cambio: si falla, queda en el registro de Faro
  const cuenta = await invocar('fondo_cuenta').catch(() => null);
  if (!cuenta || !(f.cuentas ?? []).includes(cuenta)) return;
  try {
    await invocar('fondo_aplicar', { png: await dibujarFondo(f, v.equipo) });
  } catch {
    // fondo.rs ya anotó el motivo en el registro (p. ej. una directiva de grupo fija el fondo).
  }
}
