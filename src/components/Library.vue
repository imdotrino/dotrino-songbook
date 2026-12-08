<script setup>
// Tus canciones: filtrar, ordenar, crear, importar y buscar en internet.
import SearchField from './SearchField.vue'
import ListPicker from './ListPicker.vue'
import { computed, ref, watch } from 'vue'
import { state, openSong, startEdit, importFiles, toggleStar, setListFilter, deleteList, visibleSongs, reorderList, STARRED, toggleSelected, selectAll, addSongsToList, removeSongsFromList, deleteSongs, createList } from '../state.js'
import { t } from '../i18n.js'

const list = computed(() => visibleSongs())

// —— Ordenar una lista arrastrando ——
// Con el filtro de una lista (o «★») y sin texto buscado, cada fila lleva un asa: se arrastra
// (ratón o dedo) o se mueve con las flechas del teclado sobre el asa. Se guarda al soltar.
const canOrder = computed(() => !!state.listFilter && !state.filter.trim() && list.value.length > 1)
/** Los ids mientras se arrastra; null = las filas salen del estado. @type {import('vue').Ref<string[] | null>} */
const order = ref(null)
const rows = computed(() => order.value
  ? order.value.map((id) => state.songs.find((s) => s.id === id)).filter((s) => !!s)
  : list.value)
/** @type {import('vue').Ref<HTMLUListElement | null>} */
const songsList = ref(null)
const dragging = ref(/** @type {string | null} */ (null))

/** @param {PointerEvent} e @param {string} id */
function grab (e, id) {
  e.preventDefault()
  ;(/** @type {HTMLElement} */ (e.currentTarget)).setPointerCapture(e.pointerId)
  order.value = list.value.map((s) => s.id)
  dragging.value = id
}
/** @param {PointerEvent} e */
function drag (e) {
  if (!dragging.value || !songsList.value) return
  const lis = [...songsList.value.querySelectorAll(':scope > li')]
  let to = lis.length - 1
  for (let i = 0; i < lis.length; i++) {
    const r = lis[i].getBoundingClientRect()
    if (e.clientY < r.top + r.height / 2) { to = i; break }
  }
  move(dragging.value, to)
}
function drop () {
  if (!dragging.value) return
  dragging.value = null
  save()
}
/** @param {string} id @param {number} to */
function move (id, to) {
  if (!order.value) return
  const from = order.value.indexOf(id)
  if (from < 0 || from === to) return
  const next = order.value.slice()
  next.splice(from, 1)
  next.splice(Math.max(0, Math.min(next.length, to)), 0, id)
  order.value = next
}
/** @param {KeyboardEvent} e @param {string} id */
function keyMove (e, id) {
  const d = e.key === 'ArrowUp' ? -1 : e.key === 'ArrowDown' ? 1 : 0
  if (!d) return
  e.preventDefault()
  order.value = list.value.map((s) => s.id)
  move(id, order.value.indexOf(id) + d)
  save()
}
async function save () {
  const ids = order.value
  if (state.listFilter && ids) await reorderList(state.listFilter, ids)
  order.value = null
}

// —— Varias a la vez ——
// Una casilla en cada canción y «Marcar todas» (las que se ven): con alguna marcada sale la barra
// para compartirlas, meterlas o sacarlas de una lista, o eliminarlas.
const selected = computed(() => state.selected.filter((id) => state.songs.some((s) => s.id === id)))
const allTicked = computed(() => list.value.length > 0 && list.value.every((s) => state.selected.includes(s.id)))
const someTicked = computed(() => !allTicked.value && list.value.some((s) => state.selected.includes(s.id)))
/** @type {import('vue').Ref<'add' | 'remove' | null>} */
const bulkMenu = ref(null)
const bulkNewName = ref('')
const confirmingBulk = ref(false)
/** Las listas en las que está alguna marcada (para «Sacar de una lista»). */
const listsOfSelected = computed(() => state.lists.filter((l) => selected.value.some((id) => state.songs.find((s) => s.id === id)?.lists?.includes(l.id))))
/** @param {string} listId */
async function bulkAdd (listId) {
  bulkMenu.value = null
  await addSongsToList(selected.value, listId)
}
async function bulkAddNew () {
  const l = await createList(bulkNewName.value)
  bulkNewName.value = ''
  if (l) await bulkAdd(l.id)
}
/** @param {string} listId */
async function bulkRemove (listId) {
  bulkMenu.value = null
  await removeSongsFromList(selected.value, listId)
}
function bulkShare () {
  state.share = { mode: 'send', songIds: [...selected.value] }
}
async function bulkDelete () {
  confirmingBulk.value = false
  await deleteSongs([...selected.value])
}

/** @type {import('vue').Ref<HTMLInputElement | null>} */
const fileInput = ref(null)
const importing = ref(false)

/** @param {Event} e */
async function onFiles (e) {
  const input = /** @type {HTMLInputElement} */ (e.target)
  const files = [...(input.files || [])]
  input.value = ''
  if (!files.length) return
  importing.value = true
  try { await importFiles(files) } finally { importing.value = false }
}

/** La lista elegida en el filtro, para borrarla con un diálogo propio. */
const current = computed(() => state.lists.find((l) => l.id === state.listFilter) || null)
const confirmingList = ref(false)

const shareLabel = computed(() => (state.listFilter ? t('share.shareList') : t('share.shareAll')))

function searchWeb () {
  state.webQuery = state.filter.trim()
  state.view = 'web'
}
</script>

<template>
  <section class="library" data-testid="library">
    <div class="bar">
      <SearchField v-model="state.filter" :placeholder="t('library.filter')" testid="library-filter" />
      <div class="actions">
        <button class="btn primary" data-testid="song-new" @click="startEdit()">{{ t('library.new') }}</button>
        <button class="btn" :disabled="importing" data-testid="song-import" @click="fileInput?.click()">{{ t('library.import') }}</button>
        <button class="btn" data-testid="web-search" @click="searchWeb">{{ t('library.web') }}</button>
        <button class="btn" data-testid="open-tuner" @click="state.tuner = true">{{ t('tuner.open') }}</button>
        <button class="btn" data-testid="share-receive" @click="state.share = { mode: 'receive' }">{{ t('share.receive') }}</button>
        <button v-if="state.songs.length" class="btn" data-testid="share-nearby" @click="state.share = { mode: 'send' }">{{ shareLabel }}</button>
      </div>
      <input ref="fileInput" type="file" multiple hidden accept=".zip,.sccrd,.cho,.chopro,.chordpro,.pro,.crd,.txt" data-testid="import-input" @change="onFiles" />
    </div>

    <div v-if="state.songs.length" class="meta">
      <span class="muted small">{{ t('library.count', { count: list.length }) }}</span>
      <div v-if="!state.listFilter" class="sort" role="group">
        <button :class="{ on: state.sort === 'title' }" @click="state.sort = 'title'">{{ t('library.byTitle') }}</button>
        <button :class="{ on: state.sort === 'artist' }" @click="state.sort = 'artist'">{{ t('library.byArtist') }}</button>
      </div>
    </div>

    <div v-if="state.songs.length" class="lists" role="group" :aria-label="t('lists.filter')" data-testid="list-filter">
      <button :class="{ on: !state.listFilter }" @click="setListFilter(null)">{{ t('lists.all') }}</button>
      <button :class="{ on: state.listFilter === STARRED }" data-testid="list-filter-starred" @click="setListFilter(STARRED)">★ {{ t('library.byStar') }}</button>
      <button v-for="l in state.lists" :key="l.id" :class="{ on: state.listFilter === l.id }" :data-testid="'list-filter-' + l.name" @click="setListFilter(l.id)">{{ l.name }}</button>
      <button v-if="current" class="del" data-testid="list-delete" @click="confirmingList = true">{{ t('lists.delete') }}</button>
    </div>

    <div v-if="list.length" class="bulk" data-testid="bulk">
      <label class="tick-all">
        <input type="checkbox" :checked="allTicked" :indeterminate.prop="someTicked" data-testid="select-all" @change="selectAll(list.map((s) => s.id))" />
        <span>{{ selected.length ? t('bulk.selected', { count: selected.length }) : t('bulk.selectAll') }}</span>
      </label>
      <template v-if="selected.length">
        <button class="btn small-btn" data-testid="bulk-share" @click="bulkShare">{{ t('bulk.share') }}</button>
        <div class="menu-wrap">
          <button class="btn small-btn" data-testid="bulk-add" :aria-expanded="bulkMenu === 'add'" @click="bulkMenu = bulkMenu === 'add' ? null : 'add'">{{ t('bulk.addToList') }}</button>
          <div v-if="bulkMenu === 'add'" class="menu card" data-testid="bulk-add-menu">
            <button v-for="l in state.lists" :key="l.id" class="menu-item" :data-testid="'bulk-add-' + l.name" @click="bulkAdd(l.id)">{{ l.name }}</button>
            <form class="menu-new" @submit.prevent="bulkAddNew">
              <input v-model="bulkNewName" :placeholder="t('lists.newPlaceholder')" maxlength="60" data-testid="bulk-new-name" />
              <button class="btn small-btn" :disabled="!bulkNewName.trim()" data-testid="bulk-new-add">{{ t('lists.add') }}</button>
            </form>
          </div>
        </div>
        <div class="menu-wrap">
          <button class="btn small-btn" data-testid="bulk-remove" :aria-expanded="bulkMenu === 'remove'" @click="bulkMenu = bulkMenu === 'remove' ? null : 'remove'">{{ t('bulk.removeFromList') }}</button>
          <div v-if="bulkMenu === 'remove'" class="menu card" data-testid="bulk-remove-menu">
            <button v-for="l in listsOfSelected" :key="l.id" class="menu-item" :data-testid="'bulk-remove-' + l.name" @click="bulkRemove(l.id)">{{ l.name }}</button>
            <p v-if="!listsOfSelected.length" class="small muted">{{ t('bulk.noLists') }}</p>
          </div>
        </div>
        <button class="btn small-btn danger" data-testid="bulk-delete" @click="confirmingBulk = true">{{ t('bulk.delete') }}</button>
        <button class="btn small-btn" data-testid="bulk-clear" @click="state.selected = []">{{ t('bulk.clear') }}</button>
      </template>
    </div>

    <p v-if="!state.songs.length" class="muted center empty">{{ t('library.empty') }}</p>
    <p v-else-if="!list.length" class="muted center empty">{{ t('library.none') }}</p>

    <p v-if="canOrder" class="small muted">{{ t('lists.orderHint') }}</p>
    <ul ref="songsList" class="songs" :class="{ ordered: canOrder }" :data-testid="canOrder ? 'list-order' : undefined">
      <li v-for="s in rows" :key="s.id" class="row" :class="{ dragging: dragging === s.id, ticked: state.selected.includes(s.id) }">
        <input type="checkbox" class="tick" :checked="state.selected.includes(s.id)" :aria-label="t('bulk.select', { title: s.title })" data-testid="song-tick" @change="toggleSelected(s.id)" />
        <button v-if="canOrder" type="button" class="handle" :aria-label="t('lists.dragHandle', { title: s.title })" :title="t('lists.dragHandle', { title: s.title })"
          data-testid="list-handle" @pointerdown="grab($event, s.id)" @pointermove="drag" @pointerup="drop" @pointercancel="drop" @keydown="keyMove($event, s.id)">⠿</button>
        <button class="item" data-testid="song-item" :data-song-id="s.id" @click="openSong(s.id)">
          <span class="t">{{ s.title }}</span>
          <span class="a muted small">{{ s.artist || t('library.noArtist') }}</span>
        </button>
        <ListPicker class="lists-pick" :song-id="s.id" />
        <button type="button" class="star" :class="{ on: s.star }" :aria-pressed="!!s.star" :aria-label="t('library.star')" :title="t('library.star')"
          data-testid="song-star" @click="toggleStar(s.id)">{{ s.star ? '★' : '☆' }}</button>
      </li>
    </ul>

    <div v-if="confirmingBulk" class="modal-back" @click.self="confirmingBulk = false">
      <div class="modal card" role="dialog" aria-modal="true">
        <h2>{{ t('bulk.deleteTitle', { count: selected.length }) }}</h2>
        <p>{{ t('bulk.deleteBody') }}</p>
        <div class="row end">
          <button class="btn" @click="confirmingBulk = false">{{ t('song.cancel') }}</button>
          <button class="btn danger" data-testid="bulk-delete-confirm" @click="bulkDelete">{{ t('bulk.deleteConfirm') }}</button>
        </div>
      </div>
    </div>

    <div v-if="confirmingList && current" class="modal-back" @click.self="confirmingList = false">
      <div class="modal card" role="dialog" aria-modal="true">
        <h2>{{ t('lists.deleteTitle', { name: current.name }) }}</h2>
        <p>{{ t('lists.deleteBody') }}</p>
        <div class="row end">
          <button class="btn" @click="confirmingList = false">{{ t('song.cancel') }}</button>
          <button class="btn danger" data-testid="list-delete-confirm" @click="confirmingList = false; deleteList(current.id)">{{ t('lists.deleteConfirm') }}</button>
        </div>
      </div>
    </div>
  </section>
</template>

<style scoped>
.bar { display: flex; flex-wrap: wrap; gap: .6rem; align-items: center; }
.bar input[type=search] { flex: 1 1 16rem; }
.actions { display: flex; gap: .5rem; flex-wrap: wrap; }
.meta { display: flex; justify-content: space-between; align-items: center; margin: .9rem 0 .4rem; }
.sort { display: flex; gap: .25rem; }
.sort button { font: inherit; font-size: .85rem; border: 1px solid var(--dt-line); background: none; color: var(--dt-text-dim); border-radius: 999px; padding: .25rem .7rem; cursor: pointer; }
.sort button.on { background: var(--dt-accent-soft); color: var(--dt-accent); border-color: var(--dt-accent); }
.empty { margin: 3rem 1rem; }
.songs { list-style: none; padding: 0; margin: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(16rem, 1fr)); gap: .5rem; }
.item { width: 100%; text-align: left; display: flex; flex-direction: column; gap: .1rem; background: var(--dt-surface); border: 1px solid var(--dt-line); border-radius: 14px; padding: .65rem .9rem; cursor: pointer; font: inherit; color: var(--dt-text); }
.item:hover { border-color: var(--dt-accent); }
.row { position: relative; }
.row .item { padding-right: 5rem; }
.lists-pick { position: absolute; top: calc(50% - 1.1rem); right: 2.7rem; }
.songs.ordered { grid-template-columns: 1fr; }
.row .item { padding-left: 2.6rem; }
.songs.ordered .item { padding-left: 5.4rem; }
.tick { position: absolute; top: 50%; left: .8rem; transform: translateY(-50%); width: 1.15rem; height: 1.15rem; margin: 0; accent-color: var(--dt-accent); z-index: 1; cursor: pointer; }
.row.ticked .item { border-color: var(--dt-accent); background: var(--dt-accent-soft); }
.bulk { display: flex; flex-wrap: wrap; align-items: center; gap: .4rem; margin: 0 0 .6rem; }
.tick-all { display: inline-flex; align-items: center; gap: .5rem; padding: 0 .8rem; min-height: 2.2rem; cursor: pointer; font-size: .9rem; color: var(--dt-text-dim); }
.tick-all input { width: 1.15rem; height: 1.15rem; margin: 0; accent-color: var(--dt-accent); }
.menu-wrap { position: relative; }
.menu { position: absolute; top: calc(100% + .3rem); left: 0; z-index: 20; min-width: 14rem; display: flex; flex-direction: column; gap: .2rem; padding: .5rem; }
.menu-item { text-align: left; font: inherit; background: none; border: 0; border-radius: 8px; padding: .45rem .6rem; color: var(--dt-text); cursor: pointer; }
.menu-item:hover { background: var(--dt-accent-soft); }
.menu-new { display: flex; gap: .3rem; margin-top: .3rem; }
.menu-new input { flex: 1; min-width: 0; }
.row.dragging .item { border-color: var(--dt-accent); box-shadow: var(--dt-shadow); }
.handle { position: absolute; top: 50%; left: 2.6rem; transform: translateY(-50%); z-index: 1; width: 2.4rem; height: 2.4rem; border: 0; border-radius: 10px; background: var(--dt-surface-2); color: var(--dt-text-dim); font-size: 1.3rem; cursor: grab; touch-action: none; }
.handle:active { cursor: grabbing; }
.lists { display: flex; flex-wrap: wrap; gap: .3rem; margin: 0 0 .6rem; }
.lists button { font: inherit; font-size: .85rem; border: 1px solid var(--dt-line); background: none; color: var(--dt-text-dim); border-radius: 999px; padding: .25rem .7rem; cursor: pointer; }
.lists button.on { background: var(--dt-accent-soft); color: var(--dt-accent); border-color: var(--dt-accent); }
.lists button.del { border-style: dashed; }
.star { position: absolute; top: 50%; right: .4rem; transform: translateY(-50%); width: 2.2rem; height: 2.2rem; border: 0; background: none; font-size: 1.35rem; line-height: 1; color: var(--dt-text-dim); cursor: pointer; border-radius: 999px; }
.star:hover { background: var(--dt-accent-soft); }
.star.on { color: #e0a800; }
.t { font-weight: 700; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.a { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
</style>
