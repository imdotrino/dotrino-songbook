<script setup>
// Una canción: acordes sobre la letra, transponer, instrumento, diagramas y desplazamiento solo.
import { computed, ref, onBeforeUnmount, watch } from 'vue'
import { state, currentSong, patchSong, editSong, deleteSong, setPrefs } from '../state.js'
import { parseSong, transposer, displayKey } from '../lib/song.js'
import { INSTRUMENT_IDS } from '../lib/voicing.js'
import { t } from '../i18n.js'
import ChordDiagram from './ChordDiagram.vue'

const song = computed(() => currentSong())
const parsed = computed(() => parseSong(song.value?.body || ''))
const semis = computed(() => song.value?.transpose || 0)
const tr = computed(() => transposer(parsed.value.chords, semis.value))
const chords = computed(() => parsed.value.chords.map((c) => tr.value(c)))
const key = computed(() => displayKey(song.value?.key, parsed.value.chords, semis.value))
const instrument = computed(() => song.value?.instrument || state.prefs.instrument)
// Las digitaciones propias valen para el instrumento con el que se guardaron.
const grips = computed(() => (song.value?.instrument === instrument.value ? song.value?.grips || [] : []))

/** @param {number} d */
function transpose (d) {
  if (!song.value) return
  let n = semis.value + d
  if (n > 6) n -= 12
  if (n < -5) n += 12
  if (d === 0) n = 0
  patchSong(song.value.id, { transpose: n })
}

/** @param {Event} e */
function pickInstrument (e) {
  const v = /** @type {HTMLSelectElement} */ (e.target).value
  if (!song.value) return
  patchSong(song.value.id, { instrument: v })
  setPrefs({ instrument: v })
}

/** @param {number} d */
function font (d) {
  const v = Math.round(Math.min(2, Math.max(0.7, state.prefs.fontScale + d)) * 10) / 10
  setPrefs({ fontScale: v })
}

// —— Desplazamiento solo ——
const playing = ref(false)
const speed = computed(() => song.value?.speed || 3)
/** @type {number | null} */
let raf = null
let last = 0
let carry = 0
/** @type {WakeLockSentinel | null} */
let wake = null

/** px por segundo según la velocidad 1-10. */
const pxPerSecond = computed(() => 6 + speed.value * 7)

/** @param {number} now */
function step (now) {
  const dt = last ? (now - last) / 1000 : 0
  last = now
  carry += pxPerSecond.value * dt
  const whole = Math.floor(carry)
  if (whole >= 1) {
    carry -= whole
    const el = document.scrollingElement || document.documentElement
    const before = el.scrollTop
    window.scrollBy(0, whole)
    if (el.scrollTop === before && el.scrollTop + innerHeight >= el.scrollHeight - 2) { stop(); return }
  }
  raf = requestAnimationFrame(step)
}

async function play () {
  playing.value = true
  last = 0
  carry = 0
  raf = requestAnimationFrame(step)
  // La pantalla no se apaga mientras tocas.
  try { wake = await navigator.wakeLock?.request('screen') ?? null } catch { wake = null }
}

function stop () {
  playing.value = false
  if (raf !== null) cancelAnimationFrame(raf)
  raf = null
  wake?.release().catch(() => {})
  wake = null
}

function toggle () {
  if (playing.value) stop()
  else play()
}

/** @param {number} d */
function changeSpeed (d) {
  if (!song.value) return
  patchSong(song.value.id, { speed: Math.min(10, Math.max(1, speed.value + d)) })
}

watch(() => state.currentId, () => stop())
onBeforeUnmount(stop)

// —— Diagrama al tocar un acorde de la letra ——
/** @type {import('vue').Ref<string | null>} */
const popChord = ref(null)
/** @param {string} c */
function showChord (c) {
  popChord.value = popChord.value === c ? null : c
}

// —— Eliminar con diálogo propio (nada de confirm()) ——
const confirming = ref(false)
</script>

<template>
  <article v-if="song" class="song" :style="{ '--scale': state.prefs.fontScale }" data-testid="song-view" :data-song-id="song.id">
    <header class="head">
      <div>
        <h1 class="title">{{ song.title }}</h1>
        <p v-if="song.artist" class="artist muted">{{ song.artist }}</p>
      </div>
      <div class="head-actions">
        <button class="btn small-btn" data-testid="song-edit" @click="editSong(song)">{{ t('song.edit') }}</button>
        <button class="btn small-btn danger" data-testid="song-remove" @click="confirming = true">{{ t('song.remove') }}</button>
      </div>
    </header>

    <div class="controls card">
      <div class="group" role="group" :aria-label="t('song.transpose')">
        <button class="icon-btn" :aria-label="t('song.down')" :title="t('song.down')" data-testid="transpose-down" @click="transpose(-1)">−</button>
        <button class="key" :title="t('song.reset')" data-testid="transpose-reset" @click="transpose(0)">
          <span class="muted small">{{ t('song.key') }}</span>
          <strong>{{ key || '—' }}</strong>
          <span v-if="semis" class="small">{{ semis > 0 ? '+' + semis : semis }}</span>
        </button>
        <button class="icon-btn" :aria-label="t('song.up')" :title="t('song.up')" data-testid="transpose-up" @click="transpose(1)">+</button>
      </div>

      <label class="group">
        <span class="sr-only">{{ t('song.instrument') }}</span>
        <select :value="instrument" data-testid="instrument" @change="pickInstrument">
          <option v-for="id in INSTRUMENT_IDS" :key="id" :value="id">{{ t('instruments.' + id) }}</option>
        </select>
      </label>

      <div class="group">
        <button class="icon-btn" :aria-label="t('song.smaller')" :title="t('song.smaller')" @click="font(-0.1)">A−</button>
        <button class="icon-btn" :aria-label="t('song.bigger')" :title="t('song.bigger')" @click="font(0.1)">A+</button>
      </div>

      <label class="group check">
        <input type="checkbox" :checked="state.prefs.diagrams" data-testid="toggle-diagrams" @change="setPrefs({ diagrams: !state.prefs.diagrams })" />
        {{ t('song.diagrams') }}
      </label>
    </div>

    <div v-if="state.prefs.diagrams && chords.length" class="strip" data-testid="chord-strip">
      <ChordDiagram v-for="c in chords" :key="c + instrument" :name="c" :instrument="instrument" :grips="grips" />
    </div>

    <div class="sheet" data-testid="song-sheet">
      <template v-for="(line, i) in parsed.lines" :key="i">
        <h3 v-if="line.kind === 'section'" class="section">{{ line.label }}</h3>
        <div v-else-if="line.kind === 'blank'" class="blank"></div>
        <pre v-else-if="line.kind === 'tab'" class="tab">{{ line.text }}</pre>
        <p v-else-if="line.kind === 'lyric'" class="lyric">{{ line.text }}</p>
        <p v-else class="pair" :class="{ only: line.kind === 'chords' }">
          <span v-for="(seg, j) in line.segments" :key="j" class="seg">
            <span v-if="seg.chord !== null" class="chord" :class="{ ann: seg.ann }">
              <button v-if="!seg.ann" type="button" class="chord-btn" @click="showChord(tr(seg.chord))">{{ tr(seg.chord) }}</button>
              <template v-else>{{ seg.chord }}</template>
            </span>
            <span v-else class="chord empty">&#8203;</span>
            <span class="text">{{ seg.text || (line.kind === 'pair' ? ' ' : '') }}</span>
          </span>
        </p>
      </template>
      <p v-if="song.source" class="source small muted">{{ t('song.source') }}: <a :href="song.source" target="_blank" rel="noopener noreferrer">{{ song.source }}</a></p>
    </div>

    <div v-if="popChord" class="pop" @click.self="popChord = null">
      <ChordDiagram :name="popChord" :instrument="instrument" :grips="grips" />
    </div>

    <div class="scroller" :class="{ on: playing }">
      <button class="icon-btn" :aria-label="t('song.slower')" :title="t('song.slower')" data-testid="speed-down" @click="changeSpeed(-1)">−</button>
      <button class="play" :aria-label="playing ? t('song.pause') : t('song.play')" :title="playing ? t('song.pause') : t('song.play')" data-testid="autoscroll" @click="toggle">
        <svg v-if="!playing" viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path d="M8 5v14l11-7z" fill="currentColor" /></svg>
        <svg v-else viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path d="M6 5h4v14H6zm8 0h4v14h-4z" fill="currentColor" /></svg>
      </button>
      <span class="speed small" data-testid="speed">{{ t('song.speed', { n: speed }) }}</span>
      <button class="icon-btn" :aria-label="t('song.faster')" :title="t('song.faster')" data-testid="speed-up" @click="changeSpeed(1)">+</button>
    </div>

    <div v-if="confirming" class="modal-back" @click.self="confirming = false">
      <div class="modal card" role="dialog" aria-modal="true">
        <h2>{{ t('song.removeTitle', { title: song.title }) }}</h2>
        <p>{{ t('song.removeBody') }}</p>
        <div class="row end">
          <button class="btn" @click="confirming = false">{{ t('song.cancel') }}</button>
          <button class="btn danger" data-testid="remove-confirm" @click="confirming = false; deleteSong(song.id)">{{ t('song.removeConfirm') }}</button>
        </div>
      </div>
    </div>
  </article>
</template>

<style scoped>
.song { padding-bottom: 6rem; font-size: calc(1rem * var(--scale, 1)); }
.head { display: flex; justify-content: space-between; align-items: flex-start; gap: 1rem; flex-wrap: wrap; }
.title { font-size: 1.4em; margin: 0; }
.artist { margin: 0; }
.head-actions { display: flex; gap: .5rem; }
.small-btn { padding: .4rem .9rem; font-size: .9rem; }
.controls { display: flex; flex-wrap: wrap; gap: .75rem 1.25rem; align-items: center; margin: .75rem 0; padding: .6rem .9rem; font-size: 1rem; }
.group { display: flex; align-items: center; gap: .35rem; }
.check { gap: .4rem; cursor: pointer; }
.key { display: flex; flex-direction: column; align-items: center; line-height: 1.1; min-width: 3.5rem; background: none; border: 0; color: var(--dt-text); font: inherit; cursor: pointer; }
select { font: inherit; color: var(--dt-text); background: var(--dt-surface-2); border: 1px solid var(--dt-line); border-radius: 12px; padding: .45rem .6rem; }
.strip { display: flex; gap: .5rem; overflow-x: auto; padding: .25rem 0 .75rem; font-size: 1rem; }
.sheet { line-height: 1.25; }
.section { font-size: .95em; color: var(--dt-accent); margin: 1em 0 .3em; font-family: var(--dt-font); }
.blank { height: .8em; }
.lyric { margin: .15em 0; white-space: pre-wrap; }
.pair { margin: .2em 0; display: flex; flex-wrap: wrap; align-items: flex-end; }
.seg { display: inline-flex; flex-direction: column; white-space: pre; }
.chord { font-weight: 700; color: var(--dt-accent); min-height: 1.25em; padding-right: .35em; }
.chord.ann { color: var(--dt-text-dim); font-weight: 400; }
.only .text { display: none; }
.only .seg { margin-right: .4em; }
.chord-btn { background: none; border: 0; padding: 0; font: inherit; color: inherit; cursor: pointer; }
.text { white-space: pre; }
.tab { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: .85em; overflow-x: auto; background: var(--dt-surface-2); border-radius: 10px; padding: .5rem .75rem; margin: .4em 0; }
.source { margin-top: 2rem; word-break: break-all; }
.pop { position: fixed; inset: 0; display: flex; align-items: center; justify-content: center; background: rgb(0 0 0 / .25); z-index: 30; font-size: 1.3rem; }
.pop :deep(.diagram) { transform: scale(1.6); }
.scroller {
  position: fixed; left: 50%; transform: translateX(-50%);
  bottom: calc(1rem + env(safe-area-inset-bottom)); z-index: 20;
  display: flex; align-items: center; gap: .5rem;
  background: var(--dt-surface); border: 1px solid var(--dt-line); box-shadow: var(--dt-shadow);
  border-radius: 999px; padding: .35rem .6rem; font-size: 1rem;
}
.play { width: 3rem; height: 3rem; border-radius: 50%; border: 0; background: var(--dt-accent); color: var(--dt-accent-ink); display: grid; place-items: center; cursor: pointer; }
.speed { min-width: 5.5rem; text-align: center; color: var(--dt-text-dim); }
.icon-btn { min-width: 2.4rem; height: 2.4rem; border-radius: 999px; border: 1px solid var(--dt-line); background: var(--dt-surface); color: var(--dt-accent); font: inherit; font-weight: 700; cursor: pointer; }
</style>
