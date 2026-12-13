// El texto de una canción → líneas para pintar.
//
// Se guarda el texto tal cual llega (acordes encima de la letra, como lo dan Cifra Club,
// Ultimate Guitar, LaCuerda o smartChord; o ChordPro con [C] dentro de la letra) y se lee
// al pintar. Así lo que el usuario edita es lo mismo que pegó.

import { parseChord, transposeChord, prefersFlats } from './chords.js'

/**
 * @typedef {{ text: string, chord: boolean }} Token
 * @typedef {{ chord: string | null, text: string, ann?: boolean }} Segment
 * @typedef {(
 *   { kind: 'section', label: string } |
 *   { kind: 'pair', segments: Segment[] } |
 *   { kind: 'chords', segments: Segment[] } |
 *   { kind: 'lyric', text: string } |
 *   { kind: 'tab', text: string } |
 *   { kind: 'blank' }
 * )} Line
 */

// Un trozo de una línea de acordes que no es acorde pero tampoco es letra: «(x2)», «x3», «|», «-».
const ANNOTATION = /^(\(.*\)|[x×]\d+|\d+[x×]|[|\-/.:*%~>]+|N\.?C\.?|riff|\d+)$/i

/**
 * Los trozos de una línea con su columna.
 * @param {string} line
 * @returns {{ text: string, col: number }[]}
 */
function tokens (line) {
  const out = []
  const re = /\([^)]*\)|\||[^\s|]+/g
  let m
  while ((m = re.exec(line))) out.push({ text: m[0], col: m.index })
  return out
}

/**
 * ¿Es una línea de acordes? Al menos un acorde y nada que no sea acorde o anotación.
 * @param {string} line
 */
export function isChordLine (line) {
  const ts = tokens(line)
  let chords = 0
  for (const t of ts) {
    if (parseChord(t.text)) chords++
    else if (!ANNOTATION.test(t.text)) return false
  }
  return chords > 0
}

// Con el nombre de la cuerda («e|--0--») o sin él («|--0--|»: solo rayas, trastes y adornos).
const TAB_STRING = /^\s*[A-Ga-g][#b]?\s?[|:-]/
const TAB_BARE = /^[\s|\-\dhpbrxstv~/\\().*^<>=:]+$/i

/**
 * ¿Es una cuerda de tablatura? Las rayas van seguidas: «C - G - Am - F - C» son acordes.
 * @param {string} line
 */
function isTabLine (line) {
  if (!line.includes('--') || (line.match(/-/g) || []).length < 4) return false
  return TAB_STRING.test(line) || (line.includes('|') && TAB_BARE.test(line))
}

const SECTION = /^\s*\[([^\]]{1,40})\]\s*(.*)$/
const DIRECTIVE = /^\s*\{([^}:]*)(?::\s*([^}]*))?\}\s*$/
const INLINE_CHORD = /\[([^\]]{1,16})\]/g

/**
 * ¿La línea usa ChordPro en línea ([C]letra)? Solo si lo que va entre corchetes son acordes
 * y hay letra alrededor.
 * @param {string} line
 */
function isInlineChordPro (line) {
  const all = [...line.matchAll(INLINE_CHORD)]
  if (!all.length) return false
  return all.every((m) => parseChord(m[1]))
}

/**
 * @param {string} line
 * @returns {Segment[]}
 */
function inlineSegments (line) {
  /** @type {Segment[]} */
  const segs = []
  let last = 0
  /** @type {string | null} */
  let chord = null
  for (const m of line.matchAll(INLINE_CHORD)) {
    const idx = /** @type {number} */ (m.index)
    if (idx > last || chord !== null) segs.push({ chord, text: line.slice(last, idx) })
    chord = m[1]
    last = idx + m[0].length
  }
  segs.push({ chord, text: line.slice(last) })
  return segs.filter((s, i) => i > 0 || s.chord !== null || s.text !== '')
}

/**
 * Une una línea de acordes con la letra de debajo: cada acorde se queda sobre su sílaba.
 * @param {string} chordLine
 * @param {string | null} lyric
 * @returns {Segment[]}
 */
function pairSegments (chordLine, lyric) {
  const ts = tokens(chordLine)
  /** @type {Segment[]} */
  const segs = []
  const text = lyric ?? ''
  if (ts.length && ts[0].col > 0 && text.slice(0, ts[0].col).trim()) {
    segs.push({ chord: null, text: text.slice(0, ts[0].col) })
  }
  ts.forEach((t, i) => {
    const end = i + 1 < ts.length ? ts[i + 1].col : Infinity
    const piece = lyric === null ? '' : text.slice(t.col, end)
    const ann = !parseChord(t.text)
    segs.push({ chord: t.text, text: piece, ann })
  })
  return segs
}

/**
 * @typedef {object} Parsed
 * @property {Line[]} lines
 * @property {string[]} chords   los acordes distintos, en orden de aparición
 */

/**
 * @param {string} body
 * @returns {Parsed}
 */
export function parseSong (body) {
  const raw = normalize(body).split('\n')
  /** @type {Line[]} */
  const lines = []
  for (let i = 0; i < raw.length; i++) {
    const line = raw[i]
    if (!line.trim()) { if (lines.length && lines[lines.length - 1].kind !== 'blank') lines.push({ kind: 'blank' }); continue }

    const d = DIRECTIVE.exec(line)
    if (d) {
      const name = d[1].trim().toLowerCase()
      const value = (d[2] || '').trim()
      if ((name === 'c' || name === 'comment' || name === 'ci' || name === 'comment_italic') && value) lines.push({ kind: 'section', label: value })
      else if (name === 'soc' || name === 'start_of_chorus') lines.push({ kind: 'section', label: value || 'Chorus' })
      else if (/^start_of_/.test(name)) lines.push({ kind: 'section', label: value || name.slice(9) })
      continue
    }

    if (isTabLine(line)) {
      const block = [line]
      while (i + 1 < raw.length && (isTabLine(raw[i + 1]))) block.push(raw[++i])
      lines.push({ kind: 'tab', text: block.join('\n') })
      continue
    }

    const sec = SECTION.exec(line)
    if (sec && !parseChord(sec[1])) {
      lines.push({ kind: 'section', label: sec[1].trim() })
      const rest = sec[2]
      if (rest.trim()) {
        if (isChordLine(rest)) lines.push({ kind: 'chords', segments: pairSegments(rest.trim(), null) })
        else lines.push({ kind: 'lyric', text: rest.trim() })
      }
      continue
    }

    if (isInlineChordPro(line) && !isChordLine(line.replace(INLINE_CHORD, '$1'))) {
      lines.push({ kind: 'pair', segments: inlineSegments(line) })
      continue
    }

    if (isChordLine(line)) {
      const next = raw[i + 1]
      if (next !== undefined && next.trim() && !isChordLine(next) && !isTabLine(next) && !SECTION.test(next) && !DIRECTIVE.test(next)) {
        lines.push({ kind: 'pair', segments: pairSegments(line, next) })
        i++
      } else {
        lines.push({ kind: 'chords', segments: pairSegments(line, null) })
      }
      continue
    }

    lines.push({ kind: 'lyric', text: line })
  }
  while (lines.length && lines[lines.length - 1].kind === 'blank') lines.pop()

  /** @type {string[]} */
  const chords = []
  for (const l of lines) {
    if (l.kind !== 'pair' && l.kind !== 'chords') continue
    for (const s of l.segments) if (s.chord && !s.ann && !chords.includes(s.chord)) chords.push(s.chord)
  }
  return { lines, chords }
}

// «Parte 1 de 4»: el rótulo que Cifra Club pone sobre cada trozo de una tablatura.
const TAB_PART = /^\s*(parte|part)\s+\d+(\s+(de|of)\s+\d+)?\s*$/i

/**
 * Las líneas que se quitan al ocultar las tablaturas (sus índices, en orden): las tablaturas, su
 * rótulo de parte y el título y los huecos que se quedan sin nada. Los acordes y la letra no se
 * quitan nunca. Son índices y no otra lista porque la variante de un acorde se guarda por su
 * lugar en la canción (`línea.segmento`), que no puede cambiar. Vacío = no hay tablaturas.
 * @param {Line[]} lines
 * @returns {number[]}
 */
export function tabLines (lines) {
  /** @type {Set<number>} */
  const hidden = new Set()
  let start = 0
  for (let end = 1; end <= lines.length; end++) {
    if (end < lines.length && lines[end].kind !== 'section') continue
    let tabs = false
    for (let i = start; i < end; i++) if (lines[i].kind === 'tab') tabs = true
    if (tabs) {
      let rest = false
      for (let i = start; i < end; i++) {
        const l = lines[i]
        if (l.kind === 'tab' || (l.kind === 'lyric' && TAB_PART.test(l.text))) hidden.add(i)
        else if (l.kind !== 'blank' && l.kind !== 'section') rest = true
      }
      if (!rest) for (let i = start; i < end; i++) hidden.add(i)
    }
    start = end
  }
  if (!hidden.size) return []
  let gap = true
  lines.forEach((l, i) => {
    if (hidden.has(i)) return
    if (l.kind === 'blank' && gap) hidden.add(i)
    gap = l.kind === 'blank'
  })
  return [...hidden].sort((a, b) => a - b)
}

/**
 * Saltos de línea de cualquier origen (también el NEL de smartChord) y tabuladores.
 * @param {string} s
 */
export function normalize (s) {
  return String(s ?? '')
    .replace(/\r\n?|\u0085|\u2028/g, '\n')
    .replace(/\t/g, '    ')
    .replace(/ /g, ' ')
    // Caracteres invisibles: Cifra Club empieza cada línea con un espacio de ancho cero.
    .replace(/[\u200b\u200c\u200d\ufeff]/g, '')
}

/**
 * Cómo se escribe un acorde transpuesto en esta canción: bemoles o sostenidos según la
 * tonalidad de destino (la del primer acorde).
 * @param {string[]} chords
 * @param {number} semitones
 */
export function transposer (chords, semitones) {
  if (!semitones) return (/** @type {string} */ c) => c
  const first = chords.map(parseChord).find(Boolean)
  let flat = false
  if (first) flat = prefersFlats({ ...first, root: (first.root + semitones + 120) % 12 })
  return (/** @type {string} */ c) => transposeChord(c, semitones, { flat })
}

/**
 * El tono que se muestra: el del dato guardado, o el del primer acorde.
 * @param {string | undefined} key
 * @param {string[]} chords
 * @param {number} semitones
 */
export function displayKey (key, chords, semitones) {
  const base = key || chords.find((c) => parseChord(c)) || ''
  if (!base) return ''
  return transposer(chords.length ? chords : [base], semitones)(base)
}

// —— Corregir acordes latinos mal escritos ——
// «LA», «MIm», «SOL#7/RE» o «LaM» (mayor a la española) son acordes, pero escritos así no los
// reconoce nadie. En una línea que sería toda de acordes, se reescriben a la forma de siempre
// («La», «Mim», «Sol#7/Re», «La») sin mover las columnas: lo que se acorta se rellena con espacios.
const LATIN_ANY = /^(do|re|mi|fa|sol|la|si)([#♯b♭]?)(.*)$/i
/** @param {string} r */
const latinCase = (r) => r[0].toUpperCase() + r.slice(1).toLowerCase()

/**
 * La forma correcta de un trozo, o null si no es un acorde latino que haya que corregir.
 * @param {string} tok
 */
function fixLatin (tok) {
  const [head, bass] = tok.split('/')
  const m = LATIN_ANY.exec(head)
  if (!m) return null
  let quality = m[3]
  if (quality === 'M') quality = ''            // «LaM» = La mayor
  let out = latinCase(m[1]) + m[2] + quality
  if (bass !== undefined) {
    const b = LATIN_ANY.exec(bass)
    if (!b || b[3]) return null
    out += '/' + latinCase(b[1]) + b[2]
  }
  return out !== tok && parseChord(out) ? out : null
}

/**
 * Reescribe los acordes latinos mal escritos. Solo toca líneas que, corregidas, son enteras de
 * acordes: una letra en mayúsculas («LA NOCHE») no cambia.
 * @param {string} body
 */
export function fixChordNames (body) {
  if (typeof body !== 'string' || !/(do|re|mi|fa|sol|la|si)/i.test(body)) return body
  return body.split('\n').map((line) => {
    const ts = tokens(line)
    if (!ts.length) return line
    const fixes = ts.map((t) => (ANNOTATION.test(t.text) ? null : fixLatin(t.text)))
    if (!fixes.some(Boolean)) return line
    if (ts.some((t, i) => !fixes[i] && !parseChord(t.text) && !ANNOTATION.test(t.text))) return line
    let out = line
    for (let i = ts.length - 1; i >= 0; i--) {
      const f = fixes[i]
      if (!f) continue
      const { text, col } = ts[i]
      out = out.slice(0, col) + f.padEnd(text.length, ' ') + out.slice(col + text.length)
    }
    return out.replace(/\s+$/, '')
  }).join('\n')
}
