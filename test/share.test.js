import { test } from 'node:test'
import assert from 'node:assert/strict'
import { buildShare, readShare, mergeShare, songPrint, listKey, SHARE_T, SHARE_V } from '../src/lib/share.js'

const song = (/** @type {string} */ id, /** @type {string} */ title, /** @type {Record<string, unknown>} */ extra = {}) => ({ id, title, artist: 'Grupo', body: `[C]${title}`, ...extra })
const env = () => { let i = 0; return { newId: () => `n${++i}`, now: 5 } }

test('share: the message carries no star and no lists of the sender, and only lists of songs that travel', () => {
  const p = buildShare({ nick: 'Ana', songs: [song('a', 'Uno', { star: true, lists: ['L'], transpose: 2 })], lists: [{ id: 'L', name: 'Misa', order: ['a', 'zz'] }, { id: 'starred', name: '★', order: ['a'] }] })
  assert.equal(p.t, SHARE_T)
  assert.equal(p.v, SHARE_V)
  assert.deepEqual(p.songs, [{ id: 'a', title: 'Uno', artist: 'Grupo', body: '[C]Uno', transpose: 2 }])
  assert.deepEqual(p.lists, [{ id: 'L', name: 'Misa', order: ['a'] }])
  assert.deepEqual(readShare(JSON.parse(JSON.stringify(p))), p)
})

test('share: what is not a well formed share is refused', () => {
  assert.equal(readShare(null), null)
  assert.equal(readShare({ t: SHARE_T, v: 2, songs: [] }), null)
  assert.equal(readShare({ t: SHARE_T, v: 1, songs: [{ id: 'a', title: 'x' }] }), null)
  assert.equal(readShare({ t: SHARE_T, v: 1, songs: [], lists: [{ id: 'starred', name: '★', order: [] }] }), null)
})

test('share: merging never deletes or changes what you have', () => {
  const local = { songs: [song('a', 'Uno', { lists: ['L1'], star: true }), song('b', 'Dos')], lists: [{ id: 'L1', name: 'Misa', order: ['a'] }] }
  const before = JSON.stringify(local)
  const incoming = /** @type {any} */ (readShare(buildShare({ songs: [song('a', 'Uno'), song('b', 'Dos editada'), song('c', 'Tres')], lists: [{ id: 'L1', name: 'Misa', order: ['c', 'a'] }] })))
  const r = mergeShare(local, incoming, env())
  assert.equal(JSON.stringify(local), before)
  assert.deepEqual(r.addSongs.map((s) => [s.id, s.title, s.lists]), [['n1', 'Dos editada', undefined], ['c', 'Tres', ['L1']]])
  assert.equal(r.skipped, 1)
  assert.equal(r.copies, 1)
  assert.deepEqual(r.updateLists.map((l) => [l.id, l.order]), [['L1', ['a', 'c']]])
  assert.deepEqual(r.patchSongs, [])
})

test('share: sharing the same thing twice adds nothing the second time', () => {
  const incoming = /** @type {any} */ (readShare(buildShare({ songs: [song('a', 'Uno'), song('b', 'Dos')], lists: [{ id: 'R', name: 'Coro', order: ['b', 'a'] }] })))
  const first = mergeShare({ songs: [song('a', 'Otra')], lists: [] }, incoming, env())
  const songs = [song('a', 'Otra'), ...first.addSongs]
  const lists = first.addLists
  const second = mergeShare({ songs, lists }, incoming, env())
  assert.deepEqual([second.addSongs, second.addLists, second.updateLists, second.patchSongs], [[], [], [], []])
  assert.equal(second.skipped, 2)
})

test('share: a list with the same name (no accents, any case) is the same list', () => {
  const local = { songs: [song('a', 'Uno')], lists: [{ id: 'L', name: 'Fogáta', order: [] }] }
  const incoming = /** @type {any} */ (readShare(buildShare({ songs: [song('a', 'Uno')], lists: [{ id: 'R', name: ' FOGATA', order: ['a'] }] })))
  const r = mergeShare(local, incoming, env())
  assert.deepEqual(r.addLists, [])
  assert.deepEqual(r.updateLists.map((l) => [l.id, l.order]), [['L', ['a']]])
  assert.deepEqual(r.patchSongs, [{ id: 'a', lists: ['L'] }])
})

test('share: print and list key', () => {
  assert.equal(songPrint({ title: ' T ', body: 'a\r\nb\n' }), 'T\u0000\u0000a\nb')
  assert.equal(listKey(' Canción '), 'cancion')
})
