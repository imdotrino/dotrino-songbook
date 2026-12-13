// Cómo se ve una canción en ESTE aparato: los instrumentos, el tamaño de letra, los diagramas, las
// tablaturas, si el desplazamiento arranca solo al oír la canción y si la pantalla se queda siempre encendida.
// Valen para todas las canciones y no viajan a los otros aparatos (un teléfono y una tableta piden
// tamaños distintos, y en cada aparato se toca un instrumento), por eso van en `localStorage`
// (preferencia de pantalla, CONVENCIONES §4) y no en el almacén.
import { INSTRUMENT_IDS } from './voicing.js'

const KEY = 'songbook.view'

/** @typedef {{ instruments: string[], fontScale: number, diagrams: boolean, tabs: boolean, autoStart: boolean, keepAwake: boolean }} ViewPrefs */
export const DEFAULT_VIEW = /** @type {ViewPrefs} */ ({ instruments: ['guitar'], fontScale: 1, diagrams: true, tabs: true, autoStart: false, keepAwake: false })

/** Los instrumentos válidos, sin repetir y en orden; al menos uno. @param {unknown} v */
function instrumentsOf (v) {
  const ids = Array.isArray(v) ? INSTRUMENT_IDS.filter((id) => v.includes(id)) : []
  return ids.length ? ids : [...DEFAULT_VIEW.instruments]
}

/** @returns {ViewPrefs} */
export function loadView () {
  const raw = localStorage.getItem(KEY)
  if (!raw) return { ...DEFAULT_VIEW, instruments: [...DEFAULT_VIEW.instruments] }
  let v
  try { v = JSON.parse(raw) } catch (e) {
    console.warn('[songbook] view prefs unreadable, using defaults:', e)
    return { ...DEFAULT_VIEW, instruments: [...DEFAULT_VIEW.instruments] }
  }
  return {
    instruments: instrumentsOf(v?.instruments),
    fontScale: Number.isFinite(v?.fontScale) ? Math.min(2, Math.max(0.7, v.fontScale)) : DEFAULT_VIEW.fontScale,
    diagrams: v?.diagrams !== false,
    tabs: v?.tabs !== false,
    autoStart: v?.autoStart === true,
    keepAwake: v?.keepAwake === true,
  }
}

/** @param {ViewPrefs} v */
export function saveView (v) {
  localStorage.setItem(KEY, JSON.stringify({ instruments: [...v.instruments], fontScale: v.fontScale, diagrams: v.diagrams, tabs: v.tabs, autoStart: v.autoStart, keepAwake: v.keepAwake }))
}
