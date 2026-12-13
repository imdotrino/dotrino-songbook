// Vectores de oro para las versiones NATIVAS: lo que contesta el núcleo de la PWA (que va
// delante, CONVENCIONES §16.1) para un juego fijo de entradas. Las pruebas de Android (JVM) e
// iOS (XCTest) leen el mismo archivo y tienen que dar lo mismo.
//
//   node scripts/native-vectors.mjs
import { writeFileSync } from 'node:fs'
import { parseChord, transposeChord, chordIntervals, formatChord } from '../src/lib/chords.js'
import { parseSong, tabLines, transposer, displayKey, isChordLine, fixChordNames } from '../src/lib/song.js'
import { voicingsFor, INSTRUMENT_IDS } from '../src/lib/voicing.js'
import { parseText, splitName, parseGrips } from '../src/lib/importers.js'
import { detectPitch, synth, noteOf, nearestString, createBandFilter, createChromatic, createStabilizer } from '../src/lib/tuner.js'
import { INSTRUMENTS } from '../src/lib/voicing.js'
import { spectrum, chroma as chromaOf, chordTemplate, createChordListener } from '../src/lib/listen.js'
import { buildShare, readShare, mergeShare, songPrint, listKey } from '../src/lib/share.js'

// Compartir cerca: casos de mezcla (lo que tiene el que recibe + lo que llega → lo que se añade).
// `ids` son los ids nuevos que se van pidiendo, en orden, y `now` la hora.
const song = (/** @type {string} */ id, /** @type {string} */ title, /** @type {Record<string, unknown>} */ extra = {}) => ({ id, title, artist: 'Grupo', body: `[C]${title} la [G]letra`, ...extra })
const SHARE_CASES = [
  { name: 'nuevas y repetidas',
    local: { songs: [song('a', 'Uno'), song('b', 'Dos', { lists: ['L1'] })], lists: [{ id: 'L1', name: 'Misa', order: ['b'] }] },
    incoming: { nick: 'Ana', songs: [song('a', 'Uno'), song('c', 'Tres', { star: true, lists: ['X'] })], lists: [] } },
  { name: 'mismo id, distinta: copia',
    local: { songs: [song('a', 'Uno')], lists: [] },
    incoming: { nick: '', songs: [song('a', 'Uno cambiada'), song('a2', 'Uno', { body: '[C]Uno la [G]letra\r\n' })], lists: [] } },
  { name: 'listas: por id, por nombre y nueva',
    local: { songs: [song('a', 'Uno'), song('b', 'Dos', { lists: ['L1'] })], lists: [{ id: 'L1', name: 'Misa', order: ['b'] }, { id: 'L2', name: 'Fogáta', order: [] }] },
    incoming: { nick: 'Ana', songs: [song('a', 'Uno'), song('b', 'Dos'), song('c', 'Tres'), song('d', 'Cuatro')], lists: [
      { id: 'L1', name: 'Misa del domingo', order: ['c', 'b', 'zz'] },
      { id: 'R9', name: ' fogata ', order: ['a', 'd'] },
      { id: 'R3', name: 'Nueva', order: ['d', 'c', 'd'] },
    ] } },
  { name: 'nada nuevo no cambia nada',
    local: { songs: [song('a', 'Uno', { lists: ['L1'] })], lists: [{ id: 'L1', name: 'Misa', order: ['a'] }] },
    incoming: { nick: 'Ana', songs: [song('a', 'Uno')], lists: [{ id: 'L1', name: 'Misa', order: ['a'] }] } },
  { name: 'dos listas que llegan con el mismo nombre',
    local: { songs: [], lists: [] },
    incoming: { nick: 'Ana', songs: [song('a', 'Uno'), song('b', 'Dos')], lists: [{ id: 'R1', name: 'Coro', order: ['a'] }, { id: 'R2', name: 'coro', order: ['b'] }] } },
]
const SHARE_READ = [
  { t: 'songbook.share', v: 1, nick: 'Ana', songs: [{ id: 'a', title: 'T', body: 'B', star: true, lists: ['x'], extra: 1 }], lists: [{ id: 'L', name: ' Misa ', order: ['a', 'a', 3, ''] }] },
  { t: 'songbook.share', v: 2, songs: [] },
  { t: 'other', v: 1, songs: [] },
  { t: 'songbook.share', v: 1, songs: [{ id: 'a', title: 'T' }] },
  { t: 'songbook.share', v: 1, songs: [], lists: [{ id: 'starred', name: '★', order: [] }] },
  { t: 'songbook.share', v: 1, songs: [], lists: [{ id: 'L', name: '  ', order: [] }] },
  'texto',
  null,
]

export const TARGETS = ['../test-vectors/vectors.json', '../android/app/src/test/resources/vectors.json', '../ios/SongbookTests/vectors.json']

const CHORDS = [
  'C', 'Cm', 'C7', 'Cmaj7', 'CM7', 'C7M', 'C7+', 'Cm7', 'Cdim', 'Cdim7', 'C°', 'Cø', 'Cm7b5', 'Cm7(5-)', 'Caug', 'C+',
  'Csus', 'Csus2', 'Csus4', 'C4', 'C2', 'Cm2', 'Cadd9', 'C(9)', 'C9', 'Cm9', 'C11', 'C13', 'C6', 'C6/9', 'Cm6', 'C5',
  'C7(9-)', 'C7#9', 'C7(4)', 'C/E', 'C/G', 'Am/G', 'F#m7b5/E', 'Bb', 'Eb', 'Ab', 'Db', 'Gb', 'F#', 'G#m', 'A#',
  'Do', 'Rem', 'Mi7', 'Fa#m', 'Sol', 'Lam', 'Sib', 'Solm', 'Amaj', 'F4', 'B5', 'E7(9)', 'D7/F#', 'Gm7(11)',
  'Amor', 'Dame', 'E------', 'C(', 'H', '', 'x2', '|', 'Am7(9)', 'Bbmaj7', 'A7/9', 'Cmaj9', 'Em7', 'Bm', 'F', 'G', 'D', 'A', 'E',
]

const VOICE = [
  'C', 'D', 'E', 'F', 'G', 'A', 'B', 'Cm', 'Dm', 'Em', 'Fm', 'Gm', 'Am', 'Bm', 'C7', 'D7', 'E7', 'G7', 'A7', 'B7',
  'Cmaj7', 'Fmaj7', 'Am7', 'Dm7', 'Em7', 'Bm7b5', 'Bb', 'Eb', 'F#m', 'C#m', 'Gsus4', 'Dsus2', 'Cadd9', 'E5', 'B5',
  'D/F#', 'G/B', 'C/E', 'Bdim', 'Caug', 'A7(9)', 'C6', 'Am6', 'G9', 'Ab', 'Db', 'F#', 'Do', 'Lam', 'Sol7',
]

const SONGS = [
  'C       G\nHola mundo que tal\n\nAm   F\nOtra línea aquí',
  '[Intro]\nC G Am F\n\n[Verse 1]\nC              G\nLetra de prueba con acordes\n[Chorus] C G\n{c: Coro}\n{soc}\nLa [C]vida es [G]bella y [Am]ya\n{eoc}',
  'e|-----0-----|\nB|---1---1---|\nG|-0-------0-|\nSolo letra sin acordes\n   Am  (x2)  |  G\n',
  'Do    Sol   Lam\nUna canción en latino\r\nFa    Do\u0085con NEL\tytab',
  '  Bb    F/A    Gm7\n   palabras   desplazadas\nC  D  E\n[Bridge]\nN.C.\nx3',
  '[Intro] Em  G\n\n[Tab - Intro]\n\nParte 1 de 2\n   Em\nE|--0--3--|\nB|--0--3--|\n\nParte 2 de 2\nE|--0--3--|\n\n[Tab - Solo]\nE|--5h7--|\nB|--5-7--|\n\n[Verso]\nC       G\nHola mundo',
  'Letra uno\n\n|---0---2-|\n|-1---3---|\n\nLetra dos\nC - G - Am - F - C\nE|--0--|\nParte 3',
  '',
]

const TUNER = [
  { freq: 82.41, sampleRate: 48000, n: 2048, harmonics: [1, 0.5, 0.3], instrument: 'guitar' },
  { freq: 82.41, sampleRate: 44100, n: 2048, harmonics: [0.2, 1, 0.8, 0.5], instrument: 'guitar' },
  { freq: 110.9, sampleRate: 48000, n: 2048, harmonics: [1, 0.6], instrument: 'guitar' },
  { freq: 145, sampleRate: 48000, n: 2048, harmonics: [1, 0.6], instrument: 'guitar' },
  { freq: 196, sampleRate: 44100, n: 2048, harmonics: [1, 0.8, 0.6, 0.4], instrument: 'guitar' },
  { freq: 329.63, sampleRate: 48000, n: 2048, harmonics: [1, 0.3], instrument: 'guitar' },
  { freq: 392, sampleRate: 48000, n: 2048, harmonics: [1, 0.5], instrument: 'ukulele' },
  { freq: 262.5, sampleRate: 44100, n: 2048, harmonics: [1, 0.4], instrument: 'ukulele' },
  { freq: 440, sampleRate: 48000, n: 2048, harmonics: [1], instrument: 'cuatro' },
  { freq: 369.99, sampleRate: 48000, n: 2048, harmonics: [1, 0.4], instrument: 'cuatro' },
  { freq: 246.94, sampleRate: 44100, n: 2048, harmonics: [0.5, 1, 0.3], instrument: 'cuatro' },
  { freq: 50, sampleRate: 48000, n: 2048, harmonics: [1], instrument: 'guitar' },
]

// [frecuencia | null, claridad, ms]: ruido, una cuerda que se repite, saltos de octava, silencio.
const TUNER_SEQ = [
  [108.7, 0.95, 0], [300, 0.85, 50], [108.9, 0.95, 100], [null, 0, 150], [108.6, 0.93, 200], [220, 0.95, 250],
  [108.8, 0.96, 300], [109.5, 0.97, 350], [110, 0.97, 400], [110.1, 0.88, 450], [500, 0.99, 500], [110, 0.98, 550],
  [null, 0, 600], [null, 0, 1700], [null, 0, 1800], [82.2, 0.95, 1850], [82.3, 0.95, 1900], [82.4, 0.96, 1950],
  [82.4, 0.96, 2000], [null, 0, 3300],
]

// Acordes de guitarra (MIDI) para el arranque solo, y la secuencia que oye (null = silencio).
const LISTEN_VOICINGS = { C: [48, 52, 55, 60, 64], G: [43, 47, 50, 55, 59, 67], Am: [45, 52, 57, 60, 64], F: [41, 48, 53, 57, 60, 65], Em: [40, 47, 52, 55, 59, 64], D: [50, 57, 62, 66] }
const LISTEN_SEQ = ['Em', 'Em', 'Em', null, 'D', 'C', 'C', null, 'C', 'Am', 'Am', 'Am', 'Em', 'G']

const TEXTS = [
  { text: '{x_sccrd_n:Artista - Título}\n{x_sccrd_tr:14}\n{x_sccrd_ss:0.1}\n{x_sccrd_t:x§y§67;60;64;69}\n{x_sccrd_g:9;m;9§2;0;0;0€0;7+;0§0;0;0;2}\n{key:Am}\n{x_sccrd_zoom:1.2}\n\nAm      C\nletra uno\n{c: Coro}\n\n', name: 'archivo.sccrd' },
  { text: '{title: Canción}\n{artist: Grupo}\n{key: X}\n[ch]C[/ch] [ch]G[/ch]\nletra\n{source: https://example.com/a}', name: '' },
  { text: '\n\n  C   G\nprimera línea de la letra que es bastante larga para cortarla\n', name: '' },
  { text: '\u200b   Em      B7\n\u200bletra\u200c con\ufeff cosas invisibles\u200d', name: '' },
  { text: '{x_sccrd_tr:-7}\n{x_sccrd_ss:0.9}\nG\nletra', name: 'Grupo – Tema (2).cho' },
]

const NAMES = ['Artista - Título', 'Solo título.txt', 'A – B (3).sccrd', 'Uno-Dos', 'Uno -Dos', 'Uno- Dos', 'Grupo - Tema - Remix']

const FIXES = [
  '   LA                    MI\nA cantar una niña',
  ' LA       RE       LA       MI',
  'SOL#m7/RE  LaM  x2',
  'LA NOCHE ES MIA',
  'Tiene las notas LaM MiM y ReM',
  'Am   G',
  'DO  sol  FA#m  (x2)',
]

const LINES = ['C G Am', 'Hola mundo', 'Am (x2) | G', 'N.C.', 'Dame amor', 'C  riff  x3', 'E------', '']

function chordJson (c) { return c && { root: c.root, quality: c.quality, bass: c.bass, latin: c.latin, flat: c.flat } }

export function build () {
  const chords = CHORDS.map((name) => {
    const c = parseChord(name)
    return {
      name,
      chord: chordJson(c),
      format: c ? formatChord(c) : null,
      up2: transposeChord(name, 2),
      down3: transposeChord(name, -3),
      up1flat: transposeChord(name, 1, { flat: true }),
      up1sharp: transposeChord(name, 1, { flat: false }),
      intervals: c ? { core: [...chordIntervals(c.quality).core].sort((a, b) => a - b), optional: [...chordIntervals(c.quality).optional].sort((a, b) => a - b) } : null,
    }
  })
  const voicings = []
  for (const inst of INSTRUMENT_IDS) for (const name of VOICE) voicings.push({ name, instrument: inst, voicings: voicingsFor(name, inst) })
  const songs = SONGS.map((body) => {
    const p = parseSong(body)
    const tr = {}
    for (const s of [-5, -1, 1, 2, 6]) tr[s] = p.chords.map(transposer(p.chords, s))
    const keys = {}
    for (const s of [0, 1, 3, -2]) keys[s] = displayKey(undefined, p.chords, s)
    return { body, parsed: p, tabLines: tabLines(p.lines), transposed: tr, keys }
  })
  const texts = TEXTS.map(({ text, name }) => ({ text, name, draft: JSON.parse(JSON.stringify(parseText(text, name))) }))
  const names = NAMES.map((n) => ({ name: n, split: splitName(n) }))
  const lines = LINES.map((l) => ({ line: l, chordLine: isChordLine(l) }))
  const grips = { value: '9;m;9§2;0;0;0€0;7+;0§0;0;0;2€bad€2;;§-1;0;2;2;2;0', grips: parseGrips('9;m;9§2;0;0;0€0;7+;0§0;0;0;2€bad€2;;§-1;0;2;2;2;0') }
  const display = [
    { key: 'Am', chords: ['Am', 'G'], semis: 2, out: displayKey('Am', ['Am', 'G'], 2) },
    { key: 'F', chords: ['F', 'C'], semis: 1, out: displayKey('F', ['F', 'C'], 1) },
    { key: '', chords: [], semis: 3, out: displayKey('', [], 3) },
    { key: 'Dm', chords: [], semis: -2, out: displayKey('Dm', [], -2) },
  ]
  const fixes = FIXES.map((body) => ({ body, out: fixChordNames(body) }))
  // El afinador: la señal la genera cada plataforma con `synth` (la misma fórmula) y la frecuencia
  // se compara con margen (±0,05 Hz), porque el redondeo de coma flotante no es idéntico.
  const tuner = TUNER.map(({ freq, sampleRate, n, harmonics, instrument }) => {
    const p = detectPitch(synth(freq, sampleRate, n, harmonics), sampleRate)
    const round = (/** @type {number} */ x) => Math.round(x * 1000) / 1000
    return {
      freq, sampleRate, n, harmonics, instrument,
      detected: p ? round(p.freq) : null,
      note: p ? { midi: noteOf(p.freq).midi, name: noteOf(p.freq).name } : null,
      string: p ? nearestString(p.freq, INSTRUMENTS[instrument].tuning).index : null,
    }
  })
  // El filtro de banda (respuesta a un impulso, a 48 kHz y 44,1 kHz) y las dos lecturas sobre una
  // secuencia fija: las nativas tienen que dar lo mismo (margen 1e-9 en el filtro, 1e-6 en ¢).
  const r9 = (/** @type {number} */ x) => Math.round(x * 1e9) / 1e9
  const band = [48000, 44100].map((sampleRate) => {
    const imp = new Float64Array(64); imp[0] = 1
    return { sampleRate, impulse: Array.from(createBandFilter(sampleRate).process(imp), r9) }
  })
  const chroma = createChromatic()
  const stable = createStabilizer([40, 45, 50, 55, 59, 64])
  const r6 = (/** @type {number} */ x) => Math.round(x * 1e6) / 1e6
  const readings = TUNER_SEQ.map(([freq, clarity, t]) => {
    const r = freq === null ? null : { freq, clarity }
    const c = chroma.push(r, t)
    const s = stable.push(r, t)
    return {
      freq, clarity, t,
      chromatic: c ? { freq: r6(c.freq), midi: c.midi, cents: r6(c.cents) } : null,
      stable: s ? { freq: r6(s.freq), index: s.index, cents: r6(s.cents) } : null,
    }
  })
  // El arranque solo: plantillas, croma de acordes sintéticos (notas MIDI con 5 armónicos que
  // bajan como 1/h^1,5, 8192 muestras a 48 kHz) y el oyente sobre esa secuencia.
  const midiFreq = (/** @type {number} */ m) => 440 * Math.pow(2, (m - 69) / 12)
  const chordSignal = (/** @type {number[]} */ notes) => {
    const x = new Float64Array(8192)
    for (let i = 0; i < x.length; i++) {
      let v = 0
      for (const m of notes) for (let h = 1; h <= 5; h++) v += Math.sin((2 * Math.PI * midiFreq(m) * h * i) / 48000) / Math.pow(h, 1.5)
      x[i] = 0.05 * v
    }
    return x
  }
  const templates = ['C', 'Am', 'G7', 'F/A', 'Bbmaj7', 'Dsus4', 'x2'].map((name) => ({ name, template: chordTemplate(name)?.map(r9) ?? null }))
  const listenChroma = Object.entries(LISTEN_VOICINGS).map(([name, notes]) => ({ name, notes, chroma: chromaOf(spectrum(chordSignal(notes)), 48000, 8192).map(r9) }))
  const listener = createChordListener(['C', 'G', 'Am', 'F'])
  const byName = Object.fromEntries(listenChroma.map((c) => [c.name, c.chroma]))
  const listenSeq = LISTEN_SEQ.map((name, i) => ({ chord: name, t: i * 150, out: listener.push(name ? byName[name] : null, i * 150) }))
  const shareCases = SHARE_CASES.map((c) => {
    const ids = ['n1', 'n2', 'n3', 'n4']
    let i = 0
    const payload = readShare(buildShare(c.incoming))
    return { name: c.name, local: c.local, payload, ids, now: 1000, out: mergeShare(c.local, /** @type {any} */ (payload), { newId: () => ids[i++], now: 1000 }) }
  })
  const shareRead = SHARE_READ.map((input) => ({ input, out: readShare(input) }))
  const sharePrints = [song('a', ' Uno '), { title: 'T', body: 'a\r\nb\rc\n  ' }, { title: 'T', artist: ' X ', body: '' }].map((s) => ({ song: s, print: songPrint(/** @type {any} */ (s)) }))
  const listKeys = ['Misa', ' FOGÁTA ', 'Ñandú', 'Canción de cuna'].map((name) => ({ name, key: listKey(name) }))
  return JSON.stringify({ shareCases, shareRead, sharePrints, listKeys, chords, voicings, songs, texts, names, lines, grips, display, fixes, tuner, tunerBand: band, tunerReadings: readings, listenTemplates: templates, listenChroma, listenSong: ['C', 'G', 'Am', 'F'], listenSeq }, null, 1) + '\n'
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const text = build()
  for (const t of TARGETS) {
    try { writeFileSync(new URL(t, import.meta.url), text) } catch (e) { if (e.code !== 'ENOENT') throw e; console.warn(`skip ${t} (no folder yet)`) }
  }
  console.log(`vectors.json → ${TARGETS.join(', ')}`)
}
