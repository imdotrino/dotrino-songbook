<script setup>
// El afinador: escucha el micrófono, dice qué cuerda suena y cuánto le falta. Encima de la
// pantalla que sea; el sonido se analiza aquí (`lib/tuner.js`) y no se guarda ni se envía.
import { computed, ref, onBeforeUnmount } from 'vue'
import { state } from '../state.js'
import { INSTRUMENTS, INSTRUMENT_IDS } from '../lib/voicing.js'
import { detectPitch, noteName, midiToFreq, tuneDirection, createChromatic, createStabilizer, BAND } from '../lib/tuner.js'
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

// Dos lecturas (`lib/tuner.js`): la cromática, rápida y de cualquier nota, y la de la cuerda,
// filtrada (solo cerca de una cuerda, clara, repetida y suavizada).
/** @type {import('vue').Ref<{ freq: number, name: string, cents: number } | null>} */
const chromatic = ref(null)
/** @type {import('vue').Ref<{ freq: number, index: number, cents: number } | null>} */
const target = ref(null)
let chroma = createChromatic()
let stable = createStabilizer(tuning.value)
/** Con una cuerda fijada, el filtro solo acepta esa. */
function resetStable () {
  stable = createStabilizer(locked.value === null ? tuning.value : [tuning.value[locked.value]])
  target.value = null
}
/** El índice de la cuerda en el instrumento (con una fijada, el filtro solo conoce esa). @param {number} i */
const stringIndex = (i) => (locked.value === null ? i : locked.value)

const direction = computed(() => (target.value ? tuneDirection(target.value.cents) : null))
/** Las agujas: de -50 a +50 centésimas, de 0 % a 100 %. @param {number | undefined} c */
const pos = (c) => (c === undefined ? 50 : 50 + Math.max(-50, Math.min(50, c)))
const needle = computed(() => pos(target.value?.cents))
const chromaNeedle = computed(() => pos(chromatic.value?.cents))
const current = computed(() => (target.value ? strings.value[stringIndex(target.value.index)] : null))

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
  // El filtro de banda de `lib/tuner.js` (BAND), con los filtros del navegador: el mismo paso
  // alto y paso bajo de Butterworth (Q en dB: −3,01 dB = 1/√2).
  const hp = new BiquadFilterNode(ctx, { type: 'highpass', frequency: BAND.low, Q: -3.0103 })
  const lp = new BiquadFilterNode(ctx, { type: 'lowpass', frequency: BAND.high, Q: -3.0103 })
  analyser = ctx.createAnalyser()
  analyser.fftSize = 2048
  ctx.createMediaStreamSource(stream).connect(hp).connect(lp).connect(analyser)
  buf = new Float32Array(analyser.fftSize)
  chroma = createChromatic()
  resetStable()
  timer = setInterval(listen, 50)
  status.value = 'on'
}

function listen () {
  if (!analyser || !buf || !ctx) return
  const now = performance.now()
  if (now < mutedUntil) return
  analyser.getFloatTimeDomainData(buf)
  const p = detectPitch(buf, ctx.sampleRate)
  chromatic.value = chroma.push(p, now)
  target.value = stable.push(p, now)
}

function stop () {
  clearInterval(timer)
  timer = undefined
  stream?.getTracks().forEach((tr) => tr.stop())
  stream = null
  ctx?.close().catch((e) => console.warn('[songbook] tuner audio close:', e))
  ctx = null
  analyser = null
  chromatic.value = null
  target.value = null
  status.value = 'idle'
}

/** Tocar una cuerda la fija (y suena su nota); tocarla otra vez vuelve a la que suene. @param {number} i */
function pickString (i) {
  locked.value = locked.value === i ? null : i
  resetStable()
  if (locked.value !== null) playTone(midiToFreq(tuning.value[i]))
}

/** @param {string} id */
function pickInstrument (id) {
  instrument.value = id
  locked.value = null
  resetStable()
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
        <div class="note">{{ current ? current.name : '—' }}</div>
        <div class="meter" aria-hidden="true">
          <span class="mid"></span>
          <span class="needle" :style="{ left: needle + '%' }"></span>
        </div>
        <p class="state" role="status" data-testid="tuner-state">
          <template v-if="status !== 'on'">&#8203;</template>
          <template v-else-if="!target || !current">{{ t('tuner.hint') }}</template>
          <template v-else>
            {{ t('tuner.string', { n: current.number }) }} · {{ t('tuner.' + direction) }}
            <span class="muted">· {{ (target.cents > 0 ? '+' : '') + Math.round(target.cents) }} ¢</span>
          </template>
        </p>
      </div>

      <div class="chroma" data-testid="tuner-chromatic">
        <span class="small muted">{{ t('tuner.chromatic') }}</span>
        <strong class="chroma-note">{{ chromatic ? chromatic.name : '—' }}</strong>
        <div class="meter thin" aria-hidden="true">
          <span class="mid"></span>
          <span class="needle" :style="{ left: chromaNeedle + '%' }"></span>
        </div>
        <span class="small muted chroma-num">{{ chromatic ? (chromatic.cents > 0 ? '+' : '') + Math.round(chromatic.cents) + ' ¢ · ' + chromatic.freq.toFixed(1) + ' Hz' : '' }}</span>
      </div>

      <div class="strings" role="group" :aria-label="t('tuner.strings')">
        <button v-for="s in strings" :key="s.i" type="button" class="string"
          :class="{ on: current?.i === s.i, locked: locked === s.i }" :aria-pressed="locked === s.i"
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
.chroma { display: grid; grid-template-columns: auto auto 1fr auto; align-items: center; gap: .5rem; padding: .4rem .6rem; border: 1px solid var(--dt-line); border-radius: 12px; }
.chroma-note { min-width: 2.6rem; text-align: center; }
.chroma-num { min-width: 7.5rem; text-align: right; }
.meter.thin { height: .9rem; border-radius: 999px; }
.meter.thin .needle { top: 0; bottom: 0; width: 3px; }
.state { margin: 0; min-height: 1.4em; text-align: center; }
.strings { display: flex; justify-content: center; gap: .4rem; flex-wrap: wrap; }
.string { display: flex; flex-direction: column; align-items: center; min-width: 3.2rem; padding: .4rem .5rem; border-radius: 12px; border: 1px solid var(--dt-line); background: var(--dt-surface); color: var(--dt-text); font: inherit; cursor: pointer; }
.string.on { border-color: var(--dt-accent); }
.string.locked { background: var(--dt-accent); border-color: var(--dt-accent); color: var(--dt-accent-ink); }
.string.locked .muted { color: inherit; }
.center { text-align: center; margin: 0; }
.error { color: var(--dt-danger, #b3261e); margin: 0; text-align: center; }
</style>
