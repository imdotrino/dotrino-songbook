// Estado de la app y las acciones que lo cambian.
import { reactive } from 'vue'
import { loadView, saveView } from './lib/view.js'
import { listSongs, onSongsChanged, loadPrefs, saveSong, saveMany, removeSong, savePrefs, makeSong, DEFAULT_PREFS } from './lib/repo.js'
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
  prefs: { ...DEFAULT_PREFS },
  /** Tamaño de letra y diagramas: de este aparato (`lib/view.js`). */
  look: loadView(),
  /** @type {'library' | 'song' | 'edit' | 'web'} */
  view: 'library',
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
    const [songs, prefs] = await Promise.all([listSongs(), loadPrefs()])
    state.songs = songs
    state.prefs = prefs
    if (!unwatch) {
      unwatch = await onSongsChanged(() => {
        listSongs().then((s) => { state.songs = s }).catch((e) => console.error('[songbook] reload after vault sync:', e))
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

/** @param {Partial<import('./lib/view.js').ViewPrefs>} patch */
export function setView (patch) {
  state.look = { ...state.look, ...patch }
  saveView(state.look)
}

/** @param {Partial<import('./lib/repo.js').Prefs>} patch */
export async function setPrefs (patch) {
  state.prefs = { ...state.prefs, ...patch }
  try {
    await savePrefs(state.prefs)
  } catch (e) {
    console.error('[songbook] prefs:', e)
  }
}

/** Texto pegado o compartido → editor. @param {string} text @param {string} [title] */
export function reviewText (text, title = '') {
  const d = parseText(text, title)
  reviewDraft(d)
}
