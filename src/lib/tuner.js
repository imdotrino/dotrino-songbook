// El núcleo del afinador: de un trozo de sonido a una frecuencia, y de la frecuencia a la nota y
// la cuerda. Funciones puras: el micrófono lo abre quien llama (`Tuner.vue`, y las nativas, que
// dan lo mismo con los vectores de `scripts/native-vectors.mjs`). El sonido se analiza en el
// aparato y no sale de él.
//
// La frecuencia sale del método de McLeod (NSDF): la autocorrelación normalizada del trozo, y de
// sus máximos el primero que llega al 90 % del más alto. Así no confunde la nota con su octava
// (el error típico de una autocorrelación sola) aunque los armónicos pesen más que la
// fundamental, que es lo normal en una cuerda.

export const NOTE_NAMES = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B']

/** Lo más grave y lo más agudo que se busca: de un Mi grave de guitarra bajado a un La 5. */
export const MIN_HZ = 60
export const MAX_HZ = 1000
/** Por debajo de este volumen (RMS) es silencio. */
export const MIN_RMS = 0.01
/** Por debajo de esta claridad (0-1) no es una nota. */
export const MIN_CLARITY = 0.75

/**
 * La frecuencia fundamental de un trozo de sonido.
 * @param {ArrayLike<number>} buf  muestras entre -1 y 1
 * @param {number} sampleRate
 * @returns {{ freq: number, clarity: number } | null}  null si es silencio o no hay nota clara
 */
export function detectPitch (buf, sampleRate) {
  const n = buf.length
  let sum = 0
  for (let i = 0; i < n; i++) sum += buf[i] * buf[i]
  if (Math.sqrt(sum / n) < MIN_RMS) return null

  const minLag = Math.floor(sampleRate / MAX_HZ)
  const maxLag = Math.min(Math.ceil(sampleRate / MIN_HZ), n - 1)
  const nsdf = new Float64Array(maxLag + 2)
  for (let tau = 0; tau <= maxLag + 1 && tau < n; tau++) {
    let acf = 0
    let m = 0
    for (let i = 0; i + tau < n; i++) {
      const a = buf[i]
      const b = buf[i + tau]
      acf += a * b
      m += a * a + b * b
    }
    nsdf[tau] = m > 0 ? (2 * acf) / m : 0
  }

  // Un máximo por cada tramo positivo, desde el primer cruce por cero.
  /** @type {number[]} */
  const peaks = []
  let tau = 1
  while (tau <= maxLag && nsdf[tau] > 0) tau++
  while (tau <= maxLag) {
    while (tau <= maxLag && nsdf[tau] <= 0) tau++
    let best = -1
    while (tau <= maxLag && nsdf[tau] > 0) {
      if (best < 0 || nsdf[tau] > nsdf[best]) best = tau
      tau++
    }
    if (best >= minLag) peaks.push(best)
  }
  if (!peaks.length) return null

  let highest = 0
  for (const p of peaks) highest = Math.max(highest, nsdf[p])
  const pick = peaks.find((p) => nsdf[p] >= 0.9 * highest)
  if (pick === undefined || highest < MIN_CLARITY) return null

  // Afinar el máximo entre muestras con una parábola por los tres puntos.
  const y0 = nsdf[pick - 1]
  const y1 = nsdf[pick]
  const y2 = nsdf[pick + 1]
  const den = y0 - 2 * y1 + y2
  const shift = den !== 0 ? (0.5 * (y0 - y2)) / den : 0
  return { freq: sampleRate / (pick + shift), clarity: y1 }
}

/** @param {number} midi */
export const midiToFreq = (midi) => 440 * Math.pow(2, (midi - 69) / 12)

/** Distancia en centésimas de semitono de `freq` a `ref` (positiva = más agudo). @param {number} freq @param {number} ref */
export const centsBetween = (freq, ref) => 1200 * Math.log2(freq / ref)

/** «E2», «C#4». @param {number} midi */
export const noteName = (midi) => NOTE_NAMES[((midi % 12) + 12) % 12] + (Math.floor(midi / 12) - 1)

/**
 * La nota más cercana a una frecuencia.
 * @param {number} freq
 * @returns {{ midi: number, name: string, cents: number }}
 */
export function noteOf (freq) {
  const exact = 69 + 12 * Math.log2(freq / 440)
  const midi = Math.round(exact)
  return { midi, name: noteName(midi), cents: (exact - midi) * 100 }
}

/**
 * La cuerda más cercana a una frecuencia y cuánto le falta.
 * @param {number} freq
 * @param {number[]} tuning  MIDI de cada cuerda (el orden de `INSTRUMENTS[].tuning`)
 * @returns {{ index: number, cents: number }}
 */
export function nearestString (freq, tuning) {
  let index = 0
  let cents = Infinity
  tuning.forEach((midi, i) => {
    const c = centsBetween(freq, midiToFreq(midi))
    if (Math.abs(c) < Math.abs(cents)) { index = i; cents = c }
  })
  return { index, cents }
}

/** A cuántas centésimas se da una cuerda por afinada. */
export const IN_TUNE_CENTS = 5

/** 'in' afinada, 'up' hay que subirla, 'down' bajarla. @param {number} cents */
export const tuneDirection = (cents) => (Math.abs(cents) <= IN_TUNE_CENTS ? 'in' : cents < 0 ? 'up' : 'down')

/**
 * Un tono de prueba: la suma de armónicos de `freq`, con la amplitud de cada uno. Lo usan las
 * pruebas y los vectores de las nativas (que generan la misma señal y comparan).
 * @param {number} freq @param {number} sampleRate @param {number} n @param {number[]} harmonics
 */
export function synth (freq, sampleRate, n, harmonics) {
  const out = new Float64Array(n)
  for (let i = 0; i < n; i++) {
    let v = 0
    harmonics.forEach((a, k) => { v += a * Math.sin((2 * Math.PI * freq * (k + 1) * i) / sampleRate) })
    out[i] = 0.3 * v
  }
  return out
}

// —— Contra el ruido ——
// Dos lecturas: la CROMÁTICA (cualquier nota, rápida, poco filtrada: para ver qué suena aunque
// esté muy lejos) y la de la CUERDA (filtrada: solo notas cerca de una cuerda, claras y que se
// repiten, y una aguja suavizada). Antes, el sonido pasa por un filtro de banda que quita el
// zumbido grave y el siseo agudo.

/** La banda que se deja pasar, en Hz. */
export const BAND = { low: 60, high: 1500 }

/**
 * Coeficientes de un filtro de segundo orden (RBJ, Butterworth con Q = 1/√2), normalizados.
 * @param {'highpass' | 'lowpass'} type @param {number} f0 @param {number} sampleRate
 */
export function biquad (type, f0, sampleRate) {
  const w = (2 * Math.PI * f0) / sampleRate
  const cos = Math.cos(w)
  const alpha = Math.sin(w) / (2 * Math.SQRT1_2)
  const a0 = 1 + alpha
  const b1 = type === 'lowpass' ? 1 - cos : -(1 + cos)
  const b0 = type === 'lowpass' ? (1 - cos) / 2 : (1 + cos) / 2
  return { b0: b0 / a0, b1: b1 / a0, b2: b0 / a0, a1: (-2 * cos) / a0, a2: (1 - alpha) / a0 }
}

/**
 * El filtro de banda para un flujo continuo de muestras (paso alto y luego paso bajo). Guarda su
 * estado entre llamadas: hay que pasarle las muestras seguidas, sin saltos.
 * @param {number} sampleRate
 */
export function createBandFilter (sampleRate) {
  const stages = [biquad('highpass', BAND.low, sampleRate), biquad('lowpass', BAND.high, sampleRate)].map((c) => ({ c, x1: 0, x2: 0, y1: 0, y2: 0 }))
  return {
    /** Filtra en el sitio. @param {Float32Array | Float64Array | number[]} buf */
    process (buf) {
      for (const s of stages) {
        const { b0, b1, b2, a1, a2 } = s.c
        for (let i = 0; i < buf.length; i++) {
          const x = buf[i]
          const y = b0 * x + b1 * s.x1 + b2 * s.x2 - a1 * s.y1 - a2 * s.y2
          s.x2 = s.x1; s.x1 = x; s.y2 = s.y1; s.y1 = y
          buf[i] = y
        }
      }
      return buf
    },
  }
}

/** @param {number[]} v */
const median = (v) => { const s = [...v].sort((a, b) => a - b); return s[Math.floor(s.length / 2)] }

/** Cuánto se sostiene la última lectura cuando la cuerda deja de sonar, en ms. */
export const HOLD_MS = 1200

/**
 * La lectura cromática: la mediana de las tres últimas lecturas claras, sin mirar las cuerdas.
 * @returns {{ push (reading: { freq: number, clarity: number } | null, t: number): { freq: number, midi: number, name: string, cents: number } | null }}
 */
export function createChromatic () {
  /** @type {number[]} */
  let recent = []
  /** @type {{ freq: number, midi: number, name: string, cents: number } | null} */
  let out = null
  let last = -Infinity
  return {
    push (reading, t) {
      if (reading && reading.clarity >= MIN_CLARITY) {
        recent.push(reading.freq)
        if (recent.length > 3) recent.shift()
        const freq = median(recent)
        out = { freq, ...noteOf(freq) }
        last = t
      } else if (t - last > HOLD_MS) {
        recent = []
        out = null
      }
      return out
    },
  }
}

/** Lo que pide la lectura de la cuerda. */
export const STABLE = {
  /** Claridad mínima (más que la cromática). */
  clarity: 0.8,
  /** Lo más lejos de una cuerda que se acepta, en centésimas (3,5 semitonos). */
  window: 350,
  /** Cuánto pueden diferir entre sí las lecturas que cuentan como la misma nota. */
  agree: 40,
  /** Cuántas de las últimas `of` lecturas tienen que coincidir. */
  need: 4,
  of: 7,
  /** Suavizado de la aguja (0-1: cuánto se mueve hacia la lectura nueva). */
  smoothing: 0.2,
}

/**
 * La lectura de la cuerda, filtrada: descarta lo que no es claro, lo que no está cerca de ninguna
 * cuerda y lo que no se repite; suaviza la aguja mientras sigue la misma cuerda.
 * @param {number[]} tuning  MIDI de las cuerdas que se aceptan (una sola si se fijó una cuerda)
 * @returns {{ push (reading: { freq: number, clarity: number } | null, t: number): { freq: number, index: number, cents: number } | null }}
 */
export function createStabilizer (tuning) {
  /** @type {Array<number | null>} */
  let cands = []
  /** @type {{ freq: number, index: number, cents: number } | null} */
  let out = null
  let last = -Infinity
  return {
    push (reading, t) {
      const ok = !!reading && reading.clarity >= STABLE.clarity && Math.abs(nearestString(reading.freq, tuning).cents) <= STABLE.window
      cands.push(ok && reading ? reading.freq : null)
      if (cands.length > STABLE.of) cands.shift()
      const vals = /** @type {number[]} */ (cands.filter((v) => v !== null))
      if (ok && vals.length >= STABLE.need) {
        const m = median(vals)
        const agree = vals.filter((v) => Math.abs(centsBetween(v, m)) <= STABLE.agree)
        if (agree.length >= STABLE.need) {
          const freq = median(agree)
          const s = nearestString(freq, tuning)
          const cents = out && out.index === s.index ? out.cents + STABLE.smoothing * (s.cents - out.cents) : s.cents
          out = { freq, index: s.index, cents }
          last = t
          return out
        }
      }
      if (t - last > HOLD_MS) {
        out = null
        if (!vals.length) cands = []
      }
      return out
    },
  }
}
