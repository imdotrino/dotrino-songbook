<script setup>
// Una canción: acordes sobre la letra, transponer, instrumento, diagramas y desplazamiento solo.
import { computed, ref, onBeforeUnmount, watch } from 'vue'
import { state, currentSong, patchSong, editSong, deleteSong, setView, visibleSongs, openSong, toggleStar, STARRED } from '../state.js'
import { parseSong, tabLines, transposer, displayKey } from '../lib/song.js'
import { INSTRUMENT_IDS, optionsFor } from '../lib/voicing.js'
import { shapeKey } from '../lib/repo.js'
import { scrollPxPerSecond, SCROLL_MAX } from '../lib/view.js'
import { t } from '../i18n.js'
import { stayAwake, canStayAwake } from '../lib/awake.js'
import ChordDiagram from './ChordDiagram.vue'
import { useAutoStart } from './autoStart.js'
import ListPicker from './ListPicker.vue'

const song = computed(() => currentSong())
const parsed = computed(() => parseSong(song.value?.body || ''))
const tabs = computed(() => tabLines(parsed.value.lines))
/** Lo que se pinta, con su índice en la canción (las variantes de un acorde se guardan con él). */
const sheet = computed(() => {
  const hidden = new Set(state.look.tabs ? [] : tabs.value)
  return parsed.value.lines.map((line, i) => ({ line, i })).filter((l) => !hidden.has(l.i))
})

// —— Cambios sin guardar ——
// Tono y variantes se cambian aquí y se ven al momento, pero no se
// guardan en la canción hasta tocar «Guardar» (junto a «Eliminar»). Volver a dejar algo como
// estaba lo quita de los cambios.
/** @typedef {{ transpose?: number, shapes?: Record<string,string> }} SongChanges */
const changes = ref(/** @type {SongChanges} */ ({}))
const unsaved = computed(() => Object.keys(changes.value).length > 0)
/** @param {keyof SongChanges} k @param {any} v */
function change (k, v) {
  const next = { ...changes.value }
  const saved = /** @type {any} */ (song.value)?.[k]
  if (JSON.stringify(v) === JSON.stringify(saved)) delete next[k]
  else next[k] = v
  changes.value = next
}
function saveChanges () {
  if (!song.value || !unsaved.value) return
  const c = changes.value
  patchSong(song.value.id, c)
  changes.value = {}
}
watch(() => song.value?.id, () => { changes.value = {} })

const semis = computed(() => changes.value.transpose ?? song.value?.transpose ?? 0)
const tr = computed(() => transposer(parsed.value.chords, semis.value))
const chords = computed(() => parsed.value.chords.map((c) => tr.value(c)))
const key = computed(() => displayKey(song.value?.key, parsed.value.chords, semis.value))
// Los instrumentos que se ven a la vez: los mismos en todas las canciones, y de este aparato.
const instruments = computed(() => state.look.instruments)
/** Las digitaciones propias valen solo para el instrumento con el que se guardaron. @param {string} id */
const gripsFor = (id) => (song.value?.instrument === id ? song.value?.grips || [] : [])

/** @param {number} d */
function transpose (d) {
  if (!song.value) return
  let n = semis.value + d
  if (n > 6) n -= 12
  if (n < -5) n += 12
  if (d === 0) n = 0
  change('transpose', n)
}

/** El desplegable de instrumentos, abierto. */
const instOpen = ref(false)
watch(() => song.value?.id, () => { instOpen.value = false })

// —— Variantes ——
// Tocar un diagrama despliega debajo sus variantes, y se elige una. Las de la fila de arriba valen
// para toda la canción (`instrumento|acorde`); las que se eligen tocando un acorde de la letra, solo
// para ESA aparición (`instrumento|acorde@línea.segmento`). Una aparición sin variante propia usa la
// de arriba.
/** @typedef {{ id: string, chord: string, at?: string }} VariantSlot */
/** @param {string} id @param {string} chord @param {string} [at] */
const slotKey = (id, chord, at) => id + '|' + chord + (at ? '@' + at : '')
/** @type {import('vue').Ref<VariantSlot | null>} */
const openVariants = ref(null)
/** Las variantes del acorde abierto. */
const variants = computed(() => openVariants.value ? optionsFor(openVariants.value.chord, openVariants.value.id, gripsFor(openVariants.value.id)) : [])
/** Variantes elegidas y todavía sin guardar (clave de `slotKey` → trastes). Se guardan con «Guardar». */
watch(() => song.value?.id, () => { openVariants.value = null; popChord.value = null })
/** @param {string} k */
const shapeAt = (k) => (changes.value.shapes || song.value?.shapes)?.[k]
/** ¿Esta aparición tiene variante propia? @param {string} id @param {string} chord @param {string} at */
const hasOwnShape = (id, chord, at) => !!shapeAt(slotKey(id, chord, at))
/**
 * El índice de la variante que se enseña: la propia de la aparición, si no la de la canción, si no
 * la primera.
 * @param {string} id @param {string} chord @param {string} [at]
 */
function variantOf (id, chord, at) {
  const saved = (at && shapeAt(slotKey(id, chord, at))) || shapeAt(slotKey(id, chord))
  if (!saved) return 0
  const i = optionsFor(chord, id, gripsFor(id)).findIndex((v) => shapeKey(v.frets) === saved)
  return i < 0 ? 0 : i
}
/** @param {string} id @param {string} chord @param {string} [at] */
const isOpen = (id, chord, at) => !!openVariants.value && slotKey(openVariants.value.id, openVariants.value.chord, openVariants.value.at) === slotKey(id, chord, at)
/** @param {string} id @param {string} chord @param {string} [at] */
function toggleVariants (id, chord, at) {
  openVariants.value = isOpen(id, chord, at) ? null : { id, chord, at }
}
/** @param {number} i */
function pickVariant (i) {
  const o = openVariants.value
  const v = variants.value[i]
  if (!o || !v || !song.value) return
  change('shapes', { ...(changes.value.shapes || song.value.shapes || {}), [slotKey(o.id, o.chord, o.at)]: shapeKey(v.frets) })
  openVariants.value = null
}

/**
 * Pone o quita un instrumento, para todas las canciones y al momento. El último no se quita (su
 * casilla está deshabilitada): sin ninguno no habría diagramas que enseñar.
 * @param {string} id
 */
function toggleInstrument (id) {
  const on = instruments.value.includes(id)
  if (on && instruments.value.length === 1) return
  setView({ instruments: INSTRUMENT_IDS.filter((x) => (x === id ? !on : instruments.value.includes(x))) })
}

/** @param {number} d */
function font (d) {
  const v = Math.round(Math.min(2, Math.max(0.7, state.look.fontScale + d)) * 10) / 10
  setView({ fontScale: v })
}

// —— Desplazamiento solo ——
const playing = ref(false)
// La velocidad es del aparato, igual para todas las canciones (como el tamaño de letra).
const speed = computed(() => state.look.scrollSpeed)
/** @type {number | null} */
let raf = null
let last = 0
let carry = 0

const pxPerSecond = computed(() => scrollPxPerSecond(speed.value))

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
    if (el.scrollTop === before && el.scrollTop + innerHeight >= el.scrollHeight - 2) { atEnd.value = true; stop(); return }
  }
  raf = requestAnimationFrame(step)
}

function play () {
  playing.value = true
  last = 0
  carry = 0
  raf = requestAnimationFrame(step)
  // La pantalla no se apaga mientras tocas.
  stayAwake('scroll', true)
}

function stop () {
  playing.value = false
  if (raf !== null) cancelAnimationFrame(raf)
  raf = null
  stayAwake('scroll', false)
}

function toggle () {
  if (playing.value) stop()
  else play()
}

/** @param {number} d */
function changeSpeed (d) {
  setView({ scrollSpeed: Math.min(SCROLL_MAX, Math.max(1, speed.value + d)) })
}

watch(() => state.currentId, () => stop())
onBeforeUnmount(stop)

// —— Arranque solo ——
// Con «Auto» encendido se escucha siempre que está en pausa, y al oír varios acordes de la canción
// arranca. Si llegó al final no queda nada que desplazar: vuelve a escuchar al subir.
const atEnd = ref(false)
watch(() => song.value?.id, () => { atEnd.value = false })
function leaveEnd () {
  const el = document.scrollingElement || document.documentElement
  if (atEnd.value && el.scrollTop + innerHeight < el.scrollHeight - 2) atEnd.value = false
}
addEventListener('scroll', leaveEnd, { passive: true })
onBeforeUnmount(() => removeEventListener('scroll', leaveEnd))
const autoActive = computed(() => !!song.value && state.look.autoStart && !playing.value && !atEnd.value)
const { status: autoStatus, heard } = useAutoStart({ active: autoActive, chords, onStart: () => { if (!playing.value) play() } })
function toggleAuto () {
  setView({ autoStart: !state.look.autoStart })
}

// —— Diagrama al tocar un acorde de la letra (con sus variantes propias) ——
/** @type {import('vue').Ref<{ chord: string, at: string } | null>} */
const popChord = ref(null)
/** @param {string} chord @param {string} at */
function showChord (chord, at) {
  popChord.value = popChord.value?.at === at ? null : { chord, at }
  if (openVariants.value?.at) openVariants.value = null
}
function closePop () {
  popChord.value = null
  if (openVariants.value?.at) openVariants.value = null
}

// —— Anterior / siguiente: en el orden de la biblioteca (la lista elegida, la búsqueda) ——
const neighbours = computed(() => {
  let rows = visibleSongs()
  if (!rows.some((s) => s.id === song.value?.id)) rows = visibleSongs({ ignoreQuery: true })
  const i = rows.findIndex((s) => s.id === song.value?.id)
  return { prev: i > 0 ? rows[i - 1] : null, next: i >= 0 && i < rows.length - 1 ? rows[i + 1] : null, pos: i + 1, total: rows.length }
})
/** La lista por la que vas (la del filtro de la biblioteca), con dónde estás en ella. */
const browsing = computed(() => {
  const f = state.listFilter
  const name = f === STARRED ? '★ ' + t('library.byStar') : (state.lists.find((l) => l.id === f)?.name || t('song.allSongs'))
  return neighbours.value.pos > 0 ? t('song.inList', { name, pos: neighbours.value.pos, total: neighbours.value.total }) : name
})
/** @param {import('../lib/repo.js').Song | null} s */
function go (s) {
  if (!s) return
  openSong(s.id)
  scrollTo({ top: 0 })
}

// —— Eliminar con diálogo propio (nada de confirm()) ——
const confirming = ref(false)
</script>

<template>
  <article v-if="song" class="song" :style="{ '--scale': state.look.fontScale }" data-testid="song-view" :data-song-id="song.id">
    <p class="browsing small muted" data-testid="song-browsing">{{ browsing }}</p>
    <header class="head">
      <div>
        <h1 class="title">{{ song.title }}</h1>
        <p v-if="song.artist" class="artist muted">{{ song.artist }}</p>
      </div>
      <div class="head-actions">
        <button class="icon-btn" :disabled="!neighbours.prev" :aria-label="t('song.prev')" :title="t('song.prev')" data-testid="song-prev-top" @click="go(neighbours.prev)">‹</button>
        <button class="icon-btn" :disabled="!neighbours.next" :aria-label="t('song.next')" :title="t('song.next')" data-testid="song-next-top" @click="go(neighbours.next)">›</button>
        <ListPicker :song-id="song.id" align="left" />
        <button type="button" class="star" :class="{ on: song.star }" :aria-pressed="!!song.star" :aria-label="t('library.star')" :title="t('library.star')"
          data-testid="song-view-star" @click="toggleStar(song.id)">{{ song.star ? '★' : '☆' }}</button>
        <button class="btn small-btn" data-testid="song-edit" @click="editSong(song)">{{ t('song.edit') }}</button>
        <button v-if="unsaved" class="btn primary small-btn" data-testid="song-save" @click="saveChanges">{{ t('song.save') }}</button>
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

      <div class="group inst-pick">
        <button type="button" class="inst-btn" :aria-label="t('song.instrument')" :aria-expanded="instOpen" aria-haspopup="listbox"
          data-testid="instrument" @click="instOpen = !instOpen">
          <span v-for="id in instruments" :key="id" class="pill">{{ t('instruments.' + id) }}</span>
          <span class="caret" aria-hidden="true">▾</span>
        </button>
        <div v-if="instOpen" class="inst-back" @click="instOpen = false"></div>
        <div v-if="instOpen" class="inst-menu" role="listbox" aria-multiselectable="true" :aria-label="t('song.instrument')">
          <button v-for="id in INSTRUMENT_IDS" :key="id" type="button" role="option" class="pill opt" :class="{ on: instruments.includes(id) }"
            :aria-selected="instruments.includes(id)" :disabled="instruments.includes(id) && instruments.length === 1"
            :data-testid="'instrument-' + id" @click="toggleInstrument(id)">
            <span aria-hidden="true">{{ instruments.includes(id) ? '✓' : '+' }}</span> {{ t('instruments.' + id) }}
          </button>
        </div>
      </div>

      <div class="group">
        <button class="icon-btn" :aria-label="t('song.smaller')" :title="t('song.smaller')" @click="font(-0.1)">A−</button>
        <button class="icon-btn" :aria-label="t('song.bigger')" :title="t('song.bigger')" @click="font(0.1)">A+</button>
      </div>

      <button class="btn small-btn" data-testid="open-tuner" @click="state.tuner = true">{{ t('tuner.open') }}</button>
      <button class="btn small-btn" data-testid="share-song" @click="state.share = { mode: 'send', songId: song.id }">{{ t('share.shareSong') }}</button>

      <label class="group check">
        <input type="checkbox" :checked="state.look.diagrams" data-testid="toggle-diagrams" @change="setView({ diagrams: !state.look.diagrams })" />
        {{ t('song.diagrams') }}
      </label>
      <label class="group check" :title="tabs.length ? '' : t('song.tabsNo')">
        <input type="checkbox" :checked="state.look.tabs" :disabled="!tabs.length" data-testid="toggle-tabs" @change="setView({ tabs: !state.look.tabs })" />
        {{ t('song.tabs') }}
      </label>
      <label class="group check" :title="canStayAwake ? t('song.keepAwakeHint') : t('song.keepAwakeNo')">
        <input type="checkbox" :checked="canStayAwake && state.look.keepAwake" :disabled="!canStayAwake" data-testid="toggle-awake" @change="setView({ keepAwake: !state.look.keepAwake })" />
        {{ t('song.keepAwake') }}
      </label>
    </div>

    <template v-if="state.look.diagrams && chords.length">
      <div v-for="id in instruments" :key="id" class="strip-row" :data-testid="'chord-strip-' + id">
        <span v-if="instruments.length > 1" class="strip-label small muted">{{ t('instruments.' + id) }}</span>
        <div class="strip" data-testid="chord-strip">
          <ChordDiagram v-for="c in chords" :key="c + id" :name="c" :instrument="id" :grips="gripsFor(id)" :variant="variantOf(id, c)"
            :selected="isOpen(id, c)" :hint="t('song.variants')" @select="toggleVariants(id, c)" />
        </div>
        <div v-if="openVariants?.id === id && !openVariants.at" class="variants" role="listbox" :aria-label="t('song.variantsOf', { chord: openVariants.chord })" data-testid="chord-variants">
          <ChordDiagram v-for="(v, i) in variants" :key="openVariants.chord + i" :name="openVariants.chord" :instrument="id" :grips="gripsFor(id)" :variant="i"
            :selected="i === variantOf(id, openVariants.chord)" :hint="t('song.useVariant')" role="option" @select="pickVariant(i)" />
        </div>
      </div>
    </template>

    <div class="sheet" data-testid="song-sheet">
      <template v-for="{ line, i } in sheet" :key="i">
        <h3 v-if="line.kind === 'section'" class="section">{{ line.label }}</h3>
        <div v-else-if="line.kind === 'blank'" class="blank"></div>
        <pre v-else-if="line.kind === 'tab'" class="tab">{{ line.text }}</pre>
        <p v-else-if="line.kind === 'lyric'" class="lyric">{{ line.text }}</p>
        <p v-else class="pair" :class="{ only: line.kind === 'chords' }">
          <span v-for="(seg, j) in line.segments" :key="j" class="seg">
            <span v-if="seg.chord !== null" class="chord" :class="{ ann: seg.ann }">
              <button v-if="!seg.ann" type="button" class="chord-btn" :class="{ own: instruments.some((id) => hasOwnShape(id, tr(seg.chord), i + '.' + j)) }"
                :data-at="i + '.' + j" @click="showChord(tr(seg.chord), i + '.' + j)">{{ tr(seg.chord) }}</button>
              <template v-else>{{ seg.chord }}</template>
            </span>
            <span v-else class="chord empty">&#8203;</span>
            <span class="text">{{ seg.text || (line.kind === 'pair' ? ' ' : '') }}</span>
          </span>
        </p>
      </template>
      <nav class="nav-songs" :aria-label="t('song.navigation')">
        <button class="btn small-btn" :disabled="!neighbours.prev" data-testid="song-prev" @click="go(neighbours.prev)">
          ‹ {{ neighbours.prev ? neighbours.prev.title : t('song.prev') }}
        </button>
        <button class="btn small-btn" :disabled="!neighbours.next" data-testid="song-next" @click="go(neighbours.next)">
          {{ neighbours.next ? neighbours.next.title : t('song.next') }} ›
        </button>
      </nav>
      <p v-if="song.source" class="source small muted">{{ t('song.source') }}: <a :href="song.source" target="_blank" rel="noopener noreferrer">{{ song.source }}</a></p>
    </div>

    <div v-if="popChord" class="pop" data-testid="chord-pop" @click.self="closePop">
      <div class="pop-card">
        <div class="pop-row">
          <figure v-for="id in instruments" :key="id" class="pop-one">
            <div class="pop-main">
              <ChordDiagram :name="popChord.chord" :instrument="id" :grips="gripsFor(id)" :variant="variantOf(id, popChord.chord, popChord.at)"
                :selected="isOpen(id, popChord.chord, popChord.at)" :hint="t('song.variants')" @select="toggleVariants(id, popChord.chord, popChord.at)" />
            </div>
            <figcaption v-if="instruments.length > 1" class="small muted">{{ t('instruments.' + id) }}</figcaption>
          </figure>
        </div>
        <div v-if="openVariants?.at === popChord.at" class="variants" role="listbox" :aria-label="t('song.variantsOf', { chord: popChord.chord })" data-testid="chord-variants">
          <ChordDiagram v-for="(v, k) in variants" :key="popChord.chord + k" :name="popChord.chord" :instrument="openVariants.id" :grips="gripsFor(openVariants.id)" :variant="k"
            :selected="k === variantOf(openVariants.id, popChord.chord, popChord.at)" :hint="t('song.useVariant')" role="option" @select="pickVariant(k)" />
        </div>
      </div>
    </div>

    <p v-if="autoActive && autoStatus !== 'off'" class="auto-note small" role="status" data-testid="auto-status">
      <template v-if="autoStatus === 'listening'">{{ heard ? t('song.autoHeard', { chord: heard }) : t('song.autoListening') }}</template>
      <template v-else-if="autoStatus === 'denied'">{{ t('tuner.denied') }}</template>
      <template v-else>{{ t('tuner.noMic') }}</template>
    </p>
    <div class="scroller" :class="{ on: playing }">
      <button class="auto" :class="{ on: state.look.autoStart }" :aria-pressed="state.look.autoStart" :title="t('song.autoStart')"
        data-testid="auto-start" @click="toggleAuto">{{ t('song.auto') }}</button>
      <button class="icon-btn" :aria-label="t('song.slower')" :title="t('song.slower')" data-testid="speed-down" :disabled="speed <= 1" @click="changeSpeed(-1)">−</button>
      <button class="play" :aria-label="playing ? t('song.pause') : t('song.play')" :title="playing ? t('song.pause') : t('song.play')" data-testid="autoscroll" @click="toggle">
        <svg v-if="!playing" viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path d="M8 5v14l11-7z" fill="currentColor" /></svg>
        <svg v-else viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path d="M6 5h4v14H6zm8 0h4v14h-4z" fill="currentColor" /></svg>
      </button>
      <span class="speed small" data-testid="speed">{{ t('song.speed', { n: speed }) }}</span>
      <button class="icon-btn" :aria-label="t('song.faster')" :title="t('song.faster')" data-testid="speed-up" :disabled="speed >= SCROLL_MAX" @click="changeSpeed(1)">+</button>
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
.head-actions { display: flex; gap: .5rem; align-items: center; }
.star { width: 2.2rem; height: 2.2rem; border: 0; background: none; font-size: 1.35rem; line-height: 1; color: var(--dt-text-dim); cursor: pointer; border-radius: 999px; }
.star:hover { background: var(--dt-accent-soft); }
.star.on { color: #e0a800; }
.small-btn { padding: .4rem .9rem; font-size: .9rem; }
.controls { display: flex; flex-wrap: wrap; gap: .75rem 1.25rem; align-items: center; margin: .75rem 0; padding: .6rem .9rem; font-size: 1rem; }
.group { display: flex; align-items: center; gap: .35rem; }
.check { gap: .4rem; cursor: pointer; }
.key { display: flex; flex-direction: column; align-items: center; line-height: 1.1; min-width: 3.5rem; background: none; border: 0; color: var(--dt-text); font: inherit; cursor: pointer; }
select { font: inherit; color: var(--dt-text); background: var(--dt-surface-2); border: 1px solid var(--dt-line); border-radius: 12px; padding: .45rem .6rem; }
.strip-row { margin-bottom: .25rem; }
.strip-label { display: block; margin-bottom: .1rem; }
.variants { display: flex; flex-wrap: nowrap; overflow-x: auto; max-width: 100%; gap: .5rem; padding: .5rem; margin-bottom: .75rem; border: 1px solid var(--dt-line); border-radius: 12px; background: var(--dt-bg-2, var(--dt-surface)); font-size: 1rem; }
.inst-pick { position: relative; }
.inst-btn { display: inline-flex; align-items: center; gap: .3rem; flex-wrap: wrap; padding: .25rem .5rem; border: 1px solid var(--dt-line); border-radius: 999px; background: var(--dt-surface); color: var(--dt-text); font: inherit; cursor: pointer; }
.pill { white-space: nowrap; display: inline-flex; align-items: center; gap: .25rem; padding: .15rem .55rem; border-radius: 999px; background: var(--dt-accent); color: var(--dt-accent-ink); font-size: .85rem; }
.caret { color: var(--dt-text-dim); }
.inst-back { position: fixed; inset: 0; z-index: 19; }
.inst-menu { position: absolute; top: calc(100% + .3rem); left: 0; z-index: 20; display: flex; flex-direction: column; align-items: flex-start; gap: .35rem; padding: .5rem; border: 1px solid var(--dt-line); border-radius: 12px; background: var(--dt-surface); box-shadow: 0 6px 20px rgb(0 0 0 / .15); }
.pill.opt { border: 1px solid var(--dt-line); background: transparent; color: var(--dt-text); font: inherit; font-size: .9rem; cursor: pointer; }
.pill.opt.on { background: var(--dt-accent); border-color: var(--dt-accent); color: var(--dt-accent-ink); }
.pill.opt:disabled { cursor: default; opacity: .7; }
.pop-one { margin: 0 .75rem; display: flex; flex-direction: column; align-items: center; gap: .4rem; }
.strip { display: flex; gap: .5rem; overflow-x: auto; padding: .25rem 0 .75rem; font-size: 1rem; }
/* La letra va en letra de molde de ancho fijo: cada carácter ocupa lo mismo y los acordes caen
   justo sobre la sílaba, como en el papel. */
.browsing { margin: 0 0 .3rem; }
.sheet { line-height: 1.25; font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, 'Liberation Mono', monospace; }
.sheet .nav-songs, .sheet .source { font-family: var(--dt-font); }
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
.tab { font-size: .85em; overflow-x: auto; background: var(--dt-surface-2); border-radius: 10px; padding: .5rem .75rem; margin: .4em 0; }
.nav-songs { display: flex; justify-content: space-between; gap: .75rem; margin-top: 2rem; }
.nav-songs .btn { max-width: 48%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.icon-btn:disabled { opacity: .4; cursor: default; }
.source { margin-top: 2rem; word-break: break-all; }
.pop { position: fixed; inset: 0; display: flex; align-items: center; justify-content: center; background: rgb(0 0 0 / .25); z-index: 30; font-size: 1.3rem; }
.pop-card { min-width: 0; display: flex; flex-direction: column; align-items: stretch; gap: .6rem; max-width: min(96vw, 46rem); max-height: 90vh; overflow: auto; padding: .8rem; border-radius: 16px; background: var(--dt-surface); font-size: 1rem; }
.pop-row { display: flex; flex-wrap: nowrap; overflow-x: auto; justify-content: center; }
.pop-main :deep(.diagram) { zoom: 1.6; }
.chord-btn.own { text-decoration: underline dotted; text-underline-offset: .2em; }
.scroller {
  position: fixed; left: 50%; transform: translateX(-50%);
  bottom: calc(1rem + env(safe-area-inset-bottom)); z-index: 20;
  display: flex; align-items: center; gap: .5rem;
  background: var(--dt-surface); border: 1px solid var(--dt-line); box-shadow: var(--dt-shadow);
  border-radius: 999px; padding: .35rem .6rem; font-size: 1rem;
}
.auto { height: 2.4rem; padding: 0 .8rem; border-radius: 999px; border: 1px solid var(--dt-line); background: var(--dt-surface); color: var(--dt-text-dim); font: inherit; font-size: .85rem; font-weight: 700; cursor: pointer; }
.auto.on { background: var(--dt-accent); border-color: var(--dt-accent); color: var(--dt-accent-ink); }
.auto-note { position: fixed; left: 50%; transform: translateX(-50%); bottom: calc(5.2rem + env(safe-area-inset-bottom)); z-index: 20; margin: 0; padding: .3rem .8rem; border-radius: 999px; background: var(--dt-surface); border: 1px solid var(--dt-line); color: var(--dt-text-dim); white-space: nowrap; }
.play { width: 3rem; height: 3rem; border-radius: 50%; border: 0; background: var(--dt-accent); color: var(--dt-accent-ink); display: grid; place-items: center; cursor: pointer; }
.speed { min-width: 5.5rem; text-align: center; color: var(--dt-text-dim); }
.icon-btn { min-width: 2.4rem; height: 2.4rem; border-radius: 999px; border: 1px solid var(--dt-line); background: var(--dt-surface); color: var(--dt-accent); font: inherit; font-weight: 700; cursor: pointer; }
</style>
