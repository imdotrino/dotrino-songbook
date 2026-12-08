<script setup>
import { ref, computed, onMounted, onBeforeUnmount } from 'vue'
import '@dotrino/topbar'
import { useBackLayer } from '@dotrino/nav/vue'
import { lang, setLang, t, errorText } from './i18n.js'
import { state, boot, openSong, reviewText, reviewDraft, toast } from './state.js'
import { getIdentity } from './services/identity.js'
import { getReputation } from './services/reputation.js'
import { getStore } from './services/store.js'
import { onExtensionPresent, onImportReady, takePending } from './lib/extension.js'
import { parseAnyPage } from './lib/sources.js'
import Library from './components/Library.vue'
import SongView from './components/SongView.vue'
import Editor from './components/Editor.vue'
import WebSearch from './components/WebSearch.vue'
import Tuner from './components/Tuner.vue'
import Share from './components/Share.vue'

/** @type {import('vue').Ref<any>} */
const topbar = ref(null)

// «Volver» (botón, gesto, atrás del navegador): de cualquier pantalla a la lista, y del
// editor de una canción que ya existía, a la canción.
const away = computed({
  get: () => state.view !== 'library',
  set: (v) => { if (!v) { state.view = 'library'; state.draft = null } },
})
useBackLayer(away)
const editingExisting = computed({
  get: () => state.view === 'edit' && !!state.draft?.id,
  set: (v) => {
    if (v || !state.draft?.id) return
    const id = state.draft.id
    state.draft = null
    openSong(id)
  },
})
useBackLayer(editingExisting)
// El afinador se cierra con «volver» sin salir de la pantalla de debajo.
const tunerOpen = computed({ get: () => state.tuner, set: (v) => { if (!v) state.tuner = false } })
useBackLayer(tunerOpen)
const shareOpen = computed({ get: () => !!state.share, set: (v) => { if (!v) state.share = null } })
useBackLayer(shareOpen)

/** @param {CustomEvent<{ lang: string }>} e */
function onLang (e) {
  setLang(e.detail.lang)
}

function mountedTopbar () {
  if (!topbar.value) throw new Error('topbar is not mounted')
  return topbar.value
}

// Lo que el usuario mandó con el botón de la extensión.
async function receiveFromExtension () {
  try {
    const page = await takePending()
    if (!page) return
    const song = parseAnyPage(page.html, page.url)
    if (!song) { toast(t('web.cantRead'), 'error'); return }
    reviewDraft({ title: song.title, artist: song.artist, key: song.key, body: song.body, source: page.url })
    toast(t('web.imported'))
  } catch (e) {
    console.error('[songbook] extension import:', e)
    toast(errorText(e), 'error')
  }
}

// Lo que llega compartido desde otra app (share_target del manifiesto).
function receiveShare () {
  const p = new URLSearchParams(location.search)
  // El navegador pone los campos compartidos como parámetros de la dirección.
  if (!p.has('text') && !p.has('url') && !p.has('title')) return
  history.replaceState(history.state, '', location.pathname)
  const text = (p.get('text') || '').trim()
  const url = p.get('url') || (/^https?:\/\/\S+$/.test(text) ? text : '')
  if (text && text !== url) { reviewText(text, p.get('title') || ''); return }
  if (url) toast(t('share.onlyUrl'), 'error')
  reviewDraft({ title: p.get('title') || '', artist: '', body: '', source: url || undefined })
}

/** @type {Array<() => unknown>} */
const offs = []

onMounted(async () => {
  getIdentity().then(async (id) => {
    const tb = mountedTopbar()
    tb.identity = id
    id.onVault?.((/** @type {any} */ e) => { if (e?.phase === 'account-removed') location.reload() })
    tb.reputation = await getReputation()
  }).catch((e) => console.error('[songbook] topbar identity:', e))
  getStore().then((store) => { mountedTopbar().store = store })
    .catch((e) => console.error('[songbook] topbar store:', e))

  await boot()
  if (state.bootError) return
  receiveShare()
  const fromExtension = new URLSearchParams(location.search).get('import') === 'extension'
  if (fromExtension) history.replaceState(history.state, '', location.pathname)
  offs.push(onImportReady(receiveFromExtension))
  if (fromExtension) {
    let done = false
    offs.push(onExtensionPresent(() => { if (!done) { done = true; receiveFromExtension() } }))
  }
})

onBeforeUnmount(() => { for (const off of offs) off() })
</script>

<template>
  <dotrino-topbar
    ref="topbar"
    :brand="t('app')"
    icon="./icon.svg"
    support-repo="imdotrino/dotrino-songbook"
    support-discord="https://discord.gg/D648uq7cth"
    profile theme
    @dotrino-lang="onLang"
  >
    <dotrino-install slot="end" class="cc-install sm" :lang="lang"></dotrino-install>
  </dotrino-topbar>

  <main class="main">
    <p v-if="state.booting" class="muted center">{{ t('boot.loading') }}</p>

    <div v-else-if="state.bootError" class="card error-card" role="alert">
      <p>{{ errorText(state.bootError) }}</p>
      <button class="btn" data-testid="boot-retry" @click="boot">{{ t('boot.retry') }}</button>
    </div>

    <template v-else>
      <Library v-if="state.view === 'library'" />
      <SongView v-else-if="state.view === 'song'" />
      <Editor v-else-if="state.view === 'edit'" />
      <WebSearch v-else-if="state.view === 'web'" />
    </template>
  </main>

  <Tuner v-if="state.tuner" />
  <Share v-if="state.share" />

  <div v-if="state.toast" class="toast" :class="state.toast.kind" role="status" data-testid="toast">{{ state.toast.message }}</div>
</template>
