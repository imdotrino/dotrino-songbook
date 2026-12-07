<script setup>
// Tus canciones: filtrar, ordenar, crear, importar y buscar en internet.
import SearchField from './SearchField.vue'
import ListPicker from './ListPicker.vue'
import { computed, ref, watch } from 'vue'
import { state, openSong, startEdit, importFiles, patchSong, setListFilter, deleteList, visibleSongs, reorderList } from '../state.js'
import { t } from '../i18n.js'

const list = computed(() => visibleSongs())

// —— Ordenar una lista arrastrando ——
// Con el filtro de una lista, «Ordenar» enseña sus canciones en una columna con un asa: se
// arrastran (ratón o dedo) o se mueven con las flechas del teclado sobre el asa. Se guarda al soltar.
const ordering = ref(false)
/** @type {import('vue').Ref<string[]>} */
const order = ref([])
const orderRows = computed(() => order.value.map((id) => state.songs.find((s) => s.id === id)).filter((s) => !!s))
/** @type {import('vue').Ref<HTMLUListElement | null>} */
const orderList = ref(null)
const dragging = ref(/** @type {string | null} */ (null))
watch(() => state.listFilter, () => { ordering.value = false })

function startOrdering () {
  order.value = visibleSongs({ ignoreQuery: true }).map((s) => s.id)
  ordering.value = true
}
function stopOrdering () {
  ordering.value = false
}
/** @param {PointerEvent} e @param {string} id */
function grab (e, id) {
  e.preventDefault()
  ;(/** @type {HTMLElement} */ (e.currentTarget)).setPointerCapture(e.pointerId)
  dragging.value = id
}
/** @param {PointerEvent} e */
function drag (e) {
  if (!dragging.value || !orderList.value) return
  const rows = [...orderList.value.querySelectorAll('li')]
  let to = rows.length - 1
  for (let i = 0; i < rows.length; i++) {
    const r = rows[i].getBoundingClientRect()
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
  move(id, order.value.indexOf(id) + d)
  save()
}
function save () {
  if (state.listFilter) reorderList(state.listFilter, order.value)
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
      </div>
      <input ref="fileInput" type="file" multiple hidden accept=".zip,.sccrd,.cho,.chopro,.chordpro,.pro,.crd,.txt" data-testid="import-input" @change="onFiles" />
    </div>

    <div v-if="state.songs.length" class="meta">
      <span class="muted small">{{ t('library.count', { count: list.length }) }}</span>
      <div v-if="current" class="sort">
        <button :class="{ on: ordering }" :aria-pressed="ordering" data-testid="list-reorder" @click="ordering ? stopOrdering() : startOrdering()">
          {{ ordering ? t('lists.doneOrdering') : t('lists.order') }}
        </button>
      </div>
      <div v-else class="sort" role="group">
        <button :class="{ on: state.sort === 'title' }" @click="state.sort = 'title'">{{ t('library.byTitle') }}</button>
        <button :class="{ on: state.sort === 'artist' }" @click="state.sort = 'artist'">{{ t('library.byArtist') }}</button>
        <button :class="{ on: state.sort === 'star' }" data-testid="sort-star" @click="state.sort = 'star'">★ {{ t('library.byStar') }}</button>
      </div>
    </div>

    <div v-if="state.lists.length" class="lists" role="group" :aria-label="t('lists.filter')" data-testid="list-filter">
      <button :class="{ on: !state.listFilter }" @click="setListFilter(null)">{{ t('lists.all') }}</button>
      <button v-for="l in state.lists" :key="l.id" :class="{ on: state.listFilter === l.id }" :data-testid="'list-filter-' + l.name" @click="setListFilter(l.id)">{{ l.name }}</button>
      <button v-if="current" class="del" data-testid="list-delete" @click="confirmingList = true">{{ t('lists.delete') }}</button>
    </div>

    <p v-if="!state.songs.length" class="muted center empty">{{ t('library.empty') }}</p>
    <p v-else-if="!list.length" class="muted center empty">{{ t('library.none') }}</p>

    <template v-if="ordering">
      <p class="small muted">{{ t('lists.orderHint') }}</p>
      <ul ref="orderList" class="order" data-testid="list-order">
        <li v-for="s in orderRows" :key="s.id" class="order-row" :class="{ dragging: dragging === s.id }" :data-song-id="s.id">
          <button type="button" class="handle" :aria-label="t('lists.dragHandle', { title: s.title })" :title="t('lists.dragHandle', { title: s.title })"
            data-testid="list-handle" @pointerdown="grab($event, s.id)" @pointermove="drag" @pointerup="drop" @pointercancel="drop" @keydown="keyMove($event, s.id)">⠿</button>
          <span class="t">{{ s.title }}</span>
          <span class="a muted small">{{ s.artist || t('library.noArtist') }}</span>
        </li>
      </ul>
    </template>

    <ul v-else class="songs">
      <li v-for="s in list" :key="s.id" class="row">
        <button class="item" data-testid="song-item" :data-song-id="s.id" @click="openSong(s.id)">
          <span class="t">{{ s.title }}</span>
          <span class="a muted small">{{ s.artist || t('library.noArtist') }}</span>
        </button>
        <ListPicker class="lists-pick" :song-id="s.id" />
        <button type="button" class="star" :class="{ on: s.star }" :aria-pressed="!!s.star" :aria-label="t('library.star')" :title="t('library.star')"
          data-testid="song-star" @click="patchSong(s.id, { star: !s.star || undefined })">{{ s.star ? '★' : '☆' }}</button>
      </li>
    </ul>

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
.order { list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: .4rem; }
.order-row { display: grid; grid-template-columns: auto 1fr; grid-template-rows: auto auto; column-gap: .6rem; align-items: center; background: var(--dt-surface); border: 1px solid var(--dt-line); border-radius: 14px; padding: .45rem .8rem .45rem .4rem; }
.order-row .a { grid-column: 2; }
.order-row.dragging { border-color: var(--dt-accent); box-shadow: var(--dt-shadow); }
.handle { grid-row: span 2; width: 2.4rem; height: 2.4rem; border: 0; border-radius: 10px; background: var(--dt-surface-2); color: var(--dt-text-dim); font-size: 1.3rem; cursor: grab; touch-action: none; }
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
