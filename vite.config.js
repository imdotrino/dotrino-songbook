import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import { VitePWA } from 'vite-plugin-pwa'
import basicSsl from '@vitejs/plugin-basic-ssl'
import { execSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import prerender from '@dotrino/prerender/vite'

const pkg = JSON.parse(readFileSync(new URL('./package.json', import.meta.url), 'utf8'))
const ext = JSON.parse(readFileSync(new URL('./extension/manifest.json', import.meta.url), 'utf8'))

// <meta name="commit"> con el hash del commit del build (CONVENCIONES §3). Un build sin
// commit que nombrar se para: publicaría una versión que no se puede rastrear.
function commitMeta (command) {
  let hash = 'dev'
  if (command === 'build') {
    try {
      hash = execSync('git rev-parse --short HEAD', { stdio: ['ignore', 'pipe', 'pipe'] }).toString().trim()
    } catch (e) {
      throw new Error(`commit-meta: cannot read the commit hash (${e.message})`)
    }
  }
  return {
    name: 'commit-meta',
    transformIndexHtml: (html) => html.replace('</head>', `  <meta name="commit" content="${hash}" />\n  </head>`),
  }
}

export default defineConfig(({ command }) => ({
  base: './',
  define: {
    __APP_VERSION__: JSON.stringify(pkg.version),
    __EXTENSION_VERSION__: JSON.stringify(ext.version),
  },
  plugins: [
    // El HTML llega con contenido para quien lo lee sin ejecutar JavaScript.
    prerender(),
    // Los `dotrino-*` son Web Components, no componentes Vue.
    vue({ template: { compilerOptions: { isCustomElement: (tag) => tag.startsWith('dotrino-') } } }),
    // HTTPS autofirmado en desarrollo: WebCrypto y el iframe del almacén piden contexto seguro.
    basicSsl(),
    commitMeta(command),
    VitePWA({
      selfDestroying: command === 'serve',
      registerType: 'autoUpdate',
      includeAssets: ['icon.svg', 'og.jpg', 'robots.txt', 'sitemap.xml'],
      manifest: {
        name: 'Songbook',
        short_name: 'Songbook',
        description: 'Tu cancionero: acordes sobre la letra, transponer, diagramas y desplazamiento solo.',
        lang: 'es',
        theme_color: '#00658c',
        background_color: '#f7fafc',
        display: 'standalone',
        start_url: './',
        scope: './',
        launch_handler: { client_mode: 'focus-existing' },
        // Compartir una canción desde otra app (el texto copiado) abre el editor con ella.
        share_target: { action: './', method: 'GET', params: { title: 'title', text: 'text', url: 'url' } },
        icons: [
          { src: 'icons/icon-192.png', sizes: '192x192', type: 'image/png', purpose: 'any' },
          { src: 'icons/icon-512.png', sizes: '512x512', type: 'image/png', purpose: 'any' },
          { src: 'icons/icon-maskable-512.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' },
        ],
      },
      workbox: {
        globPatterns: ['**/*.{js,css,html,svg,png,woff2}'],
        skipWaiting: true,
        clientsClaim: true,
        cleanupOutdatedCaches: true,
        navigateFallback: null,
      },
    }),
  ],
  // privacy.html: la política de la app y de su extensión (la piden las tiendas).
  build: { rollupOptions: { input: { main: 'index.html', privacy: 'privacy.html' } } },
  server: {
    host: true,
    port: 3170,
    allowedHosts: ['.ts.net', '.local', 'localhost'],
  },
}))
