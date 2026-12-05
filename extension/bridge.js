// Corre dentro de songbook.dotrino.com. Pasa los pedidos de la página al fondo de la
// extensión y devuelve las respuestas. Solo atiende a la propia página (mismo origen).
const NS = 'dotrino-songbook'
const api = globalThis.browser ?? globalThis.chrome
const version = api.runtime.getManifest().version

function hello () {
  window.postMessage({ ns: NS, dir: 'hello', version }, location.origin)
}

window.addEventListener('message', async (ev) => {
  if (ev.source !== window || ev.origin !== location.origin) return
  const m = ev.data
  if (!m || m.ns !== NS || m.dir !== 'req') return
  if (m.op === 'ping') { hello(); return }
  let reply
  try {
    reply = await api.runtime.sendMessage({ ns: NS, op: m.op, url: m.url })
  } catch (e) {
    reply = { ok: false, code: 'extension-error' }
  }
  window.postMessage({ ns: NS, dir: 'res', id: m.id, ...(reply || { ok: false, code: 'extension-error' }) }, location.origin)
})

// El fondo avisa cuando el usuario manda una página y esta pestaña ya estaba abierta.
api.runtime.onMessage.addListener((msg) => {
  if (msg && msg.ns === NS && msg.op === 'import-ready') {
    window.postMessage({ ns: NS, dir: 'import-ready' }, location.origin)
  }
})

hello()
document.addEventListener('DOMContentLoaded', hello)
