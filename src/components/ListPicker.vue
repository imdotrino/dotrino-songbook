<script setup>
// El desplegable de listas de una canción: marcar en cuáles está (varias) y crear una nueva.
import { computed, ref, nextTick } from 'vue'
import { state, createList, toggleSongList } from '../state.js'
import { t } from '../i18n.js'

const props = defineProps({ songId: { type: String, required: true }, align: { type: String, default: 'right' } })
const open = ref(false)
const name = ref('')
const input = ref(/** @type {HTMLInputElement | null} */ (null))
const song = computed(() => state.songs.find((s) => s.id === props.songId))
const inLists = computed(() => song.value?.lists?.filter((id) => state.lists.some((l) => l.id === id)) || [])

async function toggleOpen () {
  open.value = !open.value
  if (open.value && !state.lists.length) { await nextTick(); input.value?.focus() }
}

async function add () {
  const list = await createList(name.value)
  if (!list) return
  name.value = ''
  if (!inLists.value.includes(list.id)) await toggleSongList(props.songId, list.id)
}
</script>

<template>
  <span class="picker">
    <button type="button" class="lists-btn" :class="{ on: inLists.length }" :aria-expanded="open" aria-haspopup="true"
      :aria-label="t('lists.pick')" :title="t('lists.pick')" data-testid="song-lists" @click.stop="toggleOpen">
      <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path d="M3 6h12M3 12h12M3 18h8M18 15v6M15 18h6" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" /></svg>
      <span v-if="inLists.length" class="count">{{ inLists.length }}</span>
    </button>
    <div v-if="open" class="back" @click.stop="open = false"></div>
    <div v-if="open" class="menu" :class="align" role="group" :aria-label="t('lists.pick')" data-testid="song-lists-menu" @click.stop>
      <p v-if="!state.lists.length" class="small muted none">{{ t('lists.none') }}</p>
      <label v-for="l in state.lists" :key="l.id" class="opt">
        <input type="checkbox" :checked="inLists.includes(l.id)" :data-testid="'list-opt-' + l.name" @change="toggleSongList(songId, l.id)" />
        <span>{{ l.name }}</span>
      </label>
      <form class="new" @submit.prevent="add">
        <input ref="input" v-model="name" type="text" maxlength="60" :placeholder="t('lists.newPlaceholder')" :aria-label="t('lists.newPlaceholder')" data-testid="list-new-name" />
        <button class="btn small-btn" type="submit" :disabled="!name.trim()" data-testid="list-new-add">{{ t('lists.add') }}</button>
      </form>
    </div>
  </span>
</template>

<style scoped>
.picker { position: relative; display: inline-flex; }
.lists-btn { position: relative; width: 2.2rem; height: 2.2rem; display: grid; place-items: center; border: 0; background: none; color: var(--dt-text-dim); cursor: pointer; border-radius: 999px; }
.lists-btn:hover { background: var(--dt-accent-soft); }
.lists-btn.on { color: var(--dt-accent); }
.count { position: absolute; top: .05rem; right: .05rem; min-width: 1rem; height: 1rem; padding: 0 .2rem; border-radius: 999px; background: var(--dt-accent); color: var(--dt-accent-ink); font-size: .65rem; line-height: 1rem; font-weight: 700; }
.back { position: fixed; inset: 0; z-index: 29; }
.menu { position: absolute; top: calc(100% + .25rem); right: 0; z-index: 30; min-width: 14rem; max-width: 80vw; display: flex; flex-direction: column; gap: .2rem; padding: .5rem; border: 1px solid var(--dt-line); border-radius: 12px; background: var(--dt-surface); box-shadow: 0 6px 20px rgb(0 0 0 / .15); text-align: left; }
.menu.left { right: auto; left: 0; }
.opt { display: flex; align-items: center; gap: .5rem; padding: .35rem .4rem; border-radius: 8px; cursor: pointer; }
.opt:hover { background: var(--dt-accent-soft); }
.none { margin: .2rem .4rem .4rem; }
.new { display: flex; gap: .35rem; margin-top: .3rem; padding-top: .45rem; border-top: 1px solid var(--dt-line); }
.new input { flex: 1; min-width: 0; font: inherit; font-size: .9rem; padding: .35rem .55rem; border: 1px solid var(--dt-line); border-radius: 10px; background: var(--dt-surface-2); color: var(--dt-text); }
.small-btn { padding: .35rem .8rem; font-size: .85rem; }
</style>
