// Qué guarda Songbook en el almacén del usuario (@dotrino/store, obligatorio §4).
//
//   songbook.songs   { id, title, artist, body, key?, transpose, speed, instrument?, grips?, source?, created, ts }
//   songbook.prefs   { id: 'prefs', instrument, fontScale, diagrams, ts }
//
// El almacén fusiona por id y entre aparatos gana el `ts` más alto; el respaldo cifrado en la
// bóveda de la cuenta lleva las canciones a los otros aparatos.

import { getStore } from '../services/store.js'
import { INSTRUMENT_IDS } from './voicing.js'

export const SONGS = 'songbook.songs'
export const PREFS = 'songbook.prefs'

/**
 * @typedef {import('./importers.js').Grip} Grip
 * @typedef {object} Song
 * @property {string} id
 * @property {string} title
 * @property {string} artist
 * @property {string} body
 * @property {string} [key]
 * @property {number} transpose
 * @property {number} speed        1-10
 * @property {string} [instrument]
 * @property {Grip[]} [grips]
 * @property {string} [source]
 * @property {number} created
 * @property {number} ts
 */

/**
 * @typedef {object} Prefs
 * @property {string} instrument
 * @property {number} fontScale
 * @property {boolean} diagrams
 */

export const DEFAULT_PREFS = /** @type {Prefs} */ ({ instrument: 'guitar', fontScale: 1, diagrams: true })

/** @param {any} e @returns {Song} */
function toSong (e) {
  return {
    id: String(e.id),
    title: typeof e.title === 'string' ? e.title : '',
    artist: typeof e.artist === 'string' ? e.artist : '',
    body: typeof e.body === 'string' ? e.body : '',
    key: typeof e.key === 'string' && e.key ? e.key : undefined,
    transpose: Number.isInteger(e.transpose) ? e.transpose : 0,
    speed: Number.isFinite(e.speed) ? Math.min(10, Math.max(1, e.speed)) : 3,
    instrument: INSTRUMENT_IDS.includes(e.instrument) ? e.instrument : undefined,
    grips: Array.isArray(e.grips) ? e.grips : undefined,
    source: typeof e.source === 'string' ? e.source : undefined,
    created: Number(e.created || e.ts || 0),
    ts: Number(e.ts || 0),
  }
}

/**
 * Avisa cuando el respaldo en la bóveda trae canciones de otro aparato (la PWA de otro
 * navegador, la app nativa): sin esto la biblioteca seguía con lo que leyó al arrancar.
 * @param {() => void} fn
 * @returns {Promise<() => void>}
 */
export async function onSongsChanged (fn) {
  const store = await getStore()
  return store.on('vault', (/** @type {{ changed?: string[] }} */ e) => { if (e?.changed?.includes(SONGS)) fn() })
}

/** @returns {Promise<Song[]>} */
export async function listSongs () {
  const store = await getStore()
  return (await store.listThread(SONGS)).map(toSong)
}

/**
 * @param {Partial<Song> & { title: string, body: string }} draft
 * @returns {Song}
 */
export function makeSong (draft) {
  const now = Date.now()
  return toSong({ transpose: 0, speed: 3, ...draft, id: draft.id || crypto.randomUUID(), created: draft.created || now, ts: now })
}

/**
 * Guarda (nueva o cambiada). Reescribir sube `ts`: si no, la bóveda no se entera.
 * @param {Partial<Song> & { title: string, body: string }} draft
 */
export async function saveSong (draft) {
  const song = makeSong(draft)
  const store = await getStore()
  await store.appendMessage(SONGS, strip(song))
  return song
}

/**
 * Muchas de una vez (una importación): una sola escritura en el almacén.
 * @param {Song[]} songs
 */
export async function saveMany (songs) {
  const store = await getStore()
  await store.importThreads({ [SONGS]: songs.map(strip) }, 'merge')
}

/** @param {string} id */
export async function removeSong (id) {
  const store = await getStore()
  await store.removeMessage(SONGS, id)
}

/** @returns {Promise<Prefs>} */
export async function loadPrefs () {
  const store = await getStore()
  const rows = await store.listThread(PREFS)
  const p = rows.filter((r) => r.id === 'prefs').sort((a, b) => Number(a.ts) - Number(b.ts)).pop()
  if (!p) return { ...DEFAULT_PREFS }
  return {
    instrument: INSTRUMENT_IDS.includes(/** @type {string} */ (p.instrument)) ? /** @type {string} */ (p.instrument) : DEFAULT_PREFS.instrument,
    fontScale: Number.isFinite(p.fontScale) ? Number(p.fontScale) : 1,
    diagrams: p.diagrams !== false,
  }
}

/** @param {Prefs} prefs */
export async function savePrefs (prefs) {
  const store = await getStore()
  await store.appendMessage(PREFS, { id: 'prefs', ...prefs, ts: Date.now() })
}

/**
 * Datos planos para el almacén: sin campos vacíos y sin los proxies reactivos de Vue (las
 * digitaciones son un array dentro de la canción, y un proxy no se puede mandar al iframe del
 * almacén: «DataCloneError»). JSON copia todo a fondo y deja fuera los `undefined`.
 * @param {Song} s
 */
function strip (s) {
  return /** @type {import('@dotrino/store').ThreadEntry} */ (JSON.parse(JSON.stringify(s)))
}
