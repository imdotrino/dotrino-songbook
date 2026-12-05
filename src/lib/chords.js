// Acordes: leer un nombre («F#m7b5/E», «Solm», «Cadd9»), transponerlo y saber qué notas tiene.
// Sin dependencias: lo usan la vista, el conversor y las digitaciones.

const SHARP = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B']
const FLAT = ['C', 'Db', 'D', 'Eb', 'E', 'F', 'Gb', 'G', 'Ab', 'A', 'Bb', 'B']
const LATIN_SHARP = ['Do', 'Do#', 'Re', 'Re#', 'Mi', 'Fa', 'Fa#', 'Sol', 'Sol#', 'La', 'La#', 'Si']
const LATIN_FLAT = ['Do', 'Reb', 'Re', 'Mib', 'Mi', 'Fa', 'Solb', 'Sol', 'Lab', 'La', 'Sib', 'Si']

const LETTER_PC = { C: 0, D: 2, E: 4, F: 5, G: 7, A: 9, B: 11 }
const LATIN_PC = { do: 0, re: 2, mi: 4, fa: 5, sol: 7, la: 9, si: 11 }

// Raíz: letra (C-G) o nombre latino (Do…Si), con alteración opcional.
const ROOT = '(Do|Re|Mi|Fa|Sol|La|Si|[A-G])([#♯b♭]?)'
// Lo que puede seguir a la raíz. Cerrado a propósito: «Amor» o «Dame» no son acordes.
const QUALITY = '((?:maj|min|dim|aug|sus|add|alt|no|omit|M|m|Δ|°|ø|\\+|-|[0-9]|\\(|\\)|#|♯|b|♭|/(?=[0-9]))*)'
const CHORD_RE = new RegExp(`^${ROOT}${QUALITY}(?:/${ROOT})?$`)

/**
 * @typedef {object} Chord
 * @property {number} root       clase de altura 0-11
 * @property {string} quality    lo que va tras la raíz, tal cual
 * @property {number | null} bass  clase de altura del bajo (acorde con barra) o null
 * @property {boolean} latin     escrito con Do-Re-Mi
 * @property {boolean} flat      la raíz se escribió con bemol
 */

/** @param {string} letter @param {string} acc */
function pcOf (letter, acc) {
  const base = letter.length === 1 ? LETTER_PC[letter] : LATIN_PC[letter.toLowerCase()]
  if (base === undefined) return null
  const shift = acc === '#' || acc === '♯' ? 1 : acc === 'b' || acc === '♭' ? -1 : 0
  return (base + shift + 12) % 12
}

/**
 * Lee un acorde. Devuelve null si no lo es.
 * @param {string} name
 * @returns {Chord | null}
 */
export function parseChord (name) {
  if (typeof name !== 'string') return null
  const s = name.trim()
  if (!s || s.length > 16) return null
  const m = CHORD_RE.exec(s)
  if (!m) return null
  const [, r, racc, quality, b, bacc] = m
  // Paréntesis sin cerrar: «C(» no es un acorde.
  if ((quality.match(/\(/g) || []).length !== (quality.match(/\)/g) || []).length) return null
  // Rayas seguidas son tablatura («E-----»), no un acorde.
  if (/--/.test(quality)) return null
  const root = pcOf(r, racc)
  if (root === null) return null
  const bass = b ? pcOf(b, bacc) : null
  return { root, quality, bass, latin: r.length > 1, flat: racc === 'b' || racc === '♭' }
}

/** @param {string} s */
export function isChord (s) {
  return parseChord(s) !== null
}

/**
 * @param {number} pc
 * @param {{ flat?: boolean, latin?: boolean }} style
 */
export function noteName (pc, { flat = false, latin = false } = {}) {
  const table = latin ? (flat ? LATIN_FLAT : LATIN_SHARP) : (flat ? FLAT : SHARP)
  return table[((pc % 12) + 12) % 12]
}

/**
 * Escribe un acorde con el estilo pedido.
 * @param {Chord} c
 * @param {{ flat?: boolean, latin?: boolean }} [style]
 */
export function formatChord (c, style) {
  const st = { flat: style?.flat ?? c.flat, latin: style?.latin ?? c.latin }
  let out = noteName(c.root, st) + c.quality
  if (c.bass !== null) out += '/' + noteName(c.bass, st)
  return out
}

// Tonalidades que se escriben con bemoles (mayores y menores).
const FLAT_MAJOR = new Set([5, 10, 3, 8, 1, 6])
const FLAT_MINOR = new Set([2, 7, 0, 5, 10, 3])

/** @param {Chord} c */
function isMinor (c) {
  return /^(m(?!aj)|min|-)/.test(c.quality)
}

/**
 * ¿Bemoles o sostenidos para un acorde que hace de tónica?
 * @param {Chord} tonic
 */
export function prefersFlats (tonic) {
  return isMinor(tonic) ? FLAT_MINOR.has(tonic.root) : FLAT_MAJOR.has(tonic.root)
}

/**
 * Transpone un acorde `semitones` semitonos. Lo que no es acorde vuelve igual.
 * @param {string} name
 * @param {number} semitones
 * @param {{ flat?: boolean }} [opts]  forzar bemoles o sostenidos (si no, el del original)
 */
export function transposeChord (name, semitones, opts = {}) {
  const c = parseChord(name)
  if (!c) return name
  if (!semitones) return name
  const t = { ...c, root: (c.root + semitones + 120) % 12, bass: c.bass === null ? null : (c.bass + semitones + 120) % 12 }
  return formatChord(t, { flat: opts.flat ?? c.flat, latin: c.latin })
}

/**
 * Escrituras distintas de lo mismo → una sola. Lo que va entre paréntesis son añadidos
 * («G(9)» = Gadd9, «A7(4)» = A7sus4, «Am7(5-)» = Am7b5); «7M» y «7+» son la séptima mayor
 * (notación brasileña, la de Cifra Club); «/9» tras la calidad es un añadido.
 * @param {string} quality
 */
function normalizeQuality (quality) {
  let q = quality.replace(/♯/g, '#').replace(/♭/g, 'b')
  const alter = (/** @type {string} */ tok) => {
    let m = /^(\d+)([b#+-])$/.exec(tok)          // «5-» → «b5»
    if (m) tok = (m[2] === '+' ? '#' : m[2] === '-' ? 'b' : m[2]) + m[1]
    m = /^([b#+-])(\d+)$/.exec(tok)
    if (m) return (m[1] === '+' ? '#' : m[1] === '-' ? 'b' : m[1]) + m[2]
    if (tok === '9' || tok === '2') return 'add9'
    if (tok === '4') return 'sus4'
    if (tok === '11') return 'add11'
    if (tok === '6') return 'add6'
    if (tok === '13') return 'add13'
    if (tok === '7') return '7'
    if (tok === '5') return ''
    return tok
  }
  q = q.replace(/\(([^)]*)\)/g, (_, inner) => inner.split(/[,/]/).map((t) => alter(t.trim())).join(''))
  q = q.replace(/\/(\d+)/g, (_, n) => alter(n))
  q = q.replace(/^(m?)7(M|\+)/, '$1maj7')
  q = q.replace(/^maj$/, '')
  // «F4» = Fsus4; «Cm2» = Cm add9.
  q = q.replace(/^(m?)4$/, (_, m) => m + 'sus4').replace(/^(m?)2$/, (_, m) => m + 'add9')
  return q
}

/**
 * Las notas (clases de altura relativas a la raíz) que tiene la calidad del acorde.
 * `core` son las que no pueden faltar; `optional`, las que se pueden omitir (la quinta justa,
 * extensiones naturales cuando no caben).
 * @param {string} quality
 * @returns {{ core: number[], optional: number[] }}
 */
export function chordIntervals (quality) {
  let q = normalizeQuality(quality)
  /** @type {Set<number>} */
  const core = new Set([0])
  /** @type {Set<number>} */
  const optional = new Set()
  let third = 4
  let fifth = 7
  let fifthCore = false
  let seventh = null

  const take = (/** @type {RegExp} */ re) => {
    const m = re.exec(q)
    if (!m) return false
    q = q.slice(0, m.index) + q.slice(m.index + m[0].length)
    return true
  }

  if (take(/^(5)$/)) return { core: [0, 7], optional: [] }
  if (take(/^ø7?/)) { third = 3; fifth = 6; fifthCore = true; seventh = 10 } else if (take(/^(dim|°)/)) {
    third = 3; fifth = 6; fifthCore = true
    if (take(/^7/)) seventh = 9
  } else if (take(/^(aug|\+)/)) { fifth = 8; fifthCore = true } else if (take(/^(min|m(?!aj)|-(?=\d|$|maj|M))/)) { third = 3 }

  let major7 = false
  if (take(/^(maj|M|Δ|7M)/)) major7 = true
  const ext = take(/^13/) ? 13 : take(/^11/) ? 11 : take(/^9/) ? 9 : take(/^7/) ? 7 : take(/^6\/?9/) ? 69 : take(/^6/) ? 6 : null
  if (major7 && ext === null) seventh = 11
  if (ext === 7 || ext === 9 || ext === 11 || ext === 13) {
    if (seventh === null) seventh = major7 ? 11 : 10
  }
  if (ext === 6) core.add(9)
  if (ext === 69) { core.add(9); core.add(2) }
  if (ext === 9) optional.add(2)
  if (ext === 11) { optional.add(2); core.add(5) }
  if (ext === 13) { optional.add(2); core.add(9) }

  // Suspendidos: sin tercera.
  if (take(/sus2/)) third = 2
  else if (take(/sus4?/)) third = 5
  // Añadidos y alteraciones, en cualquier orden.
  for (;;) {
    if (take(/add9|add2/)) core.add(2)
    else if (take(/add11|add4/)) core.add(5)
    else if (take(/add13|add6/)) core.add(9)
    else if (take(/(b|-)5/)) { fifth = 6; fifthCore = true } else if (take(/(#|\+)5/)) { fifth = 8; fifthCore = true } else if (take(/(b|-)9/)) { optional.delete(2); core.add(1) } else if (take(/(#|\+)9/)) { optional.delete(2); core.add(3) } else if (take(/(#|\+)11/)) core.add(6)
    else if (take(/(b|-)13/)) core.add(8)
    else if (take(/(no3|omit3)/)) third = -1
    else if (take(/alt/)) { core.add(1); core.add(8) } else break
  }
  if (third >= 0) core.add(third)
  if (seventh !== null) core.add(seventh)
  if (fifthCore) core.add(fifth)
  else optional.add(fifth)
  for (const c of core) optional.delete(c)
  return { core: [...core], optional: [...optional] }
}

/**
 * Las clases de altura absolutas de un acorde.
 * @param {Chord} c
 * @returns {{ core: number[], optional: number[], bass: number }}
 */
export function chordNotes (c) {
  const { core, optional } = chordIntervals(c.quality)
  const abs = (/** @type {number} */ i) => (c.root + i) % 12
  const coreAbs = core.map(abs)
  if (c.bass !== null && !coreAbs.includes(c.bass)) coreAbs.push(c.bass)
  return { core: coreAbs, optional: optional.map(abs), bass: c.bass ?? c.root }
}
