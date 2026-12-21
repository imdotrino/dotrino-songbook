import { test } from 'node:test'
import assert from 'node:assert/strict'
import { parseChord, transposeChord, chordNotes } from '../src/lib/chords.js'
import { parseSong, tabLines, isChordLine, transposer, fixChordNames } from '../src/lib/song.js'
import { voicingsFor } from '../src/lib/voicing.js'
import { parseText, parseGrips, splitName, readZip } from '../src/lib/importers.js'
import { spectrum, chroma, createChordListener } from '../src/lib/listen.js'
import { detectPitch, synth, noteOf, nearestString, tuneDirection, createBandFilter, createStabilizer, createChromatic } from '../src/lib/tuner.js'

const shape = (/** @type {string} */ c, /** @type {string} */ i) => voicingsFor(c, i)[0].frets.map((f) => (f === null ? 'x' : f)).join('')

test('reads chords in letter and Latin notation, rejects words', () => {
  assert.ok(parseChord('F#m7b5/E'))
  assert.ok(parseChord('Solm'))
  assert.ok(parseChord('Am7(5-)'))
  assert.equal(parseChord('Amor'), null)
  assert.equal(parseChord('E------'), null)
  assert.equal(parseChord('Dame'), null)
})

test('transposes keeping notation', () => {
  assert.equal(transposeChord('Am', 2), 'Bm')
  assert.equal(transposeChord('D/F#', 1, { flat: true }), 'Eb/G')
  assert.equal(transposeChord('Sol7', 2), 'La7')
  assert.equal(transposeChord('C', 0), 'C')
})

test('song transposer picks flats for flat keys', () => {
  const tr = transposer(['C', 'G'], 5)
  assert.equal(tr('C'), 'F')
  assert.equal(tr('G'), 'C')
  assert.equal(transposer(['C'], 3)('C'), 'Eb')
})

test('chord notes understand Brazilian and parenthesis notation', () => {
  assert.deepEqual(chordNotes(parseChord('C7M')).core.sort((a, b) => a - b), [0, 4, 11])
  assert.deepEqual(chordNotes(parseChord('G4')).core.sort((a, b) => a - b), [0, 7])
  assert.ok(chordNotes(parseChord('Am7(5-)')).core.includes(3))   // b5 de A = D#
})

test('chord lines vs lyric lines', () => {
  assert.ok(isChordLine('G   B   C  Cm'))
  assert.ok(isChordLine('G (x3, very short)'))
  assert.ok(!isChordLine('Si me vas a abandonar'))
})

test('pairs chords with the syllable below', () => {
  const { lines, chords } = parseSong('[Verse]\n    G       C\nWhen you were here\nplain line')
  assert.equal(lines[0].kind, 'section')
  assert.equal(lines[1].kind, 'pair')
  assert.deepEqual(lines[1].segments.map((s) => [s.chord, s.text]), [[null, 'When'], ['G', ' you wer'], ['C', 'e here']])
  assert.deepEqual(chords, ['G', 'C'])
  assert.equal(lines[2].kind, 'lyric')
})

test('ChordPro inline and tablature', () => {
  const { lines } = parseSong('[C]Hola [G]mundo\nE|---3---|\nB|---1---|')
  assert.equal(lines[0].kind, 'pair')
  assert.equal(lines[1].kind, 'tab')
})

test('tablature: what hiding it takes away, without renumbering', () => {
  const shown = (/** @type {string} */ body) => {
    const { lines } = parseSong(body)
    const hidden = tabLines(lines)
    return lines.filter((_, i) => !hidden.includes(i)).map((l) => l.kind)
  }
  // El título que se queda vacío se va; los acordes y la letra, nunca.
  assert.deepEqual(shown('[Intro] Em\n\n[Tab - Solo]\nParte 1 de 2\nE|--5h7--|\nB|--5-7--|\n\n[Verso]\nC\nHola'), ['section', 'chords', 'blank', 'section', 'pair'])
  assert.deepEqual(shown('Uno\n\nE|--0--|\n\nDos'), ['lyric', 'blank', 'lyric'])
  // Sin nombre de cuerda también es tablatura; una fila de acordes con guiones, no.
  assert.equal(parseSong('|---0---2-|\n|-1---3---|').lines[0].kind, 'tab')
  assert.equal(parseSong('C - G - Am - F - C').lines[0].kind, 'chords')
  assert.deepEqual(tabLines(parseSong('C  G\nHola\n\n[Coro]').lines), [])
  assert.deepEqual(tabLines([]), [])
})

test('voicings: common shapes', () => {
  assert.equal(shape('C', 'guitar'), 'x32010')
  assert.equal(shape('G', 'guitar'), '320003')
  assert.equal(shape('D', 'guitar'), 'xx0232')
  assert.equal(shape('C', 'ukulele'), '0003')
  assert.equal(shape('F', 'ukulele'), '2010')
  assert.equal(shape('Am', 'ukulele'), '2000')
  assert.ok(voicingsFor('Bm', 'cuatro').length)
})

test('smartChord file: metadata, grips, body', () => {
  const d = parseText('[Intro]\nC G\n{x_sccrd_t:uke§Standard§67;60;64;69§§}\n{x_sccrd_g:9;m;9§2;0;0;0€0;7+;0§0;0;0;2}\n{x_sccrd_n:Artista - Canción}\n{key:G}\n{x_sccrd_tr:-2}\n{x_sccrd_ss:0.1}', 'x.sccrd')
  assert.equal(d.speed, undefined)
  assert.equal(d.title, 'Canción')
  assert.equal(d.artist, 'Artista')
  assert.equal(d.instrument, 'ukulele')
  assert.equal(d.transpose, -2)
  assert.equal(d.key, 'G')
  assert.equal(d.body, '[Intro]\nC G')
  assert.equal(d.grips.length, 2)
  assert.equal(parseGrips('0;7+;0§0;0;0;2')[0].quality, 'maj7')
})

test('file names', () => {
  assert.deepEqual(splitName('Artista - Una canción(1).sccrd'), { artist: 'Artista', title: 'Una canción' })
  assert.deepEqual(splitName('TITULO.sccrd'), { artist: '', title: 'TITULO' })
})

test('zip reader rejects garbage', async () => {
  await assert.rejects(readZip(new Uint8Array(40)), /zip/)
})

test('los sitios se reconocen también por sus subdominios', async () => {
  const { sourceForUrl } = await import('../src/lib/sources.js')
  assert.equal(sourceForUrl('https://es.ultimate-guitar.com/tab/a/b-chords-1')?.id, 'ug')
  assert.equal(sourceForUrl('https://tabs.ultimate-guitar.com/tab/a')?.id, 'ug')
  assert.equal(sourceForUrl('https://acordes.lacuerda.net/a/b.shtml')?.id, 'lacuerda')
  assert.equal(sourceForUrl('https://www.cifraclub.com.br/a/b/')?.id, 'cifraclub')
  assert.equal(sourceForUrl('https://ultimate-guitar.com.evil.example/x'), null)
  assert.equal(sourceForUrl('https://notultimate-guitar.com/x'), null)
})

test('LaCuerda: el nombre de archivo sale de fns/lOpen de la página, no del título', async () => {
  const { lcSongSlugs } = await import('../src/lib/sources.js')
  // Resultados reales de «busca.php?exp=…» (2026-12-21): lOpen lee fns[n] o fns[NMAX-n] según la página.
  const direct = "<script>var fns=['crema_de_estrellas','telaranias','picnic_en_el_4o_b'];\nvar NMAX=2;</script>" +
    "<script>function lOpen(n,v) { fn=''+hds[NMAX-n]+'/'+fns[n]; if (v==0) aOpen('/'+fn); else sOpen(fn,v); }</script>"
  const slugs = lcSongSlugs(direct)
  assert.equal(slugs?.(1), 'telaranias')
  assert.equal(slugs?.(2), 'picnic_en_el_4o_b')
  const reversed = "<script>var fns=['corazon_clandestino','amor_clandestino','clandestino'];\nvar NMAX=2;</script>" +
    "<script>function lOpen(n,v) { fn=''+hds[NMAX-n]+'/'+fns[NMAX-n]; if (v==0) aOpen('/'+fn); else sOpen(fn,v); }</script>"
  assert.equal(lcSongSlugs(reversed)?.(0), 'clandestino')
  assert.equal(lcSongSlugs(reversed)?.(2), 'corazon_clandestino')
  assert.equal(lcSongSlugs('<table id=s_main></table>'), null)
})

test('fixes Latin chords written in capitals, leaves lyrics alone', () => {
  assert.equal(fixChordNames('   LA                    MI\nA cantar una niña'), '   La                    Mi\nA cantar una niña')
  assert.equal(fixChordNames(' LA       RE       LA       MI'), ' La       Re       La       Mi')
  assert.equal(fixChordNames('SOL#m7/RE  LaM  x2'), 'Sol#m7/Re  La   x2')
  assert.equal(fixChordNames('LA NOCHE ES MIA'), 'LA NOCHE ES MIA')
  assert.equal(fixChordNames('Tiene las notas LaM MiM y ReM'), 'Tiene las notas LaM MiM y ReM')
  assert.equal(fixChordNames('Am   G'), 'Am   G')
  assert.equal(parseSong(fixChordNames('LA   MI\nhola')).chords.length, 2)
})

test('tuner: finds the fundamental even when harmonics are louder', () => {
  for (const [f, h] of [[82.41, [1, 0.5, 0.3]], [82.41, [0.2, 1, 0.8, 0.5]], [196, [1, 0.8, 0.6, 0.4]], [440, [1]]]) {
    const p = detectPitch(synth(f, 48000, 2048, h), 48000)
    assert.ok(p && Math.abs(p.freq - f) < 0.05, `${f} → ${p?.freq}`)
  }
  assert.equal(detectPitch(new Float64Array(2048), 48000), null)
  assert.equal(detectPitch(synth(40, 48000, 2048, [1]), 48000), null)
})

test('tuner: note, nearest string and direction', () => {
  assert.equal(noteOf(440).name, 'A4')
  assert.equal(noteOf(82.41).name, 'E2')
  const s = nearestString(145, [40, 45, 50, 55, 59, 64])
  assert.equal(s.index, 2)
  assert.ok(s.cents < -20)
  assert.equal(tuneDirection(s.cents), 'up')
  assert.equal(tuneDirection(3), 'in')
  assert.equal(tuneDirection(12), 'down')
})

test('tuner: the band filter recovers a note buried in noise', () => {
  let seed = 1
  const rnd = () => { seed = (seed * 16807) % 2147483647; return (seed / 2147483647) * 2 - 1 }
  const sig = synth(110, 48000, 2048, [1, 0.5])
  for (let i = 0; i < sig.length; i++) sig[i] += 0.25 * rnd()
  createBandFilter(48000).process(sig)
  const p = detectPitch(sig, 48000)
  assert.ok(p && Math.abs(p.freq - 110) < 1, `${p?.freq}`)
})

test('tuner: the string reading ignores noise and needs repeats; the chromatic one does not', () => {
  const st = createStabilizer([40, 45, 50, 55, 59, 64])
  const ch = createChromatic()
  assert.equal(st.push({ freq: 108.7, clarity: 0.95 }, 0), null)
  assert.equal(ch.push({ freq: 300, clarity: 0.85 }, 50)?.name, 'D4')
  assert.equal(st.push({ freq: 300, clarity: 0.85 }, 50), null)
  st.push({ freq: 108.9, clarity: 0.95 }, 100)
  st.push({ freq: 108.6, clarity: 0.93 }, 150)
  const r = st.push({ freq: 108.8, clarity: 0.9 }, 200)
  assert.equal(r?.index, 1)
  assert.equal(st.push(null, 2500), null)
})

test('auto start: recognizes song chords and starts after two of them', () => {
  const f = (/** @type {number} */ m) => 440 * Math.pow(2, (m - 69) / 12)
  const sig = (/** @type {number[]} */ notes) => {
    const x = new Float64Array(8192)
    for (let i = 0; i < x.length; i++) { let v = 0; for (const m of notes) for (let h = 1; h <= 5; h++) v += Math.sin((2 * Math.PI * f(m) * h * i) / 48000) / Math.pow(h, 1.5); x[i] = 0.05 * v }
    return chroma(spectrum(x), 48000, 8192)
  }
  const C = sig([48, 52, 55, 60, 64]); const G = sig([43, 47, 50, 55, 59, 67]); const Em = sig([40, 47, 52, 55, 59, 64])
  const L = createChordListener(['C', 'G', 'Am', 'F'])
  let t = 0
  for (let i = 0; i < 4; i++) assert.equal(L.push(Em, (t += 150)).heard, null)
  for (let i = 0; i < 3; i++) assert.deepEqual(L.push(C, (t += 150)), { heard: 'C', start: false })
  assert.equal(L.push(G, (t += 150)).start, false)
  assert.equal(L.push(G, (t += 150)).start, false)
  assert.deepEqual(L.push(G, (t += 150)), { heard: 'G', start: true })
})
