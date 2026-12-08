// Qué guarda Songbook en el almacén del usuario (@dotrino/store, obligatorio §4).
//
//   songbook.songs   { id, title, artist, body, key?, transpose, speed, instrument?, grips?, shapes?, star?, lists?, source?, created, ts }
//   songbook.lists   { id, name, order?, created, ts }   tus listas; cada canción dice en cuáles está
//                    (`lists`) y la lista guarda en qué orden van (`order`, ids de canción)
//
// Los instrumentos que se ven, el tamaño de letra y los diagramas no van aquí: valen para todas
// las canciones y son de este aparato (`view.js`).
//
// `instrument` de la canción es el de sus digitaciones propias (`grips`, de smartChord): solo
// valen para ese.
//
// El almacén fusiona por id y entre aparatos gana el `ts` más alto; el respaldo cifrado en la
// bóveda de la cuenta lleva las canciones a los otros aparatos.

import { getStore } from '../services/store.js'
import { INSTRUMENT_IDS } from './voicing.js'
import { fixChordNames } from './song.js'

export const SONGS = 'songbook.songs'
export const LISTS = 'songbook.lists'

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
 * @property {string} [instrument]  el de las digitaciones propias (`grips`)
 * @property {Grip[]} [grips]
 * @property {Record<string,string>} [shapes]  la variante elegida de cada acorde: `instrumento|acorde` → trastes (`x,3,2,0,1,0`)
 * @property {string} [source]
 * @property {boolean} [star]  marcada con estrella en la lista
 * @property {string[]} [lists]  los ids de las listas en las que está
 * @property {number} created
 * @property {number} ts
 */

/** @param {unknown} v @returns {Record<string,string>|undefined} */
function cleanShapes (v) {
  if (!v || typeof v !== 'object' || Array.isArray(v)) return undefined
  const out = Object.fromEntries(Object.entries(v).filter(([k, x]) => typeof x === 'string' && /^[a-z]+\|.+$/.test(k)))
  return Object.keys(out).length ? out : undefined
}

/** Ids de lista sin repetir; undefined si no hay ninguno. @param {unknown} v */
function cleanIds (v) {
  if (!Array.isArray(v)) return undefined
  const ids = [...new Set(v.filter((x) => typeof x === 'string' && x))]
  return ids.length ? ids : undefined
}

/** Los trastes de una variante como texto, para guardarla. @param {Array<number|null>} frets */
export const shapeKey = (frets) => frets.map((f) => (f === null ? 'x' : f)).join(',')

/** @param {any} e @returns {Song} */
function toSong (e) {
  return {
    id: String(e.id),
    title: typeof e.title === 'string' ? e.title : '',
    artist: typeof e.artist === 'string' ? e.artist : '',
    body: typeof e.body === 'string' ? fixChordNames(e.body) : '',
    key: typeof e.key === 'string' && e.key ? e.key : undefined,
    transpose: Number.isInteger(e.transpose) ? e.transpose : 0,
    speed: Number.isFinite(e.speed) ? Math.min(10, Math.max(1, e.speed)) : 3,
    instrument: INSTRUMENT_IDS.includes(e.instrument) ? e.instrument : undefined,
    grips: Array.isArray(e.grips) ? e.grips : undefined,
    shapes: cleanShapes(e.shapes),
    star: e.star === true ? true : undefined,
    lists: cleanIds(e.lists),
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
  return store.on('vault', (/** @type {{ changed?: string[] }} */ e) => { if (e?.changed?.includes(SONGS) || e?.changed?.includes(LISTS)) fn() })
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

/**
 * @typedef {object} SongList
 * @property {string} id
 * @property {string} name
 * @property {string[]} order  el orden de sus canciones (ids); las que no están van al final
 * @property {number} created
 * @property {number} ts
 */

/** @returns {Promise<SongList[]>} */
export async function listLists () {
  const store = await getStore()
  return (await store.listThread(LISTS))
    .map((e) => ({ id: String(e.id), name: typeof e.name === 'string' ? e.name : '', order: cleanIds(e.order) || [], created: Number(e.created || e.ts || 0), ts: Number(e.ts || 0) }))
    .filter((l) => l.name)
}

/** @param {{ id?: string, name: string, order?: string[], created?: number }} l @returns {Promise<SongList>} */
export async function saveList (l) {
  const now = Date.now()
  const list = { id: l.id || crypto.randomUUID(), name: l.name.trim(), order: [...(l.order || [])], created: l.created || now, ts: now }
  const store = await getStore()
  await store.appendMessage(LISTS, list)
  return list
}

/** @param {string} id */
export async function removeList (id) {
  const store = await getStore()
  await store.removeMessage(LISTS, id)
}

/** @param {string} id */
export async function removeSong (id) {
  const store = await getStore()
  await store.removeMessage(SONGS, id)
}

/**
 * Datos planos para el almacén: lo vacío como null (ver abajo) y sin los proxies reactivos de Vue (las
 * digitaciones son un array dentro de la canción, y un proxy no se puede mandar al iframe del
 * almacén: «DataCloneError»). JSON copia todo a fondo y deja fuera los `undefined`.
 * @param {Song} s
 */
function strip (s) {
  const plain = JSON.parse(JSON.stringify(s))
  // El almacén MEZCLA la entrada con la que ya había (`appendMessage`): un campo que falta se
  // queda con lo viejo. Lo que se quita (la estrella, las listas, una digitación) va como null.
  for (const k of OPTIONAL) if (!(k in plain)) plain[k] = null
  return /** @type {import('@dotrino/store').ThreadEntry} */ (plain)
}

/** Los campos de la canción que pueden quitarse. */
const OPTIONAL = /** @type {const} */ (['key', 'instrument', 'grips', 'shapes', 'source', 'star', 'lists'])
