<script setup>
// Tus canciones: filtrar, ordenar, crear, importar y buscar en internet.
import { computed, ref } from 'vue'
import { state, openSong, startEdit, importFiles, patchSong } from '../state.js'
import { t } from '../i18n.js'

/** @param {string} s */
const fold = (s) => s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase()

const list = computed(() => {
  const q = fold(state.filter.trim())
  const rows = q
    ? state.songs.filter((s) => fold(`${s.title} ${s.artist}`).includes(q) || fold(s.body).includes(q))
    : state.songs.slice()
  const key = state.sort === 'artist'
    ? (/** @type {import('../lib/repo.js').Song} */ s) => fold(`${s.artist || '~'} ${s.title}`)
    : (/** @type {import('../lib/repo.js').Song} */ s) => fold(s.title)
  const stars = state.sort === 'star'
  return rows.sort((a, b) => (stars ? Number(!!b.star) - Number(!!a.star) : 0) || key(a).localeCompare(key(b)))
})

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

function searchWeb () {
  state.webQuery = state.filter.trim()
  state.view = 'web'
}
</script>

<template>
  <section class="library" data-testid="library">
    <div class="bar">
      <input v-model="state.filter" type="search" :placeholder="t('library.filter')" :aria-label="t('library.filter')" data-testid="library-filter" />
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
      <div class="sort" role="group">
        <button :class="{ on: state.sort === 'title' }" @click="state.sort = 'title'">{{ t('library.byTitle') }}</button>
        <button :class="{ on: state.sort === 'artist' }" @click="state.sort = 'artist'">{{ t('library.byArtist') }}</button>
        <button :class="{ on: state.sort === 'star' }" data-testid="sort-star" @click="state.sort = 'star'">★ {{ t('library.byStar') }}</button>
      </div>
    </div>

    <p v-if="!state.songs.length" class="muted center empty">{{ t('library.empty') }}</p>
    <p v-else-if="!list.length" class="muted center empty">{{ t('library.none') }}</p>

    <ul class="songs">
      <li v-for="s in list" :key="s.id" class="row">
        <button class="item" data-testid="song-item" :data-song-id="s.id" @click="openSong(s.id)">
          <span class="t">{{ s.title }}</span>
          <span class="a muted small">{{ s.artist || t('library.noArtist') }}</span>
        </button>
        <button type="button" class="star" :class="{ on: s.star }" :aria-pressed="!!s.star" :aria-label="t('library.star')" :title="t('library.star')"
          data-testid="song-star" @click="patchSong(s.id, { star: !s.star || undefined })">{{ s.star ? '★' : '☆' }}</button>
      </li>
    </ul>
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
.row .item { padding-right: 2.6rem; }
.star { position: absolute; top: 50%; right: .4rem; transform: translateY(-50%); width: 2.2rem; height: 2.2rem; border: 0; background: none; font-size: 1.35rem; line-height: 1; color: var(--dt-text-dim); cursor: pointer; border-radius: 999px; }
.star:hover { background: var(--dt-accent-soft); }
.star.on { color: #e0a800; }
.t { font-weight: 700; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.a { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
</style>
