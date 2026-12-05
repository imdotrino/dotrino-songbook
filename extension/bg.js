// Fondo de la extensión: descarga páginas SOLO de los sitios de acordes de la lista, y guarda
// la página que el usuario manda con el botón hasta que Songbook la recoge.
// No hay servidor en medio: la descarga la hace tu navegador.
const NS = 'dotrino-songbook'
const api = globalThis.browser ?? globalThis.chrome
const APP = 'https://songbook.dotrino.com/'
const ALLOWED = new Set([
  'www.cifraclub.com', 'www.cifraclub.com.br', 'solr.sscdn.co',
  'www.ultimate-guitar.com', 'tabs.ultimate-guitar.com',
  'acordes.lacuerda.net', 'lacuerda.net',
])
const APP_ORIGINS = new Set(['https://songbook.dotrino.com', 'https://localhost', 'http://localhost'])
const MAX_BYTES = 3 * 1024 * 1024

function fromApp (sender) {
  try {
    const u = new URL(sender.url || sender.tab?.url || '')
    return APP_ORIGINS.has(u.protocol + '//' + u.hostname)
  } catch { return false }
}

async function fetchPage (url) {
  let u
  try { u = new URL(url) } catch { return { ok: false, code: 'bad-url' } }
  if (u.protocol !== 'https:' || !ALLOWED.has(u.hostname)) return { ok: false, code: 'host-not-allowed' }
  let res
  try {
    res = await fetch(u.href, { credentials: 'omit', redirect: 'follow' })
  } catch { return { ok: false, code: 'network' } }
  if (!res.ok) return { ok: false, code: 'http', status: res.status }
  const final = new URL(res.url)
  if (!ALLOWED.has(final.hostname)) return { ok: false, code: 'host-not-allowed' }
  const text = await res.text()
  if (text.length > MAX_BYTES) return { ok: false, code: 'too-large' }
  return { ok: true, result: { text, url: res.url } }
}

async function takePending () {
  const { pending } = await api.storage.session.get('pending')
  await api.storage.session.remove('pending')
  return { ok: true, result: pending || null }
}

api.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (!msg || msg.ns !== NS) return false
  if (msg.op === 'send-page') {
    // Del popup: la página ya leída. Se guarda y se abre (o se avisa a) Songbook.
    handOver(msg.page).then(sendResponse, () => sendResponse({ ok: false }))
    return true
  }
  if (!fromApp(sender)) { sendResponse({ ok: false, code: 'not-app' }); return false }
  const run = msg.op === 'fetch' ? fetchPage(msg.url) : msg.op === 'pending' ? takePending() : Promise.resolve({ ok: false, code: 'unknown-op' })
  run.then(sendResponse, () => sendResponse({ ok: false, code: 'extension-error' }))
  return true
})

async function handOver (page) {
  if (!page || typeof page.html !== 'string') return { ok: false }
  await api.storage.session.set({ pending: { html: page.html.slice(0, MAX_BYTES), url: String(page.url || '') } })
  const tabs = await api.tabs.query({ url: APP + '*' })
  if (tabs.length) {
    const tab = tabs[0]
    await api.tabs.update(tab.id, { active: true })
    if (api.windows && tab.windowId !== undefined) api.windows.update(tab.windowId, { focused: true }).catch(() => {})
    api.tabs.sendMessage(tab.id, { ns: NS, op: 'import-ready' }).catch(() => {})
  } else {
    await api.tabs.create({ url: APP + '?import=extension' })
  }
  return { ok: true }
}
