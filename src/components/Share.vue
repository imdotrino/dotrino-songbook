<script setup>
// Compartir cerca y Recibir (docs/compartir.md). Recibir enseña tu tarjeta como QR y espera;
// Compartir escanea la del otro y le manda lo elegido, sellado. La conexión con el transporte
// solo está abierta mientras esta ventana lo está.
import '@dotrino/qr'
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { state, shareScope, acceptShare, toast } from '../state.js'
import { t, lang, errorText } from '../i18n.js'
import { buildShare } from '../lib/share.js'
import { openLink, closeLink, myCard, readCard, listen, sendShare } from '../services/share.js'
import { getIdentity } from '../services/identity.js'

const mode = computed(() => state.share?.mode)
const scope = computed(() => (mode.value === 'send' ? shareScope(state.share?.songId || null, state.share?.songIds || null) : null))

/** 'connecting' | 'ready' | 'sending' | 'sent' | 'error' */
const status = ref('connecting')
const error = ref('')
const card = ref('')
/** @type {import('vue').Ref<{ share: import('../lib/share.js').SharePayload } | null>} */
const offer = ref(null)
const progress = ref(/** @type {{ got: number, of: number } | null} */ (null))
const sentTo = ref('')
const accepting = ref(false)
/** @type {import('vue').Ref<any>} */
const scanner = ref(null)
/** @type {import('@dotrino/proxy-client').WebSocketProxyClient | null} */
let client = null
/** @type {(() => void) | null} */
let unlisten = null

onMounted(async () => {
  try {
    client = await openLink()
    if (mode.value === 'receive') {
      card.value = await myCard()
      unlisten = listen(client, {
        onShare: (share) => { progress.value = null; offer.value = { share } },
        onProgress: (got, of) => { progress.value = { got, of } },
      })
    }
    status.value = 'ready'
  } catch (e) {
    console.error('[songbook] share link:', e)
    fail(e)
  }
})
onBeforeUnmount(() => {
  unlisten?.()
  closeLink()
})

/** @param {unknown} e */
function fail (e) {
  status.value = 'error'
  const code = /** @type {{ code?: string }} */ (e)?.code
  error.value = code && code.startsWith('share-') ? t('share.errors.' + code) : errorText(e)
}

function close () {
  state.share = null
}

function scan () {
  if (scanner.value) scanner.value.open = true
}

/** @param {CustomEvent<{ text: string }>} e */
function onScanned (e) {
  if (scanner.value) scanner.value.open = false
  sendTo(e.detail.text)
}

/** @param {string} text la tarjeta leída del QR */
async function sendTo (text) {
  const who = readCard(text)
  if (!who) { fail({ code: 'share-bad-card' }); return }
  if (!client || !scope.value) return
  status.value = 'sending'
  error.value = ''
  try {
    const id = await getIdentity()
    let nick = ''
    try { nick = (await id.currentProfile())?.name || id.me?.nickname || '' } catch (err) { console.warn('[songbook] profile name:', err) }
    const s = scope.value
    await sendShare(client, who.publickey, buildShare({ nick, songs: s.songs, lists: s.lists }))
    sentTo.value = who.nickname
    status.value = 'sent'
  } catch (e) {
    console.error('[songbook] share send:', e)
    fail(e)
  }
}

async function accept () {
  if (!offer.value) return
  accepting.value = true
  try {
    const r = await acceptShare(offer.value.share)
    toast(t('share.merged', { added: r.added, skipped: r.skipped }))
    offer.value = null
  } catch (e) {
    console.error('[songbook] share accept:', e)
    toast(errorText(e), 'error')
  } finally {
    accepting.value = false
  }
}

const offerText = computed(() => {
  const sh = offer.value?.share
  if (!sh) return ''
  const nick = sh.nick || t('share.someone')
  const songs = sh.songs.length === 1
    ? t('share.offerOne', { nick, title: sh.songs[0].title })
    : t('share.offer', { nick, count: sh.songs.length })
  return sh.lists.length ? `${songs} ${t('share.offerLists', { count: sh.lists.length })}` : songs
})

const what = computed(() => {
  const s = scope.value
  if (!s) return ''
  if (s.kind === 'song') return t('share.whatSong', { title: s.name })
  if (s.kind === 'list') return t('share.whatList', { name: s.name, count: s.songs.length })
  if (s.kind === 'starred') return t('share.whatStarred', { count: s.songs.length })
  if (s.kind === 'selection') return t('share.whatSelection', { count: s.songs.length })
  return t('share.whatAll', { count: s.songs.length })
})
</script>

<template>
  <div class="share-back" data-testid="share" @click.self="close">
    <section class="share card" role="dialog" aria-modal="true" :aria-label="mode === 'receive' ? t('share.receiveTitle') : t('share.sendTitle')">
      <header class="row">
        <h2>{{ mode === 'receive' ? t('share.receiveTitle') : t('share.sendTitle') }}</h2>
        <button class="btn small-btn" data-testid="share-close" @click="close">{{ t('share.close') }}</button>
      </header>

      <template v-if="mode === 'receive'">
        <p class="muted">{{ t('share.receiveHint') }}</p>
        <div class="qr">
          <dotrino-qr v-if="card" :value="card" size="220" data-testid="share-card" :data-card="card"></dotrino-qr>
        </div>
        <p v-if="status === 'connecting'" class="muted center" role="status">{{ t('share.connecting') }}</p>
        <p v-else-if="status === 'ready' && !offer" class="muted center" role="status" data-testid="share-waiting">
          {{ progress ? t('share.receiving', { got: progress.got, of: progress.of }) : t('share.waiting') }}
        </p>
        <div v-if="offer" class="offer" data-testid="share-offer">
          <p data-testid="share-offer-text">{{ offerText }}</p>
          <p class="small muted">{{ t('share.offerHint') }}</p>
          <div class="row end">
            <button class="btn" :disabled="accepting" data-testid="share-reject" @click="offer = null">{{ t('share.reject') }}</button>
            <button class="btn primary" :disabled="accepting" data-testid="share-accept" @click="accept">{{ t('share.accept') }}</button>
          </div>
        </div>
      </template>

      <template v-else>
        <p data-testid="share-what">{{ what }}</p>
        <p class="muted">{{ t('share.sendHint') }}</p>
        <p v-if="status === 'connecting'" class="muted center" role="status">{{ t('share.connecting') }}</p>
        <p v-else-if="status === 'sending'" class="muted center" role="status" data-testid="share-sending">{{ t('share.sending') }}</p>
        <p v-else-if="status === 'sent'" class="center ok" role="status" data-testid="share-sent">{{ t('share.sent', { nick: sentTo || t('share.someone') }) }}</p>
        <div class="row center-row">
          <button class="btn primary" :disabled="status === 'connecting' || status === 'sending' || !scope?.songs.length" data-testid="share-scan" @click="scan">
            {{ status === 'sent' ? t('share.scanAgain') : t('share.scan') }}
          </button>
        </div>
        <dotrino-qr-scan ref="scanner" :lang="lang" data-testid="share-scanner" @dotrino-qr-scanned="onScanned" @dotrino-qr-cancelled="scanner && (scanner.open = false)"></dotrino-qr-scan>
      </template>

      <p v-if="status === 'error'" class="err" role="alert" data-testid="share-error">{{ error }}</p>
    </section>
  </div>
</template>

<style scoped>
.share-back { position: fixed; inset: 0; z-index: 40; display: flex; align-items: center; justify-content: center; background: rgb(0 0 0 / .3); padding: 1rem; }
.share { width: min(100%, 28rem); max-height: 92vh; overflow: auto; display: flex; flex-direction: column; gap: .8rem; }
.row { display: flex; justify-content: space-between; align-items: center; gap: .5rem; }
.row h2 { margin: 0; }
.row.end { justify-content: flex-end; }
.center-row { justify-content: center; }
.small-btn { padding: .4rem .9rem; font-size: .9rem; }
.qr { display: flex; justify-content: center; min-height: 14rem; }
.center { text-align: center; }
.offer { border: 1px solid var(--dt-accent); border-radius: 14px; padding: .8rem; background: var(--dt-accent-soft); }
.offer p { margin: 0 0 .5rem; }
.ok { color: var(--dt-accent); font-weight: 700; }
.err { color: var(--dt-error); margin: 0; }
</style>
