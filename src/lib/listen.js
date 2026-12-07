// Reconocer por el micrófono que se están tocando acordes de la canción, para arrancar el
// desplazamiento solo. Funciones puras: el micrófono lo abre quien llama (y las nativas dan lo
// mismo con los vectores de `scripts/native-vectors.mjs`). El sonido no sale del aparato.
//
// Cómo: el espectro (FFT con ventana de Hann) se pliega a las 12 notas (croma), y se compara con
// la plantilla de cada acorde (sus notas). Un acorde «suena» si es de la canción, se parece lo
// bastante y ningún otro acorde mayor o menor se parece claramente más. Arranca cuando se oyen
// varios acordes distintos de la canción en poco tiempo.
import { parseChord, chordNotes } from './chords.js'

/** Lo que se mira del espectro, en Hz. */
export const CHROMA_BAND = { low: 80, high: 2000 }

/**
 * FFT radix-2 en el sitio (n potencia de 2).
 * @param {Float64Array} re @param {Float64Array} im
 */
export function fft (re, im) {
  const n = re.length
  for (let i = 1, j = 0; i < n; i++) {
    let bit = n >> 1
    for (; j & bit; bit >>= 1) j ^= bit
    j ^= bit
    if (i < j) {
      ;[re[i], re[j]] = [re[j], re[i]]
      ;[im[i], im[j]] = [im[j], im[i]]
    }
  }
  for (let len = 2; len <= n; len <<= 1) {
    const ang = (-2 * Math.PI) / len
    for (let i = 0; i < n; i += len) {
      for (let k = 0; k < len / 2; k++) {
        const wr = Math.cos(ang * k)
        const wi = Math.sin(ang * k)
        const a = i + k
        const b = a + len / 2
        const xr = re[b] * wr - im[b] * wi
        const xi = re[b] * wi + im[b] * wr
        re[b] = re[a] - xr; im[b] = im[a] - xi
        re[a] += xr; im[a] += xi
      }
    }
  }
}

/**
 * Las magnitudes del espectro de un trozo (longitud potencia de 2), con ventana de Hann.
 * @param {ArrayLike<number>} buf
 * @returns {Float64Array}  n/2 magnitudes
 */
export function spectrum (buf) {
  const n = buf.length
  const re = new Float64Array(n)
  const im = new Float64Array(n)
  for (let i = 0; i < n; i++) re[i] = buf[i] * (0.5 - 0.5 * Math.cos((2 * Math.PI * i) / (n - 1)))
  fft(re, im)
  const out = new Float64Array(n / 2)
  for (let k = 0; k < n / 2; k++) out[k] = Math.hypot(re[k], im[k])
  return out
}

/**
 * El croma: la energía de cada una de las 12 notas (0 = Do), normalizada (longitud 1). Cada
 * pico cuenta para la nota más cercana. Ceros si no hay nada.
 * @param {ArrayLike<number>} mags  magnitudes de 0 a sampleRate/2 (n/2 valores)
 * @param {number} sampleRate @param {number} n  tamaño de la FFT
 */
export function chroma (mags, sampleRate, n) {
  const out = new Array(12).fill(0)
  const lo = Math.max(1, Math.ceil((CHROMA_BAND.low * n) / sampleRate))
  const hi = Math.min(mags.length - 1, Math.floor((CHROMA_BAND.high * n) / sampleRate))
  // Solo los picos (un bin mayor que sus vecinos y que el 5 % del más alto): el resto es ruido
  // o la falda de un pico, y repartiría energía entre notas vecinas.
  let top = 0
  for (let k = lo; k <= hi; k++) top = Math.max(top, mags[k])
  for (let k = lo; k <= hi; k++) {
    const m = mags[k]
    if (m < 0.05 * top || m < mags[k - 1] || m < mags[k + 1]) continue
    const f = (k * sampleRate) / n
    const pc = ((Math.round(69 + 12 * Math.log2(f / 440)) % 12) + 12) % 12
    out[pc] += m
  }
  const len = Math.hypot(...out)
  return len > 0 ? out.map((v) => v / len) : out
}

/**
 * Cuánto aporta cada nota a cada clase de nota con sus armónicos: el 2.º y el 4.º caen en la
 * misma nota, el 3.º y el 6.º una quinta arriba, el 5.º una tercera mayor arriba. Pesos que bajan
 * como 0,6^(armónico-1), como una cuerda pulsada.
 */
const HARMONICS = [[0, 1], [0, 0.6], [7, 0.36], [0, 0.216], [4, 0.13], [7, 0.078]]

/**
 * La plantilla de un acorde: sus notas con sus armónicos, el bajo algo más; normalizada. null si
 * no es acorde.
 * @param {string} name
 * @returns {number[] | null}
 */
export function chordTemplate (name) {
  const c = parseChord(name)
  if (!c) return null
  const { core, bass } = chordNotes(c)
  const t = new Array(12).fill(0)
  /** @param {number} pc @param {number} w */
  const add = (pc, w) => { for (const [d, h] of HARMONICS) t[(pc + d) % 12] += w * h }
  for (const pc of core) add(pc, 1)
  add(bass, 0.5)
  const len = Math.hypot(...t)
  return t.map((v) => v / len)
}

/** @param {number[]} a @param {number[]} b */
const dot = (a, b) => a.reduce((s, v, i) => s + v * b[i], 0)

/** Los 24 acordes mayores y menores: con ellos se mira si otro acorde se parece más. */
const TRIADS = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'].flatMap((r) => [r, r + 'm'])
const TRIAD_TEMPLATES = TRIADS.map((n) => /** @type {number[]} */ (chordTemplate(n)))

/** Lo que pide el arranque solo. */
export const LISTEN = {
  /** Parecido mínimo (coseno) con la plantilla. */
  score: 0.75,
  /** Cuánto puede ganarle otro acorde mayor o menor que no es de la canción. */
  margin: 0.03,
  /** Lecturas de un acorde para darlo por oído. */
  hits: 3,
  /** Acordes distintos de la canción que hay que oír (o todos, si tiene menos). */
  distinct: 2,
  /** La ventana en la que se cuentan, en ms. */
  windowMs: 8000,
}

/**
 * Escucha acordes de la canción. `push` recibe el croma de cada lectura (o null si no hay sonido)
 * y dice qué acorde de la canción suena y si ya hay que arrancar.
 * @param {string[]} songChords  los acordes de la canción, ya transpuestos como se ven
 * @returns {{ push (c: number[] | null, t: number): { heard: string | null, start: boolean } }}
 */
export function createChordListener (songChords) {
  const song = [...new Set(songChords)].map((name) => ({ name, t: chordTemplate(name) })).filter((x) => x.t)
  const need = Math.min(LISTEN.distinct, song.length)
  /** @type {Array<{ name: string, t: number }>} */
  let hits = []
  return {
    push (c, t) {
      hits = hits.filter((h) => t - h.t <= LISTEN.windowMs)
      if (!c || !song.length || c.every((v) => v === 0)) return { heard: null, start: false }
      let best = null
      let bestScore = -1
      for (const s of song) {
        const sc = dot(c, /** @type {number[]} */ (s.t))
        if (sc > bestScore) { bestScore = sc; best = s.name }
      }
      let other = -1
      for (const tt of TRIAD_TEMPLATES) other = Math.max(other, dot(c, tt))
      if (!best || bestScore < LISTEN.score || other - bestScore > LISTEN.margin) return { heard: null, start: false }
      hits.push({ name: best, t })
      const counts = new Map()
      for (const h of hits) counts.set(h.name, (counts.get(h.name) || 0) + 1)
      const heardEnough = [...counts.values()].filter((v) => v >= LISTEN.hits).length
      return { heard: best, start: need > 0 && heardEnough >= need }
    },
  }
}
