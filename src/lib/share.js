// Compartir cerca: el mensaje que viaja (sellado) de un aparato a otro y cómo se MEZCLA en la
// biblioteca del que recibe sin borrar nada. Funciones puras: las mismas reglas están en las
// apps nativas, comprobadas con los vectores de oro (scripts/native-vectors.mjs → `share`).
// Formato y reglas: docs/compartir.md.

/** El tipo del mensaje. */
export const SHARE_T = 'songbook.share'
/** La versión del formato. */
export const SHARE_V = 1
/** El id del registro de orden de «★» en el hilo de listas (state.js): nunca viaja. */
const STARRED = 'starred'
/** Topes al leer lo que llega: un mensaje no puede pedir más que esto. */
const MAX_SONGS = 20000
const MAX_LISTS = 1000

/** Los campos de una canción que viajan. La estrella y las listas son de cada uno: no. */
const SONG_FIELDS = /** @type {const} */ (['id', 'title', 'artist', 'body', 'key', 'transpose', 'speed', 'instrument', 'grips', 'shapes', 'source', 'created', 'ts'])

/**
 * @typedef {object} ShareSong
 * @property {string} id
 * @property {string} title
 * @property {string} artist
 * @property {string} body
 * @property {string} [key]
 * @property {number} [transpose]
 * @property {number} [speed]
 * @property {string} [instrument]
 * @property {unknown[]} [grips]
 * @property {Record<string,string>} [shapes]
 * @property {string} [source]
 * @property {number} [created]
 * @property {number} [ts]
 *
 * @typedef {{ id: string, name: string, order: string[] }} ShareList
 * @typedef {{ t: typeof SHARE_T, v: typeof SHARE_V, nick: string, songs: ShareSong[], lists: ShareList[] }} SharePayload
 *
 * @typedef {{ id: string, title: string, artist: string, body: string, lists?: string[], [k: string]: unknown }} LocalSong
 * @typedef {{ id: string, name: string, order: string[], created?: number, ts?: number }} LocalList
 */

/**
 * El mensaje a mandar: las canciones (sin estrella ni listas) y las listas con su orden, que es
 * lo que dice qué canciones van en cada una (solo las que viajan).
 * @param {{ nick?: string, songs: Array<Record<string, unknown>>, lists?: Array<{ id: string, name: string, order: string[] }> }} p
 * @returns {SharePayload}
 */
export function buildShare ({ nick = '', songs, lists = [] }) {
  const ids = new Set(songs.map((s) => String(s.id)))
  return {
    t: SHARE_T,
    v: SHARE_V,
    nick: String(nick || ''),
    songs: songs.map((s) => /** @type {ShareSong} */ (pick(s))),
    lists: lists
      .filter((l) => l.id !== STARRED)
      .map((l) => ({ id: String(l.id), name: String(l.name), order: l.order.filter((id) => ids.has(id)) })),
  }
}

/** @param {Record<string, unknown>} s */
function pick (s) {
  /** @type {Record<string, unknown>} */
  const out = {}
  for (const k of SONG_FIELDS) if (s[k] !== undefined && s[k] !== null) out[k] = s[k]
  return JSON.parse(JSON.stringify(out))
}

/**
 * Lo que llegó, comprobado: el mensaje de compartir bien formado, o null si no lo es (otra cosa,
 * otra versión, o algo roto). Lo que sobra se descarta; lo que falta para entenderlo, lo anula.
 * @param {unknown} msg
 * @returns {SharePayload | null}
 */
export function readShare (msg) {
  const m = /** @type {any} */ (msg)
  if (!m || typeof m !== 'object' || m.t !== SHARE_T || m.v !== SHARE_V) return null
  if (!Array.isArray(m.songs) || m.songs.length > MAX_SONGS) return null
  const lists = m.lists == null ? [] : m.lists
  if (!Array.isArray(lists) || lists.length > MAX_LISTS) return null
  /** @type {ShareSong[]} */
  const songs = []
  for (const s of m.songs) {
    if (!s || typeof s !== 'object' || typeof s.id !== 'string' || !s.id) return null
    if (typeof s.title !== 'string' || typeof s.body !== 'string') return null
    songs.push(/** @type {ShareSong} */ ({ ...pick(s), artist: typeof s.artist === 'string' ? s.artist : '' }))
  }
  /** @type {ShareList[]} */
  const outLists = []
  for (const l of lists) {
    if (!l || typeof l !== 'object' || typeof l.id !== 'string' || !l.id || l.id === STARRED) return null
    if (typeof l.name !== 'string' || !l.name.trim() || !Array.isArray(l.order)) return null
    outLists.push({ id: l.id, name: l.name.trim(), order: [...new Set(l.order.filter((/** @type {unknown} */ x) => typeof x === 'string' && x))] })
  }
  return { t: SHARE_T, v: SHARE_V, nick: typeof m.nick === 'string' ? m.nick.slice(0, 60) : '', songs, lists: outLists }
}

/**
 * La huella de una canción para saber si ya la tienes: título, artista y letra tal cual (sin los
 * espacios de los extremos y con los saltos de línea como `\n`), distinguiendo mayúsculas.
 * @param {{ title: string, artist?: string, body: string }} s
 */
export function songPrint (s) {
  return [s.title.trim(), (s.artist || '').trim(), s.body.replace(/\r\n?/g, '\n').trim()].join('\u0000')
}

/** Un nombre de lista para compararlo: sin acentos, sin mayúsculas, sin espacios en los extremos. @param {string} s */
export function listKey (s) {
  return s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().trim()
}

/**
 * MEZCLA lo recibido en la biblioteca del que recibe. No borra ni cambia nada suyo: solo añade.
 *
 * - Una canción cuya huella (título + artista + letra) ya tiene no entra: se usa la suya.
 * - Una con un id que ya tiene pero distinta entra como COPIA, con un id nuevo («se guardan las dos»).
 * - Una nueva entra con su id. Sin estrella, y con `ts` = `now`.
 * - Una lista con un id que ya tiene, o con el mismo nombre (sin acentos ni mayúsculas), suma al
 *   final de su orden las canciones que le falten. Si no, se crea con su id.
 * - Las canciones suyas que entran en una lista solo ganan esa lista (`patchSongs`).
 *
 * @param {{ songs: LocalSong[], lists: LocalList[] }} local
 * @param {SharePayload} incoming
 * @param {{ newId: () => string, now: number }} env
 * @returns {{
 *   addSongs: Array<ShareSong & { lists?: string[] }>,
 *   addLists: LocalList[],
 *   updateLists: LocalList[],
 *   patchSongs: Array<{ id: string, lists: string[] }>,
 *   skipped: number,
 *   copies: number,
 * }}
 */
export function mergeShare (local, incoming, { newId, now }) {
  /** @type {Map<string, string>} huella → id de la canción que ya está (suya o recién añadida) */
  const byPrint = new Map()
  for (const s of local.songs) if (!byPrint.has(songPrint(s))) byPrint.set(songPrint(s), s.id)
  const takenIds = new Set(local.songs.map((s) => s.id))
  /** @type {Map<string, string>} id que llegó → id que queda en la biblioteca */
  const idMap = new Map()
  /** @type {Array<ShareSong & { lists?: string[] }>} */
  const addSongs = []
  let skipped = 0
  let copies = 0

  for (const s of incoming.songs) {
    const print = songPrint(s)
    const have = byPrint.get(print)
    if (have) {
      idMap.set(s.id, have)
      skipped++
      continue
    }
    let id = s.id
    if (takenIds.has(id)) { id = newId(); copies++ }
    takenIds.add(id)
    byPrint.set(print, id)
    idMap.set(s.id, id)
    addSongs.push({ ...s, id, created: s.created || now, ts: now })
  }

  const added = new Map(addSongs.map((s) => [s.id, s]))
  /** @type {Map<string, Set<string>>} canción suya → listas que gana */
  const gains = new Map()
  /** @type {LocalList[]} */
  const addLists = []
  /** @type {Map<string, LocalList>} */
  const updated = new Map()

  for (const l of incoming.lists) {
    const members = [...new Set(l.order.map((id) => idMap.get(id)).filter((/** @type {string | undefined} */ id) => !!id))]
    const target = addLists.find((x) => x.id === l.id || listKey(x.name) === listKey(l.name)) ||
      updated.get(l.id) ||
      local.lists.find((x) => x.id === l.id) ||
      local.lists.find((x) => listKey(x.name) === listKey(l.name))
    /** @type {LocalList} */
    let list
    if (!target) {
      list = { id: l.id, name: l.name, order: [], created: now, ts: now }
      addLists.push(list)
    } else if (addLists.includes(target)) {
      list = target
    } else {
      list = updated.get(target.id) || { ...target, order: [...target.order] }
    }
    const before = list.order.length
    for (const id of members) {
      const song = added.get(id)
      if (!list.order.includes(id)) list.order.push(id)
      if (song) {
        if (!song.lists?.includes(list.id)) song.lists = [...(song.lists || []), list.id]
      } else {
        const cur = local.songs.find((x) => x.id === id)?.lists || []
        if (!cur.includes(list.id)) {
          const g = gains.get(id) || new Set()
          g.add(list.id)
          gains.set(id, g)
        }
      }
    }
    // Una lista suya cambia solo si ganó canciones en su orden.
    if (!addLists.includes(list) && (list.order.length !== before || updated.has(list.id))) {
      updated.set(list.id, { ...list, ts: now })
    }
  }

  const patchSongs = [...gains].map(([id, g]) => {
    const cur = local.songs.find((x) => x.id === id)?.lists || []
    return { id, lists: [...cur, ...[...g].filter((x) => !cur.includes(x))] }
  })
  return { addSongs, addLists, updateLists: [...updated.values()], patchSongs, skipped, copies }
}
