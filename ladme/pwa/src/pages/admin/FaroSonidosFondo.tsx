import { useCallback, useEffect, useState } from 'react'
import { guardarPolitica, guardarPoliticaTexto, listarPoliticas, politicaTexto, sonidosFaro } from '../../lib/api'
import { probarCampana } from '../../lib/campana'
import { useToast } from '../../components/Toast'

type Ajustes = { volumen: number; fondo: number; qr: boolean; cuentas: string }

const ESTILOS: Array<[number, string]> = [[1, 'Matriz'], [2, 'Anillo'], [3, 'Cifra'], [4, 'Claro'], [0, 'No cambiar el fondo']]

/**
 * Avisos sonoros de la isla y fondo con el número del puesto (Faro 0.9). La administración cambia las
 * políticas; el personal enciende de nuevo los equipos que se silenciaron uno por uno.
 */
export default function FaroSonidosFondo({ admin, silenciados, alCambiar }: { admin: boolean; silenciados: string[]; alCambiar: () => void }) {
  const toast = useToast()
  const [original, setOriginal] = useState<Ajustes | null>(null)
  const [ajustes, setAjustes] = useState<Ajustes | null>(null)
  const [guardando, setGuardando] = useState(false)

  const cargar = useCallback(async () => {
    try {
      const [lista, cuentas] = await Promise.all([listarPoliticas(), politicaTexto('faro_fondo_cuentas')])
      const valor = (clave: string, defecto: number) => lista.find((p) => p.clave === clave)?.valor ?? defecto
      const a = { volumen: valor('faro_sonidos_volumen', 100), fondo: valor('faro_fondo', 1), qr: valor('faro_fondo_qr', 1) === 1, cuentas: cuentas ?? 'estudiantes' }
      setOriginal(a)
      setAjustes(a)
    } catch (e) {
      toast.mostrar(e instanceof Error ? e.message : 'No se pudieron cargar los ajustes de Faro.', 'warn')
    }
  }, [toast])

  useEffect(() => {
    void cargar()
  }, [cargar])

  if (!ajustes || !original) return null
  const poner = (cambio: Partial<Ajustes>) => setAjustes({ ...ajustes, ...cambio })
  const cuentasLimpias = ajustes.cuentas.split(',').map((c) => c.trim()).filter(Boolean).join(', ')
  const cambiado = JSON.stringify({ ...ajustes, cuentas: cuentasLimpias }) !== JSON.stringify(original)

  async function guardar() {
    if (!ajustes || !original) return
    if (ajustes.fondo > 0 && !cuentasLimpias) return toast.mostrar('Escriba al menos una cuenta donde poner el fondo.', 'warn')
    setGuardando(true)
    try {
      if (ajustes.volumen !== original.volumen) await guardarPolitica('faro_sonidos_volumen', ajustes.volumen)
      if (ajustes.fondo !== original.fondo) await guardarPolitica('faro_fondo', ajustes.fondo)
      if (ajustes.qr !== original.qr) await guardarPolitica('faro_fondo_qr', ajustes.qr ? 1 : 0)
      if (cuentasLimpias !== original.cuentas) await guardarPoliticaTexto('faro_fondo_cuentas', cuentasLimpias)
      toast.mostrar('Ajustes de Faro guardados. Los equipos los reciben en el próximo latido.')
      await cargar()
    } catch (e) {
      toast.mostrar(e instanceof Error ? e.message : 'No se pudieron guardar los ajustes.', 'danger')
    } finally {
      setGuardando(false)
    }
  }

  async function encenderTodos() {
    try {
      await sonidosFaro(null, true)
      toast.mostrar('Sonidos encendidos en todos los equipos.')
      alCambiar()
    } catch (e) {
      toast.mostrar(e instanceof Error ? e.message : 'No se pudieron encender los sonidos.', 'danger')
    }
  }

  return (
    <details className="card tight plegable">
      <summary>
        <strong>Sonidos y fondo</strong>{' '}
        <span className="tiny muted">
          {ajustes.volumen > 0 ? `sonidos al ${original.volumen} %` : 'sala sin sonido'} · fondo {ESTILOS.find(([v]) => v === original.fondo)?.[1].toLowerCase() ?? '—'}
        </span>
      </summary>
      <div className="stack" style={{ marginTop: 'var(--s3)' }}>
        <div className="field">
          <label className="field__label" htmlFor="faro-volumen">Volumen de los avisos</label>
          <div className="row tight" style={{ flexWrap: 'wrap', alignItems: 'center' }}>
            <input id="faro-volumen" type="range" min={0} max={100} step={5} value={ajustes.volumen} disabled={!admin}
                   onChange={(e) => poner({ volumen: Number(e.target.value) })} style={{ flex: '1 1 180px' }} />
            <span className="num small" style={{ minWidth: '4ch' }}>{ajustes.volumen} %</span>
            <button type="button" className="btn ghost sm" disabled={ajustes.volumen === 0} onClick={() => probarCampana(ajustes.volumen)}>
              Probar
            </button>
          </div>
          <p className="help">
            Suenan al confirmar la llegada, 5 minutos antes del fin, con un anuncio y 1 minuto antes de bloquear la pantalla. En clase no suenan; en
            pantalla completa o con «No molestar» solo suena el del bloqueo. Quien tiene la reserva puede silenciar su equipo desde la isla. En 0 % la
            sala queda en silencio.
          </p>
          {silenciados.length > 0 && (
            <div className="row tight" style={{ flexWrap: 'wrap', alignItems: 'center' }}>
              <span className="small muted">Sin sonido en {silenciados.join(', ')}.</span>
              <button type="button" className="btn ghost sm" onClick={() => void encenderTodos()}>Encender en todos</button>
            </div>
          )}
        </div>

        <div className="field">
          <label className="field__label" htmlFor="faro-fondo">Fondo de escritorio</label>
          <select id="faro-fondo" value={ajustes.fondo} disabled={!admin} onChange={(e) => poner({ fondo: Number(e.target.value) })}>
            {ESTILOS.map(([v, t]) => <option key={v} value={v}>{t}</option>)}
          </select>
          <p className="help">Con el número del equipo. Faro lo pone al iniciar sesión, así que si alguien lo cambia vuelve en la próxima sesión.</p>
        </div>
        {ajustes.fondo > 0 && (
          <>
            <label className="row tight small" htmlFor="faro-fondo-qr" style={{ alignItems: 'center' }}>
              <input id="faro-fondo-qr" type="checkbox" checked={ajustes.qr} disabled={!admin} onChange={(e) => poner({ qr: e.target.checked })} />
              Con un QR a la ficha del equipo (reservar o reportar una falla)
            </label>
            <div className="field">
              <label className="field__label" htmlFor="faro-fondo-cuentas">Cuentas donde se pone</label>
              <input id="faro-fondo-cuentas" type="text" value={ajustes.cuentas} disabled={!admin} autoComplete="off" spellCheck={false}
                     onChange={(e) => poner({ cuentas: e.target.value })} placeholder="estudiantes" />
              <p className="help">Nombres de cuenta del sistema, separados por comas. Las demás cuentas conservan su fondo.</p>
            </div>
          </>
        )}

        {admin ? (
          <div className="row tight">
            <button type="button" className="btn sm" disabled={!cambiado || guardando} onClick={() => void guardar()}>
              {guardando ? 'Guardando…' : 'Guardar'}
            </button>
            {cambiado && (
              <button type="button" className="btn ghost sm" disabled={guardando} onClick={() => setAjustes(original)}>Deshacer</button>
            )}
          </div>
        ) : (
          <p className="small muted" style={{ margin: 0 }}>Solo la administración cambia estos ajustes. Cada equipo se silencia en su detalle.</p>
        )}
      </div>
    </details>
  )
}
