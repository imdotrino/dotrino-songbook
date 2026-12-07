// Página de privacidad (privacy.html): el tema y la barra del ecosistema; el texto es estático.
import '@dotrino/theme/theme.css'
import '@dotrino/topbar'

// Los dos idiomas están en la página; se ve el del documento, que cambia con la barra.
document.addEventListener('dotrino-lang', (e) => {
  document.documentElement.lang = /** @type {CustomEvent} */ (e).detail?.lang === 'en' ? 'en' : 'es'
})
