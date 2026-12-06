// Cómo se ve una canción en ESTE aparato: tamaño de letra y diagramas. Valen para todas las
// canciones y no viajan a los otros aparatos (un teléfono y una tableta piden tamaños distintos),
// por eso van en `localStorage` (preferencia de pantalla, CONVENCIONES §4) y no en el almacén.

const KEY = 'songbook.view'

/** @typedef {{ fontScale: number, diagrams: boolean }} ViewPrefs */
export const DEFAULT_VIEW = /** @type {ViewPrefs} */ ({ fontScale: 1, diagrams: true })

/** @returns {ViewPrefs} */
export function loadView () {
  const raw = localStorage.getItem(KEY)
  if (!raw) return { ...DEFAULT_VIEW }
  let v
  try { v = JSON.parse(raw) } catch (e) {
    console.warn('[songbook] view prefs unreadable, using defaults:', e)
    return { ...DEFAULT_VIEW }
  }
  return {
    fontScale: Number.isFinite(v?.fontScale) ? Math.min(2, Math.max(0.7, v.fontScale)) : DEFAULT_VIEW.fontScale,
    diagrams: v?.diagrams !== false,
  }
}

/** @param {ViewPrefs} v */
export function saveView (v) {
  localStorage.setItem(KEY, JSON.stringify({ fontScale: v.fontScale, diagrams: v.diagrams }))
}
