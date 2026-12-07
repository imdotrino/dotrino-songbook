<script setup>
// El afinador: escucha el micrófono, dice qué cuerda suena y cuánto le falta. Encima de la
// pantalla que sea; el sonido se analiza aquí (`lib/tuner.js`) y no se guarda ni se envía.
import { computed, ref, onBeforeUnmount } from 'vue'
import { state } from '../state.js'
import { INSTRUMENTS, INSTRUMENT_IDS } from '../lib/voicing.js'
import { detectPitch, noteOf, noteName, nearestString, centsBetween, midiToFreq, tuneDirection } from '../lib/tuner.js'
import { t } from '../i18n.js'

/** El instrumento que se afina: el primero de los que se ven, si no se elige otro aquí. */
const instrument = ref(state.look.instruments[0] || 'guitar')
const tuning = computed(() => INSTRUMENTS[instrument.value].tuning)
/** Las cuerdas como se nombran: de la más grave (arriba en el diagrama) a la 1ª. */
const strings = computed(() => tuning.value.map((midi, i) => ({ i, midi, name: noteName(midi), number: tuning.value.length - i })))

/** La cuerda fijada al tocarla en la lista; null = la que suene. */
const locked = ref(/** @type {number | null} */ (null))

/** @type {import('vue').Ref<'idle' | 'starting' | 'on' | 'denied' | 'failed'>} */
const status = ref('idle')
/** La última lectura buena, un rato después de que la cuerda deje de sonar. */
const reading = ref(/** @type {{ freq: number } | null} */ (null))

const target = computed(() => {
  const r = reading.value
  if (!r) return null
  if (locked.value !== null) return { index: locked.value, cents: centsBetween(r.freq, midiToFreq(tuning.value[locked.value])) }
  return nearestString(r.freq, tuning.value)
})
const note = computed(() => (reading.value ? noteOf(reading.value.freq) : null))
const direction = computed(() => (target.value ? tuneDirection(target.value.cents) : null))
/** La aguja: de -50 a +50 centésimas, de 0 % a 100 %. */
const needle = computed(() => (target.value ? 50 + Math.max(-50, Math.min(50, target.value.cents)) : 50))

/** @type {MediaStream | null} */
let stream = null
/** @type {AudioContext | null} */
let ctx = null
/** @type {AnalyserNode | null} */
let analyser = null
/** @type {Float32Array | null} */
let buf = null
/** @type {ReturnType<typeof setInterval> | undefined} */
let timer
/** Las últimas frecuencias, para dar la mediana y que la aguja no tiemble. */
/** @type {number[]} */
let recent = []
let lastHeard = 0
/** Mientras suena la nota de referencia no se escucha: el micrófono la oiría por el altavoz. */
let mutedUntil = 0

async function start () {
  status.value = 'starting'
  try {
    stream = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: false, noiseSuppression: false, autoGainControl: false } })
  } catch (e) {
    console.error('[songbook] tuner microphone:', e)
    status.value = e instanceof DOMException && (e.name === 'NotAllowedError' || e.name === 'SecurityError') ? 'denied' : 'failed'
    return
  }
  ctx = new AudioContext()
  await ctx.resume()
  analyser = ctx.createAnalyser()
  analyser.fftSize = 2048
  ctx.createMediaStreamSource(stream).connect(analyser)
  buf = new Float32Array(analyser.fftSize)
  recent = []
  timer = setInterval(listen, 50)
  status.value = 'on'
}

function listen () {
  if (!analyser || !buf || !ctx) return
  const now = performance.now()
  if (now < mutedUntil) return
  analyser.getFloatTimeDomainData(buf)
  const p = detectPitch(buf, ctx.sampleRate)
  if (p) {
    recent.push(p.freq)
    if (recent.length > 5) recent.shift()
    const sorted = [...recent].sort((a, b) => a - b)
    reading.value = { freq: sorted[Math.floor(sorted.length / 2)] }
    lastHeard = now
  } else if (now - lastHeard > 1200) {
    recent = []
    reading.value = null
  }
}

function stop () {
  clearInterval(timer)
  timer = undefined
  stream?.getTracks().forEach((tr) => tr.stop())
  stream = null
  ctx?.close().catch((e) => console.warn('[songbook] tuner audio close:', e))
  ctx = null
  analyser = null
  reading.value = null
  status.value = 'idle'
}

/** Tocar una cuerda la fija (y suena su nota); tocarla otra vez vuelve a la que suene. @param {number} i */
function pickString (i) {
  locked.value = locked.value === i ? null : i
  if (locked.value !== null) playTone(midiToFreq(tuning.value[i]))
}

/** @param {string} id */
function pickInstrument (id) {
  instrument.value = id
  locked.value = null
}

/** La nota de referencia, 1,5 s. @param {number} freq */
function playTone (freq) {
  const c = ctx || new AudioContext()
  const osc = c.createOscillator()
  const gain = c.createGain()
  osc.type = 'triangle'
  osc.frequency.value = freq
  gain.gain.setValueAtTime(0.0001, c.currentTime)
  gain.gain.exponentialRampToValueAtTime(0.3, c.currentTime + 0.03)
  gain.gain.exponentialRampToValueAtTime(0.0001, c.currentTime + 1.5)
  osc.connect(gain).connect(c.destination)
  osc.start()
  osc.stop(c.currentTime + 1.55)
  recent = []
  mutedUntil = performance.now() + 1600
  if (!ctx) osc.onended = () => c.close().catch((e) => console.warn('[songbook] tone audio close:', e))
}

function close () {
  stop()
  state.tuner = false
}

onBeforeUnmount(stop)
</script>

<template>
  <div class="tuner-back" data-testid="tuner" @click.self="close">
    <section class="tuner card" role="dialog" aria-modal="true" :aria-label="t('tuner.title')">
      <header class="row">
        <h2>{{ t('tuner.title') }}</h2>
        <button class="btn small-btn" data-testid="tuner-close" @click="close">{{ t('tuner.close') }}</button>
      </header>

      <div class="insts" role="group" :aria-label="t('song.instrument')">
        <button v-for="id in INSTRUMENT_IDS" :key="id" type="button" class="pill opt" :class="{ on: instrument === id }"
          :aria-pressed="instrument === id" :data-testid="'tuner-instrument-' + id" @click="pickInstrument(id)">{{ t('instruments.' + id) }}</button>
      </div>

      <div class="readout" :class="direction" data-testid="tuner-readout">
        <div class="note">{{ note ? note.name : '—' }}</div>
        <div class="meter" aria-hidden="true">
          <span class="mid"></span>
          <span class="needle" :style="{ left: needle + '%' }"></span>
        </div>
        <p class="state" role="status" data-testid="tuner-state">
          <template v-if="status !== 'on'">&#8203;</template>
          <template v-else-if="!target">{{ t('tuner.hint') }}</template>
          <template v-else>
            {{ t('tuner.string', { n: strings[target.index].number }) }} ({{ strings[target.index].name }}) ·
            {{ t('tuner.' + direction) }}
            <span class="muted">· {{ (target.cents > 0 ? '+' : '') + Math.round(target.cents) }} ¢ · {{ reading?.freq.toFixed(1) }} Hz</span>
          </template>
        </p>
      </div>

      <div class="strings" role="group" :aria-label="t('tuner.strings')">
        <button v-for="s in strings" :key="s.i" type="button" class="string"
          :class="{ on: target?.index === s.i, locked: locked === s.i }" :aria-pressed="locked === s.i"
          :title="t('tuner.reference')" :data-testid="'tuner-string-' + s.i" @click="pickString(s.i)">
          <strong>{{ s.name }}</strong>
          <span class="small muted">{{ s.number }}</span>
        </button>
      </div>
      <p class="small muted center">{{ locked === null ? t('tuner.reference') : t('tuner.lockedHint') }}</p>

      <p v-if="status === 'denied'" class="error small" role="alert">{{ t('tuner.denied') }}</p>
      <p v-else-if="status === 'failed'" class="error small" role="alert">{{ t('tuner.noMic') }}</p>

      <div class="row center-row">
        <button v-if="status !== 'on'" class="btn primary" :disabled="status === 'starting'" data-testid="tuner-start" @click="start">{{ t('tuner.start') }}</button>
        <button v-else class="btn" data-testid="tuner-stop" @click="stop">{{ t('tuner.stop') }}</button>
      </div>
      <p class="small muted center">{{ t('tuner.private') }}</p>
    </section>
  </div>
</template>

<style scoped>
.tuner-back { position: fixed; inset: 0; z-index: 40; display: flex; align-items: center; justify-content: center; background: rgb(0 0 0 / .3); padding: 1rem; }
.tuner { width: min(100%, 30rem); max-height: 92vh; overflow: auto; display: flex; flex-direction: column; gap: .9rem; }
.row { display: flex; justify-content: space-between; align-items: center; gap: .5rem; }
.row h2 { margin: 0; }
.center-row { justify-content: center; }
.small-btn { padding: .4rem .9rem; font-size: .9rem; }
.insts { display: flex; flex-wrap: wrap; gap: .4rem; }
.pill.opt { padding: .25rem .7rem; border-radius: 999px; border: 1px solid var(--dt-line); background: transparent; color: var(--dt-text); font: inherit; font-size: .9rem; cursor: pointer; }
.pill.opt.on { background: var(--dt-accent); border-color: var(--dt-accent); color: var(--dt-accent-ink); }
.readout { display: flex; flex-direction: column; align-items: center; gap: .5rem; }
.note { font-size: 3.5rem; font-weight: 700; line-height: 1; color: var(--dt-text); font-family: var(--dt-font); }
.readout.in .note { color: var(--dt-accent); }
.meter { position: relative; width: 100%; height: 2.4rem; border-radius: 12px; background: var(--dt-surface-2); border: 1px solid var(--dt-line); overflow: hidden; }
.mid { position: absolute; left: calc(50% - 6%); width: 12%; top: 0; bottom: 0; background: color-mix(in srgb, var(--dt-accent) 18%, transparent); }
.needle { position: absolute; top: 10%; bottom: 10%; width: 4px; margin-left: -2px; border-radius: 2px; background: var(--dt-text-dim); transition: left .12s linear; }
.readout.in .needle { background: var(--dt-accent); }
.state { margin: 0; min-height: 1.4em; text-align: center; }
.strings { display: flex; justify-content: center; gap: .4rem; flex-wrap: wrap; }
.string { display: flex; flex-direction: column; align-items: center; min-width: 3.2rem; padding: .4rem .5rem; border-radius: 12px; border: 1px solid var(--dt-line); background: var(--dt-surface); color: var(--dt-text); font: inherit; cursor: pointer; }
.string.on { border-color: var(--dt-accent); }
.string.locked { background: var(--dt-accent); border-color: var(--dt-accent); color: var(--dt-accent-ink); }
.string.locked .muted { color: inherit; }
.center { text-align: center; margin: 0; }
.error { color: var(--dt-danger, #b3261e); margin: 0; text-align: center; }
</style>
