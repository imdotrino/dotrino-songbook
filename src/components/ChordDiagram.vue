<script setup>
// Diagrama de un acorde para el instrumento elegido. Un toque pasa a la siguiente digitación.
import { computed, ref, watch } from 'vue'
import { voicingsFor, INSTRUMENTS } from '../lib/voicing.js'
import { parseChord } from '../lib/chords.js'
import { t } from '../i18n.js'

const props = defineProps({
  name: { type: String, required: true },
  instrument: { type: String, required: true },
  /** Digitaciones propias del usuario para este instrumento (traídas de smartChord). */
  grips: { type: Array, default: () => [] },
})

const index = ref(0)
watch(() => [props.name, props.instrument], () => { index.value = 0 })

/** @param {string} q */
function sameQuality (q) {
  return q.replace(/^7M$|^7\+$/, 'maj7')
}

const own = computed(() => {
  const c = parseChord(props.name)
  if (!c) return null
  const n = INSTRUMENTS[props.instrument]?.tuning.length
  const g = /** @type {import('../lib/importers.js').Grip[]} */ (props.grips).find((x) =>
    x.root === c.root && (x.bass ?? x.root) === (c.bass ?? c.root) && sameQuality(x.quality) === sameQuality(c.quality) && x.frets.length === n)
  if (!g) return null
  const frets = g.frets.map((f) => (f < 0 ? null : f))
  const pressed = /** @type {number[]} */ (frets.filter((f) => f !== null && f > 0))
  const max = pressed.length ? Math.max(...pressed) : 0
  const min = pressed.length ? Math.min(...pressed) : 0
  return { frets, base: max <= 4 ? 1 : min, barre: null }
})

const options = computed(() => {
  const list = voicingsFor(props.name, props.instrument)
  return own.value ? [own.value, ...list] : list
})

const voicing = computed(() => options.value.length ? options.value[index.value % options.value.length] : null)
const isOwn = computed(() => !!own.value && index.value % Math.max(1, options.value.length) === 0)

function next () {
  if (options.value.length > 1) index.value = (index.value + 1) % options.value.length
}

const FRETS = 5
const GAP_X = 14
const GAP_Y = 16
const LEFT = 14
const TOP = 22

const strings = computed(() => INSTRUMENTS[props.instrument]?.tuning.length || 6)
const width = computed(() => LEFT * 2 + (strings.value - 1) * GAP_X)
const height = TOP + FRETS * GAP_Y + 8

/** @param {number} i */
const sx = (i) => LEFT + i * GAP_X
/** @param {number} f  traste real */
const fy = (f) => TOP + (f - (voicing.value?.base || 1) + 0.5) * GAP_Y

const barreRect = computed(() => {
  const v = voicing.value
  if (!v || v.barre === null || v.barre === undefined) return null
  const first = v.frets.findIndex((f) => f === v.barre)
  if (first < 0) return null
  // La cejilla va desde la primera cuerda con ese traste hasta la más aguda.
  const last = v.frets.length - 1
  return { x: sx(first) - 5, y: fy(v.barre) - 5, w: sx(last) - sx(first) + 10 }
})
</script>

<template>
  <button
    type="button"
    class="diagram"
    :class="{ own: isOwn }"
    :title="options.length > 1 ? t('song.nextShape') : name"
    :aria-label="name"
    data-testid="chord-diagram"
    :data-chord="name"
    @click="next"
  >
    <span class="name">{{ name }}</span>
    <svg v-if="voicing" :width="width" :height="height" :viewBox="`0 0 ${width} ${height}`" aria-hidden="true">
      <!-- cejuela o número del primer traste -->
      <line v-if="voicing.base === 1" :x1="sx(0)" :x2="sx(strings - 1)" :y1="TOP" :y2="TOP" class="nut" />
      <text v-else :x="2" :y="TOP + GAP_Y * 0.7" class="base">{{ voicing.base }}</text>
      <line v-for="f in FRETS + 1" :key="'f' + f" :x1="sx(0)" :x2="sx(strings - 1)" :y1="TOP + (f - 1) * GAP_Y" :y2="TOP + (f - 1) * GAP_Y" class="fret" />
      <line v-for="s in strings" :key="'s' + s" :x1="sx(s - 1)" :x2="sx(s - 1)" :y1="TOP" :y2="TOP + FRETS * GAP_Y" class="string" />
      <rect v-if="barreRect" :x="barreRect.x" :y="barreRect.y" :width="barreRect.w" height="10" rx="5" class="dot" />
      <template v-for="(f, i) in voicing.frets" :key="'d' + i">
        <text v-if="f === null" :x="sx(i)" :y="TOP - 6" class="mark">×</text>
        <circle v-else-if="f === 0" :cx="sx(i)" :cy="TOP - 9" r="3.5" class="open" />
        <circle v-else :cx="sx(i)" :cy="fy(f)" r="5" class="dot" />
      </template>
    </svg>
    <span v-else class="none">{{ t('song.noShape') }}</span>
  </button>
</template>

<style scoped>
.diagram {
  display: inline-flex; flex-direction: column; align-items: center; gap: 2px;
  background: var(--dt-surface); border: 1px solid var(--dt-line); border-radius: 12px;
  padding: 6px 4px 4px; cursor: pointer; color: var(--dt-text); font: inherit;
}
.diagram.own { border-color: var(--dt-accent); }
.name { font-weight: 700; color: var(--dt-accent); font-size: .95rem; }
.none { font-size: .75rem; color: var(--dt-text-dim); padding: 1rem .25rem; }
svg { display: block; }
.nut { stroke: var(--dt-text); stroke-width: 4; }
.fret { stroke: var(--dt-line); stroke-width: 1; }
.string { stroke: var(--dt-text-dim); stroke-width: 1; }
.dot { fill: var(--dt-text); }
.open { fill: none; stroke: var(--dt-text); stroke-width: 1.4; }
.mark { fill: var(--dt-text-dim); font-size: 11px; text-anchor: middle; }
.base { fill: var(--dt-text-dim); font-size: 10px; }
</style>
