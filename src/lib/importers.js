// Traer canciones de fuera: archivos de smartChord (.sccrd, también dentro de su zip),
// ChordPro (.cho/.pro/.chopro), texto plano y lo que se pega.

import { normalize } from './song.js'
import { parseChord } from './chords.js'

/**
 * @typedef {object} Grip   una digitación propia del usuario (smartChord la guarda en la canción)
 * @property {number} root
 * @property {string} quality
 * @property {number} bass
 * @property {number[]} frets
 */

/**
 * @typedef {object} SongDraft
 * @property {string} title
 * @property {string} artist
 * @property {string} body
 * @property {string} [key]
 * @property {number} [transpose]
 * @property {number} [speed]
 * @property {string} [instrument]
 * @property {Grip[]} [grips]
 * @property {string} [source]
 */

// Instrumento de smartChord → el nuestro, por la afinación.
const SC_TUNINGS = { '40;45;50;55;59;64': 'guitar', '67;60;64;69': 'ukulele', '57;62;66;59': 'cuatro' }

/**
 * «Artista - Título» → partes. Si no hay guion, todo es el título.
 * @param {string} name
 */
export function splitName (name) {
  const clean = name.replace(/\.[a-z0-9]{2,6}$/i, '').replace(/\s*\(\d+\)$/, '').trim()
  const m = /^(.+?)\s+[-–—]\s+(.+)$/.exec(clean) || /^(.+?)\s*[-–—]\s+(.+)$/.exec(clean)
  return m ? { artist: m[1].trim(), title: m[2].trim() } : { artist: '', title: clean }
}

/**
 * Una directiva ChordPro de una línea.
 * @param {string} line
 */
function directive (line) {
  const m = /^\s*\{([^}:]+)(?::([^}]*))?\}\s*$/.exec(line)
  return m ? { name: m[1].trim().toLowerCase(), value: (m[2] ?? '').trim() } : null
}

// Directivas que se quedan en el texto porque pintan algo.
const KEEP = /^(c|comment|ci|comment_italic|soc|eoc|start_of_\w+|end_of_\w+)$/

/**
 * Lee un texto con directivas ChordPro/smartChord: saca los datos y deja la letra.
 * @param {string} text
 * @param {string} [fileName]
 * @returns {SongDraft}
 */
export function parseText (text, fileName = '') {
  const lines = normalize(stripUgTags(text)).split('\n')
  /** @type {SongDraft} */
  const draft = { title: '', artist: '', body: '' }
  /** @type {string[]} */
  const body = []
  let scName = ''
  for (const line of lines) {
    const d = directive(line)
    if (!d) { body.push(line); continue }
    if (KEEP.test(d.name)) { body.push(line); continue }
    switch (d.name) {
      case 'title': case 't': draft.title = d.value; break
      case 'artist': case 'subtitle': case 'st': case 'a': if (!draft.artist) draft.artist = d.value; break
      case 'key': case 'k': if (parseChord(d.value)) draft.key = d.value; break
      case 'x_sccrd_n': scName = d.value; break
      case 'x_sccrd_tr': { const n = parseInt(d.value, 10); if (Number.isFinite(n) && n) draft.transpose = ((n % 12) + 12 + 5) % 12 - 5; break }
      case 'x_sccrd_ss': { const s = parseFloat(d.value); if (Number.isFinite(s) && s > 0) draft.speed = scSpeed(s); break }
      case 'x_sccrd_t': { const tuning = d.value.split('§')[2]; const inst = SC_TUNINGS[/** @type {keyof typeof SC_TUNINGS} */ (tuning)]; if (inst) draft.instrument = inst; break }
      case 'x_sccrd_g': draft.grips = parseGrips(d.value); break
      case 'x_sccrd_href': case 'source': if (/^https?:\/\//.test(d.value)) draft.source = d.value; break
      default: break   // el resto (zoom, colores, anuncios pegados de una web) no se guarda
    }
  }
  const fromName = splitName(scName || fileName)
  if (!draft.title) draft.title = fromName.title
  if (!draft.artist) draft.artist = fromName.artist
  draft.body = trimBlank(body).join('\n')
  if (!draft.title) draft.title = firstWords(draft.body)
  return draft
}

/** smartChord guarda la velocidad entre 0 y 1; aquí va de 1 a 10. @param {number} s */
function scSpeed (s) {
  return Math.max(1, Math.min(10, Math.round(s * 30)))
}

/**
 * «9;m;9§2;0;0;0€0;;0§0;0;0;3» → digitaciones (raíz;calidad;bajo § trastes).
 * @param {string} value
 * @returns {Grip[]}
 */
export function parseGrips (value) {
  /** @type {Grip[]} */
  const out = []
  for (const part of value.split('€')) {
    const [head, frets] = part.split('§')
    if (!head || !frets) continue
    const [r, q, b] = head.split(';')
    const root = parseInt(r, 10)
    const bass = parseInt(b, 10)
    const fs = frets.split(';').map((f) => parseInt(f, 10))
    if (!Number.isFinite(root) || fs.some((f) => !Number.isFinite(f))) continue
    // smartChord escribe «7+» para la séptima mayor.
    const quality = (q || '').replace(/^7\+$/, 'maj7')
    out.push({ root, quality, bass: Number.isFinite(bass) ? bass : root, frets: fs })
  }
  return out
}

/** Ultimate Guitar marca los acordes con [ch]…[/ch] y los bloques con [tab]. @param {string} s */
export function stripUgTags (s) {
  return String(s ?? '').replace(/\[\/?(ch|tab)\]/g, '')
}

/** @param {string[]} lines */
function trimBlank (lines) {
  let a = 0
  let b = lines.length
  while (a < b && !lines[a].trim()) a++
  while (b > a && !lines[b - 1].trim()) b--
  return lines.slice(a, b)
}

/** @param {string} body */
function firstWords (body) {
  const line = body.split('\n').find((l) => l.trim() && !/^\s*\[/.test(l)) || ''
  return line.trim().slice(0, 40)
}

const TEXT_EXT = /\.(sccrd|cho|chopro|chordpro|pro|crd|txt)$/i

/**
 * Lee archivos elegidos por el usuario: textos sueltos o zips (el respaldo de smartChord).
 * @param {File[]} files
 * @returns {Promise<{ drafts: SongDraft[], skipped: string[] }>}
 */
export async function readFiles (files) {
  /** @type {SongDraft[]} */
  const drafts = []
  /** @type {string[]} */
  const skipped = []
  for (const f of files) {
    if (/\.zip$/i.test(f.name)) {
      const entries = await readZip(new Uint8Array(await f.arrayBuffer()))
      for (const e of entries) {
        const base = e.name.split('/').pop() || e.name
        if (!TEXT_EXT.test(base)) { if (!e.name.endsWith('/')) skipped.push(base); continue }
        drafts.push(parseText(new TextDecoder().decode(await e.read()), base))
      }
    } else if (TEXT_EXT.test(f.name)) {
      drafts.push(parseText(await f.text(), f.name))
    } else {
      skipped.push(f.name)
    }
  }
  return { drafts: drafts.filter((d) => d.body.trim()), skipped }
}

/**
 * Lector de zip mínimo (directorio central + deflate del navegador). Sin dependencias: lo que
 * hay en el zip son canciones del usuario y no salen del aparato.
 * @param {Uint8Array} buf
 * @returns {Promise<{ name: string, read: () => Promise<Uint8Array> }[]>}
 */
export async function readZip (buf) {
  const dv = new DataView(buf.buffer, buf.byteOffset, buf.byteLength)
  let eocd = -1
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65557); i--) {
    if (dv.getUint32(i, true) === 0x06054b50) { eocd = i; break }
  }
  if (eocd < 0) throw Object.assign(new Error('zip: end of central directory not found'), { code: 'zip-invalid' })
  const count = dv.getUint16(eocd + 10, true)
  let p = dv.getUint32(eocd + 16, true)
  const out = []
  for (let n = 0; n < count; n++) {
    if (dv.getUint32(p, true) !== 0x02014b50) throw Object.assign(new Error('zip: bad central directory entry'), { code: 'zip-invalid' })
    const flags = dv.getUint16(p + 8, true)
    const method = dv.getUint16(p + 10, true)
    const csize = dv.getUint32(p + 20, true)
    const nlen = dv.getUint16(p + 28, true)
    const xlen = dv.getUint16(p + 30, true)
    const clen = dv.getUint16(p + 32, true)
    const local = dv.getUint32(p + 42, true)
    const nameBytes = buf.subarray(p + 46, p + 46 + nlen)
    const name = new TextDecoder(flags & 0x800 ? 'utf-8' : 'utf-8').decode(nameBytes)
    p += 46 + nlen + xlen + clen
    const read = async () => {
      const lnlen = dv.getUint16(local + 26, true)
      const lxlen = dv.getUint16(local + 28, true)
      const start = local + 30 + lnlen + lxlen
      const data = buf.subarray(start, start + csize)
      if (method === 0) return data
      if (method !== 8) throw Object.assign(new Error(`zip: compression method ${method} not supported`), { code: 'zip-method' })
      const stream = new Blob([data]).stream().pipeThrough(new DecompressionStream('deflate-raw'))
      return new Uint8Array(await new Response(stream).arrayBuffer())
    }
    out.push({ name, read })
  }
  return out
}
