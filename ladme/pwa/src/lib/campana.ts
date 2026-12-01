/**
 * El timbre «Campana» de los avisos de Faro 0.9, el mismo que genera la isla (faro/ui/sonidos.js), para
 * probar el volumen desde el panel. Una campana FM corta, sin archivos de audio.
 */
const NOTAS: Array<[number, number]> = [[0, 880], [0.2, 659.25]]

let contexto: AudioContext | null = null

export function probarCampana(volumen: number): void {
  if (!(volumen > 0)) return
  const Ctx = window.AudioContext ?? (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext
  if (!Ctx) return
  contexto ??= new Ctx()
  const ctx = contexto
  if (ctx.state === 'suspended') void ctx.resume()
  const salida = ctx.createGain()
  salida.gain.value = Math.pow(Math.min(volumen, 100) / 100, 2) * 0.6
  salida.connect(ctx.destination)
  const t0 = ctx.currentTime + 0.03
  for (const [dt, f] of NOTAS) {
    const t = t0 + dt
    const amp = ctx.createGain()
    const c = ctx.createOscillator()
    const m = ctx.createOscillator()
    const gm = ctx.createGain()
    c.frequency.value = f
    m.frequency.value = f * 3.5
    gm.gain.setValueAtTime(f * 1.6, t)
    gm.gain.exponentialRampToValueAtTime(1, t + 1.0)
    m.connect(gm).connect(c.frequency)
    c.connect(amp).connect(salida)
    amp.gain.setValueAtTime(0.0001, t)
    amp.gain.exponentialRampToValueAtTime(0.55, t + 0.004)
    amp.gain.exponentialRampToValueAtTime(0.0001, t + 1.4)
    for (const o of [c, m]) {
      o.start(t)
      o.stop(t + 1.45)
    }
  }
}
