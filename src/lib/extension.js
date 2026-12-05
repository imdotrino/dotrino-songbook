// Puente con la extensión de Songbook. La extensión mete un script en esta página que
// contesta por window.postMessage; con él la app le pide descargar una página de los sitios
// permitidos y recoge lo que el usuario mandó con el botón «Enviar a Songbook».

import { codeError } from './errors.js'

const NS = 'dotrino-songbook'
const TIMEOUT_MS = 20_000

/** @type {{ version: string } | null} */
let present = null
/** @type {Map<string, { resolve: (v: any) => void, reject: (e: Error) => void, timer: ReturnType<typeof setTimeout> }>} */
const pending = new Map()
/** @type {Set<() => void>} */
const presenceListeners = new Set()
/** @type {Set<() => void>} */
const importListeners = new Set()

addEventListener('message', (ev) => {
  if (ev.source !== window || ev.origin !== location.origin) return
  const m = ev.data
  if (!m || m.ns !== NS || m.dir === 'req') return
  if (m.dir === 'hello') {
    const first = !present
    present = { version: String(m.version || '') }
    if (first) for (const fn of presenceListeners) fn()
    return
  }
  if (m.dir === 'import-ready') { for (const fn of importListeners) fn(); return }
  if (m.dir === 'res') {
    const p = pending.get(m.id)
    if (!p) return
    pending.delete(m.id)
    clearTimeout(p.timer)
    if (m.ok) p.resolve(m.result)
    else p.reject(codeError(m.code || 'extension-failed', `extension: ${m.code || 'failed'}${m.status ? ` (HTTP ${m.status})` : ''}`, { status: m.status }))
  }
})

// Por si el script de la extensión se cargó antes que la app y su saludo se perdió.
postMessage({ ns: NS, dir: 'req', op: 'ping', id: 'ping' }, location.origin)

/** @returns {{ version: string } | null} */
export function extensionPresent () {
  return present
}

/** @param {() => void} fn */
export function onExtensionPresent (fn) {
  presenceListeners.add(fn)
  if (present) fn()
  return () => presenceListeners.delete(fn)
}

/** La extensión avisa de que el usuario mandó una página. @param {() => void} fn */
export function onImportReady (fn) {
  importListeners.add(fn)
  return () => importListeners.delete(fn)
}

/**
 * @param {string} op
 * @param {Record<string, unknown>} [args]
 * @returns {Promise<any>}
 */
function request (op, args = {}) {
  if (!present) return Promise.reject(codeError('extension-missing', 'extension: not installed'))
  const id = crypto.randomUUID()
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      pending.delete(id)
      reject(codeError('extension-timeout', `extension: no reply to ${op}`))
    }, TIMEOUT_MS)
    pending.set(id, { resolve, reject, timer })
    postMessage({ ns: NS, dir: 'req', op, id, ...args }, location.origin)
  })
}

/**
 * Descarga una página de un sitio permitido.
 * @param {string} url
 * @returns {Promise<{ text: string, url: string }>}
 */
export function fetchPage (url) {
  return request('fetch', { url })
}

/**
 * Lo que el usuario mandó con el botón de la extensión (y se borra al leerlo).
 * @returns {Promise<{ html: string, url: string } | null>}
 */
export function takePending () {
  return request('pending')
}
