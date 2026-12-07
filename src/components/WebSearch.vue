<script setup>
// Buscar una canción en Cifra Club, Ultimate Guitar y LaCuerda a la vez, y traerla.
// Lo descarga la extensión desde tu navegador; la app solo lee lo que llega.
import SearchField from './SearchField.vue'
import { ref, onMounted, onBeforeUnmount } from 'vue'
import { state, reviewDraft, startEdit, toast } from '../state.js'
import { SOURCES, parseAnyPage } from '../lib/sources.js'
import { extensionPresent, onExtensionPresent, fetchPage } from '../lib/extension.js'
import { t, errorText } from '../i18n.js'

const EXTENSION_ZIP = `./extension/songbook-extension-${__EXTENSION_VERSION__}.zip`

const hasExt = ref(!!extensionPresent())
const off = onExtensionPresent(() => { hasExt.value = true })
onBeforeUnmount(() => { off() })

/** @typedef {{ id: string, name: string, busy: boolean, hits: import('../lib/sources.js').Hit[], error: string }} Group */
/** @type {import('vue').Ref<Group[]>} */
const groups = ref([])
const opening = ref('')

async function search () {
  const q = state.webQuery.trim()
  if (!q || !hasExt.value) return
  groups.value = SOURCES.map((s) => ({ id: s.id, name: s.name, busy: true, hits: [], error: '' }))
  await Promise.all(SOURCES.map(async (s, i) => {
    const g = groups.value[i]
    try {
      const page = await fetchPage(s.searchUrl(q))
      g.hits = s.parseSearch(page.text, q).slice(0, 15)
    } catch (e) {
      console.warn(`[songbook] search ${s.id}:`, e)
      g.error = t('web.failed', { code: /** @type {any} */ (e)?.status || /** @type {any} */ (e)?.code || '?' })
    } finally {
      g.busy = false
    }
  }))
}

/** @param {import('../lib/sources.js').Hit} hit */
async function open (hit) {
  opening.value = hit.url
  try {
    const page = await fetchPage(hit.url)
    const song = parseAnyPage(page.text, page.url)
    if (!song) { toast(t('web.cantRead'), 'error'); return }
    reviewDraft({ title: song.title || hit.title, artist: song.artist || hit.artist, key: song.key, body: song.body, source: page.url })
  } catch (e) {
    toast(errorText(e), 'error')
  } finally {
    opening.value = ''
  }
}

onMounted(() => { if (state.webQuery.trim()) search() })
</script>

<template>
  <section class="web" data-testid="web">
    <form class="bar" @submit.prevent="search">
      <SearchField v-model="state.webQuery" :placeholder="t('web.placeholder')" :disabled="!hasExt" testid="web-query" @cleared="groups = []" />
      <button class="btn primary" type="submit" :disabled="!hasExt" data-testid="web-go">{{ t('web.search') }}</button>
    </form>

    <div v-if="!hasExt" class="card noext" data-testid="web-no-extension">
      <p>{{ t('web.needExtension') }}</p>
      <p><a :href="EXTENSION_ZIP" download>{{ t('web.download') }}</a></p>
      <p class="muted small">{{ t('web.orPaste') }}</p>
      <button class="btn" @click="startEdit()">{{ t('web.pasteNew') }}</button>
    </div>

    <div v-for="g in groups" :key="g.id" class="group" :data-source="g.id">
      <h2>{{ g.name }}</h2>
      <p v-if="g.busy" class="muted small">{{ t('web.searching') }}</p>
      <p v-else-if="g.error" class="muted small">{{ g.error }}</p>
      <p v-else-if="!g.hits.length" class="muted small">{{ t('web.none') }}</p>
      <ul>
        <li v-for="h in g.hits" :key="h.url">
          <button class="hit" :disabled="!!opening" data-testid="web-hit" @click="open(h)">
            <span class="t">{{ h.title }}</span>
            <span class="muted small">{{ h.artist }}<template v-if="h.detail"> · {{ h.detail }}</template></span>
            <span v-if="opening === h.url" class="small">{{ t('web.opening') }}</span>
          </button>
        </li>
      </ul>
    </div>
  </section>
</template>

<style scoped>
.bar { display: flex; gap: .5rem; }
.bar input { flex: 1; }
.noext { margin-top: 1rem; display: flex; flex-direction: column; gap: .5rem; align-items: flex-start; }
.group { margin-top: 1.2rem; }
.group h2 { font-size: 1rem; color: var(--dt-accent); }
ul { list-style: none; padding: 0; margin: 0; display: flex; flex-direction: column; gap: .35rem; }
.hit { width: 100%; text-align: left; display: flex; flex-direction: column; background: var(--dt-surface); border: 1px solid var(--dt-line); border-radius: 12px; padding: .5rem .8rem; font: inherit; color: var(--dt-text); cursor: pointer; }
.hit:hover:not(:disabled) { border-color: var(--dt-accent); }
.t { font-weight: 700; }
</style>
