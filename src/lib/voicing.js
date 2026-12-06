// Digitaciones: dónde poner los dedos para un acorde en un instrumento de cuerdas con trastes.
// Se calculan (no hay tabla copiada de ningún sitio): se prueban las posiciones del mástil y se
// queda la más cómoda que tiene las notas del acorde.

import { parseChord, chordNotes } from './chords.js'

/**
 * @typedef {object} Instrument
 * @property {string} id
 * @property {number[]} tuning   MIDI de cada cuerda, de la 4ª/6ª (arriba en el diagrama) a la 1ª
 * @property {boolean} reentrant  afinación reentrante: la cuerda más grave no es la primera
 * @property {boolean} mutes      se pueden apagar cuerdas graves (guitarra)
 */

/** @type {Record<string, Instrument>} */
export const INSTRUMENTS = {
  guitar: { id: 'guitar', tuning: [40, 45, 50, 55, 59, 64], reentrant: false, mutes: true },
  ukulele: { id: 'ukulele', tuning: [67, 60, 64, 69], reentrant: true, mutes: false },
  // Cuatro venezolano: La Re Fa# Si, con el La y el Si en la misma octava (reentrante).
  cuatro: { id: 'cuatro', tuning: [57, 62, 66, 59], reentrant: true, mutes: false },
}

export const INSTRUMENT_IDS = Object.keys(INSTRUMENTS)

const MAX_BASE = 10

/**
 * @typedef {object} Voicing
 * @property {(number | null)[]} frets  null = cuerda apagada, 0 = al aire
 * @property {number} base   primer traste que se dibuja (1 = la cejuela)
 * @property {number | null} barre  traste de la cejilla, si la hay
 */

/** @type {Map<string, Voicing[]>} */
const cache = new Map()

/**
 * Las mejores digitaciones (de más cómoda a menos) para un acorde. Vacío si no se puede leer.
 * @param {string} name
 * @param {string} instrumentId
 * @returns {Voicing[]}
 */
export function voicingsFor (name, instrumentId) {
  const key = instrumentId + '|' + name
  const hit = cache.get(key)
  if (hit) return hit
  const inst = INSTRUMENTS[instrumentId]
  const chord = parseChord(name)
  let out = inst && chord ? search(chord, inst, 3) : []
  // Algunos acordes (quintas en 4 cuerdas) solo salen estirando un traste más.
  if (inst && chord && !out.length) out = search(chord, inst, 4)
  cache.set(key, out)
  return out
}

/**
 * @param {import('./chords.js').Chord} chord
 * @param {Instrument} inst
 * @param {number} span
 */
function search (chord, inst, span) {
  const notes = chordNotes(chord)
  const allowed = new Set([...notes.core, ...notes.optional])
  const n = inst.tuning.length
  // Con 4 cuerdas no caben acordes de 5 notas: la quinta y las extensiones naturales sobran.
  const required = notes.core.length > n ? notes.core.slice(0, n) : notes.core

  /** @type {Map<string, { v: Voicing, score: number }>} */
  const found = new Map()

  for (let base = 0; base <= MAX_BASE; base++) {
    /** @type {(number | null)[][]} */
    const options = inst.tuning.map((open) => {
      /** @type {(number | null)[]} */
      const o = []
      if (allowed.has(open % 12)) o.push(0)
      for (let f = Math.max(1, base); f <= base + span; f++) {
        if (allowed.has((open + f) % 12)) o.push(f)
      }
      if (inst.mutes) o.push(null)
      return o
    })
    if (options.some((o) => o.length === 0)) continue

    /** @type {(number | null)[]} */
    const cur = new Array(n)
    const walk = (/** @type {number} */ i) => {
      if (i === n) {
        const scored = evaluate(cur, inst, notes, required, span)
        if (!scored) return
        const k = cur.join(',')
        const prev = found.get(k)
        if (!prev || prev.score > scored.score) found.set(k, scored)
        return
      }
      for (const f of options[i]) {
        cur[i] = f
        walk(i + 1)
      }
    }
    walk(0)
  }

  return [...found.values()]
    .sort((a, b) => a.score - b.score)
    .slice(0, 6)
    .map((x) => x.v)
}

/**
 * Puntúa una digitación (menos es mejor) o la descarta (null).
 * @param {(number | null)[]} frets
 * @param {Instrument} inst
 * @param {{ core: number[], optional: number[], bass: number }} notes
 * @param {number[]} required
 * @param {number} span
 */
function evaluate (frets, inst, notes, required, span) {
  // Se apagan cuerdas solo por los bordes (graves o agudas), nunca una suelta en medio.
  const firstPlayed = frets.findIndex((f) => f !== null)
  if (firstPlayed < 0) return null
  let lastPlayed = frets.length - 1
  while (frets[lastPlayed] === null) lastPlayed--
  for (let i = firstPlayed; i <= lastPlayed; i++) if (frets[i] === null) return null
  const played = lastPlayed - firstPlayed + 1
  if (played < Math.min(required.length > 2 ? 4 : 3, frets.length)) return null
  const trebleMuted = frets.length - 1 - lastPlayed

  /** @type {Set<number>} */
  const pcs = new Set()
  let lowest = Infinity
  let lowestPc = -1
  frets.forEach((f, i) => {
    if (f === null) return
    const midi = inst.tuning[i] + f
    pcs.add(midi % 12)
    if (midi < lowest) { lowest = midi; lowestPc = midi % 12 }
  })
  for (const r of required) if (!pcs.has(r)) return null

  const pressed = /** @type {number[]} */ (frets.filter((f) => f !== null && f > 0))
  const minF = pressed.length ? Math.min(...pressed) : 0
  const maxF = pressed.length ? Math.max(...pressed) : 0
  if (maxF - minF > span) return null

  // Dedos: si hay más de 4 notas pisadas, el traste más bajo tiene que ser una cejilla.
  let barre = null
  const atMin = pressed.filter((f) => f === minF).length
  if (pressed.length > 4) {
    if (atMin < 2 || pressed.length - atMin > 3) return null
    // La cejilla no puede pasar por encima de una cuerda al aire.
    const from = frets.findIndex((f) => f === minF)
    for (let i = from; i < frets.length; i++) if (frets[i] === 0) return null
    barre = minF
  } else if (atMin >= 3 && minF > 0 && pressed.length === 4 && frets.length === 4 && atMin === 4) {
    barre = minF
  }

  let score = 0
  score += (frets.length - played) * 1.5           // cuerdas apagadas
  score += trebleMuted * 1.5                        // y las agudas, más raro todavía
  score += minF * 0.6                               // más arriba del mástil
  score += (maxF - minF) * 0.5                      // estirar la mano
  score += pressed.length * 0.3                     // dedos
  score -= frets.filter((f) => f === 0).length * 0.3 // cuerdas al aire
  score += maxF * 0.4                               // trastes altos cansan
  if (barre !== null) score += 1
  // Cuerdas al aire entre dedos estirados (traste 4 o más): forma rara, se toca poco.
  if (maxF >= 4) {
    const first = frets.findIndex((f) => f !== null && f > 0)
    let last = frets.length - 1
    while (last >= 0 && !(frets[last] !== null && /** @type {number} */ (frets[last]) > 0)) last--
    for (let i = first + 1; i < last; i++) if (frets[i] === 0) score += 1.5
  }
  for (const o of notes.optional) if (!pcs.has(o)) score += 0.4
  // El bajo: en la guitarra la nota más grave debe ser la raíz (o la del acorde con barra).
  if (!inst.reentrant && lowestPc !== notes.bass) score += 6

  const base = maxF <= 4 ? 1 : minF
  return { v: { frets: [...frets], base, barre }, score }
}

/**
 * Las notas MIDI que suenan con una digitación (para el teclado o para comprobar).
 * @param {Voicing} v
 * @param {string} instrumentId
 */
export function voicingMidi (v, instrumentId) {
  const inst = INSTRUMENTS[instrumentId]
  return v.frets.map((f, i) => (f === null ? null : inst.tuning[i] + f))
}

/** @param {string} q */
const sameQuality = (q) => q.replace(/^7M$|^7\+$/, 'maj7')

/**
 * LAS VARIANTES DE UN ACORDE en un instrumento: la digitación propia del usuario (de smartChord),
 * si hay una para ese acorde y ese número de cuerdas, primero; después las generadas.
 * @param {string} name
 * @param {string} instrumentId
 * @param {import('./importers.js').Grip[]} [grips]
 * @returns {Array<{ frets: Array<number|null>, base: number, barre: number|null, own: boolean }>}
 */
export function optionsFor (name, instrumentId, grips = []) {
  const list = voicingsFor(name, instrumentId).map((v) => ({ ...v, own: false }))
  const c = parseChord(name)
  const n = INSTRUMENTS[instrumentId]?.tuning.length
  const g = c && grips.find((x) =>
    x.root === c.root && (x.bass ?? x.root) === (c.bass ?? c.root) && sameQuality(x.quality) === sameQuality(c.quality) && x.frets.length === n)
  if (!g) return list
  const frets = g.frets.map((f) => (f < 0 ? null : f))
  const pressed = /** @type {number[]} */ (frets.filter((f) => f !== null && f > 0))
  const max = pressed.length ? Math.max(...pressed) : 0
  const min = pressed.length ? Math.min(...pressed) : 0
  return [{ frets, base: max <= 4 ? 1 : min, barre: null, own: true }, ...list]
}
