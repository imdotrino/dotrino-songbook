import { test } from 'node:test'
import assert from 'node:assert/strict'
import { parseChord, transposeChord, chordNotes } from '../src/lib/chords.js'
import { parseSong, isChordLine, transposer } from '../src/lib/song.js'
import { voicingsFor } from '../src/lib/voicing.js'
import { parseText, parseGrips, splitName, readZip } from '../src/lib/importers.js'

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
  const d = parseText('[Intro]\nC G\n{x_sccrd_t:uke§Standard§67;60;64;69§§}\n{x_sccrd_g:9;m;9§2;0;0;0€0;7+;0§0;0;0;2}\n{x_sccrd_n:Radiohead - Creep}\n{key:G}\n{x_sccrd_tr:-2}\n{x_sccrd_ss:0.1}', 'x.sccrd')
  assert.equal(d.title, 'Creep')
  assert.equal(d.artist, 'Radiohead')
  assert.equal(d.instrument, 'ukulele')
  assert.equal(d.transpose, -2)
  assert.equal(d.key, 'G')
  assert.equal(d.body, '[Intro]\nC G')
  assert.equal(d.grips.length, 2)
  assert.equal(parseGrips('0;7+;0§0;0;0;2')[0].quality, 'maj7')
})

test('file names', () => {
  assert.deepEqual(splitName('Cat Stevens - Father And Son(1).sccrd'), { artist: 'Cat Stevens', title: 'Father And Son' })
  assert.deepEqual(splitName('ESTRELLITA.sccrd'), { artist: '', title: 'ESTRELLITA' })
})

test('zip reader rejects garbage', async () => {
  await assert.rejects(readZip(new Uint8Array(40)), /zip/)
})
