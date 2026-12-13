// Estado de la app y las acciones que lo cambian.
import { reactive, toRaw } from 'vue'
import { loadView, saveView } from './lib/view.js'
import { stayAwake } from './lib/awake.js'
import { listSongs, onSongsChanged, saveSong, saveMany, removeSong, makeSong, listLists, saveList, removeList } from './lib/repo.js'
import { mergeShare } from './lib/share.js'
import { readFiles, parseText } from './lib/importers.js'
import { t, errorText } from './i18n.js'

/** @typedef {import('./lib/repo.js').Song} Song */
/** @typedef {import('./lib/importers.js').SongDraft} SongDraft */

/**
 * @typedef {object} EditorDraft
 * @property {string} [id]
 * @property {string} title
 * @property {string} artist
 * @property {string} key
 * @property {string} body
 * @property {string} [source]
 * @property {Partial<Song>} [extra]   lo que trae una importación y no se edita (velocidad, digitaciones)
 */

export const state = reactive({
  booting: true,
  /** @type {unknown} */
  bootError: null,
  /** @type {Song[]} */
  songs: [],
  /** @type {import('./lib/repo.js').SongList[]} */
  lists: [],
  /** El orden de las canciones con estrella (el filtro «★»). */
  /** @type {string[]} */
  starOrder: [],
  /** La lista que filtra la biblioteca (null = todas). En `sessionStorage`, como una pestaña (§4). */
  listFilter: readListFilter(),
  /** Instrumentos, tamaño de letra y diagramas: de este aparato (`lib/view.js`). */
  look: loadView(),
  /** @type {'library' | 'song' | 'edit' | 'web'} */
  view: 'library',
  /** El afinador, abierto encima de la pantalla que sea. */
  tuner: false,
  /** Compartir cerca / Recibir, abierto encima (components/Share.vue). */
  /** @type {{ mode: 'send' | 'receive', songId?: string } | null} */
  share: null,
  /** Las canciones marcadas en la biblioteca para hacer algo con todas a la vez. @type {string[]} */
  selected: [],
  /** @type {string | null} */
  currentId: null,
  /** @type {EditorDraft | null} */
  draft: null,
  /** @type {{ message: string, kind: 'ok' | 'error' } | null} */
  toast: null,
  filter: '',
  /** @type {'title' | 'artist'} */
  sort: 'title',
  webQuery: '',
})

/** @type {ReturnType<typeof setTimeout> | undefined} */
let toastTimer

/** @param {string} message @param {'ok' | 'error'} [kind] */
export function toast (message, kind = 'ok') {
  state.toast = { message, kind }
  clearTimeout(toastTimer)
  toastTimer = setTimeout(() => { state.toast = null }, kind === 'error' ? 6000 : 3000)
}

/** @type {(() => void) | null} */
let unwatch = null

export async function boot () {
  state.booting = true
  state.bootError = null
  try {
    const [songs, lists] = await Promise.all([listSongs(), listLists()])
    state.songs = songs
    setLists(lists)
    if (state.listFilter && state.listFilter !== STARRED && !state.lists.some((l) => l.id === state.listFilter)) setListFilter(null)
    if (!unwatch) {
      unwatch = await onSongsChanged(() => {
        Promise.all([listSongs(), listLists()])
          .then(([s, l]) => { state.songs = s; setLists(l) })
          .catch((e) => console.error('[songbook] reload after vault sync:', e))
      })
    }
  } catch (e) {
    console.error('[songbook] boot:', e)
    state.bootError = e
  } finally {
    state.booting = false
  }
}

/** @returns {Song | null} */
export function currentSong () {
  return state.songs.find((s) => s.id === state.currentId) || null
}

/** @param {string} id */
export function openSong (id) {
  state.currentId = id
  state.view = 'song'
}

/** @param {Song} song */
function upsert (song) {
  const i = state.songs.findIndex((s) => s.id === song.id)
  if (i >= 0) state.songs.splice(i, 1, song)
  else state.songs.push(song)
}

/**
 * Cambia campos de una canción y los guarda (transponer, velocidad, instrumento…).
 * @param {string} id
 * @param {Partial<Song>} patch
 */
export async function patchSong (id, patch) {
  const cur = state.songs.find((s) => s.id === id)
  if (!cur) return
  const next = makeSong({ ...cur, ...patch })
  upsert(next)
  try {
    await saveSong(next)
  } catch (e) {
    console.error('[songbook] save:', e)
    toast(errorText(e), 'error')
  }
}

/** @param {Partial<EditorDraft>} [init] */
export function startEdit (init = {}) {
  state.draft = { title: '', artist: '', key: '', body: '', ...init }
  state.view = 'edit'
}

/** @param {Song} song */
export function editSong (song) {
  startEdit({ id: song.id, title: song.title, artist: song.artist, key: song.key || '', body: song.body, source: song.source })
}

/**
 * Lo que llega de fuera (pegado, compartido, de un sitio) va al editor para revisarlo.
 * @param {SongDraft} d
 */
export function reviewDraft (d) {
  startEdit({
    title: d.title, artist: d.artist, key: d.key || '', body: d.body, source: d.source,
    extra: { transpose: d.transpose, speed: d.speed, instrument: d.instrument, grips: d.grips },
  })
}

/** @returns {Promise<boolean>} */
export async function saveDraft () {
  const d = state.draft
  if (!d) return false
  if (!d.title.trim()) { toast(t('editor.needTitle'), 'error'); return false }
  if (!d.body.trim()) { toast(t('editor.needBody'), 'error'); return false }
  const prev = d.id ? state.songs.find((s) => s.id === d.id) : null
  try {
    const song = await saveSong({
      ...(prev || {}),
      ...(d.extra || {}),
      id: d.id,
      title: d.title.trim(),
      artist: d.artist.trim(),
      key: d.key.trim() || undefined,
      body: d.body,
      source: d.source,
    })
    upsert(song)
    state.draft = null
    state.currentId = song.id
    state.view = 'song'
    toast(t('editor.saved'))
    return true
  } catch (e) {
    console.error('[songbook] save draft:', e)
    toast(errorText(e), 'error')
    return false
  }
}

/** @param {string} id */
export async function deleteSong (id) {
  try {
    await removeSong(id)
    state.songs = state.songs.filter((s) => s.id !== id)
    state.currentId = null
    state.view = 'library'
    toast(t('song.removed'))
  } catch (e) {
    console.error('[songbook] remove:', e)
    toast(errorText(e), 'error')
  }
}

/** @param {File[]} files */
export async function importFiles (files) {
  try {
    const { drafts, skipped } = await readFiles(files)
    if (!drafts.length) { toast(t('importer.nothing'), 'error'); return }
    const songs = drafts.map((d) => makeSong({ ...d }))
    await saveMany(songs)
    for (const s of songs) upsert(s)
    toast(t('importer.done', { count: songs.length }) + (skipped.length ? ' ' + t('importer.skipped', { count: skipped.length }) : ''))
  } catch (e) {
    console.error('[songbook] import:', e)
    toast(t('importer.failed', { message: e instanceof Error ? e.message : String(e) }), 'error')
  }
}

// —— Compartir cerca ——

/**
 * Lo que se comparte desde donde estás: una canción, la lista (o «★») del filtro, o todo el
 * cancionero. Sin el texto buscado: se comparte la lista entera, no lo que se ve filtrado.
 * @param {string | null} [songId] una canción sola (desde la canción)
 * @param {string[] | null} [songIds] las marcadas en la biblioteca
 * @returns {{ kind: 'song' | 'list' | 'starred' | 'all' | 'selection', name: string, songs: Song[], lists: import('./lib/repo.js').SongList[] }}
 */
export function shareScope (songId = null, songIds = null) {
  if (songIds) {
    const songs = state.songs.filter((x) => songIds.includes(x.id))
    return { kind: 'selection', name: '', songs, lists: [] }
  }
  if (songId) {
    const s = state.songs.find((x) => x.id === songId)
    return { kind: 'song', name: s?.title || '', songs: s ? [s] : [], lists: [] }
  }
  const songs = visibleSongs({ ignoreQuery: true })
  if (state.listFilter === STARRED) return { kind: 'starred', name: '', songs, lists: [] }
  const list = state.lists.find((l) => l.id === state.listFilter)
  if (list) return { kind: 'list', name: list.name, songs, lists: [{ ...list, order: songs.map((x) => x.id) }] }
  return { kind: 'all', name: '', songs, lists: state.lists }
}

/**
 * Mezcla lo recibido en tu biblioteca (lib/share.js): solo añade, nunca borra ni cambia lo tuyo.
 * @param {import('./lib/share.js').SharePayload} incoming
 */
export async function acceptShare (incoming) {
  const r = mergeShare({ songs: state.songs, lists: state.lists }, incoming, { newId: () => crypto.randomUUID(), now: Date.now() })
  const songs = r.addSongs.map((x) => makeSong(/** @type {any} */ ({ ...x })))
  if (songs.length) {
    await saveMany(songs)
    for (const x of songs) upsert(x)
  }
  let lists = state.lists
  for (const l of [...r.addLists, ...r.updateLists]) {
    const saved = await saveList(l)
    lists = [...lists.filter((x) => x.id !== saved.id), saved]
  }
  state.lists = sortLists(lists)
  for (const p of r.patchSongs) await patchSong(p.id, { lists: p.lists })
  return { added: songs.length, copies: r.copies, skipped: r.skipped, lists: r.addLists.length + r.updateLists.length }
}

/** @param {Partial<import('./lib/view.js').ViewPrefs>} patch */
export function setView (patch) {
  state.look = { ...state.look, ...patch }
  saveView(state.look)
  stayAwake('setting', state.look.keepAwake)
}
stayAwake('setting', state.look.keepAwake)

/** Texto pegado o compartido → editor. @param {string} text @param {string} [title] */
export function reviewText (text, title = '') {
  const d = parseText(text, title)
  reviewDraft(d)
}

// —— Listas ——

/**
 * El filtro «★»: las canciones con estrella, con su propio orden como una lista. Ese orden se
 * guarda en el hilo de listas como un registro más con este id, que no sale entre las listas.
 */
export const STARRED = 'starred'

/** @param {import('./lib/repo.js').SongList[]} all */
function setLists (all) {
  state.starOrder = all.find((l) => l.id === STARRED)?.order || []
  state.lists = sortLists(all.filter((l) => l.id !== STARRED))
}

/**
 * Pone o quita la estrella; lo que se marca va al final del orden de «★».
 * @param {string} songId
 */
export function toggleStar (songId) {
  const s = state.songs.find((x) => x.id === songId)
  if (!s) return
  if (!s.star && !state.starOrder.includes(songId)) {
    const inOrder = starredSongs().map((x) => x.id)
    reorderList(STARRED, [...inOrder, songId])
  }
  return patchSong(songId, { star: !s.star || undefined })
}

/** @param {import('./lib/repo.js').SongList[]} l */
function sortLists (l) {
  return l.slice().sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }))
}

/** @returns {string | null} */
function readListFilter () {
  try { return sessionStorage.getItem('songbook.list') || null } catch { return null }
}

/** @param {string | null} id */
export function setListFilter (id) {
  state.listFilter = id
  try {
    if (id) sessionStorage.setItem('songbook.list', id)
    else sessionStorage.removeItem('songbook.list')
  } catch (e) {
    console.warn('[songbook] list filter not kept:', e)
  }
}

/**
 * Crea una lista y devuelve la nueva; si ya hay una con ese nombre, devuelve esa.
 * @param {string} name
 */
export async function createList (name) {
  const n = name.trim()
  if (!n) return null
  const same = state.lists.find((l) => l.name.localeCompare(n, undefined, { sensitivity: 'base' }) === 0)
  if (same) return same
  try {
    const list = await saveList({ name: n })
    state.lists = sortLists([...state.lists, list])
    return list
  } catch (e) {
    console.error('[songbook] create list:', e)
    toast(errorText(e), 'error')
    return null
  }
}

/**
 * Pone o quita una canción de una lista.
 * @param {string} songId @param {string} listId
 */
export function toggleSongList (songId, listId) {
  const s = state.songs.find((x) => x.id === songId)
  if (!s) return
  const cur = s.lists || []
  const adding = !cur.includes(listId)
  const next = adding ? [...cur, listId] : cur.filter((x) => x !== listId)
  // Lo que se añade va al final del orden de la lista.
  const list = state.lists.find((l) => l.id === listId)
  if (adding && list && !list.order.includes(songId)) {
    const inOrder = visibleSongsOf(list).map((x) => x.id)
    reorderList(listId, [...inOrder, songId])
  }
  return patchSong(songId, { lists: next.length ? next : undefined })
}

/**
 * Borra una lista (las canciones se quedan; solo dejan de estar en ella).
 * @param {string} id
 */
export async function deleteList (id) {
  try {
    await removeList(id)
    state.lists = state.lists.filter((l) => l.id !== id)
    if (state.listFilter === id) setListFilter(null)
    for (const s of state.songs.filter((x) => x.lists?.includes(id))) {
      const next = /** @type {string[]} */ (s.lists).filter((x) => x !== id)
      await patchSong(s.id, { lists: next.length ? next : undefined })
    }
    toast(t('lists.deleted'))
  } catch (e) {
    console.error('[songbook] delete list:', e)
    toast(errorText(e), 'error')
  }
}

/** @param {string} s */
const fold = (s) => s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase()

/**
 * El texto de búsqueda de cada canción, ya normalizado: se calcula una vez por versión de la
 * canción (cada cambio crea un objeto nuevo), no en cada tecla del filtro.
 * @type {WeakMap<Song, { all: string, title: string, artist: string }>}
 */
const folded = new WeakMap()
/** @param {Song} s */
function foldOf (s) {
  const raw = /** @type {Song} */ (toRaw(s))
  let f = folded.get(raw)
  if (!f) {
    f = { all: fold(`${s.title} ${s.artist} ${s.body}`), title: fold(s.title), artist: fold(`${s.artist || '~'} ${s.title}`) }
    folded.set(raw, f)
  }
  return f
}

/**
 * Las canciones como se ven en la biblioteca: la lista elegida (en su orden), el texto buscado y
 * el orden elegido. Lo usan la biblioteca y «anterior / siguiente» dentro de una canción.
 * @param {{ ignoreQuery?: boolean }} [o]
 * @returns {Song[]}
 */
export function visibleSongs ({ ignoreQuery = false } = {}) {
  const list = state.lists.find((l) => l.id === state.listFilter) || null
  const q = ignoreQuery ? '' : fold(state.filter.trim())
  /** @param {Song[]} rows */
  const matching = (rows) => (q ? rows.filter((s) => foldOf(s).all.includes(q)) : rows)
  if (state.listFilter === STARRED) return matching(starredSongs())
  if (list) return matching(visibleSongsOf(list))
  const rows = matching(state.songs.slice())
  const key = state.sort === 'artist' ? (/** @type {Song} */ s) => foldOf(s).artist : (/** @type {Song} */ s) => foldOf(s).title
  return rows.sort((a, b) => key(a).localeCompare(key(b)))
}

/**
 * Guarda el orden de una lista.
 * @param {string} listId @param {string[]} songIds
 */
export async function reorderList (listId, songIds) {
  if (listId === STARRED) {
    state.starOrder = songIds
    try {
      await saveList({ id: STARRED, name: '★', order: songIds })
    } catch (e) {
      console.error('[songbook] reorder starred:', e)
      toast(errorText(e), 'error')
    }
    return
  }
  const list = state.lists.find((l) => l.id === listId)
  if (!list) return
  try {
    const saved = await saveList({ ...list, order: songIds })
    state.lists = sortLists(state.lists.map((l) => (l.id === listId ? saved : l)))
  } catch (e) {
    console.error('[songbook] reorder list:', e)
    toast(errorText(e), 'error')
  }
}

/**
 * Las canciones de una lista en su orden; las que no están en el orden, al final por título.
 * @param {import('./lib/repo.js').SongList} list
 */
function visibleSongsOf (list) {
  return inOrder(state.songs.filter((s) => s.lists?.includes(list.id)), list.order)
}

/** Las canciones con estrella, en el orden de «★». */
function starredSongs () {
  return inOrder(state.songs.filter((s) => s.star), state.starOrder)
}

/**
 * En el orden guardado; las que no están en él, al final por título.
 * @param {Song[]} rows @param {string[]} order
 */
function inOrder (rows, order) {
  const pos = (/** @type {Song} */ s) => { const i = order.indexOf(s.id); return i < 0 ? Infinity : i }
  return rows.sort((a, b) => (pos(a) - pos(b)) || foldOf(a).title.localeCompare(foldOf(b).title))
}

// —— Con varias a la vez (las marcadas en la biblioteca) ——

/** @param {string} id */
export function toggleSelected (id) {
  state.selected = state.selected.includes(id) ? state.selected.filter((x) => x !== id) : [...state.selected, id]
}

/** @param {string[]} ids todas las que se ven, o ninguna si ya estaban todas */
export function selectAll (ids) {
  state.selected = ids.every((id) => state.selected.includes(id)) ? [] : [...ids]
}

/**
 * Mete las marcadas en una lista (las que ya estaban se quedan donde estaban; las demás, al final).
 * @param {string[]} ids @param {string} listId
 */
export async function addSongsToList (ids, listId) {
  const list = state.lists.find((l) => l.id === listId)
  if (!list) return
  const add = ids.filter((id) => !state.songs.find((s) => s.id === id)?.lists?.includes(listId))
  if (!add.length) return
  await reorderList(listId, [...visibleSongsOf(list).map((x) => x.id), ...add])
  for (const id of add) {
    const s = state.songs.find((x) => x.id === id)
    if (s) await patchSong(id, { lists: [...(s.lists || []), listId] })
  }
  toast(t('bulk.added', { count: add.length, name: list.name }))
}

/**
 * Saca las marcadas de una lista (las canciones se quedan en tu biblioteca).
 * @param {string[]} ids @param {string} listId
 */
export async function removeSongsFromList (ids, listId) {
  const list = state.lists.find((l) => l.id === listId)
  let n = 0
  for (const id of ids) {
    const s = state.songs.find((x) => x.id === id)
    if (!s?.lists?.includes(listId)) continue
    const next = s.lists.filter((x) => x !== listId)
    await patchSong(id, { lists: next.length ? next : undefined })
    n++
  }
  if (n) toast(t('bulk.removedFrom', { count: n, name: list?.name || '' }))
}

/**
 * Borra las marcadas de tu biblioteca.
 * @param {string[]} ids
 */
export async function deleteSongs (ids) {
  let n = 0
  for (const id of ids) {
    try {
      await removeSong(id)
      n++
    } catch (e) {
      console.error('[songbook] remove:', e)
      toast(errorText(e), 'error')
      break
    }
  }
  const gone = new Set(ids.slice(0, n))
  state.songs = state.songs.filter((s) => !gone.has(s.id))
  state.selected = state.selected.filter((id) => !gone.has(id))
  if (n) toast(t('bulk.deleted', { count: n }))
}
