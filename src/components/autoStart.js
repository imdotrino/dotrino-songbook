// Arrancar el desplazamiento solo: escucha el micrófono mientras está activo y avisa cuando oye
// varios acordes de la canción (`lib/listen.js`). El sonido se analiza aquí y no sale del aparato.
import { ref, watch, onBeforeUnmount } from 'vue'
import { spectrum, chroma, createChordListener } from '../lib/listen.js'
import { MIN_RMS } from '../lib/tuner.js'

const SIZE = 8192

/**
 * @param {{ active: import('vue').Ref<boolean>, chords: import('vue').Ref<string[]>, onStart: () => void }} o
 */
export function useAutoStart ({ active, chords, onStart }) {
  /** @type {import('vue').Ref<'off' | 'listening' | 'denied' | 'failed'>} */
  const status = ref('off')
  /** El acorde de la canción que se está oyendo. */
  const heard = ref(/** @type {string | null} */ (null))

  /** @type {MediaStream | null} */
  let stream = null
  /** @type {AudioContext | null} */
  let ctx = null
  /** @type {ReturnType<typeof setInterval> | undefined} */
  let timer
  let listener = createChordListener([])
  let generation = 0

  async function open () {
    const mine = ++generation
    try {
      stream = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: false, noiseSuppression: false, autoGainControl: false } })
    } catch (e) {
      console.error('[songbook] auto start microphone:', e)
      status.value = e instanceof DOMException && (e.name === 'NotAllowedError' || e.name === 'SecurityError') ? 'denied' : 'failed'
      return
    }
    if (mine !== generation) { stream.getTracks().forEach((t) => t.stop()); stream = null; return }
    ctx = new AudioContext()
    // Sin un gesto del usuario el navegador puede dejarlo en pausa: el primer toque lo reanuda.
    ctx.resume().catch((e) => console.warn('[songbook] auto start resume:', e))
    if (ctx.state === 'suspended') addEventListener('pointerdown', () => ctx?.resume(), { once: true })
    const analyser = ctx.createAnalyser()
    analyser.fftSize = SIZE
    ctx.createMediaStreamSource(stream).connect(analyser)
    const buf = new Float32Array(SIZE)
    listener = createChordListener(chords.value)
    status.value = 'listening'
    timer = setInterval(() => {
      if (!ctx) return
      analyser.getFloatTimeDomainData(buf)
      let sum = 0
      for (let i = 0; i < SIZE; i++) sum += buf[i] * buf[i]
      const loud = Math.sqrt(sum / SIZE) >= MIN_RMS
      const r = listener.push(loud ? chroma(spectrum(buf), ctx.sampleRate, SIZE) : null, performance.now())
      heard.value = r.heard
      if (r.start) { close(); onStart() }
    }, 150)
  }

  function close () {
    generation++
    clearInterval(timer)
    timer = undefined
    stream?.getTracks().forEach((t) => t.stop())
    stream = null
    ctx?.close().catch((e) => console.warn('[songbook] auto start audio close:', e))
    ctx = null
    heard.value = null
    if (status.value === 'listening') status.value = 'off'
  }

  watch(active, (on) => { if (on) open(); else { close(); status.value = 'off' } }, { immediate: true })
  // Si se transpone mientras escucha, se escucha con los acordes nuevos.
  watch(chords, (c) => { listener = createChordListener(c) })
  onBeforeUnmount(close)

  return { status, heard }
}
