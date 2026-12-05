const api = globalThis.browser ?? globalThis.chrome
const t = (k) => api.i18n.getMessage(k)
const send = document.getElementById('send')
const status = document.getElementById('status')
send.textContent = t('send')
document.getElementById('open').textContent = t('open')

send.addEventListener('click', async () => {
  send.disabled = true
  status.textContent = t('sending')
  try {
    const [tab] = await api.tabs.query({ active: true, currentWindow: true })
    // Solo se lee la pestaña que tienes delante, y solo cuando pulsas el botón.
    const [res] = await api.scripting.executeScript({
      target: { tabId: tab.id },
      func: () => ({ html: document.documentElement.outerHTML, url: location.href }),
    })
    const r = await api.runtime.sendMessage({ ns: 'dotrino-songbook', op: 'send-page', page: res.result })
    status.textContent = r && r.ok ? t('sent') : t('failed')
    if (r && r.ok) setTimeout(() => window.close(), 600)
  } catch {
    status.textContent = t('failed')
  } finally {
    send.disabled = false
  }
})
